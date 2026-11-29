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

local function isProtectedUtilityItem(itemID)
    if not itemID then return true end
    if PROTECTED_TOOLS[itemID] then return true end
    local classID, subClassID
    if C_Item and C_Item.GetItemInfoInstant then
        _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
    elseif GetItemInfoInstant then
        _, _, _, _, _, classID, subClassID = GetItemInfoInstant(itemID)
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
-- 3. BANK-ALT MAIL LOOT QUEUE (Non-Soulbound AH-Worthy Items)
-- =========================================================================
function Logistics.GetMailLootItems()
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
                    local name, _, quality, _, _, _, _, _, _, _, sellPrice = AM.Core.GetItemInfo(itemID)
                    sellPrice = sellPrice or 0
                    quality = quality or 1
                    if quality >= 1 then
                        local ahMin = AM.Core.GetBestKnownPrice(itemID)
                        local isVendorFloor = false
                        if ahMin and ahMin > 0 and sellPrice > 0 then
                            local estDep = math.floor(sellPrice * 0.15)
                            if (math.floor(ahMin * 0.95) - estDep) <= sellPrice then
                                isVendorFloor = true
                            end
                        end
                        if not isVendorFloor then
                            table.insert(list, {
                                bag = bag,
                                slot = slot,
                                id = itemID,
                                name = name or ("Item #" .. itemID),
                                qty = (cinfo and cinfo.stackCount) or 1,
                            })
                        end
                    end
                end
            end
        end
    end
    return list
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
    local gains = Logistics.GetBagFutureGains()
    local label = "|cff64748bBag:|r |cff34d399+" .. AM.Core.FormatGold(gains.total, true) .. "|r"
    for _, pill in ipairs(bagPills) do
        if pill and pill._txt then
            pill._txt:SetText(label)
            pill._gains = gains
        end
    end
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
    if not merchBtn or not MerchantFrame or not MerchantFrame:IsShown() then return end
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
-- 6. BANK-ALT MAIL DUMPER (Docked on SendMailFrame)
-- =========================================================================
local mailBar = nil

local function updateMailBar()
    if not mailBar or not SendMailFrame then return end
    local alt = (AM.settings and AM.settings.bankAlt) or ""
    if alt ~= "" then
        mailBar._altLbl:SetText("Bank Alt: |cff38bdf8" .. alt .. "|r")
    else
        mailBar._altLbl:SetText("Bank Alt: |cfff59e0b(not set)|r")
    end
    local items = Logistics.GetMailLootItems()
    mailBar._loadBtn._label:SetText(string.format("Load AH Loot (%d)", #items))
end

local function ensureMailBar()
    if not SendMailFrame then return end
    if not mailBar then
        local bar = CreateFrame("Frame", "AMSendMailBar", SendMailFrame, "BackdropTemplate")
        bar:SetSize(286, 28)
        bar:SetPoint("TOPLEFT", SendMailFrame, "BOTTOMLEFT", 18, 4)
        bar:SetFrameLevel(SendMailFrame:GetFrameLevel() + 25)
        styleBox(bar, COLORS.bg, COLORS.cyan)

        local altLbl = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        altLbl:SetPoint("LEFT", 8, 0)
        altLbl:SetFont(STANDARD_TEXT_FONT, 10, "")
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
        setBtn:SetSize(38, 20)
        setBtn:SetPoint("RIGHT", loadBtn, "LEFT", -4, 0)
        styleBox(setBtn, COLORS.panel, COLORS.border)
        local sTxt = setBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        sTxt:SetPoint("CENTER", 0, 0)
        sTxt:SetFont(STANDARD_TEXT_FONT, 9, "")
        sTxt:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        sTxt:SetText("Set")
        bar._setBtn = setBtn

        setBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Save Bank Alt Name", 0.22, 0.74, 0.97)
            GameTooltip:AddLine("Saves the name currently typed in the 'To:' box.", 0.85, 0.90, 0.95)
            GameTooltip:AddLine("Or run: /am bankalt YourBankAltName", 0.58, 0.64, 0.72)
            GameTooltip:Show()
        end)
        setBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        setBtn:SetScript("OnClick", function()
            local typed = SendMailNameEditBox and SendMailNameEditBox:GetText() or ""
            typed = typed:match("^%s*(.-)%s*$") or ""
            if typed ~= "" and AM.settings then
                AM.settings.bankAlt = typed
                print("|cff38bdf8[Azeroth Meteorology]|r Saved Bank Alt: " .. typed)
                updateMailBar()
            else
                print("|cff38bdf8[Azeroth Meteorology]|r Type your bank alt's name in the 'To:' box first, then click Set.")
            end
        end)

        loadBtn:SetScript("OnEnter", function(self)
            local items = Logistics.GetMailLootItems()
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Load AH Loot for Bank Alt", 0.22, 0.74, 0.97)
            GameTooltip:AddLine("Attaches up to 12 non-soulbound AH-worthy items.", 0.85, 0.90, 0.95)
            GameTooltip:AddLine("Skips SELL-ignored keepers and confirmed Vendor Floor items.", 0.58, 0.64, 0.72)
            GameTooltip:AddLine("Eligible stacks in bags: " .. #items, 0.20, 0.83, 0.60)
            GameTooltip:Show()
        end)
        loadBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        loadBtn:SetScript("OnClick", function()
            local alt = (AM.settings and AM.settings.bankAlt) or ""
            if alt ~= "" and SendMailNameEditBox then
                local cur = SendMailNameEditBox:GetText() or ""
                if cur == "" then SendMailNameEditBox:SetText(alt) end
            end
            if SendMailSubjectEditBox then
                local sub = SendMailSubjectEditBox:GetText() or ""
                if sub == "" then SendMailSubjectEditBox:SetText("AM Loot") end
            end
            local items = Logistics.GetMailLootItems()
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
            for _, it in ipairs(items) do
                if attempted >= freeSlots then break end
                if C_Container and C_Container.UseContainerItem then
                    pcall(C_Container.UseContainerItem, it.bag, it.slot)
                    attempted = attempted + 1
                end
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
    local bankBags = { (Enum and Enum.BagIndex and Enum.BagIndex.Bank) or -1 }
    local firstBB = (NUM_BAG_SLOTS or 4) + 1
    local lastBB = firstBB + (NUM_BANKBAGSLOTS or 6) - 1
    for b = firstBB, lastBB do table.insert(bankBags, b) end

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

local function updateBankWorthBtn()
    if not bankWorthBtn or not BankFrame or not BankFrame:IsShown() then return end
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
    if not bankFloodBtn or not BankFrame or not BankFrame:IsShown() then return end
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
    bankFloodBtn:Show()
    bankWorthBtn:Show()
    updateBankFloodBtn()
    updateBankWorthBtn()
end

-- =========================================================================
-- EVENT WATCHER
-- =========================================================================
local logFrame = CreateFrame("Frame")
logFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
logFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
logFrame:RegisterEvent("BAG_UPDATE_DELAYED")
logFrame:RegisterEvent("MERCHANT_SHOW")
logFrame:RegisterEvent("BANKFRAME_OPENED")
logFrame:RegisterEvent("MAIL_SHOW")
logFrame:RegisterEvent("MAIL_SEND_INFO_UPDATE")
logFrame:RegisterEvent("MAIL_SEND_SUCCESS")

logFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(1.0, ensureBagPills)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingBagUpdate then updateBagPills() end
    elseif event == "BAG_UPDATE_DELAYED" then
        updateBagPills()
        if MerchantFrame and MerchantFrame:IsShown() then updateMerchantButton() end
        if BankFrame and BankFrame:IsShown() then updateBankFloodBtn(); updateBankWorthBtn() end
        if SendMailFrame and SendMailFrame:IsShown() then updateMailBar() end
    elseif event == "MERCHANT_SHOW" then
        ensureMerchantButton()
    elseif event == "BANKFRAME_OPENED" then
        C_Timer.After(0.15, ensureBankFloodBtn)
    elseif event == "MAIL_SHOW" then
        C_Timer.After(0.15, ensureMailBar)
    elseif event == "MAIL_SEND_INFO_UPDATE" or event == "MAIL_SEND_SUCCESS" then
        C_Timer.After(0.15, updateMailBar)
    end
end)

AM.Subscribe(function(event)
    if event == "DB_READY" then
        C_Timer.After(0.5, ensureBagPills)
    elseif event == "FULL_SCAN_COMPLETE" or event == "HISTORY_UPDATED" or event == "SELL_REFRESH" then
        updateBagPills()
        if MerchantFrame and MerchantFrame:IsShown() then updateMerchantButton() end
        if SendMailFrame and SendMailFrame:IsShown() then updateMailBar() end
    end
end)
