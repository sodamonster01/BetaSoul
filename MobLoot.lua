local _, AM = ...

AM.MobLoot = {}
local MobLoot = AM.MobLoot

local CALIBRATION_KILLS = 10
local guidToName = {}
local guidNameCount = 0
local seenCorpses = {}
local seenCorpseCount = 0
local seenNodes = {}
local seenNodeCount = 0
local seenSlots = {}
local seenSlotCount = 0

local lastCastTarget = nil
local lastCastTime = 0
local lastFishingPoolName = nil
local lastFishingPoolTime = 0
local lastFishingPoolPinT = 0
local lastFishingPoolPinName = nil
local activeSession = nil
local lootWindowCaptured = false

local function isFishingPoolName(name)
    if type(name) ~= "string" or name == "" then return false end
    local low = name:lower()
    if low:find("chest", 1, true) or low:find("footlocker", 1, true) or low:find("crate", 1, true) or low:find("lockbox", 1, true) then
        return false
    end
    return low:find("school", 1, true) ~= nil
        or low:find("swarm", 1, true) ~= nil
        or low:find("wreckage", 1, true) ~= nil
        or low:find("debris", 1, true) ~= nil
        or low:find("flotsam", 1, true) ~= nil
        or low:find("elemental water", 1, true) ~= nil
        or low:find("oil spill", 1, true) ~= nil
        or low:find("shoal", 1, true) ~= nil
        or low:find("pool", 1, true) ~= nil
end

local function hashFishingPoolID(poolName)
    local h = 5381
    local s = tostring(poolName or ""):lower()
    for i = 1, #s do
        h = (h * 33 + s:byte(i)) % 2000000
    end
    return -(100000 + h)
end

local function isSecret(v)
    return issecretvalue and issecretvalue(v)
end

local function parseGuidInfo(guid)
    if isSecret(guid) or type(guid) ~= "string" then return nil, nil end
    local ok, unitType, _, _, _, _, idStr = pcall(strsplit, "-", guid)
    if not ok then return nil, nil end
    local id = tonumber(idStr)
    if not id or id <= 0 then return nil, nil end
    if unitType == "Creature" or unitType == "Vehicle" then
        return "MOB", id
    elseif unitType == "GameObject" then
        return "NODE", id
    end
    return nil, nil
end

local function parseNpcID(guid)
    local kind, id = parseGuidInfo(guid)
    if kind == "MOB" then return id end
    return nil
end

MobLoot.ParseNpcID = parseNpcID

local function rememberGuidName(guid, name)
    if isSecret(guid) or isSecret(name) then return end
    if type(guid) ~= "string" or type(name) ~= "string" or name == "" then return end
    if not guidToName[guid] then
        guidNameCount = guidNameCount + 1
        if guidNameCount > 250 then
            guidToName = {}
            guidNameCount = 1
        end
    end
    guidToName[guid] = name
end

local function parseMoneyText(text)
    if isSecret(text) or type(text) ~= "string" then return 0 end
    local g = tonumber(text:match("(%d+)%s*[Gg]old")) or 0
    local s = tonumber(text:match("(%d+)%s*[Ss]ilver")) or 0
    local c = tonumber(text:match("(%d+)%s*[Cc]opper")) or 0
    return (g * 10000) + (s * 100) + c
end

local function ensureMobRec(npcID, fallbackName)
    if not AM.region then return nil end
    if type(AM.region.mobLoot) ~= "table" then AM.region.mobLoot = {} end
    local rec = AM.region.mobLoot[npcID]
    if not rec then
        rec = {
            name = fallbackName or ("NPC #" .. npcID),
            zone = (GetRealZoneText and GetRealZoneText()) or "",
            kills = 0,
            coinKills = 0,
            totalCoin = 0,
            minCoin = nil,
            maxCoin = nil,
            drops = {},
            lastSeen = time(),
        }
        AM.region.mobLoot[npcID] = rec
    else
        if fallbackName and fallbackName ~= "" and (not rec.name or rec.name:match("^NPC #")) then
            rec.name = fallbackName
        end
        if (not rec.zone or rec.zone == "") and GetRealZoneText then
            rec.zone = GetRealZoneText() or ""
        end
        rec.lastSeen = time()
    end
    return rec
end

local function ensureNodeRec(objID, fallbackName)
    if not AM.region then return nil end
    if type(AM.region.nodeLoot) ~= "table" then AM.region.nodeLoot = {} end
    local rec = AM.region.nodeLoot[objID]
    if not rec then
        rec = {
            name = fallbackName or ("Node #" .. objID),
            zone = (GetRealZoneText and GetRealZoneText()) or "",
            veins = 0,
            taps = 0,
            drops = {},
            lastSeen = time(),
        }
        AM.region.nodeLoot[objID] = rec
    else
        if fallbackName and fallbackName ~= "" and (not rec.name or rec.name:match("^Node #")) then
            rec.name = fallbackName
        end
        if (not rec.zone or rec.zone == "") and GetRealZoneText then
            rec.zone = GetRealZoneText() or ""
        end
        rec.lastSeen = time()
    end
    return rec
end

local function getRecentNodeName(isFishing)
    if isFishing and lastFishingPoolName and (time() - lastFishingPoolTime) <= 45 then
        return lastFishingPoolName
    end
    if lastCastTarget and (time() - lastCastTime) <= 10 then
        return lastCastTarget
    end
    if GameTooltipTextLeft1 and GameTooltipTextLeft1.GetText and not (InCombatLockdown and InCombatLockdown()) then
        local ok, txt = pcall(GameTooltipTextLeft1.GetText, GameTooltipTextLeft1)
        if ok and (not isSecret(txt)) and type(txt) == "string" and txt ~= "" then
            return txt
        end
    end
    return nil
end

local function captureLootWindow()
    if lootWindowCaptured then return end
    if not AM.region or not GetNumLootItems then return end
    local num = GetNumLootItems() or 0
    if num == 0 then return end
    lootWindowCaptured = true

    local fallbackTargetGUID = nil
    local fallbackTargetName = nil
    if not (InCombatLockdown and InCombatLockdown()) then
        local okG, g = pcall(UnitGUID, "target")
        local okN, n = pcall(UnitName, "target")
        if okG and not isSecret(g) then fallbackTargetGUID = g end
        if okN and not isSecret(n) then fallbackTargetName = n end
        if fallbackTargetGUID and fallbackTargetName then
            rememberGuidName(fallbackTargetGUID, fallbackTargetName)
        end
    end

    local touchedAny = false
    local tappedNodeThisOpen = {}
    local isFishing = false
    if IsFishingLoot then
        local okF, fRes = pcall(IsFishingLoot)
        if okF and fRes then isFishing = true end
    end
    local MONEY_TYPE = (Enum and Enum.LootSlotType and Enum.LootSlotType.Money) or LOOT_SLOT_MONEY or 2
    local ITEM_TYPE  = (Enum and Enum.LootSlotType and Enum.LootSlotType.Item) or LOOT_SLOT_ITEM or 1

    -- Fishing pools in Classic/Forever often return empty GetLootSourceInfo; capture named pools hovered within 45s
    if isFishing and lastFishingPoolName and (time() - lastFishingPoolTime) <= 45 then
        local poolName = lastFishingPoolName
        local poolObjID = hashFishingPoolID(poolName)
        local rec = ensureNodeRec(poolObjID, poolName)
        if rec then
            local now = time()
            local isNewPool = (lastFishingPoolPinName ~= poolName) or ((now - lastFishingPoolPinT) > 90)
            if isNewPool then
                rec.veins = (rec.veins or 0) + 1
                lastFishingPoolPinName = poolName
                if activeSession then activeSession.veins = activeSession.veins + 1 end
            end
            lastFishingPoolPinT = now
            rec.taps = (rec.taps or 0) + 1
            for slot = 1, num do
                local slotType = GetLootSlotType and GetLootSlotType(slot)
                if slotType == ITEM_TYPE then
                    local _, lootName, lootQty = nil, nil, 1
                    if GetLootSlotInfo then _, lootName, lootQty = GetLootSlotInfo(slot) end
                    lootQty = (lootQty and lootQty > 0) and lootQty or 1
                    local link = GetLootSlotLink and GetLootSlotLink(slot)
                    local itemID = (not isSecret(link)) and link and tonumber(link:match("item:(%d+)"))
                    if itemID and itemID > 0 then
                        if AM.Core and AM.Core.CacheItemMeta then
                            AM.Core.CacheItemMeta(itemID, (not isSecret(lootName)) and lootName or nil)
                        end
                        rec.drops[itemID] = (rec.drops[itemID] or 0) + lootQty
                        if activeSession then
                            activeSession.drops[itemID] = (activeSession.drops[itemID] or 0) + lootQty
                        end
                        if AM.NodeMap and AM.NodeMap.RecordPin then
                            AM.NodeMap.RecordPin(poolName, isNewPool, itemID, lootQty)
                            isNewPool = false
                        end
                        touchedAny = true
                    end
                end
            end
            if touchedAny then
                AM.Notify("MOB_LOOT_UPDATED")
            end
            return
        end
    end

    for slot = 1, num do
        local slotType = GetLootSlotType and GetLootSlotType(slot)
        local _, lootName, lootQty = nil, nil, 1
        if GetLootSlotInfo then
            _, lootName, lootQty = GetLootSlotInfo(slot)
        end
        lootQty = (lootQty and lootQty > 0) and lootQty or 1

        local sources = {}
        if GetLootSourceInfo then
            local raw = { GetLootSourceInfo(slot) }
            for k = 1, #raw, 2 do
                local g = raw[k]
                local q = tonumber(raw[k + 1]) or lootQty
                if (not isSecret(g)) and type(g) == "string" then
                    table.insert(sources, { guid = g, qty = q })
                end
            end
        end
        if #sources == 0 and fallbackTargetGUID then
            table.insert(sources, { guid = fallbackTargetGUID, qty = lootQty })
        end

        for _, src in ipairs(sources) do
            local kind, objID = parseGuidInfo(src.guid)
            if kind == "MOB" and objID then
                local slotTag = "M"
                if slotType == ITEM_TYPE then
                    local preLink = GetLootSlotLink and GetLootSlotLink(slot)
                    local preID = (not isSecret(preLink)) and preLink and tonumber(preLink:match("item:(%d+)"))
                    slotTag = preID and ("I" .. preID) or "I0"
                end
                local slotKey = src.guid .. ":" .. slotTag .. ":" .. slot
                if not seenSlots[slotKey] then
                    seenSlotCount = seenSlotCount + 1
                    if seenSlotCount > 2000 then seenSlots = {}; seenSlotCount = 1 end
                    seenSlots[slotKey] = true

                    local mName = guidToName[src.guid] or ((src.guid == fallbackTargetGUID) and fallbackTargetName) or nil
                    local rec = ensureMobRec(objID, mName)
                    if rec then
                        if not seenCorpses[src.guid] then
                            seenCorpseCount = seenCorpseCount + 1
                            if seenCorpseCount > 600 then seenCorpses = {}; seenCorpseCount = 1 end
                            seenCorpses[src.guid] = true
                            rec.kills = (rec.kills or 0) + 1
                            if activeSession then activeSession.kills = activeSession.kills + 1 end
                        end

                        if slotType == MONEY_TYPE then
                            local copper = parseMoneyText(lootName)
                            if copper > 0 then
                                local share = math.max(1, math.floor(copper / #sources + 0.5))
                                rec.totalCoin = (rec.totalCoin or 0) + share
                                rec.coinKills = (rec.coinKills or 0) + 1
                                if (not rec.minCoin) or share < rec.minCoin then rec.minCoin = share end
                                if (not rec.maxCoin) or share > rec.maxCoin then rec.maxCoin = share end
                                if activeSession then activeSession.coin = activeSession.coin + share end
                                touchedAny = true
                            end
                        elseif slotType == ITEM_TYPE then
                            local link = GetLootSlotLink and GetLootSlotLink(slot)
                            local itemID = (not isSecret(link)) and link and tonumber(link:match("item:(%d+)"))
                            if itemID and itemID > 0 then
                                if AM.Core and AM.Core.CacheItemMeta then
                                    AM.Core.CacheItemMeta(itemID, (not isSecret(lootName)) and lootName or nil)
                                end
                                local q = (src.qty and src.qty > 0) and src.qty or lootQty
                                rec.drops[itemID] = (rec.drops[itemID] or 0) + q
                                if activeSession then
                                    activeSession.drops[itemID] = (activeSession.drops[itemID] or 0) + q
                                end
                                touchedAny = true
                            end
                        end
                    end
                end
            elseif kind == "NODE" and objID then
                -- Mining veins can be tapped multiple times; dedupe per open window via tappedNodeThisOpen + tap counter
                local rec = ensureNodeRec(objID, getRecentNodeName(isFishing))
                if rec then
                    local isNewVein = false
                    if not seenNodes[src.guid] then
                        seenNodeCount = seenNodeCount + 1
                        if seenNodeCount > 600 then seenNodes = {}; seenNodeCount = 1 end
                        seenNodes[src.guid] = true
                        rec.veins = (rec.veins or 0) + 1
                        isNewVein = true
                        if activeSession then activeSession.veins = activeSession.veins + 1 end
                    end
                    if not tappedNodeThisOpen[src.guid] then
                        tappedNodeThisOpen[src.guid] = true
                        rec.taps = (rec.taps or 0) + 1
                    end
                    local lootedItemID, lootedQty = nil, nil
                    local nodeSlotKey = src.guid .. ":t" .. tostring(rec.taps) .. ":" .. slot
                    if not seenSlots[nodeSlotKey] then
                        seenSlotCount = seenSlotCount + 1
                        if seenSlotCount > 2000 then seenSlots = {}; seenSlotCount = 1 end
                        seenSlots[nodeSlotKey] = true
                        if slotType == ITEM_TYPE then
                            local link = GetLootSlotLink and GetLootSlotLink(slot)
                            local itemID = (not isSecret(link)) and link and tonumber(link:match("item:(%d+)"))
                            if itemID and itemID > 0 then
                                if AM.Core and AM.Core.CacheItemMeta then
                                    AM.Core.CacheItemMeta(itemID, (not isSecret(lootName)) and lootName or nil)
                                end
                                local q = (src.qty and src.qty > 0) and src.qty or lootQty
                                rec.drops[itemID] = (rec.drops[itemID] or 0) + q
                                lootedItemID, lootedQty = itemID, q
                                if activeSession then
                                    activeSession.drops[itemID] = (activeSession.drops[itemID] or 0) + q
                                end
                                touchedAny = true
                            end
                        end
                    end
                    if AM.NodeMap and AM.NodeMap.RecordPin then
                        AM.NodeMap.RecordPin(rec.name, isNewVein, lootedItemID, lootedQty)
                    end
                end
            end
        end
    end

    if touchedAny then
        AM.Notify("MOB_LOOT_UPDATED")
    end
end

-- Live valuation of a single dropped item unit (matches Future Gains: max(vendor, net AH))
local function getDropUnitValue(itemID)
    local name, quality, sellPrice
    if AM.Core and AM.Core.GetCachedItemBasic then
        name, quality, sellPrice = AM.Core.GetCachedItemBasic(itemID)
    else
        local _
        name, _, quality, _, _, _, _, _, _, _, sellPrice = AM.Core.GetItemInfo(itemID)
    end
    sellPrice = sellPrice or 0
    quality = quality or 1
    local val = sellPrice
    if quality >= 1 then
        local ahMin = AM.Core.GetBestKnownPrice(itemID)
        if ahMin and ahMin > 0 then
            local netAH = math.floor(ahMin * 0.95)
            local estDep = math.floor(sellPrice * 0.15)
            if (netAH - estDep) > sellPrice then
                val = netAH
            end
        end
    end
    return val, name
end

local function isSkinItem(itemID)
    local classID, subClassID
    if C_Item and C_Item.GetItemInfoInstant then
        _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
    elseif GetItemInfoInstant then
        _, _, _, _, _, classID, subClassID = GetItemInfoInstant(itemID)
    end
    return (classID == 7 and subClassID == 6)
end

local function evaluateDropTable(drops, divisor)
    local totalItemVal = 0
    local dropList = {}
    local skinList = {}
    divisor = math.max(1, divisor or 1)
    if type(drops) == "table" then
        for itemID, qty in pairs(drops) do
            if qty and qty > 0 then
                local unitVal, name = getDropUnitValue(itemID)
                local totalVal = unitVal * qty
                totalItemVal = totalItemVal + totalVal
                local entry = {
                    id = itemID,
                    name = name or ("Item #" .. itemID),
                    qty = qty,
                    ratePct = (qty / divisor) * 100,
                    evPerUnit = totalVal / divisor,
                }
                table.insert(dropList, entry)
                if isSkinItem(itemID) then
                    table.insert(skinList, entry)
                end
            end
        end
    end
    table.sort(dropList, function(a, b)
        if a.evPerUnit ~= b.evPerUnit then return a.evPerUnit > b.evPerUnit end
        return a.qty > b.qty
    end)
    table.sort(skinList, function(a, b)
        if a.ratePct ~= b.ratePct then return a.ratePct > b.ratePct end
        return a.evPerUnit > b.evPerUnit
    end)
    local topDrops = {}
    for i = 1, math.min(2, #dropList) do topDrops[i] = dropList[i] end
    local skinDrops = {}
    for i = 1, math.min(3, #skinList) do skinDrops[i] = skinList[i] end
    return totalItemVal, topDrops, skinDrops
end

function MobLoot.EvaluateMob(npcID)
    if not AM.region or type(AM.region.mobLoot) ~= "table" or not npcID then return nil end
    local rec = AM.region.mobLoot[npcID]
    if not rec or (rec.kills or 0) <= 0 then return nil end

    local kills = rec.kills
    local totalCoin = rec.totalCoin or 0
    local totalItemVal, topDrops, skinDrops = evaluateDropTable(rec.drops, kills)

    return {
        npcID = npcID,
        name = rec.name or ("NPC #" .. npcID),
        zone = rec.zone or "",
        kills = kills,
        calibrated = (kills >= CALIBRATION_KILLS),
        calibrationTarget = CALIBRATION_KILLS,
        evPerKill = (totalCoin + totalItemVal) / kills,
        avgCoin = totalCoin / kills,
        avgItems = totalItemVal / kills,
        minCoin = rec.minCoin,
        maxCoin = rec.maxCoin,
        topDrops = topDrops,
        skinDrops = skinDrops,
    }
end

function MobLoot.GetCalibratedRank(npcID)
    if not AM.region or type(AM.region.mobLoot) ~= "table" or not npcID then return nil, 0, nil end
    local rec = AM.region.mobLoot[npcID]
    if not rec or (rec.kills or 0) < CALIBRATION_KILLS then return nil, 0, nil end

    local cal = {}
    for id, r in pairs(AM.region.mobLoot) do
        if type(r) == "table" and (r.kills or 0) >= CALIBRATION_KILLS then
            local ev = MobLoot.EvaluateMob(id)
            if ev then
                table.insert(cal, { id = id, ev = ev.evPerKill or 0, kills = ev.kills or 0 })
            end
        end
    end
    local total = #cal
    if total < 3 then return nil, total, nil end

    table.sort(cal, function(a, b)
        if a.ev ~= b.ev then return a.ev > b.ev end
        return a.kills > b.kills
    end)

    for rank, entry in ipairs(cal) do
        if entry.id == npcID then
            local tier = "RANKED"
            if rank == 1 then
                tier = "MOST_WANTED"
            elseif (rank / total) <= 0.25 then
                tier = "HIGH_BOUNTY"
            elseif (rank / total) > 0.75 then
                tier = "LOW_BOUNTY"
            end
            return rank, total, tier
        end
    end
    return nil, total, nil
end

function MobLoot.GetRankedMobs(minKills)
    local out = {
        mobs = {},
        totalMobs = 0,
        calibratedMobs = 0,
        totalKills = 0,
        bestEV = 0,
        weightedEV = 0,
    }
    if not AM.region or type(AM.region.mobLoot) ~= "table" then return out end
    minKills = minKills or 1

    local totalValueAll = 0
    for npcID, rec in pairs(AM.region.mobLoot) do
        if type(rec) == "table" and (rec.kills or 0) > 0 then
            out.totalMobs = out.totalMobs + 1
            out.totalKills = out.totalKills + rec.kills
            local ev = MobLoot.EvaluateMob(npcID)
            if ev then
                if ev.calibrated then out.calibratedMobs = out.calibratedMobs + 1 end
                totalValueAll = totalValueAll + (ev.evPerKill * ev.kills)
                if ev.kills >= minKills then
                    table.insert(out.mobs, ev)
                end
            end
        end
    end

    table.sort(out.mobs, function(a, b)
        if a.evPerKill ~= b.evPerKill then return a.evPerKill > b.evPerKill end
        return a.kills > b.kills
    end)

    if out.mobs[1] then out.bestEV = out.mobs[1].evPerKill end
    if out.totalKills > 0 then out.weightedEV = totalValueAll / out.totalKills end
    return out
end

function MobLoot.GetRankedNodes()
    local out = {
        nodes = {},
        totalTypes = 0,
        totalVeins = 0,
        bestEV = 0,
    }
    if not AM.region or type(AM.region.nodeLoot) ~= "table" then return out end

    for objID, rec in pairs(AM.region.nodeLoot) do
        if type(rec) == "table" and (rec.veins or 0) > 0 then
            out.totalTypes = out.totalTypes + 1
            out.totalVeins = out.totalVeins + rec.veins
            local totalVal, topDrops = evaluateDropTable(rec.drops, rec.veins)
            table.insert(out.nodes, {
                objID = objID,
                name = rec.name or ("Node #" .. objID),
                zone = rec.zone or "",
                veins = rec.veins,
                taps = rec.taps or rec.veins,
                evPerVein = totalVal / rec.veins,
                topDrops = topDrops,
            })
        end
    end

    table.sort(out.nodes, function(a, b)
        if a.evPerVein ~= b.evPerVein then return a.evPerVein > b.evPerVein end
        return a.veins > b.veins
    end)

    if out.nodes[1] then out.bestEV = out.nodes[1].evPerVein end
    return out
end

-- Aggregate & evaluate any mining vein / herb node by its world tooltip name
function MobLoot.EvaluateNodeByName(nodeName)
    if not AM.region or type(AM.region.nodeLoot) ~= "table" or type(nodeName) ~= "string" then return nil end
    local needle = nodeName:match("^%s*(.-)%s*$")
    if not needle or needle == "" then return nil end
    local lowerNeedle = needle:lower()

    local totalVeins = 0
    local totalTaps = 0
    local mergedDrops = {}
    local displayName = needle

    for _, rec in pairs(AM.region.nodeLoot) do
        if type(rec) == "table" and (rec.veins or 0) > 0 and type(rec.name) == "string" then
            if rec.name:lower() == lowerNeedle then
                displayName = rec.name
                totalVeins = totalVeins + rec.veins
                totalTaps = totalTaps + (rec.taps or rec.veins)
                if type(rec.drops) == "table" then
                    for itemID, qty in pairs(rec.drops) do
                        mergedDrops[itemID] = (mergedDrops[itemID] or 0) + (qty or 0)
                    end
                end
            end
        end
    end

    if totalVeins <= 0 then return nil end
    local totalVal, topDrops = evaluateDropTable(mergedDrops, totalVeins)
    return {
        name = displayName,
        veins = totalVeins,
        taps = totalTaps,
        evPerVein = totalVal / totalVeins,
        topDrops = topDrops,
    }
end

-- =========================================================================
-- FARM SESSION GOLD/HOUR TRACKER
-- =========================================================================
function MobLoot.FormatDuration(sec)
    sec = math.max(0, math.floor(sec or 0))
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then
        return string.format("%dh %02dm", h, m)
    elseif m > 0 then
        return string.format("%dm %02ds", m, s)
    end
    return string.format("%ds", s)
end

function MobLoot.IsSessionActive()
    return activeSession ~= nil
end

function MobLoot.StartSession()
    activeSession = {
        startedAt = time(),
        zone = (GetRealZoneText and GetRealZoneText()) or "Azeroth",
        kills = 0,
        veins = 0,
        coin = 0,
        drops = {},
    }
    print("|cff38bdf8[Azeroth Meteorology]|r Started Farm Session in " .. activeSession.zone .. ".")
    AM.Notify("MOB_LOOT_UPDATED")
    return activeSession
end

function MobLoot.GetActiveSessionStats()
    if not activeSession then return nil end
    local elapsed = math.max(1, time() - activeSession.startedAt)
    local itemVal = evaluateDropTable(activeSession.drops, 1)
    local totalVal = (activeSession.coin or 0) + itemVal
    local gph = (totalVal / elapsed) * 3600
    return {
        zone = activeSession.zone,
        elapsed = elapsed,
        elapsedStr = MobLoot.FormatDuration(elapsed),
        kills = activeSession.kills or 0,
        veins = activeSession.veins or 0,
        coin = activeSession.coin or 0,
        itemVal = itemVal,
        totalVal = totalVal,
        goldPerHour = gph,
    }
end

function MobLoot.StopSession()
    if not activeSession or not AM.region then return nil end
    local st = MobLoot.GetActiveSessionStats()
    if type(AM.region.farmSessions) ~= "table" then AM.region.farmSessions = {} end
    if st and (st.kills > 0 or st.veins > 0 or st.totalVal > 0) then
        table.insert(AM.region.farmSessions, 1, {
            t = activeSession.startedAt,
            zone = st.zone,
            elapsed = st.elapsed,
            kills = st.kills,
            veins = st.veins,
            totalVal = math.floor(st.totalVal + 0.5),
            goldPerHour = math.floor(st.goldPerHour + 0.5),
        })
        while #AM.region.farmSessions > 50 do
            table.remove(AM.region.farmSessions)
        end
        print(string.format("|cff38bdf8[Azeroth Meteorology]|r Saved Farm Session (%s, %s): +%s (%s/hr).",
            st.zone, st.elapsedStr, AM.Core.FormatGold(st.totalVal, true), AM.Core.FormatGold(st.goldPerHour, true)))
    else
        print("|cff38bdf8[Azeroth Meteorology]|r Ended empty Farm Session (not saved).")
    end
    activeSession = nil
    AM.Notify("MOB_LOOT_UPDATED")
    return st
end

function MobLoot.DeleteSession(idx)
    if not AM.region or type(AM.region.farmSessions) ~= "table" or not idx then return end
    if AM.region.farmSessions[idx] then
        table.remove(AM.region.farmSessions, idx)
        AM.Notify("MOB_LOOT_UPDATED")
    end
end

-- Event hooks (zero COMBAT_LOG_EVENT_UNFILTERED; 100% 12.x/Forever safe)
local mlFrame = CreateFrame("Frame")
mlFrame:RegisterEvent("LOOT_READY")
mlFrame:RegisterEvent("LOOT_OPENED")
mlFrame:RegisterEvent("LOOT_CLOSED")
mlFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
mlFrame:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
if mlFrame.RegisterUnitEvent then
    mlFrame:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
else
    mlFrame:RegisterEvent("UNIT_SPELLCAST_SENT")
end

mlFrame:SetScript("OnEvent", function(_, event, unit, target)
    if event == "LOOT_READY" or event == "LOOT_OPENED" then
        pcall(captureLootWindow)
    elseif event == "LOOT_CLOSED" then
        lootWindowCaptured = false
    elseif event == "UNIT_SPELLCAST_SENT" then
        if unit == "player" and (not isSecret(target)) and type(target) == "string" and target ~= "" then
            lastCastTarget = target
            lastCastTime = time()
        end
    elseif event == "PLAYER_TARGET_CHANGED" then
        if InCombatLockdown and InCombatLockdown() then return end
        local okG, g = pcall(UnitGUID, "target")
        local okN, n = pcall(UnitName, "target")
        if okG and okN and g and n then rememberGuidName(g, n) end
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        if InCombatLockdown and InCombatLockdown() then return end
        local okG, g = pcall(UnitGUID, "mouseover")
        local okN, n = pcall(UnitName, "mouseover")
        if okG and okN and g and n then rememberGuidName(g, n) end
    end
end)

if GameTooltip and GameTooltip.HookScript then
    pcall(GameTooltip.HookScript, GameTooltip, "OnShow", function()
        if InCombatLockdown and InCombatLockdown() then return end
        if not (GameTooltipTextLeft1 and GameTooltipTextLeft1.GetText) then return end
        local ok, txt = pcall(GameTooltipTextLeft1.GetText, GameTooltipTextLeft1)
        if ok and (not isSecret(txt)) and type(txt) == "string" and isFishingPoolName(txt) then
            lastFishingPoolName = txt
            lastFishingPoolTime = time()
        end
    end)
end

function MobLoot.DeleteMob(npcID)
    if not AM.region or type(AM.region.mobLoot) ~= "table" or not npcID then return false end
    if AM.region.mobLoot[npcID] then
        AM.region.mobLoot[npcID] = nil
        AM.Publish("MOB_LOOT_UPDATED")
        return true
    end
    return false
end

function MobLoot.CountUncalibratedMobs(minKills)
    minKills = minKills or 10
    if not AM.region or type(AM.region.mobLoot) ~= "table" then return 0 end
    local n = 0
    for _, rec in pairs(AM.region.mobLoot) do
        if type(rec) == "table" and (rec.kills or 0) < minKills then
            n = n + 1
        end
    end
    return n
end

function MobLoot.PruneUncalibratedMobs(minKills)
    minKills = minKills or 10
    if not AM.region or type(AM.region.mobLoot) ~= "table" then return 0 end
    local removed = 0
    for npcID, rec in pairs(AM.region.mobLoot) do
        if type(rec) == "table" and (rec.kills or 0) < minKills then
            AM.region.mobLoot[npcID] = nil
            removed = removed + 1
        end
    end
    if removed > 0 then
        AM.Publish("MOB_LOOT_UPDATED")
    end
    return removed
end

function MobLoot.DeleteNode(objID)
    if not AM.region or type(AM.region.nodeLoot) ~= "table" or not objID then return false end
    if AM.region.nodeLoot[objID] then
        AM.region.nodeLoot[objID] = nil
        AM.Publish("MOB_LOOT_UPDATED")
        return true
    end
    return false
end

function MobLoot.DeleteFarmSession(idx)
    if not AM.region or type(AM.region.farmSessions) ~= "table" then return false end
    idx = tonumber(idx)
    if idx and idx >= 1 and idx <= #AM.region.farmSessions then
        table.remove(AM.region.farmSessions, idx)
        AM.Publish("MOB_LOOT_UPDATED")
        return true
    end
    return false
end

-- One-time fix for pre-v1.3.4 nodeLoot rows doubled by LOOT_READY + LOOT_OPENED firing on the same tap
AM.Subscribe(function(event)
    if event == "DB_READY" and AM.region and type(AM.region.nodeLoot) == "table" and not AM.region.nodeLootFixedV134 then
        AM.region.nodeLootFixedV134 = true
        for _, rec in pairs(AM.region.nodeLoot) do
            if type(rec) == "table" then
                if rec.taps and rec.taps > (rec.veins or 1) then
                    rec.taps = math.max(rec.veins or 1, math.floor(rec.taps / 2 + 0.5))
                end
                if type(rec.drops) == "table" then
                    for itemID, qty in pairs(rec.drops) do
                        if type(qty) == "number" and qty > 1 then
                            rec.drops[itemID] = math.max(1, math.floor(qty / 2 + 0.5))
                        end
                    end
                end
            end
        end
    end
end)
