"""Lua 5.1 unit tests for Azeroth Meteorology 3.0-C Quant Charts & Market Intelligence:
- Compact 10-tier Ask Order Book Ladder (Scanner.BuildCompactLadder)
- Horizon fallback honesty flag & median-based seasonality (Stats.SliceHorizon, Stats.Analyze)
- 2D Weekday x Time-of-Day Median Heatmap (Stats.BuildTidesHeatmap)
- Order Book Depth & Wall Buyout Calculator (Stats.GetDepthProfile)
- Sector Indices (ORE, HERB, STASH, ALL + Macro AH volume) & epoch caching
- Chart.lua plain-English legend (Avg Cost, Breakeven +5%, [Buy]/[Sell]) + TIDES & DEPTH rendering
"""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class V3QuantChartsTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            time = os.time
            date = os.date
            STANDARD_TEXT_FONT = "Fonts\\\\FRIZQT__.TTF"
            hooksecurefunc = function() end
            GetCursorPosition = function() return 0, 0 end
            C_Timer = { After = function() end, NewTimer = function() return { Cancel = function() end } end }
            C_Item = {
                GetItemInfoInstant = function(id)
                    -- 2772 = Iron Ore (7,7), 2775 = Silver Ore (7,7), 13463 = Dreamfoil (7,9), 4306 = Silk Cloth (7,5)
                    if id == 2772 or id == 2775 then return id, "Trade Goods", "Metal & Stone", "", 100, 7, 7 end
                    if id == 13463 then return id, "Trade Goods", "Herb", "", 101, 7, 9 end
                    if id == 4306 then return id, "Trade Goods", "Cloth", "", 102, 7, 5 end
                    return id, "Misc", "Other", "", 103, 15, 0
                end,
            }

            local function makeObj()
                local o = { _shown = true, _text = "" }
                function o:Show() self._shown = true end
                function o:Hide() self._shown = false end
                function o:IsShown() return self._shown end
                function o:ClearAllPoints() end
                function o:SetPoint() end
                function o:SetSize() end
                function o:SetWidth() end
                function o:SetHeight() end
                function o:SetThickness() end
                function o:SetColorTexture() end
                function o:SetStartPoint() end
                function o:SetEndPoint() end
                function o:SetFont() end
                function o:SetTextColor() end
                function o:SetJustifyH() end
                function o:SetJustifyV() end
                function o:SetWordWrap() end
                function o:SetText(t) self._text = tostring(t or "") end
                function o:GetText() return self._text end
                function o:GetStringWidth() return #self._text * 6 end
                function o:GetStringHeight() return 12 end
                return o
            end

            CREATED_LABELS = {}
            CreateFrame = function()
                local f = makeObj()
                f._w = 600
                f._h = 260
                function f:RegisterEvent() end
                function f:SetScript(k, fn) self["_script_" .. k] = fn end
                function f:SetBackdrop() end
                function f:SetBackdropColor() end
                function f:SetBackdropBorderColor() end
                function f:EnableMouse() end
                function f:SetFrameStrata() end
                function f:GetWidth() return self._w end
                function f:GetHeight() return self._h end
                function f:GetEffectiveScale() return 1 end
                function f:GetLeft() return 0 end
                function f:GetBottom() return 0 end
                function f:IsMouseOver() return false end
                function f:CreateLine() return makeObj() end
                function f:CreateTexture() return makeObj() end
                function f:CreateFontString()
                    local lbl = makeObj()
                    table.insert(CREATED_LABELS, lbl)
                    return lbl
                end
                return f
            end

            now = os.time()
            AM = {
                COALESCE_WINDOW = 900,
                INDEX_KEY = "MACRO_INDEX",
                _subs = {},
                Subscribe = function(fn) table.insert(AM._subs, fn) end,
                Notify = function(ev, ...)
                    for _, fn in ipairs(AM._subs) do fn(ev, ...) end
                end,
                settings = { ignoredSell = {} },
                db = { itemCache = {} },
                Core = {
                    GetWatchlist = function() return AM.region.watchlist or {} end,
                    GetItemInfo = function(id) return "Item #" .. tostring(id), nil, 1, 20, 1, "", "", 20, "", 123, 100 end,
                    GetItemIcon = function() return 123 end,
                    FormatQty = function(q) return tostring(q or 0) end,
                    FormatGold = function(c) return tostring(math.floor((c or 0) + 0.5)) .. "c" end,
                    FormatDateAxis = function(t) return os.date("%m/%d", t) end,
                    FormatTimeShort = function(t) return os.date("%m/%d %H:%M", t) end,
                    GetRealmSampleTime = function(st, cached, pulses, i, n)
                        if st.ts and st.ts[i] then return st.ts[i] end
                        return now - ((n - i) * 3600)
                    end,
                    IsExcludedHistoryPoint = function() return false end,
                    BuildMacroIndexHistory = function()
                        return {
                            { t = now - 7200, min = 100.0, med = 100.0, qty = 3 },
                            { t = now - 3600, min = 106.0, med = 106.0, qty = 3 },
                            { t = now - 300,  min = 112.0, med = 112.0, qty = 3 },
                        }
                    end,
                },
                region = {
                    watchlist = { [2772] = { id = 2772, name = "Iron Ore" } },
                    history = {},
                    realmLatest = {},
                    realmStats = {},
                    macroPulses = {
                        { t = now - 7100, auctions = 4200, items = 1100 },
                        { t = now - 3500, auctions = 4850, items = 1180 },
                        { t = now - 250,  auctions = 5100, items = 1220 },
                    },
                    assets = {
                        ["Vigil"] = { bags = { [2772] = 200 }, bank = { [13463] = 50 } },
                    },
                },
            }
        """)
        for fname in ("Stats.lua", "Scanner.lua", "Chart.lua"):
            src = (ROOT / fname).read_text(encoding="utf-8")
            self.lua.execute(f"local fn = assert(loadstring([========[{src}]========], '{fname}')); fn('AzerothMeteorology', AM)")

    def test_build_compact_ladder_sorts_merges_and_caps_at_10(self):
        res = self.lua.execute("""
            local raw = {}
            -- Insert 12 distinct price tiers out of order, plus duplicate rows at tier 1 and tier 10
            for i = 12, 1, -1 do
                table.insert(raw, { p = i * 100, q = i * 10 })
            end
            table.insert(raw, { p = 100, q = 5 })   -- merges into tier 1 -> q = 15
            table.insert(raw, { p = 1000, q = 25 }) -- merges into tier 10 -> q = 125
            local lad = AM.Scanner.BuildCompactLadder(raw, 10)
            return #lad, lad[1].p, lad[1].q, lad[10].p, lad[10].q
        """)
        self.assertEqual(res, (10, 100, 15, 1000, 125))

    def test_horizon_fallback_flag_and_median_seasonality(self):
        res = self.lua.execute("""
            -- Build 10 scans all from 5-10 days ago (so 24H window is empty -> fallback!)
            -- Include one massive 50x spike on one weekday to verify MEDIAN ignores the outlier.
            local baseDay = now - (10 * 86400)
            local samples = {}
            -- 4 distinct days x 3 samples each: normal prices around 1000c, one day has {1000, 1000, 50000} (median still 1000!)
            -- and another day has {1300, 1300, 1300} (true +30% peak!)
            for d = 0, 3 do
                local dayTs = baseDay + (d * 86400)
                local pList = (d == 0) and { 1000, 1000, 50000 }
                    or ((d == 1) and { 1300, 1300, 1300 }
                    or ((d == 2) and { 800, 800, 800 } or { 1000, 1000, 1000 }))
                for k = 1, 3 do
                    table.insert(samples, { t = dayTs + (k * 3600), min = pList[k], qty = 50 })
                end
            end
            local an = AM.Stats.Analyze(samples, 1, 5)
            local day1Name = os.date("%a", baseDay + 86400)
            local day2Name = os.date("%a", baseDay + 2 * 86400)
            return an.horizonFallback, an.receipt, an.bestDay, day1Name, an.worstDay, day2Name
        """)
        fallback, receipt, best_day, exp_best, worst_day, exp_worst = res
        self.assertTrue(fallback)
        self.assertIn("0 in 24h", receipt)
        self.assertEqual(best_day, exp_best)
        self.assertEqual(worst_day, exp_worst)

    def test_tides_heatmap_identifies_best_buy_and_best_sell_cells(self):
        res = self.lua.execute("""
            -- Anchor to a known local timestamp so we control weekday & hour precisely
            local t0 = os.time({ year = 2026, month = 12, day = 6, hour = 8, min = 0, sec = 0 }) -- Sun Morning (wd=1, tod=2)
            local tPeak = os.time({ year = 2026, month = 12, day = 12, hour = 20, min = 0, sec = 0 }) -- Sat Prime (wd=7, tod=4)
            local tMid = os.time({ year = 2026, month = 12, day = 8, hour = 14, min = 0, sec = 0 }) -- Tue Aftn (wd=3, tod=3)
            local samples = {
                { t = t0,         min = 800 },
                { t = t0 + 900,   min = 820 },
                { t = tMid,       min = 1000 },
                { t = tMid + 900, min = 1000 },
                { t = tPeak,      min = 1350 },
                { t = tPeak + 900,min = 1400 },
            }
            local hm = AM.Stats.BuildTidesHeatmap(samples, false)
            return hm.totalSamples, hm.filledCells, hm.bestBuy.wdLabel, hm.bestBuy.todLabel, hm.bestSell.wdLabel, hm.bestSell.todLabel
        """)
        self.assertEqual(res, (6, 3, "Sun", "Morn", "Sat", "Prime"))

    def test_depth_profile_wall_buyout_calculator(self):
        res = self.lua.execute("""
            AM.region.realmLatest[2772] = {
                min = 1000, secondMin = 1050, qty = 250, listings = 12, t = now - 60,
                ladder = {
                    { p = 1000, q = 20 },  -- cum 20, cost 20,000
                    { p = 1050, q = 30 },  -- cum 50, cost 51,500 (avg 1030, BE 1085)
                    { p = 1400, q = 150 }, -- BIG WALL! Relisting 50x at 1399 -> floor(1399*0.95)*50 = 1329*50 = 66,450 -> +14,950 profit!
                    { p = 1500, q = 50 },
                },
            }
            local dp = AM.Stats.GetDepthProfile(2772)
            local t2 = dp.tiers[2]
            return dp.isFallback, dp.wallIdx, dp.bestScoopIdx, t2.cumQty, t2.cumCost, t2.avgBuy, t2.breakeven, t2.relistPrice, t2.estNetProfit
        """)
        is_fb, wall_idx, best_idx, cum_qty, cum_cost, avg_buy, be, relist_p, net_prof = res
        self.assertFalse(is_fb)
        self.assertEqual(wall_idx, 3)
        self.assertEqual(best_idx, 2)
        self.assertEqual(cum_qty, 50)
        self.assertEqual(cum_cost, 51500)
        self.assertEqual(avg_buy, 1030)
        self.assertEqual(be, 1085)  # ceil(1030 / 0.95) = ceil(1084.21) = 1085
        self.assertEqual(relist_p, 1399)
        self.assertEqual(net_prof, 14950)

    def test_sector_indices_and_macro_volume_attachment(self):
        res = self.lua.execute("""
            -- Populate Ore (2772, 2775) and Herb (13463) histories in realmStats
            AM.region.realmStats[2772] = { p = { 1000, 1200 }, ts = { now - 7200, now - 3600 }, q = { 100, 80 } }
            AM.region.realmStats[2775] = { p = { 2000, 2200 }, ts = { now - 7200, now - 3600 }, q = { 40, 30 } }
            AM.region.realmStats[13463] = { p = { 500, 400 },  ts = { now - 7200, now - 3600 }, q = { 60, 90 } }

            local allIdx = AM.Stats.BuildSectorIndexHistory("ALL")
            local oreIdx = AM.Stats.BuildSectorIndexHistory("ORE")
            local herbIdx = AM.Stats.BuildSectorIndexHistory("HERB")
            local stashIdx = AM.Stats.BuildSectorIndexHistory("STASH")

            -- Verify cache returns identical table reference until invalidated
            local oreCached = AM.Stats.BuildSectorIndexHistory("ORE")
            local sameRef = (oreIdx == oreCached)
            AM.Stats.InvalidateCaches()
            local oreFresh = AM.Stats.BuildSectorIndexHistory("ORE")
            local diffAfterInv = (oreIdx ~= oreFresh)

            return allIdx[#allIdx].auctions, #oreIdx, oreIdx[#oreIdx].min, oreIdx[#oreIdx].constituents,
                   herbIdx[#herbIdx].min, stashIdx[#stashIdx].min, sameRef, diffAfterInv
        """)
        auc, ore_n, ore_last, ore_const, herb_last, stash_last, same_ref, diff_after = res
        self.assertEqual(auc, 5100)
        self.assertEqual(ore_n, 2)
        self.assertAlmostEqual(ore_last, 115.0, places=1)  # avg of 120 and 110
        self.assertEqual(ore_const, 2)
        self.assertAlmostEqual(herb_last, 80.0, places=1)  # 400/500 * 100
        # Stash holds 200 Iron Ore (weight 200*1000=200k, ratio 120) + 50 Dreamfoil (weight 50*500=25k, ratio 80) -> ~115.56
        self.assertAlmostEqual(stash_last, 115.56, places=1)
        self.assertTrue(same_ref)
        self.assertTrue(diff_after)

    def test_chart_plain_english_legend_and_tides_depth_render(self):
        res = self.lua.execute("""
            local chart = AM.Chart.Create(CreateFrame())
            local samples = {
                { t = now - 7200, min = 1000, qty = 50 },
                { t = now - 3600, min = 1100, qty = 60 },
                { t = now - 300,  min = 1050, qty = 55 },
            }
            local an = AM.Stats.Analyze(samples, 7, 2)
            local ov = {
                avgCost = 1020,
                breakeven = 1074,
                fills = {
                    { t = now - 3500, unit = 1020, kind = "BUY", qty = 20 },
                    { t = now - 1000, unit = 1090, kind = "SALE", qty = 10 },
                },
            }
            chart:SetData(an, false, ov)
            local legendFound = ""
            for _, lbl in ipairs(CREATED_LABELS) do
                if lbl:IsShown() and lbl:GetText():find("Cheapest AH", 1, true) then
                    legendFound = lbl:GetText()
                end
            end

            -- Now switch to TIDES heatmap and check 28 hitRects
            chart:SetTides(AM.Stats.BuildTidesHeatmap(samples, false))
            local tidesRects = #chart._hitRects

            -- Now switch to DEPTH wall calculator and check ladder hitRects
            AM.region.realmLatest[2772] = {
                min = 1000, qty = 100, listings = 5, t = now - 20,
                ladder = { { p = 1000, q = 20 }, { p = 1200, q = 80 } },
            }
            chart:SetDepth(AM.Stats.GetDepthProfile(2772))
            local depthRects = #chart._hitRects

            return legendFound, tidesRects, depthRects
        """)
        legend, tides_rects, depth_rects = res
        self.assertIn("Avg Cost", legend)
        self.assertIn("Breakeven (+5%)", legend)
        self.assertIn("[Buy]", legend)
        self.assertIn("[Sell]", legend)
        self.assertNotIn("— BE|", legend)
        self.assertNotIn("[B]", legend)
        self.assertEqual(tides_rects, 28)
        self.assertEqual(depth_rects, 2)


if __name__ == "__main__":
    unittest.main()
