local _, AM = ...

AM.Logistics = {}
local Logistics = AM.Logistics

local COLORS = {
    bg      = { 0.05, 0.08, 0.13, 0.96 },
    panel   = { 0.08, 0.12, 0.18, 0.96 },
    border  = { 0.16, 0.25, 0.36, 1.00 },
    cyan    = { 0.22, 0.74, 0.97 },
    emerald = { 0.20, 0.83, 0.60 },
    amber   = { 0.96, 0.62, 0.04 },
    crimson = { 0.96, 0.36, 0.36 },
    text    = { 0.89, 0.91, 0.94 },
    muted   = { 0.58, 0.64, 0.72 },
}

-- Breaker Panel switch reader (nil/true = ON; only an explicit false turns a module OFF)
local function isBreakerOn(key)
    return not (AM.settings and AM.settings[key] == false)
end

local function styleBox(f, bg, border)
    if not f or not f.SetBackdrop then return end
    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 1,
    })
    f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.95)
    f:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or 1)
end

-- Profession tools & survival essentials that must NEVER be auto-mailed or auto-vendored
local PROTECTED_TOOLS = {
    [2901]  = true, -- Mining Pick
    [5956]  = true, -- Blacksmith Hammer
    [7005]  = true, -- Skinning Knife
    [6219]  = true, -- Arclight Spanner
    [10498] = true, -- Gyromatic Micro-Adjustor
    [6218]  = true, -- Runed Copper Rod
    [6339]  = true, -- Runed Silver Rod
    [11130] = true, -- Runed Golden Rod
    [11145] = true, -- Runed Truesilver Rod
    [16207] = true, -- Runed Arcanite Rod
    [6948]  = true, -- Hearthstone
    [4471]  = true, -- Flint and Tinder
}

local function isProtectedUtilityItem(itemID, classID, subClassID)
    if not itemID then return true end
    if PROTECTED_TOOLS[itemID] then return true end
    if classID == nil or subClassID == nil then
        if C_Item and C_Item.GetItemInfoInstant then
            _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
        elseif GetItemInfoInstant then
            _, _, _, _, _, classID, subClassID = GetItemInfoInstant(itemID)
        end
    end
    -- Skip Food & Drink (0,5), Bandages (0,7), Fishing Poles (2,20), Quest items (12), Keys (13)
    if classID == 0 and (subClassID == 5 or subClassID == 7) then return true end
    if classID == 2 and subClassID == 20 then return true end
    if classID == 12 or classID == 13 then return true end
    return false
end

Logistics.IsProtectedUtilityItem = isProtectedUtilityItem

local function isBagSlotBound(bag, slot, cinfo)
    if cinfo and cinfo.isBound then return true end
    if ItemLocation and C_Item and C_Item.IsBound then
        local okLoc, loc = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
        if okLoc and loc and loc:IsValid() then
            local okB, b = pcall(C_Item.IsBound, loc)
            if okB and b then return true end
        end
    end
    return false
end

local function isEquipmentLoc(equipLoc)
    return type(equipLoc) == "string" and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG"
end

-- Random-suffix BoE greens ("of the Bear/Tiger/Owl") share one base itemID with junk suffixes;
-- detect non-zero 7th field (suffixID) in itemLink so we never misprice or delete a good roll.
local function hasRandomSuffix(cinfo)
    local link = cinfo and cinfo.hyperlink
    if type(link) ~= "string" then return false end
    local suf = link:match("item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(-?%d+)")
    local n = tonumber(suf)
    return n ~= nil and n ~= 0
end

-- =========================================================================
-- 1. BAG FUTURE GAINS CALCULATOR (Vendor Grays/Floor + AH Net Potential)
-- =========================================================================
function Logistics.GetBagFutureGains()
    local res = {
        total = 0,
        vendorTotal = 0,
        ahTotal = 0,
        grayCount = 0,
        floorCount = 0,
        ahCount = 0,
    }
    if not C_Container or not C_Container.GetContainerNumSlots then return res end

    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}

    for bag = 0, maxBag do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID then
                local cinfo = C_Container.GetContainerItemInfo(bag, slot)
                local qty = (cinfo and cinfo.stackCount) or 1
                local _, _, quality, _, _, _, _, _, _, _, sellPrice = AM.Core.GetItemInfo(itemID)
                sellPrice = sellPrice or 0
                quality = quality or 1

                if quality == 0 then
                    if sellPrice > 0 then
                        res.vendorTotal = res.vendorTotal + (sellPrice * qty)
                        res.grayCount = res.grayCount + 1
                    end
                elseif (not ignored[itemID]) and (not isProtectedUtilityItem(itemID)) and (not isBagSlotBound(bag, slot, cinfo)) then
                    local ahMin = AM.Core.GetBestKnownPrice(itemID)
                    local netAH = ahMin and math.floor(ahMin * 0.95) or 0
                    local estDep = math.floor(sellPrice * 0.15)
                    if ahMin and (netAH - estDep) > sellPrice then
                        res.ahTotal = res.ahTotal + (netAH * qty)
                        res.ahCount = res.ahCount + 1
                    elseif sellPrice > 0 then
                        res.vendorTotal = res.vendorTotal + (sellPrice * qty)
                        res.floorCount = res.floorCount + 1
                    end
                end
            end
        end
    end

    res.total = res.vendorTotal + res.ahTotal
    return res
end

-- =========================================================================
-- 2. CONFIRMED VENDOR-FLOOR ITEMS (Safe 1-Click-Per-Item Merchant Helper)
-- =========================================================================
function Logistics.GetVendorFloorItems()
    local list = {}
    if not C_Container or not C_Container.GetContainerNumSlots then return list end

    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}

    for bag = 0, maxBag do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID and (not ignored[itemID]) and (not isProtectedUtilityItem(itemID)) then
                local cinfo = C_Container.GetContainerItemInfo(bag, slot)
                if not isBagSlotBound(bag, slot, cinfo) then
                    local name, _, quality, _, _, _, _, _, equipLoc, _, sellPrice = AM.Core.GetItemInfo(itemID)
                    sellPrice = sellPrice or 0
                    quality = quality or 1
                    -- Skip random-suffix uncommon+ gear (base itemID collides across suffixes)
                    local skipSuffixGear = (quality >= 2 and isEquipmentLoc(equipLoc) and hasRandomSuffix(cinfo))
                    -- Only non-gray items (quality >= 1) that have a SCANNED AH price below vendor floor
                    if (not skipSuffixGear) and quality >= 1 and sellPrice > 0 then
                        local ahMin = AM.Core.GetBestKnownPrice(itemID)
                        if ahMin and ahMin > 0 then
                            local estDep = math.floor(sellPrice * 0.15)
                            local netAH = math.floor(ahMin * 0.95) - estDep
                            if netAH <= sellPrice then
                                local qty = (cinfo and cinfo.stackCount) or 1
                                table.insert(list, {
                                    bag = bag,
                                    slot = slot,
                                    id = itemID,
                                    name = name or ("Item #" .. itemID),
                                    qty = qty,
                                    vendorTotal = sellPrice * qty,
                                    ahMin = ahMin,
                                })
                            end
                        end
                    end
                end
            end
        end
    end
    return list
end

-- =========================================================================
-- 2b. PER-CHARACTER PRODUCTION PROFESSION KEEPERS (Own Crafting Mats)
-- =========================================================================
-- Primary crafting professions only; gathering (Mining/Herbalism/Skinning) and
-- secondary skills (Cooking/First Aid/Fishing/Archaeology) are intentionally excluded.
local PROD_PROF_BY_SKILLLINE = {
    [333] = "ENCHANTING",
    [171] = "ALCHEMY",
    [164] = "BLACKSMITHING",
    [202] = "ENGINEERING",
    [165] = "LEATHERWORKING",
    [197] = "TAILORING",
    [755] = "JEWELCRAFTING",
    [773] = "INSCRIPTION",
}

local PROD_PROF_BY_NAME = {
    enchanting     = "ENCHANTING",
    alchemy        = "ALCHEMY",
    blacksmithing  = "BLACKSMITHING",
    engineering    = "ENGINEERING",
    leatherworking = "LEATHERWORKING",
    tailoring      = "TAILORING",
    jewelcrafting  = "JEWELCRAFTING",
    inscription    = "INSCRIPTION",
}

local PROD_PROF_DISPLAY = {
    ENCHANTING     = "Enchanting",
    ALCHEMY        = "Alchemy",
    BLACKSMITHING  = "Blacksmithing",
    ENGINEERING    = "Engineering",
    LEATHERWORKING = "Leatherworking",
    TAILORING      = "Tailoring",
    JEWELCRAFTING  = "Jewelcrafting",
    INSCRIPTION    = "Inscription",
}

-- Deterministic display order for tooltips
local PROD_PROF_ORDER = {
    "ENCHANTING", "ALCHEMY", "BLACKSMITHING", "ENGINEERING",
    "LEATHERWORKING", "TAILORING", "JEWELCRAFTING", "INSCRIPTION",
}

-- Tradeskill (classID 7) subclasses each profession consumes. ENCHANTING also
-- matches DE_MAT_NAMES (checked separately in isOwnProfMat).
local PROF_MAT_SUBCLASSES = {
    ENCHANTING     = { [12] = true },
    ALCHEMY        = { [9] = true },
    BLACKSMITHING  = { [7] = true },
    ENGINEERING    = { [1] = true, [2] = true, [3] = true, [7] = true },
    LEATHERWORKING = { [6] = true },
    TAILORING      = { [5] = true },
    JEWELCRAFTING  = { [4] = true, [7] = true },
    INSCRIPTION    = { [9] = true, [16] = true },
}

local function isSecretVal(v)
    return issecretvalue and issecretvalue(v)
end

local function profKeyFromName(name)
    if type(name) ~= "string" or name == "" or isSecretVal(name) then return nil end
    return PROD_PROF_BY_NAME[name:lower()]
end

local function getItemClassInfo(itemID)
    local classID, subClassID
    if C_Item and C_Item.GetItemInfoInstant then
        local ok, _, _, _, _, _, c, sc = pcall(C_Item.GetItemInfoInstant, itemID)
        if ok then classID, subClassID = c, sc end
    elseif GetItemInfoInstant then
        local ok, _, _, _, _, _, c, sc = pcall(GetItemInfoInstant, itemID)
        if ok then classID, subClassID = c, sc end
    end
    if isSecretVal(classID) or isSecretVal(subClassID) then return nil, nil end
    return classID, subClassID
end

-- Returns (activeMap, displayNames): activeMap = { ENCHANTING = true, ... },
-- displayNames = ordered list ("Enchanting", ...). Both empty when no production profs.
local function getOwnProductionProfessions()
    local active, names = {}, {}

    if GetProfessions then
        local okP, prof1, prof2 = pcall(GetProfessions)
        if okP then
            local idxs = { prof1, prof2 } -- primary slots only; never arch/fish/cook/firstAid
            for i = 1, 2 do
                local idx = idxs[i]
                if idx and not isSecretVal(idx) and GetProfessionInfo then
                    local okI, pName, _, _, _, _, _, skillLine = pcall(GetProfessionInfo, idx)
                    if okI then
                        local key = nil
                        if type(skillLine) == "number" and not isSecretVal(skillLine) then
                            key = PROD_PROF_BY_SKILLLINE[skillLine]
                        end
                        key = key or profKeyFromName(pName)
                        if key then active[key] = true end
                    end
                end
            end
        end
    elseif GetNumSkillLines and GetSkillLineInfo then
        -- Classic fallback: entries between the "Professions" header and the next header
        local okN, n = pcall(GetNumSkillLines)
        n = (okN and type(n) == "number" and not isSecretVal(n)) and n or 0
        local profHeader = (TRADE_SKILLS and type(TRADE_SKILLS) == "string") and TRADE_SKILLS:lower() or nil
        local inProf = false
        for i = 1, n do
            local okS, sName, isHeader = pcall(GetSkillLineInfo, i)
            if okS and type(sName) == "string" and not isSecretVal(sName) then
                if isHeader then
                    if inProf then break end
                    local h = sName:lower()
                    inProf = (h == "professions" or h == profHeader)
                elseif inProf then
                    local key = PROD_PROF_BY_NAME[sName:lower()]
                    if key then active[key] = true end
                end
            end
        end
    end

    for _, key in ipairs(PROD_PROF_ORDER) do
        if active[key] then table.insert(names, PROD_PROF_DISPLAY[key]) end
    end
    return active, names
end

local function isKeepOwnProfMatsOn()
    return AM.settings == nil or AM.settings.keepOwnProfMats ~= false
end

local function isOwnProfMat(itemID, activeProfs)
    if not itemID or not isKeepOwnProfMatsOn() then return false end
    if type(activeProfs) ~= "table" or next(activeProfs) == nil then return false end

    local classID, subClassID = getItemClassInfo(itemID)
    -- Never hold back equipment (Weapon 2 / Armor 4), even if an id table says otherwise
    if classID == 2 or classID == 4 then return false end

    if activeProfs.ENCHANTING and AM.Stats and type(AM.Stats.DE_MAT_NAMES) == "table" and AM.Stats.DE_MAT_NAMES[itemID] then
        return true
    end
    if classID ~= 7 or subClassID == nil then return false end
    for key in pairs(activeProfs) do
        local subs = PROF_MAT_SUBCLASSES[key]
        if subs and subs[subClassID] then return true end
    end
    return false
end

Logistics.GetOwnProductionProfessions = getOwnProductionProfessions
Logistics.IsOwnProfMat = isOwnProfMat

-- =========================================================================
-- 3. MULTI-ALT MAIL ROUTING MATRIX & LOOT QUEUE (Non-Soulbound AH Items)
-- =========================================================================
Logistics.MAIL_ROUTES = {
    { key = "ALL",     short = "BANK",  label = "Bank Alt",  desc = "All AH-worthy loot (default Bank Alt)" },
    { key = "ORE",     short = "ORE",   label = "Ore Alt",   desc = "Ore, Bars, Stone & Gems (Miner / BS alt)" },
    { key = "HERB",    short = "HERB",  label = "Herb Alt",  desc = "Herbs (Alchemist alt)" },
    { key = "CLOTH",   short = "CLOTH", label = "Cloth Alt", desc = "Cloth & Bolts (Tailor alt)" },
    { key = "LEATHER", short = "LW",    label = "LW Alt",    desc = "Leather, Hides & Scales (Leatherworker alt)" },
    { key = "ENCHANT", short = "ENCH",  label = "Ench Alt",  desc = "Enchanting mats & DE-worthy BoE greens/blues (Enchanter alt)" },
}

local MAIL_ROUTE_ALIAS = {
    all = "ALL", bank = "ALL", bankalt = "ALL",
    ore = "ORE", metal = "ORE", mining = "ORE", bars = "ORE",
    herb = "HERB", herbs = "HERB", alch = "HERB", alchemy = "HERB",
    cloth = "CLOTH", tailor = "CLOTH",
    leather = "LEATHER", lw = "LEATHER", skins = "LEATHER", hides = "LEATHER",
    enchant = "ENCHANT", ench = "ENCHANT", de = "ENCHANT", disenchant = "ENCHANT",
}

function Logistics.NormalizeMailRoute(raw)
    if type(raw) ~= "string" then return "ALL" end
    return MAIL_ROUTE_ALIAS[raw:lower():match("^%s*(.-)%s*$") or ""] or "ALL"
end

function Logistics.GetMailRouteDef(routeKey)
    local rk = Logistics.NormalizeMailRoute(routeKey)
    for _, d in ipairs(Logistics.MAIL_ROUTES) do
        if d.key == rk then return d end
    end
    return Logistics.MAIL_ROUTES[1]
end

function Logistics.GetMailRouteRecipient(routeKey)
    local rk = Logistics.NormalizeMailRoute(routeKey)
    if not AM.settings then return "" end
    if rk == "ALL" then
        return AM.settings.bankAlt or ""
    end
    local mr = AM.settings.mailRoutes
    if type(mr) == "table" and type(mr[rk]) == "string" and mr[rk] ~= "" then
        return mr[rk]
    end
    return AM.settings.bankAlt or ""
end

function Logistics.SetMailRouteRecipient(routeKey, altName)
    if not AM.settings then AM.settings = {} end
    local rk = Logistics.NormalizeMailRoute(routeKey)
    local clean = type(altName) == "string" and (altName:match("^%s*(.-)%s*$") or "") or ""
    if clean:lower() == "clear" or clean:lower() == "none" then clean = "" end
    if rk == "ALL" then
        AM.settings.bankAlt = clean
        return rk, clean
    end
    if type(AM.settings.mailRoutes) ~= "table" then AM.settings.mailRoutes = {} end
    AM.settings.mailRoutes[rk] = (clean ~= "") and clean or nil
    return rk, clean
end

function Logistics.ClassifyMailRoute(itemID, quality, classID, subClassID)
    if not itemID then return "ALL" end
    if classID == nil or subClassID == nil then
        classID, subClassID = getItemClassInfo(itemID)
    end
    if AM.Stats and type(AM.Stats.DE_MAT_NAMES) == "table" and AM.Stats.DE_MAT_NAMES[itemID] then
        return "ENCHANT"
    end
    if classID == 7 then
        if subClassID == 7 or subClassID == 4 then return "ORE"
        elseif subClassID == 9 then return "HERB"
        elseif subClassID == 5 then return "CLOTH"
        elseif subClassID == 6 then return "LEATHER"
        elseif subClassID == 12 then return "ENCHANT"
        end
    elseif (classID == 2 or classID == 4) and (quality == 2 or quality == 3) then
        local de = AM.Stats and AM.Stats.GetDisenchantValue and AM.Stats.GetDisenchantValue(itemID) or nil
        if de and de.bestAction == "DE" then
            return "ENCHANT"
        end
    end
    return "ALL"
end

local function mailItemClass(itemID)
    local classID, subClassID = getItemClassInfo(itemID)
    if type(classID) ~= "number" or type(subClassID) ~= "number"
        or classID < 0 or subClassID < 0 or classID >= math.huge or subClassID >= math.huge
        or classID ~= math.floor(classID) or subClassID ~= math.floor(subClassID) then return nil end
    return classID, subClassID
end

-- Returns (list, skippedProfCount, profNames, skippedUnknownCount).
-- Optional routeKey ("ALL"|"ORE"|"HERB"|"CLOTH"|"LEATHER"|"ENCHANT") filters to that mail destination.
function Logistics.GetMailLootItems(routeKey)
    local wantRoute = Logistics.NormalizeMailRoute(routeKey or "ALL")
    local list = {}
    local activeProfs, profNames = getOwnProductionProfessions()
    local skippedProf, skippedUnknown = 0, 0
    if not C_Container or not C_Container.GetContainerNumSlots then return list, skippedProf, profNames, skippedUnknown end

    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}
    local keepProf = isKeepOwnProfMatsOn() and next(activeProfs) ~= nil

    for bag = 0, maxBag do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID and (not ignored[itemID]) then
                local cinfo = C_Container.GetContainerItemInfo(bag, slot)
                if not (cinfo and cinfo.isLocked) and not isBagSlotBound(bag, slot, cinfo) then
                    local classID, subClassID = mailItemClass(itemID)
                    if classID == nil then
                        skippedUnknown = skippedUnknown + 1
                    elseif not (classID == 0 and subClassID == 1) and not isProtectedUtilityItem(itemID, classID, subClassID) then
                        local name, _, quality, _, _, _, _, _, _, _, sellPrice = AM.Core.GetItemInfo(itemID)
                        sellPrice = sellPrice or 0
                        quality = quality or 1
                        if quality >= 1 then
                            local itemRoute = Logistics.ClassifyMailRoute(itemID, quality, classID, subClassID)
                            local ahMin = AM.Core.GetBestKnownPrice(itemID)
                            local isVendorFloor = false
                            if ahMin and ahMin > 0 and sellPrice > 0 then
                                local estDep = math.floor(sellPrice * 0.15)
                                if (math.floor(ahMin * 0.95) - estDep) <= sellPrice then
                                    isVendorFloor = true
                                end
                            end
                            -- DE-worthy greens routed to ENCHANT are still worth mailing even if AH is at vendor floor
                            if (not isVendorFloor) or (wantRoute == "ENCHANT" and itemRoute == "ENCHANT") then
                                if wantRoute == "ALL" or itemRoute == wantRoute then
                                    if wantRoute == "ALL" and keepProf and isOwnProfMat(itemID, activeProfs) then
                                        skippedProf = skippedProf + 1
                                    else
                                        table.insert(list, {
                                            bag = bag,
                                            slot = slot,
                                            id = itemID,
                                            name = name or ("Item #" .. itemID),
                                            qty = (cinfo and cinfo.stackCount) or 1,
                                            route = itemRoute,
                                        })
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return list, skippedProf, profNames, skippedUnknown
end

-- =========================================================================
-- 4. BAG FRAME "FUTURE GAINS" PILL (Combined Bags + Classic Backpack)
-- =========================================================================
-- Lowest-worth drop candidates (Grays + confirmed Vendor-Floor whites/greens only; never tools/food/blues+)
function Logistics.GetLowestDropCandidates()
    local list = {}
    if not C_Container or not C_Container.GetContainerNumSlots then return list end

    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}

    for bag = 0, maxBag do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID and (not ignored[itemID]) and (not isProtectedUtilityItem(itemID)) then
                local cinfo = C_Container.GetContainerItemInfo(bag, slot)
                if not (cinfo and cinfo.isLocked) and not isBagSlotBound(bag, slot, cinfo) then
                    local name, _, quality, _, _, _, _, maxStack, equipLoc, _, sellPrice = AM.Core.GetItemInfo(itemID)
                    sellPrice = sellPrice or 0
                    quality = quality or 1
                    local qty = (cinfo and cinfo.stackCount) or 1
                    local eligible = false
                    local reason = nil

                    if quality == 0 then
                        eligible = true
                        reason = "GRAY"
                    elseif sellPrice > 0 and (quality == 1 or (quality == 2 and (not isEquipmentLoc(equipLoc)) and (maxStack or 1) > 1)) then
                        -- Never irreversibly delete uncommon+ equipment via Drop(N)
                        local ahMin = AM.Core.GetBestKnownPrice(itemID)
                        if ahMin and ahMin > 0 then
                            local estDep = math.floor(sellPrice * 0.15)
                            if (math.floor(ahMin * 0.95) - estDep) <= sellPrice then
                                eligible = true
                                reason = "FLOOR"
                            end
                        end
                    end

                    if eligible then
                        table.insert(list, {
                            bag = bag,
                            slot = slot,
                            id = itemID,
                            name = name or ("Item #" .. itemID),
                            quality = quality,
                            qty = qty,
                            slotValue = sellPrice * qty,
                            reason = reason,
                        })
                    end
                end
            end
        end
    end

    table.sort(list, function(a, b)
        if a.slotValue ~= b.slotValue then return a.slotValue < b.slotValue end
        return a.quality < b.quality
    end)
    return list
end

local bagPills = {}
local dropBtns = {}
local pendingBagUpdate = false

local function updateBagPills()
    -- Never modify BackdropTemplate children of ContainerFrames during combat (taint guard)
    if InCombatLockdown and InCombatLockdown() then
        pendingBagUpdate = true
        return
    end
    pendingBagUpdate = false
    -- Breakers: Bag Gains Pill (showBagPill) + Bag Drop Helper (showDropHelper)
    local pillOn = isBreakerOn("showBagPill")
    local dropOn = isBreakerOn("showDropHelper")
    for _, pill in ipairs(bagPills) do
        if pill then pill:SetShown(pillOn) end
    end
    for _, db in ipairs(dropBtns) do
        if db then db:SetShown(dropOn) end
    end
    if pillOn and #bagPills > 0 then
        local gains = Logistics.GetBagFutureGains()
        local label = "|cff64748bBag:|r |cff34d399+" .. AM.Core.FormatGold(gains.total, true) .. "|r"
        for _, pill in ipairs(bagPills) do
            if pill and pill._txt then
                pill._txt:SetText(label)
                pill._gains = gains
            end
        end
    end
    if not dropOn or #dropBtns == 0 then return end
    local drops = Logistics.GetLowestDropCandidates()
    local n = #drops
    for _, db in ipairs(dropBtns) do
        if db and db._txt then
            db._drops = drops
            if n > 0 then
                db._txt:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                db._txt:SetText("Drop (" .. n .. ")")
                db:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 0.85)
            else
                db._txt:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                db._txt:SetText("Drop (0)")
                db:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
            end
        end
    end
end

local function attachDropButton(parentFrame, searchBox)
    if not parentFrame or parentFrame._amDropBtn then return end
    local b = CreateFrame("Button", nil, parentFrame, "BackdropTemplate")
    b:SetSize(58, 18)
    b:SetFrameLevel(parentFrame:GetFrameLevel() + 25)
    b:SetClampedToScreen(true)
    if searchBox then
        b:SetPoint("RIGHT", searchBox, "LEFT", -6, 0)
    else
        b:SetPoint("TOPLEFT", parentFrame, "TOPLEFT", 10, -28)
    end
    styleBox(b, COLORS.bg, COLORS.border)

    local txt = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    txt:SetPoint("CENTER", 0, 0)
    txt:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    txt:SetText("Drop (0)")
    b._txt = txt

    b:SetMovable(true)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", function(self)
        if IsShiftKeyDown() then self._dragging = true; self:StartMoving() end
    end)
    b:SetScript("OnDragStop", function(self)
        if self._dragging then self._dragging = false; self:StopMovingOrSizing() end
    end)

    b:SetScript("OnEnter", function(self)
        local drops = Logistics.GetLowestDropCandidates()
        self._drops = drops
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Drop Lowest Trash / Vendor-Floor", 0.22, 0.74, 0.97)
        if #drops == 0 then
            GameTooltip:AddLine("No gray or vendor-floor items to drop.", 0.58, 0.64, 0.72)
        else
            local nxt = drops[1]
            GameTooltip:AddDoubleLine("Next to delete:", nxt.name .. " x" .. nxt.qty, 0.96, 0.62, 0.04, 0.89, 0.91, 0.94)
            GameTooltip:AddDoubleLine("Slot value (" .. nxt.reason .. "):", AM.Core.FormatGold(nxt.slotValue), 0.58, 0.64, 0.72, 0.96, 0.36, 0.36)
            GameTooltip:AddLine("Click deletes 1 slot. Skips tools, food, blues/epics & AH loot.", 0.55, 0.65, 0.75)
        end
        GameTooltip:AddLine("Shift-Drag to reposition.", 0.45, 0.52, 0.60)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnClick", function()
        if not isBreakerOn("showDropHelper") then return end
        if InCombatLockdown and InCombatLockdown() then
            print("|cff38bdf8[Azeroth Meteorology]|r Cannot delete items in combat.")
            return
        end
        if CursorHasItem and CursorHasItem() then
            print("|cff38bdf8[Azeroth Meteorology]|r Clear your cursor before dropping an item.")
            return
        end
        local drops = Logistics.GetLowestDropCandidates()
        if #drops == 0 then
            print("|cff38bdf8[Azeroth Meteorology]|r No gray or vendor-floor items to drop.")
            updateBagPills()
            return
        end
        local it = drops[1]
        if C_Container and C_Container.PickupContainerItem and DeleteCursorItem then
            C_Container.PickupContainerItem(it.bag, it.slot)
            if CursorHasItem and CursorHasItem() then
                DeleteCursorItem()
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Dropped %s x%d (%s) to free bag space.",
                    it.name, it.qty, AM.Core.FormatGold(it.slotValue)))
            end
        end
        C_Timer.After(0.2, updateBagPills)
    end)

    parentFrame._amDropBtn = b
    table.insert(dropBtns, b)
end

local function attachBagPill(parentFrame, anchorFrame, xOff, yOff)
    if not parentFrame or parentFrame._amBagPill then return end
    local pill = CreateFrame("Button", nil, parentFrame, "BackdropTemplate")
    pill:SetSize(112, 18)
    pill:SetFrameLevel(parentFrame:GetFrameLevel() + 20)
    if anchorFrame then
        pill:SetPoint("RIGHT", anchorFrame, "LEFT", xOff or -6, yOff or 0)
    else
        pill:SetPoint("BOTTOMLEFT", parentFrame, "BOTTOMLEFT", 10, 7)
    end
    styleBox(pill, COLORS.bg, COLORS.border)

    local txt = pill:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    txt:SetPoint("CENTER", 0, 0)
    txt:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    pill._txt = txt

    pill:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
        local g = self._gains or Logistics.GetBagFutureGains()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Future Gains (Bag Value)", 0.22, 0.74, 0.97)
        GameTooltip:AddDoubleLine("AH Potential (net 5%):", AM.Core.FormatGold(g.ahTotal), 0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
        GameTooltip:AddDoubleLine("Vendor (Grays + Floor):", AM.Core.FormatGold(g.vendorTotal), 0.85, 0.90, 0.95, 0.96, 0.62, 0.04)
        GameTooltip:AddDoubleLine("Total Future Gains:", AM.Core.FormatGold(g.total), 0.22, 0.74, 0.97, 0.20, 0.83, 0.60)
        GameTooltip:AddLine(string.format("%d AH stacks · %d grays · %d vendor-floor", g.ahCount, g.grayCount, g.floorCount), 0.58, 0.64, 0.72)
        GameTooltip:AddLine("Click to open Azeroth Meteorology (/am)", 0.55, 0.65, 0.75)
        GameTooltip:Show()
    end)
    pill:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
        GameTooltip:Hide()
    end)
    pill:SetScript("OnClick", function()
        if AM.UI and AM.UI.OpenTab then AM.UI.OpenTab("SELL") elseif AM.UI and AM.UI.Toggle then AM.UI.Toggle() end
    end)

    parentFrame._amBagPill = pill
    table.insert(bagPills, pill)
end

local function ensureBagPills()
    if ContainerFrameCombinedBags then
        attachBagPill(ContainerFrameCombinedBags, ContainerFrameCombinedBags.MoneyFrame, -6, 0)
        attachDropButton(ContainerFrameCombinedBags, BagItemSearchBox)
    end
    if ContainerFrame1 then
        attachBagPill(ContainerFrame1, ContainerFrame1MoneyFrame, -4, 0)
        attachDropButton(ContainerFrame1, BagItemSearchBox)
    end
    updateBagPills()
end

-- =========================================================================
-- 5. SAFE MERCHANT "AM FLOOR" BUTTON (1 Confirmed Vendor-Floor Item/Click)
-- =========================================================================
local merchBtn = nil

local function updateMerchantButton()
    if not merchBtn then return end
    if not isBreakerOn("showMerchantFloor") then
        merchBtn:Hide()
        return
    end
    if not MerchantFrame or not MerchantFrame:IsShown() then return end
    local items = Logistics.GetVendorFloorItems()
    merchBtn._items = items
    merchBtn._label:SetText(string.format("AM Floor (%d)", #items))
    if #items > 0 then
        merchBtn:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        merchBtn._label:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    else
        merchBtn:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
        merchBtn._label:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    end
end

local function ensureMerchantButton()
    if not MerchantFrame then return end
    if not isBreakerOn("showMerchantFloor") then
        if merchBtn then merchBtn:Hide() end
        return
    end
    if not merchBtn then
        local b = CreateFrame("Button", "AMMerchantFloorBtn", MerchantFrame, "BackdropTemplate")
        b:SetSize(96, 22)
        b:SetPoint("TOPRIGHT", MerchantFrame, "TOPRIGHT", -30, -28)
        b:SetFrameLevel(MerchantFrame:GetFrameLevel() + 25)
        styleBox(b, COLORS.bg, COLORS.border)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("CENTER", 0, 0)
        lbl:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        b._label = lbl

        b:SetScript("OnEnter", function(self)
            local items = Logistics.GetVendorFloorItems()
            self._items = items
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
            GameTooltip:AddLine("Azeroth Meteorology: Vendor Floor", 0.22, 0.74, 0.97)
            if #items == 0 then
                GameTooltip:AddLine("No scanned items below vendor floor in bags.", 0.58, 0.64, 0.72)
            else
                local totalV = 0
                for _, it in ipairs(items) do totalV = totalV + (it.vendorTotal or 0) end
                GameTooltip:AddLine("Click sells 1 item at a time (safe mode).", 0.85, 0.90, 0.95)
                GameTooltip:AddDoubleLine("Next:", items[1].name .. " x" .. items[1].qty, 0.96, 0.62, 0.04, 0.89, 0.91, 0.94)
                GameTooltip:AddDoubleLine("Total (" .. #items .. " slots):", AM.Core.FormatGold(totalV), 0.58, 0.64, 0.72, 0.20, 0.83, 0.60)
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetScript("OnClick", function(self)
            if not MerchantFrame or not MerchantFrame:IsShown() then return end
            local items = Logistics.GetVendorFloorItems()
            if #items == 0 then
                print("|cff38bdf8[Azeroth Meteorology]|r No vendor-floor items left to sell.")
                updateMerchantButton()
                return
            end
            local it = items[1]
            if C_Container and C_Container.UseContainerItem then
                pcall(C_Container.UseContainerItem, it.bag, it.slot)
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Vendored %s x%d for %s (above AH net).",
                    it.name, it.qty, AM.Core.FormatGold(it.vendorTotal)))
            end
            C_Timer.After(0.25, function()
                updateMerchantButton()
                updateBagPills()
            end)
        end)
        merchBtn = b
    end
    merchBtn:Show()
    updateMerchantButton()
end

-- =========================================================================
-- 6. MULTI-ALT MAIL ROUTER & BANK-ALT DUMPER (Docked on SendMailFrame)
-- =========================================================================
local mailBar = nil
local mailActiveRoute = "ALL"
local MAILBAR_W = 334
local MAIL_PROFBTN_W = 62
local MAIL_PROFBTN_GAP = 4

-- Re-anchor the Alt label so it truncates before the leftmost button instead of overlapping
local function layoutMailBar(showProf)
    local bar = mailBar
    if not bar or bar._profShown == showProf then return end
    bar._profShown = showProf
    if showProf then
        bar:SetWidth(MAILBAR_W + MAIL_PROFBTN_W + MAIL_PROFBTN_GAP)
        bar._profBtn:Show()
    else
        bar:SetWidth(MAILBAR_W)
        bar._profBtn:Hide()
    end
    local leftmost = showProf and bar._profBtn or (bar._routeBtn or bar._setBtn)
    bar._altLbl:ClearAllPoints()
    bar._altLbl:SetPoint("LEFT", bar, "LEFT", 8, 0)
    bar._altLbl:SetPoint("RIGHT", leftmost, "LEFT", -4, 0)
end

local function updateMailBar()
    if not mailBar or not SendMailFrame then return end
    if not isBreakerOn("showMailBar") then
        mailBar:Hide()
        return
    end
    local rDef = Logistics.GetMailRouteDef(mailActiveRoute)
    local alt = Logistics.GetMailRouteRecipient(mailActiveRoute)
    if alt ~= "" then
        mailBar._altLbl:SetText(rDef.short .. ": |cff38bdf8" .. alt .. "|r")
    else
        mailBar._altLbl:SetText(rDef.short .. ": |cfff59e0b(not set)|r")
    end
    if mailBar._routeBtn then
        mailBar._routeBtn._label:SetText(rDef.short)
        local isSpec = (mailActiveRoute ~= "ALL")
        mailBar._routeBtn:SetBackdropBorderColor(isSpec and COLORS.amber[1] or COLORS.border[1], isSpec and COLORS.amber[2] or COLORS.border[2], isSpec and COLORS.amber[3] or COLORS.border[3], 1)
        mailBar._routeBtn._label:SetTextColor(isSpec and COLORS.amber[1] or COLORS.text[1], isSpec and COLORS.amber[2] or COLORS.text[2], isSpec and COLORS.amber[3] or COLORS.text[3], 1)
    end
    local items, skipped, profNames, unknown = Logistics.GetMailLootItems(mailActiveRoute)
    local loadPrefix = (mailActiveRoute == "ALL") and "Load AH Loot" or ("Load " .. rDef.short)
    mailBar._loadBtn._label:SetText(string.format("%s (%d)%s", loadPrefix, #items, unknown > 0 and "*" or ""))

    local hasProfs = (mailActiveRoute == "ALL") and type(profNames) == "table" and #profNames > 0
    layoutMailBar(hasProfs)
    if hasProfs then
        local pb = mailBar._profBtn
        if isKeepOwnProfMatsOn() then
            pb._label:SetText("Prof: KEEP")
            pb._label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            pb:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        else
            pb._label:SetText("Prof: SEND")
            pb._label:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            pb:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
        end
    end
end

-- Hoisted Mail bar handlers (assigned once in ensureMailBar)
local function mailTooltip_OnLeave()
    GameTooltip:Hide()
end

local function mailLoadBtn_OnEnter(self)
    local items, skipped, profNames, unknown = Logistics.GetMailLootItems()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Load AH Loot for Bank Alt", 0.22, 0.74, 0.97)
    GameTooltip:AddLine("Attaches up to 12 non-soulbound AH-worthy items.", 0.85, 0.90, 0.95)
    GameTooltip:AddLine("Skips SELL-ignored keepers and confirmed Vendor Floor items.", 0.58, 0.64, 0.72)
    GameTooltip:AddLine("Potions are always kept in your bags.", 0.58, 0.64, 0.72)
    if unknown > 0 then
        GameTooltip:AddLine(string.format("* %d stack(s) skipped: item classification unavailable. Try again after item data loads.", unknown), 0.96, 0.62, 0.04, true)
    end
    if type(profNames) == "table" and #profNames > 0 then
        local profStr = table.concat(profNames, ", ")
        if isKeepOwnProfMatsOn() then
            GameTooltip:AddLine("Auto-keeping mats for: " .. profStr, 0.22, 0.74, 0.97, true)
            GameTooltip:AddLine(string.format("Held back in bags: %d stack(s)", skipped or 0), 0.96, 0.62, 0.04)
        else
            GameTooltip:AddLine("Prof mats: SEND (" .. profStr .. " mats will be mailed)", 0.58, 0.64, 0.72, true)
        end
    end
    GameTooltip:AddLine("Eligible stacks in bags: " .. #items, 0.20, 0.83, 0.60)
    GameTooltip:Show()
end

local function mailProfBtn_OnEnter(self)
    local _, skipped, profNames = Logistics.GetMailLootItems()
    local on = isKeepOwnProfMatsOn()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Keep Own Profession Mats", 0.22, 0.74, 0.97)
    GameTooltip:AddDoubleLine("This character:", table.concat(profNames or {}, ", "), 0.58, 0.64, 0.72, 0.89, 0.91, 0.94)
    if on then
        GameTooltip:AddDoubleLine("Mode:", "KEEP", 0.58, 0.64, 0.72, 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Load AH Loot skips trade goods your crafting professions use.", 0.85, 0.90, 0.95, true)
        GameTooltip:AddLine(string.format("Held back in bags: %d stack(s)", skipped or 0), 0.96, 0.62, 0.04)
    else
        GameTooltip:AddDoubleLine("Mode:", "SEND", 0.58, 0.64, 0.72, 0.58, 0.64, 0.72)
        GameTooltip:AddLine("Profession mats are loaded like any other AH loot.", 0.85, 0.90, 0.95, true)
    end
    GameTooltip:AddLine("Click to toggle (account-wide setting).", 0.45, 0.52, 0.60)
    GameTooltip:Show()
end

local function mailProfBtn_OnClick(self)
    if not AM.settings then AM.settings = {} end
    AM.settings.keepOwnProfMats = not isKeepOwnProfMatsOn()
    print("|cff38bdf8[Azeroth Meteorology]|r Own profession mats: " ..
        (AM.settings.keepOwnProfMats and "KEEP (skipped by Load AH Loot)" or "SEND (loaded like other loot)"))
    updateMailBar()
    if GameTooltip.IsOwned and GameTooltip:IsOwned(self) then mailProfBtn_OnEnter(self) end
    AM.Notify("BREAKERS_SYNC")
end

local function ensureMailBar()
    if not SendMailFrame then return end
    if not isBreakerOn("showMailBar") then
        if mailBar then mailBar:Hide() end
        return
    end
    if not mailBar then
        local bar = CreateFrame("Frame", "AMSendMailBar", SendMailFrame, "BackdropTemplate")
        bar:SetSize(MAILBAR_W, 28)
        bar:SetPoint("TOPLEFT", SendMailFrame, "BOTTOMLEFT", 18, 4)
        bar:SetFrameLevel(SendMailFrame:GetFrameLevel() + 25)
        styleBox(bar, COLORS.bg, COLORS.cyan)

        local altLbl = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        altLbl:SetPoint("LEFT", 8, 0)
        altLbl:SetFont(STANDARD_TEXT_FONT, 10, "")
        altLbl:SetJustifyH("LEFT")
        if altLbl.SetWordWrap then altLbl:SetWordWrap(false) end
        bar._altLbl = altLbl

        local loadBtn = CreateFrame("Button", nil, bar, "BackdropTemplate")
        loadBtn:SetSize(112, 20)
        loadBtn:SetPoint("RIGHT", -5, 0)
        styleBox(loadBtn, COLORS.panel, COLORS.emerald)
        local lTxt = loadBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lTxt:SetPoint("CENTER", 0, 0)
        lTxt:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        lTxt:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
        loadBtn._label = lTxt
        bar._loadBtn = loadBtn

        local setBtn = CreateFrame("Button", nil, bar, "BackdropTemplate")
        setBtn:SetSize(34, 20)
        setBtn:SetPoint("RIGHT", loadBtn, "LEFT", -4, 0)
        styleBox(setBtn, COLORS.panel, COLORS.border)
        local sTxt = setBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        sTxt:SetPoint("CENTER", 0, 0)
        sTxt:SetFont(STANDARD_TEXT_FONT, 9, "")
        sTxt:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        sTxt:SetText("Set")
        bar._setBtn = setBtn

        local routeBtn = CreateFrame("Button", nil, bar, "BackdropTemplate")
        routeBtn:SetSize(44, 20)
        routeBtn:SetPoint("RIGHT", setBtn, "LEFT", -4, 0)
        styleBox(routeBtn, COLORS.panel, COLORS.border)
        local rTxt = routeBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rTxt:SetPoint("CENTER", 0, 0)
        rTxt:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
        rTxt:SetText("BANK")
        routeBtn._label = rTxt
        routeBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Multi-Alt Mail Routing Matrix", 0.22, 0.74, 0.97)
            GameTooltip:AddLine("Click to cycle specialty routes (BANK -> ORE -> HERB -> CLOTH -> LW -> ENCH).", 0.85, 0.90, 0.95, true)
            for _, d in ipairs(Logistics.MAIL_ROUTES) do
                local dest = Logistics.GetMailRouteRecipient(d.key)
                GameTooltip:AddDoubleLine("  " .. d.short .. " (" .. d.label .. ")", dest ~= "" and dest or "(unset)", 0.75, 0.82, 0.90, dest ~= "" and 0.20 or 0.58, dest ~= "" and 0.83 or 0.64, dest ~= "" and 0.60 or 0.72)
            end
            GameTooltip:AddLine("Type an alt's name in To: and click Set, or use /am route <cat> <AltName>.", 0.52, 0.62, 0.72, true)
            GameTooltip:Show()
        end)
        routeBtn:SetScript("OnLeave", mailTooltip_OnLeave)
        routeBtn:SetScript("OnClick", function()
            local idx = 1
            for i, d in ipairs(Logistics.MAIL_ROUTES) do
                if d.key == mailActiveRoute then idx = i; break end
            end
            local nxt = Logistics.MAIL_ROUTES[(idx % #Logistics.MAIL_ROUTES) + 1]
            mailActiveRoute = nxt.key
            local dest = Logistics.GetMailRouteRecipient(mailActiveRoute)
            if dest ~= "" and SendMailNameEditBox then
                SendMailNameEditBox:SetText(dest)
            end
            updateMailBar()
        end)
        bar._routeBtn = routeBtn

        -- Own-profession-mats toggle (shown only on characters with a primary production profession)
        local profBtn = CreateFrame("Button", nil, bar, "BackdropTemplate")
        profBtn:SetSize(MAIL_PROFBTN_W, 20)
        profBtn:SetPoint("RIGHT", routeBtn, "LEFT", -MAIL_PROFBTN_GAP, 0)
        styleBox(profBtn, COLORS.panel, COLORS.border)
        local pTxt = profBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        pTxt:SetPoint("CENTER", 0, 0)
        pTxt:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
        profBtn._label = pTxt
        profBtn:SetScript("OnEnter", mailProfBtn_OnEnter)
        profBtn:SetScript("OnLeave", mailTooltip_OnLeave)
        profBtn:SetScript("OnClick", mailProfBtn_OnClick)
        profBtn:Hide()
        bar._profBtn = profBtn

        setBtn:SetScript("OnEnter", function(self)
            local rDef = Logistics.GetMailRouteDef(mailActiveRoute)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Save Recipient for " .. rDef.label, 0.22, 0.74, 0.97)
            GameTooltip:AddLine("Saves the name currently typed in the 'To:' box for the active route (" .. rDef.short .. ").", 0.85, 0.90, 0.95, true)
            GameTooltip:AddLine("Or run: /am route " .. rDef.short:lower() .. " AltName", 0.58, 0.64, 0.72)
            GameTooltip:Show()
        end)
        setBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        setBtn:SetScript("OnClick", function()
            local typed = SendMailNameEditBox and SendMailNameEditBox:GetText() or ""
            typed = typed:match("^%s*(.-)%s*$") or ""
            if typed ~= "" then
                local rk = Logistics.SetMailRouteRecipient(mailActiveRoute, typed)
                local rDef = Logistics.GetMailRouteDef(rk)
                print("|cff38bdf8[Azeroth Meteorology]|r Saved " .. rDef.label .. " (" .. rDef.short .. "): " .. typed)
                updateMailBar()
            else
                print("|cff38bdf8[Azeroth Meteorology]|r Type an alt's name in the 'To:' box first, then click Set.")
            end
        end)

        loadBtn:SetScript("OnEnter", mailLoadBtn_OnEnter)
        loadBtn:SetScript("OnLeave", mailTooltip_OnLeave)
        loadBtn:SetScript("OnClick", function()
            local rDef = Logistics.GetMailRouteDef(mailActiveRoute)
            local alt = Logistics.GetMailRouteRecipient(mailActiveRoute)
            if alt ~= "" and SendMailNameEditBox then
                local cur = SendMailNameEditBox:GetText() or ""
                if cur == "" or mailActiveRoute ~= "ALL" then SendMailNameEditBox:SetText(alt) end
            end
            if SendMailSubjectEditBox then
                local sub = SendMailSubjectEditBox:GetText() or ""
                if sub == "" then SendMailSubjectEditBox:SetText("AM " .. rDef.short) end
            end
            local items, _, _, unknown = Logistics.GetMailLootItems(mailActiveRoute)
            if unknown > 0 then
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Skipped %d stack(s): item classification unavailable. Try again after item data loads.", unknown))
            end
            if #items == 0 then
                print("|cff38bdf8[Azeroth Meteorology]|r No AH-worthy items to attach.")
                return
            end
            -- Count already-attached slots
            local freeSlots = 0
            local maxAttach = ATTACHMENTS_MAX_SEND or 12
            for idx = 1, maxAttach do
                if not (GetSendMailItem and GetSendMailItem(idx)) then
                    freeSlots = freeSlots + 1
                end
            end
            local beforeFree = freeSlots
            local attempted = 0
            local skippedChanged = 0
            for _, it in ipairs(items) do
                if attempted >= freeSlots then break end
                if C_Container and C_Container.UseContainerItem then
                    local currentID = C_Container.GetContainerItemID(it.bag, it.slot)
                    local classID, subClassID = mailItemClass(currentID)
                    if currentID == it.id and classID ~= nil
                        and not (classID == 0 and subClassID == 1) then
                        pcall(C_Container.UseContainerItem, it.bag, it.slot)
                        attempted = attempted + 1
                    else
                        skippedChanged = skippedChanged + 1
                    end
                end
            end
            if skippedChanged > 0 then
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Skipped %d changed or unclassified stack(s); try again.", skippedChanged))
            end
            C_Timer.After(0.25, function()
                local afterFree = 0
                for idx = 1, maxAttach do
                    if not (GetSendMailItem and GetSendMailItem(idx)) then
                        afterFree = afterFree + 1
                    end
                end
                local actual = math.max(0, beforeFree - afterFree)
                local rem = #Logistics.GetMailLootItems()
                local tail = (actual < attempted and rem > 0) and (" (click again for remaining " .. rem .. ")") or ""
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Attached %d stack(s) for %s.%s",
                    actual, (alt ~= "" and alt or "mail"), tail))
                updateMailBar()
            end)
        end)

        mailBar = bar
    end
    mailBar:Show()
    updateMailBar()
end

-- =========================================================================
-- 7. BANK "FLOOD" WAREHOUSING BUTTON (Store Stock <= -20% vs Median)
-- =========================================================================
function Logistics.GetFloodedBagItems(thresholdPct)
    local list = {}
    if not C_Container or not C_Container.GetContainerNumSlots or not AM.Stats or not AM.Stats.GetItemMarketSummary then
        return list
    end
    thresholdPct = thresholdPct or -10
    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}

    for bag = 0, maxBag do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID and (not ignored[itemID]) and (not isProtectedUtilityItem(itemID)) then
                local cinfo = C_Container.GetContainerItemInfo(bag, slot)
                if not (cinfo and cinfo.isLocked) and not isBagSlotBound(bag, slot, cinfo) then
                    local name, _, quality = AM.Core.GetItemInfo(itemID)
                    if (quality or 1) >= 1 then
                        local sum = AM.Stats.GetItemMarketSummary(itemID)
                        if sum and (sum.samples or 0) >= 2 and sum.deltaPct and sum.deltaPct <= thresholdPct then
                            table.insert(list, {
                                bag = bag,
                                slot = slot,
                                id = itemID,
                                name = name or ("Item #" .. itemID),
                                qty = (cinfo and cinfo.stackCount) or 1,
                                deltaPct = sum.deltaPct,
                                min = sum.min,
                                median = sum.median,
                            })
                        end
                    end
                end
            end
        end
    end

    table.sort(list, function(a, b)
        return (a.deltaPct or 0) < (b.deltaPct or 0)
    end)
    return list
end

function Logistics.GetWorthBankItems(minPct)
    local list = {}
    if not C_Container or not C_Container.GetContainerNumSlots or not AM.Stats or not AM.Stats.GetItemMarketSummary then
        return list
    end
    minPct = minPct or 0
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}
    local bankBags = (AM.Core and AM.Core.GetBankBagIDs) and AM.Core.GetBankBagIDs() or { -1, 6, 7, 8, 9, 10, 11 }

    for _, bag in ipairs(bankBags) do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID and (not ignored[itemID]) and (not isProtectedUtilityItem(itemID)) then
                local cinfo = C_Container.GetContainerItemInfo(bag, slot)
                if not (cinfo and cinfo.isLocked) and not isBagSlotBound(bag, slot, cinfo) then
                    local name, _, quality = AM.Core.GetItemInfo(itemID)
                    if (quality or 1) >= 1 then
                        local sum = AM.Stats.GetItemMarketSummary(itemID)
                        if sum and (sum.samples or 0) >= 2 and sum.deltaPct and sum.deltaPct > minPct then
                            table.insert(list, {
                                bag = bag,
                                slot = slot,
                                id = itemID,
                                name = name or ("Item #" .. itemID),
                                qty = (cinfo and cinfo.stackCount) or 1,
                                deltaPct = sum.deltaPct,
                                min = sum.min,
                                median = sum.median,
                            })
                        end
                    end
                end
            end
        end
    end

    table.sort(list, function(a, b)
        return (a.deltaPct or 0) > (b.deltaPct or 0)
    end)
    return list
end

local bankFloodBtn = nil
local bankWorthBtn = nil
local bankFillBtn = nil

local function fillBankReady()
    return isBreakerOn("showBankButtons") and BankFrame and BankFrame:IsShown()
        and not (InCombatLockdown and InCombatLockdown())
        and Enum and Enum.BankType and Enum.BankType.Character ~= nil
        and C_Bank and C_Bank.CanViewBank and C_Bank.CanViewBank(Enum.BankType.Character)
        and BankFrame.GetActiveBankType
        and BankFrame:GetActiveBankType() == Enum.BankType.Character
end

local function fillEligible(bag, slot)
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if not info or not info.itemID then
        return nil, C_Container.GetContainerItemID(bag, slot) ~= nil
    end
    local id = info.itemID
    if info.isLocked == nil or info.stackCount == nil or info.hyperlink == nil then return nil, true end
    if info.isLocked or (AM.settings and AM.settings.ignoredSell and AM.settings.ignoredSell[id])
        or isProtectedUtilityItem(id) then return nil end
    local getInstant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    if not getInstant or not AM.Core or not AM.Core.GetItemInfo then return nil, true end
    local _, _, _, _, _, classID, subClassID = getInstant(id)
    local _, _, quality = AM.Core.GetItemInfo(id)
    if classID == nil or subClassID == nil or quality == nil or info.isBound == nil then return nil, true end
    if quality < 1 or isBagSlotBound(bag, slot, info) then return nil end
    return { bag = bag, slot = slot, id = id, link = info.hyperlink, qty = info.stackCount }
end

local function fillBags()
    local prefix = "|cff38bdf8[Azeroth Meteorology]|r "
    if not fillBankReady() then
        print(prefix .. "Open the character bank outside combat to fill bags.")
        return
    end
    if CursorHasItem and CursorHasItem() then
        print(prefix .. "Clear the cursor before filling bags.")
        return
    end
    if not C_Bank.FetchPurchasedBankTabIDs or not C_Container
        or not C_Container.GetContainerNumSlots or not C_Container.GetContainerItemInfo or not C_Container.GetContainerItemID
        or not C_Container.UseContainerItem or not Enum.BagIndex
        or not Enum.BagIndex.CharacterBankTab_1 or not Enum.BagIndex.CharacterBankTab_9 then
        print(prefix .. "Fill Bags is unavailable: required bank APIs are missing.")
        return
    end
    local tabs = C_Bank.FetchPurchasedBankTabIDs(Enum.BankType.Character)
    if type(tabs) ~= "table" then
        print(prefix .. "Fill Bags could not read character bank tabs.")
        return
    end
    local items, unknown, seen = {}, 0, {}
    for _, bag in ipairs(tabs) do
        if type(bag) ~= "number" or bag < Enum.BagIndex.CharacterBankTab_1
            or bag > Enum.BagIndex.CharacterBankTab_9 or seen[bag] then
            print(prefix .. "Fill Bags stopped: unexpected character bank tab ID.")
            return
        end
        seen[bag] = true
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local item, missing = fillEligible(bag, slot)
            if item then items[#items + 1] = item end
            if missing then unknown = unknown + 1 end
        end
    end
    local attempted, changed = 0, 0
    for _, item in ipairs(items) do
        if not fillBankReady() or (CursorHasItem and CursorHasItem()) then
            print(prefix .. "Fill Bags stopped: bank, combat, or cursor state changed.")
            return
        end
        local current = fillEligible(item.bag, item.slot)
        if current and current.id == item.id and current.link == item.link and current.qty == item.qty then
            local ok, err = pcall(C_Container.UseContainerItem, item.bag, item.slot)
            if not ok then
                print(prefix .. "Fill Bags stopped after " .. attempted .. " request(s): " .. tostring(err))
                return
            end
            attempted = attempted + 1
        else
            changed = changed + 1
        end
    end
    print(prefix .. "Fill Bags requested " .. attempted .. " stack transfer(s); results depend on bag space and the client."
        .. (unknown > 0 and (" Skipped " .. unknown .. " stack(s) with incomplete item data.") or "")
        .. (changed > 0 and (" Skipped " .. changed .. " changed stack(s).") or ""))
end

local function updateBankWorthBtn()
    if not bankWorthBtn then return end
    if not isBreakerOn("showBankButtons") then
        bankWorthBtn:Hide()
        return
    end
    if not BankFrame or not BankFrame:IsShown() then return end
    local items = Logistics.GetWorthBankItems(0)
    bankWorthBtn._items = items
    bankWorthBtn._label:SetText(string.format("Worth (%d)", #items))
    if #items > 0 then
        bankWorthBtn:SetBackdropBorderColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
        bankWorthBtn._label:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
    else
        bankWorthBtn:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
        bankWorthBtn._label:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    end
end

local function updateBankFloodBtn()
    if not bankFloodBtn then return end
    if not isBreakerOn("showBankButtons") then
        bankFloodBtn:Hide()
        return
    end
    if not BankFrame or not BankFrame:IsShown() then return end
    local items = Logistics.GetFloodedBagItems(-10)
    bankFloodBtn._items = items
    bankFloodBtn._label:SetText(string.format("Flood (%d)", #items))
    if #items > 0 then
        bankFloodBtn:SetBackdropBorderColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
        bankFloodBtn._label:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
    else
        bankFloodBtn:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
        bankFloodBtn._label:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    end
end

local function ensureBankFloodBtn()
    if not BankFrame then return end
    if not isBreakerOn("showBankButtons") then
        if bankFloodBtn then bankFloodBtn:Hide() end
        if bankWorthBtn then bankWorthBtn:Hide() end
        if bankFillBtn then bankFillBtn:Hide() end
        return
    end
    if not bankFloodBtn then
        local b = CreateFrame("Button", "AMBankFloodBtn", BankFrame, "BackdropTemplate")
        b:SetSize(82, 22)
        b:SetPoint("TOPRIGHT", BankFrame, "TOPRIGHT", -32, -28)
        b:SetFrameLevel(BankFrame:GetFrameLevel() + 25)
        b:SetClampedToScreen(true)
        styleBox(b, COLORS.bg, COLORS.border)

        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("CENTER", 0, 0)
        lbl:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        b._label = lbl

        b:SetMovable(true)
        b:RegisterForDrag("LeftButton")
        b:SetScript("OnDragStart", function(self)
            if IsShiftKeyDown() then self._dragging = true; self:StartMoving() end
        end)
        b:SetScript("OnDragStop", function(self)
            if self._dragging then self._dragging = false; self:StopMovingOrSizing() end
        end)

        b:SetScript("OnEnter", function(self)
            local items = Logistics.GetFloodedBagItems(-10)
            self._items = items
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
            GameTooltip:AddLine("Store Flooded Stock (<= -10% vs Med)", 0.22, 0.74, 0.97)
            if #items == 0 then
                GameTooltip:AddLine("No flooded/depressed items in your bags right now.", 0.58, 0.64, 0.72)
            else
                GameTooltip:AddLine("Click to warehouse all depressed items into Bank:", 0.85, 0.90, 0.95)
                for i = 1, math.min(#items, 8) do
                    local it = items[i]
                    GameTooltip:AddDoubleLine(
                        "  " .. it.name .. " x" .. it.qty,
                        string.format("%.0f%% vs med", it.deltaPct),
                        0.89, 0.91, 0.94,
                        0.96, 0.36, 0.36
                    )
                end
                if #items > 8 then
                    GameTooltip:AddLine(string.format("  ...and %d more stack(s)", #items - 8), 0.58, 0.64, 0.72)
                end
            end
            GameTooltip:AddLine("Shift-Drag to reposition.", 0.45, 0.52, 0.60)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetScript("OnClick", function()
            if not BankFrame or not BankFrame:IsShown() then return end
            if InCombatLockdown and InCombatLockdown() then return end
            local items = Logistics.GetFloodedBagItems(-10)
            if #items == 0 then
                print("|cff38bdf8[Azeroth Meteorology]|r No flooded stock (<= -10% vs median) in bags.")
                updateBankFloodBtn()
                return
            end
            local beforeCount = #items
            for _, it in ipairs(items) do
                if C_Container and C_Container.UseContainerItem then
                    pcall(C_Container.UseContainerItem, it.bag, it.slot)
                end
            end
            C_Timer.After(0.35, function()
                local afterItems = Logistics.GetFloodedBagItems(-10)
                local actual = math.max(0, beforeCount - #afterItems)
                local tail = (#afterItems > 0) and (" (" .. #afterItems .. " left — click again or bank full)") or ""
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Warehoused %d flooded stack(s) (<= -10%% vs med) into Bank.%s", actual, tail))
                updateBankFloodBtn()
                updateBagPills()
                if AM.Ledger and AM.Ledger.SnapshotBank then AM.Ledger.SnapshotBank() end
            end)
        end)
        bankFloodBtn = b
    end
    if not bankWorthBtn then
        local w = CreateFrame("Button", "AMBankWorthBtn", BankFrame, "BackdropTemplate")
        w:SetSize(84, 22)
        w:SetPoint("RIGHT", bankFloodBtn, "LEFT", -6, 0)
        w:SetFrameLevel(BankFrame:GetFrameLevel() + 25)
        w:SetClampedToScreen(true)
        styleBox(w, COLORS.bg, COLORS.border)

        local wlbl = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        wlbl:SetPoint("CENTER", 0, 0)
        wlbl:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        w._label = wlbl

        w:SetMovable(true)
        w:RegisterForDrag("LeftButton")
        w:SetScript("OnDragStart", function(self)
            if IsShiftKeyDown() then self._dragging = true; self:StartMoving() end
        end)
        w:SetScript("OnDragStop", function(self)
            if self._dragging then self._dragging = false; self:StopMovingOrSizing() end
        end)

        w:SetScript("OnEnter", function(self)
            local items = Logistics.GetWorthBankItems(0)
            self._items = items
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
            GameTooltip:AddLine("Pull Worth Stock (> 0% vs Med)", 0.22, 0.74, 0.97)
            if #items == 0 then
                GameTooltip:AddLine("No banked stock currently above rolling median.", 0.58, 0.64, 0.72)
            else
                GameTooltip:AddLine("Click to pull profitable stock from Bank to Bags:", 0.85, 0.90, 0.95)
                for i = 1, math.min(#items, 8) do
                    local it = items[i]
                    GameTooltip:AddDoubleLine(
                        "  " .. it.name .. " x" .. it.qty,
                        string.format("+%.0f%% vs med", it.deltaPct),
                        0.89, 0.91, 0.94,
                        0.20, 0.83, 0.60
                    )
                end
                if #items > 8 then
                    GameTooltip:AddLine(string.format("  ...and %d more stack(s)", #items - 8), 0.58, 0.64, 0.72)
                end
            end
            GameTooltip:AddLine("Shift-Drag to reposition.", 0.45, 0.52, 0.60)
            GameTooltip:Show()
        end)
        w:SetScript("OnLeave", function() GameTooltip:Hide() end)
        w:SetScript("OnClick", function()
            if not BankFrame or not BankFrame:IsShown() then return end
            if InCombatLockdown and InCombatLockdown() then return end
            local items = Logistics.GetWorthBankItems(0)
            if #items == 0 then
                print("|cff38bdf8[Azeroth Meteorology]|r No banked stock above median (> 0%) right now.")
                updateBankWorthBtn()
                return
            end
            local beforeCount = #items
            for _, it in ipairs(items) do
                if C_Container and C_Container.UseContainerItem then
                    pcall(C_Container.UseContainerItem, it.bag, it.slot)
                end
            end
            C_Timer.After(0.35, function()
                local afterItems = Logistics.GetWorthBankItems(0)
                local actual = math.max(0, beforeCount - #afterItems)
                local tail = (#afterItems > 0) and (" (" .. #afterItems .. " left — click again or bags full)") or ""
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Pulled %d stack(s) (> 0%% vs med) from Bank to Bags.%s", actual, tail))
                updateBankWorthBtn()
                updateBankFloodBtn()
                updateBagPills()
                if AM.Ledger and AM.Ledger.SnapshotBank then AM.Ledger.SnapshotBank() end
            end)
        end)
        bankWorthBtn = w
    end
    if not bankFillBtn then
        local f = CreateFrame("Button", "AMBankFillBtn", BankFrame, "BackdropTemplate")
        f:SetSize(84, 22)
        f:SetPoint("RIGHT", bankWorthBtn, "LEFT", -6, 0)
        f:SetFrameLevel(BankFrame:GetFrameLevel() + 25)
        f:SetClampedToScreen(true)
        styleBox(f, COLORS.bg, COLORS.border)
        local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("CENTER", 0, 0)
        label:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        label:SetText("Fill Bags")
        label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", function(self)
            if IsShiftKeyDown() then self._dragging = true; self:StartMoving() end
        end)
        f:SetScript("OnDragStop", function(self)
            if self._dragging then self._dragging = false; self:StopMovingOrSizing() end
        end)
        f:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
            GameTooltip:AddLine("Fill Bags", 0.22, 0.74, 0.97)
            GameTooltip:AddLine("Request eligible character-bank items, regardless of market price.", 0.85, 0.90, 0.95, true)
            GameTooltip:AddLine("Keepers, utility, bound, poor and locked items stay in the bank.", 0.58, 0.64, 0.72, true)
            GameTooltip:AddLine("Bag space and client restrictions determine what moves. Shift-drag to reposition.", 0.58, 0.64, 0.72, true)
            GameTooltip:Show()
        end)
        f:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f:SetScript("OnClick", fillBags)
        bankFillBtn = f
    end
    bankFloodBtn:Show()
    bankWorthBtn:Show()
    bankFillBtn:Show()
    updateBankFloodBtn()
    updateBankWorthBtn()
end

-- =========================================================================
-- 5. COMPACT STACK-VALUE OVERLAYS ON BAG & BANK ICONS (Green=Sell, Orange=Flat, Red=Hold)
-- =========================================================================
local bagValPending = false
local bagValGlobalsHooked = false
local bagValAutoRuns = 0
local bagValLastDrawn = 0
local bagValLastReason = "none"

local function formatBagValCompact(copper)
    copper = math.floor((tonumber(copper) or 0) + 0.5)
    if copper <= 0 then return nil end
    if copper >= 100000 then -- >= 10g -> "12g", "125g"
        return string.format("%dg", math.floor(copper / 10000 + 0.5))
    elseif copper >= 10000 then -- 1g..9.99g -> "4.3g" (or "10g" if >= 9.95g)
        local g10 = math.floor(copper / 1000 + 0.5)
        if g10 >= 100 then
            return string.format("%dg", math.floor(g10 / 10 + 0.5))
        end
        return string.format("%.1fg", g10 / 10)
    elseif copper >= 100 then -- 1s..99s -> "85s" (or "1.0g" if >= 99.5s)
        local s = math.floor(copper / 100 + 0.5)
        if s >= 100 then return "1.0g" end
        return string.format("%ds", s)
    else
        return string.format("%dc", copper)
    end
end

local function hideSlotOverlay(btn)
    if btn._amValFS then btn._amValFS:Hide() end
end

local function updateSlotButtonOverlay(btn, bag, slot)
    if not btn then return end
    local enabled = (not AM.settings) or (AM.settings.showBagValues ~= false)
    if not enabled or not bag or not slot or not C_Container or not C_Container.GetContainerItemInfo then
        hideSlotOverlay(btn)
        return
    end

    local cinfo = C_Container.GetContainerItemInfo(bag, slot)
    local itemID = cinfo and cinfo.itemID
    if not itemID or cinfo.isBound then
        hideSlotOverlay(btn)
        return
    end

    -- Skip locked Keepers and protected utility items (Hearthstone, tools, food, quest items)
    local ignored = AM.settings and AM.settings.ignoredSell
    if (ignored and ignored[itemID]) or Logistics.IsProtectedUtilityItem(itemID) then
        hideSlotOverlay(btn)
        return
    end

    local qty = math.max(1, tonumber(cinfo.stackCount) or 1)
    local quality, sellPrice = nil, 0
    if AM.Core and AM.Core.GetCachedItemBasic then
        local _, q, sp = AM.Core.GetCachedItemBasic(itemID)
        quality = q
        sellPrice = tonumber(sp) or 0
    end
    quality = quality or (cinfo.quality or 1)

    local stackVal = 0
    local r, g, b = 0.74, 0.79, 0.86 -- readable neutral gray (vendor/unscanned)

    if quality == 0 then
        stackVal = sellPrice * qty
    else
        local ahMin = AM.Core and AM.Core.GetBestKnownPrice and AM.Core.GetBestKnownPrice(itemID) or nil
        local ahNetUnit = (ahMin and ahMin > 0) and math.floor(ahMin * 0.95) or 0
        if ahNetUnit > 0 and ahNetUnit >= sellPrice then
            stackVal = ahNetUnit * qty
            local med, nSamples = nil, 0
            if AM.Stats and AM.Stats.GetRollingMedian then
                med, nSamples = AM.Stats.GetRollingMedian(itemID)
            end
            if med and med > 0 and (nSamples or 0) >= 2 then
                local deltaPct = ((ahMin - med) / med) * 100
                if deltaPct >= 8 then
                    r, g, b = 0.20, 0.96, 0.58 -- Green: SELL (above typical)
                elseif deltaPct <= -8 then
                    r, g, b = 1.00, 0.34, 0.34 -- Red: HOLD (below typical)
                else
                    r, g, b = 1.00, 0.68, 0.14 -- Orange: FLAT (normal range)
                end
            else
                r, g, b = 0.72, 0.86, 1.00 -- Calibrating / single scan
            end
        elseif sellPrice > 0 then
            stackVal = sellPrice * qty
        end
    end

    local txt = formatBagValCompact(stackVal)
    if not txt then
        hideSlotOverlay(btn)
        return
    end

    local fs = btn._amValFS
    if not fs then
        fs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        pcall(fs.SetDrawLayer, fs, "OVERLAY", 7)
        fs:SetShadowColor(0, 0, 0, 1)
        fs:SetShadowOffset(1, -1)
        fs:SetPoint("TOP", btn, "TOP", 0, -2)
        fs:SetJustifyH("CENTER")
        btn._amValFS = fs
    end
    local fontSize = (#txt >= 4) and 11 or 12
    if btn._amValFontSize ~= fontSize then
        fs:SetFont(STANDARD_TEXT_FONT, fontSize, "OUTLINE")
        btn._amValFontSize = fontSize
    end
    fs:SetTextColor(r, g, b, 1)
    fs:SetText(txt)
    fs:Show()
    return true
end

local function resolveButtonBagSlot(btn, fallbackBag)
    if type(btn) ~= "table" then return nil, nil end
    local bag = nil
    if btn.GetBagID then
        local ok, v = pcall(btn.GetBagID, btn)
        if ok and type(v) == "number" then bag = v end
    end
    if bag == nil and btn.GetBankTabID then
        local ok, v = pcall(btn.GetBankTabID, btn)
        if ok and type(v) == "number" then bag = v end
    end
    if bag == nil and type(btn.bagID) == "number" then bag = btn.bagID end
    if bag == nil then
        local par = btn.GetParent and btn:GetParent()
        if par and par.GetID then
            local ok, v = pcall(par.GetID, par)
            if ok and type(v) == "number" then bag = v end
        end
    end
    if bag == nil then bag = fallbackBag end

    local slot = nil
    if btn.GetContainerSlotID then
        local ok, v = pcall(btn.GetContainerSlotID, btn)
        if ok and type(v) == "number" and v > 0 then slot = v end
    end
    if slot == nil and btn.GetSlotIndex then
        local ok, v = pcall(btn.GetSlotIndex, btn)
        if ok and type(v) == "number" and v > 0 then slot = v end
    end
    if slot == nil and btn.GetID then
        local ok, v = pcall(btn.GetID, btn)
        if ok and type(v) == "number" and v > 0 then slot = v end
    end
    if slot == nil and type(btn.slotID) == "number" and btn.slotID > 0 then slot = btn.slotID end
    return bag, slot
end

local function updateSingleButton(btn, fallbackBag)
    local bag, slot = resolveButtonBagSlot(btn, fallbackBag)
    if bag ~= nil and slot ~= nil and slot > 0 then
        return updateSlotButtonOverlay(btn, bag, slot) == true
    end
    return false
end

local function collectFrameItemButtons(frame)
    local out = {}
    local seen = {}
    local function add(btn)
        if type(btn) == "table" and not seen[btn] then
            seen[btn] = true
            table.insert(out, btn)
        end
    end

    if type(frame.Items) == "table" and #frame.Items > 0 then
        for _, btn in ipairs(frame.Items) do add(btn) end
    end
    if #out == 0 and frame.EnumerateValidItems then
        pcall(function()
            for a, b in frame:EnumerateValidItems() do
                add((type(b) == "table") and b or ((type(a) == "table") and a or nil))
            end
        end)
    end
    if #out == 0 and frame.EnumerateItems then
        pcall(function()
            for a, b in frame:EnumerateItems() do
                add((type(b) == "table") and b or ((type(a) == "table") and a or nil))
            end
        end)
    end
    if #out == 0 and frame.GetChildren then
        local children = { frame:GetChildren() }
        for _, ch in ipairs(children) do
            if type(ch) == "table" and (ch.GetBagID or ch.GetContainerSlotID or ch.hasItem ~= nil or (ch.GetID and (ch:GetID() or 0) > 0 and ch.icon)) then
                add(ch)
            end
        end
    end
    if #out == 0 and frame.GetName then
        local fName = frame:GetName()
        if fName then
            for i = 1, 40 do
                local btn = _G[fName .. "Item" .. i]
                if btn then add(btn) else break end
            end
        end
    end
    return out
end

local function updateContainerFrameOverlays(frame)
    if not frame or not frame:IsShown() then return 0 end
    local fallbackBag = frame.GetID and frame:GetID() or nil
    local btns = collectFrameItemButtons(frame)
    local count = 0
    for _, btn in ipairs(btns) do
        if updateSingleButton(btn, fallbackBag) then
            count = count + 1
        end
    end
    return count
end

local function updateAllBagValueOverlays(reason)
    bagValPending = false
    if not AM.region then return 0 end

    local drawn = 0
    if ContainerFrameCombinedBags and ContainerFrameCombinedBags:IsShown() then
        drawn = drawn + updateContainerFrameOverlays(ContainerFrameCombinedBags)
    end
    local maxFrames = NUM_CONTAINER_FRAMES or 13
    for i = 1, maxFrames do
        local cf = _G["ContainerFrame" .. i]
        if cf and cf:IsShown() then
            drawn = drawn + updateContainerFrameOverlays(cf)
        end
    end
    if BankFrame and BankFrame:IsShown() then
        local bankBagID = (Enum and Enum.BagIndex and Enum.BagIndex.Bank) or -1
        if BankSlotsFrame and BankSlotsFrame:IsShown() then
            for s = 1, 28 do
                local btn = BankSlotsFrame["Item" .. s] or _G["BankFrameItem" .. s]
                if btn and updateSlotButtonOverlay(btn, bankBagID, btn:GetID() or s) then
                    drawn = drawn + 1
                end
            end
        end
        if BankFrame.BankPanel and BankFrame.BankPanel:IsShown() then
            if type(BankFrame.BankPanel.itemButtonPool) == "table" and BankFrame.BankPanel.itemButtonPool.EnumerateActive then
                for btn in BankFrame.BankPanel.itemButtonPool:EnumerateActive() do
                    if updateSingleButton(btn, bankBagID) then drawn = drawn + 1 end
                end
            elseif BankFrame.BankPanel.EnumerateValidItems then
                pcall(function()
                    for a, b in BankFrame.BankPanel:EnumerateValidItems() do
                        local btn = (type(b) == "table") and b or ((type(a) == "table") and a or nil)
                        if btn and updateSingleButton(btn, bankBagID) then drawn = drawn + 1 end
                    end
                end)
            end
        end
    end
    if reason ~= "debug" then
        bagValAutoRuns = bagValAutoRuns + 1
        bagValLastReason = tostring(reason or "auto")
    end
    bagValLastDrawn = drawn
    return drawn
end

local pendingBagValReason = "auto"
local function requestBagValueUpdate(reason)
    if type(reason) == "string" then
        pendingBagValReason = reason
    end
    if bagValPending then return end
    bagValPending = true
    C_Timer.After(0.06, function()
        updateAllBagValueOverlays(pendingBagValReason)
    end)
end

local function safeHookMethod(obj, method, fn)
    if obj and type(obj[method]) == "function" then
        pcall(hooksecurefunc, obj, method, fn)
    end
end

local function safeHookGlobal(name, fn)
    if type(_G[name]) == "function" then
        pcall(hooksecurefunc, name, fn)
    end
end

local function attachShowWatcher(frame, tag)
    if not frame or frame._amValWatcher then return end
    local w = CreateFrame("Frame", nil, frame)
    w:SetSize(1, 1)
    w:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    w:Show()
    w:SetScript("OnShow", function()
        requestBagValueUpdate(tag or "OnShow")
    end)
    frame._amValWatcher = w
end

local function hookContainerFrame(frame, tag)
    if not frame then return end
    attachShowWatcher(frame, tag)
    if not frame._amValMethodHooked then
        frame._amValMethodHooked = true
        safeHookMethod(frame, "UpdateItems", function() requestBagValueUpdate(tag .. ":UpdateItems") end)
        safeHookMethod(frame, "Update", function() requestBagValueUpdate(tag .. ":Update") end)
    end
end

local function ensureBagValueHooks()
    if ContainerFrameCombinedBags then
        hookContainerFrame(ContainerFrameCombinedBags, "CombinedBags")
    end
    local maxFrames = NUM_CONTAINER_FRAMES or 13
    for i = 1, maxFrames do
        local cf = _G["ContainerFrame" .. i]
        if cf then
            hookContainerFrame(cf, "CF" .. i)
        end
    end
    if BankFrame then
        attachShowWatcher(BankFrame, "BankFrame")
    end
    if not bagValGlobalsHooked then
        bagValGlobalsHooked = true
        local cfm = _G.ContainerFrameMixin
        if type(cfm) == "table" then
            safeHookMethod(cfm, "UpdateItems", function() requestBagValueUpdate("CFMixin:UpdateItems") end)
        end
        safeHookGlobal("ContainerFrame_Update", function() requestBagValueUpdate("ContainerFrame_Update") end)
        safeHookGlobal("ToggleAllBags", function() requestBagValueUpdate("ToggleAllBags") end)
        safeHookGlobal("OpenAllBags", function() requestBagValueUpdate("OpenAllBags") end)
        safeHookGlobal("ToggleBag", function() requestBagValueUpdate("ToggleBag") end)
        safeHookGlobal("ToggleBackpack", function() requestBagValueUpdate("ToggleBackpack") end)
        safeHookGlobal("BankFrame_UpdateItems", function() requestBagValueUpdate("BankFrame_UpdateItems") end)
    end
    requestBagValueUpdate("init")
end

function Logistics.DebugBagValues()
    ensureBagValueHooks()
    local enabled = (not AM.settings) or (AM.settings.showBagValues ~= false)
    local preAutoRuns, preReason, preDrawn = bagValAutoRuns, bagValLastReason, bagValLastDrawn
    local nowDrawn = updateAllBagValueOverlays("debug")
    print(string.format("|cff38bdf8[AM BagVals Debug]|r enabled=%s region=%s autoRuns=%d lastReason=%s preDrawn=%d nowDrawn=%d",
        tostring(enabled), tostring(AM.region ~= nil), preAutoRuns, tostring(preReason), preDrawn, nowDrawn))
    local frames = {}
    if ContainerFrameCombinedBags then table.insert(frames, { "CombinedBags", ContainerFrameCombinedBags }) end
    for i = 1, (NUM_CONTAINER_FRAMES or 13) do
        local cf = _G["ContainerFrame" .. i]
        if cf then table.insert(frames, { "ContainerFrame" .. i, cf }) end
    end
    for _, pair in ipairs(frames) do
        local name, fr = pair[1], pair[2]
        if fr:IsShown() then
            local btns = collectFrameItemButtons(fr)
            local valued, shownSamples = 0, 0
            local sampleLines = {}
            for _, btn in ipairs(btns) do
                local fs = btn._amValFS
                if fs and fs:IsShown() and fs:GetText() then
                    valued = valued + 1
                    if shownSamples < 4 then
                        shownSamples = shownSamples + 1
                        local b, s = resolveButtonBagSlot(btn, fr.GetID and fr:GetID() or nil)
                        local ci = (b ~= nil and s ~= nil and C_Container) and C_Container.GetContainerItemInfo(b, s) or nil
                        table.insert(sampleLines, string.format("    slot(%s,%s) id=%s x%s -> %s",
                            tostring(b), tostring(s), tostring(ci and ci.itemID), tostring(ci and ci.stackCount or 1), tostring(fs:GetText())))
                    end
                end
            end
            print(string.format("  %s: SHOWN · %d buttons · %d valued (watcher=%s)",
                name, #btns, valued, tostring(fr._amValWatcher ~= nil)))
            for _, line in ipairs(sampleLines) do print(line) end
        end
    end
end

-- =========================================================================
-- BREAKER PANEL: apply Logistics switches immediately (called by UI Breaker Panel)
-- Bag Gains Pill, Bag Drop Helper, Merchant Floor, Bank Flood/Worth, Mail bar, Prof Auto-Keepers
-- =========================================================================
function Logistics.ApplyBreakers()
    -- Bag frame children: never create/restyle BackdropTemplate frames on ContainerFrames in combat;
    -- updateBagPills() self-defers to PLAYER_REGEN_ENABLED via pendingBagUpdate.
    if InCombatLockdown and InCombatLockdown() then
        updateBagPills()
    else
        ensureBagPills()
    end

    if isBreakerOn("showMerchantFloor") then
        if MerchantFrame and MerchantFrame:IsShown() then ensureMerchantButton() end
    elseif merchBtn then
        merchBtn:Hide()
    end

    if isBreakerOn("showBankButtons") then
        if BankFrame and BankFrame:IsShown() then ensureBankFloodBtn() end
    else
        if bankFloodBtn then bankFloodBtn:Hide() end
        if bankWorthBtn then bankWorthBtn:Hide() end
        if bankFillBtn then bankFillBtn:Hide() end
    end

    -- Mail bar visibility + Prof: KEEP/SEND label & Load AH Loot count (keepOwnProfMats)
    if isBreakerOn("showMailBar") then
        if SendMailFrame and SendMailFrame:IsShown() then ensureMailBar() end
    elseif mailBar then
        mailBar:Hide()
    end
end

-- =========================================================================
-- EVENT WATCHER
-- =========================================================================
local logFrame = CreateFrame("Frame")
local function safeRegEvent(ev)
    pcall(logFrame.RegisterEvent, logFrame, ev)
end
safeRegEvent("PLAYER_ENTERING_WORLD")
safeRegEvent("PLAYER_REGEN_ENABLED")
safeRegEvent("BAG_UPDATE_DELAYED")
safeRegEvent("MERCHANT_SHOW")
safeRegEvent("BANKFRAME_OPENED")
safeRegEvent("PLAYER_BANKSLOTS_CHANGED")
safeRegEvent("BANK_TABS_CHANGED")
safeRegEvent("MAIL_SHOW")
safeRegEvent("MAIL_SEND_INFO_UPDATE")
safeRegEvent("MAIL_SEND_SUCCESS")
safeRegEvent("SKILL_LINES_CHANGED")

logFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(1.0, function()
            ensureBagPills()
            ensureBagValueHooks()
        end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingBagUpdate then
            updateBagPills()
            requestBagValueUpdate("REGEN_ENABLED")
        end
    elseif event == "BAG_UPDATE_DELAYED" then
        ensureBagValueHooks()
        updateBagPills()
        requestBagValueUpdate("BAG_UPDATE_DELAYED")
        if MerchantFrame and MerchantFrame:IsShown() then updateMerchantButton() end
        if BankFrame and BankFrame:IsShown() then updateBankFloodBtn(); updateBankWorthBtn() end
        if SendMailFrame and SendMailFrame:IsShown() then updateMailBar() end
    elseif event == "PLAYER_BANKSLOTS_CHANGED" or event == "BANK_TABS_CHANGED" then
        requestBagValueUpdate(event)
    elseif event == "MERCHANT_SHOW" then
        ensureMerchantButton()
    elseif event == "BANKFRAME_OPENED" then
        C_Timer.After(0.15, function()
            ensureBankFloodBtn()
            ensureBagValueHooks()
            requestBagValueUpdate("BANKFRAME_OPENED")
        end)
    elseif event == "MAIL_SHOW" then
        C_Timer.After(0.15, ensureMailBar)
    elseif event == "MAIL_SEND_INFO_UPDATE" or event == "MAIL_SEND_SUCCESS" then
        C_Timer.After(0.15, updateMailBar)
    elseif event == "SKILL_LINES_CHANGED" then
        -- Profession learned/unlearned while mailbox is open: re-evaluate toggle visibility + counts
        if mailBar and SendMailFrame and SendMailFrame:IsShown() then updateMailBar() end
    end
end)

AM.Subscribe(function(event)
    if event == "DB_READY" then
        C_Timer.After(0.5, function()
            ensureBagPills()
            ensureBagValueHooks()
        end)
    elseif event == "BAGVALS_TOGGLE" then
        requestBagValueUpdate("TOGGLE")
    elseif event == "FULL_SCAN_COMPLETE" or event == "HISTORY_UPDATED" or event == "SELL_REFRESH" then
        updateBagPills()
        requestBagValueUpdate(event)
        if MerchantFrame and MerchantFrame:IsShown() then updateMerchantButton() end
        if SendMailFrame and SendMailFrame:IsShown() then updateMailBar() end
    end
end)
