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

-- Evaluate any selected TradeSkill / Profession recipe using live AH prices
function CraftProfit.EvaluateRecipe(recipeID)
    if not recipeID or not C_TradeSkillUI or not C_TradeSkillUI.GetRecipeSchematic then return nil end
    local okS, schem = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not okS or type(schem) ~= "table" then return nil end

    local outItemID = schem.outputItemID
    if not outItemID or outItemID <= 0 then return nil end
    local outQty = math.max(1, ((schem.quantityMin or 1) + (schem.quantityMax or schem.quantityMin or 1)) * 0.5)

    local outAH = AM.Core.GetBestKnownPrice(outItemID)
    local matCost = 0
    local missingMats = 0

    if type(schem.reagentSlotSchematics) == "table" then
        for _, slot in ipairs(schem.reagentSlotSchematics) do
            if slot.required ~= false and type(slot.reagents) == "table" and slot.reagents[1] then
                local rID = slot.reagents[1].itemID
                local rQty = slot.quantityRequired or 1
                if rID then
                    local p = AM.Core.GetBestKnownPrice(rID)
                    if not p or p <= 0 then
                        -- Fallback for vendor-sold reagents (like Coal / Flux)
                        local _, _, _, _, _, _, _, _, _, _, sellPrice = AM.Core.GetItemInfo(rID)
                        if sellPrice and sellPrice > 0 then p = sellPrice * 4 end
                    end
                    if p and p > 0 then
                        matCost = matCost + (p * rQty)
                    else
                        missingMats = missingMats + 1
                    end
                end
            end
        end
    end

    local outNet = outAH and math.floor((outAH * outQty) * 0.95) or nil
    local profit = (outNet and matCost > 0) and (outNet - matCost) or nil

    return {
        recipeID = recipeID,
        name = schem.name or "Recipe",
        outItemID = outItemID,
        outQty = outQty,
        matCost = matCost,
        outNet = outNet,
        profit = profit,
        missingMats = missingMats,
    }
end

-- =========================================================================
-- PROFESSION / SMELTING WINDOW OVERLAY BAR
-- =========================================================================
local profBar = nil

local function styleBox(f)
    if not f or not f.SetBackdrop then return end
    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 1,
    })
    f:SetBackdropColor(COLORS.bg[1], COLORS.bg[2], COLORS.bg[3], COLORS.bg[4])
    f:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.9)
end

local function updateProfBar(recipeID)
    if not profBar then return end
    if not recipeID then
        profBar._txt:SetText("|cff38bdf8AM Craft:|r |cff64748bSelect a recipe to compare Mat Cost vs AH Net|r")
        profBar._res:SetText("")
        return
    end
    local ev = CraftProfit.EvaluateRecipe(recipeID)
    if not ev then
        profBar._txt:SetText("|cff38bdf8AM Craft:|r |cff64748bNo tradeable output item|r")
        profBar._res:SetText("")
        return
    end

    local matStr = ev.matCost > 0 and AM.Core.FormatGold(ev.matCost, true) or "--"
    local outStr = ev.outNet and AM.Core.FormatGold(ev.outNet, true) or "unscanned"
    local missStr = ev.missingMats > 0 and (" |cfff59e0b(?" .. ev.missingMats .. " mat)|r") or ""
    profBar._txt:SetText(string.format("|cff38bdf8AM Craft:|r Mats %s  ->  AH Net %s%s", matStr, outStr, missStr))

    if ev.profit then
        if ev.profit > 0 then
            profBar._res:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            profBar._res:SetText("+" .. AM.Core.FormatGold(ev.profit, true) .. " CRAFT")
        else
            profBar._res:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            profBar._res:SetText(AM.Core.FormatGold(ev.profit, true) .. " SELL RAW")
        end
    else
        profBar._res:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        profBar._res:SetText("SCAN AH")
    end
end

local function ensureProfBar()
    local host = ProfessionsFrame or TradeSkillFrame
    if not host then return end
    if not profBar then
        local bar = CreateFrame("Frame", "AMCraftProfitBar", host, "BackdropTemplate")
        bar:SetHeight(24)
        bar:SetPoint("BOTTOMLEFT", host, "TOPLEFT", 4, 2)
        bar:SetPoint("BOTTOMRIGHT", host, "TOPRIGHT", -4, 2)
        bar:SetFrameLevel(host:GetFrameLevel() + 25)
        styleBox(bar)

        local txt = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        txt:SetPoint("LEFT", 8, 0)
        txt:SetFont(STANDARD_TEXT_FONT, 10, "")
        bar._txt = txt

        local res = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        res:SetPoint("RIGHT", -8, 0)
        res:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        bar._res = res

        profBar = bar
    end
    profBar:Show()

    if ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm and not profBar._hooked then
        profBar._hooked = true
        hooksecurefunc(ProfessionsFrame.CraftingPage.SchematicForm, "Init", function(_, recipeInfo)
            if recipeInfo and recipeInfo.recipeID then
                updateProfBar(recipeInfo.recipeID)
            end
        end)
    end
    updateProfBar(nil)
end

local cpFrame = CreateFrame("Frame")
cpFrame:RegisterEvent("ADDON_LOADED")
cpFrame:RegisterEvent("TRADE_SKILL_SHOW")
cpFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and (arg1 == "Blizzard_Professions" or arg1 == "Blizzard_TradeSkillUI") then
        C_Timer.After(0.2, ensureProfBar)
    elseif event == "TRADE_SKILL_SHOW" then
        C_Timer.After(0.15, ensureProfBar)
    end
end)
