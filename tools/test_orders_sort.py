"""Focused Lua 5.1 tests for owned-order total sorting and price provenance."""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class OrdersSortTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            frames, tabs = {}, {}
            local function object()
                local o = { scripts = {}, shown = true, width = 700 }
                setmetatable(o, { __index = function(t, key)
                    if key:sub(1, 1) == "_" then return nil end
                    if key == "CreateFontString" or key == "CreateTexture" then
                        return function() return object() end
                    end
                    if key == "SetScript" then return function(self, k, v) self.scripts[k] = v end end
                    if key == "SetText" then return function(self, v) self.text = v end end
                    if key == "Show" then return function(self) self.shown = true end end
                    if key == "Hide" then return function(self) self.shown = false end end
                    if key == "SetShown" then return function(self, v) self.shown = v end end
                    if key == "IsShown" then return function(self) return self.shown end end
                    if key == "SetActive" then return function(self, v) self.active = v end end
                    if key == "GetWidth" then return function(self) return self.width end end
                    return function() end
                end })
                return o
            end
            CreateFrame = function() local f = object(); frames[#frames + 1] = f; return f end
            local color = { 1, 1, 1, 1 }
            AM = { region = { ownedOrders = {} }, settings = {}, Core = {}, Stats = {}, Scanner = {} }
            AM.Subscribe = function() end
            AM.Notify = function() end
            AM.Core.GetItemInfo = function(id) return "Item" .. id, nil, nil, nil, nil, nil, nil, nil, nil, 1 end
            AM.Core.GetItemIcon = function() return 1 end
            AM.Core.GetBestKnownPrice = function() return 10 end
            AM.Core.FormatGold = function(n) return tostring(n) .. "c" end
            AM.Scanner.GetStatus = function() return { ahOpen = true } end
            AM.UI = {
                COLORS = { panel=color, border=color, bg=color, cyan=color, text=color,
                           muted=color, emerald=color, amber=color, crimson=color },
                QUAL_COLORS = {}, State = {}, StyleBox = function() end,
                AttachTooltip = function() end, HideTooltip = function() end,
                RegisterTab = function(id, build, refresh) tabs[id] = { build = build, refresh = refresh } end,
                MakeButton = function(_, text, _, _, fn)
                    local b = object(); b.text = text; b.click = fn; b._label = object(); return b
                end,
            }
            AM.UI.Refresh = function() tabs.ORDERS.refresh(panel) end
            C_Timer = { After = function() end }
            GetRealmName = function() return "Realm" end
            UnitName = function() return "Alice" end
            time = function() return 100000 end
            date = function() return "capture date" end
            STANDARD_TEXT_FONT = "font"
            tooltip = {}
            GameTooltip = {
                SetOwner = function() end,
                AddLine = function(_, s) tooltip[#tooltip + 1] = s end,
                AddDoubleLine = function(_, a, b) tooltip[#tooltip + 1] = a .. " " .. b end,
                Show = function() end,
            }
        """)
        for name in ("Ledger.lua", "UI_Trade.lua"):
            self.lua.execute(
                "assert(loadstring(...))('AzerothMeteorology', AM)",
                (ROOT / name).read_text(encoding="utf-8"),
            )
        self.lua.execute("""
            AM.Ledger.GetCharKey = function() return "Alice" end
            panel = tabs.ORDERS.build(CreateFrame("Frame"))
        """)

    def test_sort_total_stable_unknown_last_and_no_mutation(self):
        self.lua.execute("""
            local a = {char="Alice", name="A", qty=10, unitPrice=2, totalPrice=20, auctionID=1}
            local b = {char="Alice", name="B", qty=1, unitPrice=9, totalPrice=9, auctionID=2}
            local c = {char="Alice", name="C", qty=2, unitPrice=10, totalPrice=20, auctionID=3}
            local d = {char="Alice", name="D", qty=1, auctionID=4}
            local e = {char="Alice", name="E", qty=1, totalPrice=0, auctionID=5}
            local f = {char="Alice", name="F", qty=1, totalPrice=0/0, auctionID=6}
            local list = {a,b,c,d,e,f}
            AM.region.ownedOrders.Alice = list
            panel._orderSortBtns.HIGH.click()
            assert(panel._rows[1]._orderData == a and panel._rows[2]._orderData == c)
            assert(panel._rows[3]._orderData == b and panel._rows[4]._orderData == d)
            assert(panel._rows[5]._orderData == e and panel._rows[6]._orderData == f)
            assert(panel._rows[1]._price.text == "Saved total?: 20c")
            assert(panel._rows[4]._price.text == "Saved total?: ?")
            assert(panel._summary.text:find("3 unknown", 1, true))
            panel._orderSortBtns.LOW.click()
            assert(panel._rows[1]._orderData == b and panel._rows[2]._orderData == a)
            assert(panel._rows[3]._orderData == c and panel._rows[4]._orderData == d)
            assert(list[1] == a and list[2] == b and list[3] == c and list[4] == d)
            panel._orderSortBtns.DEFAULT.click()
            assert(panel._rows[1]._orderData == a and panel._rows[2]._orderData == b)
        """)

    def test_tied_names_remain_in_saved_order(self):
        self.lua.execute("""
            local one = {char="Alice", name="Same", totalPrice=50, auctionID=1}
            local two = {char="Alice", name="Same", totalPrice=50, auctionID=2}
            AM.region.ownedOrders.Alice = {one, two}
            for i = 1, 8 do
                panel._orderSortBtns.HIGH.click()
                assert(panel._rows[1]._orderData == one and panel._rows[2]._orderData == two)
            end
        """)

    def test_price_provenance_and_tooltip(self):
        self.lua.execute("""
            live = {
                {status=0,itemKey={itemID=1},quantity=10,buyoutAmount=3,auctionID=1},
                {status=0,itemKey={itemID=2},quantity=2,bidAmount=8,auctionID=2},
                {status=0,itemKey={itemID=3},quantity=1,auctionID=3},
            }
            C_AuctionHouse = {
                GetNumOwnedAuctions = function() return #live end,
                GetOwnedAuctionInfo = function(i) return live[i] end,
            }
            local eventFrame = frames[1]
            eventFrame.scripts.OnEvent(eventFrame, "OWNED_AUCTIONS_UPDATED")
            local list = AM.region.ownedOrders.Alice
            assert(list[1].totalPrice == 30 and list[1].priceKind == "buyout")
            assert(list[2].totalPrice == 16 and list[2].priceKind == "bid")
            assert(list[3].totalPrice == 0 and list[3].priceKind == nil)
            tabs.ORDERS.refresh(panel)
            assert(panel._rows[1]._price.text == "Buyout total: 30c")
            assert(panel._rows[2]._price.text == "Bid total: 16c")
            assert(panel._rows[2]._status.text == "PRICE ?")
            tooltip = {}
            panel._rows[2].scripts.OnEnter(panel._rows[2])
            local lines = table.concat(tooltip, "|")
            assert(lines:find("Saved Bid / unit: 8c", 1, true))
            assert(lines:find("Saved total for row: 16c", 1, true))
            assert(lines:find("may be stale", 1, true))
            assert(lines:find("Captured:", 1, true))
        """)


if __name__ == "__main__":
    unittest.main()
