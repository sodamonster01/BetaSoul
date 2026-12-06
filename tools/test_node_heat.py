"""Lua 5.1 checks for map heat and independent node indicators."""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class NodeHeatTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            AM = {
                db = { showFarmHeat = true },
                settings = { showNodeMap = true, nodeMapMode = "ALL" },
                region = { nodePins = { [2] = { { name = "Copper Vein", zone = "Zone", x = 0.5, y = 0.5 } } } },
                MobLoot = {},
                Notify = function() end,
                Subscribe = function(fn) subscriber = fn end,
            }
            AM.MobLoot.GetZoneHeatMap = function(id)
                return { { mapID = id, cx = 0.5, cy = 0.5, dampedCopperPerHr = 10000 } }, 10000
            end
            local function object(parent)
                local obj = { parent = parent, shown = true, scripts = {}, children = {} }
                function obj:IsShown() return self.shown end
                function obj:Show() self.shown = true end
                function obj:Hide() self.shown = false end
                function obj:SetScript(key, fn) self.scripts[key] = fn end
                function obj:HookScript(key, fn) self.scripts[key] = fn end
                function obj:CreateTexture() return object(self) end
                function obj:CreateFontString() return object(self) end
                function obj:GetWidth() return 1000 end
                function obj:GetHeight() return 700 end
                setmetatable(obj, { __index = function(t, key)
                    if key:sub(1,1) == "_" then return nil end
                    return function() end
                end })
                return obj
            end
            CreateFrame = function(_, name, parent)
                local obj = object(parent)
                if parent then parent.children[#parent.children + 1] = obj end
                if name then _G[name] = obj end
                return obj
            end
            local canvas = object()
            WorldMapFrame = object()
            WorldMapFrame.GetCanvas = function() return canvas end
            WorldMapFrame.GetMapID = function() return mapID end
            WorldMapFrame.OnMapChanged = function() end
            WorldMapFrame.ScrollContainer = WorldMapFrame
            mapID = 1
            C_Map = {
                GetMapInfo = function(id) return { mapType = id == 1 and 2 or 3, name = "Map" } end,
                GetMapRectOnMap = function() return 0.1, 0.3, 0.1, 0.3 end,
            }
            C_Timer = { After = function(_, fn) fn() end }
            hooksecurefunc = function(frame, key, hook)
                local previous = frame[key]
                frame[key] = function(...) previous(...); hook(...) end
            end
        """)
        self.lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "NodeMap.lua").read_text(encoding="utf-8"),
        )

    def test_continent_heat_toggle_and_independent_node_badges(self):
        self.lua.execute("""
            subscriber("DB_READY")
            AM.NodeMap.Refresh()
            local heat, nodes = AzMetFarmHeatOverlay, AzMetNodeMapOverlay
            local badge = nodes.children[1]
            assert(heat.shown and heat.children[1].shown)
            assert(badge and badge.shown)
            AzMetNodeMapToolbar._heatBtn.scripts.OnClick()
            assert(AM.db.showFarmHeat == false)
            assert(not heat.shown and not heat.children[1].shown)
            assert(badge.shown)
            mapID = 2
            WorldMapFrame:OnMapChanged()
            assert(not heat.shown and not heat.children[1].shown)
            mapID = 1
            WorldMapFrame:OnMapChanged()
            assert(not heat.shown and badge.shown)
            AzMetNodeMapToolbar._heatBtn.scripts.OnClick()
            assert(AM.db.showFarmHeat == true)
            assert(heat.shown and heat.children[1].shown and badge.shown)
            AM.db.showFarmHeat = false
            AM.NodeMap.Refresh()
            assert(not heat.shown and badge.shown)
        """)


if __name__ == "__main__":
    unittest.main()
