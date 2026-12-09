"""Lua 5.1 unit tests for Azeroth Meteorology 3.0-B Live Trading Desk:
- Active Flips position book (GetActiveFlips, CloseFlipLot, breakeven, concentration)
- Price Chart Trade Overlays (GetItemTradeOverlay avgCost, breakeven, BUY/SALE fills)
- Live Undercut / LIFO Tie / Bait-Hold Order Advisor (EvaluateOrderStatus)
"""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class V3TradingDeskTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            time = os.time
            date = os.date
            hooksecurefunc = function() end
            CreateFrame = function()
                local f = {}
                function f:RegisterEvent() end
                function f:SetScript() end
                return f
            end
            C_Timer = { After = function() end, NewTimer = function() return { Cancel = function() end } end }
            now = os.time()
            PRICES = {
                [2772] = { min = 1000, secondMin = 1000, topPriceQty = 40, t = now - 30 }, -- Iron Ore: spiked to 10s!
                [13463] = { min = 400, secondMin = 400, topPriceQty = 80, t = now - 30 },  -- Dreamfoil: down to 4s
                [3575] = { min = 500, secondMin = 1100, topPriceQty = 1, t = now - 30 },   -- Iron Bar: 1u bait at 5s below 11s wall!
            }
            AM = {
                Subscribe = function() end,
                Notify = function() end,
                settings = { skipBait = true, sellDuration = 2, ignoredSell = { [7777] = true } },
                db = { itemCache = { [8888] = { cl = 4 }, [9999] = { cl = 2 } } },
                Core = {
                    GetItemInfo = function(id)
                        local names = {
                            [2772] = "Iron Ore", [13463] = "Dreamfoil", [3575] = "Iron Bar",
                            [7777] = "Keeper Ring", [8888] = "BoE Helm", [9999] = "Equipped Sword",
                        }
                        return names[id], nil, 1, 20, 1, "", "", 20, "", 123, 100
                    end,
                    GetCachedItemBasic = function(id) return nil end,
                    GetItemIcon = function() return 123 end,
                    FormatQty = function(q) return tostring(q) end,
                    FormatGold = function(c) return tostring(c) .. "c" end,
                    GetBestKnownPrice = function(id)
                        local r = PRICES[id]
                        if not r then return nil, nil end
                        return r.min, r
                    end,
                },
                Stats = {
                    GetRollingMedian = function(id) return 600 end,
                },
                region = {
                    assets = {
                        ["Vigil"] = { bags = { [2772] = 60, [7777] = 1, [8888] = 1 }, bank = { [2772] = 40, [13463] = 50 } },
                    },
                    ownedOrders = {
                        ["Vigil"] = {
                            { itemID = 2772, qty = 20, unitPrice = 1000, priceKind = "buyout", name = "Iron Ore" },
                        },
                    },
                    purchaseBasis = {
                        [2772] = {
                            id = 2772, nameKey = "iron ore",
                            openQty = 100, openCost = 40000, -- 4s avg
                            avgUnit = 400, lastUnit = 300, lastQty = 50, lastT = now - 86400,
                        },
                        [13463] = {
                            id = 13463, nameKey = "dreamfoil",
                            openQty = 50, openCost = 30000, -- 6s avg (underwater at 4s)
                            avgUnit = 600, lastUnit = 600, lastQty = 50, lastT = now - 172800,
                        },
                        [7777] = { -- Keeper (ignoredSell) -> MUST be hidden!
                            id = 7777, nameKey = "keeper ring", openQty = 1, openCost = 5000, avgUnit = 5000, lastUnit = 5000,
                        },
                        [8888] = { -- Unbound BoE Armor -> hidden in MATS ONLY, shown in ALL ITEMS!
                            id = 8888, nameKey = "boe helm", openQty = 1, openCost = 45000, avgUnit = 45000, lastUnit = 45000,
                        },
                        [9999] = { -- Equipped/Soulbound (0 in bags/bank/AH) -> MUST be hidden even in ALL ITEMS!
                            id = 9999, nameKey = "equipped sword", openQty = 1, openCost = 54000, avgUnit = 54000, lastUnit = 54000,
                        },
                    },
                    ledger = {
                        expired = { ["dreamfoil"] = { count = 3 } },
                        txs = {
                            { t = now - 86400, kind = "BUY", itemID = 2772, item = "Iron Ore", qty = 100, gross = 40000 },
                            { t = now - 3600, kind = "SALE", itemID = 2772, item = "Iron Ore", qty = 20, gross = 20000, net = 19000 },
                        },
                    },
                },
            }
        """)
        self.lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Ledger.lua").read_text(encoding="utf-8"),
        )

    def test_active_flips_position_book_and_close_lot(self):
        self.lua.execute("""
            local lots, tot = AM.Ledger.GetActiveFlips()
            assert(#lots == 2, "Expected 2 open flip lots, got " .. tostring(#lots))
            assert(tot.profitCount == 1 and tot.waterCount == 1, "1 profit lot, 1 underwater lot")
            -- Profit lot sorts first
            local iron = lots[1]
            assert(iron.id == 2772 and iron.status == "PROFIT", "Iron Ore is PROFIT and sorted first")
            assert(iron.avgCost == 400 and iron.lastUnit == 300, "Avg & Last Buy preserved")
            assert(iron.breakeven == 422, "Breakeven = ceil(400/0.95) = 422, got " .. tostring(iron.breakeven))
            assert(iron.stashedQty == 100 and iron.ahQty == 20, "Bags/bank vs AH split accurate")
            assert(iron.unrealizedProfit == (950 - 400) * 100, "Unrealized profit after 5% cut accurate")
            assert(iron.concentrationPct > 55 and iron.concentrationPct < 58, "Concentration % = 40k/70k = 57%")

            local df = lots[2]
            assert(df.id == 13463 and df.status == "WATER" and df.expired == 3, "Dreamfoil underwater with 3 expiries")

            -- ALL ITEMS mode reveals unbound BoE helm (8888), but STILL excludes Keeper (7777) & soulbound/0-owned (9999)
            local allLots = AM.Ledger.GetActiveFlips({ matsOnly = false })
            assert(#allLots == 3, "Expected 3 lots in ALL ITEMS mode (2 mats + 1 unbound BoE), got " .. tostring(#allLots))

            -- Manual CloseFlipLot removes it cleanly
            assert(AM.Ledger.CloseFlipLot(13463, "Dreamfoil") == true)
            local after = AM.Ledger.GetActiveFlips()
            assert(#after == 1 and after[1].id == 2772, "Closed lot removed from Active Flips")
        """)

    def test_trade_overlay_for_price_chart(self):
        self.lua.execute("""
            local ov = AM.Ledger.GetItemTradeOverlay(2772, "Iron Ore")
            assert(ov ~= nil, "Overlay built")
            assert(ov.avgCost == 400 and ov.lastBuy == 300 and ov.breakeven == 422, "Overlay cost/BE lines exact")
            assert(#ov.fills == 2, "Expected 2 personal fills (1 BUY, 1 SALE), got " .. tostring(#ov.fills))
        """)

    def test_order_undercut_lifo_and_bait_advisor(self):
        self.lua.execute("""
            -- 1) True undercut: listed 11s, market 10s
            local s1 = AM.Ledger.EvaluateOrderStatus({ itemID = 2772, name = "Iron Ore", qty = 20, unitPrice = 1100, priceKind = "buyout" })
            assert(s1.code == "UNDERCUT" and s1.severity == 3, "True undercut detected")

            -- 2) LIFO same-price tie: listed 20u at 10s, topPriceQty = 40u -> 20 other units share price
            local s2 = AM.Ledger.EvaluateOrderStatus({ itemID = 2772, name = "Iron Ore", qty = 20, unitPrice = 1000, priceKind = "buyout" })
            assert(s2.code == "SHARED" and s2.severity == 2 and s2.otherQty == 20, "LIFO shared-price tie detected")

            -- 3) Solo LIVE TOP: listed 40u at 10s, topPriceQty = 40u -> all units at min are yours
            local s3 = AM.Ledger.EvaluateOrderStatus({ itemID = 2772, name = "Iron Ore", qty = 40, unitPrice = 1000, priceKind = "buyout" })
            assert(s3.code == "TOP" and s3.label == "LIVE TOP", "Solo live top detected")

            -- 4) Bait trap under real wall: listed 11s, 1u bait at 5s while secondMin = 11s -> BAIT (HOLD)
            local s4 = AM.Ledger.EvaluateOrderStatus({ itemID = 3575, name = "Iron Bar", qty = 10, unitPrice = 1100, priceKind = "buyout" })
            assert(s4.code == "BAIT" and s4.severity == 1, "Bait undercut safely flagged as HOLD")
        """)


if __name__ == "__main__":
    unittest.main()
