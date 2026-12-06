"""Focused Lua 5.1 checks for Core.OpenItemToBuy AH reset & throttle handling."""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class OpenItemToBuyTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            AM = {}
            SlashCmdList = {}
            CreateFrame = function()
                return { RegisterEvent = function() end, SetScript = function() end }
            end
            timers = {}
            C_Timer = {
                After = function(delay, fn)
                    timers[#timers + 1] = { delay = delay, fn = fn }
                end,
            }
            function flushTimers()
                local batch = timers
                timers = {}
                for _, t in ipairs(batch) do t.fn() end
            end
            AuctionHouseFrameDisplayMode = {
                Buy = "BUY",
                CommoditiesBuy = "COMMODITIES_BUY",
                ItemBuy = "ITEM_BUY",
            }
            throttleReady = true
            events = {}
            C_AuctionHouse = {
                MakeItemKey = function(id) return { itemID = id } end,
                GetItemKeyInfo = function(k) events[#events + 1] = "info:" .. k.itemID; return { isCommodity = true } end,
                IsThrottledMessageSystemReady = function() return throttleReady end,
            }
            ahMode = "BUY"
            AuctionHouseFrame = {
                IsShown = function() return true end,
                GetDisplayMode = function() return ahMode end,
                SetDisplayMode = function(_, mode)
                    ahMode = mode
                    events[#events + 1] = "mode:" .. mode
                end,
                SelectBrowseResult = function(_, res)
                    events[#events + 1] = "select:" .. res.itemKey.itemID
                    ahMode = "COMMODITIES_BUY"
                end,
            }
            scanStopped = 0
            scanningNow = false
            AM.Scanner = {
                GetStatus = function() return { ahOpen = true, scanning = scanningNow } end,
                StopScan = function() scanningNow = false; scanStopped = scanStopped + 1 end,
            }
        """)
        self.lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Core.lua").read_text(encoding="utf-8"),
        )

    def test_first_click_from_browse_jumps_immediately(self):
        self.lua.execute("""
            local ok = AM.Core.OpenItemToBuy(100, "Magic Dust")
            assert(ok == true)
            assert(ahMode == "COMMODITIES_BUY")
            assert(#timers == 0)
            assert(events[1] == "info:100" and events[2] == "select:100")
        """)

    def test_second_click_resets_to_buy_before_selecting_next_item(self):
        self.lua.execute("""
            AM.Core.OpenItemToBuy(100, "Magic Dust")
            events = {}
            scanningNow = true
            local ok = AM.Core.OpenItemToBuy(200, "Solid Grinding Stone")
            assert(ok == true)
            assert(scanStopped == 1)
            assert(ahMode == "BUY")
            assert(events[1] == "info:200" and events[2] == "mode:BUY" and #events == 2)
            assert(#timers == 1 and timers[1].delay == 0.05)
            flushTimers()
            assert(ahMode == "COMMODITIES_BUY")
            assert(events[3] == "select:200")
        """)

    def test_waits_for_throttle_and_cancels_superseded_clicks(self):
        self.lua.execute("""
            ahMode = "COMMODITIES_BUY"
            throttleReady = false
            AM.Core.OpenItemToBuy(100, "Item A")
            AM.Core.OpenItemToBuy(200, "Item B")
            events = {}
            flushTimers() -- both 0.05 timers fire; A is superseded, B sees throttleReady=false and reschedules
            assert(#events == 0 and #timers == 1 and timers[1].delay == 0.15)
            throttleReady = true
            flushTimers()
            assert(#events == 1 and events[1] == "select:200")
        """)


if __name__ == "__main__":
    unittest.main()
