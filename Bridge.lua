local _, AM = ...

AM.Bridge = {}
local Bridge = AM.Bridge

local API_VERSION = 1

local function safeCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c, d
end

local function getItemValuation(itemID)
    itemID = tonumber(itemID)
    if not itemID or itemID <= 0 or not AM.region then return nil end
    local sum = AM.Stats and AM.Stats.GetItemMarketSummary and safeCall(AM.Stats.GetItemMarketSummary, itemID) or nil
    local vel = AM.Stats and AM.Stats.GetSupplyVelocity and safeCall(AM.Stats.GetSupplyVelocity, itemID) or nil
    local de  = AM.Stats and AM.Stats.GetDisenchantValue and safeCall(AM.Stats.GetDisenchantValue, itemID) or nil
    local _, _, _, _, _, _, _, _, _, _, sp = AM.Core.GetItemInfo(itemID)
    local cached = AM.db and AM.db.itemCache and AM.db.itemCache[itemID]
    local vendor = (type(sp) == "number" and sp > 0) and sp or ((type(cached) == "table" and tonumber(cached.sp)) or 0)
    local ahMin = sum and sum.min or nil
    local ahMed = sum and sum.median or nil
    return {
        itemID = itemID,
        min = ahMin,
        median = ahMed,
        netAh = ahMin and math.floor(ahMin * 0.95 + 0.5) or nil,
        vendor = vendor,
        deEV = de and de.netEV or nil,
        bestAction = de and de.bestAction or nil,
        frontTag = sum and sum.frontTag or nil,
        deltaPct = sum and sum.deltaPct or nil,
        samples = sum and sum.samples or 0,
        qty = sum and sum.qty or 0,
        burnTier = vel and vel.tier or nil,
        burnPct24h = vel and vel.burnPct24h or nil,
        unitsPerHr = vel and vel.unitsPerHr or nil,
    }
end

local function getOwnedSummary(itemID)
    itemID = tonumber(itemID)
    if not itemID or itemID <= 0 or not AM.Ledger or not AM.Ledger.GetOwnedSummary then return nil end
    local owned = safeCall(AM.Ledger.GetOwnedSummary, itemID)
    if not owned then return nil end
    return {
        total = owned.total or 0,
        ahTotal = owned.ahTotal or 0,
        available = math.max(0, (owned.total or 0) - (owned.ahTotal or 0)),
        text = owned.text or "",
    }
end

local function getNetWorthSummary()
    if not AM.Ledger or not AM.Ledger.GetNetWorthBreakdown then return nil end
    local nw = safeCall(AM.Ledger.GetNetWorthBreakdown)
    if not nw then return nil end
    return {
        total = nw.total or 0,
        liquid = nw.walletTotal or nw.liquid or 0,
        assets = nw.assetsTotal or 0,
        ah = nw.ordersTotal or nw.ah or 0,
        charCount = nw.charCount or 0,
    }
end

local function getMobEV(npcID)
    npcID = tonumber(npcID)
    if not npcID or npcID <= 0 or not AM.MobLoot or not AM.MobLoot.EvaluateMob then return nil end
    local ev = safeCall(AM.MobLoot.EvaluateMob, npcID)
    if not ev then return nil end
    local rank, totalCal, tier = nil, 0, nil
    if AM.MobLoot.GetCalibratedRank then
        rank, totalCal, tier = safeCall(AM.MobLoot.GetCalibratedRank, npcID)
    end
    return {
        npcID = npcID,
        name = ev.name,
        kills = ev.kills or 0,
        calibrated = ev.calibrated == true,
        evPerKill = ev.evPerKill or 0,
        avgCoin = ev.avgCoin or 0,
        avgItems = ev.avgItems or 0,
        rank = rank,
        totalCalibrated = totalCal or 0,
        tier = tier,
    }
end

local function getNodeEV(nodeName)
    if type(nodeName) ~= "string" or nodeName == "" or not AM.MobLoot or not AM.MobLoot.EvaluateNodeByName then
        return nil
    end
    local ev = safeCall(AM.MobLoot.EvaluateNodeByName, nodeName)
    if not ev then return nil end
    return {
        name = ev.name or nodeName,
        veins = ev.veins or 0,
        evPerVein = ev.evPerVein or 0,
    }
end

local function getZoneEconomy(zoneNameOrMapID)
    if not AM.region then return nil end
    local targetMapID = tonumber(zoneNameOrMapID)
    local targetLower = (type(zoneNameOrMapID) == "string" and zoneNameOrMapID ~= "") and zoneNameOrMapID:lower() or nil
    if not targetMapID and not targetLower then return nil end

    local bestSessionGph = 0
    local sessionsCount = 0
    if type(AM.region.farmSessions) == "table" then
        for _, s in ipairs(AM.region.farmSessions) do
            if type(s) == "table" then
                local zMatch = (targetLower and type(s.zone) == "string" and s.zone:lower() == targetLower)
                    or (targetMapID and s.mapID == targetMapID)
                if zMatch then
                    sessionsCount = sessionsCount + 1
                    local gph = tonumber(s.goldPerHour) or 0
                    if gph > bestSessionGph then bestSessionGph = gph end
                end
            end
        end
    end

    local topMobs = {}
    if type(AM.region.mobLoot) == "table" and AM.MobLoot and AM.MobLoot.EvaluateMob then
        for npcID, rec in pairs(AM.region.mobLoot) do
            if type(rec) == "table" then
                local zMatch = (targetLower and type(rec.zone) == "string" and rec.zone:lower() == targetLower)
                    or (targetMapID and rec.mapID == targetMapID)
                if zMatch and (rec.kills or 0) >= 3 then
                    local ev = safeCall(AM.MobLoot.EvaluateMob, npcID)
                    if ev then
                        table.insert(topMobs, {
                            npcID = npcID,
                            name = ev.name or rec.name,
                            kills = ev.kills or 0,
                            evPerKill = ev.evPerKill or 0,
                            calibrated = ev.calibrated == true,
                        })
                    end
                end
            end
        end
        table.sort(topMobs, function(a, b) return a.evPerKill > b.evPerKill end)
        for i = #topMobs, 6, -1 do topMobs[i] = nil end
    end

    local heatSummary = nil
    if targetMapID and AM.MobLoot and AM.MobLoot.GetZoneHeatMap then
        heatSummary = safeCall(AM.MobLoot.GetZoneHeatMap, targetMapID)
    end

    local pinCount = 0
    if targetMapID and type(AM.region.nodePins) == "table" and type(AM.region.nodePins[targetMapID]) == "table" then
        pinCount = #AM.region.nodePins[targetMapID]
    end

    return {
        mapID = targetMapID,
        zone = (type(zoneNameOrMapID) == "string") and zoneNameOrMapID or nil,
        sessionsCount = sessionsCount,
        bestSessionGph = bestSessionGph,
        topMobs = topMobs,
        nodePinCount = pinCount,
        heat = heatSummary,
    }
end

local function getActiveFarmSession()
    if not AM.MobLoot or not AM.MobLoot.IsSessionActive or not AM.MobLoot.IsSessionActive() then
        return nil
    end
    if AM.MobLoot.GetActiveSessionStats then
        return safeCall(AM.MobLoot.GetActiveSessionStats)
    elseif AM.MobLoot.GetActiveSessionSummary then
        return safeCall(AM.MobLoot.GetActiveSessionSummary)
    end
    return { active = true }
end

local bridgeFns = {
    API_VERSION = API_VERSION,
    GetVersion = function() return AM.VERSION or "0.0.0", API_VERSION end,
    Capabilities = function()
        return {
            apiVersion = API_VERSION,
            itemValuation = true,
            ownedSummary = true,
            netWorth = true,
            mobEV = true,
            nodeEV = true,
            zoneEconomy = true,
            farmHotspots = true,
            zoneHeatMap = true,
        }
    end,
    GetItemValuation = getItemValuation,
    GetOwnedSummary = getOwnedSummary,
    GetNetWorthSummary = getNetWorthSummary,
    GetMobEV = getMobEV,
    GetNodeEV = getNodeEV,
    GetZoneEconomy = getZoneEconomy,
    GetActiveFarmSession = getActiveFarmSession,
    GetTopFarmHotspots = function(limit, perZone)
        return AM.MobLoot and AM.MobLoot.GetTopFarmHotspots and safeCall(AM.MobLoot.GetTopFarmHotspots, limit, perZone) or {}
    end,
    GetZoneHeatMap = function(mapID)
        return AM.MobLoot and AM.MobLoot.GetZoneHeatMap and safeCall(AM.MobLoot.GetZoneHeatMap, mapID) or nil
    end,
    FormatMoney = function(copper, compact)
        return AM.Core and AM.Core.FormatGold and safeCall(AM.Core.FormatGold, copper, compact) or "0c"
    end,
}

-- Locked read-only public bridge (consumers must pcall and treat as optional)
_G.AzerothMeteorologyBridge = setmetatable({}, {
    __index = bridgeFns,
    __newindex = function() end,
    __metatable = false,
})
