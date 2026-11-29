local _, AM = ...

AM.Gear = {}
local Gear = AM.Gear

-- Combat equipment slots to audit
local GEAR_SLOTS = {
    { id = 1,  key = "HEAD",     label = "Head",      locs = { INVTYPE_HEAD = true } },
    { id = 2,  key = "NECK",     label = "Neck",      locs = { INVTYPE_NECK = true } },
    { id = 3,  key = "SHOULDER", label = "Shoulder",  locs = { INVTYPE_SHOULDER = true } },
    { id = 15, key = "BACK",     label = "Back",      locs = { INVTYPE_CLOAK = true } },
    { id = 5,  key = "CHEST",    label = "Chest",     locs = { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
    { id = 9,  key = "WRIST",    label = "Wrist",     locs = { INVTYPE_WRIST = true } },
    { id = 10, key = "HANDS",    label = "Hands",     locs = { INVTYPE_HAND = true } },
    { id = 6,  key = "WAIST",    label = "Waist",     locs = { INVTYPE_WAIST = true } },
    { id = 7,  key = "LEGS",     label = "Legs",      locs = { INVTYPE_LEGS = true } },
    { id = 8,  key = "FEET",     label = "Feet",      locs = { INVTYPE_FEET = true } },
    { id = 11, key = "FINGER1",  label = "Ring 1",    locs = { INVTYPE_FINGER = true } },
    { id = 12, key = "FINGER2",  label = "Ring 2",    locs = { INVTYPE_FINGER = true } },
    { id = 13, key = "TRINKET1", label = "Trinket 1", locs = { INVTYPE_TRINKET = true } },
    { id = 14, key = "TRINKET2", label = "Trinket 2", locs = { INVTYPE_TRINKET = true } },
    { id = 16, key = "MAINHAND", label = "Main Hand", locs = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true } },
    { id = 16, key = "TWOHAND",  label = "Two-Hand",  locs = { INVTYPE_2HWEAPON = true } },
    { id = 17, key = "OFFHAND",  label = "Off Hand",  locs = { INVTYPE_WEAPON = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true } },
    { id = 18, key = "RANGED",   label = "Ranged",    locs = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true, INVTYPE_RELIC = true } },
}

-- Armor subClassIDs: 1=Cloth, 2=Leather, 3=Mail, 4=Plate, 6=Shield
local function canUseArmor(classFile, playerLevel, subClassID, equipLoc)
    if equipLoc == "INVTYPE_CLOAK" or equipLoc == "INVTYPE_NECK"
        or equipLoc == "INVTYPE_FINGER" or equipLoc == "INVTYPE_TRINKET"
        or equipLoc == "INVTYPE_HOLDABLE" then
        return true
    end
    if subClassID == 6 then
        return classFile == "WARRIOR" or classFile == "PALADIN" or classFile == "SHAMAN"
    end
    if classFile == "MAGE" or classFile == "PRIEST" or classFile == "WARLOCK" then
        return subClassID == 1
    elseif classFile == "ROGUE" or classFile == "DRUID" then
        return subClassID == 2
    elseif classFile == "HUNTER" or classFile == "SHAMAN" then
        if playerLevel >= 40 then return subClassID == 3 or subClassID == 2 end
        return subClassID == 2
    elseif classFile == "WARRIOR" or classFile == "PALADIN" then
        if playerLevel >= 40 then return subClassID == 4 or subClassID == 3 end
        return subClassID == 3
    end
    return true
end

-- Weapon subClassIDs (Classic / Forever):
-- 0=1HAxe, 1=2HAxe, 2=Bow, 3=Gun, 4=1HMace, 5=2HMace, 6=Polearm, 7=1HSword, 8=2HSword,
-- 10=Staff, 13=Fist, 15=Dagger, 16=Thrown, 18=Crossbow, 19=Wand
local CLASS_WEAPONS = {
    WARRIOR = { [0]=true,[1]=true,[2]=true,[3]=true,[4]=true,[5]=true,[6]=true,[7]=true,[8]=true,[10]=true,[13]=true,[15]=true,[16]=true,[18]=true },
    PALADIN = { [0]=true,[1]=true,[4]=true,[5]=true,[6]=true,[7]=true,[8]=true },
    HUNTER  = { [0]=true,[1]=true,[2]=true,[3]=true,[6]=true,[7]=true,[8]=true,[10]=true,[13]=true,[15]=true,[16]=true,[18]=true },
    ROGUE   = { [2]=true,[3]=true,[4]=true,[7]=true,[13]=true,[15]=true,[16]=true,[18]=true },
    PRIEST  = { [4]=true,[10]=true,[15]=true,[19]=true },
    SHAMAN  = { [0]=true,[1]=true,[4]=true,[5]=true,[10]=true,[13]=true,[15]=true },
    MAGE    = { [7]=true,[10]=true,[15]=true,[19]=true },
    WARLOCK = { [7]=true,[10]=true,[15]=true,[19]=true },
    DRUID   = { [4]=true,[5]=true,[6]=true,[10]=true,[13]=true,[15]=true },
}

local function canUseWeapon(classFile, subClassID)
    local tbl = CLASS_WEAPONS[classFile]
    if not tbl then return true end
    return tbl[subClassID] == true
end

local STAT_KEYS = {
    STR = "ITEM_MOD_STRENGTH_SHORT",
    AGI = "ITEM_MOD_AGILITY_SHORT",
    INT = "ITEM_MOD_INTELLECT_SHORT",
    SPI = "ITEM_MOD_SPIRIT_SHORT",
    STA = "ITEM_MOD_STAMINA_SHORT",
}

local STAT_LABELS = {
    ITEM_MOD_STRENGTH_SHORT  = "STR",
    ITEM_MOD_AGILITY_SHORT   = "AGI",
    ITEM_MOD_INTELLECT_SHORT = "INT",
    ITEM_MOD_SPIRIT_SHORT    = "SPI",
    ITEM_MOD_STAMINA_SHORT   = "STA",
    ITEM_MOD_ATTACK_POWER_SHORT = "AP",
    ITEM_MOD_SPELL_POWER_SHORT  = "SP",
}

local scanTip = nil
local statScanCache = {}
local statScanCount = 0

local function isSecret(v)
    return issecretvalue and issecretvalue(v)
end

local function scanTooltipStats(itemID, hyperlink)
    if InCombatLockdown and InCombatLockdown() then return nil, false end
    if not CreateFrame then return nil, false end
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "AMGearScanTooltip", nil, "GameTooltipTemplate")
    end
    local link = (type(hyperlink) == "string" and hyperlink ~= "") and hyperlink or ("item:" .. tostring(itemID))
    scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    scanTip:ClearLines() -- required on WoW: Forever 1.60.1 before SetHyperlink; never call Show()
    local ok = pcall(scanTip.SetHyperlink, scanTip, link)
    if not ok then return nil, false end

    local numLines = scanTip:NumLines() or 0
    if numLines < 2 then return nil, false end

    local out = {}
    local foundAny = false
    for i = 2, math.min(numLines, 30) do
        local fs = _G["AMGearScanTooltipTextLeft" .. i]
        if fs and fs.GetText then
            local okT, txt = pcall(fs.GetText, fs)
            if okT and (not isSecret(txt)) and type(txt) == "string" and txt ~= "" then
                local v = tonumber(txt:match("^%+(%d+)%s+Strength$"))
                if v then out.ITEM_MOD_STRENGTH_SHORT = (out.ITEM_MOD_STRENGTH_SHORT or 0) + v; foundAny = true end
                v = tonumber(txt:match("^%+(%d+)%s+Agility$"))
                if v then out.ITEM_MOD_AGILITY_SHORT = (out.ITEM_MOD_AGILITY_SHORT or 0) + v; foundAny = true end
                v = tonumber(txt:match("^%+(%d+)%s+Intellect$"))
                if v then out.ITEM_MOD_INTELLECT_SHORT = (out.ITEM_MOD_INTELLECT_SHORT or 0) + v; foundAny = true end
                v = tonumber(txt:match("^%+(%d+)%s+Spirit$"))
                if v then out.ITEM_MOD_SPIRIT_SHORT = (out.ITEM_MOD_SPIRIT_SHORT or 0) + v; foundAny = true end
                v = tonumber(txt:match("^%+(%d+)%s+Stamina$"))
                if v then out.ITEM_MOD_STAMINA_SHORT = (out.ITEM_MOD_STAMINA_SHORT or 0) + v; foundAny = true end
                local ap = tonumber(txt:match("Increases attack power by (%d+)")) or tonumber(txt:match("^%+(%d+)%s+Attack Power$"))
                if ap then out.ITEM_MOD_ATTACK_POWER_SHORT = (out.ITEM_MOD_ATTACK_POWER_SHORT or 0) + ap; foundAny = true end
                local sp = tonumber(txt:match("magical spells and effects by up to (%d+)"))
                    or tonumber(txt:match("Increases spell power by (%d+)"))
                    or tonumber(txt:match("^%+(%d+)%s+Spell Power$"))
                if sp then out.ITEM_MOD_SPELL_POWER_SHORT = (out.ITEM_MOD_SPELL_POWER_SHORT or 0) + sp; foundAny = true end
            end
        end
    end
    return foundAny and out or nil, true
end

local function getItemStatsTable(itemID)
    local cached = statScanCache[itemID]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    local link = "item:" .. tostring(itemID)
    local res = nil
    local apiAnswered = false
    if C_Item and C_Item.GetItemStats then
        local ok, tbl = pcall(C_Item.GetItemStats, link)
        if ok and type(tbl) == "table" and next(tbl) ~= nil then
            res = tbl
            apiAnswered = true
        end
    elseif GetItemStats then
        local ok, tbl = pcall(GetItemStats, link)
        if ok and type(tbl) == "table" and next(tbl) ~= nil then
            res = tbl
            apiAnswered = true
        end
    end
    local inCombat = InCombatLockdown and InCombatLockdown()
    local tipPopulated = false
    if not res and not inCombat then
        res, tipPopulated = scanTooltipStats(itemID)
    end

    -- Only cache a negative ("Random Stats") result if the tooltip actually populated (>= 2 lines)
    if res or apiAnswered or tipPopulated then
        if statScanCount > 1500 then
            statScanCache = {}
            statScanCount = 0
        end
        statScanCount = statScanCount + 1
        statScanCache[itemID] = res or false
    end
    return res
end

local function formatStats(statsTbl, quality)
    local emptyLbl = (quality and quality >= 3) and "Proc / Special" or "Random Stats"
    if type(statsTbl) ~= "table" then return emptyLbl, false end
    local parts = {}
    local order = {
        "ITEM_MOD_STRENGTH_SHORT", "ITEM_MOD_AGILITY_SHORT",
        "ITEM_MOD_INTELLECT_SHORT", "ITEM_MOD_SPIRIT_SHORT",
        "ITEM_MOD_STAMINA_SHORT", "ITEM_MOD_ATTACK_POWER_SHORT",
        "ITEM_MOD_SPELL_POWER_SHORT",
    }
    for _, k in ipairs(order) do
        local v = statsTbl[k]
        if type(v) == "number" and v > 0 then
            table.insert(parts, string.format("+%d %s", math.floor(v + 0.5), STAT_LABELS[k]))
        end
    end
    if #parts == 0 then
        return emptyLbl, false
    end
    return table.concat(parts, " "), true
end

local function getItemInstant(itemID)
    if C_Item and C_Item.GetItemInfoInstant then
        return C_Item.GetItemInfoInstant(itemID)
    elseif GetItemInfoInstant then
        return GetItemInfoInstant(itemID)
    end
    return nil
end

-- Resolve static gear metadata via live client cache with persistent DB fallback (prevents cache-eviction flicker)
local function resolveGearMeta(itemID)
    local cache = AM.db and AM.db.itemCache
    local name, _, quality, ilvl, reqLevel, _, _, _, equipLoc, ic, sellPrice, classID, subClassID = AM.Core.GetItemInfo(itemID)
    if name then
        if type(cache) == "table" then
            local prev = cache[itemID]
            cache[itemID] = {
                n = name,
                q = quality or 1,
                il = ilvl or 0,
                rl = reqLevel or 0,
                ic = ic or AM.Core.GetItemIcon(itemID),
                el = equipLoc,
                cl = classID,
                sc = subClassID,
                sp = (sellPrice ~= nil) and sellPrice or ((type(prev) == "table") and prev.sp or nil),
                s = (type(prev) == "table") and prev.s or nil,
            }
        end
        return name, quality or 1, ilvl or 0, reqLevel or 0, ic
    end
    if type(cache) == "table" and type(cache[itemID]) == "table" and cache[itemID].n then
        local c = cache[itemID]
        return c.n, c.q or 1, c.il or 0, c.rl or 0, c.ic
    end
    return nil, nil, nil, nil, nil
end

local function getCurrentPlayerIdentity()
    local curName = nil
    if UnitName then
        local ok, n = pcall(UnitName, "player")
        if ok and type(n) == "string" and n ~= "" and (not isSecret(n)) then
            curName = n
        end
    end
    local playerLevel = (UnitLevel and UnitLevel("player")) or 1
    local classLoc, classFile = "Adventurer", "WARRIOR"
    if UnitClass then
        local okC, l, f = pcall(UnitClass, "player")
        if okC then
            if l and (not isSecret(l)) then classLoc = l end
            if f and (not isSecret(f)) then classFile = f end
        end
    end
    return curName or "You", playerLevel, classLoc, classFile
end

-- List current character + all snapshotted alts in SavedVariables for the GEAR / Essentials character switcher
function Gear.GetAvailableCharacters()
    local curName, curLvl, curClassLoc, curClassFile = getCurrentPlayerIdentity()
    local out = {
        {
            name = curName,
            level = curLvl,
            classLoc = curClassLoc,
            classFile = curClassFile,
            isCurrent = true,
        },
    }
    local alts = {}
    if AM.region and type(AM.region.characters) == "table" then
        for cname, rec in pairs(AM.region.characters) do
            if type(rec) == "table" and cname ~= curName then
                table.insert(alts, {
                    name = rec.name or cname,
                    level = rec.level or 1,
                    classLoc = rec.classLoc or "Adventurer",
                    classFile = rec.classFile or "WARRIOR",
                    isCurrent = false,
                    updatedAt = rec.updatedAt or 0,
                })
            end
        end
    end
    table.sort(alts, function(a, b)
        if a.level ~= b.level then return a.level > b.level end
        return tostring(a.name) < tostring(b.name)
    end)
    for _, a in ipairs(alts) do
        table.insert(out, a)
    end
    return out
end

-- Audit all equipped gear slots (current player or any snapshotted alt), sorted worst-lagging first
function Gear.GetEquippedAudit(targetCharName)
    local curName, curLvl, curClassLoc, curClassFile = getCurrentPlayerIdentity()
    local useAlt = targetCharName and targetCharName ~= "" and targetCharName ~= curName
        and AM.region and type(AM.region.characters) == "table"
        and type(AM.region.characters[targetCharName]) == "table"

    if useAlt then
        local snap = AM.region.characters[targetCharName]
        local playerLevel = snap.level or 1
        local classLoc = snap.classLoc or "Adventurer"
        local classFile = snap.classFile or "WARRIOR"
        local snapSlots = (type(snap.slots) == "table") and snap.slots or {}
        local slots = {}

        for _, def in ipairs(GEAR_SLOTS) do
            local srec = snapSlots[def.key]
            if (not srec) and def.key == "TWOHAND" then
                srec = snapSlots["MAINHAND"]
            end
            local itemID = srec and srec.itemID or nil
            local isEmpty = (not itemID) or (srec and srec.isEmpty)
            local ilvl = (not isEmpty and srec and srec.ilvl) or 0
            local reqLevel = (not isEmpty and srec and srec.reqLevel) or 0
            local name = (not isEmpty and srec and srec.name) or "(Empty)"
            local quality = (not isEmpty and srec and srec.quality) or 0
            local icon = (not isEmpty and itemID and AM.Core.GetItemIcon(itemID)) or 134400
            local effLvl = (reqLevel and reqLevel > 0) and reqLevel or (ilvl > 0 and math.max(1, ilvl - 5) or 0)
            local lag = isEmpty and (playerLevel + 20) or (playerLevel - effLvl)

            table.insert(slots, {
                slotID = def.id,
                key = def.key,
                label = def.label,
                locs = def.locs,
                itemID = itemID,
                name = name,
                quality = quality,
                ilvl = ilvl,
                reqLevel = reqLevel,
                effLvl = effLvl,
                lag = lag,
                icon = icon,
                isEmpty = isEmpty and true or false,
            })
        end

        table.sort(slots, function(a, b)
            if a.lag ~= b.lag then return a.lag > b.lag end
            return a.ilvl < b.ilvl
        end)

        return {
            charName = snap.name or targetCharName,
            isAlt = true,
            updatedAt = snap.updatedAt or 0,
            playerLevel = playerLevel,
            classLoc = classLoc,
            classFile = classFile,
            slots = slots,
        }
    end

    local playerLevel = curLvl
    local classLoc, classFile = curClassLoc, curClassFile

    local slots = {}
    for _, def in ipairs(GEAR_SLOTS) do
        local link = GetInventoryItemLink and GetInventoryItemLink("player", def.id)
        local itemID = GetInventoryItemID and GetInventoryItemID("player", def.id)
        local name, quality, ilvl, reqLevel, icon = nil, 0, 0, 0, 134400

        if link or itemID then
            local n, _, q, il, rl, _, _, _, _, ic
            if link then
                n, _, q, il, rl, _, _, _, _, ic = AM.Core.GetItemInfo(link)
            end
            if (not n) and itemID then
                n, q, il, rl, ic = resolveGearMeta(itemID)
            end
            if (not n) and itemID and C_Item and C_Item.RequestLoadItemDataByID then
                pcall(C_Item.RequestLoadItemDataByID, itemID)
            end
            name = n or (itemID and ("Item #" .. itemID)) or "Equipped"
            quality = q or 1
            ilvl = il or 0
            reqLevel = rl or 0
            icon = ic or (itemID and AM.Core.GetItemIcon(itemID)) or 134400
            if ItemLocation and C_Item and C_Item.GetCurrentItemLevel then
                local okLoc, loc = pcall(ItemLocation.CreateFromEquipmentSlot, ItemLocation, def.id)
                if okLoc and loc and loc:IsValid() then
                    local okLvl, cur = pcall(C_Item.GetCurrentItemLevel, loc)
                    if okLvl and type(cur) == "number" and cur > 0 then ilvl = cur end
                end
            end
            if ilvl == 0 and C_Item and C_Item.GetDetailedItemLevelInfo then
                local ok, det = pcall(C_Item.GetDetailedItemLevelInfo, link or itemID)
                if ok and type(det) == "number" and det > 0 then ilvl = det end
            end
            if ilvl == 0 and GetDetailedItemLevelInfo then
                local ok, det = pcall(GetDetailedItemLevelInfo, link or itemID)
                if ok and type(det) == "number" and det > 0 then ilvl = det end
            end
        end

        local effLvl = (reqLevel and reqLevel > 0) and reqLevel or (ilvl > 0 and math.max(1, ilvl - 5) or 0)
        local lag = playerLevel - effLvl
        if not itemID then lag = playerLevel + 20 end -- empty slot always highest priority

        table.insert(slots, {
            slotID = def.id,
            key = def.key,
            label = def.label,
            locs = def.locs,
            itemID = itemID,
            name = name or "(Empty)",
            quality = quality,
            ilvl = ilvl,
            reqLevel = reqLevel,
            effLvl = effLvl,
            lag = lag,
            icon = icon,
            isEmpty = (itemID == nil),
        })
    end

    table.sort(slots, function(a, b)
        if a.lag ~= b.lag then return a.lag > b.lag end
        return a.ilvl < b.ilvl
    end)

    return {
        charName = curName,
        isAlt = false,
        playerLevel = playerLevel,
        classLoc = classLoc,
        classFile = classFile,
        slots = slots,
    }
end

-- Find AH upgrade candidates for a chosen slot from realmLatest (on-demand only, zero background CPU)
function Gear.FindUpgrades(slotInfo, audit, realmLatest, opts)
    local out = { items = {}, nowItems = {}, soonItems = {}, totalScanned = 0, uncachedCount = 0 }
    if not slotInfo or not audit or type(realmLatest) ~= "table" then return out end

    opts = opts or {}
    local minQuality = opts.minQuality or 3   -- 3=Blue+, 2=Green+
    local statFocus  = opts.statFocus or "ANY" -- ANY, STR, AGI, INT, SPI, STA
    local maxPrice   = opts.maxPrice or 0      -- 0 = unlimited
    local sortBy     = opts.sortBy or "VALUE"  -- VALUE, CHEAP, ILVL
    local playerLvl  = audit.playerLevel or 1
    local classFile  = audit.classFile or "WARRIOR"
    local curIlvl    = slotInfo.ilvl or 0
    local maxReqLvl = playerLvl + 2
    local wantStatKey = STAT_KEYS[statFocus]
    local nowRows = {}
    local soonRows = {}

    for itemID, rec in pairs(realmLatest) do
        out.totalScanned = out.totalScanned + 1
        if type(rec) == "table" and rec.min and rec.min > 0 then
            if maxPrice == 0 or rec.min <= maxPrice then
                local _, _, _, equipLoc, icon, classID, subClassID = getItemInstant(itemID)
                if equipLoc and slotInfo.locs[equipLoc] then
                    local usable = false
                    if classID == 4 then
                        usable = canUseArmor(classFile, maxReqLvl, subClassID, equipLoc)
                    elseif classID == 2 then
                        usable = canUseWeapon(classFile, subClassID)
                    end

                    if usable then
                        local name, quality, ilvl, reqLevel, ic = resolveGearMeta(itemID)
                        if not name then
                            out.uncachedCount = out.uncachedCount + 1
                            if out.uncachedCount <= 100 and C_Item and C_Item.RequestLoadItemDataByID then
                                pcall(C_Item.RequestLoadItemDataByID, itemID)
                            end
                        else
                            quality = quality or 1
                            ilvl = ilvl or 0
                            reqLevel = reqLevel or 0
                            if quality >= minQuality and reqLevel <= maxReqLvl and ilvl > curIlvl then
                                local statsTbl = getItemStatsTable(itemID)
                                local statStr, hasFixed = formatStats(statsTbl, quality)
                                if hasFixed and AM.db and type(AM.db.itemCache) == "table" and type(AM.db.itemCache[itemID]) == "table" then
                                    AM.db.itemCache[itemID].s = statStr
                                end
                                local statMatch = 1
                                local keep = true
                                if wantStatKey then
                                    if hasFixed then
                                        if statsTbl and statsTbl[wantStatKey] and statsTbl[wantStatKey] > 0 then
                                            statMatch = 2
                                        else
                                            keep = false
                                        end
                                    else
                                        statMatch = 1 -- random-suffix gear kept below fixed matches
                                    end
                                end

                                if keep then
                                    local deltaIlvl = ilvl - curIlvl
                                    local goldCost = math.max(0.05, rec.min / 10000.0)
                                    local valueScore = (deltaIlvl * (quality >= 3 and 1.35 or 1.0)) / math.sqrt(goldCost)
                                    local wearableNow = (reqLevel <= playerLvl)
                                    local entry = {
                                        id = itemID,
                                        name = name,
                                        quality = quality,
                                        ilvl = ilvl,
                                        deltaIlvl = deltaIlvl,
                                        reqLevel = reqLevel,
                                        wearableNow = wearableNow,
                                        min = rec.min,
                                        qty = rec.qty or 1,
                                        listings = rec.listings or 1,
                                        icon = ic or icon or AM.Core.GetItemIcon(itemID),
                                        statStr = statStr,
                                        hasFixed = hasFixed,
                                        statMatch = statMatch,
                                        valueScore = valueScore,
                                    }
                                    if wearableNow then table.insert(nowRows, entry) else table.insert(soonRows, entry) end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local function sortRows(list)
        table.sort(list, function(a, b)
            if a.statMatch ~= b.statMatch then return a.statMatch > b.statMatch end
            if sortBy == "CHEAP" then
                if a.min ~= b.min then return a.min < b.min end
                return a.ilvl > b.ilvl
            elseif sortBy == "ILVL" then
                if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end
                return a.min < b.min
            else
                if a.valueScore ~= b.valueScore then return a.valueScore > b.valueScore end
                return a.min < b.min
            end
        end)
    end
    sortRows(nowRows)
    sortRows(soonRows)

    for i = 1, math.min(#nowRows, 30) do
        out.nowItems[i] = nowRows[i]
        table.insert(out.items, nowRows[i])
    end
    for i = 1, math.min(#soonRows, 20) do
        out.soonItems[i] = soonRows[i]
        table.insert(out.items, soonRows[i])
    end
    return out
end

-- =========================================================================
-- PERSISTENT CHARACTER PAPERDOLL SNAPSHOT (For Companion App / Cross-Char View)
-- =========================================================================
local PAPERDOLL_SLOTS = {
    { id = 1,  key = "HEAD",     label = "Head" },
    { id = 2,  key = "NECK",     label = "Neck" },
    { id = 3,  key = "SHOULDER", label = "Shoulder" },
    { id = 15, key = "BACK",     label = "Back" },
    { id = 5,  key = "CHEST",    label = "Chest" },
    { id = 9,  key = "WRIST",    label = "Wrist" },
    { id = 10, key = "HANDS",    label = "Hands" },
    { id = 6,  key = "WAIST",    label = "Waist" },
    { id = 7,  key = "LEGS",     label = "Legs" },
    { id = 8,  key = "FEET",     label = "Feet" },
    { id = 11, key = "FINGER1",  label = "Ring 1" },
    { id = 12, key = "FINGER2",  label = "Ring 2" },
    { id = 13, key = "TRINKET1", label = "Trinket 1" },
    { id = 14, key = "TRINKET2", label = "Trinket 2" },
    { id = 16, key = "MAINHAND", label = "Main Hand" },
    { id = 17, key = "OFFHAND",  label = "Off Hand" },
    { id = 18, key = "RANGED",   label = "Ranged" },
}

local pendingCharSnap = false
local snapTimer = nil

local function getEquippedLinkStats(itemID, link, quality)
    local res = nil
    if type(link) == "string" and link ~= "" then
        if C_Item and C_Item.GetItemStats then
            local ok, tbl = pcall(C_Item.GetItemStats, link)
            if ok and type(tbl) == "table" and next(tbl) ~= nil then res = tbl end
        elseif GetItemStats then
            local ok, tbl = pcall(GetItemStats, link)
            if ok and type(tbl) == "table" and next(tbl) ~= nil then res = tbl end
        end
        if not res then
            res = scanTooltipStats(itemID, link)
        end
    end
    if not res and itemID then
        res = getItemStatsTable(itemID)
    end
    local str = formatStats(res, quality)
    return str
end

function Gear.SnapshotCharacter()
    if not AM.region then return end
    if InCombatLockdown and InCombatLockdown() then
        pendingCharSnap = true
        return
    end
    pendingCharSnap = false

    local okN, charName = pcall(UnitName, "player")
    if not okN or isSecret(charName) or type(charName) ~= "string" or charName == "" then return end

    local playerLevel = (UnitLevel and UnitLevel("player")) or 1
    local classLoc, classFile = "Adventurer", "WARRIOR"
    if UnitClass then
        local okC, l, f = pcall(UnitClass, "player")
        if okC then
            if l and not isSecret(l) then classLoc = l end
            if f and not isSecret(f) then classFile = f end
        end
    end
    local raceLoc = ""
    if UnitRace then
        local okR, r = pcall(UnitRace, "player")
        if okR and r and not isSecret(r) then raceLoc = r end
    end
    local guildName = ""
    if GetGuildInfo then
        local okG, g = pcall(GetGuildInfo, "player")
        if okG and g and not isSecret(g) then guildName = g end
    end

    if type(AM.region.characters) ~= "table" then AM.region.characters = {} end

    local slots = {}
    local ilvlSum, ilvlCount = 0, 0
    for _, def in ipairs(PAPERDOLL_SLOTS) do
        local link = GetInventoryItemLink and GetInventoryItemLink("player", def.id)
        local itemID = GetInventoryItemID and GetInventoryItemID("player", def.id)
        local name, quality, ilvl, reqLevel, equipLoc, statStr = "(Empty)", 0, 0, 0, "", ""

        if link or itemID then
            local n, _, q, il, rl, _, _, _, el
            if link then
                n, _, q, il, rl, _, _, _, el = AM.Core.GetItemInfo(link)
            end
            if (not n) and itemID then
                n, q, il, rl = resolveGearMeta(itemID)
            end
            if (not el or el == "") and itemID then
                local _, _, _, instEl = getItemInstant(itemID)
                el = instEl or ""
            end
            name = n or (itemID and ("Item #" .. itemID)) or "Equipped"
            quality = q or 1
            ilvl = il or 0
            reqLevel = rl or 0
            equipLoc = el or ""

            if ItemLocation and C_Item and C_Item.GetCurrentItemLevel then
                local okLoc, loc = pcall(ItemLocation.CreateFromEquipmentSlot, ItemLocation, def.id)
                if okLoc and loc and loc:IsValid() then
                    local okLvl, cur = pcall(C_Item.GetCurrentItemLevel, loc)
                    if okLvl and type(cur) == "number" and cur > 0 then ilvl = cur end
                end
            end
            if ilvl == 0 and C_Item and C_Item.GetDetailedItemLevelInfo then
                local okD, det = pcall(C_Item.GetDetailedItemLevelInfo, link or itemID)
                if okD and type(det) == "number" and det > 0 then ilvl = det end
            end
            statStr = getEquippedLinkStats(itemID, link, quality)
            if ilvl > 0 then
                ilvlSum = ilvlSum + ilvl
                ilvlCount = ilvlCount + 1
            end
        end

        local effLvl = (reqLevel and reqLevel > 0) and reqLevel or (ilvl > 0 and math.max(1, ilvl - 5) or 0)
        local lag = itemID and (playerLevel - effLvl) or (playerLevel + 20)

        slots[def.key] = {
            slotID = def.id,
            key = def.key,
            label = def.label,
            itemID = itemID,
            name = name,
            quality = quality,
            ilvl = ilvl,
            reqLevel = reqLevel,
            lag = lag,
            isEmpty = (itemID == nil),
            equipLoc = equipLoc,
            statStr = statStr,
        }
    end

    local avgIlvl = (ilvlCount > 0) and math.floor((ilvlSum / ilvlCount) + 0.5) or 0
    AM.region.characters[charName] = {
        name = charName,
        level = playerLevel,
        classLoc = classLoc,
        classFile = classFile,
        race = raceLoc,
        guild = guildName,
        avgIlvl = avgIlvl,
        updatedAt = time(),
        slots = slots,
    }
end

local function scheduleCharSnapshot(delay)
    if snapTimer then
        snapTimer:Cancel()
        snapTimer = nil
    end
    snapTimer = C_Timer.NewTimer(delay or 0.8, function()
        snapTimer = nil
        Gear.SnapshotCharacter()
    end)
end

local gearEvFrame = CreateFrame("Frame")
gearEvFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
gearEvFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
gearEvFrame:RegisterEvent("PLAYER_LEVEL_UP")
gearEvFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
gearEvFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        scheduleCharSnapshot(2.0)
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        scheduleCharSnapshot(0.8)
    elseif event == "PLAYER_LEVEL_UP" then
        scheduleCharSnapshot(1.2)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingCharSnap then scheduleCharSnapshot(0.5) end
    end
end)
