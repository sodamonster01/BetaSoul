"""Focused Lua 5.1 tests verifying Scanner pauses cleanly during Blizzard CommoditiesBuy/ItemBuy."""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class ScannerBuyPauseTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            time = os.time
            AM = {
                settings = { autoScanOnAH = true },
                region = { realmLatest = {} },
                Notify = function() end,
                Core = {
                    GetWatchlist = function()
                        return { [3859] = { name = "Steel Bar" }, [2840] = { name = "Copper Bar" } }
                    end,
                    GetSortedWatchlist = function()
                        return {
                            { id = 2840, name = "Copper Bar" },
                            { id = 3859, name = "Steel Bar" },
                        }
                    end,
                    RecordSnapshot = function() end,
                },
                Stats = { Quantile = function(t) return t[1] end },
            }
            Enum = { AuctionHouseSortOrder = { Price = 0 } }
            AuctionHouseFrameDisplayMode = {
                Buy = "BUY",
                CommoditiesBuy = "COMMODITIES_BUY",
                ItemBuy = "ITEM_BUY",
            }
            ahMode = "BUY"
            AuctionHouseFrame = {
                IsShown = function() return true end,
                GetDisplayMode = function() return ahMode end,
                SetDisplayMode = function(_, mode) ahMode = mode end,
            }
            hooksecurefunc = function(tbl, key, postFn)
                local orig = tbl[key]
                tbl[key] = function(...)
                    orig(...)
                    postFn(...)
                end
            end
            timers = {}
            C_Timer = {
                After = function(delay, fn)
                    timers[#timers + 1] = { delay = delay, fn = fn, cancelled = false }
                end,
                NewTimer = function(delay, fn)
                    local h = { delay = delay, fn = fn, cancelled = false }
                    h.Cancel = function(self) self.cancelled = true end
                    timers[#timers + 1] = h
                    return h
                end,
            }
            function flushTimers()
                local batch = timers
                timers = {}
                for _, t in ipairs(batch) do
                    if not t.cancelled then t.fn() end
                end
            end
            sentQueries = {}
            C_AuctionHouse = {
                MakeItemKey = function(id) return { itemID = id } end,
                IsThrottledMessageSystemReady = function() return true end,
                SendSearchQuery = function(k) sentQueries[#sentQueries + 1] = k.itemID end,
                SendBrowseQuery = function(q) sentQueries[#sentQueries + 1] = "browse:" .. tostring(q.searchString) end,
                GetNumCommoditySearchResults = function() return 1 end,
                GetCommoditySearchResultsQuantity = function() return 8 end,
                GetCommoditySearchResultInfo = function() return { unitPrice = 875, quantity = 8 } end,
            }
            evHandler = nil
            CreateFrame = function()
                local f = {}
                function f:RegisterEvent() end
                function f:SetScript(ev, fn)
                    if ev == "OnEvent" then evHandler = fn end
                end
                return f
            end
        """)
        self.lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Scanner.lua").read_text(encoding="utf-8"),
        )

    def test_scan_pauses_immediately_on_commodities_buy_and_resumes_on_back(self):
        self.lua.execute("""
            -- Open AH and trigger auto-scan
            evHandler(nil, "AUCTION_HOUSE_SHOW")
            flushTimers()
            assert(#sentQueries == 1 and sentQueries[1] == 2840, "First watchlist item queried")

            -- User opens Steel Bar CommoditiesBuy screen mid-scan!
            AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.CommoditiesBuy)
            local st = AM.Scanner.GetStatus()
            assert(st.scanning == true, "Scan remains queued while paused")
            assert(st.pausedForBuy == true, "Scan paused for CommoditiesBuy")
            assert(st.statusText == "PAUSED (BUYING)", "Status reflects buy pause")

            -- Fire timers, commodity results, and throttle ready while user is buying -> ZERO queries allowed!
            sentQueries = {}
            evHandler(nil, "COMMODITY_SEARCH_RESULTS_UPDATED", 3859)
            evHandler(nil, "AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            flushTimers()
            assert(#sentQueries == 0, "Zero SendSearchQuery calls while on CommoditiesBuy!")

            -- User finishes buying and clicks Back -> returns to Buy browse screen
            AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
            flushTimers()
            assert(#sentQueries == 1, "Scan resumed cleanly after leaving CommoditiesBuy")
            assert(AM.Scanner.GetStatus().pausedForBuy == false, "Unpaused cleanly")
        """)

    def test_auto_scan_does_not_fire_if_user_already_in_commodities_buy(self):
        self.lua.execute("""
            ahMode = AuctionHouseFrameDisplayMode.CommoditiesBuy
            evHandler(nil, "AUCTION_HOUSE_SHOW")
            flushTimers()
            assert(#sentQueries == 0, "Auto-scan must not fire queries if already in CommoditiesBuy")
            assert(AM.Scanner.GetStatus().pausedForBuy == true, "Auto-scan starts paused until Buy screen closes")
        """)


if __name__ == "__main__":
    unittest.main()
