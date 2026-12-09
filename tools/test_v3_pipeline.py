"""Lua 5.1 unit tests for Azeroth Meteorology 3.0-D Cross-Alt Pipeline, Farm Route Optimizer & Mini-HUD:
- 3:1 Enchanting Essence split/combine arbitrage + Cross-Alt Craft/Smelt Arb + Make-vs-Buy Shopping List
- Multi-Alt Mail Routing Matrix (Logistics.ClassifyMailRoute, Get/SetMailRouteRecipient, GetMailLootItems)
- Mailbox & In-Transit Asset Tracking (Ledger.SnapshotMailboxItems, RecordSentMailInTransit, GetOwnedSummary)
- Field Farm Route Optimizer (2-opt non-crossing loop, RankedZoneRoutes, optional VigilanceDB PvP check)
- Optional Breaker-Gated Mini-HUD (UI_Hud.lua opt-in default OFF + CollectMetrics + Toggle)
"""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class V3PipelineTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            time = os.time
            date = os.date
            STANDARD_TEXT_FONT = "Fonts\\\\FRIZQT__.TTF"
            hooksecurefunc = function() end
            UnitName = function() return "Vigil" end
            ATTACHMENTS_MAX_RECEIVE = 12
            now = os.time()

            local function makeObj()
                local o = { _shown = false, _text = "" }
                function o:Show() self._shown = true end
                function o:Hide() self._shown = false end
                function o:IsShown() return self._shown end
                function o:ClearAllPoints() end
                function o:SetPoint() end
                function o:SetSize() end
                function o:SetWidth() end
                function o:SetHeight() end
                function o:SetFrameStrata() end
                function o:SetClampedToScreen() end
                function o:EnableMouse() end
                function o:SetMovable() end
                function o:RegisterForDrag() end
                function o:RegisterForClicks() end
                function o:SetBackdrop() end
                function o:SetBackdropColor() end
                function o:SetBackdropBorderColor() end
                function o:SetFont() end
                function o:SetJustifyH() end
                function o:SetText(t) self._text = tostring(t or "") end
                function o:GetText() return self._text end
                function o:GetStringWidth() return #self._text * 6 end
                function o:RegisterEvent() end
                function o:SetScript() end
                function o:CreateFontString() return makeObj() end
                return o
            end
            CreateFrame = function() return makeObj() end
            UIParent = makeObj()
            C_Timer = {
                After = function() end,
                NewTimer = function() return { Cancel = function() end } end,
                NewTicker = function() return { Cancel = function() end } end,
            }

            PRICES = {
                [10938] = 1000, -- Lesser Magic Essence (10s)
                [10939] = 4500, -- Greater Magic Essence (45s) -> Combine 3x10s=30s -> net 42.75s = +12.75s!
                [11174] = 3000, -- Lesser Nether Essence (30s)
                [11175] = 6000, -- Greater Nether Essence (60s) -> Split 1x60s -> 3x30s net 85.5s = +25.5s!
                [2772]  = 500,  -- Iron Ore (5s)
                [3575]  = 800,  -- Iron Bar (8s) -> Smelt 5s -> net 7.6s = +2.6s!
                [3857]  = 500,  -- Coal (5s)
                [3859]  = 2000, -- Steel Bar (20s) -> Iron Bar (8s) + Coal (5s) = 13s -> net 19s = +6s (and makeHint: smelt Iron Ore saves 3s!)
                [13463] = 2000, -- Dreamfoil
                [13444] = 8000, -- Major Mana Potion (knownCraft on AlchAlt)
            }
            C_Item = {
                GetItemInfoInstant = function(id)
                    if id == 2772 or id == 3575 then return id, "Trade Goods", "Metal & Stone", "", 100, 7, 7 end
                    if id == 13463 then return id, "Trade Goods", "Herb", "", 101, 7, 9 end
                    if id == 4306 then return id, "Trade Goods", "Cloth", "", 102, 7, 5 end
                    if id == 4234 then return id, "Trade Goods", "Leather", "", 103, 7, 6 end
                    if id == 10938 or id == 10939 then return id, "Trade Goods", "Enchanting", "", 104, 7, 12 end
                    return id, "Consumable", "Potion", "", 105, 0, 1
                end,
            }
            BAGS = {
                { id = 2772, qty = 20, name = "Iron Ore", q = 1, sp = 50 },
                { id = 13463, qty = 10, name = "Dreamfoil", q = 1, sp = 50 },
                { id = 4306, qty = 20, name = "Silk Cloth", q = 1, sp = 50 },
            }
            C_Container = {
                GetContainerNumSlots = function(bag) return (bag == 0) and #BAGS or 0 end,
                GetContainerItemID = function(bag, slot) return (bag == 0 and BAGS[slot]) and BAGS[slot].id or nil end,
                GetContainerItemInfo = function(bag, slot)
                    local b = (bag == 0) and BAGS[slot] or nil
                    return b and { stackCount = b.qty, isBound = false, isLocked = false } or nil
                end,
            }
            INBOX = {
                { itemID = 2772, itemName = "Iron Ore", qty = 40, cod = 0 },
                { itemID = 4306, itemName = "Silk Cloth", qty = 10, cod = 5000 }, -- COD skipped!
            }
            GetInboxNumItems = function() return #INBOX end
            GetInboxHeaderInfo = function(i)
                local m = INBOX[i]
                return nil, nil, "BankAlt", "Stuff", 0, m.cod or 0, 29
            end
            GetInboxItem = function(i, a)
                local m = INBOX[i]
                if a == 1 and m then return m.itemName, m.itemID, nil, m.qty end
                return nil
            end

            AM = {
                Subscribe = function() end,
                Notify = function() end,
                settings = { bankAlt = "VaultAlt", ignoredSell = {} },
                db = { itemCache = {} },
                Core = {
                    GetItemInfo = function(id)
                        local names = {
                            [10938] = "Lesser Magic Essence", [10939] = "Greater Magic Essence",
                            [11174] = "Lesser Nether Essence", [11175] = "Greater Nether Essence",
                            [2772] = "Iron Ore", [3575] = "Iron Bar", [3857] = "Coal", [3859] = "Steel Bar",
                            [13463] = "Dreamfoil", [13444] = "Major Mana Potion", [4306] = "Silk Cloth",
                        }
                        return names[id] or ("Item #" .. tostring(id)), nil, 1, 20, 1, "", "", 20, "", 123, 50
                    end,
                    GetItemIcon = function() return 123 end,
                    FormatGold = function(c) return tostring(c or 0) .. "c" end,
                    FormatQty = function(q) return tostring(q or 0) end,
                    GetBestKnownPrice = function(id) return PRICES[id] end,
                },
                region = {
                    assets = {
                        ["Vigil"]    = { bags = { [2772] = 10, [10938] = 6 }, bank = {} },
                        ["BankAlt"]  = { bags = {}, bank = {} },
                        ["AlchAlt"]  = { bags = { [13463] = 4 }, bank = {} },
                    },
                    wallets = { ["Vigil"] = 10000, ["BankAlt"] = 50000 },
                    ownedOrders = {
                        ["Vigil"] = {
                            { itemID = 2772, qty = 10, unitPrice = 900, priceKind = "buyout", name = "Iron Ore" }, -- undercut (mkt 500)
                        },
                    },
                    purchaseBasis = {},
                    ledger = { txs = {}, seenMail = {}, expired = {} },
                    knownCrafts = {
                        [13444] = {
                            name = "Major Mana Potion", prof = "Alchemy", crafter = "AlchAlt", outQty = 1,
                            reagents = { { id = 13463, qty = 2 } }, -- 2x Dreamfoil (40s) -> 80s AH (net 76s) = +36s!
                        },
                    },
                    nodePins = {
                        -- Crossing figure-8 square: (0.1,0.1) -> (0.9,0.9) -> (0.1,0.9) -> (0.9,0.1)
                        -- 2-opt MUST uncross it to perimeter ~3.2 instead of ~4.06!
                        [1434] = {
                            { x = 0.1, y = 0.1, cat = "ORE", name = "Iron Deposit", zone = "Stranglethorn Vale", veins = 2, drops = { [2772] = 6 } },
                            { x = 0.9, y = 0.9, cat = "ORE", name = "Iron Deposit", zone = "Stranglethorn Vale", veins = 2, drops = { [2772] = 6 } },
                            { x = 0.1, y = 0.9, cat = "ORE", name = "Iron Deposit", zone = "Stranglethorn Vale", veins = 2, drops = { [2772] = 6 } },
                            { x = 0.9, y = 0.1, cat = "ORE", name = "Iron Deposit", zone = "Stranglethorn Vale", veins = 2, drops = { [2772] = 6 } },
                        },
                        [1422] = {
                            { x = 0.2, y = 0.2, cat = "HERB", name = "Dreamfoil", zone = "Western Plaguelands", veins = 1, drops = { [13463] = 2 } },
                            { x = 0.3, y = 0.2, cat = "HERB", name = "Dreamfoil", zone = "Western Plaguelands", veins = 1, drops = { [13463] = 2 } },
                            { x = 0.25, y = 0.3, cat = "HERB", name = "Dreamfoil", zone = "Western Plaguelands", veins = 1, drops = { [13463] = 2 } },
                        },
                    },
                },
            }
            VigilanceDB = {
                sightings = {
                    { t = now - 600, zone = "Stranglethorn Vale" },
                    { t = now - 300, zone = "Stranglethorn Vale" },
                },
            }
        """)
        for fname in ("Stats.lua", "Ledger.lua", "CraftProfit.lua", "Logistics.lua", "RouteOptimizer.lua", "UI_Hud.lua"):
            src = (ROOT / fname).read_text(encoding="utf-8")
            self.lua.execute(f"local fn = assert(loadstring([========[{src}]========], '{fname}')); fn('AzerothMeteorology', AM)")

    def test_essence_and_cross_alt_craft_arbitrage_with_shopping_list(self):
        res = self.lua.execute("""
            local ess = AM.CraftProfit.GetEssenceArbitrage(100, 5)
            local all = AM.CraftProfit.GetAccountArbitrage({ minProfit = 100, minRoiPct = 5 })
            local hasCombine, hasSplit, hasPot, steelMakeSave = false, false, false, 0
            local potReady = 0
            for _, op in ipairs(all) do
                if op.actionTag == "3:1 COMBINE" and op.outItemID == 10939 then hasCombine = true end
                if op.actionTag == "1:3 SPLIT" and op.outItemID == 11174 then hasSplit = true end
                if op.kind == "CRAFT" and op.outItemID == 13444 then
                    hasPot = true
                    potReady = op.craftableAlts
                end
                if op.kind == "SMELT" and op.outItemID == 3859 then
                    for _, s in ipairs(op.shoppingList or {}) do
                        if s.id == 3575 and s.makeHint then
                            steelMakeSave = s.makeHint.savePerUnit
                        end
                    end
                end
            end
            return #ess, hasCombine, hasSplit, hasPot, potReady, steelMakeSave
        """)
        # 2 essence plays (Combine Magic + Split Nether), Pot ready 2x (AlchAlt holds 4 Dreamfoil / 2), Steel makeHint saves 300c/bar!
        self.assertEqual(res, (2, True, True, True, 2, 300))

    def test_multi_alt_mail_routing_matrix(self):
        res = self.lua.execute("""
            AM.Logistics.SetMailRouteRecipient("ore", "MinerAlt")
            AM.Logistics.SetMailRouteRecipient("herb", "AlchAlt")
            local rOre = AM.Logistics.GetMailRouteRecipient("ORE")
            local rCloth = AM.Logistics.GetMailRouteRecipient("CLOTH") -- falls back to bankAlt ("VaultAlt")
            local oreList = AM.Logistics.GetMailLootItems("ORE")
            local herbList = AM.Logistics.GetMailLootItems("HERB")
            local allList = AM.Logistics.GetMailLootItems("ALL")
            return rOre, rCloth, #oreList, oreList[1].id, #herbList, herbList[1].id, #allList
        """)
        self.assertEqual(res, ("MinerAlt", "VaultAlt", 1, 2772, 1, 13463, 3))

    def test_mailbox_and_in_transit_asset_tracking(self):
        res = self.lua.execute("""
            AM.Ledger.SnapshotMailboxItems()
            -- Send 5 Iron Ore in transit to BankAlt (known alt) and 5 to Stranger (ignored)
            local okAlt = AM.Ledger.RecordSentMailInTransit("BankAlt", { { itemID = 2772, qty = 5 } })
            local okStr = AM.Ledger.RecordSentMailInTransit("RandomStranger", { { itemID = 2772, qty = 5 } })
            local owned = AM.Ledger.GetOwnedSummary(2772)
            local silkOwned = AM.Ledger.GetOwnedSummary(4306) -- was COD mail -> should be nil!
            return okAlt, okStr, owned.total, owned.mailTotal, owned.text, (silkOwned == nil)
        """)
        ok_alt, ok_str, total, mail_tot, text, silk_nil = res
        self.assertTrue(ok_alt)
        self.assertFalse(ok_str)
        # Vigil bags=10 + Vigil inbox mail=40 + Vigil AH=10 + BankAlt in-transit mail=5 -> total=65, mailTotal=45!
        self.assertEqual(total, 65)
        self.assertEqual(mail_tot, 45)
        self.assertIn("BankAlt:5 mail", text)
        self.assertTrue(silk_nil)

    def test_farm_route_optimizer_2opt_loop_and_vigilance_pvp(self):
        res = self.lua.execute("""
            local stv = AM.RouteOptimizer.ComputeZoneLoop(1434, "ORE")
            local ranked = AM.RouteOptimizer.GetRankedZoneRoutes("ALL")
            return stv.nodeCount, stv.loopDist, stv.estLapValue, stv.pvpDanger.recentSightings, stv.pvpDanger.level,
                   #ranked, ranked[1].zoneName
        """)
        cnt, dist, lap_val, pvp_n, pvp_lvl, n_ranked, top_zone = res
        self.assertEqual(cnt, 4)
        # 4 corners of a 0.8x0.8 square: optimal uncrossed loop perimeter is exactly 3.2!
        self.assertAlmostEqual(dist, 3.2, places=3)
        # Each Iron Deposit has 6 Iron Ore / 2 veins = 3 * 500 = 1500c * 4 = 6000c
        self.assertEqual(lap_val, 6000)
        self.assertEqual(pvp_n, 2)
        self.assertEqual(pvp_lvl, "ACTIVE")
        self.assertEqual(n_ranked, 2)
        # WPL Dreamfoil: 3 nodes * (2 * 2000) = 12,000c > STV 6,000c -> WPL ranks #1!
        self.assertEqual(top_zone, "Western Plaguelands")

    def test_mini_hud_opt_in_default_and_metrics(self):
        res = self.lua.execute("""
            local before = (AM.settings.miniHud == true)
            local m = AM.Hud.CollectMetrics()
            local afterToggle = AM.Hud.Toggle()
            return before, afterToggle, m.farming, m.orderCount, m.undercutCount
        """)
        self.assertEqual(res, (False, True, False, 1, 1))


if __name__ == "__main__":
    unittest.main()
