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
local activeSession = nil
local lootWindowCaptured = false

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

local function getRecentNodeName()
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
    local MONEY_TYPE = (Enum and Enum.LootSlotType and Enum.LootSlotType.Money) or LOOT_SLOT_MONEY or 2
    local ITEM_TYPE  = (Enum and Enum.LootSlotType and Enum.LootSlotType.Item) or LOOT_SLOT_ITEM or 1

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
                local rec = ensureNodeRec(objID, getRecentNodeName())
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
                    if MobLoot._RecordNodeMapPin then
                        MobLoot._RecordNodeMapPin(rec.name, isNewVein, lootedItemID, lootedQty)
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

-- =========================================================================
-- GATHERING NODE WORLD MAP PINS (Taint-Free Canvas Overlay + Ore Color Codes)
-- =========================================================================
local NODE_MERGE_RADIUS_SQ = 0.0085 * 0.0085
local MAX_PINS_PER_ZONE = 200
local nodeMapOverlay = nil
local nodeMapToolbar = nil
local nodeMapPins = {}
local nodeMapBubbles = {}
local nodeMapHooked = false
local nodePreviewPins = nil

local function classifyNodeStyle(nodeName)
    local low = tostring(nodeName or ""):lower()
    if low:find("chest", 1, true) or low:find("footlocker", 1, true) or low:find("crate", 1, true) or low:find("trunk", 1, true) or low:find("lockbox", 1, true) then
        return nil
    elseif low:find("pyrite", 1, true) then
        return "ORE", "Py", { 0.98, 0.72, 0.15, 0.96 }, { 0.30, 0.18, 0.02, 1 }, 9
    elseif low:find("dark iron", 1, true) then
        return "ORE", "Di", { 0.78, 0.35, 0.95, 0.96 }, { 0.22, 0.08, 0.30, 1 }, 8
    elseif low:find("thorium", 1, true) then
        return "ORE", "Th", { 0.75, 0.52, 0.98, 0.96 }, { 0.22, 0.10, 0.34, 1 }, 7
    elseif low:find("truesilver", 1, true) then
        return "ORE", "Ts", { 0.22, 0.78, 0.98, 0.96 }, { 0.05, 0.22, 0.32, 1 }, 6
    elseif low:find("mithril", 1, true) then
        return "ORE", "Mi", { 0.18, 0.83, 0.75, 0.96 }, { 0.04, 0.24, 0.22, 1 }, 5
    elseif low:find("gold", 1, true) then
        return "ORE", "Au", { 1.00, 0.84, 0.08, 0.96 }, { 0.32, 0.24, 0.02, 1 }, 4
    elseif low:find("iron", 1, true) then
        return "ORE", "Fe", { 0.42, 0.65, 0.96, 0.96 }, { 0.10, 0.18, 0.32, 1 }, 3
    elseif low:find("silver", 1, true) then
        return "ORE", "Ag", { 0.78, 0.92, 1.00, 0.96 }, { 0.18, 0.26, 0.34, 1 }, 2
    elseif low:find("tin", 1, true) then
        return "ORE", "Sn", { 0.76, 0.80, 0.86, 0.96 }, { 0.20, 0.23, 0.28, 1 }, 1
    elseif low:find("copper", 1, true) then
        return "ORE", "Cu", { 0.86, 0.48, 0.22, 0.96 }, { 0.28, 0.14, 0.04, 1 }, 0
    elseif low:find("vein", 1, true) or low:find("deposit", 1, true) or low:find("ooze", 1, true) then
        return "ORE", "Or", { 0.68, 0.76, 0.86, 0.96 }, { 0.18, 0.22, 0.28, 1 }, 1
    else
        return "HERB", "H", { 0.20, 0.83, 0.50, 0.96 }, { 0.04, 0.24, 0.14, 1 }, 0
    end
end

local function getPlayerOpenWorldCoords()
    if IsInInstance then
        local okI, inInst = pcall(IsInInstance)
        if okI and inInst then return nil, nil, nil end
    end
    if not C_Map or not C_Map.GetBestMapForUnit or not C_Map.GetPlayerMapPosition then
        return nil, nil, nil
    end
    local okM, mapID = pcall(C_Map.GetBestMapForUnit, "player")
    if not okM or isSecret(mapID) or type(mapID) ~= "number" or mapID <= 0 then
        return nil, nil, nil
    end
    local okP, pos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
    if not okP or type(pos) ~= "table" then return mapID, nil, nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if not x or not y or (x == 0 and y == 0) then return mapID, nil, nil end
    x = math.floor(x * 10000 + 0.5) / 10000
    y = math.floor(y * 10000 + 0.5) / 10000
    return mapID, x, y
end

local refreshNodeMapOverlay -- forward declaration

function MobLoot._RecordNodeMapPin(nodeName, isNewVein, lootedItemID, lootedQty)
    if not AM.region then return end
    if type(AM.region.nodePins) ~= "table" then AM.region.nodePins = {} end
    if type(nodeName) ~= "string" or nodeName == "" or nodeName:find("^Node #") then return end
    local mapID, x, y = getPlayerOpenWorldCoords()
    if not mapID or not x or not y then return end

    local cat, _, _, _, rank = classifyNodeStyle(nodeName)
    if not cat then return end
    local zoneList = AM.region.nodePins[mapID]
    if type(zoneList) ~= "table" then
        zoneList = {}
        AM.region.nodePins[mapID] = zoneList
    end

    local pin = nil
    for i = 1, #zoneList do
        local p = zoneList[i]
        if type(p) == "table" and p.cat == cat and p.x and p.y then
            local dx = p.x - x
            local dy = p.y - y
            if (dx * dx + dy * dy) <= NODE_MERGE_RADIUS_SQ then
                pin = p
                break
            end
        end
    end

    local now = time()
    if not pin then
        if #zoneList >= MAX_PINS_PER_ZONE then return end
        pin = {
            x = x,
            y = y,
            cat = cat,
            name = nodeName,
            zone = (GetRealZoneText and GetRealZoneText()) or "",
            veins = isNewVein and 1 or 1,
            nodes = { [nodeName] = 1 },
            drops = {},
            lastT = now,
        }
        table.insert(zoneList, pin)
    else
        pin.lastT = now
        if type(pin.nodes) ~= "table" then pin.nodes = {} end
        if isNewVein then
            pin.veins = (pin.veins or 0) + 1
            pin.nodes[nodeName] = (pin.nodes[nodeName] or 0) + 1
        elseif not pin.nodes[nodeName] then
            pin.nodes[nodeName] = 1
        end
        -- Display the highest-tier ore seen at this exact spawn rock (e.g. Gold over Iron, Silver over Tin)
        local _, _, _, _, curRank = classifyNodeStyle(pin.name)
        if rank > curRank then
            pin.name = nodeName
        end
    end

    if lootedItemID and lootedItemID > 0 and lootedQty and lootedQty > 0 then
        if type(pin.drops) ~= "table" then pin.drops = {} end
        pin.drops[lootedItemID] = (pin.drops[lootedItemID] or 0) + lootedQty
    end

    if refreshNodeMapOverlay and WorldMapFrame and WorldMapFrame:IsShown() then
        refreshNodeMapOverlay()
    end
end

local function styleNodeBox(frame, bg, border)
    if not frame or not frame.SetBackdrop then return end
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.95)
    frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or 1)
end

local function formatNodeAgo(ts)
    if type(ts) ~= "number" or ts <= 0 then return "" end
    local d = math.max(0, time() - ts)
    if d < 60 then return "just now"
    elseif d < 3600 then return math.floor(d / 60) .. "m ago"
    elseif d < 86400 then return math.floor(d / 3600) .. "h ago"
    else return math.floor(d / 86400) .. "d ago" end
end

local function ensureNodeMapFrames()
    if not WorldMapFrame or not WorldMapFrame.GetCanvas then return false end
    local canvas = WorldMapFrame:GetCanvas()
    if not canvas then return false end

    if not nodeMapOverlay then
        local ov = CreateFrame("Frame", "AzMetNodeMapOverlay", canvas)
        ov:SetAllPoints(canvas)
        ov:SetFrameLevel(2500)
        ov:EnableMouse(false)
        nodeMapOverlay = ov
    end

    if not nodeMapToolbar then
        local host = WorldMapFrame.ScrollContainer or WorldMapFrame
        local bar = CreateFrame("Frame", "AzMetNodeMapToolbar", host, "BackdropTemplate")
        bar:SetSize(336, 24)
        bar:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -10, 10)
        bar:SetFrameStrata("HIGH")
        bar:SetFrameLevel(200)
        bar:EnableMouse(true)
        styleNodeBox(bar, { 0.043, 0.063, 0.090, 0.95 }, { 0.220, 0.741, 0.973, 1 })

        local lbl = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lbl:SetPoint("LEFT", 7, 0)
        lbl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
        lbl:SetTextColor(0.220, 0.741, 0.973, 1)
        lbl:SetText("AM NODES:")

        local modes = {
            { key = "ALL",  label = "ALL",  w = 32 },
            { key = "ORE",  label = "ORE",  w = 32 },
            { key = "HERB", label = "HERB", w = 38 },
            { key = "OFF",  label = "OFF",  w = 30 },
        }
        bar._btns = {}
        local prev = lbl
        for idx, m in ipairs(modes) do
            local b = CreateFrame("Button", nil, bar, "BackdropTemplate")
            b:SetSize(m.w, 16)
            b:SetPoint("LEFT", prev, "RIGHT", (idx == 1) and 6 or 3, 0)
            styleNodeBox(b, { 0.075, 0.106, 0.149, 0.95 }, { 0.130, 0.195, 0.275, 1 })
            local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetPoint("CENTER")
            fs:SetFont(STANDARD_TEXT_FONT, 8, "")
            fs:SetText(m.label)
            b._label = fs
            b:SetScript("OnClick", function()
                if AM.settings then AM.settings.nodeMapMode = m.key end
                if refreshNodeMapOverlay then refreshNodeMapOverlay() end
            end)
            bar._btns[m.key] = b
            prev = b
        end

        local stat = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        stat:SetPoint("LEFT", prev, "RIGHT", 6, 0)
        stat:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
        stat:SetJustifyH("RIGHT")
        stat:SetWordWrap(false)
        stat:SetFont(STANDARD_TEXT_FONT, 9, "")
        stat:SetTextColor(0.54, 0.62, 0.72, 1)
        bar._stat = stat

        nodeMapToolbar = bar
    end
    return true
end

refreshNodeMapOverlay = function()
    if not AM.region or not WorldMapFrame or not WorldMapFrame:IsShown() then return end
    if not ensureNodeMapFrames() then return end

    local mode = (AM.settings and AM.settings.nodeMapMode) or "ALL"
    if nodeMapToolbar and nodeMapToolbar._btns then
        for k, b in pairs(nodeMapToolbar._btns) do
            local act = (k == mode)
            styleNodeBox(b, act and { 0.09, 0.19, 0.28, 1 } or { 0.075, 0.106, 0.149, 0.95 },
                act and { 0.220, 0.741, 0.973, 1 } or { 0.130, 0.195, 0.275, 1 })
            b._label:SetTextColor(act and 0.22 or 0.88, act and 0.74 or 0.92, act and 0.97 or 0.96, 1)
        end
        nodeMapToolbar:Show()
    end

    for _, p in ipairs(nodeMapPins) do p:Hide() end
    for _, b in ipairs(nodeMapBubbles) do b:Hide() end

    if mode == "OFF" then
        nodeMapOverlay:Hide()
        if nodeMapToolbar and nodeMapToolbar._stat then nodeMapToolbar._stat:SetText("Hidden") end
        return
    end

    local canvas = WorldMapFrame:GetCanvas()
    local cw = canvas and canvas:GetWidth() or 0
    local ch = canvas and canvas:GetHeight() or 0
    if cw <= 10 or ch <= 10 then return end

    local viewedMapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
    if not viewedMapID then return end
    local okI, mapInfo = pcall(C_Map.GetMapInfo, viewedMapID)
    local mapType = (okI and type(mapInfo) == "table" and mapInfo.mapType) or 3
    local viewedName = (okI and type(mapInfo) == "table" and mapInfo.name) or ""

    local function matchesMode(pin)
        if mode == "ALL" then return true end
        return pin.cat == mode
    end

    local allByMap = {}
    local function collectFrom(src)
        if type(src) ~= "table" then return end
        for mID, list in pairs(src) do
            if type(list) == "table" then
                for _, pin in ipairs(list) do
                    if type(pin) == "table" and matchesMode(pin) then
                        if not allByMap[mID] then allByMap[mID] = {} end
                        table.insert(allByMap[mID], pin)
                    end
                end
            end
        end
    end
    collectFrom(AM.region.nodePins)
    collectFrom(nodePreviewPins)

    nodeMapOverlay:SetFrameLevel(2500)
    nodeMapOverlay:Show()

    local directList = allByMap[viewedMapID]
    if mapType == 3 or (directList and #directList > 0) then
        directList = directList or {}
        for idx, pinData in ipairs(directList) do
            local p = nodeMapPins[idx]
            if not p then
                p = CreateFrame("Button", nil, nodeMapOverlay, "BackdropTemplate")
                p:SetSize(16, 16)
                p:SetFrameLevel(2505)
                p:EnableMouse(true)
                local sym = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                sym:SetPoint("CENTER", 0, 0)
                sym:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
                p._sym = sym
                nodeMapPins[idx] = p
            end

            local _, symTxt, fillCol, borderCol = classifyNodeStyle(pinData.name)
            fillCol = fillCol or { 0.42, 0.65, 0.96, 0.96 }
            borderCol = borderCol or { 0.08, 0.14, 0.24, 1 }
            symTxt = symTxt or "Or"
            p:ClearAllPoints()
            p:SetPoint("CENTER", nodeMapOverlay, "TOPLEFT", (pinData.x or 0.5) * cw, -((pinData.y or 0.5) * ch))
            p:SetFrameLevel(2505)
            styleNodeBox(p, fillCol, { 0.04, 0.06, 0.09, 1 })
            p._sym:SetTextColor(1, 1, 1, 1)
            p._sym:SetText(symTxt)

            p:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(tostring(pinData.name or "Node") .. (pinData.isPreview and " (Preview)" or ""), fillCol[1], fillCol[2], fillCol[3])
                GameTooltip:AddDoubleLine("Location:", string.format("%s (%.1f, %.1f)", tostring(pinData.zone ~= "" and pinData.zone or viewedName), (pinData.x or 0) * 100, (pinData.y or 0) * 100),
                    0.75, 0.82, 0.90, 0.85, 0.90, 0.95)
                GameTooltip:AddDoubleLine("Harvested Here:", string.format("%dx · %s", pinData.veins or 1, formatNodeAgo(pinData.lastT)),
                    0.75, 0.82, 0.90, 0.58, 0.64, 0.72)

                if type(pinData.nodes) == "table" then
                    local nParts = {}
                    for nName, cnt in pairs(pinData.nodes) do
                        table.insert(nParts, string.format("%s (%dx)", nName, cnt))
                    end
                    if #nParts > 1 then
                        table.sort(nParts)
                        GameTooltip:AddLine("Spawn Types Here: " .. table.concat(nParts, ", "), 0.96, 0.80, 0.25, true)
                    end
                end

                local ev = MobLoot.EvaluateNodeByName and MobLoot.EvaluateNodeByName(pinData.name)
                if ev and ev.evPerVein and ev.evPerVein > 0 then
                    GameTooltip:AddDoubleLine("Avg Vein Value:", "~" .. AM.Core.FormatGoldColored(ev.evPerVein, true) .. " / vein",
                        0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
                end

                if type(pinData.drops) == "table" and next(pinData.drops) ~= nil then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Loot Pulled at This Spot:", 0.58, 0.64, 0.72)
                    local dRows = {}
                    for itemID, qty in pairs(pinData.drops) do
                        local nm = (AM.Core.GetCachedItemBasic and AM.Core.GetCachedItemBasic(itemID)) or AM.Core.GetItemInfo(itemID) or ("Item #" .. itemID)
                        table.insert(dRows, { name = nm, qty = qty })
                    end
                    table.sort(dRows, function(a, b) return a.qty > b.qty end)
                    for i = 1, math.min(6, #dRows) do
                        GameTooltip:AddDoubleLine("  " .. dRows[i].name, "x" .. tostring(dRows[i].qty),
                            0.85, 0.90, 0.95, 0.22, 0.74, 0.97)
                    end
                end
                GameTooltip:Show()
            end)
            p:SetScript("OnLeave", function() GameTooltip:Hide() end)
            p:Show()
        end

        if nodeMapToolbar and nodeMapToolbar._stat then
            local pTag = nodePreviewPins and " [TEST]" or ""
            nodeMapToolbar._stat:SetText(string.format("%d node%s%s", #directList, (#directList == 1) and "" or "s", pTag))
        end
        return
    end

    if (mapType == 1 or mapType == 2) and C_Map and C_Map.GetMapRectOnMap then
        local bIdx, totalNodes = 0, 0
        for zMapID, list in pairs(allByMap) do
            if #list > 0 then
                local okR, minX, maxX, minY, maxY = pcall(C_Map.GetMapRectOnMap, zMapID, viewedMapID)
                if okR and type(minX) == "number" and type(maxX) == "number" and type(minY) == "number" and type(maxY) == "number" and maxX > minX and maxY > minY then
                    bIdx = bIdx + 1
                    totalNodes = totalNodes + #list
                    local cx = (minX + maxX) * 0.5 + 0.016
                    local cy = (minY + maxY) * 0.5 + 0.018
                    local bub = nodeMapBubbles[bIdx]
                    if not bub then
                        bub = CreateFrame("Button", nil, nodeMapOverlay, "BackdropTemplate")
                        bub:SetSize(28, 17)
                        bub:SetFrameLevel(2505)
                        bub:EnableMouse(true)
                        local txt = bub:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                        txt:SetPoint("CENTER")
                        txt:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
                        bub._txt = txt
                        nodeMapBubbles[bIdx] = bub
                    end
                    bub:ClearAllPoints()
                    bub:SetPoint("CENTER", nodeMapOverlay, "TOPLEFT", cx * cw, -(cy * ch))
                    bub:SetFrameLevel(2505)
                    styleNodeBox(bub, { 0.05, 0.14, 0.22, 0.88 }, { 0.22, 0.74, 0.97, 1 })
                    bub._txt:SetTextColor(0.22, 0.74, 0.97, 1)
                    bub._txt:SetText(tostring(#list) .. "N")

                    local zName = (list[1] and list[1].zone ~= "") and list[1].zone or ("Map #" .. zMapID)
                    bub:SetScript("OnEnter", function(self)
                        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                        GameTooltip:AddLine(zName .. " — Mapped Nodes (" .. tostring(#list) .. ")", 0.22, 0.74, 0.97)
                        local tally = {}
                        for _, pd in ipairs(list) do
                            local nm = pd.name or "Node"
                            tally[nm] = (tally[nm] or 0) + 1
                        end
                        local rows = {}
                        for nm, cnt in pairs(tally) do table.insert(rows, { name = nm, count = cnt }) end
                        table.sort(rows, function(a, b) return a.count > b.count end)
                        for _, row in ipairs(rows) do
                            local _, _, col = classifyNodeStyle(row.name)
                            GameTooltip:AddDoubleLine("  " .. row.name, tostring(row.count) .. " spots",
                                col[1], col[2], col[3], 0.85, 0.90, 0.95)
                        end
                        GameTooltip:AddLine(" ")
                        GameTooltip:AddLine("Click to zoom in and view exact ore/herb locations.", 0.50, 0.58, 0.68, true)
                        GameTooltip:Show()
                    end)
                    bub:SetScript("OnLeave", function() GameTooltip:Hide() end)
                    bub:SetScript("OnClick", function()
                        if WorldMapFrame and WorldMapFrame.SetMapID then
                            pcall(WorldMapFrame.SetMapID, WorldMapFrame, zMapID)
                        end
                    end)
                    bub:Show()
                end
            end
        end
        if nodeMapToolbar and nodeMapToolbar._stat then
            local pTag = nodePreviewPins and " [TEST]" or ""
            nodeMapToolbar._stat:SetText(string.format("%d zones · %dN%s", bIdx, totalNodes, pTag))
        end
    end
end

local function hookNodeWorldMap()
    if nodeMapHooked or not WorldMapFrame then return end
    nodeMapHooked = true
    WorldMapFrame:HookScript("OnShow", function()
        C_Timer.After(0.05, refreshNodeMapOverlay)
    end)
    if hooksecurefunc and WorldMapFrame.OnMapChanged then
        hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
            C_Timer.After(0.05, refreshNodeMapOverlay)
        end)
    end
end

function MobLoot.ToggleNodeMapPreview()
    if nodePreviewPins then
        nodePreviewPins = nil
        print("|cff38bdf8[Azeroth Meteorology]|r Node map preview cleared.")
        if refreshNodeMapOverlay then refreshNodeMapOverlay() end
        return
    end
    local mapID, px, py = getPlayerOpenWorldCoords()
    mapID = mapID or 1455
    px = px or 0.35
    py = py or 0.28
    local z = (GetRealZoneText and GetRealZoneText()) or "Stranglethorn Vale"
    local now = time()
    local clamp = function(v) return math.max(0.08, math.min(0.92, v)) end
    nodePreviewPins = {
        [mapID] = {
            { x = clamp(px + 0.03), y = clamp(py + 0.02), cat = "ORE", name = "Iron Deposit",    zone = z, veins = 3, nodes = { ["Iron Deposit"] = 3 }, drops = { [2772] = 7, [2838] = 4 }, lastT = now - 180, isPreview = true },
            { x = clamp(px - 0.04), y = clamp(py - 0.02), cat = "ORE", name = "Gold Vein",       zone = z, veins = 2, nodes = { ["Iron Deposit"] = 1, ["Gold Vein"] = 1 }, drops = { [2776] = 3, [2772] = 2 }, lastT = now - 600, isPreview = true },
            { x = clamp(px + 0.06), y = clamp(py - 0.04), cat = "ORE", name = "Silver Vein",     zone = z, veins = 1, nodes = { ["Silver Vein"] = 1 }, drops = { [2775] = 2 }, lastT = now - 900, isPreview = true },
            { x = clamp(px - 0.02), y = clamp(py + 0.05), cat = "ORE", name = "Mithril Deposit", zone = z, veins = 2, nodes = { ["Mithril Deposit"] = 2 }, drops = { [3858] = 5, [7912] = 3 }, lastT = now - 1200, isPreview = true },
        },
    }
    print("|cff38bdf8[Azeroth Meteorology]|r Node map preview ON — press M to inspect ore pins (Fe / Au / Ag / Mi)! Run /am nodetest again to clear.")
    if refreshNodeMapOverlay then refreshNodeMapOverlay() end
end

-- One-time fix for pre-v1.3.4 nodeLoot rows doubled by LOOT_READY + LOOT_OPENED firing on the same tap
AM.Subscribe(function(event)
    if event == "DB_READY" then
        hookNodeWorldMap()
    end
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
