"""Focused Lua 5.1 checks for per-character Assets pie charts."""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class AssetsPieTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            AM = { region = {}, settings = { ignoredSell = { [4] = true } }, Core = {}, Stats = {} }
            AM.Subscribe = function() end
            AM.Core.GetItemInfo = function(id)
                if id == 1 then return "Ore", nil, 1, nil, nil, nil, nil, nil, nil, 1, 10 end
                if id == 2 then return "Herb", nil, 1, nil, nil, nil, nil, nil, nil, 2, 20 end
                if id == 3 then return nil end
                if id == 5 then return "Grey", nil, 0, nil, nil, nil, nil, nil, nil, 5, 5 end
                return "Ignored", nil, 1, nil, nil, nil, nil, nil, nil, 1, 20
            end
            AM.Core.GetBestKnownPrice = function(id) return ({ [1] = 100, [2] = 10 })[id] end
            AM.Core.GetItemIcon = function() return 1 end
            AM.Core.FormatGold = function(n) return tostring(n) .. "c" end
            AM.Core.GetHistory = function() return {} end
            AM.Stats.Analyze = function() return { color = { 1, 1, 1 }, verdictCode = "CAL" } end
            frames, tabs = {}, {}
            local function object()
                local o = { scripts = {}, shown = true, width = 780, height = 400 }
                setmetatable(o, { __index = function(t, key)
                    if key:sub(1, 1) == "_" then return nil end
                    if key == "CreateFontString" or key == "CreateTexture" or key == "CreateLine" then
                        return function() return object() end
                    end
                    if key == "SetScript" then return function(self, k, v) self.scripts[k] = v end end
                    if key == "SetText" then return function(self, v) self.text = v end end
                    if key == "SetTextColor" or key == "SetColorTexture" then
                        return function(self, ...) self.color = { ... } end
                    end
                    if key == "Show" then return function(self) self.shown = true end end
                    if key == "Hide" then return function(self) self.shown = false end end
                    if key == "SetShown" then return function(self, b) self.shown = b end end
                    if key == "IsShown" then return function(self) return self.shown end end
                    if key == "GetWidth" then return function(self) return self.width end end
                    if key == "GetHeight" then return function(self) return self.height end end
                    if key == "SetWidth" then return function(self, w) self.width = w end end
                    if key == "SetHeight" then return function(self, h) self.height = h end end
                    if key == "SetSize" then return function(self, w, h) self.width, self.height = w, h end end
                    if key == "SetPoint" then return function(self, ...) self.point = { ... } end end
                    if key == "SetStartPoint" then return function(self, ...) self.start = { ... } end end
                    if key == "SetEndPoint" then return function(self, ...) self.finish = { ... } end end
                    if key == "SetThickness" then return function(self, value) self.thickness = value end end
                    return function() end
                end })
                return o
            end
            CreateFrame = function() local f = object(); frames[#frames + 1] = f; return f end
            UIParent = object()
            local color = { 1, 1, 1, 1 }
            AM.UI = {
                COLORS = { panel=color, border=color, bg=color, cyan=color, text=color,
                           muted=color, emerald=color, amber=color, crimson=color },
                StyleBox = function() end, State = {},
                AttachTooltip = function(frame, provider) frame._tooltip = provider end,
                RegisterTab = function(id, build, refresh) tabs[id] = { build = build, refresh = refresh } end,
                MakeButton = function(_, text, _, _, fn)
                    local b = object(); b.text = text; b.click = fn; b._label = object(); return b
                end,
            }
            AM.Chart = { Create = function() return object() end }
            time = function() return 100000 end
            date = function() return "saved-time" end
            tooltipLines = {}
            GameTooltip = { AddLine = function(_, text) tooltipLines[#tooltipLines + 1] = text end }
            STANDARD_TEXT_FONT = "font"
        """)
        for name in ("Ledger.lua", "UI_Empire.lua"):
            self.lua.execute(
                "assert(loadstring(...))('AzerothMeteorology', AM)",
                (ROOT / name).read_text(encoding="utf-8"),
            )
        self.lua.execute("""
            AM.region = {
                assets = {
                    Alice = { bags = { [1]=2, [3]=1, [4]=10 }, bank = { [2]=1 } },
                    Bob = { bags = { [1]=1, [5]=1 }, bank = {} },
                    Zero = { bags = {}, bank = {} },
                },
                wallets = { Alice = 500, Bob = 100, Zero = 0 },
                characters = { Alice = { classFile = "MAGE" }, Bob = { classFile = "MAGE" },
                               NoData = { classFile = "PALADIN" }, Zero = {} },
                ownedOrders = { Alice = { { totalPrice = 99999 } } },
            }
        """)

    def test_character_values_match_assets_exclude_orders_and_missing(self):
        self.lua.execute("""
            local items, aggregate = AM.Ledger.GetAggregatedAssets()
            local rows, wallets, total = AM.Ledger.GetCharacterAssetBreakdown(items)
            assert(aggregate == 305 and total == aggregate and wallets == 600)
            local map = {}; for _, row in ipairs(rows) do map[row.name] = row end
            assert(map.Alice.assets == 210 and map.Alice.wallet == 500 and map.Alice.uncertain == 1)
            assert(map.Bob.assets == 95 and map.Bob.wallet == 100)
            assert(map.Zero.assets == 0 and map.Zero.wallet == 0 and map.Zero.classFile == nil)
            assert(map.NoData.assets == nil and map.NoData.wallet == nil)
            assert(map.Alice.classFile == "MAGE" and map.Bob.classFile == "MAGE")
        """)

    def test_button_opens_two_pies_and_handles_zero_and_missing(self):
        self.lua.execute("""
            AM.Ledger.GetNetWorthBreakdown = function(total)
                return { total = total + 600, assetsTotal = total, walletTotal = 600,
                    ordersTotal = 0, charCount = 3, history = {} }
            end
            AM.UI.Refresh = function() tabs.ASSETS.refresh(panel) end
            panel = tabs.ASSETS.build(UIParent)
            assert(panel._piBtn.text == "Pi")
            assert(panel._piBtn.point[2] == panel._searchBox)
            panel._piBtn.click()
            local pop = panel._piePopout
            assert(pop:IsShown() and #pop._wallet._pie._pixels > 0 and #pop._assets._pie._pixels > 0)
            assert(pop._wallet._rows[1]._name.text == "Alice" and pop._wallet._rows[1]._value.text:find("500c %(83.3%%%)"))
            assert(pop._assets._rows[1]._name.text == "Alice" and pop._assets._rows[1]._value.text:find("*", 1, true))
            assert(pop._wallet._rows[3]._name.text == "NoData" and pop._wallet._rows[3]._value.text == "No snapshot")
            assert(pop._wallet._rows[4]._name.text == "Zero ?" and pop._wallet._rows[4]._value.text:find("0c", 1, true))
            assert(pop._wallet._pie._lines[1].shown and pop._wallet._pie._lines[2].shown)
            assert(#pop._wallet._pie._outline == 96 and pop._wallet._pie._outline[1].thickness == 3)
            panel._piBtn.click()
            assert(not pop:IsShown())
            AM.region.wallets = {}
            panel._piBtn.click()
            assert(pop._wallet._pie._empty.text == "No positive known value")
            assert(not pop._wallet._pie._pixels[1].shown)
            assert(not pop._wallet._pie._outline[1].shown)
            for i = 1, 201 do AM.region.wallets["Character" .. i] = 1 end
            AM.UI.Refresh()
            assert(pop._wallet._pie._empty.text == "Too many slices to draw; see list")
            assert(not pop._wallet._pie._pixels[1].shown and not pop._wallet._pie._lines[1].shown)
            assert(not pop._wallet._pie._outline[1].shown)
            assert(#pop._wallet._rows >= 201)
        """)

    def test_colors_match_pie_pixels_and_legends_across_orders(self):
        self.lua.execute("""
            AM.region.wallets.Alice, AM.region.wallets.Bob = 100, 800
            AM.region.characters.Alice.classFile = "PRIEST"
            AM.region.characters.Bob.classFile = "PRIEST"
            AM.Ledger.GetNetWorthBreakdown = function(total)
                return { total = total + 900, assetsTotal = total, walletTotal = 900,
                    ordersTotal = 0, charCount = 3, history = {} }
            end
            AM.UI.Refresh = function() tabs.ASSETS.refresh(panel) end
            panel = tabs.ASSETS.build(UIParent)
            panel._piBtn.click()
            local pop = panel._piePopout
            local function signature(c)
                return string.format("%.5f,%.5f,%.5f", c[1], c[2], c[3])
            end
            local function find(panel, name)
                for _, row in ipairs(panel._rows) do
                    if row._name.text:match("^" .. name) then return row end
                end
            end
            local aw, bw = find(pop._wallet, "Alice"), find(pop._wallet, "Bob")
            local aa, ba = find(pop._assets, "Alice"), find(pop._assets, "Bob")
            assert(pop._wallet._rows[1] == bw and pop._assets._rows[1] == aa)
            assert(signature(aw._name.color) == signature(aa._name.color))
            assert(signature(bw._name.color) == signature(ba._name.color))
            assert(signature(aw._name.color) ~= signature(bw._name.color))
            assert(signature(aw._name.color) == "1.00000,1.00000,1.00000")
            assert(signature(bw._name.color) ~= signature(find(pop._wallet, "NoData")._name.color))
            assert(aw._name.text == "Alice" and bw._name.text == "Bob ~")
            local seen = {}
            for _, pixel in ipairs(pop._wallet._pie._pixels) do
                if pixel.shown then seen[signature(pixel.color)] = true end
            end
            assert(seen[signature(aw._name.color)] and seen[signature(bw._name.color)])
            seen = {}
            for _, pixel in ipairs(pop._assets._pie._pixels) do
                if pixel.shown then seen[signature(pixel.color)] = true end
            end
            assert(seen[signature(aa._name.color)] and seen[signature(ba._name.color)])
            local first, last = pop._wallet._pie._outline[1], pop._wallet._pie._outline[96]
            assert(first.shown and last.shown and first.thickness == 3)
            assert(math.abs(first.start[3] - last.finish[3]) < 0.00001)
            assert(math.abs(first.start[4] - last.finish[4]) < 0.00001)
            local bobColor = signature(bw._name.color)
            AM.region.wallets.Alice, AM.region.wallets.Bob = 900, 1
            AM.UI.Refresh()
            assert(signature(find(pop._wallet, "Bob")._name.color) == bobColor)
            assert(signature(find(pop._assets, "Bob")._name.color) == bobColor)
        """)

    def test_orders_attribution_and_partial_snapshots(self):
        self.lua.execute("""
            AM.region.ownedOrders = {
                Alice = {
                    { char = "Alice", itemID = 1, qty = 2, totalPrice = 500, t = 5000, timeLeft = 1 },
                    { char = "Alice", itemID = 2, qty = 1, totalPrice = 30, t = 6000 },
                    { char = "Bob", itemID = 1, qty = 1, totalPrice = 100, t = 5000 },
                    { char = "Alice", itemID = 1, qty = 1, totalPrice = 0, t = 5000 },
                },
                Bob = {},
                OrdersOnly = { { char = "OrdersOnly", itemID = 1, qty = 1, totalPrice = 100, t = 7000 } },
                Unpriced = { { char = "Unpriced", itemID = 3, qty = 1, totalPrice = 200, t = 7000 } },
            }
            local rows = AM.Ledger.GetCharacterAssetBreakdown()
            local map = {}; for _, row in ipairs(rows) do map[row.name] = row end
            assert(map.Alice.orders == 199 and map.Alice.ordersOldest == 5000)
            assert(map.Alice.ordersSkipped == 2 and not map.Alice.ordersUncertain)
            assert(map.Bob.orders == nil and map.NoData.orders == nil)
            assert(map.OrdersOnly.orders == 95 and map.OrdersOnly.wallet == nil and map.OrdersOnly.assets == nil)
            assert(map.Unpriced.orders == 190 and map.Unpriced.ordersUncertain)
            assert(map.Alice.assets == 210 and map.Alice.wallet == 500)
        """)

    def test_wealth_chart_separates_orders_and_preserves_colors(self):
        self.lua.execute("""
            AM.region.ownedOrders = {
                Alice = {
                    { char = "Alice", itemID = 1, qty = 1, totalPrice = 100, t = 5000, timeLeft = 1 },
                    { char = "Bob", itemID = 1, qty = 1, totalPrice = 100, t = 5000 },
                },
                Bob = {},
            }
            AM.Ledger.GetNetWorthBreakdown = function(total)
                return { total = total + 600, assetsTotal = total, walletTotal = 600,
                    ordersTotal = 0, charCount = 3, history = {} }
            end
            AM.UI.Refresh = function() tabs.ASSETS.refresh(panel) end
            panel = tabs.ASSETS.build(UIParent)
            panel._piBtn.click()
            local pop = panel._piePopout
            local pieColor = pop._wallet._rows[1]._name.color
            pop._wealthModeBtn.click()
            assert(pop._wealth:IsShown() and not pop._wallet:IsShown() and not pop._assets:IsShown())
            local alice, bob, noData = pop._wealth._rows[1], pop._wealth._rows[2], pop._wealth._rows[3]
            assert(alice._name.text == "Alice" and alice._name.color[1] == pieColor[1])
            assert(alice._wallet.shown and alice._assets.shown and alice._orders.shown)
            assert(alice._wallet.point[4] == 126 and alice._assets.point[4] > 126)
            assert(alice._orders.point[4] == 126 and alice._orders.point[5] ~= alice._wallet.point[5])
            assert(alice._values.text:find("AH saved 95c%* %(live %?%)"))
            alice._tooltip(alice)
            assert(table.concat(tooltipLines, " "):find("were omitted", 1, true))
            assert(table.concat(tooltipLines, " "):find("may overlap", 1, true))
            assert(bob._values.text:find("AH saved %? %(live %?%)") and not bob._orders.shown)
            assert(noData._values.text:find("W %?   B %?") and not noData._wallet.shown)
            pop._pieModeBtn.click()
            assert(not pop._wealth:IsShown() and pop._wallet:IsShown() and pop._assets:IsShown())
        """)

    def test_orders_reuse_existing_net_worth_valuation(self):
        self.lua.execute("""
            AM.region.ownedOrders = {
                Alice = { { char="Alice", itemID=1, qty=2, totalPrice=500, t=5000 } },
                Bob = { { char="Bob", itemID=3, qty=1, totalPrice=200, t=5000 } },
            }
            local rows = AM.Ledger.GetCharacterAssetBreakdown()
            local sum = 0
            for _, row in ipairs(rows) do sum = sum + (row.orders or 0) end
            local nw = AM.Ledger.GetNetWorthBreakdown(305)
            assert(sum == 380 and nw.ordersTotal == sum)
        """)

    def test_liquidity_tab_three_way_split_and_per_alt_ratios(self):
        self.lua.execute("""
            AM.region.ownedOrders = {
                Alice = { { char = "Alice", itemID = 1, qty = 1, totalPrice = 100, t = 5000 } },
                Bob = {},
            }
            AM.Core.FormatDateAxis = function() return "12/06" end
            local liqHistorySeen, liqHorizonSeen = nil, nil
            local origCreate = AM.Chart.Create
            AM.Chart.Create = function(...)
                local c = origCreate(...)
                c.SetLiquidity = function(_, pts, h) liqHistorySeen, liqHorizonSeen = pts, h end
                return c
            end
            AM.Ledger.GetNetWorthBreakdown = function(total)
                return {
                    total = total + 600 + 95,
                    assetsTotal = total,
                    walletTotal = 600,
                    ordersTotal = 95,
                    charCount = 3,
                    history = {
                        { t = 86400, wallet = 300, assets = 600, orders = 100, total = 1000 },
                        { t = 100000, wallet = 600, assets = 305, orders = 95, total = 1000 },
                    },
                }
            end
            AM.UI.Refresh = function() tabs.ASSETS.refresh(panel) end
            panel = tabs.ASSETS.build(UIParent)
            panel._piBtn.click()
            local pop = panel._piePopout
            assert(not pop._liquidity:IsShown())
            pop._liquidityModeBtn.click()
            assert(pop._liquidity:IsShown() and not pop._wallet:IsShown() and not pop._assets:IsShown() and not pop._wealth:IsShown())
            local liq = pop._liquidity
            assert(#liq._pie._pixels > 0)
            assert(liq._headline.text:find("LIQUID 60.0%%") and liq._headline.text:find("NON%-LIQ 40.0%%"))
            assert(liq._legWallet.text:find("600c %(60.0%%%)"))
            assert(liq._legAssets.text:find("305c %(30.5%%%)"))
            assert(liq._legOrders.text:find("95c %(9.5%%%)"))
            assert(liq._legNonLiq.text:find("400c %(40.0%%%)"))
            assert(liq._barWallet.shown and liq._barAssets.shown and liq._barOrders.shown)
            assert(liqHistorySeen and #liqHistorySeen == 2 and liqHorizonSeen == "30D")
            -- Alice: 500 wallet + 210 assets + 95 orders = 805 (62% Liq)
            -- Bob: 100 wallet + 95 assets + 0 orders = 195 (51% Liq)
            assert(liq._rows[1]._name.text:find("^Alice") and liq._rows[1]._pct.text == "62% Liq")
            assert(liq._rows[2]._name.text:find("^Bob") and liq._rows[2]._pct.text == "51% Liq")
            tooltipLines = {}
            liq._rows[1]._tooltip(liq._rows[1])
            local tipBlob = table.concat(tooltipLines, " ")
            assert(tipBlob:find("Liquid %(Wallet%): 500c") and tipBlob:find("Non%-Liquid Total: 305c"))
            pop._pieModeBtn.click()
            assert(not pop._liquidity:IsShown() and pop._wallet:IsShown() and pop._assets:IsShown())
        """)

    def test_chart_set_liquidity_renders_points(self):
        self.lua.execute("""
            AM.Core.FormatDateAxis = function(t) return "D" .. tostring(t) end
            AM.Core.FormatTimeShort = function(t) return "T" .. tostring(t) end
            AM.Core.FormatQty = function(q) return tostring(q) end
        """)
        self.lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Chart.lua").read_text(encoding="utf-8"),
        )
        self.lua.execute("""
            local chart = AM.Chart.Create(UIParent)
            chart:SetSize(390, 158)
            chart:SetLiquidity({
                { t = 1, wallet = 250, assets = 500, orders = 250, total = 1000 },
                { t = 2, wallet = 750, assets = 200, orders = 50, total = 1000 },
            }, "30D")
            assert(#chart._points == 2)
            assert(chart._points[1].kind == "LIQUIDITY")
            assert(math.abs(chart._points[1].wPct - 25) < 0.01)
            assert(math.abs(chart._points[1].nonLiqPct - 75) < 0.01)
            assert(math.abs(chart._points[2].wPct - 75) < 0.01)
            assert(math.abs(chart._points[2].oPct - 5) < 0.01)
        """)


if __name__ == "__main__":
    unittest.main()
