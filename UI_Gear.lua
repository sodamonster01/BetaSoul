local _, AM = ...

local UI = AM.UI
local COLORS = UI.COLORS
local QUAL_COLORS = UI.QUAL_COLORS
local styleBox = UI.StyleBox
local makeButton = UI.MakeButton
local state = UI.State

local gearSlotKey = nil
local gearTargetChar = nil      -- nil = current logged-in character, or snapshotted alt name
local gearMinQuality = 3        -- 3=Blue+, 2=Green+
local gearStatFocus = "ANY"     -- ANY, STR, AGI, INT, SPI, STA
local gearMaxPrice = 0          -- 0=ANY, 5000=50s, 20000=2g, 100000=10g, 500000=50g
local gearSortBy = "VALUE"      -- VALUE, CHEAP, ILVL

local function buildGearTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    -- Left Rail: Equipped Gear Audit (worst-lagging slots first)
    local left = CreateFrame("Frame", nil, p, "BackdropTemplate")
    left:SetWidth(226)
    left:SetPoint("TOPLEFT", 8, -8)
    left:SetPoint("BOTTOMLEFT", 8, 8)
    styleBox(left, COLORS.bg, COLORS.border)

    local lHdr = left:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    lHdr:SetPoint("TOPLEFT", 8, -8)
    lHdr:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    lHdr:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    p._leftHdr = lHdr

    local lSub = left:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lSub:SetPoint("TOPLEFT", lHdr, "BOTTOMLEFT", 0, -2)
    lSub:SetFont(STANDARD_TEXT_FONT, 9, "")
    lSub:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    lSub:SetText("Sorted most outdated first · Click slot")

    local lsf = CreateFrame("ScrollFrame", nil, left, "UIPanelScrollFrameTemplate")
    lsf:SetPoint("TOPLEFT", 4, -36)
    lsf:SetPoint("BOTTOMRIGHT", -24, 34)
    local lContent = CreateFrame("Frame", nil, lsf)
    lContent:SetSize(196, 1)
    lsf:SetScrollChild(lContent)
    p._left = left
    p._lScroll = lsf
    p._slotContent = lContent
    p._slotRows = {}

    -- Alt Character Switcher dropdown anchored at the bottom of the GEAR left rail
    local charMenu = CreateFrame("Frame", nil, p, "BackdropTemplate")
    charMenu:SetWidth(214)
    charMenu:SetFrameStrata("DIALOG")
    charMenu:SetClampedToScreen(true)
    charMenu:EnableMouse(true)
    styleBox(charMenu, COLORS.bg, COLORS.cyan)
    charMenu:Hide()
    charMenu._rows = {}
    p._charMenu = charMenu

    local charDropBtn = makeButton(left, "Char: You", 214, 24, function()
        if charMenu:IsShown() then
            charMenu:Hide()
            return
        end
        local chars = (AM.Gear and AM.Gear.GetAvailableCharacters) and AM.Gear.GetAvailableCharacters() or {}
        for _, r in ipairs(charMenu._rows) do r:Hide() end
        local rowH = 24
        for idx, ch in ipairs(chars) do
            local b = charMenu._rows[idx]
            if not b then
                b = makeButton(charMenu, "", 206, 22, nil)
                b._label:ClearAllPoints()
                b._label:SetPoint("LEFT", 8, 0)
                b._label:SetPoint("RIGHT", -8, 0)
                b._label:SetJustifyH("LEFT")
                charMenu._rows[idx] = b
            end
            local isCurSel = (gearTargetChar == nil and ch.isCurrent) or (gearTargetChar == ch.name)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 4, -4 - (idx - 1) * rowH)
            local tag = ch.isCurrent and " (You)" or ""
            b._label:SetText(string.format("%s · L%d %s%s", ch.name, ch.level, ch.classLoc, tag))
            b:SetActive(isCurSel)
            b:SetScript("OnClick", function()
                gearTargetChar = ch.isCurrent and nil or ch.name
                gearSlotKey = nil
                charMenu:Hide()
                UI.Refresh()
            end)
            b:Show()
        end
        charMenu:SetHeight(math.max(30, (#chars * rowH) + 8))
        charMenu:ClearAllPoints()
        charMenu:SetPoint("BOTTOMLEFT", left, "BOTTOMLEFT", 6, 32)
        charMenu:Show()
    end)
    charDropBtn:ClearAllPoints()
    charDropBtn:SetPoint("BOTTOMLEFT", left, "BOTTOMLEFT", 6, 6)
    charDropBtn:SetPoint("BOTTOMRIGHT", left, "BOTTOMRIGHT", -6, 6)
    charDropBtn._label:ClearAllPoints()
    charDropBtn._label:SetPoint("LEFT", 8, 0)
    charDropBtn._label:SetPoint("RIGHT", -16, 0)
    charDropBtn._label:SetJustifyH("LEFT")
    local charCaret = charDropBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    charCaret:SetPoint("RIGHT", -6, 0)
    charCaret:SetFont(STANDARD_TEXT_FONT, 9, "")
    charCaret:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    charCaret:SetText("^")
    charDropBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.9)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Shop Gear For Character", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Switch to any snapshotted character on this realm to browse upgrades with their class, level, and equipped gear.", 0.85, 0.90, 0.95, true)
        GameTooltip:Show()
    end)
    charDropBtn:SetScript("OnLeave", function(self)
        local c = self._active and COLORS.amber or COLORS.border
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        GameTooltip:Hide()
    end)
    p._charDropBtn = charDropBtn

    -- Right Pane: Filter Bar + Selected Slot Banner + Upgrade Candidates
    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(32)
    bar:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local qualBtn = makeButton(bar, "BLUE+", 64, 22, function()
        gearMinQuality = (gearMinQuality == 3) and 2 or 3
        UI.Refresh()
    end)
    qualBtn:SetPoint("LEFT", 6, 0)
    UI.AttachTooltip(qualBtn, {
        title = "Minimum Gear Quality",
        lines = { "BLUE+ shows Rare & Epic upgrades only. Click to include GREEN+ (Uncommon) gear." },
    }, "ANCHOR_BOTTOMRIGHT")
    p._qualBtn = qualBtn

    local statOrder = { "ANY", "STR", "AGI", "INT", "SPI", "STA" }
    local statBtn = makeButton(bar, "STAT: ANY", 78, 22, function()
        local idx = 1
        for i, s in ipairs(statOrder) do if s == gearStatFocus then idx = i break end end
        gearStatFocus = statOrder[(idx % #statOrder) + 1]
        UI.Refresh()
    end)
    statBtn:SetPoint("LEFT", qualBtn, "RIGHT", 4, 0)
    UI.AttachTooltip(statBtn, {
        title = "Stat Focus Filter",
        lines = { "Filter upgrades to prioritize a specific stat: ANY, Strength, Agility, Intellect, Spirit, or Stamina." },
    }, "ANCHOR_BOTTOMRIGHT")
    p._statBtn = statBtn

    local budgetOrder = { 0, 5000, 20000, 100000, 500000 }
    local maxBtn = makeButton(bar, "MAX: ANY", 78, 22, function()
        local idx = 1
        for i, b in ipairs(budgetOrder) do if b == gearMaxPrice then idx = i break end end
        gearMaxPrice = budgetOrder[(idx % #budgetOrder) + 1]
        UI.Refresh()
    end)
    maxBtn:SetPoint("LEFT", statBtn, "RIGHT", 4, 0)
    UI.AttachTooltip(maxBtn, {
        title = "Maximum Gold Budget",
        lines = { "Hides AH upgrades priced above your chosen cap (ANY -> 50s -> 2g -> 10g -> 50g)." },
    }, "ANCHOR_BOTTOMRIGHT")
    p._maxBtn = maxBtn

    local sortOrder = { "VALUE", "CHEAP", "ILVL" }
    local sortBtn = makeButton(bar, "SORT: VALUE", 88, 22, function()
        local idx = 1
        for i, s in ipairs(sortOrder) do if s == gearSortBy then idx = i break end end
        gearSortBy = sortOrder[(idx % #sortOrder) + 1]
        UI.Refresh()
    end)
    sortBtn:SetPoint("LEFT", maxBtn, "RIGHT", 4, 0)
    UI.AttachTooltip(sortBtn, {
        title = "Upgrade Ranking Mode",
        lines = {
            "VALUE = Best item-level & stat upgrade per gold spent.",
            "CHEAP = Lowest gold price first.",
            "ILVL = Highest item level first, ignoring price.",
        },
    }, "ANCHOR_BOTTOMRIGHT")
    p._sortBtn = sortBtn

    local refBtn = makeButton(bar, "Refresh", 68, 22, function()
        p._hasNewCache = false
        UI.Refresh()
    end)
    refBtn:SetPoint("RIGHT", -6, 0)
    UI.AttachTooltip(refBtn, {
        title = "Refresh Gear Results",
        lines = { "Lights up as 'New Data' once WoW finishes downloading item stats from the server. Click to redraw." },
    })
    p._refBtn = refBtn

    local banner = CreateFrame("Frame", nil, p, "BackdropTemplate")
    banner:SetHeight(28)
    banner:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -6)
    banner:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -6)
    styleBox(banner, COLORS.bg, COLORS.border)
    local bTxt = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bTxt:SetPoint("LEFT", 8, 0)
    bTxt:SetPoint("RIGHT", -8, 0)
    bTxt:SetJustifyH("LEFT")
    bTxt:SetFont(STANDARD_TEXT_FONT, 10, "")
    p._banner = bTxt

    local rsf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    rsf:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, -6)
    rsf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local rContent = CreateFrame("Frame", nil, rsf)
    rContent:SetSize(520, 1)
    rsf:SetScrollChild(rContent)
    p._scroll = rsf
    p._content = rContent
    p._rows = {}

    local emptyLbl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    emptyLbl:SetPoint("CENTER", rsf, "CENTER", 0, 0)
    emptyLbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    emptyLbl:Hide()
    p._empty = emptyLbl

    return p
end


local function onSlotRowEnter(self)
    local s = self._slot
    if not s then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(s.label .. ": " .. s.name, 0.22, 0.74, 0.97)
    if s.isEmpty then
        GameTooltip:AddLine("No item equipped in this slot.", 0.96, 0.36, 0.36)
    else
        GameTooltip:AddLine(string.format("Equipped iLvl %d (Req %d)", s.ilvl, s.reqLevel), 0.85, 0.90, 0.95)
        if s.lag > 0 then
            GameTooltip:AddLine(string.format("%d levels behind your current level (%d).", s.lag, self._playerLevel or 1), 0.96, 0.62, 0.04)
        else
            GameTooltip:AddLine("Up to date for your level.", 0.20, 0.83, 0.60)
        end
    end
    GameTooltip:Show()
end

local function onSlotRowClick(self)
    if self._slot then
        gearSlotKey = self._slot.key
        UI.Refresh()
    end
end

local function onGearAlertClick(self)
    local id = self._itemID
    if not id then return end
    if not (AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()[id]) then
        AM.Core.AddWatchItem(id)
    end
    state.marketSideMode = "WATCHLIST"
    state.marketLens = "BUY"
    state.selectedKey = id
    state.openAlertPopupOnRefresh = true
    if not UI.NavigateToTab("MARKET") then
        state.openAlertPopupOnRefresh = false
    end
end

local function onGearFindClick(self)
    if AM.Core and AM.Core.OpenItemToBuy and self._itemID then
        local ok, msg = AM.Core.OpenItemToBuy(self._itemID, self._itemName)
        if not ok and msg then print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg)) end
        return
    end
    if not self._itemName then return end
    local ok, msg = AM.Core.SearchAHItem(self._itemName)
    if not ok then print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg)) end
end

local function refreshGear(p)
    if not AM.Gear then return end
    local audit = AM.Gear.GetEquippedAudit(gearTargetChar)
    if audit.isAlt then
        p._leftHdr:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        p._leftHdr:SetText(string.format("ALT: %s · L%d %s", string.upper(audit.charName or ""), audit.playerLevel, string.upper(audit.classLoc or "")))
    else
        p._leftHdr:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        p._leftHdr:SetText(string.format("LVL %d %s", audit.playerLevel, string.upper(audit.classLoc or "")))
    end
    if p._charDropBtn then
        p._charDropBtn._label:SetText(string.format("For: %s (L%d)", audit.charName or "You", audit.playerLevel or 1))
        p._charDropBtn:SetActive(audit.isAlt)
        if audit.isAlt then
            p._charDropBtn:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            p._charDropBtn._label:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        end
    end

    p._qualBtn._label:SetText(gearMinQuality == 3 and "BLUE+" or "GREEN+")
    p._qualBtn:SetActive(gearMinQuality == 3)
    p._statBtn._label:SetText("STAT: " .. gearStatFocus)
    p._statBtn:SetActive(gearStatFocus ~= "ANY")
    p._maxBtn._label:SetText(gearMaxPrice == 0 and "MAX: ANY" or ("MAX: " .. AM.Core.FormatGold(gearMaxPrice, true)))
    p._maxBtn:SetActive(gearMaxPrice > 0)
    p._sortBtn._label:SetText("SORT: " .. gearSortBy)
    p._hasNewCache = false
    if p._refBtn then
        p._refBtn._label:SetText("Refresh")
        p._refBtn:SetActive(false)
    end

    -- Default to most outdated slot
    local selectedSlot = nil
    for _, s in ipairs(audit.slots) do
        if s.key == gearSlotKey then selectedSlot = s break end
    end
    if not selectedSlot then
        selectedSlot = audit.slots[1]
        gearSlotKey = selectedSlot and selectedSlot.key or nil
    end

    -- Render left-rail slots (width scales gently on WIDE/MAX windows)
    local pW = p:GetWidth() or 860
    if p._left then
        local leftW = math.min(268, math.max(226, math.floor(pW * 0.22)))
        p._left:SetWidth(leftW)
        if p._charDropBtn then p._charDropBtn:SetWidth(leftW - 12) end
    end
    local lRowW = math.max(194, (p._lScroll and p._lScroll:GetWidth() or 196) - 4)
    p._slotContent:SetWidth(lRowW)

    for _, r in ipairs(p._slotRows) do r:Hide() end
    for i, s in ipairs(audit.slots) do
        local r = p._slotRows[i]
        if not r then
            r = CreateFrame("Button", nil, p._slotContent, "BackdropTemplate")
            r:SetSize(lRowW, 28)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(18, 18)
            r._ico:SetPoint("LEFT", 5, 0)
            r._lbl = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._lbl:SetPoint("LEFT", r._ico, "RIGHT", 6, 0)
            r._lbl:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._lag = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._lag:SetPoint("RIGHT", -6, 0)
            r._lag:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
            r:SetScript("OnEnter", onSlotRowEnter)
            r:SetScript("OnLeave", UI.HideTooltip)
            r:SetScript("OnClick", onSlotRowClick)
            p._slotRows[i] = r
        end
        r._slot = s
        r._playerLevel = audit.playerLevel
        r:SetSize(lRowW, 28)
        local isSel = (selectedSlot and s.key == selectedSlot.key)
        styleBox(r, isSel and COLORS.panelHi or COLORS.panel, isSel and COLORS.cyan or COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 30)
        r._ico:SetTexture(s.icon)
        r._lbl:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        r._lbl:SetText(s.label .. " |cff64748b(" .. (s.isEmpty and "0" or tostring(s.ilvl)) .. ")|r")
        if s.isEmpty then
            r._lag:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            r._lag:SetText("EMPTY")
        elseif s.lag >= 8 then
            r._lag:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            r._lag:SetText("-" .. s.lag .. " lvl")
        elseif s.lag >= 4 then
            r._lag:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            r._lag:SetText("-" .. s.lag .. " lvl")
        else
            r._lag:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            r._lag:SetText("OK")
        end
        r:Show()
    end
    p._slotContent:SetHeight(math.max(1, #audit.slots * 30))

    if not selectedSlot then return end
    if p._scroll and p._scroll.SetVerticalScroll and p._lastSlotKey ~= selectedSlot.key then
        p._scroll:SetVerticalScroll(0)
        p._lastSlotKey = selectedSlot.key
    end

    local res = AM.Gear.FindUpgrades(selectedSlot, audit, AM.region.realmLatest, {
        minQuality = gearMinQuality,
        statFocus = gearStatFocus,
        maxPrice = gearMaxPrice,
        sortBy = gearSortBy,
    })

    local pendStr = (res.uncachedCount and res.uncachedCount > 0)
        and string.format("  |cfff59e0b· %d loading (click Refresh)|r", res.uncachedCount) or ""
    p._banner:SetText(string.format("|cff38bdf8%s|r  ·  Equipped: %s  |cff64748b(iLvl %d, req %d)|r%s",
        string.upper(selectedSlot.label), selectedSlot.name, selectedSlot.ilvl, selectedSlot.reqLevel, pendStr))

    for _, r in ipairs(p._rows) do r:Hide() end
    if #res.items == 0 then
        if res.totalScanned == 0 then
            p._empty:SetText("NO FULL-AH DATA YET\nClick 'FULL AH' at the Auction House to index upgrades.")
        elseif res.uncachedCount > 0 then
            p._empty:SetText("Loading item stats from server (" .. res.uncachedCount .. " pending)...\nClick 'Refresh' in a second once loaded.")
        else
            p._empty:SetText("No AH upgrades match current filters for " .. selectedSlot.label .. ".\nTry switching BLUE+ -> GREEN+ or raising MAX price.")
        end
        p._empty:Show()
        p._content:SetHeight(1)
        return
    end
    p._empty:Hide()

    local rowW = math.max(500, (p._scroll:GetWidth() or 540) - 6)
    p._content:SetWidth(rowW)
    local ahOpen = AM.Scanner.GetStatus().ahOpen

    -- Build sectioned display list with WEARABLE NOW and WEARABLE SOON dividers
    local displayList = {}
    local nowItems = res.nowItems or {}
    local soonItems = res.soonItems or {}
    table.insert(displayList, {
        isDivider = true,
        title = string.format("WEARABLE NOW  (Req <= Lvl %d)  ·  %d found", audit.playerLevel, #nowItems),
        color = COLORS.emerald,
    })
    for _, it in ipairs(nowItems) do table.insert(displayList, it) end
    if #soonItems > 0 then
        table.insert(displayList, {
            isDivider = true,
            title = string.format("WEARABLE SOON  (Lvl %d - %d)  ·  %d upcoming", audit.playerLevel + 1, audit.playerLevel + 2, #soonItems),
            color = COLORS.amber,
        })
        for _, it in ipairs(soonItems) do table.insert(displayList, it) end
    end

    local yCursor = 0
    for i, it in ipairs(displayList) do
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetHeight(38)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(24, 24)
            r._ico:SetPoint("LEFT", 6, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("TOPLEFT", r._ico, "TOPRIGHT", 8, -1)
            r._name:SetPoint("RIGHT", r, "RIGHT", -240, 0)
            r._name:SetJustifyH("LEFT")
            r._name:SetWordWrap(false)
            r._name:SetHeight(14)
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._stats = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._stats:SetPoint("BOTTOMLEFT", r._ico, "BOTTOMRIGHT", 8, 0)
            r._stats:SetPoint("RIGHT", r, "RIGHT", -240, 0)
            r._stats:SetJustifyH("LEFT")
            r._stats:SetWordWrap(false)
            r._stats:SetHeight(13)
            r._stats:SetFont(STANDARD_TEXT_FONT, 9, "")
            r._ilvl = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._ilvl:SetPoint("RIGHT", r, "RIGHT", -174, 0)
            r._ilvl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
            r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._price:SetPoint("RIGHT", r, "RIGHT", -108, 0)
            r._price:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
            r._price:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            r._alert = makeButton(r, "+Alert", 46, 22, onGearAlertClick)
            r._alert:SetPoint("RIGHT", -56, 0)
            UI.AttachTooltip(r._alert, {
                title = "Watch & Set Price Alert",
                lines = { "Adds this upgrade to your Watchlist and opens the price-alert popup so AM pings you when it drops." },
            })
            r._find = makeButton(r, "Find", 46, 22, onGearFindClick)
            r._find:SetPoint("RIGHT", -6, 0)
            UI.AttachTooltip(r._find, {
                title = "Open in Auction House",
                lines = { "When the AH is open, jumps straight to this upgrade's Buy screen." },
            })
            r._divLbl = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            r._divLbl:SetPoint("LEFT", 8, 0)
            r._divLbl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
            r:SetScript("OnEnter", UI.ShowItemTooltip)
            r:SetScript("OnLeave", UI.HideTooltip)
            p._rows[i] = r
        end
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -yCursor)
        if it.isDivider then
            r:SetSize(rowW, 22)
            styleBox(r, COLORS.panel, it.color or COLORS.border)
            r._ico:Hide(); r._name:Hide(); r._stats:Hide(); r._ilvl:Hide(); r._price:Hide(); r._alert:Hide(); r._find:Hide()
            r._divLbl:SetTextColor(it.color[1], it.color[2], it.color[3], 1)
            r._divLbl:SetText(it.title)
            r._divLbl:Show()
            r._tooltipItemID = nil
            r:EnableMouse(false)
            yCursor = yCursor + 25
        else
            r:SetSize(rowW, 38)
            r._tooltipItemID = it.id
            r:EnableMouse(true)
            styleBox(r, COLORS.bg, (it.statMatch == 2) and COLORS.emerald or (it.wearableNow and COLORS.border or COLORS.amber))
            r._divLbl:Hide()
            r._ico:Show(); r._name:Show(); r._stats:Show(); r._ilvl:Show(); r._price:Show(); r._alert:Show(); r._find:Show()
            r._ico:SetTexture(it.icon)
            local qc = QUAL_COLORS[it.quality] or COLORS.text
            r._name:SetTextColor(qc[1], qc[2], qc[3], 1)
            r._name:SetText(it.name)
            local sc = it.hasFixed and (it.statMatch == 2 and COLORS.emerald or COLORS.muted) or COLORS.amber
            r._stats:SetTextColor(sc[1], sc[2], sc[3], 1)
            local reqTag = it.wearableNow and ("Req " .. it.reqLevel) or ("|cfff59e0bReq " .. it.reqLevel .. " (+" .. (it.reqLevel - audit.playerLevel) .. ")|r")
            r._stats:SetText(string.format("%s  ·  %s", reqTag, it.statStr))
            r._ilvl:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            r._ilvl:SetText(string.format("iLvl %d (+%d)", it.ilvl, it.deltaIlvl))
            r._price:SetText(AM.Core.FormatGold(it.min, true))
            local wlEntry = AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()[it.id]
            local gSum = wlEntry and AM.Stats and AM.Stats.GetItemMarketSummary and AM.Stats.GetItemMarketSummary(it.id)
            local effTgt, tgtLbl = AM.Core.GetEffectiveWatchTarget(wlEntry, gSum and gSum.median)
            local hasTarget = (tgtLbl ~= nil)
            local hitTarget = (effTgt and effTgt > 0 and it.min and it.min > 0 and it.min <= effTgt)
            if hitTarget then
                r._alert._label:SetText("DEAL!")
                r._alert:SetActive(true)
                r._alert:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                r._alert._label:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            elseif hasTarget then
                r._alert._label:SetText("Alert")
                r._alert:SetActive(true)
                r._alert:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                r._alert._label:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            elseif wlEntry then
                r._alert._label:SetText("Watch")
                r._alert:SetActive(true)
            else
                r._alert._label:SetText("+Alert")
                r._alert:SetActive(false)
            end
            r._alert._itemID = it.id
            r._find:SetActive(ahOpen)
            r._find._itemID = it.id
            r._find._itemName = it.name
            yCursor = yCursor + 40
        end
        r:Show()
    end
    p._content:SetHeight(math.max(1, yCursor))
    if p._scroll and p._scroll.GetVerticalScroll and p._scroll.SetVerticalScroll then
        local viewH = p._scroll:GetHeight() or 300
        local maxScroll = math.max(0, yCursor - viewH)
        if (p._scroll:GetVerticalScroll() or 0) > maxScroll then
            p._scroll:SetVerticalScroll(maxScroll)
        end
    end
end


UI.RegisterTab("GEAR", buildGearTab, refreshGear)
