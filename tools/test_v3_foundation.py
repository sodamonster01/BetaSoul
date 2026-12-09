"""Lua 5.1 unit tests for Azeroth Meteorology 3.0-A foundation:
- Time-normalized Supply Velocity (Stats.GetSupplyVelocity)
- Storage Compaction & Multi-Resolution Daily History Rollup (Core.CompactStorage)
- Public Bridge API v1 read-only contract (Bridge.lua)
- Ledger seenMail 45-day pruning fix (Ledger.CompactOldTransactions)
"""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class V3FoundationTests(unittest.TestCase):
    def _new_lua(self):
        lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        lua.execute("""
            time = os.time
            date = os.date
            CreateFrame = function()
                local f = {}
                function f:RegisterEvent() end
                function f:SetScript() end
                return f
            end
            C_Timer = { After = function() end, NewTimer = function() return { Cancel = function() end } end }
            SlashCmdList = {}
        """)
        return lua

    def test_supply_velocity_is_time_normalized(self):
        lua = self._new_lua()
        lua.execute("""
            local now = os.time()
            AM = {
                Subscribe = function() end,
                region = {
                    realmStats = {
                        -- Item 1: drops 20 units over 2 hours (240 units/day on 100 medQ = 240%/day -> FAST)
                        [2772] = {
                            q  = { 100, 95, 90, 85, 80 },
                            ts = { now - 7200, now - 5400, now - 3600, now - 1800, now },
                        },
                        -- Item 2: identical drop of 20 units, but spread over 10 days (2 units/day -> SLOW)
                        [9999] = {
                            q  = { 100, 95, 90, 85, 80 },
                            ts = { now - 10*86400, now - 7*86400, now - 5*86400, now - 2*86400, now },
                        },
                    },
                    history = {},
                },
                Core = { GetItemInfo = function() return nil end },
            }
        """)
        lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Stats.lua").read_text(encoding="utf-8"),
        )
        lua.execute("""
            local fast = AM.Stats.GetSupplyVelocity(2772)
            local slow = AM.Stats.GetSupplyVelocity(9999)
            assert(fast and fast.tier == "FAST", "Expected FAST for 240%/day, got " .. tostring(fast and fast.tier))
            assert(slow and slow.tier == "SLOW", "Expected SLOW for 2%/day over 10d, got " .. tostring(slow and slow.tier))
            assert(fast.burnPct24h > 200 and slow.burnPct24h < 5, "24h burn rates reflect elapsed time")
        """)

    def test_storage_compaction_rolls_old_history_and_evicts_stale_entries(self):
        lua = self._new_lua()
        lua.execute("""
            AM = {
                Subscribe = function() end,
                Notify = function() end,
            }
        """)
        lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Core.lua").read_text(encoding="utf-8"),
        )
        lua.execute("""
            local now = 1800000000
            local oldDay = now - 40 * 86400
            local recentT = now - 2 * 86400
            local staleT = now - 50 * 86400

            -- Build 8 intraday points on oldDay + 4 recent points for watched item 2772
            local hist2772 = {}
            for i = 1, 8 do
                table.insert(hist2772, { t = oldDay + i * 900, min = 300 + i * 10, med = 350, qty = 100, listings = 10 })
            end
            for i = 1, 4 do
                table.insert(hist2772, { t = recentT + i * 900, min = 500 + i * 10, med = 550, qty = 80, listings = 8 })
            end

            AM.db = {
                itemCache = {
                    [2772] = { n = "Iron Ore", t = now - 70 * 86400 },
                    [77777] = { n = "Ancient Unreferenced", t = now - 70 * 86400 },
                },
            }
            AM.region = {
                watchlist = { [2772] = { name = "Iron Ore" } },
                charWatchlists = {},
                assets = {},
                ownedOrders = {},
                purchaseBasis = {},
                history = {
                    [2772] = hist2772,
                    [88888] = { { t = staleT, min = 100 } }, -- orphaned non-watched history
                },
                realmLatest = {
                    [2772] = { min = 500, t = staleT }, -- protected by watchlist
                    [66666] = { min = 100, t = staleT }, -- stale non-watched -> evict
                },
                realmStats = {
                    [2772] = { p = { 500 }, lastSampleT = staleT },
                    [66666] = { p = { 100 }, lastSampleT = staleT },
                },
                mobLoot = {},
                nodeLoot = {},
            }

            local rep = AM.Core.CompactStorage({ now = now })
            assert(rep.historyRolled == 7, "Expected 8 old points rolled into 1 daily bar (7 saved), got " .. tostring(rep.historyRolled))
            assert(#AM.region.history[2772] == 5, "1 daily rolled + 4 recent = 5 points")
            assert(AM.region.history[2772][1].daily == true, "Old bucket marked daily")
            assert(rep.orphanHistRemoved == 1 and AM.region.history[88888] == nil, "Orphaned history removed")
            assert(AM.region.realmLatest[2772] ~= nil, "Watchlisted item protected from eviction")
            assert(AM.region.realmLatest[66666] == nil and AM.region.realmStats[66666] == nil, "Stale item evicted")
            assert(AM.db.itemCache[2772] ~= nil and AM.db.itemCache[77777] == nil, "Unreferenced stale itemCache pruned")
        """)

    def test_bridge_v1_readonly_and_queries(self):
        lua = self._new_lua()
        lua.execute("""
            AM = {
                VERSION = "3.0.0",
                db = { itemCache = { [3575] = { sp = 200 } } },
                region = {
                    farmSessions = { { zone = "Arathi Highlands", mapID = 1417, goldPerHour = 450000 } },
                    mobLoot = {},
                    nodePins = { [1417] = { { x = 0.5, y = 0.5 }, { x = 0.6, y = 0.4 } } },
                },
                Core = {
                    GetItemInfo = function() return "Iron Bar", nil, 1, 20, 1, "", "", 20, "", 123, 200 end,
                    FormatGold = function(c) return tostring(c) .. "c" end,
                },
                Stats = {
                    GetItemMarketSummary = function(id)
                        return { min = 1100, median = 1000, deltaPct = 10, samples = 12, qty = 90, frontTag = "SURGE" }
                    end,
                    GetSupplyVelocity = function() return { tier = "FAST", burnPct24h = 85, unitsPerHr = 14 } end,
                    GetDisenchantValue = function() return nil end,
                },
                Ledger = {
                    GetOwnedSummary = function() return { total = 150, ahTotal = 40, text = "Vigil:110 + AH:40" } end,
                    GetNetWorthBreakdown = function() return { total = 3000000, liquid = 800000, bags = 200000, bank = 500000, ah = 1500000 } end,
                },
                MobLoot = {
                    GetTopFarmHotspots = function() return {} end,
                    GetZoneHeatMap = function() return { cells = 12 } end,
                    IsSessionActive = function() return false end,
                },
            }
        """)
        lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Bridge.lua").read_text(encoding="utf-8"),
        )
        lua.execute("""
            local b = _G.AzerothMeteorologyBridge
            assert(b ~= nil and b.API_VERSION == 1, "Bridge v1 exposed")
            b.hackAttempt = 999
            assert(b.hackAttempt == nil, "Bridge is strictly read-only")

            local val = b.GetItemValuation(3575)
            assert(val.min == 1100 and val.netAh == 1045 and val.vendor == 200 and val.burnTier == "FAST", "Item valuation works")

            local own = b.GetOwnedSummary(3575)
            assert(own.total == 150 and own.ahTotal == 40 and own.available == 110, "Owned summary splits AH vs available")

            local ze = b.GetZoneEconomy("Arathi Highlands")
            assert(ze.sessionsCount == 1 and ze.bestSessionGph == 450000, "Zone economy reads goldPerHour")

            local zeMap = b.GetZoneEconomy(1417)
            assert(zeMap.nodePinCount == 2 and zeMap.heat.cells == 12, "Zone economy by mapID works")
        """)

    def test_ledger_compaction_prunes_seen_mail(self):
        lua = self._new_lua()
        lua.execute("""
            AM = {
                Subscribe = function() end,
                Notify = function() end,
                Core = { GetItemInfo = function() return nil end },
                region = {
                    ledger = {
                        seenMail = {
                            ["old_key"] = os.time() - 60 * 86400,
                            ["fresh_key"] = os.time() - 5 * 86400,
                        },
                        txs = {},
                    },
                },
            }
            hooksecurefunc = function() end
        """)
        lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Ledger.lua").read_text(encoding="utf-8"),
        )
        lua.execute("""
            AM.Ledger.CompactOldTransactions(90)
            assert(AM.region.ledger.seenMail["old_key"] == nil, "Expired >45d seenMail key pruned")
            assert(AM.region.ledger.seenMail["fresh_key"] ~= nil, "Fresh seenMail key kept")
        """)


if __name__ == "__main__":
    unittest.main()
