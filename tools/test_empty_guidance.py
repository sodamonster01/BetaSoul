"""Focused Lua 5.1 checks for inline empty-state guidance."""

import unittest

import test_chart_removal
import test_orders_sort


class EmptyGuidanceTests(unittest.TestCase):
    def test_orders_empty_to_populated_and_back(self):
        test = test_orders_sort.OrdersSortTests()
        test.setUp()
        test.lua.execute("""
            tabs.ORDERS.refresh(panel)
            assert(panel._ordersEmpty.shown)
            assert(panel._ordersEmpty.text:find("QUERY ORDERS", 1, true))
            AM.region.ownedOrders.Alice = {
                {char="Alice", name="Ore", qty=1, totalPrice=10, unitPrice=10, priceKind="buyout"},
            }
            tabs.ORDERS.refresh(panel)
            assert(not panel._ordersEmpty.shown)
            AM.region.ownedOrders.Alice = {}
            tabs.ORDERS.refresh(panel)
            assert(panel._ordersEmpty.shown)
        """)

    def test_watch_guidance_modes_and_population(self):
        test = test_chart_removal.ChartRemovalTests()
        test.setUp()
        test.lua.execute("""
            local color = {1, 1, 1, 1}
            local function obj()
                local o = { shown = false }
                return setmetatable(o, { __index = function(t, key)
                    if key == "SetShown" then return function(self, v) self.shown = v end end
                    if key == "SetActive" or key == "SetText" or key == "SetBackdropBorderColor" or key == "SetWidth" then
                        return function() end
                    end
                    if key == "GetWidth" then return function() return 212 end end
                    return function() end
                end })
            end
            AM.INDEX_KEY = -1
            AM.UI = {
                COLORS = { cyan=color, border=color }, State = {marketSideMode="WATCHLIST", selectedKey=-1},
                StyleBox = function() end, MakeButton = function() end,
                RegisterTab = function(_, build, refresh) refreshMarket = refresh end,
            }
            AM.Stats.GetActionableWeather = nil
            AM.Stats.GetFlipperDeals = function() return {} end
            AM.Scanner = { GetStatus = function() return {ahOpen = false} end }
            panel = {
                _watchEmpty=obj(), _horizonBtns={}, _tokenBtn=obj(), _wlScroll=obj(), _wlContent=obj(),
                _wlRows={}, _essRows={}, _flipRows={}, _deRows={},
            }
            panel._watchEmpty.SetShown = function(self, value)
                self.shown = value
                error("visibility checked")
            end
            panel._tokenBtn._val = obj()
        """)
        source = (test_chart_removal.ROOT / "UI_Market.lua").read_text(encoding="utf-8")
        test.lua.execute("assert(loadstring(...))('AzerothMeteorology', AM)", source)
        test.lua.execute("""
            local function check(expected)
                local ok, err = pcall(refreshMarket, panel)
                assert(not ok and err:find("visibility checked", 1, true), tostring(err))
                assert(panel._watchEmpty.shown == expected)
            end
            check(true)
            for _, mode in ipairs({"FLIPPER", "ESSENTIALS", "DESNIPE"}) do
                AM.UI.State.marketSideMode = mode
                check(false)
            end
            AM.UI.State.marketSideMode = "WATCHLIST"
            AM.region.watchlist[42] = {id=42, name="Ore"}
            check(false)
            AM.region.watchlist[42] = nil
            check(true)
        """)


if __name__ == "__main__":
    unittest.main()
