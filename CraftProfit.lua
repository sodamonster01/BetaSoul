local _, AM = ...

AM.CraftProfit = {}
local CraftProfit = AM.CraftProfit

local COLORS = {
    bg      = { 0.05, 0.08, 0.13, 0.96 },
    border  = { 0.16, 0.25, 0.36, 1.00 },
    cyan    = { 0.22, 0.74, 0.97 },
    emerald = { 0.20, 0.83, 0.60 },
    amber   = { 0.96, 0.62, 0.04 },
    crimson = { 0.96, 0.36, 0.36 },
    text    = { 0.89, 0.91, 0.94 },
    muted   = { 0.58, 0.64, 0.72 },
}

-- Classic / WoW: Forever Mining Ore -> Smelted Bar pairs (1:1 unless specified)
local ORE_TO_BAR = {
    [2770]  = { barID = 2840,  barName = "Copper Bar",     oreQty = 1, barQty = 1 },
    [2771]  = { barID = 3576,  barName = "Tin Bar",        oreQty = 1, barQty = 1 },
    [2775]  = { barID = 2842,  barName = "Silver Bar",     oreQty = 1, barQty = 1 },
    [2772]  = { barID = 3575,  barName = "Iron Bar",       oreQty = 1, barQty = 1 },
    [2776]  = { barID = 3577,  barName = "Gold Bar",       oreQty = 1, barQty = 1 },
    [3858]  = { barID = 3860,  barName = "Mithril Bar",    oreQty = 1, barQty = 1 },
    [7911]  = { barID = 6037,  barName = "Truesilver Bar", oreQty = 1, barQty = 1 },
    [10620] = { barID = 12359, barName = "Thorium Bar",    oreQty = 1, barQty = 1 },
}

local BAR_TO_ORE = {}
for oreID, info in pairs(ORE_TO_BAR) do
    BAR_TO_ORE[info.barID] = { oreID = oreID, barName = info.barName, oreQty = info.oreQty, barQty = info.barQty }
end

-- Classic / WoW: Forever multi-ingredient alloys (Bronze & Steel)
local ITEM_COPPER_ORE = 2770
local ITEM_COPPER_BAR = 2840
local ITEM_TIN_ORE    = 2771
local ITEM_TIN_BAR    = 3576
local ITEM_BRONZE_BAR = 2841
local ITEM_IRON_ORE   = 2772
local ITEM_IRON_BAR   = 3575
local ITEM_COAL       = 3857
local ITEM_STEEL_BAR  = 3859
local COAL_VENDOR_COPPER = 500 -- 5s at Blacksmithing/Mining vendor

local function cheapestInput(idA, idB)
    local pA = idA and AM.Core.GetBestKnownPrice(idA) or nil
    local pB = idB and AM.Core.GetBestKnownPrice(idB) or nil
    if pA and pA > 0 and pB and pB > 0 then
        return math.min(pA, pB)
    elseif pA and pA > 0 then
        return pA
    elseif pB and pB > 0 then
        return pB
    end
    return nil
end

-- Compare alloying into Bronze Bar (1 Copper + 1 Tin -> 2 Bronze) or Steel Bar (1 Iron + 1 Coal -> 1 Steel)
function CraftProfit.GetAlloyComparison(itemID)
    if not AM.Core or not itemID then return nil end

    -- Bronze family: Copper Ore/Bar, Tin Ore/Bar, or Bronze Bar
    if itemID == ITEM_COPPER_ORE or itemID == ITEM_COPPER_BAR
        or itemID == ITEM_TIN_ORE or itemID == ITEM_TIN_BAR
        or itemID == ITEM_BRONZE_BAR then
        local bronzeMin = AM.Core.GetBestKnownPrice(ITEM_BRONZE_BAR)
        if not bronzeMin or bronzeMin <= 0 then return nil end

        local copperP = (itemID == ITEM_COPPER_ORE) and AM.Core.GetBestKnownPrice(ITEM_COPPER_ORE)
            or (itemID == ITEM_COPPER_BAR and AM.Core.GetBestKnownPrice(ITEM_COPPER_BAR))
            or cheapestInput(ITEM_COPPER_ORE, ITEM_COPPER_BAR)
        local tinP = (itemID == ITEM_TIN_ORE) and AM.Core.GetBestKnownPrice(ITEM_TIN_ORE)
            or (itemID == ITEM_TIN_BAR and AM.Core.GetBestKnownPrice(ITEM_TIN_BAR))
            or cheapestInput(ITEM_TIN_ORE, ITEM_TIN_BAR)
        if not copperP or not tinP or copperP <= 0 or tinP <= 0 then return nil end

        local bronzeNet2 = math.floor((bronzeMin * 2) * 0.95)
        if itemID == ITEM_BRONZE_BAR then
            local buyCost = copperP + tinP
            local diff = bronzeNet2 - buyCost
            local pct = buyCost > 0 and ((diff / buyCost) * 100) or 0
            return {
                label = "  Vs. Copper+Tin (x2):",
                diff = diff,
                pct = pct,
                shouldAlloy = (diff > 0),
                tag = (diff > 0) and "ALLOY" or "BUY BAR",
            }
        else
            local sellPairNet = math.floor((copperP + tinP) * 0.95)
            local diff = bronzeNet2 - sellPairNet
            local pct = sellPairNet > 0 and ((diff / sellPairNet) * 100) or 0
            return {
                label = "  Alloy -> 2x Bronze:",
                diff = diff,
                pct = pct,
                shouldAlloy = (diff > 0),
                tag = (diff > 0) and "ALLOY" or "SKIP",
            }
        end
    end

    -- Steel family: Iron Ore/Bar or Steel Bar (Coal capped at 5s vendor price)
    if itemID == ITEM_IRON_ORE or itemID == ITEM_IRON_BAR or itemID == ITEM_STEEL_BAR then
        local steelMin = AM.Core.GetBestKnownPrice(ITEM_STEEL_BAR)
        if not steelMin or steelMin <= 0 then return nil end

        local ironP = (itemID == ITEM_IRON_ORE) and AM.Core.GetBestKnownPrice(ITEM_IRON_ORE)
            or (itemID == ITEM_IRON_BAR and AM.Core.GetBestKnownPrice(ITEM_IRON_BAR))
            or cheapestInput(ITEM_IRON_ORE, ITEM_IRON_BAR)
        if not ironP or ironP <= 0 then return nil end

        local ahCoal = AM.Core.GetBestKnownPrice(ITEM_COAL)
        local coalCost = (ahCoal and ahCoal > 0 and ahCoal < COAL_VENDOR_COPPER) and ahCoal or COAL_VENDOR_COPPER
        local steelNet = math.floor(steelMin * 0.95)

        if itemID == ITEM_STEEL_BAR then
            local buyCost = ironP + coalCost
            local diff = steelNet - buyCost
            local pct = buyCost > 0 and ((diff / buyCost) * 100) or 0
            return {
                label = "  Vs. Iron + Coal (5s):",
                diff = diff,
                pct = pct,
                shouldAlloy = (diff > 0),
                tag = (diff > 0) and "ALLOY" or "BUY BAR",
            }
        else
            -- Opportunity cost if you already hold the Iron: selling Iron nets 95%, plus 5s cash for Coal
            local oppCost = math.floor(ironP * 0.95) + coalCost
            local diff = steelNet - oppCost
            local pct = oppCost > 0 and ((diff / oppCost) * 100) or 0
            return {
                label = "  Alloy -> Steel (+5s):",
                diff = diff,
                pct = pct,
                shouldAlloy = (diff > 0),
                tag = (diff > 0) and "ALLOY" or "SKIP",
            }
        end
    end

    return nil
end

-- Compare selling raw ore vs smelting into a bar (both after 5% AH cut)
function CraftProfit.GetSmeltComparison(itemID)
    if not AM.Core or not itemID then return nil end

    local oreInfo = ORE_TO_BAR[itemID]
    if oreInfo then
        local oreMin = AM.Core.GetBestKnownPrice(itemID)
        local barMin = AM.Core.GetBestKnownPrice(oreInfo.barID)
        if not oreMin or not barMin or oreMin <= 0 or barMin <= 0 then return nil end
        local rawNet = math.floor((oreMin * oreInfo.oreQty) * 0.95)
        local barNet = math.floor((barMin * oreInfo.barQty) * 0.95)
        local diff = barNet - rawNet
        local pct = rawNet > 0 and ((diff / rawNet) * 100) or 0
        return {
            mode = "ORE",
            targetName = oreInfo.barName,
            rawPrice = oreMin,
            barPrice = barMin,
            diff = diff,
            pct = pct,
            shouldSmelt = (diff > 0),
        }
    end

    local barInfo = BAR_TO_ORE[itemID]
    if barInfo then
        local oreMin = AM.Core.GetBestKnownPrice(barInfo.oreID)
        local barMin = AM.Core.GetBestKnownPrice(itemID)
        if not oreMin or not barMin or oreMin <= 0 or barMin <= 0 then return nil end
        local rawCost = oreMin * barInfo.oreQty
        local barNet = math.floor((barMin * barInfo.barQty) * 0.95)
        local diff = barNet - rawCost
        local pct = rawCost > 0 and ((diff / rawCost) * 100) or 0
        return {
            mode = "BAR",
            targetName = "Raw Ore",
            rawPrice = oreMin,
            barPrice = barMin,
            diff = diff,
            pct = pct,
            shouldSmelt = (diff > 0),
        }
    end

    return nil
end

-- Common Classic vendor-sold crafting reagents (exact copper buy price so overpriced AH listings don't skew mat cost)
local VENDOR_REAGENTS = {
    [3857]  = 500,   -- Coal (5s)
    [2880]  = 100,   -- Weak Flux (1s)
    [3466]  = 2000,  -- Strong Flux (20s)
    [18567] = 15000, -- Elemental Flux (1g 50s)
    [3371]  = 5,     -- Empty Vial (5c)
    [3372]  = 40,    -- Leaded Vial (40c)
    [8925]  = 250,   -- Crystal Vial (2s 50c)
    [2320]  = 10,    -- Coarse Thread (10c)
    [2321]  = 100,   -- Fine Thread (1s)
    [4291]  = 500,   -- Silken Thread (5s)
    [8343]  = 2000,  -- Heavy Silken Thread (20s)
    [14341] = 5000,  -- Rune Thread (50s)
    [2324]  = 25,    -- Bleach (25c)
    [2604]  = 50,    -- Red Dye (50c)
    [2605]  = 100,   -- Green Dye (1s)
    [4340]  = 350,   -- Gray Dye (3s 50c)
    [4341]  = 500,   -- Yellow Dye (5s)
    [4342]  = 1000,  -- Purple Dye (10s)
    [6260]  = 50,    -- Blue Dye (50c)
    [6261]  = 1000,  -- Orange Dye (10s)
    [10290] = 2500,  -- Pink Dye (25s)
    [4289]  = 50,    -- Salt (50c)
    [2678]  = 10,    -- Mild Spices (10c)
    [2692]  = 40,    -- Hot Spices (40c)
    [3713]  = 160,   -- Soothing Spices (1s 60c)
    [159]   = 5,     -- Refreshing Spring Water (5c)
    [1179]  = 25,    -- Ice Cold Milk (25c)
    [4470]  = 38,    -- Simple Wood (38c)
    [11291] = 4500,  -- Star Wood (45s)
    [10647] = 2000,  -- Engineer's Ink (20s)
    [10648] = 10,    -- Blank Parchment (10c)
}

local function getReagentUnitPrice(itemID)
    if not itemID or itemID <= 0 then return nil, false end
    local vPrice = VENDOR_REAGENTS[itemID]
    local ahP = AM.Core and AM.Core.GetBestKnownPrice and AM.Core.GetBestKnownPrice(itemID) or nil
    if vPrice and vPrice > 0 then
        if ahP and ahP > 0 and ahP < vPrice then
            return ahP, false
        end
        return vPrice, true
    end
    if ahP and ahP > 0 then
        return ahP, false
    end
    local _, _, _, _, _, _, _, _, _, _, sellPrice = AM.Core.GetItemInfo(itemID)
    if sellPrice and sellPrice > 0 then
        return sellPrice * 4, true
    end
    return nil, false
end

local function parseItemIDFromLink(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end

-- Modern C_TradeSkillUI: is the open profession Enchanting? (skill line 333, Enum.Profession, or name fallback)
local ENCHANTING_SKILL_LINE = 333
local function isEnchantingProfession(profName)
    if C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo then
        local okP, pInfo = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
        if okP and type(pInfo) == "table" then
            if pInfo.professionID == ENCHANTING_SKILL_LINE or pInfo.parentProfessionID == ENCHANTING_SKILL_LINE then
                return true
            end
            if Enum and Enum.Profession and Enum.Profession.Enchanting ~= nil
                and pInfo.profession == Enum.Profession.Enchanting then
                return true
            end
        end
    end
    if type(profName) == "string" and profName ~= "" and not (issecretvalue and issecretvalue(profName)) then
        return profName:lower():find("enchant", 1, true) ~= nil
    end
    return false
end

-- enchantHint: true only when the caller confirmed the recipe is an enchant (classic "enchant:" link
-- or modern Enchanting profession). Without it, a failed output-item lookup returns nil as before.
local function evaluateReagentList(recipeKey, name, outItemID, outQty, reagentSpec, profName, isClassicIdx, enchantHint)
    local noOutput = (not outItemID or outItemID <= 0)
    if noOutput and (not enchantHint or not reagentSpec or #reagentSpec == 0) then return nil end
    local isEnchant = noOutput
    outQty = math.max(1, tonumber(outQty) or 1)

    local outAH = (not isEnchant) and (AM.Core and AM.Core.GetBestKnownPrice and AM.Core.GetBestKnownPrice(outItemID)) or nil
    local outName, outIcon, outSell = nil, nil, nil
    if not isEnchant then
        local _
        outName, _, _, _, _, _, _, _, _, outIcon, outSell = AM.Core.GetItemInfo(outItemID)
    end
    local matCost = 0
    local missingMats = 0
    local reagents = {}
    local craftableAlts = nil
    local topDeMatID, topDeMatName, topDeMatScore = nil, nil, -1
    local deMatNames = AM.Stats and AM.Stats.DE_MAT_NAMES or nil

    for _, rs in ipairs(reagentSpec or {}) do
        local rID = rs.id
        local rQty = math.max(1, tonumber(rs.qty) or 1)
        if rID and rID > 0 then
            local p, isVend = getReagentUnitPrice(rID)
            local rName = AM.Core.GetItemInfo(rID) or rs.name or ("Item #" .. tostring(rID))
            local owned = (AM.Ledger and AM.Ledger.GetOwnedSummary) and AM.Ledger.GetOwnedSummary(rID) or nil
            -- Only count bags + bank stock as craftable (exclude units already posted on the AH)
            local ownCnt = owned and math.max(0, (owned.total or 0) - (owned.ahTotal or 0)) or 0
            local canMake = math.floor(ownCnt / rQty)
            if craftableAlts == nil or canMake < craftableAlts then
                craftableAlts = canMake
            end
            local lineCost = (p and p > 0) and (p * rQty) or nil
            if lineCost then
                matCost = matCost + lineCost
            else
                missingMats = missingMats + 1
            end
            if deMatNames and deMatNames[rID] then
                local needBonus = (ownCnt < rQty) and 100000000 or 0
                local score = needBonus + (lineCost or 0)
                if score > topDeMatScore then
                    topDeMatScore = score
                    topDeMatID = rID
                    topDeMatName = deMatNames[rID]
                end
            end
            table.insert(reagents, {
                id = rID,
                name = rName,
                qty = rQty,
                unitPrice = p,
                totalCost = lineCost,
                isVendor = isVend,
                owned = ownCnt,
            })
        end
    end

    local outNet = (outAH and outAH > 0) and math.floor((outAH * outQty) * 0.95) or nil
    local vendorNet = (outSell and outSell > 0) and math.floor(outSell * outQty) or nil
    local bestRev = outNet
    local revSource = "AH"
    if vendorNet and (not bestRev or vendorNet > bestRev) then
        bestRev = vendorNet
        revSource = "NPC"
    end

    local profit = (bestRev and matCost > 0 and missingMats == 0) and (bestRev - matCost) or nil
    local roiPct = (profit and matCost > 0) and ((profit / matCost) * 100) or nil

    return {
        recipeID = (not isClassicIdx) and recipeKey or nil,
        classicIndex = isClassicIdx and recipeKey or nil,
        name = name or outName or "Recipe",
        prof = profName or "",
        isEnchant = isEnchant,
        outItemID = (not isEnchant) and outItemID or nil,
        outIcon = (not isEnchant) and (outIcon or (AM.Core and AM.Core.GetItemIcon and AM.Core.GetItemIcon(outItemID))) or 136244,
        outQty = outQty,
        matCost = matCost,
        outAH = outAH,
        outNet = outNet,
        vendorNet = vendorNet,
        bestRev = bestRev,
        revSource = revSource,
        profit = profit,
        roiPct = roiPct,
        missingMats = missingMats,
        reagents = reagents,
        craftableAlts = craftableAlts or 0,
        topDeMatID = topDeMatID,
        topDeMatName = topDeMatName,
    }
end

-- Evaluate any modern C_TradeSkillUI recipe using live AH + vendor prices (including Enchanting)
function CraftProfit.EvaluateRecipe(recipeID, profName)
    if not recipeID or not C_TradeSkillUI or not C_TradeSkillUI.GetRecipeSchematic then return nil end
    local okS, schem = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not okS or type(schem) ~= "table" then return nil end

    local outItemID = (schem.outputItemID and schem.outputItemID > 0) and schem.outputItemID or nil
    local outQty = math.max(1, ((schem.quantityMin or 1) + (schem.quantityMax or schem.quantityMin or 1)) * 0.5)

    local reagentSpec = {}
    if type(schem.reagentSlotSchematics) == "table" then
        for _, slot in ipairs(schem.reagentSlotSchematics) do
            if slot.required ~= false and type(slot.reagents) == "table" and slot.reagents[1] then
                local rID = slot.reagents[1].itemID
                local rQty = slot.quantityRequired or 1
                if rID and rID > 0 then
                    table.insert(reagentSpec, { id = rID, qty = rQty })
                end
            end
        end
    end
    if not outItemID and #reagentSpec == 0 then return nil end
    local enchantHint = false
    if not outItemID then
        enchantHint = isEnchantingProfession(profName)
    end
    return evaluateReagentList(recipeID, schem.name, outItemID, outQty, reagentSpec, profName, false, enchantHint)
end

-- Evaluate Classic TradeSkillFrame index (Alchemy, BS, Cooking, Enchanting, Eng, LW, Tailoring, Smelting)
function CraftProfit.EvaluateClassicTradeSkill(idx, profName)
    if not idx or idx <= 0 or not GetTradeSkillInfo then return nil end
    local okI, skillName, skillType = pcall(GetTradeSkillInfo, idx)
    if not okI or not skillName or skillType == "header" or skillType == "subheader" then return nil end
    local okL, outLink = false, nil
    if GetTradeSkillItemLink then
        okL, outLink = pcall(GetTradeSkillItemLink, idx)
    end
    local outItemID = okL and parseItemIDFromLink(outLink) or nil
    local enchantHint = okL and type(outLink) == "string" and outLink:find("enchant:", 1, true) ~= nil or false

    local minMade, maxMade = 1, 1
    if GetTradeSkillNumMade then
        local okM, mn, mx = pcall(GetTradeSkillNumMade, idx)
        if okM and tonumber(mn) then
            minMade = math.max(1, tonumber(mn))
            maxMade = math.max(minMade, tonumber(mx) or minMade)
        end
    end
    local outQty = (minMade + maxMade) * 0.5

    local reagentSpec = {}
    local numR = (GetTradeSkillNumReagents and select(2, pcall(GetTradeSkillNumReagents, idx))) or 0
    for r = 1, numR do
        local okRL, rLink = pcall(GetTradeSkillReagentItemLink, idx, r)
        local rID = okRL and parseItemIDFromLink(rLink) or nil
        local okRI, rName, _, rCount = pcall(GetTradeSkillReagentInfo, idx, r)
        if rID and rID > 0 then
            table.insert(reagentSpec, { id = rID, name = okRI and rName or nil, qty = (okRI and tonumber(rCount)) or 1 })
        end
    end
    if not outItemID and #reagentSpec == 0 then return nil end
    return evaluateReagentList(idx, skillName, outItemID, outQty, reagentSpec, profName, true, enchantHint)
end

-- Persist known recipes into AM.region.knownCrafts so Tooltips can show live Craft Profit anywhere
local function cacheEvaluatedRecipe(ev, crafterName)
    if not ev or not ev.outItemID or not AM.region then return end
    if type(AM.region.knownCrafts) ~= "table" then AM.region.knownCrafts = {} end
    if not ev.reagents or #ev.reagents == 0 then return end
    local rSave = {}
    for _, rg in ipairs(ev.reagents) do
        table.insert(rSave, { id = rg.id, qty = rg.qty })
    end
    AM.region.knownCrafts[ev.outItemID] = {
        name = ev.name,
        prof = ev.prof or "",
        crafter = crafterName or (AM.Ledger and AM.Ledger.GetCharKey and AM.Ledger.GetCharKey()) or "",
        outQty = ev.outQty or 1,
        reagents = rSave,
        t = time(),
    }
end

-- Live craft profit lookup for any itemID from any character's scanned profession book
function CraftProfit.GetKnownCraftSummary(itemID)
    if not itemID or not AM.region or type(AM.region.knownCrafts) ~= "table" then return nil end
    local rec = AM.region.knownCrafts[itemID]
    if type(rec) ~= "table" or type(rec.reagents) ~= "table" or #rec.reagents == 0 then return nil end
    local ev = evaluateReagentList(nil, rec.name, itemID, rec.outQty or 1, rec.reagents, rec.prof, false)
    if not ev or ev.profit == nil then return nil end
    ev.crafter = rec.crafter or ""
    return ev
end

-- =========================================================================
-- 3.0-D CROSS-ALT ARBITRAGE ENGINE: 3:1 ESSENCE + SMELTS + ALL-ALT CRAFTS
-- Plus Make-vs-Buy Shopping List (owned cross-alt stock vs AH buy shortfall)
-- =========================================================================
local ESSENCE_PAIRS = {
    { lesser = 10938, greater = 10939, label = "Magic Essence" },
    { lesser = 10998, greater = 11082, label = "Astral Essence" },
    { lesser = 11134, greater = 11135, label = "Mystic Essence" },
    { lesser = 11174, greater = 11175, label = "Nether Essence" },
    { lesser = 16202, greater = 16203, label = "Eternal Essence" },
}

local function buildShoppingBreakdown(reagents)
    local list = {}
    local buyOutlay = 0
    local missingAny = false
    local firstBuyID, firstBuyName = nil, nil
    for _, rg in ipairs(reagents or {}) do
        local need = math.max(1, tonumber(rg.qty) or 1)
        local own = math.max(0, tonumber(rg.owned) or 0)
        local toBuy = math.max(0, need - own)
        local uPrice = tonumber(rg.unitPrice) or 0
        local bCost = toBuy * uPrice
        buyOutlay = buyOutlay + bCost
        if toBuy > 0 then
            missingAny = true
            if not firstBuyID and not rg.isVendor then
                firstBuyID = rg.id
                firstBuyName = rg.name
            end
        end
        -- Make-vs-Buy check: if reagent is a smelted bar whose raw ore is cheaper than buying the bar
        local makeHint = nil
        local bInfo = BAR_TO_ORE[rg.id]
        if bInfo and uPrice > 0 then
            local oreP = AM.Core and AM.Core.GetBestKnownPrice and AM.Core.GetBestKnownPrice(bInfo.oreID) or nil
            if oreP and oreP > 0 and oreP < uPrice then
                local oreName = AM.Core.GetItemInfo(bInfo.oreID) or "Raw Ore"
                makeHint = { oreID = bInfo.oreID, oreName = oreName, savePerUnit = uPrice - oreP }
            end
        end
        table.insert(list, {
            id = rg.id,
            name = rg.name,
            need = need,
            own = own,
            toBuy = toBuy,
            unitPrice = uPrice,
            buyCost = bCost,
            isVendor = rg.isVendor and true or false,
            makeHint = makeHint,
        })
    end
    return list, buyOutlay, missingAny, firstBuyID, firstBuyName
end

-- Instant 3:1 Enchanting Essence split & combine arbitrage (zero cooldown, zero profession needed!)
function CraftProfit.GetEssenceArbitrage(minProfit, minRoiPct)
    local out = {}
    if not AM.Core or not AM.Core.GetBestKnownPrice then return out end
    minProfit = minProfit or 100
    minRoiPct = minRoiPct or 5

    for _, pair in ipairs(ESSENCE_PAIRS) do
        local lP = AM.Core.GetBestKnownPrice(pair.lesser)
        local gP = AM.Core.GetBestKnownPrice(pair.greater)
        if lP and lP > 0 and gP and gP > 0 then
            local lName = AM.Core.GetItemInfo(pair.lesser) or ("Lesser " .. pair.label)
            local gName = AM.Core.GetItemInfo(pair.greater) or ("Greater " .. pair.label)

            -- Direction 1: Combine 3 Lesser -> 1 Greater
            local combCost = lP * 3
            local combNet = math.floor(gP * 0.95)
            local combProfit = combNet - combCost
            local combRoi = (combCost > 0) and ((combProfit / combCost) * 100) or 0
            if combProfit >= minProfit and combRoi >= minRoiPct then
                local ownL = (AM.Ledger and AM.Ledger.GetOwnedSummary) and AM.Ledger.GetOwnedSummary(pair.lesser) or nil
                local availL = ownL and math.max(0, (ownL.total or 0) - (ownL.ahTotal or 0)) or 0
                local rgs = { { id = pair.lesser, name = lName, qty = 3, unitPrice = lP, totalCost = combCost, isVendor = false, owned = availL } }
                local shop, buyOut, miss, firstID, firstNm = buildShoppingBreakdown(rgs)
                table.insert(out, {
                    kind = "ESSENCE",
                    actionTag = "3:1 COMBINE",
                    name = "Combine -> " .. gName,
                    outItemID = pair.greater,
                    outIcon = AM.Core.GetItemIcon(pair.greater),
                    outQty = 1,
                    crafter = "Any Char",
                    prof = "Essence 3:1",
                    matCost = combCost,
                    outAH = gP,
                    outNet = combNet,
                    profit = combProfit,
                    roiPct = combRoi,
                    craftableAlts = math.floor(availL / 3),
                    reagents = rgs,
                    shoppingList = shop,
                    buyOutlay = buyOut,
                    needsBuy = miss,
                    firstBuyID = firstID or pair.lesser,
                    firstBuyName = firstNm or lName,
                })
            end

            -- Direction 2: Split 1 Greater -> 3 Lesser
            local splitCost = gP
            local splitNet = math.floor((lP * 3) * 0.95)
            local splitProfit = splitNet - splitCost
            local splitRoi = (splitCost > 0) and ((splitProfit / splitCost) * 100) or 0
            if splitProfit >= minProfit and splitRoi >= minRoiPct then
                local ownG = (AM.Ledger and AM.Ledger.GetOwnedSummary) and AM.Ledger.GetOwnedSummary(pair.greater) or nil
                local availG = ownG and math.max(0, (ownG.total or 0) - (ownG.ahTotal or 0)) or 0
                local rgs = { { id = pair.greater, name = gName, qty = 1, unitPrice = gP, totalCost = splitCost, isVendor = false, owned = availG } }
                local shop, buyOut, miss, firstID, firstNm = buildShoppingBreakdown(rgs)
                table.insert(out, {
                    kind = "ESSENCE",
                    actionTag = "1:3 SPLIT",
                    name = "Split -> 3x " .. lName,
                    outItemID = pair.lesser,
                    outIcon = AM.Core.GetItemIcon(pair.lesser),
                    outQty = 3,
                    crafter = "Any Char",
                    prof = "Essence 3:1",
                    matCost = splitCost,
                    outAH = lP,
                    outNet = splitNet,
                    profit = splitProfit,
                    roiPct = splitRoi,
                    craftableAlts = availG,
                    reagents = rgs,
                    shoppingList = shop,
                    buyOutlay = buyOut,
                    needsBuy = miss,
                    firstBuyID = firstID or pair.greater,
                    firstBuyName = firstNm or gName,
                })
            end
        end
    end

    table.sort(out, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return (a.roiPct or 0) > (b.roiPct or 0)
    end)
    return out
end

-- Unified Account-Wide Craft, Smelt & 3:1 Essence Arbitrage Scanner
function CraftProfit.GetAccountArbitrage(opts)
    opts = opts or {}
    local minProfit = opts.minProfit or 100 -- 1s default
    local minRoiPct = opts.minRoiPct or 5
    local out = {}
    local seen = {}

    -- 1) 3:1 Enchanting Essence split/combine plays
    for _, op in ipairs(CraftProfit.GetEssenceArbitrage(minProfit, minRoiPct)) do
        local sk = op.actionTag .. ":" .. tostring(op.outItemID)
        seen[sk] = true
        table.insert(out, op)
    end

    -- 2) Built-in Mining Smelts (1:1 ores + Bronze + Steel alloys)
    local builtInSmelts = {}
    for oreID, info in pairs(ORE_TO_BAR) do
        table.insert(builtInSmelts, {
            outID = info.barID,
            name = "Smelt " .. info.barName,
            outQty = info.barQty or 1,
            reagents = { { id = oreID, qty = info.oreQty or 1 } },
        })
    end
    table.insert(builtInSmelts, {
        outID = ITEM_BRONZE_BAR,
        name = "Smelt Bronze Bar",
        outQty = 2,
        reagents = { { id = ITEM_COPPER_BAR, qty = 1 }, { id = ITEM_TIN_BAR, qty = 1 } },
    })
    table.insert(builtInSmelts, {
        outID = ITEM_STEEL_BAR,
        name = "Smelt Steel Bar",
        outQty = 1,
        reagents = { { id = ITEM_IRON_BAR, qty = 1 }, { id = ITEM_COAL, qty = 1 } },
    })

    for _, sm in ipairs(builtInSmelts) do
        local ev = evaluateReagentList(nil, sm.name, sm.outID, sm.outQty, sm.reagents, "Smelting", false, false)
        if ev and ev.profit and ev.profit >= minProfit and (ev.roiPct or 0) >= minRoiPct then
            local sk = "SMELT:" .. tostring(sm.outID)
            if not seen[sk] then
                seen[sk] = true
                local shop, buyOut, miss, firstID, firstNm = buildShoppingBreakdown(ev.reagents)
                ev.kind = "SMELT"
                ev.actionTag = "SMELT"
                ev.crafter = "Miner"
                ev.shoppingList = shop
                ev.buyOutlay = buyOut
                ev.needsBuy = miss
                ev.firstBuyID = firstID or (ev.reagents[1] and ev.reagents[1].id)
                ev.firstBuyName = firstNm or (ev.reagents[1] and ev.reagents[1].name)
                table.insert(out, ev)
            end
        end
    end

    -- 3) All learned recipes scanned across ALL characters (AM.region.knownCrafts)
    if AM.region and type(AM.region.knownCrafts) == "table" then
        for outItemID, rec in pairs(AM.region.knownCrafts) do
            if type(outItemID) == "number" and type(rec) == "table" and type(rec.reagents) == "table" and #rec.reagents > 0 then
                local skSmelt = "SMELT:" .. tostring(outItemID)
                if not seen[skSmelt] then
                    local ev = evaluateReagentList(nil, rec.name, outItemID, rec.outQty or 1, rec.reagents, rec.prof, false, false)
                    if ev and ev.profit and ev.profit >= minProfit and (ev.roiPct or 0) >= minRoiPct then
                        local shop, buyOut, miss, firstID, firstNm = buildShoppingBreakdown(ev.reagents)
                        ev.kind = "CRAFT"
                        ev.actionTag = (rec.prof and rec.prof ~= "") and rec.prof:upper():sub(1, 7) or "CRAFT"
                        ev.crafter = (rec.crafter and rec.crafter ~= "") and rec.crafter or "Alt"
                        ev.shoppingList = shop
                        ev.buyOutlay = buyOut
                        ev.needsBuy = miss
                        ev.firstBuyID = firstID or (ev.reagents[1] and ev.reagents[1].id)
                        ev.firstBuyName = firstNm or (ev.reagents[1] and ev.reagents[1].name)
                        table.insert(out, ev)
                    end
                end
            end
        end
    end

    table.sort(out, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return (a.roiPct or 0) > (b.roiPct or 0)
    end)

    if #out > 60 then
        local trimmed = {}
        for i = 1, 60 do trimmed[i] = out[i] end
        return trimmed
    end
    return out
end

-- Scan all recipes in the currently open Profession window & return ranked profit list
function CraftProfit.ScanOpenProfession()
    local results = {}
    local profName = ""
    local crafter = (AM.Ledger and AM.Ledger.GetCharKey and AM.Ledger.GetCharKey()) or ""

    if C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs and C_TradeSkillUI.GetRecipeSchematic then
        if C_TradeSkillUI.GetBaseProfessionInfo then
            local okP, pInfo = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
            if okP and type(pInfo) == "table" and pInfo.professionName then
                profName = pInfo.professionName
            end
        end
        local okAll, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
        if okAll and type(ids) == "table" and #ids > 0 then
            for _, rid in ipairs(ids) do
                local okInfo, rInfo = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
                if okInfo and type(rInfo) == "table" and rInfo.learned then
                    local ev = CraftProfit.EvaluateRecipe(rid, profName)
                    if ev then
                        cacheEvaluatedRecipe(ev, crafter)
                        if ev.matCost > 0 and (ev.outNet or ev.vendorNet) then
                            table.insert(results, ev)
                        end
                    end
                end
            end
        end
    end

    if #results == 0 and GetNumTradeSkills and GetTradeSkillInfo then
        if GetTradeSkillLine then
            local okL, ln = pcall(GetTradeSkillLine)
            if okL and type(ln) == "string" then profName = ln end
        end
        local okN, total = pcall(GetNumTradeSkills)
        if okN and type(total) == "number" and total > 0 then
            for idx = 1, total do
                local ev = CraftProfit.EvaluateClassicTradeSkill(idx, profName)
                if ev then
                    cacheEvaluatedRecipe(ev, crafter)
                    if ev.matCost > 0 and (ev.outNet or ev.vendorNet) then
                        table.insert(results, ev)
                    end
                end
            end
        end
    end

    table.sort(results, function(a, b)
        local pa = a.profit or -1e12
        local pb = b.profit or -1e12
        if pa ~= pb then return pa > pb end
        return (a.name or "") < (b.name or "")
    end)
    return results, profName
end

-- =========================================================================
-- PROFESSION WINDOW OVERLAY BAR + COLLAPSIBLE TOP CRAFTS DRAWER
-- =========================================================================
local profBar = nil
local topDrawer = nil
local topOnlyProfit = true
local lastProfResults = {}
local lastProfName = ""
local lastSelectedEval = nil

-- Breaker: Craft Profit Bar (AM.settings.showCraftProfit; nil/true = ON)
local function isCraftBarOn()
    return not (AM.settings and AM.settings.showCraftProfit == false)
end

local function hideCraftOverlay()
    if topDrawer then topDrawer:Hide() end
    if profBar then profBar:Hide() end
    lastSelectedEval = nil
end

local function styleBox(f, borderCol)
    if not f or not f.SetBackdrop then return end
    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 1,
    })
    local bc = borderCol or COLORS.cyan
    f:SetBackdropColor(COLORS.bg[1], COLORS.bg[2], COLORS.bg[3], COLORS.bg[4])
    f:SetBackdropBorderColor(bc[1], bc[2], bc[3], 0.9)
end

local function showEvalTooltip(owner, ev)
    if not ev then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    local title = tostring(ev.name or "Recipe") .. ((ev.outQty and ev.outQty > 1) and (" (x" .. tostring(ev.outQty) .. ")") or "")
    GameTooltip:AddLine(title, 0.22, 0.74, 0.97)
    if ev.matCost and ev.matCost > 0 then
        GameTooltip:AddDoubleLine("Total Mat Cost:", AM.Core.FormatGold(ev.matCost), 0.75, 0.82, 0.90, 0.96, 0.62, 0.04)
    end
    if ev.outNet then
        GameTooltip:AddDoubleLine("AH Net Sell (after 5%):", AM.Core.FormatGold(ev.outNet), 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
    end
    if ev.vendorNet and ev.vendorNet > 0 then
        GameTooltip:AddDoubleLine("NPC Vendor Value:", AM.Core.FormatGold(ev.vendorNet), 0.75, 0.82, 0.90, 0.75, 0.82, 0.90)
    end
    if ev.profit ~= nil then
        local pos = ev.profit >= 0
        GameTooltip:AddDoubleLine("Net Craft Profit:",
            string.format("%s%s (%+.0f%% ROI)", pos and "+" or "", AM.Core.FormatGold(ev.profit), ev.roiPct or 0),
            0.75, 0.82, 0.90, pos and 0.20 or 0.96, pos and 0.83 or 0.36, pos and 0.60 or 0.36)
    end
    if ev.craftableAlts and ev.craftableAlts > 0 then
        GameTooltip:AddDoubleLine("Craftable From Your Alts:", tostring(ev.craftableAlts) .. "x in bags/bank", 0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
    end
    if ev.reagents and #ev.reagents > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Reagents Breakdown:", 0.58, 0.64, 0.72)
        for _, rg in ipairs(ev.reagents) do
            local pStr = rg.totalCost and AM.Core.FormatGold(rg.totalCost, true) or "unscanned"
            local vTag = rg.isVendor and " (vendor)" or ""
            local oTag = (rg.owned and rg.owned > 0) and (" [own " .. AM.Core.FormatQty(rg.owned) .. "]") or ""
            GameTooltip:AddDoubleLine(
                string.format("  %dx %s", rg.qty, rg.name),
                pStr .. vTag .. oTag,
                0.85, 0.90, 0.95, rg.totalCost and 0.89 or 0.96, rg.totalCost and 0.91 or 0.62, rg.totalCost and 0.94 or 0.04)
        end
    end
    GameTooltip:Show()
end

local function refreshTopDrawer()
    if not topDrawer or not topDrawer:IsShown() then return end
    local list = {}
    local profCount = 0
    for _, ev in ipairs(lastProfResults) do
        if ev.profit and ev.profit > 0 then profCount = profCount + 1 end
        if (not topOnlyProfit) or (ev.profit and ev.profit > 0) then
            table.insert(list, ev)
        end
    end
    topDrawer._title:SetText(string.format("%s  |cff34d399(%d profitable)|r",
        (lastProfName ~= "" and lastProfName:upper() or "PROFESSION"), profCount))
    topDrawer._filterBtn._label:SetText(topOnlyProfit and "+PROFIT" or "ALL")

    for _, r in ipairs(topDrawer._rows) do r:Hide() end
    if #list == 0 then
        topDrawer._empty:SetText(topOnlyProfit
            and "No profitable crafts at current AH prices.\nClick +PROFIT -> ALL to view all priced recipes, or run FULL AH."
            or "No AH prices cached for this profession yet.\nRun FULL AH at the Auction House first.")
        topDrawer._empty:Show()
        topDrawer._content:SetHeight(1)
        return
    end
    topDrawer._empty:Hide()

    local shown = math.min(#list, 60)
    for i = 1, shown do
        local ev = list[i]
        local r = topDrawer._rows[i]
        if not r then
            r = CreateFrame("Button", nil, topDrawer._content, "BackdropTemplate")
            r:SetSize(258, 34)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(20, 20)
            r._ico:SetPoint("LEFT", 5, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("TOPLEFT", r._ico, "TOPRIGHT", 6, -1)
            r._name:SetPoint("RIGHT", r, "RIGHT", -76, 0)
            r._name:SetJustifyH("LEFT")
            r._name:SetWordWrap(false)
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._sub = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._sub:SetPoint("BOTTOMLEFT", r._ico, "BOTTOMRIGHT", 6, 1)
            r._sub:SetPoint("RIGHT", r, "RIGHT", -76, 0)
            r._sub:SetJustifyH("LEFT")
            r._sub:SetWordWrap(false)
            r._sub:SetFont(STANDARD_TEXT_FONT, 8, "")
            r._sub:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._val = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._val:SetPoint("RIGHT", -6, 0)
            r._val:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
            r:SetScript("OnEnter", function(self)
                if self._ev then showEvalTooltip(self, self._ev) end
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            r:SetScript("OnClick", function(self)
                local e = self._ev
                if not e then return end
                if e.recipeID and C_TradeSkillUI and C_TradeSkillUI.OpenRecipe then
                    pcall(C_TradeSkillUI.OpenRecipe, e.recipeID)
                elseif e.classicIndex and SelectTradeSkill then
                    pcall(SelectTradeSkill, e.classicIndex)
                    if TradeSkillFrame_SetSelection then pcall(TradeSkillFrame_SetSelection, e.classicIndex) end
                end
            end)
            topDrawer._rows[i] = r
        end
        local pos = (ev.profit or 0) > 0
        styleBox(r, pos and COLORS.emerald or COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 36)
        r._ev = ev
        r._ico:SetTexture(ev.outIcon or 134400)
        r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        r._name:SetText(ev.name)
        local ownTag = (ev.craftableAlts and ev.craftableAlts > 0) and (" · |cff38bdf8can make " .. ev.craftableAlts .. "|r") or ""
        local srcTag = (ev.revSource == "NPC") and " [NPC]" or ""
        r._sub:SetText(string.format("%s -> %s%s%s",
            AM.Core.FormatGold(ev.matCost, true), AM.Core.FormatGold(ev.bestRev or 0, true), srcTag, ownTag))
        local c = pos and COLORS.emerald or COLORS.crimson
        r._val:SetTextColor(c[1], c[2], c[3], 1)
        if ev.profit ~= nil then
            r._val:SetText(string.format("%s%s", pos and "+" or "", AM.Core.FormatGold(ev.profit, true)))
        else
            r._val:SetText("--")
        end
        r:Show()
    end
    topDrawer._content:SetHeight(math.max(1, shown * 36))
end

local function ensureTopDrawer(host)
    if not host then return nil end
    if not topDrawer then
        local d = CreateFrame("Frame", "AMCraftTopDrawer", host, "BackdropTemplate")
        d:SetSize(294, 380)
        d:SetPoint("TOPLEFT", host, "TOPRIGHT", 32, 0)
        d:SetFrameLevel(host:GetFrameLevel() + 25)
        styleBox(d, COLORS.cyan)

        local hdr = CreateFrame("Frame", nil, d, "BackdropTemplate")
        hdr:SetHeight(26)
        hdr:SetPoint("TOPLEFT", 1, -1)
        hdr:SetPoint("TOPRIGHT", -1, -1)
        styleBox(hdr, COLORS.border)

        local title = hdr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        title:SetPoint("LEFT", 8, 0)
        title:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
        title:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        d._title = title

        local filterBtn = CreateFrame("Button", nil, hdr, "BackdropTemplate")
        filterBtn:SetSize(54, 18)
        filterBtn:SetPoint("RIGHT", -24, 0)
        styleBox(filterBtn, COLORS.border)
        local fl = filterBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fl:SetPoint("CENTER")
        fl:SetFont(STANDARD_TEXT_FONT, 8, "")
        fl:SetText("+PROFIT")
        filterBtn._label = fl
        filterBtn:SetScript("OnClick", function()
            topOnlyProfit = not topOnlyProfit
            refreshTopDrawer()
        end)
        d._filterBtn = filterBtn

        local closeBtn = CreateFrame("Button", nil, hdr, "BackdropTemplate")
        closeBtn:SetSize(18, 18)
        closeBtn:SetPoint("RIGHT", -4, 0)
        styleBox(closeBtn, COLORS.border)
        local cl = closeBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cl:SetPoint("CENTER")
        cl:SetFont(STANDARD_TEXT_FONT, 9, "")
        cl:SetText("×")
        closeBtn:SetScript("OnClick", function() d:Hide() end)

        local sf = CreateFrame("ScrollFrame", nil, d, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 6, -6)
        sf:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", -24, 6)
        local content = CreateFrame("Frame", nil, sf)
        content:SetSize(258, 1)
        sf:SetScrollChild(content)
        d._content = content
        d._rows = {}

        local emptyLbl = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        emptyLbl:SetPoint("CENTER", sf, "CENTER", 0, 0)
        emptyLbl:SetWidth(240)
        emptyLbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        emptyLbl:Hide()
        d._empty = emptyLbl

        d:Hide()
        topDrawer = d
    else
        topDrawer:SetParent(host)
        topDrawer:ClearAllPoints()
        topDrawer:SetPoint("TOPLEFT", host, "TOPRIGHT", 32, 0)
        topDrawer:SetFrameLevel(host:GetFrameLevel() + 25)
    end
    return topDrawer
end

local function updateProfBarFromEval(ev)
    if not profBar then return end
    lastSelectedEval = ev
    if not ev then
        profBar._txt:SetText("|cff38bdf8AM Craft:|r |cff64748bSelect a recipe to see Mat Cost vs AH Net Profit (hover for breakdown)|r")
        profBar._res:SetText("")
        if profBar._deBtn then profBar._deBtn:Hide() end
        return
    end
    cacheEvaluatedRecipe(ev)

    if profBar._deBtn then
        if ev.topDeMatID then
            profBar._deBtn._matID = ev.topDeMatID
            profBar._deBtn._matName = ev.topDeMatName or "DE Mat"
            profBar._deBtn:Show()
            profBar._res:ClearAllPoints()
            profBar._res:SetPoint("RIGHT", profBar._deBtn, "LEFT", -6, 0)
        else
            profBar._deBtn._matID = nil
            profBar._deBtn:Hide()
            profBar._res:ClearAllPoints()
            profBar._res:SetPoint("RIGHT", profBar._topBtn, "LEFT", -8, 0)
        end
    end

    local matStr = ev.matCost > 0 and AM.Core.FormatGold(ev.matCost, true) or "--"
    local missStr = ev.missingMats > 0 and (" |cfff59e0b(?" .. ev.missingMats .. " mat)|r") or ""
    local altStr = (ev.craftableAlts and ev.craftableAlts > 0) and (" · |cff38bdf8own " .. ev.craftableAlts .. "x|r") or ""

    if ev.isEnchant then
        profBar._txt:SetText(string.format("|cffd946efAM Enchant:|r Mat Cost %s%s%s", matStr, altStr, missStr))
        profBar._res:SetTextColor(0.85, 0.27, 0.94, 1)
        -- Mat Cost is already shown on the left; only surface a call-to-action on the right
        profBar._res:SetText(ev.matCost > 0 and "" or "SCAN AH")
        return
    end

    local outStr = ev.bestRev and AM.Core.FormatGold(ev.bestRev, true) or "unscanned"
    local srcLbl = (ev.revSource == "NPC") and "NPC" or "AH Net"
    profBar._txt:SetText(string.format("|cff38bdf8AM Craft:|r Mats %s -> %s %s%s%s", matStr, srcLbl, outStr, altStr, missStr))

    if ev.profit ~= nil then
        local roiStr = ev.roiPct and string.format(" (%+.0f%%)", ev.roiPct) or ""
        if ev.profit > 0 then
            profBar._res:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            profBar._res:SetText("+" .. AM.Core.FormatGold(ev.profit, true) .. roiStr .. " CRAFT")
        else
            profBar._res:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            profBar._res:SetText(AM.Core.FormatGold(ev.profit, true) .. roiStr .. " LOSS")
        end
    else
        profBar._res:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        profBar._res:SetText("SCAN AH")
    end
end

local function updateProfBar(recipeID)
    if not recipeID then
        updateProfBarFromEval(nil)
        return
    end
    updateProfBarFromEval(CraftProfit.EvaluateRecipe(recipeID, lastProfName))
end

local function refreshProfScanCount()
    lastProfResults, lastProfName = CraftProfit.ScanOpenProfession()
    local profCnt = 0
    for _, ev in ipairs(lastProfResults) do
        if ev.profit and ev.profit > 0 then profCnt = profCnt + 1 end
    end
    if profBar and profBar._topBtn then
        profBar._topBtn._label:SetText("Top Crafts (" .. profCnt .. ")")
        if profCnt > 0 then
            styleBox(profBar._topBtn, COLORS.emerald)
            profBar._topBtn._label:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
        else
            styleBox(profBar._topBtn, COLORS.border)
            profBar._topBtn._label:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        end
    end
    if topDrawer and topDrawer:IsShown() then
        refreshTopDrawer()
    end
end

local function ensureProfBar()
    if not isCraftBarOn() then
        hideCraftOverlay()
        return
    end
    local host = (ProfessionsFrame and ProfessionsFrame:IsShown() and ProfessionsFrame)
        or (TradeSkillFrame and TradeSkillFrame:IsShown() and TradeSkillFrame)
        or ProfessionsFrame or TradeSkillFrame
    if not host then return end
    if not profBar then
        local bar = CreateFrame("Frame", "AMCraftProfitBar", host, "BackdropTemplate")
        bar:SetHeight(24)
        bar:SetPoint("BOTTOMLEFT", host, "TOPLEFT", 4, 2)
        bar:SetPoint("BOTTOMRIGHT", host, "TOPRIGHT", -4, 2)
        bar:SetFrameLevel(host:GetFrameLevel() + 25)
        bar:EnableMouse(true)
        styleBox(bar, COLORS.cyan)

        local topBtn = CreateFrame("Button", nil, bar, "BackdropTemplate")
        topBtn:SetSize(88, 18)
        topBtn:SetPoint("RIGHT", -4, 0)
        styleBox(topBtn, COLORS.border)
        local tbl = topBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        tbl:SetPoint("CENTER")
        tbl:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
        tbl:SetText("Top Crafts (0)")
        topBtn._label = tbl
        topBtn:SetScript("OnClick", function()
            local h = bar:GetParent()
            local d = ensureTopDrawer(h)
            if not d then return end
            if d:IsShown() then
                d:Hide()
            else
                refreshProfScanCount()
                d:Show()
                refreshTopDrawer()
            end
        end)
        topBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Top Profitable Crafts", 0.22, 0.74, 0.97)
            GameTooltip:AddLine("Opens a side drawer ranking every recipe you know in this profession by net AH profit (after 5% cut).", 0.85, 0.90, 0.95, true)
            GameTooltip:Show()
        end)
        topBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        bar._topBtn = topBtn

        local deBtn = CreateFrame("Button", nil, bar, "BackdropTemplate")
        deBtn:SetSize(64, 18)
        deBtn:SetPoint("RIGHT", topBtn, "LEFT", -4, 0)
        styleBox(deBtn, { 0.85, 0.27, 0.94, 1 })
        local dbl = deBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        dbl:SetPoint("CENTER")
        dbl:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
        dbl:SetTextColor(0.85, 0.27, 0.94, 1)
        dbl:SetText("Source DE")
        deBtn._label = dbl
        deBtn:SetScript("OnClick", function(self)
            if self._matID and AM.UI and AM.UI.OpenDeMat then
                AM.UI.OpenDeMat(self._matID)
            end
        end)
        deBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Source " .. tostring(self._matName or "Enchanting Mat") .. " via DE", 0.85, 0.27, 0.94)
            GameTooltip:AddLine("Opens AM MARKET -> DE SNIPE pre-filtered to find AH greens/blues that disenchant into this mat cheaper than buying it directly!", 0.85, 0.90, 0.95, true)
            GameTooltip:Show()
        end)
        deBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        deBtn:Hide()
        bar._deBtn = deBtn

        local res = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        res:SetPoint("RIGHT", topBtn, "LEFT", -8, 0)
        res:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        bar._res = res

        local txt = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        txt:SetPoint("LEFT", 8, 0)
        txt:SetPoint("RIGHT", res, "LEFT", -8, 0)
        txt:SetJustifyH("LEFT")
        txt:SetWordWrap(false)
        txt:SetFont(STANDARD_TEXT_FONT, 10, "")
        bar._txt = txt

        bar:SetScript("OnEnter", function(self)
            if lastSelectedEval then
                showEvalTooltip(self, lastSelectedEval)
            end
        end)
        bar:SetScript("OnLeave", function() GameTooltip:Hide() end)

        profBar = bar
    else
        profBar:SetParent(host)
        profBar:ClearAllPoints()
        profBar:SetPoint("BOTTOMLEFT", host, "TOPLEFT", 4, 2)
        profBar:SetPoint("BOTTOMRIGHT", host, "TOPRIGHT", -4, 2)
        profBar:SetFrameLevel(host:GetFrameLevel() + 25)
    end
    profBar:Show()

    if ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm and not profBar._hookedModern then
        profBar._hookedModern = true
        hooksecurefunc(ProfessionsFrame.CraftingPage.SchematicForm, "Init", function(_, recipeInfo)
            if not isCraftBarOn() then return end
            if recipeInfo and recipeInfo.recipeID then
                updateProfBar(recipeInfo.recipeID)
            end
        end)
    end
    if TradeSkillFrame_SetSelection and not profBar._hookedClassic then
        profBar._hookedClassic = true
        hooksecurefunc("TradeSkillFrame_SetSelection", function(idx)
            if not isCraftBarOn() then return end
            if idx then
                updateProfBarFromEval(CraftProfit.EvaluateClassicTradeSkill(idx, lastProfName))
            end
        end)
    end

    refreshProfScanCount()
    if GetTradeSkillSelectionIndex and TradeSkillFrame and TradeSkillFrame:IsShown() then
        local okIdx, sel = pcall(GetTradeSkillSelectionIndex)
        if okIdx and sel and sel > 0 then
            updateProfBarFromEval(CraftProfit.EvaluateClassicTradeSkill(sel, lastProfName))
        else
            updateProfBar(nil)
        end
    else
        updateProfBar(nil)
    end
end

-- Breaker Panel hook: hide immediately when OFF; rebuild on the open profession window when ON
function CraftProfit.ApplyBreaker()
    if not isCraftBarOn() then
        hideCraftOverlay()
        return
    end
    local open = (ProfessionsFrame and ProfessionsFrame:IsShown()) or (TradeSkillFrame and TradeSkillFrame:IsShown())
    if open then ensureProfBar() end
end

local cpFrame = CreateFrame("Frame")
cpFrame:RegisterEvent("ADDON_LOADED")
cpFrame:RegisterEvent("TRADE_SKILL_SHOW")
pcall(cpFrame.RegisterEvent, cpFrame, "TRADE_SKILL_DATA_SOURCE_CHANGED")
cpFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and (arg1 == "Blizzard_Professions" or arg1 == "Blizzard_TradeSkillUI") then
        C_Timer.After(0.2, ensureProfBar)
    elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
        C_Timer.After(0.15, ensureProfBar)
    end
end)
