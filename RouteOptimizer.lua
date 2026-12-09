local _, AM = ...

AM.RouteOptimizer = {}
local RouteOptimizer = AM.RouteOptimizer

-- =========================================================================
-- 3.0-D FIELD FARM ROUTE OPTIMIZER (Nearest-Neighbor + 2-Opt Circular Loop)
-- Builds non-crossing optimal gathering circuits from recorded NodeMap pins,
-- ranks zones by live AH gold-per-lap, and checks optional Vigilance PvP info.
-- =========================================================================

local function dist(a, b)
    local dx = (a.x or 0) - (b.x or 0)
    local dy = (a.y or 0) - (b.y or 0)
    return math.sqrt(dx * dx + dy * dy)
end

function RouteOptimizer.EstimatePinValue(pin)
    if type(pin) ~= "table" then return 0 end
    if AM.MobLoot and AM.MobLoot.EvaluateNodeByName and pin.name then
        local ok, ev = pcall(AM.MobLoot.EvaluateNodeByName, pin.name)
        if ok and type(ev) == "table" and (ev.evPerVein or 0) > 0 then
            return math.floor(ev.evPerVein + 0.5)
        end
    end
    if type(pin.drops) == "table" and AM.Core and AM.Core.GetBestKnownPrice then
        local tot = 0
        for itemID, qty in pairs(pin.drops) do
            local p = AM.Core.GetBestKnownPrice(itemID)
            if p and p > 0 then
                tot = tot + (p * (tonumber(qty) or 0))
            end
        end
        if tot > 0 then
            return math.floor((tot / math.max(1, tonumber(pin.veins) or 1)) + 0.5)
        end
    end
    return 0
end

-- Optional read-only PvP heat check against VigilanceDB (never hard-depends on Vigilance)
function RouteOptimizer.GetZonePvPDanger(zoneName)
    if type(zoneName) ~= "string" or zoneName == "" then return nil end
    local vdb = _G and _G.VigilanceDB
    if type(vdb) ~= "table" then return nil end
    local want = zoneName:lower()
    local cutoff = time() - 7200 -- last 2 hours
    local hits = 0
    local function scanList(tbl)
        if type(tbl) ~= "table" then return end
        for _, rec in pairs(tbl) do
            if type(rec) == "table" then
                local ts = tonumber(rec.t or rec.lastSeen or rec.ts) or 0
                local zn = rec.zone or rec.z
                if ts >= cutoff and type(zn) == "string" and zn:lower() == want then
                    hits = hits + 1
                end
            end
        end
    end
    scanList(vdb.sightings)
    scanList(vdb.enemies)
    if type(vdb.realms) == "table" then
        for _, r in pairs(vdb.realms) do
            if type(r) == "table" then
                scanList(r.sightings)
                scanList(r.enemies)
            end
        end
    end
    if hits <= 0 then return { recentSightings = 0, level = "CALM" } end
    return {
        recentSightings = hits,
        level = (hits >= 5) and "HIGH" or "ACTIVE",
    }
end

-- Reverse sub-segment [i..k] in place (2-opt edge-crossing removal)
local function reverseRange(arr, i, k)
    while i < k do
        arr[i], arr[k] = arr[k], arr[i]
        i = i + 1
        k = k - 1
    end
end

-- Build a clean, non-crossing circular loop over the top pins in a zone mapID
function RouteOptimizer.ComputeZoneLoop(mapID, catFilter, maxNodes)
    if not AM.region or type(AM.region.nodePins) ~= "table" or not mapID then return nil end
    local raw = AM.region.nodePins[mapID]
    if type(raw) ~= "table" or #raw < 3 then return nil end
    catFilter = catFilter or "ALL"
    maxNodes = maxNodes or 32

    local cands = {}
    local zoneName = ""
    for i = 1, #raw do
        local pin = raw[i]
        if type(pin) == "table" and type(pin.x) == "number" and type(pin.y) == "number" then
            if catFilter == "ALL" or pin.cat == catFilter then
                if zoneName == "" and type(pin.zone) == "string" and pin.zone ~= "" then
                    zoneName = pin.zone
                end
                table.insert(cands, {
                    x = pin.x,
                    y = pin.y,
                    name = pin.name or "Node",
                    cat = pin.cat or "ORE",
                    veins = tonumber(pin.veins) or 1,
                    estVal = RouteOptimizer.EstimatePinValue(pin),
                })
            end
        end
    end
    if #cands < 3 then return nil end

    -- If dense zone, prioritize highest-value / most-harvested spots up to maxNodes
    if #cands > maxNodes then
        table.sort(cands, function(a, b)
            if a.estVal ~= b.estVal then return a.estVal > b.estVal end
            return a.veins > b.veins
        end)
        local trimmed = {}
        for i = 1, maxNodes do trimmed[i] = cands[i] end
        cands = trimmed
    end

    -- 1) Nearest-Neighbor initial tour starting at highest-value node
    local startIdx = 1
    for i = 2, #cands do
        if cands[i].estVal > cands[startIdx].estVal then startIdx = i end
    end
    local used = {}
    local tour = { cands[startIdx] }
    used[startIdx] = true
    for _ = 2, #cands do
        local cur = tour[#tour]
        local bestJ, bestD = nil, math.huge
        for j = 1, #cands do
            if not used[j] then
                local d = dist(cur, cands[j])
                if d < bestD then
                    bestD = d
                    bestJ = j
                end
            end
        end
        if bestJ then
            used[bestJ] = true
            table.insert(tour, cands[bestJ])
        end
    end

    -- 2) 2-opt circular edge-uncrossing pass (eliminates backtracking & figure-8 loops)
    local n = #tour
    if n >= 4 then
        for _ = 1, 35 do
            local improved = false
            for i = 1, n - 2 do
                local a = tour[i]
                local b = tour[i + 1]
                local ab = dist(a, b)
                for k = i + 2, n do
                    if not (i == 1 and k == n) then
                        local c = tour[k]
                        local dNode = tour[(k % n) + 1]
                        local oldLen = ab + dist(c, dNode)
                        local newLen = dist(a, c) + dist(b, dNode)
                        if newLen + 1e-6 < oldLen then
                            reverseRange(tour, i + 1, k)
                            improved = true
                            break
                        end
                    end
                end
                if improved then break end
            end
            if not improved then break end
        end
    end

    local totalDist = 0
    local estLapVal = 0
    for i = 1, n do
        local cur = tour[i]
        local nxt = tour[(i % n) + 1]
        totalDist = totalDist + dist(cur, nxt)
        estLapVal = estLapVal + (cur.estVal or 0)
    end

    if zoneName == "" and C_Map and C_Map.GetMapInfo then
        local ok, info = pcall(C_Map.GetMapInfo, mapID)
        if ok and type(info) == "table" and type(info.name) == "string" then
            zoneName = info.name
        end
    end
    if zoneName == "" then zoneName = "Zone #" .. tostring(mapID) end

    return {
        mapID = mapID,
        zoneName = zoneName,
        catFilter = catFilter,
        nodeCount = n,
        orderedPins = tour,
        loopDist = totalDist,
        estLapValue = estLapVal,
        valuePerDist = estLapVal / math.max(0.05, totalDist),
        pvpDanger = RouteOptimizer.GetZonePvPDanger(zoneName),
    }
end

-- Rank all zones with >= 3 mapped gathering nodes by estimated live gold per lap
function RouteOptimizer.GetRankedZoneRoutes(catFilter)
    local out = {}
    if not AM.region or type(AM.region.nodePins) ~= "table" then return out end
    for mapID in pairs(AM.region.nodePins) do
        local loop = RouteOptimizer.ComputeZoneLoop(mapID, catFilter or "ALL")
        if loop then
            table.insert(out, loop)
        end
    end
    table.sort(out, function(a, b)
        if a.estLapValue ~= b.estLapValue then return a.estLapValue > b.estLapValue end
        if a.nodeCount ~= b.nodeCount then return a.nodeCount > b.nodeCount end
        return a.zoneName < b.zoneName
    end)
    return out
end
