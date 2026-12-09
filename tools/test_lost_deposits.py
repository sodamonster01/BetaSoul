"""Lua 5.1 unit tests for Azeroth Meteorology Deposits Lost & Boomerang Tracker:
- Exact post-time deposit capture + consumption on EXPIRED and CANCELLED mailbox returns
- Partial-stack proration and same-mailbox duplicate-stack deduplication
- Vendor-price deposit fallback estimation when post wasn't captured
- Ledger.GetLostDepositsReport aggregation & COST/COUNT/RECENT sorting
- Stats.AnalyzeLedger lost-deposit deduction from net profit & cashflow buckets
"""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class LostDepositsTests(unittest.TestCase):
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
            ATTACHMENTS_MAX_RECEIVE = 12
            now = os.time()

            INBOX = {}
            GetInboxNumItems = function() return #INBOX end
            GetInboxHeaderInfo = function(i)
                local m = INBOX[i]
                return nil, nil, "Auction House", m.subject, m.money or 0, 0, m.daysLeft or 29.5
            end
            GetInboxInvoiceInfo = function() return nil end
            GetInboxItem = function(i, a)
                local m = INBOX[i]
                if a == 1 and m and m.itemID then
                    return m.itemName, m.itemID, nil, m.qty or 1
                end
                return nil
            end

            AM = {
                Subscribe = function() end,
                Notify = function() end,
                settings = { sellDuration = 2 }, -- 24h -> 30% vendor price
                db = { itemCache = {} },
                Core = {
                    GetWatchlist = function() return {} end,
                    GetItemInfo = function(id)
                        if id == 2772 then return "Iron Ore", nil, 1, 20, 1, "", "", 20, "", 101, 50 end
                        if id == 5555 then return "Heavy BoE Axe", nil, 2, 40, 35, "", "", 1, "", 102, 10000 end -- 1g vendor -> 30s 24h dep
                        return "Item #" .. tostring(id), nil, 1, 1, 1, "", "", 1, "", 100, 0
                    end,
                    GetItemIcon = function(id) return (id == 2772) and 101 or 102 end,
                    GetBestKnownPrice = function(id)
                        if id == 2772 then return 600 end
                        if id == 5555 then return 25000 end
                        return nil
                    end,
                    FormatGold = function(c) return tostring(c or 0) .. "c" end,
                    FormatQty = function(q) return tostring(q or 0) end,
                },
                region = {
                    ledger = {
                        txs = {},
                        seenMail = {},
                        expired = {},
                    },
                },
            }
            UnitName = function() return "Vigil" end
        """)
        for fname in ("Stats.lua", "Ledger.lua"):
            src = (ROOT / fname).read_text(encoding="utf-8")
            self.lua.execute(f"local fn = assert(loadstring([========[{src}]========], '{fname}')); fn('AzerothMeteorology', AM)")

    def test_exact_and_estimated_boomerang_capture_and_dedupe(self):
        res = self.lua.execute("""
            -- Post 40x Iron Ore with exact 800c deposit, then 20x expires (should prorate to 400c exact!)
            AM.Ledger.RecordPostedDeposit(2772, "Iron Ore", 40, 800, 2)
            -- Post Heavy BoE Axe with exact 6000c (48h) deposit, then user cancels it
            AM.Ledger.RecordPostedDeposit(5555, "Heavy BoE Axe", 1, 6000, 3)

            -- Inbox has: 2 identical expired Iron Ore (20) mails + 1 cancelled Heavy BoE Axe
            -- (2nd Iron Ore has no remaining postedDeps -> falls back to vendor estimate: 50 * 20 * 0.30 = 300c)
            INBOX = {
                { subject = "Auction expired: Iron Ore (20)", itemID = 2772, itemName = "Iron Ore", qty = 20, daysLeft = 29.5 },
                { subject = "Auction expired: Iron Ore (20)", itemID = 2772, itemName = "Iron Ore", qty = 20, daysLeft = 29.5 },
                { subject = "Auction cancelled: Heavy BoE Axe", itemID = 5555, itemName = "Heavy BoE Axe", qty = 1, daysLeft = 29.4 },
            }
            AM.Ledger.ScanMailbox()
            -- Re-scan same mailbox: MUST NOT double-log anything!
            AM.Ledger.ScanMailbox()

            local ld = AM.region.ledger.lostDeposits
            local repCost = AM.Ledger.GetLostDepositsReport(30, "ALL", "COST")
            local repCnt  = AM.Ledger.GetLostDepositsReport(30, "ALL", "COUNT")
            return #ld, ld[1].deposit, ld[1].estimated, ld[2].deposit, ld[2].estimated,
                   ld[3].kind, ld[3].deposit, ld[3].estimated,
                   repCost.totalLost, repCost.totalCount, repCost.expiredCount, repCost.cancelledCount,
                   repCost.items[1].name, repCnt.items[1].name, AM.Ledger.GetExpiredCount("Iron Ore")
        """)
        self.assertEqual(res, (
            3, 400, False, 300, True,
            "CANCELLED", 6000, False,
            6700, 3, 2, 1,
            "Heavy BoE Axe", "Iron Ore", 2
        ))

    def test_analyze_ledger_deducts_lost_deposits_and_stays_backcompat(self):
        res = self.lua.execute("""
            local txs = {
                { t = now - 3600, char = "Vigil", kind = "SALE", item = "Iron Ore", qty = 10, gross = 10000, cut = 500, net = 9500 },
                { t = now - 1800, char = "Vigil", kind = "BUY",  item = "Iron Ore", qty = 10, gross = 5000, cut = 0, net = -5000 },
            }
            local lost = {
                { t = now - 900, char = "Vigil", kind = "EXPIRED", item = "Heavy BoE Axe", qty = 1, deposit = 1500 },
                { t = now - 600, char = "Alt",   kind = "CANCELLED", item = "Iron Ore", qty = 5, deposit = 300 },
            }
            local noLost = AM.Stats.AnalyzeLedger(txs, 7, "ALL")
            local withAll = AM.Stats.AnalyzeLedger(txs, 7, "ALL", lost)
            local withChar = AM.Stats.AnalyzeLedger(txs, 7, "Vigil", lost)
            return noLost.netProfit, noLost.totalDepositsLost,
                   withAll.netProfit, withAll.totalDepositsLost, withAll.boomerangCount, withAll.expiredCount, withAll.cancelledCount,
                   withChar.netProfit, withChar.totalDepositsLost, withChar.boomerangCount
        """)
        # Without lostDeposits: 9500 - 5000 = 4500
        # With ALL lostDeposits: 4500 - 1800 = 2700 (2 boomerangs: 1 exp, 1 canc)
        # With Vigil only: 4500 - 1500 = 3000 (1 boomerang)
        self.assertEqual(res, (4500, 0, 2700, 1800, 2, 1, 1, 3000, 1500, 1))

    def test_flip_profit_vs_boomerang_deposits_daily_buckets_and_chart(self):
        # Load Chart.lua with minimal frame/texture/line/fontstring stubs to verify real SetBoomerangVsFlip render
        self.lua.execute("""
            STANDARD_TEXT_FONT = "Fonts\\\\FRIZQT__.TTF"
            AM.Core.FormatDateAxis = function(ts) return os.date("%m/%d", ts or 0) end
            AM.Core.FormatTimeShort = function(ts) return os.date("%m/%d %H:%M", ts or 0) end
            local function makeObj()
                local o = {}
                local mt = { __index = function(self, k)
                    if type(k) == "string" and k:sub(1, 1) == "_" then return nil end
                    if k == "GetWidth" then return function() return 640 end end
                    if k == "GetHeight" then return function() return 140 end end
                    if k == "GetStringWidth" then return function() return 120 end end
                    if k == "GetStringHeight" then return function() return 24 end end
                    if k == "IsShown" then return function() return true end end
                    return function() return o end
                end }
                setmetatable(o, mt)
                return o
            end
            CreateFrame = function()
                local f = makeObj()
                f.CreateLine = function() return makeObj() end
                f.CreateTexture = function() return makeObj() end
                f.CreateFontString = function() return makeObj() end
                return f
            end
        """)
        src = (ROOT / "Chart.lua").read_text(encoding="utf-8")
        self.lua.execute(f"local fn = assert(loadstring([========[{src}]========], 'Chart.lua')); fn('AzerothMeteorology', AM)")

        res = self.lua.execute("""
            local day0 = math.floor(now / 86400) * 86400
            local d1 = day0 - 2 * 86400 + 3600 -- 2 days ago: flip only (+50000c)
            local d2 = day0 - 1 * 86400 + 3600 -- 1 day ago: flip (+30000c) + boomerang (-10000c)
            local d3 = day0 + 3600             -- today: boomerang only (-5000c on Alt)

            AM.region.ledger.txs = {
                { t = d1, char = "Vigil", kind = "SALE", item = "Iron Ore", qty = 20, realizedProfit = 50000 },
                { t = d2, char = "Vigil", kind = "SALE", item = "Iron Ore", qty = 10, realizedProfit = 30000 },
                { t = d2, char = "Vigil", kind = "BUY",  item = "Iron Ore", qty = 10, gross = 5000 },
            }
            AM.region.ledger.lostDeposits = {
                { t = d2, char = "Vigil", kind = "EXPIRED", item = "Heavy BoE Axe", qty = 1, deposit = 10000 },
                { t = d3, char = "Alt",   kind = "CANCELLED", item = "Iron Ore", qty = 5, deposit = 5000 },
            }

            local repAll = AM.Ledger.GetLostDepositsReport(7, "ALL", "COST")
            local repVigil = AM.Ledger.GetLostDepositsReport(7, "Vigil", "COST")

            local chart = AM.Chart.Create(CreateFrame())
            chart:SetBoomerangVsFlip(repAll.dailyBuckets, repAll)

            local b1, b2, b3 = repAll.dailyBuckets[1], repAll.dailyBuckets[2], repAll.dailyBuckets[3]
            return #repAll.dailyBuckets,
                   repAll.totalFlipProfit, repAll.totalLost, repAll.netAfterDeposits, math.floor(repAll.depositDragPct * 10 + 0.5),
                   b1.flipProfit, b1.depositsLost, b1.cumNet,
                   b2.flipProfit, b2.depositsLost, b2.dayNet, b2.cumNet,
                   b3.flipProfit, b3.depositsLost, b3.cumNet,
                   #repVigil.dailyBuckets, repVigil.totalFlipProfit, repVigil.totalLost,
                   #chart._points, chart._points[2].kind
        """)
        # totalFlipProfit = 80000, totalLost = 15000, netAfterDeposits = 65000, drag = 18.75% -> 188
        self.assertEqual(res, (
            3,
            80000, 15000, 65000, 188,
            50000, 0, 50000,
            30000, 10000, 20000, 70000,
            0, 5000, 65000,
            2, 80000, 10000,
            3, "BOOMERANG"
        ))


if __name__ == "__main__":
    unittest.main()
