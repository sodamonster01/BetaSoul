"""Focused Lua 5.1 checks for the temporary suffix diagnostic."""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class SuffixProbeTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            AM = { region = { realmLatest = {}, realmStats = {}, macroPulses = {} },
                   settings = {}, Core = {}, Stats = {} }
            AM.Notify = function() end
            AM.Core.GetWatchlist = function() return {} end
            AM.Core.FormatQty = tostring
            frames = {}
            CreateFrame = function()
                local f = { scripts = {} }
                function f:RegisterEvent() end
                function f:SetScript(name, fn) self.scripts[name] = fn end
                table.insert(frames, f)
                return f
            end
            C_Timer = { NewTimer = function() return { Cancel = function() end } end }
            time = function() return 1000 end
            debugprofilestop = function() return 1 end
            secret = {}
            issecretvalue = function(v) return v == secret end
            calls = { item = 0, browse = 0, link = 0, replicate = 0 }
            C_AuctionHouse = {
                GetNumItemSearchResults = function() return 2 end,
                GetItemSearchResultInfo = function(key, i)
                    calls.item = calls.item + 1
                    if i == 1 then
                        return { itemKey = { itemID = 123, itemSuffix = -8, itemLevel = 17 },
                            itemLink = "|cffffffff|Hitem:123:0:0:0:0:0:-8:4|h[SellerName]|h|r",
                            buyoutAmount = 100, bidAmount = 20, owner = "SellerName" }
                    end
                    return { itemKey = { itemID = 456 }, itemLink = secret, buyoutAmount = secret }
                end,
                GetBrowseResults = function()
                    calls.browse = calls.browse + 1
                    return { { itemKey = { itemID = 123, itemSuffix = 5, itemLevel = 20 },
                               minPrice = 80, owner = "SellerName" } }
                end,
                ReplicateItems = function() calls.replicate = calls.replicate + 1 end,
                GetNumReplicateItems = function() return 2 end,
                GetReplicateItemInfo = function(i)
                    return "Name", nil, 1, nil, nil, nil, nil, 15, nil, 99,
                        nil, nil, nil, nil, nil, nil, i == 0 and 123 or 456
                end,
                GetReplicateItemLink = function(i)
                    calls.link = calls.link + 1
                    return i == 0 and "|Hitem:123:0:-9|h[OtherName]|h" or nil
                end,
            }
        """)
        for name in ("SuffixProbe.lua", "Scanner.lua"):
            source = (ROOT / name).read_text(encoding="utf-8")
            self.lua.execute("assert(loadstring(...))('AzerothMeteorology', AM)", source)

    def test_default_off_filter_privacy_and_events(self):
        self.lua.execute("""
            local p, ev = AM.SuffixProbe, frames[2].scripts.OnEvent
            local key = { itemID = 123, itemSuffix = 0, itemLevel = 1 }
            ev(nil, "ITEM_SEARCH_RESULTS_UPDATED", key)
            ev(nil, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
            assert(calls.item == 0 and calls.browse == 0)
            p.Command("on 123")
            ev(nil, "ITEM_SEARCH_RESULTS_UPDATED", key)
            ev(nil, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
            local r = p.GetReport()
            assert(r:find("ITEM events=1 loaded%-sum=2 inspected=2"))
            assert(r:find("BROWSE events=1 loaded%-sum=1 inspected=1"))
            assert(r:find("key=123/%-8/17") and r:find("query=123/0/1"))
            assert(r:find("buyout=100 bid=20") and r:find("browseMin=80"))
            assert(r:find("item:123:0:0:0:0:0:%-8:4"))
            assert(not r:find("SellerName") and not r:find("id=456"))
            assert(AM.region.realmLatest[123] == nil and calls.replicate == 0)
            p.Command("off")
            ev(nil, "ITEM_SEARCH_RESULTS_UPDATED", key)
            assert(calls.item == 2 and p.GetReport():find("enabled=false"))
            p.Command("reset")
            assert(p.GetReport():find("retained=0"))
        """)

    def test_bounds_secret_missing_and_errors(self):
        self.lua.execute("""
            local p = AM.SuffixProbe
            p.Command("on")
            C_AuctionHouse.GetNumItemSearchResults = function() return 100 end
            C_AuctionHouse.GetItemSearchResultInfo = function(_, i)
                if i == 1 then return { itemKey = secret, itemLink = secret, bidAmount = secret } end
                if i == 2 then return { itemKey = { itemID = 123 }, itemLink = "|Hitem:123:BAD|h[Name]|h" } end
                return { itemKey = { itemID = 123 }, itemLink = "item:123:0:-4" }
            end
            p.ObserveItem({ itemID = 123 })
            p.ObserveItem({ itemID = 123 })
            local r = p.GetReport()
            assert(r:find("loaded%-sum=200 inspected=100"))
            assert(r:find("retained=60 dropped%-at%-cap=40"))
            assert(r:find("missing%-or%-secret") and r:find("invalid%-or%-too%-long"))
            assert(not r:find("Name"))
            C_AuctionHouse.GetBrowseResults = function() error("unavailable") end
            p.ObserveBrowse()
            assert(p.GetReport():find("errors=1"))
        """)

    def test_full_scan_lifecycle_and_existing_behavior(self):
        self.lua.execute("""
            local p, ev = AM.SuffixProbe, frames[2].scripts.OnEvent
            p.Command("on 123")
            ev(nil, "AUCTION_HOUSE_SHOW")
            AM.Scanner.StartFullScan()
            ev(nil, "REPLICATE_ITEM_LIST_UPDATE")
            frames[1].scripts.OnUpdate()
            local r = p.GetReport()
            assert(r:find("status=complete first%-index=0 last%-index=1 seen=2 total=2"))
            assert(r:find("FULL id=123") and r:find("buyout=99 bid=%? minBid=15"))
            assert(r:find("item:123:0:%-9") and not r:find("OtherName"))
            assert(calls.replicate == 1 and calls.link == 1)
            assert(AM.region.realmLatest[123].min == 99 and AM.region.realmLatest[456].min == 99)
            assert(#AM.region.macroPulses == 1)
            p.ObserveFull(7, 10, 123, 10, 1)
            p.Command("off")
            assert(p.GetReport():find("status=interrupted%-by%-off first%-index=7"))
            p.Command("on")
            p.ObserveFull(3, 10, 123, 10, 1)
            p.FullFinished("aborted")
            assert(p.GetReport():find("status=aborted first%-index=3"))
        """)

    def test_report_and_reset_clear_visible_copy(self):
        self.lua.execute("""
            local p = AM.SuffixProbe
            local objects = {}
            local function object()
                local o = { scripts = {} }
                setmetatable(o, { __index = function(t, key)
                    if key == "CreateFontString" then return function() return object() end end
                    if key == "SetText" then return function(self, text) self.text = text end end
                    if key == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
                    return function() end
                end })
                table.insert(objects, o)
                return o
            end
            CreateFrame = function() return object() end
            UIParent = object()
            p.Command("on 123")
            p.ObserveFull(0, 1, 123, 99, 15)
            p.Command("report")
            local reportFrame = objects[2]
            assert(reportFrame._box.text:find("item:123:0:%-9"))
            p.Command("reset")
            assert(reportFrame._box.text == "" and p.GetReport():find("retained=0"))
            p.Command("on 1e999")
            assert(p.GetReport():find("filter=123"))
        """)


class SuffixProbeSlashTests(unittest.TestCase):
    def test_registered_slash_handler_enables_unfiltered_capture(self):
        lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        lua.execute("""
            AM, SlashCmdList, frames, messages = {}, {}, {}, {}
            print = function(msg) messages[#messages + 1] = msg end
            local function object()
                local frame = { scripts = {}, events = {} }
                setmetatable(frame, { __index = function(_, key)
                    if key == "RegisterEvent" then return function(self, event) self.events[event] = true end end
                    if key == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
                    if key == "SetText" then return function(self, value) self.text = value end end
                    if key == "CreateFontString" then return function() return object() end end
                    return function() end
                end })
                return frame
            end
            CreateFrame = function()
                local frame = object()
                frames[#frames + 1] = frame
                return frame
            end
            UIParent = object()
            C_AuctionHouse = {
                GetBrowseResults = function()
                    return { { itemKey = { itemID = 123, itemSuffix = 4 }, minPrice = 80 },
                             { itemKey = { itemID = 456, itemSuffix = 5 }, minPrice = 90 } }
                end
            }
        """)
        for name in ("Core.lua", "SuffixProbe.lua", "Scanner.lua"):
            lua.execute(
                "assert(loadstring(...))('AzerothMeteorology', AM)",
                (ROOT / name).read_text(encoding="utf-8"),
            )
        lua.execute("""
            assert(SLASH_AZEROTHMETEOROLOGY1 == "/am")
            local handler = SlashCmdList.AZEROTHMETEOROLOGY
            local eventFrame
            for _, f in ipairs(frames) do
                if f.events.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED then eventFrame = f end
            end
            assert(eventFrame)
            handler("suffixprobe on")
            assert(AM.SuffixProbe.IsEnabled())
            assert(messages[#messages]:find("Suffix probe ON", 1, true))
            eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
            handler("suffixprobe report")
            local report = AM.SuffixProbe.GetReport()
            assert(report:find("enabled=true filter=all", 1, true))
            assert(report:find("BROWSE events=1", 1, true))
            assert(report:find("id=123", 1, true) and report:find("id=456", 1, true))
            local shown
            for _, f in ipairs(frames) do
                if type(f._box) == "table" then shown = f._box.text end
            end
            assert(shown == report)
            handler("suffixprobe off")
            assert(not AM.SuffixProbe.IsEnabled())
            handler("suffixprobe on 123")
            eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
            assert(AM.SuffixProbe.GetReport():find("filter=123", 1, true))
            assert(not AM.SuffixProbe.GetReport():find("id=456", 1, true))
        """)


if __name__ == "__main__":
    unittest.main()
