"""Lua 5.1 unit tests for Azeroth Meteorology Modular Tabs & Experience Presets:
- Brand-new vs existing DB detection for first-run Welcome Preset Bar
- LITE (Market/Sell/Orders), STANDARD (6 tabs), ADVANCED (All 8), and CUSTOM detection
- Individual tab hide/show, active-tab fallback, and last-tab safety guard
- Corrupted all-hidden SavedVariables recovery
- Hidden-tab navigation guard and /am welcome preview banner
"""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class ModularTabsTests(unittest.TestCase):
    def _build_env(self, existing_db=False):
        lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        init_db_lua = "AzerothMeteorologyDB = { schemaVersion = 1, regions = { LOCAL = {} } }" if existing_db else "AzerothMeteorologyDB = nil"
        lua.execute(f"""
            time = os.time
            date = os.date
            tinsert = table.insert
            UISpecialFrames = {{}}
            StaticPopupDialogs = {{}}
            STANDARD_TEXT_FONT = "Fonts\\\\FRIZQT__.TTF"
            UIParent = {{ GetWidth = function() return 1920 end, GetHeight = function() return 1080 end }}
            hooksecurefunc = function() end
            SlashCmdList = {{}}
            C_Timer = {{ After = function(_, fn) if fn then fn() end end }}
            GetCurrentRegionName = function() return "US" end
            GetRealmName = function() return "TestRealm" end
            UnitFactionGroup = function() return "Alliance" end
            UnitName = function() return "Vaehl" end
            UnitClass = function() return "Warrior", "WARRIOR" end
            UnitLevel = function() return 60 end
            GetTime = function() return 100 end
            InCombatLockdown = function() return false end
            GameTooltip = {{
                SetOwner = function() end,
                AddLine = function() end,
                AddDoubleLine = function() end,
                Show = function() end,
                Hide = function() end,
                IsOwned = function() return false end,
            }}

            PRINTED = {{}}
            print = function(msg) table.insert(PRINTED, tostring(msg)) end

            local function makeWidget()
                local w = {{ _shown = true, _scripts = {{}} }}
                function w:Show() self._shown = true; if self._scripts.OnShow then self._scripts.OnShow(self) end end
                function w:Hide() self._shown = false; if self._scripts.OnHide then self._scripts.OnHide(self) end end
                function w:SetShown(v) if v then self:Show() else self:Hide() end end
                function w:IsShown() return self._shown end
                function w:SetScript(ev, fn) self._scripts[ev] = fn end
                function w:HookScript(ev, fn) self._scripts[ev] = fn end
                function w:Click() if self._scripts.OnClick then self._scripts.OnClick(self) end end
                function w:CreateFontString() return makeWidget() end
                function w:CreateTexture() return makeWidget() end
                function w:GetWidth() return 860 end
                function w:GetHeight() return 540 end
                function w:GetFrameLevel() return 1 end
                setmetatable(w, {{ __index = function(self, k)
                    if type(k) == "string" and k:sub(1, 1) == "_" then return nil end
                    return function() return self end
                end }})
                return w
            end
            CreateFrame = function() return makeWidget() end

            {init_db_lua}

            AM = {{}}
            local subs = {{}}
            AM.Subscribe = function(fn) table.insert(subs, fn) end
            AM.Notify = function(ev, a)
                for _, fn in ipairs(subs) do fn(ev, a) end
            end
        """)
        for fname in ("Core.lua", "UI.lua"):
            src = (ROOT / fname).read_text(encoding="utf-8")
            lua.execute(f"local fn = assert(loadstring([========[{src}]========], '{fname}')); fn('AzerothMeteorology', AM)")

        lua.execute("""
            AM.Core.InitDB()
            AM.Scanner = { GetStatus = function() return { statusText = "AH CLOSED", fullScanning = false } end }
            AM.Ledger = { QueryOwnedOrders = function() end }
            AM.Logistics = { ApplyBreakers = function() end }
            AM.CraftProfit = { ApplyBreaker = function() end }
            AM.NodeMap = { Refresh = function() end }
            -- Register stub builders for all 8 tabs
            for _, td in ipairs(AM.UI.TAB_DEFS) do
                AM.UI.RegisterTab(td.key, function(parent) return CreateFrame("Frame", nil, parent) end, function() end)
            end
        """)
        return lua

    def test_brand_new_vs_existing_install_welcome_flag(self):
        lua_new = self._build_env(existing_db=False)
        lua_old = self._build_env(existing_db=True)
        new_seen, new_vis, new_preset = lua_new.execute("""
            return AM.settings.presetWelcomeSeen, #AM.UI.GetVisibleTabs(), AM.UI.GetActivePreset()
        """)
        old_seen, old_vis, old_preset = lua_old.execute("""
            return AM.settings.presetWelcomeSeen, #AM.UI.GetVisibleTabs(), AM.UI.GetActivePreset()
        """)
        self.assertEqual((new_seen, new_vis, new_preset), (False, 8, "ADVANCED"))
        self.assertEqual((old_seen, old_vis, old_preset), (True, 8, "ADVANCED"))

    def test_presets_lite_standard_advanced_and_custom(self):
        lua = self._build_env(existing_db=True)
        res = lua.execute("""
            AM.UI.OpenTab("MARKET")
            local p1, c1 = AM.UI.ApplyExperiencePreset("LITE")
            local liteTabs = table.concat(AM.UI.GetVisibleTabs(), ",")
            local liteActive = AM.UI.GetActivePreset()
            local liteBagPill = AM.settings.showBagPill
            local liteAutoScan = AM.settings.autoScanOnAH

            local p2, c2 = AM.UI.ApplyExperiencePreset("STANDARD")
            local stdTabs = table.concat(AM.UI.GetVisibleTabs(), ",")
            local stdActive = AM.UI.GetActivePreset()
            local stdBagPill = AM.settings.showBagPill

            -- Toggle one extra tab -> becomes CUSTOM
            AM.UI.SetTabVisible("KEEPERS", true)
            local customActive = AM.UI.GetActivePreset()

            local p3, c3 = AM.UI.ApplyExperiencePreset("ADVANCED")
            local advActive = AM.UI.GetActivePreset()
            return p1, c1, liteTabs, liteActive, liteBagPill, liteAutoScan,
                   p2, c2, stdTabs, stdActive, stdBagPill,
                   customActive, p3, c3, advActive
        """)
        self.assertEqual(res, (
            "LITE", 3, "MARKET,SELL,ORDERS", "LITE", False, True,
            "STANDARD", 6, "MARKET,SELL,GEAR,LEDGER,ASSETS,ORDERS", "STANDARD", True,
            "CUSTOM", "ADVANCED", 8, "ADVANCED"
        ))

    def test_last_tab_safety_rail_active_hop_and_corrupt_recovery(self):
        lua = self._build_env(existing_db=True)
        res = lua.execute("""
            AM.UI.OpenTab("SELL")
            AM.UI.ApplyExperiencePreset("LITE") -- MARKET, SELL, ORDERS
            -- Hide SELL while we're on SELL -> should hop to MARKET
            local ok1 = AM.UI.SetTabVisible("SELL", false)
            local activeAfterHide = AM.UI.State.activeTab
            -- Hide ORDERS -> only MARKET left
            local ok2 = AM.UI.SetTabVisible("ORDERS", false)
            -- Attempt to hide the last remaining tab (MARKET) -> MUST refuse!
            local ok3 = AM.UI.SetTabVisible("MARKET", false)
            local stillVis = table.concat(AM.UI.GetVisibleTabs(), ",")

            -- Hidden tab navigation guard returns false & stays on MARKET
            local navGear = AM.UI.NavigateToTab("GEAR")
            local afterNav = AM.UI.State.activeTab

            -- Corrupted SavedVariables (all 8 hidden) recovers MARKET automatically
            for _, td in ipairs(AM.UI.TAB_DEFS) do AM.settings.hiddenTabs[td.key] = true end
            local recovered = table.concat(AM.UI.GetVisibleTabs(), ",")
            return ok1, activeAfterHide, ok2, ok3, stillVis, navGear, afterNav, recovered
        """)
        self.assertEqual(res, (True, "MARKET", True, False, "MARKET", False, "MARKET", "MARKET"))

    def test_welcome_preview_and_breaker_modular_panel(self):
        lua = self._build_env(existing_db=True)
        res = lua.execute("""
            AM.UI.ShowPresetWelcome()
            local f = AM.UI.GetMainFrame()
            local shownBefore = f._welcomeBar:IsShown()

            -- Open Breaker Panel directly to MODULAR tab
            AM.UI.OpenBreakerPanel("MODULAR")

            -- Apply LITE via slash command /am preset lite -> clears welcome bar!
            SlashCmdList["AZEROTHMETEOROLOGY"]("preset lite")
            local shownAfter = f._welcomeBar:IsShown()
            local seenFlag = AM.settings.presetWelcomeSeen
            local activePreset = AM.UI.GetActivePreset()
            return shownBefore, shownAfter, seenFlag, activePreset
        """)
        self.assertEqual(res, (True, False, True, "LITE"))


if __name__ == "__main__":
    unittest.main()
