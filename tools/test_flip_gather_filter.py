"""Focused Lua 5.1 tests verifying GATHER commodities filtering in Flip and Air-Gap modes."""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class FlipGatherFilterTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            time = os.time
            ITEM_META = {
                -- Gathering commodities (classID=7, subClassID in {5,6,7,9})
                [2772]  = { name = "Iron Ore",          cl = 7, sc = 7, stack = 20 },
                [3575]  = { name = "Iron Bar",          cl = 7, sc = 7, stack = 20 },
                [13463] = { name = "Dreamfoil",         cl = 7, sc = 9, stack = 20 },
                [14047] = { name = "Runecloth",         cl = 7, sc = 5, stack = 20 },
                [8170]  = { name = "Rugged Leather",    cl = 7, sc = 6, stack = 20 },
                -- Non-gathering items that previously cluttered MATS
                [4480]  = { name = "Thundering Charm",  cl = 7, sc = 8, stack = 20 },
                [11137] = { name = "Vision Dust",       cl = 7, sc = 12, stack = 20 },
                [4425]  = { name = "Scroll of Agility", cl = 0, sc = 4, stack = 5 },
                [99901] = { name = "BoE Plate Helm",    cl = 4, sc = 4, stack = 1 },
            }
            C_Item = {
                GetItemInfoInstant = function(id)
                    local m = ITEM_META[id]
                    if not m then return nil end
                    return id, "", "", "", 123, m.cl, m.sc
                end,
            }
            local now = os.time()
            local rl, rs = {}, {}
            for id, m in pairs(ITEM_META) do
                rl[id] = {
                    name = m.name,
                    min = 200,
                    secondMin = 210,
                    qty = 120,
                    listings = 12,
                    t = now,
                    gap = { sq = 10, sc = 2000, ab = 200, nw = 350, bp = 360, wp = 1200, bp2 = 1300, gp = 75, t = now },
                }
                rs[id] = {
                    -- History with dip -> rebound cycles and median 400
                    p = { 400, 300, 420, 310, 410, 400, 400 },
                    q = { 50, 55, 48, 52, 60 },
                }
            end
            AM = {
                Subscribe = function() end,
                db = { itemCache = {} },
                region = { realmLatest = rl, realmStats = rs },
                Core = {
                    GetItemInfo = function(id)
                        local m = ITEM_META[id]
                        if not m then return nil end
                        return m.name, nil, 1, 20, 1, "", "", m.stack, "", 123, 10, m.cl, m.sc
                    end,
                    GetCachedItemBasic = function(id)
                        local m = ITEM_META[id]
                        return m and m.name or nil, 1, 10, 123
                    end,
                    GetItemIcon = function() return 123 end,
                },
            }
        """)
        self.lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Stats.lua").read_text(encoding="utf-8"),
        )

    def test_is_gathering_commodity_classification(self):
        self.lua.execute("""
            assert(AM.Stats.IsGatheringCommodity(2772) == true, "Iron Ore passes")
            assert(AM.Stats.IsGatheringCommodity(3575) == true, "Iron Bar passes")
            assert(AM.Stats.IsGatheringCommodity(13463) == true, "Dreamfoil passes")
            assert(AM.Stats.IsGatheringCommodity(14047) == true, "Runecloth passes")
            assert(AM.Stats.IsGatheringCommodity(8170) == true, "Rugged Leather passes")

            assert(AM.Stats.IsGatheringCommodity(4480) == false, "Thundering Charm excluded")
            assert(AM.Stats.IsGatheringCommodity(11137) == false, "Vision Dust excluded")
            assert(AM.Stats.IsGatheringCommodity(4425) == false, "Scroll excluded")
            assert(AM.Stats.IsGatheringCommodity(99901) == false, "BoE Armor excluded")
        """)

    def test_flipper_gather_only_filters_strictly_to_gathering_pool(self):
        self.lua.execute("""
            local gatherDeals = AM.Stats.GetFlipperOpportunities({ gatherOnly = true, requireFlood = true })
            assert(#gatherDeals == 5, "Expected 5 gathering deals, got " .. tostring(#gatherDeals))
            local ids = {}
            for _, d in ipairs(gatherDeals) do ids[d.id] = true end
            assert(ids[2772] and ids[3575] and ids[13463] and ids[14047] and ids[8170], "All 5 gathering items present")
            assert(not ids[4480] and not ids[11137] and not ids[4425] and not ids[99901], "Non-gathering items excluded")

            local broadMats = AM.Stats.GetFlipperOpportunities({ gatherOnly = false, matsOnly = true, requireFlood = true })
            assert(#broadMats == 8, "Broad MATS includes all 8 stackable non-gear items, got " .. tostring(#broadMats))
        """)

    def test_air_gaps_gather_only_filters_strictly_to_gathering_pool(self):
        self.lua.execute("""
            local gatherGaps = AM.Stats.GetCommodityAirGaps({ gatherOnly = true })
            assert(#gatherGaps == 5, "Expected 5 gathering air gaps, got " .. tostring(#gatherGaps))
            local allTradeGaps = AM.Stats.GetCommodityAirGaps({ gatherOnly = false })
            assert(#allTradeGaps == 7, "Expected 7 total classID=7 Trade Good air gaps, got " .. tostring(#allTradeGaps))
        """)


if __name__ == "__main__":
    unittest.main()
