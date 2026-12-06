"""Focused Lua 5.1 regression checks for Market chart sample removal."""

from pathlib import Path
import unittest

from lupa import lua51


ROOT = Path(__file__).resolve().parent.parent


class ChartRemovalTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            AM = {}
            SlashCmdList = {}
            time = function() return 100000 end
            date = function(fmt) if fmt == "%w" or fmt == "%H" then return "0" end return "date" end
            local methods = {}
            function methods:RegisterEvent() end
            function methods:SetScript(name, fn) self.scripts[name] = fn end
            function methods:Show() self.shown = true end
            function methods:Hide() self.shown = false end
            function methods:IsShown() return self.shown end
            function methods:IsMouseOver() return true end
            function methods:GetWidth() return 500 end
            function methods:GetHeight() return 300 end
            function methods:GetLeft() return 0 end
            function methods:GetBottom() return 0 end
            function methods:GetEffectiveScale() return 1 end
            function methods:GetStringWidth() return 100 end
            function methods:GetStringHeight() return 30 end
            function methods:SetText(text) self.text = text; lastText = text end
            local function object()
                return setmetatable({ scripts = {} }, {
                    __index = function(_, key)
                        if key:sub(1, 1) == "_" then return nil end
                        if methods[key] then return methods[key] end
                        if key == "CreateLine" or key == "CreateTexture" or key == "CreateFontString" then
                            return function() return object() end
                        end
                        return function() end
                    end,
                })
            end
            createdFrames = {}
            CreateFrame = function(_, name)
                local frame = object()
                table.insert(createdFrames, frame)
                if name then _G[name] = frame end
                return frame
            end
            UIParent = object()
            GameTooltip = object()
            UISpecialFrames = {}
            tinsert = table.insert
            StaticPopupDialogs = {}
            StaticPopup_Show = function(name, text, _, data)
                pendingPopup = { name = name, text = text, data = data }
            end
            cursorX, cursorY = 0, 0
            GetCursorPosition = function() return cursorX, cursorY end
        """)
        for name in ("Core.lua", "Stats.lua", "Chart.lua"):
            source = (ROOT / name).read_text(encoding="utf-8")
            self.lua.execute("assert(loadstring(...))('AzerothMeteorology', AM)", source)
        self.lua.execute("""
            AM.region = {
                history = {}, realmStats = {}, realmLatest = {}, macroPulses = {},
                watchlist = {}, charWatchlists = {},
            }
            AM.settings = { sharedWatchlist = true }
        """)

    def test_exact_identity_backfill_and_other_items(self):
        self.lua.execute("""
            local region = AM.region
            local a = { t = 1000, min = 100, qty = 10 }
            local spike = { t = 2000, min = 1000, qty = 20 }
            local c = { t = 3000, min = 110, qty = 10 }
            local other = { t = 2000, min = 1000, qty = 99 }
            region.history[2838] = { a, spike, c }
            region.history[999] = { other }
            region.realmStats[2838] = { p = { 100, 1000, 110 }, ts = { 1000, 2000, 3000 }, q = { 10, 20, 10 } }
            region.realmLatest[2838] = { t = 3000, min = 110, qty = 10 }
            local updates = 0
            AM.Subscribe(function(event, itemID)
                if event == "HISTORY_UPDATED" and itemID == 2838 then updates = updates + 1 end
            end)
            assert(not AM.Core.RemoveHistoryPoint(region, 999, spike, 2000, 1000))
            assert(not AM.Core.RemoveHistoryPoint(region, 2838, spike, 2000, 999))
            assert(AM.Core.RemoveHistoryPoint(region, 2838, spike, 2000, 1000))
            assert(updates == 1 and #region.history[2838] == 2)
            assert(region.history[2838][1] == a and region.history[2838][2] == c)
            assert(region.history[999][1] == other and region.realmStats[2838].p[2] == 1000)
            assert(region.excludedHistory[2838][1] == spike)
            assert(AM.Core.SeedHistoryFromRealmStats(2838) == 0)
            assert(not AM.Core.RemoveHistoryPoint(region, 2838, spike, 2000, 1000))
            AM.Core.RecordSnapshot(2838, { t = 4000, min = 1000, qty = 15 })
            assert(#region.history[2838] == 3 and region.history[2838][3].t == 4000)
            assert(AM.Core.SeedHistoryFromRealmStats(999) == 0)
        """)

    def test_legacy_backfill_cache_median_and_basket(self):
        self.lua.execute("""
            local region = AM.region
            region.watchlist[2838] = { id = 2838 }
            region.macroPulses = { { t = 1000 }, { t = 2000 }, { t = 3000 } }
            region.realmStats[2838] = { p = { 100, 1000, 110 }, q = { 10, 10, 10 } }
            assert(AM.Core.SeedHistoryFromRealmStats(2838) == 3)
            local spike = region.history[2838][2]
            local before = AM.Core.BuildMacroIndexHistory()
            assert(#before == 3)
            assert(AM.Core.RemoveHistoryPoint(region, 2838, spike, 2000, 1000))
            assert(#AM.Core.BuildMacroIndexHistory() == 2)
            assert(AM.Core.SeedHistoryFromRealmStats(2838) == 0)
            region.history[2838] = {}
            AM.Stats.InvalidateCaches()
            local median, n = AM.Stats.GetRollingMedian(2838)
            assert(median == 105 and n == 2)
            region.realmStats[2838] = nil
            region.realmLatest[2838] = { t = 2000, min = 1000 }
            assert(AM.Core.SeedHistoryFromRealmStats(2838) == 0)
            region.realmLatest[2838] = { t = 4000, min = 1000 }
            assert(AM.Core.SeedHistoryFromRealmStats(2838) == 1)
        """)

    def test_cursor_hit_and_non_market_guards(self):
        self.lua.execute("""
            local chart = AM.Chart.Create(CreateFrame("Frame"))
            local a, b = { t = 1, min = 10 }, { t = 2, min = 20 }
            chart._points = { { x = 100, y = 100, sample = a }, { x = 101, y = 160, sample = b } }
            local chosen
            chart:SetPointRemoveHandler(function(sample) chosen = sample end)
            cursorX, cursorY = 101, 160
            chart.scripts.OnMouseUp(chart, "RightButton")
            assert(chosen == nil)
            AM.settings.chartPointDelete = true
            chart.scripts.OnMouseUp(chart, "RightButton")
            assert(chosen == b)
            chosen = nil
            cursorX, cursorY = 101, 130
            chart.scripts.OnMouseUp(chart, "RightButton")
            assert(chosen == nil)
            cursorX, cursorY = 100, 100
            chart.scripts.OnMouseUp(chart, "LeftButton")
            assert(chosen == nil)
            chart._isIndex = true
            chart.scripts.OnMouseUp(chart, "RightButton")
            assert(chosen == nil)
            chart._isIndex = false
            chart._cashflow = {}
            chart.scripts.OnMouseUp(chart, "RightButton")
            assert(chosen == nil)
        """)

    def test_breaker_defaults_presets_and_tooltip(self):
        self.lua.execute("""
            AzerothMeteorologyDB = nil
            AM.Core.InitDB()
            assert(AM.settings.chartPointDelete == false)
            AzerothMeteorologyDB = { settings = {} }
            AM.Core.InitDB()
            assert(AM.settings.chartPointDelete == false)
            AM.settings.chartPointDelete = true
            AM.Core.InitDB()
            assert(AM.settings.chartPointDelete == true)
            AM.settings.chartPointDelete = false
        """)
        source = (ROOT / "UI.lua").read_text(encoding="utf-8")
        self.lua.execute("assert(loadstring(...))('AzerothMeteorology', AM)", source)
        self.lua.execute("""
            AM.UI.OpenBreakerPanel()
            local panel = AzerothMeteorologyBreakerPanel
            local row
            for _, r in ipairs(panel._rows) do
                if r._def.key == "chartPointDelete" then row = r end
            end
            assert(row and row._on == false and row._def.default == false and row._def.minimal == false)
            assert(row._def.desc:find("confirming") and row._def.desc:find("full%-scan cache"))
            row.scripts.OnClick(row)
            assert(AM.settings.chartPointDelete == true and row._on == true)
            AM.Core.InitDB()
            assert(AM.settings.chartPointDelete == true)

            local buttons = {}
            for _, frame in ipairs(createdFrames) do
                if frame._label and frame._label.text then buttons[frame._label.text] = frame end
            end
            buttons.DEFAULTS.scripts.OnClick()
            assert(AM.settings.chartPointDelete == false)
            buttons["ALL ON"].scripts.OnClick()
            assert(AM.settings.chartPointDelete == true)
            buttons.MINIMAL.scripts.OnClick()
            assert(AM.settings.chartPointDelete == false)

            local chart = AM.Chart.Create(CreateFrame("Frame"))
            chart:SetPointRemoveHandler(function() end)
            chart._points = { { x = 100, y = 100, sample = { t = 1, min = 10 } } }
            cursorX, cursorY = 100, 100
            chart.scripts.OnEnter(chart)
            chart.scripts.OnUpdate(chart)
            assert(not lastText:find("Right%-click"))
            AM.settings.chartPointDelete = true
            chart.scripts.OnLeave(chart)
            chart.scripts.OnEnter(chart)
            chart.scripts.OnUpdate(chart)
            assert(lastText:find("Right%-click"))
        """)

    def test_long_view_analysis_and_stale_confirmation(self):
        self.lua.execute("""
            local region = AM.region
            local old = { t = 100000 - 29 * 86400, min = 100 }
            local spike = { t = 100000 - 14 * 86400, min = 1000 }
            local recent = { t = 100000 - 86400, min = 110 }
            region.history[2838] = { old, spike, recent }
            local before = AM.Stats.Analyze(AM.Core.GetHistory(2838), 30, 2)
            assert(before.n == 3 and before.maxPrice == 1000)
            local chart = AM.Chart.Create(CreateFrame("Frame"))
            chart:SetData(before, false)
            assert(#chart._points == 3 and chart._points[2].sample == spike)
            assert(AM.Core.RemoveHistoryPoint(region, 2838, spike, spike.t, spike.min))
            local after = AM.Stats.Analyze(AM.Core.GetHistory(2838), 30, 2)
            assert(after.n == 2 and after.maxPrice == 110)
            chart:SetData(after, false)
            assert(#chart._points == 2 and chart._points[1].sample == old and chart._points[2].sample == recent)
            assert(AM.Stats.Analyze(AM.Core.GetHistory(2838), 7, 2).n == 1)

            StaticPopupDialogs = {}
            AM.UI = { COLORS = {}, State = {}, RegisterTab = function() end }
            AM.settings.chartPointDelete = true
        """)
        source = (ROOT / "UI_Market.lua").read_text(encoding="utf-8")
        self.lua.execute("assert(loadstring(...))('AzerothMeteorology', AM)", source)
        self.lua.execute("""
            local region = AM.region
            local sample = region.history[2838][1]
            local data = { region = region, itemID = 2838, sample = sample, t = sample.t, price = sample.min }
            sample.min = 200
            local warning
            print = function(msg) warning = msg end
            StaticPopupDialogs.AZMET_REMOVE_CHART_POINT.OnAccept(nil, data)
            assert(warning and #region.history[2838] == 2)
            data.price = 200
            AM.settings.chartPointDelete = false
            warning = nil
            StaticPopupDialogs.AZMET_REMOVE_CHART_POINT.OnAccept(nil, data)
            assert(warning and #region.history[2838] == 2)
            AM.settings.chartPointDelete = true
            AM.region = { history = {} }
            warning = nil
            StaticPopupDialogs.AZMET_REMOVE_CHART_POINT.OnAccept(nil, data)
            assert(warning and #region.history[2838] == 2)
            AM.region = region
            StaticPopupDialogs.AZMET_REMOVE_CHART_POINT.OnAccept(nil, data)
            assert(#region.history[2838] == 1 and region.history[2838][1].min == 110)
        """)

    def test_restore_all_markets_confirmation_and_cache(self):
        source = (ROOT / "UI.lua").read_text(encoding="utf-8")
        self.lua.execute("assert(loadstring(...))('AzerothMeteorology', AM)", source)
        self.lua.execute("""
            local region = AM.region
            local other = { history = { [1] = {} }, excludedHistory = { [1] = { { t = 5, min = 5 } } } }
            local a = { t = 2000, min = 1000, qty = 20 }
            local b = { t = 1500, min = 700, qty = 12 }
            local duplicate = { t = 3000, min = 100, qty = 55 }
            local existing = { t = 3000, min = 100, qty = 9 }
            region.history[2838] = { { t = 1000, min = 100 }, a, existing }
            region.history[999] = { b, { t = 4000, min = 90 } }
            region.watchlist[2838] = {}
            region.realmLatest[2838] = { t = 3000, min = 100 }
            region.realmStats[2838] = { p = { 1000, 100 }, ts = { 2000, 3000 } }
            assert(AM.Core.RemoveHistoryPoint(region, 2838, a, a.t, a.min))
            assert(AM.Core.RemoveHistoryPoint(region, 999, b, b.t, b.min))
            table.insert(region.excludedHistory[2838], duplicate)
            region.excludedHistory[555] = { "invalid" }
            local before, count = AM.Stats.GetRollingMedian(2838)
            assert(before == 100 and count == 2)
            local notifications = 0
            AM.Subscribe(function(event) if event == "HISTORY_UPDATED" then notifications = notifications + 1 end end)
            AM.settings.chartPointDelete = false
            AM.UI.OpenBreakerPanel()
            local panel = AzerothMeteorologyBreakerPanel
            local row
            for _, r in ipairs(panel._rows) do
                if r._def.key == "chartPointDelete" then row = r end
            end
            assert(row._revert and row._on == false)
            row._revert.scripts.OnClick()
            assert(pendingPopup.name == "AZMET_RESTORE_CHART_POINTS")
            assert(#region.history[2838] == 2 and #region.history[999] == 1)
            local popup = StaticPopupDialogs.AZMET_RESTORE_CHART_POINTS
            AM.region = other
            popup.OnAccept(nil, pendingPopup.data)
            assert(#region.history[2838] == 2 and #other.excludedHistory[1] == 1)
            AM.region = region
            local getMarketKey = AM.Core.GetMarketKey
            AM.Core.GetMarketKey = function() return "changed-market" end
            popup.OnAccept(nil, pendingPopup.data)
            assert(#region.history[2838] == 2 and notifications == 0)
            AM.Core.GetMarketKey = getMarketKey
            popup.OnAccept(nil, pendingPopup.data)
            assert(notifications == 1)
            assert(#region.history[2838] == 3 and region.history[2838][2] == a and region.history[2838][3] == existing)
            assert(#region.history[999] == 2 and region.history[999][1] == b)
            assert(region.excludedHistory[2838] == nil and region.excludedHistory[999] == nil)
            assert(region.excludedHistory[555][1] == "invalid")
            assert(region.restoredHistoryDuplicates[2838][1] == duplicate)
            assert(#other.excludedHistory[1] == 1 and #other.history[1] == 0)
            assert(region.realmLatest[2838].min == 100 and #region.realmStats[2838].p == 2)
            local median, n = AM.Stats.GetRollingMedian(2838)
            assert(median == 100 and n == 3)
            local basket = AM.Core.BuildMacroIndexHistory()
            assert(#basket == 3)
            popup.OnAccept(nil, pendingPopup.data)
            assert(#region.history[2838] == 3 and notifications == 1)
        """)

    def test_restore_preserves_over_cap_and_invalid_history(self):
        self.lua.execute("""
            local region = AM.region
            local samples = {}
            for i = 1, AM.MAX_HISTORY do samples[i] = { t = i, min = i } end
            region.history[1] = samples
            local restored = { t = 0, min = 100, qty = 1 }
            region.excludedHistory = { [1] = { restored }, [2] = { { t = 8, min = 7 } } }
            region.history[2] = "unrecognized"
            local n, duplicate, skipped = AM.Core.RestoreExcludedHistory(region)
            assert(n == 1 and duplicate == 0 and skipped == 1)
            assert(#region.history[1] == AM.MAX_HISTORY + 1 and region.history[1][1] == restored)
            assert(region.history[2] == "unrecognized" and #region.excludedHistory[2] == 1)
            region.excludedHistory[3] = { [1] = { t = 1, min = 5 }, extra = "preserve" }
            n, duplicate, skipped = AM.Core.RestoreExcludedHistory(region)
            assert(n == 0 and skipped == 2 and region.excludedHistory[3].extra == "preserve")
        """)


if __name__ == "__main__":
    unittest.main()
