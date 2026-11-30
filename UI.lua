local _, AM = ...

AM.UI = {}
local UI = AM.UI

local mainFrame = nil
local ahDockBtn = nil
local bagPicker = nil

local activeTab = "MARKET" -- MARKET | SELL | LEDGER | ASSETS | ORDERS
local selectedKey = AM.INDEX_KEY
local ledgerHorizon = 14   -- 1=24H, 7=7D, 14=14D, 30=30D, 0=ALL
local ledgerCharFilter = "ALL"
local analyticsLens = "COMMODITIES" -- COMMODITIES | WEAPONS | ARMOR_TYPE | ARMOR_SLOT
local analyticsSub = "ALL"
local analyticsSort = "PRICE"       -- PRICE | CAP | QTY
local analyticsMinListings = 2
local showIgnoredSell = false
local gearSlotKey = nil
local gearTargetChar = nil    -- nil = current logged-in character, or snapshotted alt name
local gearMinQuality = 3      -- 3=Blue+, 2=Green+
local gearStatFocus = "ANY"   -- ANY, STR, AGI, INT, SPI, STA
local gearMaxPrice = 0        -- 0=ANY, 5000=50s, 20000=2g, 100000=10g, 500000=50g
local gearSortBy = "VALUE"    -- VALUE, CHEAP, ILVL
local ledgerView = "AUCTIONS" -- AUCTIONS | MOBS
local ledgerMobMinKills = 1   -- 1 or 10
local marketLens = "BUY"      -- BUY | SELL
local marketSideMode = "WATCHLIST" -- WATCHLIST | ESSENTIALS | FLIPPER | DESNIPE
local essentialsTargetChar = nil   -- nil = current player, or snapshotted alt name
local flipperMatsOnly = true
local flipperFloodOnly = true
local flipperCache = nil
local flipperCacheKey = nil
local deSnipeMinRoi = 10
local deSnipeIncludeVendor = true
local deSnipeCache = nil
local deSnipeCacheKey = nil
local openAlertPopupOnRefresh = false

local COLORS = {
    bg      = { 0.043, 0.063, 0.090, 0.97 }, -- #0B1017 obsidian
    panel   = { 0.075, 0.106, 0.149, 0.96 }, -- #131B26 slate
    panelHi = { 0.110, 0.160, 0.225, 0.98 },
    border  = { 0.130, 0.195, 0.275, 1.00 }, -- #213246 hairline
    cyan    = { 0.220, 0.741, 0.973, 1.00 }, -- #38BDF8
    amber   = { 0.961, 0.620, 0.043, 1.00 }, -- #F59E0B
    emerald = { 0.200, 0.830, 0.600, 1.00 }, -- #34D399
    crimson = { 0.960, 0.360, 0.360, 1.00 }, -- #F55C5C
    text    = { 0.875, 0.915, 0.960, 1.00 },
    muted   = { 0.510, 0.600, 0.700, 1.00 },
}

local function styleBox(frame, bg, border)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    bg = bg or COLORS.panel
    border = border or COLORS.border
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
    frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
end

local function makeButton(parent, label, w, h, onClick)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(w, h)
    styleBox(b, COLORS.panel, COLORS.border)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("CENTER")
    fs:SetFont(STANDARD_TEXT_FONT, 10, "")
    fs:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    fs:SetText(label)
    b._label = fs
    b:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.9)
    end)
    b:SetScript("OnLeave", function(self)
        local c = self._active and COLORS.cyan or COLORS.border
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
    end)
    b:SetScript("OnClick", onClick)
    function b:SetActive(flag)
        self._active = flag and true or false
        if flag then
            self:SetBackdropColor(0.09, 0.19, 0.28, 1)
            self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            self._label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        else
            self:SetBackdropColor(COLORS.panel[1], COLORS.panel[2], COLORS.panel[3], 1)
            self:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
            self._label:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        end
    end
    return b
end

-- Bag commodity picker modal (for adding to Market watchlist)
local function toggleBagPicker()
    if not mainFrame then return end
    if bagPicker and bagPicker:IsShown() then
        bagPicker:Hide()
        return
    end
    if not bagPicker then
        bagPicker = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
        bagPicker:SetSize(300, 340)
        bagPicker:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 14, 44)
        bagPicker:SetFrameStrata("DIALOG")
        styleBox(bagPicker, COLORS.bg, COLORS.cyan)

        local title = bagPicker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        title:SetPoint("TOPLEFT", 10, -8)
        title:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        title:SetText("TRACK COMMODITIES FROM BAGS")

        local closeB = makeButton(bagPicker, "×", 20, 20, function() bagPicker:Hide() end)
        closeB:SetPoint("TOPRIGHT", -6, -5)

        local sf = CreateFrame("ScrollFrame", nil, bagPicker, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 8, -30)
        sf:SetPoint("BOTTOMRIGHT", -28, 8)

        local content = CreateFrame("Frame", nil, sf)
        content:SetSize(256, 1)
        sf:SetScrollChild(content)
        bagPicker._content = content
        bagPicker._rows = {}
    end

    local items = AM.Core.GetBagCommodities()
    local content = bagPicker._content
    for _, r in ipairs(bagPicker._rows) do r:Hide() end

    if #items == 0 then
        local r = bagPicker._rows[1]
        if not r then
            r = CreateFrame("Button", nil, content, "BackdropTemplate")
            r:SetSize(252, 26)
            r._txt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._txt:SetPoint("LEFT", 6, 0)
            bagPicker._rows[1] = r
        end
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, 0)
        r:SetBackdrop(nil)
        r._txt:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        r._txt:SetText("No stackable trade goods found in bags.")
        r:SetScript("OnClick", nil)
        r:Show()
        content:SetHeight(32)
    else
        for i, item in ipairs(items) do
            local r = bagPicker._rows[i]
            if not r then
                r = CreateFrame("Button", nil, content, "BackdropTemplate")
                r:SetSize(252, 26)
                r._ico = r:CreateTexture(nil, "ARTWORK")
                r._ico:SetSize(18, 18)
                r._ico:SetPoint("LEFT", 4, 0)
                r._txt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._txt:SetPoint("LEFT", r._ico, "RIGHT", 6, 0)
                r._txt:SetPoint("RIGHT", r, "RIGHT", -48, 0)
                r._txt:SetJustifyH("LEFT")
                r._tag = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._tag:SetPoint("RIGHT", -6, 0)
                bagPicker._rows[i] = r
            end
            styleBox(r, item.tracked and { 0.08, 0.18, 0.24, 1 } or COLORS.panel, COLORS.border)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 28)
            r._ico:SetTexture(item.icon)
            r._txt:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._txt:SetText(item.name)
            r._tag:SetText(item.tracked and "|cff34d399TRACKED|r" or "|cff38bdf8+ ADD|r")
            r:SetScript("OnClick", function()
                if AM.region.watchlist[item.id] then
                    AM.Core.RemoveWatchItem(item.id)
                else
                    AM.Core.AddWatchItem(item.id)
                    selectedKey = item.id
                end
                bagPicker:Hide()
                toggleBagPicker()
            end)
            r:Show()
        end
        content:SetHeight(#items * 28 + 4)
    end
    bagPicker:Show()
end

-- =========================================================================
-- BUILD THE 5 TAB PANELS
-- =========================================================================
local function buildMarketTab(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints(parent)

    -- Top Actionable Weather Strip (Cross-character held spikes + Watchlist buy dips)
    local weatherBar = CreateFrame("Button", nil, p, "BackdropTemplate")
    weatherBar:SetHeight(24)
    weatherBar:SetPoint("TOPLEFT", 0, 0)
    weatherBar:SetPoint("TOPRIGHT", 0, 0)
    weatherBar:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    styleBox(weatherBar, COLORS.bg, COLORS.border)

    local wRight = weatherBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    wRight:SetPoint("RIGHT", -8, 0)
    wRight:SetJustifyH("RIGHT")
    wRight:SetFont(STANDARD_TEXT_FONT, 10, "")
    weatherBar._right = wRight

    local wLeft = weatherBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    wLeft:SetPoint("LEFT", 8, 0)
    wLeft:SetPoint("RIGHT", wRight, "LEFT", -12, 0)
    wLeft:SetJustifyH("LEFT")
    wLeft:SetWordWrap(false)
    wLeft:SetFont(STANDARD_TEXT_FONT, 10, "")
    weatherBar._left = wLeft

    weatherBar:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.9)
        local w = self._weather or (AM.Stats and AM.Stats.GetActionableWeather and AM.Stats.GetActionableWeather(15, -15))
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Actionable Weather (Your Stock, Deal Alerts & Watchlist)", 0.22, 0.74, 0.97)
        if w and w.dealAlerts and #w.dealAlerts > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("TARGET DEAL HITS (At or Below Your Price):", 1.00, 0.84, 0.00)
            for i = 1, math.min(#w.dealAlerts, 8) do
                local d = w.dealAlerts[i]
                local tgtTxt = d.targetLabel or AM.Core.FormatGold(d.targetBuy, true)
                GameTooltip:AddDoubleLine(
                    "  " .. d.name,
                    string.format("%s  (<= %s)", AM.Core.FormatGold(d.min, true), tgtTxt),
                    0.89, 0.91, 0.94,
                    1.00, 0.84, 0.00
                )
            end
        end
        if w and w.sellAlerts and #w.sellAlerts > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(string.format("OWNED SPIKES (>= +%d%% vs Typical):", w.sellThreshold or 15), 0.20, 0.83, 0.60)
            for i = 1, math.min(#w.sellAlerts, 8) do
                local a = w.sellAlerts[i]
                local bonus = (a.gainAboveMed and a.gainAboveMed > 0) and (" · +" .. AM.Core.FormatGold(a.gainAboveMed, true) .. " bonus") or ""
                GameTooltip:AddDoubleLine(
                    string.format("  %s x%d |cff64748b(%s)|r", a.name, a.qty, a.where),
                    string.format("+%.0f%%%s", a.deltaPct, bonus),
                    0.89, 0.91, 0.94,
                    0.20, 0.83, 0.60
                )
            end
            if #w.sellAlerts > 8 then
                GameTooltip:AddLine(string.format("  ...and %d more spiking item(s)", #w.sellAlerts - 8), 0.58, 0.64, 0.72)
            end
        else
            GameTooltip:AddLine("No held bag/bank items currently spiking >= +15% vs typical.", 0.58, 0.64, 0.72)
        end
        if w and w.buyAlerts and #w.buyAlerts > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(string.format("WATCHLIST ON SALE (<= %d%% vs Typical):", w.buyThreshold or -15), 0.22, 0.74, 0.97)
            for i = 1, math.min(#w.buyAlerts, 8) do
                local b = w.buyAlerts[i]
                GameTooltip:AddDoubleLine(
                    "  " .. b.name,
                    string.format("%.0f%%  (%s)", b.deltaPct, AM.Core.FormatGold(b.min, true)),
                    0.89, 0.91, 0.94,
                    0.22, 0.74, 0.97
                )
            end
            if #w.buyAlerts > 8 then
                GameTooltip:AddLine(string.format("  ...and %d more discounted item(s)", #w.buyAlerts - 8), 0.58, 0.64, 0.72)
            end
        else
            GameTooltip:AddLine("No watchlisted items currently discounted <= -15% vs typical.", 0.58, 0.64, 0.72)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Left-Click: inspect top Sell Spike / Assets  ·  Right-Click: jump to top Deal Hit / Buy Dip", 0.55, 0.65, 0.75)
        GameTooltip:Show()
    end)
    weatherBar:SetScript("OnLeave", function(self)
        local c = self._borderColor or COLORS.border
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        GameTooltip:Hide()
    end)
    weatherBar:SetScript("OnClick", function(self, btn)
        local w = self._weather
        if not w then return end
        if btn == "RightButton" then
            if w.dealAlerts and w.dealAlerts[1] then
                selectedKey = w.dealAlerts[1].id
                marketLens = "BUY"
                UI.Refresh()
            elseif w.buyAlerts and w.buyAlerts[1] then
                selectedKey = w.buyAlerts[1].id
                marketLens = "BUY"
                UI.Refresh()
            end
        else
            if w.sellAlerts and w.sellAlerts[1] then
                local top = w.sellAlerts[1]
                if AM.region and AM.region.watchlist and AM.region.watchlist[top.id] then
                    selectedKey = top.id
                    marketLens = "SELL"
                    UI.Refresh()
                else
                    UI.OpenTab("ASSETS")
                end
            elseif w.dealAlerts and w.dealAlerts[1] then
                selectedKey = w.dealAlerts[1].id
                marketLens = "BUY"
                UI.Refresh()
            elseif w.buyAlerts and w.buyAlerts[1] then
                selectedKey = w.buyAlerts[1].id
                marketLens = "BUY"
                UI.Refresh()
            end
        end
    end)
    p._weatherBar = weatherBar

    -- Left Sidebar (Watchlist / Essentials)
    local side = CreateFrame("Frame", nil, p, "BackdropTemplate")
    side:SetWidth(242)
    side:SetPoint("TOPLEFT", weatherBar, "BOTTOMLEFT", 0, -6)
    side:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 0, 0)
    side:EnableMouse(true)
    styleBox(side, COLORS.panel, COLORS.border)

    local tokenBtn = CreateFrame("Button", nil, side, "BackdropTemplate")
    tokenBtn:SetHeight(34)
    tokenBtn:SetPoint("TOPLEFT", 6, -6)
    tokenBtn:SetPoint("TOPRIGHT", -6, -6)
    styleBox(tokenBtn, COLORS.bg, COLORS.border)
    local tokLbl = tokenBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    tokLbl:SetPoint("TOPLEFT", 8, -5)
    tokLbl:SetFont(STANDARD_TEXT_FONT, 10, "")
    tokLbl:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    tokLbl:SetText("MACRO // BASKET INDEX")
    local tokVal = tokenBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    tokVal:SetPoint("BOTTOMLEFT", 8, 5)
    tokVal:SetFont(STANDARD_TEXT_FONT, 10, "")
    tokVal:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    tokVal:SetText("--")
    tokenBtn._val = tokVal
    tokenBtn:SetScript("OnClick", function()
        selectedKey = AM.INDEX_KEY
        UI.Refresh()
    end)
    p._tokenBtn = tokenBtn

    local modeRow = CreateFrame("Frame", nil, side)
    modeRow:SetHeight(20)
    modeRow:SetPoint("TOPLEFT", tokenBtn, "BOTTOMLEFT", 0, -5)
    modeRow:SetPoint("TOPRIGHT", tokenBtn, "BOTTOMRIGHT", 0, -5)
    local wlModeBtn = makeButton(modeRow, "WATCH", 54, 20, function()
        marketSideMode = "WATCHLIST"
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    wlModeBtn:SetPoint("LEFT", 0, 0)
    wlModeBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    local essModeBtn = makeButton(modeRow, "RESTOCK", 60, 20, function()
        marketSideMode = "ESSENTIALS"
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    essModeBtn:SetPoint("LEFT", wlModeBtn, "RIGHT", 3, 0)
    essModeBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    local flipModeBtn = makeButton(modeRow, "FLIP", 46, 20, function()
        marketSideMode = "FLIPPER"
        flipperCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    flipModeBtn:SetPoint("LEFT", essModeBtn, "RIGHT", 3, 0)
    flipModeBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    local deModeBtn = makeButton(modeRow, "DE SNIPE", 61, 20, function()
        marketSideMode = "DESNIPE"
        deSnipeCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    deModeBtn:SetPoint("RIGHT", 0, 0)
    deModeBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    p._wlModeBtn = wlModeBtn
    p._essModeBtn = essModeBtn
    p._flipModeBtn = flipModeBtn
    p._deModeBtn = deModeBtn

    local lensRow = CreateFrame("Frame", nil, side)
    lensRow:SetHeight(22)
    lensRow:SetPoint("TOPLEFT", modeRow, "BOTTOMLEFT", 0, -4)
    lensRow:SetPoint("TOPRIGHT", modeRow, "BOTTOMRIGHT", 0, -4)
    local buyLensBtn = makeButton(lensRow, "BUY LENS", 112, 20, function()
        marketLens = "BUY"
        UI.Refresh()
    end)
    buyLensBtn:SetPoint("LEFT", 0, 0)
    local sellLensBtn = makeButton(lensRow, "SELL LENS", 112, 20, function()
        marketLens = "SELL"
        UI.Refresh()
    end)
    sellLensBtn:SetPoint("RIGHT", 0, 0)
    p._lensRow = lensRow
    p._buyLensBtn = buyLensBtn
    p._sellLensBtn = sellLensBtn

    -- Essentials sub-header (same vertical slot as lensRow when in ESSENTIALS mode)
    local essRow = CreateFrame("Frame", nil, side)
    essRow:SetHeight(22)
    essRow:SetPoint("TOPLEFT", modeRow, "BOTTOMLEFT", 0, -4)
    essRow:SetPoint("TOPRIGHT", modeRow, "BOTTOMRIGHT", 0, -4)
    essRow:Hide()
    local essCharBtn = makeButton(essRow, "For: You", 174, 20, function()
        local chars = (AM.Gear and AM.Gear.GetAvailableCharacters) and AM.Gear.GetAvailableCharacters() or {}
        if #chars <= 1 then return end
        local idx = 1
        for i, ch in ipairs(chars) do
            if (essentialsTargetChar == nil and ch.isCurrent) or (essentialsTargetChar == ch.name) then
                idx = i
                break
            end
        end
        local nextCh = chars[(idx % #chars) + 1]
        essentialsTargetChar = nextCh.isCurrent and nil or nextCh.name
        UI.Refresh()
    end)
    essCharBtn:SetPoint("LEFT", 0, 0)
    essCharBtn._label:ClearAllPoints()
    essCharBtn._label:SetPoint("LEFT", 6, 0)
    essCharBtn._label:SetPoint("RIGHT", -6, 0)
    essCharBtn._label:SetJustifyH("LEFT")
    local essScanBtn = makeButton(essRow, "Scan", 50, 20, function()
        local list = p._lastEssentials or {}
        local ids = {}
        for _, it in ipairs(list) do table.insert(ids, it.id) end
        if AM.Scanner and AM.Scanner.ScanItemList then
            AM.Scanner.ScanItemList(ids)
        end
    end)
    essScanBtn:SetPoint("RIGHT", 0, 0)
    p._essRow = essRow
    p._essCharBtn = essCharBtn
    p._essScanBtn = essScanBtn

    -- Flipper sub-header (same vertical slot as lensRow when in FLIPPER mode)
    local flipRow = CreateFrame("Frame", nil, side)
    flipRow:SetHeight(22)
    flipRow:SetPoint("TOPLEFT", modeRow, "BOTTOMLEFT", 0, -4)
    flipRow:SetPoint("TOPRIGHT", modeRow, "BOTTOMRIGHT", 0, -4)
    flipRow:Hide()
    local flipMatsBtn = makeButton(flipRow, "MATS", 54, 20, function()
        flipperMatsOnly = not flipperMatsOnly
        flipperCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    flipMatsBtn:SetPoint("LEFT", 0, 0)
    local flipFloodBtn = makeButton(flipRow, "FLOODED", 66, 20, function()
        flipperFloodOnly = not flipperFloodOnly
        flipperCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    flipFloodBtn:SetPoint("LEFT", flipMatsBtn, "RIGHT", 4, 0)
    local flipCountLbl = flipRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    flipCountLbl:SetPoint("RIGHT", -2, 0)
    flipCountLbl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    flipCountLbl:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
    p._flipRow = flipRow
    p._flipMatsBtn = flipMatsBtn
    p._flipFloodBtn = flipFloodBtn
    p._flipCountLbl = flipCountLbl

    -- DE Snipe sub-header (same vertical slot as lensRow when in DESNIPE mode)
    local deRow = CreateFrame("Frame", nil, side)
    deRow:SetHeight(22)
    deRow:SetPoint("TOPLEFT", modeRow, "BOTTOMLEFT", 0, -4)
    deRow:SetPoint("TOPRIGHT", modeRow, "BOTTOMRIGHT", 0, -4)
    deRow:Hide()
    local deRoiBtn = makeButton(deRow, "ROI 10%+", 62, 20, function()
        if deSnipeMinRoi == 10 then
            deSnipeMinRoi = 20
        elseif deSnipeMinRoi == 20 then
            deSnipeMinRoi = 5
        else
            deSnipeMinRoi = 10
        end
        deSnipeCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    deRoiBtn:SetPoint("LEFT", 0, 0)
    deRoiBtn._label:SetFont(STANDARD_TEXT_FONT, 9, "")
    local deVendBtn = makeButton(deRow, "+VENDOR", 64, 20, function()
        deSnipeIncludeVendor = not deSnipeIncludeVendor
        deSnipeCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    deVendBtn:SetPoint("LEFT", deRoiBtn, "RIGHT", 4, 0)
    deVendBtn._label:SetFont(STANDARD_TEXT_FONT, 9, "")
    local deCountLbl = deRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    deCountLbl:SetPoint("RIGHT", -2, 0)
    deCountLbl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    deCountLbl:SetTextColor(0.85, 0.27, 0.94, 1)
    p._deRow = deRow
    p._deRoiBtn = deRoiBtn
    p._deVendBtn = deVendBtn
    p._deCountLbl = deCountLbl

    local wlScroll = CreateFrame("ScrollFrame", nil, side, "UIPanelScrollFrameTemplate")
    wlScroll:SetPoint("TOPLEFT", lensRow, "BOTTOMLEFT", 0, -5)
    wlScroll:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -24, 38)
    wlScroll:EnableMouse(true)
    if wlScroll.SetClipsChildren then wlScroll:SetClipsChildren(true) end
    local wlContent = CreateFrame("Frame", nil, wlScroll)
    wlContent:SetSize(206, 1)
    wlScroll:SetScrollChild(wlContent)
    p._wlScroll = wlScroll
    p._wlContent = wlContent
    p._wlRows = {}
    p._essRows = {}
    p._flipRows = {}
    p._deRows = {}

    local deFooter = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    deFooter:SetPoint("BOTTOMLEFT", 8, 10)
    deFooter:SetPoint("BOTTOMRIGHT", -8, 10)
    deFooter:SetJustifyH("LEFT")
    deFooter:SetFont(STANDARD_TEXT_FONT, 9, "")
    deFooter:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    deFooter:SetText("Ranked by Net Profit (DE EV after 5% or Vendor).")
    deFooter:Hide()
    p._deFooter = deFooter

    local flipFooter = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    flipFooter:SetPoint("BOTTOMLEFT", 8, 10)
    flipFooter:SetPoint("BOTTOMRIGHT", -8, 10)
    flipFooter:SetJustifyH("LEFT")
    flipFooter:SetFont(STANDARD_TEXT_FONT, 9, "")
    flipFooter:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    flipFooter:SetText("Ranked by Net Flip ROI (after 5% cut). Click for chart.")
    flipFooter:Hide()
    p._flipFooter = flipFooter

    local essFooter = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    essFooter:SetPoint("BOTTOMLEFT", 8, 10)
    essFooter:SetPoint("BOTTOMRIGHT", -8, 10)
    essFooter:SetJustifyH("LEFT")
    essFooter:SetFont(STANDARD_TEXT_FONT, 9, "")
    essFooter:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    essFooter:SetText("At AH: Quote -> Open AH (1 stack). Click row for chart.")
    essFooter:Hide()
    p._essFooter = essFooter

    local addBox = CreateFrame("EditBox", nil, side, "BackdropTemplate")
    addBox:SetHeight(24)
    addBox:SetPoint("BOTTOMLEFT", 6, 6)
    addBox:SetPoint("BOTTOMRIGHT", -66, 6)
    addBox:SetAutoFocus(false)
    addBox:SetFont(STANDARD_TEXT_FONT, 10, "")
    addBox:SetTextInsets(6, 6, 0, 0)
    addBox:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    styleBox(addBox, COLORS.bg, COLORS.border)
    local placeholder = addBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    placeholder:SetPoint("LEFT", 6, 0)
    placeholder:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 0.75)
    placeholder:SetText("Drop item or ID + Enter")
    addBox:SetScript("OnTextChanged", function(self)
        placeholder:SetShown((self:GetText() or "") == "")
    end)
    addBox:SetScript("OnEnterPressed", function(self)
        local txt = self:GetText()
        if txt and txt ~= "" then
            local ok, msg = AM.Core.AddWatchItem(txt)
            local id = AM.Core.ParseItemID(txt)
            if ok and id then
                selectedKey = id
                if AM.Scanner.GetStatus().ahOpen then AM.Scanner.ScanSingle(id) end
            else
                print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
            end
        end
        self:SetText("")
        self:ClearFocus()
    end)
    addBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    if hooksecurefunc then
        hooksecurefunc("ChatEdit_InsertLink", function(text)
            if text and addBox and addBox:IsVisible() and addBox:HasFocus() then
                addBox:Insert(text)
            end
        end)
    end
    addBox:SetScript("OnReceiveDrag", function()
        local kind, itemID = GetCursorInfo()
        if kind == "item" and itemID then
            ClearCursor()
            AM.Core.AddWatchItem(itemID)
            selectedKey = itemID
            if AM.Scanner.GetStatus().ahOpen then AM.Scanner.ScanSingle(itemID) end
        end
    end)

    local bagsBtn = makeButton(side, "+ BAGS", 56, 24, toggleBagPicker)
    bagsBtn:SetPoint("BOTTOMRIGHT", -6, 6)
    p._addBox = addBox
    p._bagsBtn = bagsBtn

    -- Right Main Panel
    local main = CreateFrame("Frame", nil, p, "BackdropTemplate")
    main:SetPoint("TOPLEFT", side, "TOPRIGHT", 8, 0)
    main:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
    main:EnableMouse(true)
    styleBox(main, COLORS.panel, COLORS.border)

    local itemIcon = main:CreateTexture(nil, "ARTWORK")
    itemIcon:SetSize(32, 32)
    itemIcon:SetPoint("TOPLEFT", 12, -10)
    p._itemIcon = itemIcon

    local itemTitle = main:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    itemTitle:SetPoint("TOPLEFT", itemIcon, "TOPRIGHT", 10, 0)
    itemTitle:SetFont(STANDARD_TEXT_FONT, 14, "OUTLINE")
    itemTitle:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    p._itemTitle = itemTitle

    local itemSub = main:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    itemSub:SetPoint("TOPLEFT", itemTitle, "BOTTOMLEFT", 0, -2)
    itemSub:SetFont(STANDARD_TEXT_FONT, 10, "")
    itemSub:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    p._itemSub = itemSub

    local horizons = { { "7D", 7 }, { "14D", 14 }, { "30D", 30 }, { "ALL", 0 } }
    p._horizonBtns = {}
    local prevH = nil
    for i = #horizons, 1, -1 do
        local label, days = horizons[i][1], horizons[i][2]
        local hb = makeButton(main, label, 36, 20, function()
            AM.settings.horizonDays = days
            UI.Refresh()
        end)
        if not prevH then
            hb:SetPoint("TOPRIGHT", main, "TOPRIGHT", -12, -10)
        else
            hb:SetPoint("RIGHT", prevH, "LEFT", -4, 0)
        end
        p._horizonBtns[days] = hb
        prevH = hb
    end

    local baro = CreateFrame("Frame", nil, main, "BackdropTemplate")
    baro:SetHeight(40)
    baro:SetPoint("TOPLEFT", 12, -48)
    baro:SetPoint("TOPRIGHT", -12, -48)
    styleBox(baro, COLORS.bg, COLORS.border)
    p._baro = baro

    local baroVerdict = baro:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    baroVerdict:SetPoint("TOPLEFT", 10, -5)
    baroVerdict:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    p._baroVerdict = baroVerdict

    -- Compact Deal Alert popup editor for Shopping Radar
    local alertPop = CreateFrame("Frame", nil, main, "BackdropTemplate")
    alertPop:SetSize(268, 86)
    alertPop:SetFrameStrata("DIALOG")
    styleBox(alertPop, COLORS.bg, COLORS.amber)
    alertPop:Hide()

    local apTitle = alertPop:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    apTitle:SetPoint("TOPLEFT", 8, -7)
    apTitle:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    apTitle:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    apTitle:SetText("DEAL ALERT (e.g. 5g, 2s 50c, or -10%)")

    local apBox = CreateFrame("EditBox", nil, alertPop, "BackdropTemplate")
    apBox:SetHeight(22)
    apBox:SetPoint("TOPLEFT", 8, -26)
    apBox:SetPoint("TOPRIGHT", -8, -26)
    apBox:SetAutoFocus(false)
    apBox:SetFont(STANDARD_TEXT_FONT, 10, "")
    apBox:SetTextInsets(6, 6, 0, 0)
    apBox:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    styleBox(apBox, COLORS.panel, COLORS.border)
    alertPop._box = apBox

    local function commitAlert()
        if selectedKey == AM.INDEX_KEY then alertPop:Hide(); return end
        local kind, val = AM.Core.ParseDealTarget(apBox:GetText() or "")
        if not kind then
            print("|cff38bdf8[Azeroth Meteorology]|r Enter a price (e.g. 1s 20c, 5g), % below typical (-10%), or clear.")
            return
        end
        local _, msg = AM.Core.SetWatchTarget(selectedKey, val, kind)
        print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
        apBox:ClearFocus()
        alertPop:Hide()
    end
    apBox:SetScript("OnEnterPressed", commitAlert)
    apBox:SetScript("OnEscapePressed", function() apBox:ClearFocus(); alertPop:Hide() end)

    local apSave = makeButton(alertPop, "Save", 58, 20, commitAlert)
    apSave:SetPoint("BOTTOMLEFT", 8, 8)
    apSave:SetActive(true)

    local apP25 = makeButton(alertPop, "Use Bargain", 84, 20, function()
        if selectedKey == AM.INDEX_KEY then return end
        local an = p._lastAnalysis
        if an and an.buyTarget and an.buyTarget > 0 then
            AM.Core.SetWatchTarget(selectedKey, an.buyTarget)
            alertPop:Hide()
        else
            print("|cff38bdf8[Azeroth Meteorology]|r No bargain target calculated yet — enter a custom price.")
        end
    end)
    apP25:SetPoint("LEFT", apSave, "RIGHT", 6, 0)

    local apClear = makeButton(alertPop, "Clear", 50, 20, function()
        if selectedKey ~= AM.INDEX_KEY then AM.Core.SetWatchTarget(selectedKey, 0) end
        alertPop:Hide()
    end)
    apClear:SetPoint("LEFT", apP25, "RIGHT", 6, 0)

    local apClose = makeButton(alertPop, "×", 20, 20, function() alertPop:Hide() end)
    apClose:SetPoint("TOPRIGHT", -6, -5)
    p._alertPop = alertPop

    local alertBtn = makeButton(baro, "+ Deal Alert", 104, 18, function()
        if selectedKey == AM.INDEX_KEY then return end
        if alertPop:IsShown() then
            alertPop:Hide()
            return
        end
        local entry = AM.region and AM.region.watchlist and AM.region.watchlist[selectedKey]
        local prefill = ""
        if entry and type(entry.targetPct) == "number" and entry.targetPct < 0 then
            prefill = string.format("%.0f%%", entry.targetPct)
        elseif entry and entry.targetBuy and entry.targetBuy > 0 then
            prefill = AM.Core.FormatGold(entry.targetBuy)
        end
        apBox:SetText(prefill)
        alertPop:ClearAllPoints()
        alertPop:SetPoint("TOPRIGHT", p._alertBtn, "BOTTOMRIGHT", 0, -4)
        alertPop:Show()
        apBox:SetFocus()
    end)
    alertBtn:SetPoint("TOPRIGHT", baro, "TOPRIGHT", -8, -4)
    p._alertBtn = alertBtn

    local findBtn = makeButton(baro, "Find", 48, 18, function()
        if selectedKey == AM.INDEX_KEY then return end
        local nm = p._selectedItemName
        if nm and nm ~= "" and AM.Core and AM.Core.SearchAHItem then
            local ok, msg = AM.Core.SearchAHItem(nm)
            if not ok and msg then
                print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
            end
        end
    end)
    findBtn:SetPoint("RIGHT", alertBtn, "LEFT", -6, 0)
    p._findBtn = findBtn

    local baroReceipt = baro:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    baroReceipt:SetPoint("BOTTOMLEFT", 10, 5)
    baroReceipt:SetPoint("RIGHT", -10, 0)
    baroReceipt:SetJustifyH("LEFT")
    baroReceipt:SetFont(STANDARD_TEXT_FONT, 10, "")
    baroReceipt:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    p._baroReceipt = baroReceipt

    local strip = CreateFrame("Frame", nil, main)
    strip:SetHeight(64)
    strip:SetPoint("BOTTOMLEFT", 12, 10)
    strip:SetPoint("BOTTOMRIGHT", -12, 10)
    p._cards = {}
    local cardTitles = { "TYPICAL PRICE RANGE", "MARKET DEPTH", "SUPPLY & PRICE SWING", "BEST TIME TO TRADE" }
    local cardTips = {
        { "Typical Price Range", "Low (P10) = cheapest 10% of scans.\nTypical = middle price (Median).\nHigh (P90) = top 10% of scans." },
        { "Market Depth", "Mid Book = price of the middle listed unit on the AH.\nNear Floor = units priced within +5% of the cheapest listing.\nDepth = how active this item's market is." },
        { "Supply & Price Swing", "Compares current listed quantity to typical supply.\nPrice Swing measures how wide normal prices bounce (IQR / Typical)." },
        { "Best Time to Trade", "Peak = local 6-hour block with highest average prices (best to sell).\nDip = cheapest 6-hour block (best to buy).\nNeeds >= 2 scans in 2+ time blocks to calibrate." },
    }
    for i = 1, 4 do
        local c = CreateFrame("Frame", nil, strip, "BackdropTemplate")
        styleBox(c, COLORS.bg, COLORS.border)
        c:EnableMouse(true)
        local tipInfo = cardTips[i]
        c:SetScript("OnEnter", function(self)
            self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.85)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(tipInfo[1], 0.22, 0.74, 0.97)
            GameTooltip:AddLine(tipInfo[2], 0.85, 0.90, 0.95, true)
            GameTooltip:Show()
        end)
        c:SetScript("OnLeave", function(self)
            self:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
            GameTooltip:Hide()
        end)
        local ct = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ct:SetPoint("TOPLEFT", 7, -5)
        ct:SetFont(STANDARD_TEXT_FONT, 9, "")
        ct:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        ct:SetText(cardTitles[i])
        local cv = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cv:SetPoint("TOPLEFT", 7, -19)
        cv:SetPoint("BOTTOMRIGHT", -5, 5)
        cv:SetJustifyH("LEFT")
        cv:SetJustifyV("TOP")
        cv:SetFont(STANDARD_TEXT_FONT, 10, "")
        cv:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        c._val = cv
        p._cards[i] = c
    end
    local function layoutCards()
        local sw = strip:GetWidth()
        if not sw or sw < 100 then return end
        local gap = 6
        local cw = (sw - gap * 3) / 4
        for i = 1, 4 do
            p._cards[i]:ClearAllPoints()
            p._cards[i]:SetSize(cw, 64)
            p._cards[i]:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", (i - 1) * (cw + gap), 0)
        end
    end
    strip:SetScript("OnSizeChanged", layoutCards)
    layoutCards()

    local chart = AM.Chart.Create(main)
    chart:SetPoint("TOPLEFT", baro, "BOTTOMLEFT", 0, -8)
    chart:SetPoint("BOTTOMRIGHT", strip, "TOPRIGHT", 0, 8)
    p._chart = chart

    return p
end

local function buildSellTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(32)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local info = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    info:SetPoint("LEFT", 10, 0)
    info:SetFont(STANDARD_TEXT_FONT, 10, "")
    info:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    info:SetText("SELL TERMINAL  ·  One-click safe listing")
    p._info = info

    local scanBagsBtn = makeButton(bar, "SCAN BAGS", 82, 22, function()
        local items = AM.Core.GetSellableBagItems()
        local ids = {}
        for _, it in ipairs(items) do table.insert(ids, it.id) end
        AM.Scanner.ScanItemList(ids)
    end)
    scanBagsBtn:SetPoint("RIGHT", -6, 0)

    local baitBtn = makeButton(bar, "SKIP BAIT: ON", 88, 22, function()
        AM.settings.skipBait = not AM.settings.skipBait
        UI.Refresh()
    end)
    baitBtn:SetPoint("RIGHT", scanBagsBtn, "LEFT", -4, 0)
    p._baitBtn = baitBtn

    local floorBtn = makeButton(bar, "FLOOR: 60%", 78, 22, function()
        local cur = AM.settings.minFloorPct or 0
        if cur == 60 then AM.settings.minFloorPct = 75
        elseif cur == 75 then AM.settings.minFloorPct = 50
        elseif cur == 50 then AM.settings.minFloorPct = 0
        else AM.settings.minFloorPct = 60 end
        UI.Refresh()
    end)
    floorBtn:SetPoint("RIGHT", baitBtn, "LEFT", -4, 0)
    floorBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Min-Price Floor Guard", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Clamps List price to at least X% of rolling median.", 0.85, 0.90, 0.95)
        GameTooltip:AddLine("Prevents dumping into crash/bait listings.", 0.55, 0.65, 0.75)
        GameTooltip:Show()
    end)
    floorBtn:SetScript("OnLeave", function(self)
        local c = self._active and COLORS.cyan or COLORS.border
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        GameTooltip:Hide()
    end)
    p._floorBtn = floorBtn

    local hidBtn = makeButton(bar, "HIDDEN: 0", 72, 22, function()
        showIgnoredSell = not showIgnoredSell
        UI.Refresh()
    end)
    hidBtn:SetPoint("RIGHT", floorBtn, "LEFT", -4, 0)
    p._hidBtn = hidBtn

    local durBtns = {}
    local durs = { { "48h", 3 }, { "24h", 2 }, { "12h", 1 } }
    local prevD = hidBtn
    for _, d in ipairs(durs) do
        local db = makeButton(bar, d[1], 34, 22, function()
            AM.settings.sellDuration = d[2]
            UI.Refresh()
        end)
        db:SetPoint("RIGHT", prevD, "LEFT", -4, 0)
        durBtns[d[2]] = db
        prevD = db
    end
    p._durBtns = durBtns

    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(780, 1)
    sf:SetScrollChild(content)
    p._scroll = sf
    p._content = content
    p._rows = {}

    return p
end

local function buildLedgerTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(32)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local aucBtn = makeButton(bar, "AUCTIONS", 76, 22, function()
        ledgerView = "AUCTIONS"
        UI.Refresh()
    end)
    aucBtn:SetPoint("LEFT", 6, 0)
    p._aucBtn = aucBtn

    local mobBtn = makeButton(bar, "MOB EV", 64, 22, function()
        ledgerView = "MOBS"
        UI.Refresh()
    end)
    mobBtn:SetPoint("LEFT", aucBtn, "RIGHT", 4, 0)
    p._mobBtn = mobBtn

    local farmBtn = makeButton(bar, "FARM & NODES", 98, 22, function()
        ledgerView = "FARM"
        UI.Refresh()
    end)
    farmBtn:SetPoint("LEFT", mobBtn, "RIGHT", 4, 0)
    p._farmBtn = farmBtn

    local lbl = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("LEFT", farmBtn, "RIGHT", 10, 0)
    lbl:SetFont(STANDARD_TEXT_FONT, 10, "")
    lbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    lbl:SetText("Account-wide sales, buys & mob gold/kill")
    p._subLbl = lbl

    local charBtn = makeButton(bar, "ALL CHARS", 88, 22, function()
        if ledgerCharFilter == "ALL" then
            ledgerCharFilter = AM.Ledger.GetCharKey()
        else
            ledgerCharFilter = "ALL"
        end
        UI.Refresh()
    end)
    charBtn:SetPoint("RIGHT", -6, 0)
    p._charBtn = charBtn

    p._hBtns = {}
    local hs = { { "ALL", 0 }, { "30D", 30 }, { "7D", 7 }, { "24H", 1 } }
    local prev = charBtn
    for _, h in ipairs(hs) do
        local hb = makeButton(bar, h[1], 36, 22, function()
            ledgerHorizon = h[2]
            UI.Refresh()
        end)
        hb:SetPoint("RIGHT", prev, "LEFT", -4, 0)
        p._hBtns[h[2]] = hb
        prev = hb
    end

    local mobFilterBtn = makeButton(bar, "ALL MOBS", 84, 22, function()
        ledgerMobMinKills = (ledgerMobMinKills == 1) and 10 or 1
        UI.Refresh()
    end)
    mobFilterBtn:SetPoint("RIGHT", -6, 0)
    mobFilterBtn:Hide()
    p._mobFilterBtn = mobFilterBtn

    local sessBtn = makeButton(bar, "START SESSION", 104, 22, function()
        if AM.MobLoot then
            if AM.MobLoot.IsSessionActive() then AM.MobLoot.StopSession() else AM.MobLoot.StartSession() end
        end
        UI.Refresh()
    end)
    sessBtn:SetPoint("RIGHT", -6, 0)
    sessBtn:Hide()
    p._sessBtn = sessBtn

    -- 4 KPI cards
    local kpiStrip = CreateFrame("Frame", nil, p)
    kpiStrip:SetHeight(52)
    kpiStrip:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
    kpiStrip:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -8)
    p._kpis = {}
    local kTitles = { "GROSS SALES", "AH SPENT", "NET PROFIT", "AH CUT PAID" }
    for i = 1, 4 do
        local c = CreateFrame("Frame", nil, kpiStrip, "BackdropTemplate")
        styleBox(c, COLORS.bg, COLORS.border)
        local ct = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ct:SetPoint("TOPLEFT", 8, -5)
        ct:SetFont(STANDARD_TEXT_FONT, 9, "")
        ct:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        ct:SetText(kTitles[i])
        local cv = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        cv:SetPoint("BOTTOMLEFT", 8, 7)
        cv:SetFont(STANDARD_TEXT_FONT, 13, "OUTLINE")
        c._title = ct
        c._val = cv
        p._kpis[i] = c
    end
    local function layoutKpis()
        local sw = kpiStrip:GetWidth()
        if not sw or sw < 100 then return end
        local cw = (sw - 18) / 4
        for i = 1, 4 do
            p._kpis[i]:ClearAllPoints()
            p._kpis[i]:SetSize(cw, 52)
            p._kpis[i]:SetPoint("TOPLEFT", kpiStrip, "TOPLEFT", (i - 1) * (cw + 6), 0)
        end
    end
    kpiStrip:SetScript("OnSizeChanged", layoutKpis)
    layoutKpis()

    -- Cashflow chart (middle)
    local cfChart = AM.Chart.Create(p)
    cfChart:SetHeight(165)
    cfChart:SetPoint("TOPLEFT", kpiStrip, "BOTTOMLEFT", 0, -8)
    cfChart:SetPoint("TOPRIGHT", kpiStrip, "BOTTOMRIGHT", 0, -8)
    p._chart = cfChart

    -- Transaction / Mob EV log (bottom)
    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", cfChart, "BOTTOMLEFT", 0, -8)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(780, 1)
    sf:SetScrollChild(content)
    p._kpiStrip = kpiStrip
    p._scroll = sf
    p._content = content
    p._rows = {}

    return p
end

local function buildAssetsTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(34)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local summary = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    summary:SetPoint("LEFT", 10, 0)
    summary:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
    summary:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    p._summary = summary

    local snapBtn = makeButton(bar, "REFRESH BAGS", 96, 22, function()
        AM.Ledger.SnapshotBags()
        UI.Refresh()
    end)
    snapBtn:SetPoint("RIGHT", -6, 0)

    -- 5 Net-Worth & DE Snipe Profit KPI cards
    local kpiStrip = CreateFrame("Frame", nil, p)
    kpiStrip:SetHeight(50)
    kpiStrip:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -6)
    kpiStrip:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -6)
    p._kpis = {}
    local aTitles = { "TOTAL NET WORTH", "WALLET GOLD (ALL)", "BAG & BANK ASSETS", "ACTIVE AH ORDERS", "DE SNIPE PROFIT" }
    for i = 1, 5 do
        local c = CreateFrame("Frame", nil, kpiStrip, "BackdropTemplate")
        styleBox(c, COLORS.bg, (i == 5) and { 0.45, 0.20, 0.56, 1 } or COLORS.border)
        local ct = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ct:SetPoint("TOPLEFT", 8, -5)
        ct:SetFont(STANDARD_TEXT_FONT, 9, "")
        ct:SetTextColor((i == 5) and 0.85 or COLORS.muted[1], (i == 5) and 0.45 or COLORS.muted[2], (i == 5) and 0.94 or COLORS.muted[3], 1)
        ct:SetText(aTitles[i])
        local cv = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        cv:SetPoint("BOTTOMLEFT", 8, 6)
        cv:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
        c._val = cv
        p._kpis[i] = c
    end
    local function layoutAKpis()
        local sw = kpiStrip:GetWidth()
        if not sw or sw < 100 then return end
        local cw = (sw - 24) / 5
        for i = 1, 5 do
            p._kpis[i]:ClearAllPoints()
            p._kpis[i]:SetSize(cw, 50)
            p._kpis[i]:SetPoint("TOPLEFT", kpiStrip, "TOPLEFT", (i - 1) * (cw + 6), 0)
        end
    end
    kpiStrip:SetScript("OnSizeChanged", layoutAKpis)
    layoutAKpis()

    -- Daily Net-Worth Curve chart
    local nwChart = AM.Chart.Create(p)
    nwChart:SetHeight(135)
    nwChart:SetPoint("TOPLEFT", kpiStrip, "BOTTOMLEFT", 0, -6)
    nwChart:SetPoint("TOPRIGHT", kpiStrip, "BOTTOMRIGHT", 0, -6)
    p._chart = nwChart

    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", nwChart, "BOTTOMLEFT", 0, -6)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(780, 1)
    sf:SetScrollChild(content)
    p._content = content
    p._rows = {}

    return p
end

local function buildOrdersTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(34)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local summary = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    summary:SetPoint("LEFT", 10, 0)
    summary:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
    summary:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    p._summary = summary

    local qBtn = makeButton(bar, "QUERY ORDERS", 102, 22, function()
        AM.Ledger.QueryOwnedOrders()
    end)
    qBtn:SetPoint("RIGHT", -6, 0)

    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(780, 1)
    sf:SetScrollChild(content)
    p._content = content
    p._rows = {}

    return p
end


local function buildAnalyticsTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    -- Row 1: Lens buttons + Sort + Noise filter
    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(32)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local lenses = {
        { "COMMODITIES", "COMMODITIES", 94 },
        { "WEAPONS",     "WEAPONS",     72 },
        { "ARMOR_TYPE",  "ARMOR TYPE",  84 },
        { "ARMOR_SLOT",  "ARMOR SLOT",  84 },
    }
    p._lensBtns = {}
    local prevL = nil
    for _, ld in ipairs(lenses) do
        local key, label, bw = ld[1], ld[2], ld[3]
        local lb = makeButton(bar, label, bw, 22, function()
            analyticsLens = key
            analyticsSub = "ALL"
            UI.Refresh()
        end)
        if not prevL then
            lb:SetPoint("LEFT", bar, "LEFT", 6, 0)
        else
            lb:SetPoint("LEFT", prevL, "RIGHT", 4, 0)
        end
        p._lensBtns[key] = lb
        prevL = lb
    end

    local filterBtn = makeButton(bar, "2+ LISTINGS", 78, 22, function()
        analyticsMinListings = (analyticsMinListings == 2) and 1 or 2
        UI.Refresh()
    end)
    filterBtn:SetPoint("RIGHT", -6, 0)
    filterBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Troll-Listing Filter", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("2+ LISTINGS hides 1-of-1 meme buyouts.", 0.85, 0.90, 0.95)
        GameTooltip:AddLine("Click to toggle ALL LISTINGS (includes rare 1-of-1s).", 0.55, 0.65, 0.75)
        GameTooltip:Show()
    end)
    filterBtn:SetScript("OnLeave", function(self)
        local c = self._active and COLORS.cyan or COLORS.border
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        GameTooltip:Hide()
    end)
    p._filterBtn = filterBtn

    local sorts = { { "MOVERS", "MOVERS", 56 }, { "QTY", "VOL", 36 }, { "CAP", "CAP", 40 }, { "PRICE", "PRICE", 48 } }
    p._sortBtns = {}
    local prevS = filterBtn
    for _, sd in ipairs(sorts) do
        local key, label, bw = sd[1], sd[2], sd[3]
        local sb = makeButton(bar, label, bw, 22, function()
            analyticsSort = key
            UI.Refresh()
        end)
        sb:SetPoint("RIGHT", prevS, "LEFT", -4, 0)
        p._sortBtns[key] = sb
        prevS = sb
    end

    -- Row 2: Dynamic Subcategory chips strip
    local subBar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    subBar:SetHeight(28)
    subBar:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -6)
    subBar:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -6)
    styleBox(subBar, COLORS.bg, COLORS.border)
    p._subBar = subBar
    p._subBtns = {}

    -- Row 3: Summary / Top-4 Subcategory Breakdown Cards
    local sumStrip = CreateFrame("Frame", nil, p)
    sumStrip:SetHeight(50)
    sumStrip:SetPoint("TOPLEFT", subBar, "BOTTOMLEFT", 0, -6)
    sumStrip:SetPoint("TOPRIGHT", subBar, "BOTTOMRIGHT", 0, -6)
    p._cards = {}
    for i = 1, 4 do
        local c = CreateFrame("Frame", nil, sumStrip, "BackdropTemplate")
        styleBox(c, COLORS.bg, COLORS.border)
        local ct = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ct:SetPoint("TOPLEFT", 7, -5)
        ct:SetFont(STANDARD_TEXT_FONT, 9, "")
        ct:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        local cv = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cv:SetPoint("TOPLEFT", 7, -19)
        cv:SetPoint("BOTTOMRIGHT", -5, 4)
        cv:SetJustifyH("LEFT")
        cv:SetJustifyV("TOP")
        cv:SetFont(STANDARD_TEXT_FONT, 10, "")
        cv:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        c._title = ct
        c._val = cv
        p._cards[i] = c
    end
    local function layoutSum()
        local sw = sumStrip:GetWidth()
        if not sw or sw < 100 then return end
        local cw = (sw - 18) / 4
        for i = 1, 4 do
            p._cards[i]:ClearAllPoints()
            p._cards[i]:SetSize(cw, 50)
            p._cards[i]:SetPoint("TOPLEFT", sumStrip, "TOPLEFT", (i - 1) * (cw + 6), 0)
        end
    end
    sumStrip:SetScript("OnSizeChanged", layoutSum)
    layoutSum()

    -- Row 4: Ranked Items Table
    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", sumStrip, "BOTTOMLEFT", 0, -6)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(780, 1)
    sf:SetScrollChild(content)
    p._scroll = sf
    p._content = content
    p._rows = {}

    local emptyLbl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    emptyLbl:SetPoint("CENTER", sf, "CENTER", 0, 0)
    emptyLbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    emptyLbl:Hide()
    p._empty = emptyLbl

    return p
end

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
    p._slotContent = lContent
    p._slotRows = {}

    -- Alt Character Switcher dropdown anchored at the bottom of the GEAR left rail
    local charMenu = CreateFrame("Frame", nil, p, "BackdropTemplate")
    charMenu:SetWidth(214)
    charMenu:SetFrameStrata("DIALOG")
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
    p._qualBtn = qualBtn

    local statOrder = { "ANY", "STR", "AGI", "INT", "SPI", "STA" }
    local statBtn = makeButton(bar, "STAT: ANY", 78, 22, function()
        local idx = 1
        for i, s in ipairs(statOrder) do if s == gearStatFocus then idx = i break end end
        gearStatFocus = statOrder[(idx % #statOrder) + 1]
        UI.Refresh()
    end)
    statBtn:SetPoint("LEFT", qualBtn, "RIGHT", 4, 0)
    p._statBtn = statBtn

    local budgetOrder = { 0, 5000, 20000, 100000, 500000 }
    local maxBtn = makeButton(bar, "MAX: ANY", 78, 22, function()
        local idx = 1
        for i, b in ipairs(budgetOrder) do if b == gearMaxPrice then idx = i break end end
        gearMaxPrice = budgetOrder[(idx % #budgetOrder) + 1]
        UI.Refresh()
    end)
    maxBtn:SetPoint("LEFT", statBtn, "RIGHT", 4, 0)
    p._maxBtn = maxBtn

    local sortOrder = { "VALUE", "CHEAP", "ILVL" }
    local sortBtn = makeButton(bar, "SORT: VALUE", 88, 22, function()
        local idx = 1
        for i, s in ipairs(sortOrder) do if s == gearSortBy then idx = i break end end
        gearSortBy = sortOrder[(idx % #sortOrder) + 1]
        UI.Refresh()
    end)
    sortBtn:SetPoint("LEFT", maxBtn, "RIGHT", 4, 0)
    p._sortBtn = sortBtn

    local refBtn = makeButton(bar, "Refresh", 68, 22, function()
        p._hasNewCache = false
        UI.Refresh()
    end)
    refBtn:SetPoint("RIGHT", -6, 0)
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

local function buildKeepersTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    -- Top info & Shift-Click / ItemID Lock bar
    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(34)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local info = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    info:SetPoint("LEFT", 10, 0)
    info:SetFont(STANDARD_TEXT_FONT, 10, "")
    info:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    info:SetText("KEEPERS  |cff64748b(Locked from Sell, Mail Dumper, Bank Flood/Worth, Floor & Drop)|r")

    local lockBtn = makeButton(bar, "+ Lock", 60, 22, nil)
    lockBtn:SetPoint("RIGHT", -6, 0)

    local eb = CreateFrame("EditBox", nil, bar, "BackdropTemplate")
    eb:SetSize(170, 22)
    eb:SetPoint("RIGHT", lockBtn, "LEFT", -6, 0)
    eb:SetAutoFocus(false)
    eb:SetFont(STANDARD_TEXT_FONT, 10, "")
    eb:SetTextInsets(6, 6, 0, 0)
    eb:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    styleBox(eb, COLORS.panel, COLORS.border)
    local ph = eb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ph:SetPoint("LEFT", 6, 0)
    ph:SetFont(STANDARD_TEXT_FONT, 9, "")
    ph:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 0.7)
    ph:SetText("ItemID or Shift-Click...")
    eb:SetScript("OnTextChanged", function(self) ph:SetShown((self:GetText() or "") == "") end)
    local function doAddLock()
        local id = AM.Core.ParseItemID(eb:GetText())
        if id then
            if type(AM.settings.ignoredSell) ~= "table" then AM.settings.ignoredSell = {} end
            AM.settings.ignoredSell[id] = true
            eb:SetText("")
            eb:ClearFocus()
            AM.Notify("SELL_REFRESH")
        else
            print("|cff38bdf8[Azeroth Meteorology]|r Enter an ItemID or Shift-Click an item link to lock it.")
        end
    end
    eb:SetScript("OnEnterPressed", doAddLock)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    lockBtn:SetScript("OnClick", doAddLock)
    p._editBox = eb

    -- Two-column split: Left = Locked Keepers, Right = Quick-Lock from Bags & Bank
    local left = CreateFrame("Frame", nil, p, "BackdropTemplate")
    styleBox(left, COLORS.bg, COLORS.border)
    local lHdr = left:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    lHdr:SetPoint("TOPLEFT", 8, -7)
    lHdr:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    lHdr:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
    lHdr:SetText("LOCKED KEEPERS (PROTECTED)")
    local lsf = CreateFrame("ScrollFrame", nil, left, "UIPanelScrollFrameTemplate")
    lsf:SetPoint("TOPLEFT", 4, -26)
    lsf:SetPoint("BOTTOMRIGHT", -24, 6)
    local lContent = CreateFrame("Frame", nil, lsf)
    lContent:SetSize(340, 1)
    lsf:SetScrollChild(lContent)
    p._left = left
    p._lHdr = lHdr
    p._lScroll = lsf
    p._lContent = lContent
    p._lRows = {}

    local right = CreateFrame("Frame", nil, p, "BackdropTemplate")
    styleBox(right, COLORS.bg, COLORS.border)
    local rHdr = right:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    rHdr:SetPoint("TOPLEFT", 8, -7)
    rHdr:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    rHdr:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    rHdr:SetText("YOUR BAGS & BANK (CLICK TO LOCK)")
    local rsf = CreateFrame("ScrollFrame", nil, right, "UIPanelScrollFrameTemplate")
    rsf:SetPoint("TOPLEFT", 4, -26)
    rsf:SetPoint("BOTTOMRIGHT", -24, 6)
    local rContent = CreateFrame("Frame", nil, rsf)
    rContent:SetSize(340, 1)
    rsf:SetScrollChild(rContent)
    p._right = right
    p._rScroll = rsf
    p._rContent = rContent
    p._rRows = {}

    local function layoutCols()
        local pw = p:GetWidth()
        if not pw or pw < 200 then return end
        local cw = math.floor((pw - 24) / 2)
        left:ClearAllPoints()
        left:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
        left:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 8, 8)
        left:SetWidth(cw)
        right:ClearAllPoints()
        right:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -8)
        right:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -8, 8)
        right:SetWidth(cw)
    end
    p:SetScript("OnSizeChanged", layoutCols)
    layoutCols()

    return p
end

-- =========================================================================
-- MAIN WINDOW
-- =========================================================================
local function createMainFrame()
    if mainFrame then return mainFrame end

    local f = CreateFrame("Frame", "AzerothMeteorologyFrame", UIParent, "BackdropTemplate")
    local win = AM.settings and AM.settings.window or { point = "CENTER", x = 0, y = 0, w = 900, h = 560 }
    f:SetSize(math.max(780, win.w or 900), math.max(480, win.h or 560))
    f:SetPoint(win.point or "CENTER", UIParent, win.point or "CENTER", win.x or 0, win.y or 0)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then f:SetResizeBounds(780, 480, 1340, 860) end
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local pt, _, _, x, y = self:GetPoint()
        if AM.settings and AM.settings.window then
            AM.settings.window.point = pt
            AM.settings.window.x = math.floor(x + 0.5)
            AM.settings.window.y = math.floor(y + 0.5)
        end
    end)
    styleBox(f, COLORS.bg, COLORS.border)
    tinsert(UISpecialFrames, "AzerothMeteorologyFrame")

    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    local gt = grip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    gt:SetPoint("CENTER")
    gt:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 0.8)
    gt:SetText("◢")
    grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        if AM.settings and AM.settings.window then
            AM.settings.window.w = math.floor(f:GetWidth() + 0.5)
            AM.settings.window.h = math.floor(f:GetHeight() + 0.5)
        end
        UI.Refresh()
    end)

    -- Header Bar
    local header = CreateFrame("Frame", nil, f, "BackdropTemplate")
    header:SetHeight(32)
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    styleBox(header, COLORS.panel, COLORS.border)

    local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("LEFT", 12, 0)
    title:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
    title:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    title:SetText("AZEROTH METEOROLOGY  |cff64748b// TRADING TERMINAL|r")

    local closeBtn = makeButton(header, "×", 22, 20, function() f:Hide() end)
    closeBtn:SetPoint("RIGHT", -6, 0)

    local tipsBtn = makeButton(header, "TIPS: ON", 64, 20, function()
        AM.settings.showTooltips = not AM.settings.showTooltips
        UI.Refresh()
    end)
    tipsBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
    f._tipsBtn = tipsBtn

    local autoBtn = makeButton(header, "AUTO: ON", 68, 20, function()
        AM.settings.autoScanOnAH = not AM.settings.autoScanOnAH
        UI.Refresh()
    end)
    autoBtn:SetPoint("RIGHT", tipsBtn, "LEFT", -4, 0)
    f._autoBtn = autoBtn

    local scanBtn = makeButton(header, "SCAN AH", 66, 20, function()
        AM.Scanner.StartScan(true)
    end)
    scanBtn:SetPoint("RIGHT", autoBtn, "LEFT", -5, 0)
    f._scanBtn = scanBtn

    local fullBtn = makeButton(header, "FULL AH", 66, 20, function()
        AM.Scanner.StartFullScan()
    end)
    fullBtn:SetPoint("RIGHT", scanBtn, "LEFT", -5, 0)
    fullBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Full Auction House Snapshot", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Indexes every listed item on the realm (15m Blizzard CD).", 0.85, 0.90, 0.95)
        GameTooltip:Show()
    end)
    fullBtn:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
        GameTooltip:Hide()
    end)
    f._fullBtn = fullBtn

    local statusText = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    statusText:SetPoint("RIGHT", fullBtn, "LEFT", -10, 0)
    statusText:SetFont(STANDARD_TEXT_FONT, 10, "")
    statusText:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    statusText:SetText("AH CLOSED")
    f._statusText = statusText

    -- Tab Strip
    local tabBar = CreateFrame("Frame", nil, f)
    tabBar:SetHeight(24)
    tabBar:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 8, -6)
    tabBar:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", -8, -6)

    local tabDefs = {
        { "MARKET",    "MARKET" },
        { "SELL",      "SELL" },
        { "GEAR",      "GEAR" },
        { "ANALYTICS", "ANALYTICS" },
        { "LEDGER",    "LEDGER" },
        { "ASSETS",    "ASSETS" },
        { "ORDERS",    "ORDERS" },
        { "KEEPERS",   "KEEPERS" },
    }
    f._tabBtns = {}
    local prevT = nil
    for _, td in ipairs(tabDefs) do
        local key, label = td[1], td[2]
        local tb = makeButton(tabBar, label, 74, 22, function()
            activeTab = key
            if key == "ORDERS" then AM.Ledger.QueryOwnedOrders() end
            UI.Refresh()
        end)
        if not prevT then
            tb:SetPoint("LEFT", tabBar, "LEFT", 0, 0)
        else
            tb:SetPoint("LEFT", prevT, "RIGHT", 4, 0)
        end
        f._tabBtns[key] = tb
        prevT = tb
    end

    -- Body Container
    local body = CreateFrame("Frame", nil, f)
    body:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, -6)
    body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 8)

    f._tabs = {
        MARKET    = buildMarketTab(body),
        SELL      = buildSellTab(body),
        GEAR      = buildGearTab(body),
        ANALYTICS = buildAnalyticsTab(body),
        LEDGER    = buildLedgerTab(body),
        ASSETS    = buildAssetsTab(body),
        ORDERS    = buildOrdersTab(body),
        KEEPERS   = buildKeepersTab(body),
    }

    f:Hide()
    mainFrame = f
    return f
end

-- =========================================================================
-- PER-TAB REFRESHERS
-- =========================================================================
local function refreshMarket(p)
    local horizon = AM.settings.horizonDays or 14
    local minSamples = AM.settings.minSamples or 5

    -- Refresh Actionable Weather strip (held spikes + target deal hits + watchlist dips)
    if p._weatherBar and AM.Stats and AM.Stats.GetActionableWeather then
        local w = AM.Stats.GetActionableWeather(15, -15)
        p._weatherBar._weather = w
        local sN = #w.sellAlerts
        local dN = w.dealAlerts and #w.dealAlerts or 0
        local bN = #w.buyAlerts
        if sN > 0 then
            local parts = {}
            for i = 1, math.min(sN, 2) do
                local a = w.sellAlerts[i]
                table.insert(parts, string.format("%s |cff34d399+%.0f%%|r |cff64748b(%s)|r", a.name, a.deltaPct, a.where))
            end
            local more = (sN > 2) and string.format(" |cff64748b+%d more|r", sN - 2) or ""
            p._weatherBar._left:SetText(string.format("|cff34d399CASH OUT (%d):|r %s%s", sN, table.concat(parts, "  ·  "), more))
        else
            p._weatherBar._left:SetText("|cff64748bWEATHER: CALM — No held stock spiking >= +15% vs typical|r")
        end
        if dN > 0 then
            local d1 = w.dealAlerts[1]
            local moreD = (dN > 1) and string.format(" +%d", dN - 1) or ""
            p._weatherBar._right:SetText(string.format("|cffffd700DEAL HIT (%d):|r %s |cff34d399%s|r%s", dN, d1.name, AM.Core.FormatGold(d1.min, true), moreD))
        elseif bN > 0 then
            local b1 = w.buyAlerts[1]
            local moreB = (bN > 1) and string.format(" +%d", bN - 1) or ""
            p._weatherBar._right:SetText(string.format("|cff38bdf8ON SALE (%d):|r %s |cff38bdf8%.0f%%|r%s", bN, b1.name, b1.deltaPct, moreB))
        else
            p._weatherBar._right:SetText("|cff64748bHover for details|r")
        end
        local bc = (dN > 0) and COLORS.amber or ((sN > 0) and COLORS.emerald or ((bN > 0) and COLORS.cyan or COLORS.border))
        p._weatherBar._borderColor = bc
        p._weatherBar:SetBackdropBorderColor(bc[1], bc[2], bc[3], (dN > 0 or sN > 0 or bN > 0) and 0.80 or 1)
    end

    for days, btn in pairs(p._horizonBtns) do btn:SetActive(days == horizon) end

    local tokHist = AM.Core.GetHistory(AM.INDEX_KEY)
    local tokLatest = tokHist[#tokHist]
    p._tokenBtn._val:SetText(tokLatest and string.format("%.1f (base 100)", tokLatest.min) or "Track & scan items")
    local tc = (selectedKey == AM.INDEX_KEY) and COLORS.cyan or COLORS.border
    p._tokenBtn:SetBackdropBorderColor(tc[1], tc[2], tc[3], 1)

    local wl = AM.Core.GetSortedWatchlist()
    local isEssMode = (marketSideMode == "ESSENTIALS")
    local isFlipMode = (marketSideMode == "FLIPPER")
    local isDeMode = (marketSideMode == "DESNIPE")
    local isWlMode = (not isEssMode) and (not isFlipMode) and (not isDeMode)
    if isWlMode and selectedKey ~= AM.INDEX_KEY and not AM.region.watchlist[selectedKey] then
        selectedKey = (#wl > 0) and wl[1].id or AM.INDEX_KEY
    end
    if p._wlModeBtn then p._wlModeBtn:SetActive(isWlMode) end
    if p._essModeBtn then p._essModeBtn:SetActive(isEssMode) end
    if p._flipModeBtn then p._flipModeBtn:SetActive(isFlipMode) end
    if p._deModeBtn then p._deModeBtn:SetActive(isDeMode) end
    if p._lensRow then p._lensRow:SetShown(isWlMode) end
    if p._essRow then p._essRow:SetShown(isEssMode) end
    if p._flipRow then p._flipRow:SetShown(isFlipMode) end
    if p._deRow then p._deRow:SetShown(isDeMode) end
    if p._addBox then p._addBox:SetShown(isWlMode) end
    if p._bagsBtn then p._bagsBtn:SetShown(isWlMode) end
    if p._essFooter then p._essFooter:SetShown(isEssMode) end
    if p._flipFooter then p._flipFooter:SetShown(isFlipMode) end
    if p._deFooter then p._deFooter:SetShown(isDeMode) end

    for _, r in ipairs(p._wlRows) do r:Hide() end
    for _, r in ipairs(p._essRows or {}) do r:Hide() end
    for _, r in ipairs(p._flipRows or {}) do r:Hide() end
    for _, r in ipairs(p._deRows or {}) do r:Hide() end

    local essByID = {}
    local flipByID = {}
    local deByID = {}
    if isDeMode then
        local cacheKey = tostring(deSnipeMinRoi) .. "|" .. tostring(deSnipeIncludeVendor) .. "|" .. tostring(AM.region and AM.region.lastFullScan or 0)
        if not deSnipeCache or deSnipeCacheKey ~= cacheKey then
            deSnipeCache = (AM.Stats and AM.Stats.GetDisenchantSnipes)
                and AM.Stats.GetDisenchantSnipes({ minRoiPct = deSnipeMinRoi, includeVendor = deSnipeIncludeVendor }) or {}
            deSnipeCacheKey = cacheKey
        end
        local snipes = deSnipeCache
        if p._deRoiBtn then
            p._deRoiBtn._label:SetText(string.format("ROI %d%%+", deSnipeMinRoi))
            p._deRoiBtn:SetActive(true)
        end
        if p._deVendBtn then
            p._deVendBtn._label:SetText(deSnipeIncludeVendor and "+VENDOR" or "DE ONLY")
            p._deVendBtn:SetActive(deSnipeIncludeVendor)
        end
        if p._deCountLbl then
            p._deCountLbl:SetText(string.format("%d snipe%s", #snipes, (#snipes == 1) and "" or "s"))
        end

        local ahOpen = AM.Scanner and AM.Scanner.GetStatus().ahOpen
        local rowH = 58
        for i, d in ipairs(snipes) do
            deByID[d.id] = d
            local r = p._deRows[i]
            if not r then
                r = CreateFrame("Button", nil, p._wlContent, "BackdropTemplate")
                r:SetSize(206, rowH)
                r._ico = r:CreateTexture(nil, "ARTWORK")
                r._ico:SetSize(22, 22)
                r._ico:SetPoint("TOPLEFT", 6, -6)
                r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._name:SetPoint("TOPLEFT", r._ico, "TOPRIGHT", 6, 0)
                r._name:SetPoint("RIGHT", r, "RIGHT", -56, 0)
                r._name:SetJustifyH("LEFT")
                r._name:SetWordWrap(false)
                r._name:SetHeight(13)
                r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._prof = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._prof:SetPoint("TOPRIGHT", -6, -6)
                r._prof:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
                r._prices = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._prices:SetPoint("TOPLEFT", r._name, "BOTTOMLEFT", 0, -2)
                r._prices:SetPoint("RIGHT", r, "RIGHT", -6, 0)
                r._prices:SetJustifyH("LEFT")
                r._prices:SetWordWrap(false)
                r._prices:SetHeight(12)
                r._prices:SetFont(STANDARD_TEXT_FONT, 9, "")
                r._meta = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._meta:SetPoint("BOTTOMLEFT", 6, 6)
                r._meta:SetPoint("RIGHT", r, "RIGHT", -48, 0)
                r._meta:SetJustifyH("LEFT")
                r._meta:SetWordWrap(false)
                r._meta:SetHeight(12)
                r._meta:SetFont(STANDARD_TEXT_FONT, 9, "")
                r._find = makeButton(r, "Find", 38, 16, nil)
                r._find:SetPoint("BOTTOMRIGHT", -5, 4)
                r._find._label:SetFont(STANDARD_TEXT_FONT, 8, "")
                p._deRows[i] = r
            end

            local isSel = (selectedKey == d.id)
            local isVend = (d.mode == "VENDOR")
            local borderCol = isSel and COLORS.cyan or (isVend and COLORS.emerald or { 0.65, 0.25, 0.78, 1 })
            styleBox(r, isSel and COLORS.panelHi or COLORS.bg, borderCol)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * (rowH + 4))
            r._ico:SetTexture(d.icon or AM.Core.GetItemIcon(d.id))
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(d.name)

            if isVend then
                r._prof:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            else
                r._prof:SetTextColor(0.85, 0.27, 0.94, 1)
            end
            r._prof:SetText("+" .. AM.Core.FormatGold(d.profit, true))

            r._prices:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            local tgtWord = isVend and "NPC" or "DE"
            r._prices:SetText(string.format("%s -> %s %s (+%.0f%%)",
                AM.Core.FormatGold(d.min, true), tgtWord, AM.Core.FormatGold(d.targetVal, true), d.roiPct or 0))

            local qTag = (d.quality == 3) and "Blue" or "Grn"
            local kTag = (d.kind == "Weapon") and "Wpn" or "Arm"
            local modeTag = isVend and "|cff34d399[VENDOR]|r" or "|cffd946ef[DE]|r"
            r._meta:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._meta:SetText(string.format("%s %s %s i%d · %dL", modeTag, qTag, kTag, d.ilvl or 0, d.listings or 1))

            r._find:SetActive(ahOpen)
            r._find:SetScript("OnClick", function()
                if d.name and AM.Core and AM.Core.SearchAHItem then
                    local ok, msg = AM.Core.SearchAHItem(d.name)
                    if not ok and msg then
                        print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
                    end
                end
            end)

            r:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                local tr, tg, tb = isVend and 0.20 or 0.85, isVend and 0.83 or 0.27, isVend and 0.60 or 0.94
                GameTooltip:AddLine(d.name .. (isVend and "  (Below Vendor Floor!)" or "  (DE Snipe)"), tr, tg, tb)
                GameTooltip:AddDoubleLine("Cheapest AH Buyout:", AM.Core.FormatGold(d.min), 0.85, 0.90, 0.95, 0.22, 0.74, 0.97)
                if d.de and d.de.vendor and d.de.vendor > 0 then
                    GameTooltip:AddDoubleLine("Vendor Sell Price:", AM.Core.FormatGold(d.de.vendor), 0.85, 0.90, 0.95, 0.75, 0.82, 0.90)
                end
                if d.de and d.de.netEV then
                    local cal = d.de.calibrated and string.format(" (cal n=%d)", d.de.empCasts or 0) or " (Classic table)"
                    GameTooltip:AddDoubleLine("Expected DE (after 5%):", AM.Core.FormatGold(d.de.netEV) .. cal, 0.85, 0.90, 0.95, 0.85, 0.27, 0.94)
                end
                GameTooltip:AddDoubleLine("Est. Net Profit:", "+" .. AM.Core.FormatGold(d.profit) .. string.format(" (+%.0f%% ROI)", d.roiPct or 0), 0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
                if d.de and d.de.drops and #d.de.drops > 0 then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine(string.format("Expected Yields (ilvl %d %s · bracket %s):", d.ilvl or 0, d.kind or "Gear", d.bracket or "?"), 0.58, 0.64, 0.72)
                    for _, dr in ipairs(d.de.drops) do
                        local odds = dr.prob and string.format("%.0f%% x%.1f", dr.prob * 100, dr.avgQty or 1)
                            or string.format("avg %.2f/DE", dr.avgQty or 0)
                        GameTooltip:AddDoubleLine("  " .. tostring(dr.name), odds .. " @ " .. AM.Core.FormatGold(dr.price or 0, true),
                            0.85, 0.90, 0.95, 0.68, 0.76, 0.86)
                    end
                end
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Click row for price history · Click Find at AH to open.", 0.55, 0.65, 0.75, true)
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            r:SetScript("OnClick", function()
                if p._alertPop then p._alertPop:Hide() end
                if AM.Core and AM.Core.SeedHistoryFromRealmStats then
                    AM.Core.SeedHistoryFromRealmStats(d.id)
                end
                selectedKey = d.id
                marketLens = "BUY"
                UI.Refresh()
            end)
            r:Show()
        end
        p._wlContent:SetHeight(math.max(1, #snipes * (rowH + 4)))
    elseif isFlipMode then
        local cacheKey = tostring(flipperMatsOnly) .. "|" .. tostring(flipperFloodOnly) .. "|" .. tostring(AM.region and AM.region.lastFullScan or 0)
        if not flipperCache or flipperCacheKey ~= cacheKey then
            flipperCache = (AM.Stats and AM.Stats.GetFlipperOpportunities)
                and AM.Stats.GetFlipperOpportunities({ matsOnly = flipperMatsOnly, requireFlood = flipperFloodOnly }) or {}
            flipperCacheKey = cacheKey
        end
        local deals = flipperCache
        if p._flipMatsBtn then
            p._flipMatsBtn._label:SetText(flipperMatsOnly and "MATS" or "ALL")
            p._flipMatsBtn:SetActive(flipperMatsOnly)
        end
        if p._flipFloodBtn then
            p._flipFloodBtn._label:SetText(flipperFloodOnly and "FLOODED" or "ALL DIPS")
            p._flipFloodBtn:SetActive(flipperFloodOnly)
        end
        if p._flipCountLbl then
            p._flipCountLbl:SetText(string.format("%d deal%s", #deals, (#deals == 1) and "" or "s"))
        end

        local ahOpen = AM.Scanner and AM.Scanner.GetStatus().ahOpen
        local rowH = 58
        for i, d in ipairs(deals) do
            flipByID[d.id] = d
            local r = p._flipRows[i]
            if not r then
                r = CreateFrame("Button", nil, p._wlContent, "BackdropTemplate")
                r:SetSize(206, rowH)
                r._ico = r:CreateTexture(nil, "ARTWORK")
                r._ico:SetSize(22, 22)
                r._ico:SetPoint("TOPLEFT", 6, -6)
                r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._name:SetPoint("TOPLEFT", r._ico, "TOPRIGHT", 6, 0)
                r._name:SetPoint("RIGHT", r, "RIGHT", -52, 0)
                r._name:SetJustifyH("LEFT")
                r._name:SetWordWrap(false)
                r._name:SetHeight(13)
                r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._roi = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._roi:SetPoint("TOPRIGHT", -6, -6)
                r._roi:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
                r._prices = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._prices:SetPoint("TOPLEFT", r._name, "BOTTOMLEFT", 0, -2)
                r._prices:SetPoint("RIGHT", r, "RIGHT", -6, 0)
                r._prices:SetJustifyH("LEFT")
                r._prices:SetWordWrap(false)
                r._prices:SetHeight(12)
                r._prices:SetFont(STANDARD_TEXT_FONT, 9, "")
                r._meta = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._meta:SetPoint("BOTTOMLEFT", 6, 6)
                r._meta:SetPoint("RIGHT", r, "RIGHT", -48, 0)
                r._meta:SetJustifyH("LEFT")
                r._meta:SetWordWrap(false)
                r._meta:SetHeight(12)
                r._meta:SetFont(STANDARD_TEXT_FONT, 9, "")
                r._find = makeButton(r, "Find", 38, 16, nil)
                r._find:SetPoint("BOTTOMRIGHT", -5, 4)
                r._find._label:SetFont(STANDARD_TEXT_FONT, 8, "")
                p._flipRows[i] = r
            end

            local isSel = (selectedKey == d.id)
            local borderCol = isSel and COLORS.cyan or ((d.confidence == "HIGH") and COLORS.emerald or COLORS.border)
            styleBox(r, isSel and COLORS.panelHi or COLORS.bg, borderCol)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * (rowH + 4))
            r._ico:SetTexture(d.icon or AM.Core.GetItemIcon(d.id))
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(d.name)

            local rc = (d.netRoiPct >= 40) and COLORS.amber or COLORS.emerald
            r._roi:SetTextColor(rc[1], rc[2], rc[3], 1)
            r._roi:SetText(string.format("+%.0f%%", d.netRoiPct))

            r._prices:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._prices:SetText(string.format("%s -> %s (%.0f%%)",
                AM.Core.FormatGold(d.min, true), AM.Core.FormatGold(d.median, true), d.deltaPct))

            local supStr = d.supplyMult and string.format("%.1fx flood", d.supplyMult) or ("x" .. AM.Core.FormatQty(d.qty))
            local velTag = ""
            if d.velTier == "FAST" then
                velTag = "|cff34d399FAST|r · "
            elseif d.velTier == "MED" then
                velTag = "|cff38bdf8MED|r · "
            elseif d.velTier == "SLOW" then
                velTag = "|cfff59e0bSLOW|r · "
            end
            local mc = (d.confidence == "HIGH") and COLORS.emerald or COLORS.cyan
            r._meta:SetTextColor(mc[1], mc[2], mc[3], 1)
            r._meta:SetText(string.format("%s%s · %d/%d bnc", velTag, supStr, d.rebounds, d.dips))

            r._find:SetActive(ahOpen)
            r._find:SetScript("OnClick", function()
                if d.name and AM.Core and AM.Core.SearchAHItem then
                    local ok, msg = AM.Core.SearchAHItem(d.name)
                    if not ok and msg then
                        print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
                    end
                end
            end)

            r:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(d.name .. "  (Flip Candidate)", 0.20, 0.83, 0.60)
                GameTooltip:AddDoubleLine("Buy Now (Cheapest AH):", AM.Core.FormatGold(d.min), 0.85, 0.90, 0.95, 0.22, 0.74, 0.97)
                GameTooltip:AddDoubleLine("Typical Rebound Price:", AM.Core.FormatGold(d.median) .. string.format(" (%.0f%% discount)", d.deltaPct), 0.85, 0.90, 0.95, 0.96, 0.62, 0.04)
                GameTooltip:AddDoubleLine("Est. Net Profit (after 5%):", "+" .. AM.Core.FormatGold(d.netGain) .. string.format("/ea (+%.0f%% ROI)", d.netRoiPct), 0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine("Market Depth:", string.format("%s listed across %d sellers", AM.Core.FormatQty(d.qty), d.listings), 0.75, 0.82, 0.90, 0.89, 0.91, 0.94)
                if d.velTier then
                    local vr, vg, vb = (d.velTier == "FAST") and 0.20 or ((d.velTier == "MED") and 0.22 or 0.96),
                        (d.velTier == "FAST") and 0.83 or ((d.velTier == "MED") and 0.74 or 0.62),
                        (d.velTier == "FAST") and 0.60 or ((d.velTier == "MED") and 0.97 or 0.04)
                    GameTooltip:AddDoubleLine("Supply Burn (Velocity):",
                        string.format("%s (%.0f%%/scan · ~%su/scan)", d.velTier, d.burnPct or 0, AM.Core.FormatQty(math.floor((d.avgDropUnits or 0) + 0.5))),
                        0.75, 0.82, 0.90, vr, vg, vb)
                end
                if d.supplyMult then
                    GameTooltip:AddDoubleLine("Supply vs Typical:", string.format("%.2fx normal (overflooded)", d.supplyMult), 0.75, 0.82, 0.90, 0.96, 0.62, 0.04)
                end
                GameTooltip:AddDoubleLine("Proven Rebounds:", string.format("%d of %d dips bounced (%d scans · %s)", d.rebounds, d.dips, d.samples, d.confidence), 0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Click row to inspect price chart · Click Find at AH to open.", 0.55, 0.65, 0.75, true)
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            r:SetScript("OnClick", function()
                if p._alertPop then p._alertPop:Hide() end
                if AM.Core and AM.Core.SeedHistoryFromRealmStats then
                    AM.Core.SeedHistoryFromRealmStats(d.id)
                end
                selectedKey = d.id
                marketLens = "BUY"
                UI.Refresh()
            end)
            r:Show()
        end
        p._wlContent:SetHeight(math.max(1, #deals * (rowH + 4)))
    elseif isEssMode then
        -- Resolve target character level & class for Essentials scaling
        local chars = (AM.Gear and AM.Gear.GetAvailableCharacters) and AM.Gear.GetAvailableCharacters() or {}
        local selChar = chars[1]
        if essentialsTargetChar then
            for _, ch in ipairs(chars) do
                if ch.name == essentialsTargetChar then selChar = ch; break end
            end
        end
        local eName = (selChar and selChar.name) or "You"
        local eLvl = (selChar and selChar.level) or ((UnitLevel and UnitLevel("player")) or 1)
        local eClass = (selChar and selChar.classFile) or nil
        if p._essCharBtn then
            p._essCharBtn._label:SetText(string.format("For: %s (L%d)", eName, eLvl))
            p._essCharBtn:SetActive(selChar and (not selChar.isCurrent))
        end
        local ahOpen = AM.Scanner and AM.Scanner.GetStatus().ahOpen
        if p._essScanBtn then p._essScanBtn:SetActive(ahOpen) end

        local essList = (AM.Core and AM.Core.GetEssentialsForCharacter) and AM.Core.GetEssentialsForCharacter(eLvl, eClass) or {}
        p._lastEssentials = essList
        local pb = AM.Scanner and AM.Scanner.GetPendingBuy and AM.Scanner.GetPendingBuy() or nil

        local rowH = 68
        for i, item in ipairs(essList) do
            essByID[item.id] = item
            local r = p._essRows[i]
            if not r then
                r = CreateFrame("Button", nil, p._wlContent, "BackdropTemplate")
                r:SetSize(206, rowH)
                r._ico = r:CreateTexture(nil, "ARTWORK")
                r._ico:SetSize(24, 24)
                r._ico:SetPoint("TOPLEFT", 6, -6)
                r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._name:SetPoint("TOPLEFT", r._ico, "TOPRIGHT", 6, 0)
                r._name:SetPoint("RIGHT", r, "RIGHT", -6, 0)
                r._name:SetJustifyH("LEFT")
                r._name:SetWordWrap(false)
                r._name:SetHeight(13)
                r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._meta = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._meta:SetPoint("TOPLEFT", r._name, "BOTTOMLEFT", 0, -2)
                r._meta:SetPoint("RIGHT", r, "RIGHT", -6, 0)
                r._meta:SetJustifyH("LEFT")
                r._meta:SetWordWrap(false)
                r._meta:SetHeight(12)
                r._meta:SetFont(STANDARD_TEXT_FONT, 9, "")
                r._note = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._note:SetPoint("BOTTOMLEFT", 6, 8)
                r._note:SetPoint("RIGHT", r, "RIGHT", -96, 0)
                r._note:SetJustifyH("LEFT")
                r._note:SetWordWrap(false)
                r._note:SetHeight(12)
                r._note:SetFont(STANDARD_TEXT_FONT, 9, "")
                r._buy = makeButton(r, "Quote", 72, 20, nil)
                r._buy:SetPoint("BOTTOMRIGHT", -6, 5)
                r._cancel = makeButton(r, "×", 18, 20, function()
                    if AM.Scanner and AM.Scanner.CancelPendingBuy then AM.Scanner.CancelPendingBuy() end
                end)
                r._cancel:SetPoint("RIGHT", r._buy, "LEFT", -3, 0)
                r._cancel:Hide()
                p._essRows[i] = r
            end

            local isSel = (selectedKey == item.id)
            local isThisPB = pb and pb.itemID == item.id and pb.qty == item.stack
            local borderCol = isSel and COLORS.cyan or (item.vendorTrap and COLORS.amber or COLORS.border)
            styleBox(r, isSel and COLORS.panelHi or COLORS.bg, borderCol)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * (rowH + 4))
            r._ico:SetTexture(item.icon)
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(item.name)

            local bagCol = (item.inBags == 0) and "|cfff87171" or ((item.inBags < item.stack) and "|cfff59e0b" or "|cff34d399")
            local costStr = item.stackPrice and AM.Core.FormatGold(item.stackPrice, true) or "unscanned"
            r._meta:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._meta:SetText(string.format("%sBags:%d|r · x%d: %s", bagCol, item.inBags or 0, item.stack, costStr))

            if item.vendorTrap then
                r._note:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                r._note:SetText("Innkeeper: " .. AM.Core.FormatGold(item.vendorStack, true))
            elseif item.vendorStack then
                r._note:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
                r._note:SetText("Vendor: " .. AM.Core.FormatGold(item.vendorStack, true))
            else
                local esum = AM.Stats and AM.Stats.GetItemMarketSummary and AM.Stats.GetItemMarketSummary(item.id)
                if esum and esum.deltaPct then
                    local nc = (esum.deltaPct <= -10) and COLORS.emerald or ((esum.deltaPct >= 15) and COLORS.crimson or COLORS.muted)
                    r._note:SetTextColor(nc[1], nc[2], nc[3], 1)
                    r._note:SetText(string.format("%+.0f%% vs typ", esum.deltaPct))
                else
                    r._note:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                    r._note:SetText(item.cat)
                end
            end

            r._cancel:Hide()
            if not ahOpen then
                r._buy:SetWidth(72)
                r._buy._label:SetText("AH Closed")
                r._buy:SetActive(false)
                r._buy._label:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                r._buy:SetScript("OnClick", function()
                    print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House to quote or open Essentials.")
                end)
            elseif isThisPB and pb.status == "SEARCHING" then
                r._buy:SetWidth(72)
                r._buy._label:SetText("Quoting...")
                r._buy:SetActive(true)
                r._buy:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
                r._buy._label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
                r._buy:SetScript("OnClick", nil)
            elseif isThisPB and pb.status == "QUOTED" then
                r._buy:SetWidth(76)
                r._buy._label:SetText("AH: " .. AM.Core.FormatGold(pb.totalPrice, true))
                r._buy:SetActive(true)
                r._buy:SetBackdropColor(0.08, 0.24, 0.17, 1)
                r._buy:SetBackdropBorderColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
                r._buy._label:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
                r._cancel:Show()
                r._buy:SetScript("OnClick", function()
                    if AM.Scanner and AM.Scanner.OpenEssentialInAH then
                        AM.Scanner.OpenEssentialInAH(item.name)
                    end
                end)
            else
                r._buy:SetWidth(72)
                r._buy._label:SetText("Quote x" .. item.stack)
                r._buy:SetActive(false)
                r._buy:SetScript("OnClick", function()
                    if AM.Scanner and AM.Scanner.StartEssentialQuote then
                        AM.Scanner.StartEssentialQuote(item.id, item.stack, item.name)
                    end
                end)
            end

            r:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(item.name .. " (x" .. item.stack .. " stack)", 0.22, 0.74, 0.97)
                GameTooltip:AddDoubleLine("In Your Bags:", tostring(item.inBags or 0), 0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
                if isThisPB and pb.status == "QUOTED" and pb.totalPrice then
                    GameTooltip:AddDoubleLine("Live AH Stack:", AM.Core.FormatGold(pb.totalPrice) .. " (" .. AM.Core.FormatQty(pb.avail or 0) .. " listed)", 0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
                elseif item.stackPrice then
                    GameTooltip:AddDoubleLine("Est. AH Stack:", AM.Core.FormatGold(item.stackPrice), 0.85, 0.90, 0.95, 0.22, 0.74, 0.97)
                end
                if item.vendorStack then
                    local vc = item.vendorTrap and { 0.96, 0.62, 0.04 } or { 0.20, 0.83, 0.60 }
                    GameTooltip:AddDoubleLine("Innkeeper Stack:", AM.Core.FormatGold(item.vendorStack), 0.85, 0.90, 0.95, vc[1], vc[2], vc[3])
                    if item.vendorTrap and item.stackPrice then
                        GameTooltip:AddLine(string.format("Warning: AH is +%s pricier than an Innkeeper!", AM.Core.FormatGold(item.stackPrice - item.vendorStack, true)), 0.96, 0.62, 0.04, true)
                    end
                end
                GameTooltip:AddLine("Click row for chart · Quote xN for live total, then click AH to open in WoW's Auction House.", 0.55, 0.65, 0.75, true)
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            r:SetScript("OnClick", function()
                if p._alertPop then p._alertPop:Hide() end
                if AM.Core and AM.Core.SeedHistoryFromRealmStats then
                    AM.Core.SeedHistoryFromRealmStats(item.id)
                end
                selectedKey = item.id
                marketLens = "BUY"
                UI.Refresh()
            end)
            r:Show()
        end
        p._wlContent:SetHeight(math.max(1, #essList * (rowH + 4)))
    else
        for i, entry in ipairs(wl) do
            local r = p._wlRows[i]
            if not r then
                r = CreateFrame("Button", nil, p._wlContent, "BackdropTemplate")
                r:SetSize(206, 38)
                r._ico = r:CreateTexture(nil, "ARTWORK")
                r._ico:SetSize(22, 22)
                r._ico:SetPoint("LEFT", 5, 0)
                r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._name:SetPoint("TOPLEFT", r._ico, "TOPRIGHT", 6, 2)
                r._name:SetPoint("RIGHT", r, "RIGHT", -56, 0)
                r._name:SetJustifyH("LEFT")
                r._name:SetWordWrap(false)
                r._name:SetHeight(14)
                r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._price:SetPoint("BOTTOMLEFT", r._ico, "BOTTOMRIGHT", 6, -2)
                r._price:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._price:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                r._badge = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._badge:SetPoint("TOPRIGHT", -22, -5)
                r._badge:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
                r._del = CreateFrame("Button", nil, r)
                r._del:SetSize(16, 16)
                r._del:SetPoint("TOPRIGHT", -3, -3)
                local dt = r._del:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                dt:SetPoint("CENTER")
                dt:SetTextColor(0.6, 0.35, 0.35, 0.9)
                dt:SetText("×")
                r._find = makeButton(r, "Find", 38, 15, nil)
                r._find:SetPoint("BOTTOMRIGHT", -4, 3)
                r._find._label:SetFont(STANDARD_TEXT_FONT, 8, "")
                p._wlRows[i] = r
            end

            local hist = AM.Core.GetHistory(entry.id)
            local an = AM.Stats.Analyze(hist, horizon, minSamples)
            local isSel = (selectedKey == entry.id)
            local ahOpenNow = AM.Scanner and AM.Scanner.GetStatus().ahOpen

            styleBox(r, isSel and COLORS.panelHi or COLORS.bg, isSel and COLORS.cyan or COLORS.border)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 41)
            r._ico:SetTexture(entry.icon or AM.Core.GetItemIcon(entry.id))
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(entry.name or ("Item #" .. entry.id))
            r._price:SetText(an.current and AM.Core.FormatGold(an.current, true) or "unscanned")
            local isBuyLens = (marketLens == "BUY")
            local effTgt = AM.Core.GetEffectiveWatchTarget(entry, an.median)
            local hitTarget = (effTgt and effTgt > 0 and an.current and an.current > 0 and an.current <= effTgt)
            local bc = hitTarget and COLORS.amber or (isBuyLens and (an.buyColor or an.color) or an.color)
            local bTxt = hitTarget and "DEAL!" or (isBuyLens and (an.buyCode or an.verdictCode) or (an.isBait and "BAIT" or an.verdictCode))
            r._badge:SetTextColor(bc[1], bc[2], bc[3], 1)
            r._badge:SetText(bTxt)
            r:SetScript("OnClick", function()
                if p._alertPop then p._alertPop:Hide() end
                selectedKey = entry.id
                UI.Refresh()
            end)
            r._del:SetScript("OnClick", function() AM.Core.RemoveWatchItem(entry.id) end)
            r._find:SetActive(ahOpenNow)
            r._find:SetScript("OnClick", function()
                local nm = entry.name
                if nm and nm ~= "" and AM.Core and AM.Core.SearchAHItem then
                    local ok, msg = AM.Core.SearchAHItem(nm)
                    if not ok and msg then
                        print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
                    end
                end
            end)
            r:Show()
        end
        p._wlContent:SetHeight(math.max(1, #wl * 41))
    end

    local isIndex = (selectedKey == AM.INDEX_KEY)
    local hist = AM.Core.GetHistory(selectedKey)
    local an = AM.Stats.Analyze(hist, horizon, minSamples)
    p._lastAnalysis = an

    if isIndex then
        p._selectedItemName = nil
        p._itemIcon:SetTexture(133784)
        p._itemTitle:SetText("Gathering Basket Index (Base 100)")
        p._itemSub:SetText(an.current and string.format("Index: %.1f  ·  %d composite points  ·  Equal-weighted watchlist", an.current, an.nTotal) or "Track items & scan AH to build your basket index")
        if p._alertBtn then p._alertBtn:Hide() end
        if p._findBtn then p._findBtn:Hide() end
        if p._alertPop then p._alertPop:Hide() end
    else
        local entry = AM.region.watchlist[selectedKey]
        local essItem = essByID[selectedKey]
        local flipItem = flipByID[selectedKey]
        local deItem = deByID[selectedKey]
        local cName, _, _, cIcon
        if (not entry) and AM.Core and AM.Core.GetCachedItemBasic then
            cName, _, _, cIcon = AM.Core.GetCachedItemBasic(selectedKey)
        end
        local dispName = (entry and entry.name) or (essItem and essItem.name) or (flipItem and flipItem.name) or (deItem and deItem.name) or cName or ("Item #" .. tostring(selectedKey))
        p._selectedItemName = dispName
        p._itemIcon:SetTexture((entry and entry.icon) or (essItem and essItem.icon) or (flipItem and flipItem.icon) or (deItem and deItem.icon) or cIcon or AM.Core.GetItemIcon(selectedKey))
        p._itemTitle:SetText(dispName)
        local curStr = an.current and AM.Core.FormatGold(an.current) or "--"
        local qtyStr = an.supplyCur and (AM.Core.FormatQty(an.supplyCur) .. " listed") or "no scans yet"
        p._itemSub:SetText(string.format("Cheapest AH: %s   ·   %s   ·   ID %d", curStr, qtyStr, selectedKey))
        if p._findBtn then
            p._findBtn:Show()
            p._findBtn:SetActive(AM.Scanner and AM.Scanner.GetStatus().ahOpen)
        end
        if p._alertBtn then
            p._alertBtn:Show()
            local effTgt, tgtLbl = AM.Core.GetEffectiveWatchTarget(entry, an.median)
            if tgtLbl then
                local hit = (effTgt and effTgt > 0 and an.current and an.current > 0 and an.current <= effTgt)
                p._alertBtn._label:SetText((hit and "DEAL <= " or "Alert <= ") .. tgtLbl)
                p._alertBtn:SetActive(true)
                if hit then
                    p._alertBtn:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                    p._alertBtn._label:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                end
            else
                p._alertBtn._label:SetText("+ Deal Alert")
                p._alertBtn:SetActive(false)
            end
        end
        if openAlertPopupOnRefresh and p._alertPop and p._alertBtn then
            openAlertPopupOnRefresh = false
            local prefill = ""
            if entry and type(entry.targetPct) == "number" and entry.targetPct < 0 then
                prefill = string.format("%.0f%%", entry.targetPct)
            elseif entry and entry.targetBuy and entry.targetBuy > 0 then
                prefill = AM.Core.FormatGold(entry.targetBuy)
            end
            p._alertPop._box:SetText(prefill)
            p._alertPop:ClearAllPoints()
            p._alertPop:SetPoint("TOPRIGHT", p._alertBtn, "BOTTOMRIGHT", 0, -4)
            p._alertPop:Show()
            p._alertPop._box:SetFocus()
        end
    end

    if p._buyLensBtn then p._buyLensBtn:SetActive(marketLens == "BUY") end
    if p._sellLensBtn then p._sellLensBtn:SetActive(marketLens == "SELL") end
    local isBuyLens = (marketLens == "BUY") and (not isIndex)
    local vColor = isBuyLens and (an.buyColor or an.color) or an.color
    local vText = isBuyLens and (an.buyVerdict or an.verdict) or an.verdict
    local tgtSuffix = (not isIndex and an.buyTarget) and ("  ·  Bargain Target: " .. AM.Core.FormatGold(an.buyTarget, true)) or ""
    p._baroVerdict:SetTextColor(vColor[1], vColor[2], vColor[3], 1)
    p._baroVerdict:SetText((not isBuyLens and an.isBait) and (vText .. "  |cfff59e0b[BAIT LISTING DETECTED]|r") or vText)
    p._baroReceipt:SetText((an.receipt or "") .. tgtSuffix)
    p._baro:SetBackdropBorderColor(vColor[1], vColor[2], vColor[3], 0.65)

    if an.median then
        local fmtV = isIndex and function(v) return string.format("%.1f", v) end or function(v) return AM.Core.FormatGold(v, true) end
        p._cards[1]._val:SetText(string.format("Low:     %s\nTypical: %s\nHigh:    %s", fmtV(an.p10), fmtV(an.median), fmtV(an.p90)))
    else
        p._cards[1]._val:SetText("Awaiting scans")
    end

    if isIndex then
        p._cards[2]._val:SetText("Composite index\nacross tracked\nitems")
        local lp = AM.region.macroPulses and AM.region.macroPulses[#AM.region.macroPulses]
        if lp then
            p._cards[3]._val:SetText(string.format("Realm AH:\n%s listings\n%s items", AM.Core.FormatQty(lp.auctions), AM.Core.FormatQty(lp.items)))
        else
            p._cards[3]._val:SetText("Run FULL AH\nfor realm-wide\nvolume pulse")
        end
    elseif an.latest then
        local vel = AM.Stats and AM.Stats.GetSupplyVelocity and AM.Stats.GetSupplyVelocity(selectedKey)
        local burnStr = ""
        if vel and vel.tier then
            local bHex = (vel.tier == "FAST") and "|cff34d399" or ((vel.tier == "MED") and "|cff38bdf8" or "|cfff59e0b")
            burnStr = " · Burn: " .. bHex .. vel.tier .. "|r"
        end
        p._cards[2]._val:SetText(string.format("Mid Book: %s\nNear Floor: %s\nDepth: %s%s",
            AM.Core.FormatGold(an.latest.med or an.latest.min, true),
            AM.Core.FormatQty(an.latest.top5Qty or 0),
            an.liquidity or "THIN",
            burnStr))
        local sr = an.supplyRatio and string.format("%.2fx typical", an.supplyRatio) or "--"
        local vol = an.volPct and string.format("Swing: %.0f%%", an.volPct) or "Swing: --"
        p._cards[3]._val:SetText(string.format("Listed: %s\n%s\n%s", AM.Core.FormatQty(an.supplyCur), sr, vol))
    else
        p._cards[2]._val:SetText("Awaiting scans")
        p._cards[3]._val:SetText("Awaiting scans")
    end

    local tideLines = {}
    if an.bestTod then
        table.insert(tideLines, string.format("Peak: |cff34d399%s|r (%+.0f%%)", an.bestTod, an.bestTodDelta or 0))
        table.insert(tideLines, string.format("Dip:  |cff38bdf8%s|r (%+.0f%%)", an.worstTod or "--", an.worstTodDelta or 0))
    else
        table.insert(tideLines, string.format("Tide: cal (%d/2 blk)", an.todQualified or 0))
    end
    if an.bestDay then
        table.insert(tideLines, string.format("Day: %s%+.0f%%/%s%+.0f%%",
            an.bestDay, an.bestDayDelta or 0, an.worstDay or "--", an.worstDayDelta or 0))
    else
        table.insert(tideLines, string.format("Day:  cal (%d/4 days)", an.distinctDays or 0))
    end
    p._cards[4]._val:SetText(table.concat(tideLines, "\n"))

    p._chart:SetData(an, isIndex)
end

local function refreshSell(p)
    local dur = AM.settings.sellDuration or 2
    local skipBait = AM.settings.skipBait and true or false
    local minFloorPct = AM.settings.minFloorPct or 0
    local ignored = AM.settings.ignoredSell or {}
    p._baitBtn._label:SetText(skipBait and "SKIP BAIT: ON" or "SKIP BAIT: OFF")
    p._baitBtn:SetActive(skipBait)
    p._floorBtn._label:SetText(minFloorPct > 0 and ("FLOOR: " .. minFloorPct .. "%") or "FLOOR: OFF")
    p._floorBtn:SetActive(minFloorPct > 0)
    for d, b in pairs(p._durBtns) do b:SetActive(d == dur) end

    local allItems = AM.Core.GetSellableBagItems()
    local items = {}
    local hiddenCount = 0
    for _, it in ipairs(allItems) do
        if ignored[it.id] then
            hiddenCount = hiddenCount + 1
            if showIgnoredSell then table.insert(items, it) end
        else
            table.insert(items, it)
        end
    end
    p._hidBtn._label:SetText("HIDDEN: " .. hiddenCount)
    p._hidBtn:SetActive(showIgnoredSell)
    if AM.Logistics and AM.Logistics.GetBagFutureGains and p._info then
        local g = AM.Logistics.GetBagFutureGains()
        p._info:SetText("FUTURE GAINS: |cff34d399+" .. AM.Core.FormatGold(g.total, true) .. "|r  |cff64748b(AH " .. AM.Core.FormatGold(g.ahTotal, true) .. " · NPC " .. AM.Core.FormatGold(g.vendorTotal, true) .. ")|r")
    end

    local rowW = math.max(660, (p._scroll:GetWidth() or 760) - 6)
    p._content:SetWidth(rowW)

    -- Pre-evaluate and sort: highest % above median at top -> CAL -> depressed -> VENDOR FLOOR -> hidden
    local evalRows = {}
    for _, item in ipairs(items) do
        local isIgn = ignored[item.id] and true or false
        local hist = AM.Core.GetHistory(item.id)
        local an = AM.Stats.Analyze(hist, AM.settings.horizonDays or 14, AM.settings.minSamples or 5)
        local ev = AM.Stats.EvaluateSell(item, an, skipBait, minFloorPct)
        local tier, score = 2, (ev.listPrice or 0)
        if isIgn then
            tier, score = 5, (ev.deltaPct or -9999)
        elseif ev.vendorFloor then
            tier, score = 4, (ev.deltaPct or -9999)
        elseif ev.deltaPct ~= nil then
            if ev.deltaPct >= 0 then
                tier, score = 1, ev.deltaPct
            else
                tier, score = 3, ev.deltaPct
            end
        end
        table.insert(evalRows, { item = item, ev = ev, isIgn = isIgn, tier = tier, score = score })
    end
    table.sort(evalRows, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.score ~= b.score then return a.score > b.score end
        return (a.item.name or ""):lower() < (b.item.name or ""):lower()
    end)

    for _, r in ipairs(p._rows) do r:Hide() end
    for i, rowData in ipairs(evalRows) do
        local item, ev, isIgn = rowData.item, rowData.ev, rowData.isIgn
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetHeight(34)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(22, 22)
            r._ico:SetPoint("LEFT", 6, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetJustifyH("LEFT")
            r._name:SetFont(STANDARD_TEXT_FONT, 11, "")
            r._qty = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._qty:SetPoint("RIGHT", r, "RIGHT", -352, 0)
            r._qty:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._qty:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._price:SetPoint("RIGHT", r, "RIGHT", -246, 0)
            r._price:SetFont(STANDARD_TEXT_FONT, 11, "")
            r._trend = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._trend:SetPoint("RIGHT", r, "RIGHT", -156, 0)
            r._trend:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
            r._guard = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._guard:SetPoint("RIGHT", r, "RIGHT", -96, 0)
            r._guard:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
            r._ignBtn = makeButton(r, "×", 20, 22, nil)
            r._ignBtn:SetPoint("RIGHT", -6, 0)
            r._listBtn = makeButton(r, "List", 62, 22, nil)
            r._listBtn:SetPoint("RIGHT", r._ignBtn, "LEFT", -4, 0)
            p._rows[i] = r
        end

        r:SetWidth(rowW)
        styleBox(r, COLORS.bg, isIgn and COLORS.amber or COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 37)
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetItemByID then
                GameTooltip:SetItemByID(item.id)
            else
                GameTooltip:SetHyperlink("item:" .. tostring(item.id))
            end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r._ico:SetTexture(item.icon)
        local expCount = (AM.Ledger and AM.Ledger.GetExpiredCount) and AM.Ledger.GetExpiredCount(item.name) or 0
        local expTag = ""
        if expCount > 0 then
            local ec = (expCount >= 3) and "|cfff87171" or "|cfff59e0b"
            expTag = "  " .. ec .. "[EXP x" .. expCount .. "]|r"
        end
        local deTag = ""
        if ev.shouldDE and ev.deInfo and ev.deInfo.netEV then
            deTag = "  |cffd946ef[DE ~" .. AM.Core.FormatGold(ev.deInfo.netEV, true) .. "]|r"
        end
        r._name:SetTextColor(isIgn and COLORS.muted[1] or COLORS.text[1], isIgn and COLORS.muted[2] or COLORS.text[2], isIgn and COLORS.muted[3] or COLORS.text[3], 1)
        r._name:SetText((isIgn and (item.name .. " |cff64748b(hidden)|r") or item.name) .. deTag .. expTag)
        r._qty:SetText("x" .. item.totalQty)
        r._price:SetTextColor(ev.belowFloor and COLORS.amber[1] or COLORS.cyan[1], ev.belowFloor and COLORS.amber[2] or COLORS.cyan[2], ev.belowFloor and COLORS.amber[3] or COLORS.cyan[3], 1)
        r._price:SetText(ev.listPrice and AM.Core.FormatGold(ev.listPrice) or "-- (scan)")
        r._trend:SetTextColor(ev.trendColor[1], ev.trendColor[2], ev.trendColor[3], 1)
        r._trend:SetText(ev.trendIcon .. " " .. ev.trendText)

        if ev.shouldDE then
            r._guard:SetTextColor(0.85, 0.27, 0.94, 1)
            r._guard:SetText("DE")
            r._listBtn._label:SetText(ev.listPrice and "List" or "Scan")
            r._listBtn:SetActive(false)
        elseif ev.vendorFloor then
            r._guard:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            r._guard:SetText("VENDOR")
            r._listBtn._label:SetText("Vendor?")
            r._listBtn:SetActive(false)
        elseif ev.belowFloor then
            r._guard:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            r._guard:SetText("FLOOR")
            r._listBtn._label:SetText("List")
            r._listBtn:SetActive(true)
        elseif ev.isBait then
            r._guard:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            r._guard:SetText("BAIT")
            r._listBtn._label:SetText("List")
            r._listBtn:SetActive(true)
        else
            r._guard:SetText("")
            r._listBtn._label:SetText(ev.listPrice and "List" or "Scan")
            r._listBtn:SetActive(ev.listPrice ~= nil)
        end

        r._ignBtn._label:SetText(isIgn and "+" or "×")
        r._ignBtn:SetScript("OnClick", function()
            AM.Core.ToggleIgnoreSell(item.id)
        end)
        r._listBtn:SetScript("OnClick", function()
            if not ev.listPrice then
                AM.Scanner.ScanSingle(item.id)
                return
            end
            local ok, msg = AM.Core.PostBagItem(item, ev.listPrice, dur)
            print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
        end)
        r:Show()
    end
    p._content:SetHeight(math.max(1, #evalRows * 37))
end

local function refreshLedger(p)
    local isMobs = (ledgerView == "MOBS")
    local isFarm = (ledgerView == "FARM")
    local isAuc  = (not isMobs) and (not isFarm)
    p._aucBtn:SetActive(isAuc)
    p._mobBtn:SetActive(isMobs)
    p._farmBtn:SetActive(isFarm)
    p._charBtn:SetShown(isAuc)
    for _, b in pairs(p._hBtns) do b:SetShown(isAuc) end
    p._mobFilterBtn:SetShown(isMobs)
    p._sessBtn:SetShown(isFarm)

    local rowW = math.max(660, (p._scroll:GetWidth() or 760) - 6)
    p._content:SetWidth(rowW)

    if isFarm then
        local active = AM.MobLoot and AM.MobLoot.GetActiveSessionStats()
        local nData = (AM.MobLoot and AM.MobLoot.GetRankedNodes) and AM.MobLoot.GetRankedNodes() or { nodes = {}, totalTypes = 0, totalVeins = 0, bestEV = 0 }
        local sessions = (AM.region and AM.region.farmSessions) or {}

        p._subLbl:SetText("Mining/Herb EV per vein & timed Farm Gold/Hour sessions")
        p._sessBtn._label:SetText(active and "STOP & SAVE" or "START SESSION")
        p._sessBtn:SetActive(active ~= nil)
        p._chart:Hide()
        p._scroll:ClearAllPoints()
        p._scroll:SetPoint("TOPLEFT", p._kpiStrip, "BOTTOMLEFT", 0, -8)
        p._scroll:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)

        p._kpis[1]._title:SetText("FARM SESSION")
        if active then
            p._kpis[1]._val:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            p._kpis[1]._val:SetText("LIVE · " .. active.elapsedStr)
        else
            p._kpis[1]._val:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            p._kpis[1]._val:SetText("IDLE (/am farm)")
        end

        p._kpis[2]._title:SetText(active and "LIVE GOLD / HR" or "LAST SESSION G/HR")
        local gph = active and active.goldPerHour or (sessions[1] and sessions[1].goldPerHour) or 0
        p._kpis[2]._val:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        p._kpis[2]._val:SetText(gph > 0 and ("~" .. AM.Core.FormatGold(gph, true) .. "/hr") or "--")

        p._kpis[3]._title:SetText("NODES TRACKED")
        p._kpis[3]._val:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        p._kpis[3]._val:SetText(string.format("%d (%d veins)", nData.totalTypes, nData.totalVeins))

        p._kpis[4]._title:SetText("BEST NODE / VEIN")
        p._kpis[4]._val:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        p._kpis[4]._val:SetText(nData.bestEV > 0 and ("~" .. AM.Core.FormatGold(nData.bestEV, true)) or "--")

        -- Build unified display list: Active Session (if running) + Nodes + Saved Sessions
        local lines = {}
        if active then
            table.insert(lines, {
                isLive = true,
                left = string.format("|cff34d399LIVE|r  %s  |cff64748b(%s · %d kills, %d veins · +%s)|r",
                    active.zone, active.elapsedStr, active.kills, active.veins, AM.Core.FormatGold(active.totalVal, true)),
                right = "~" .. AM.Core.FormatGold(active.goldPerHour, true) .. " / hr",
                color = COLORS.emerald,
            })
        end
        table.insert(lines, { isHeader = true, left = "GATHERING NODES  |cff64748b(Observed ore & herb value per vein)|r", right = "" })
        if #nData.nodes == 0 then
            table.insert(lines, { isMuted = true, left = "  No veins or herbs logged yet — mine a node to start tracking.", right = "" })
        else
            for idx, nd in ipairs(nData.nodes) do
                local topStr = ""
                if nd.topDrops and nd.topDrops[1] then
                    topStr = string.format("  |cff64748b· Top: %s (%.0f%%)|r", nd.topDrops[1].name, nd.topDrops[1].ratePct)
                end
                local zStr = (nd.zone and nd.zone ~= "") and (" |cff64748b(" .. nd.zone .. ")|r") or ""
                table.insert(lines, {
                    left = string.format("|cff64748b#%d|r  %s%s  [|cff38bdf8%d veins|r]%s", idx, nd.name, zStr, nd.veins, topStr),
                    right = "~" .. AM.Core.FormatGold(nd.evPerVein, true) .. " / vein",
                    color = COLORS.emerald,
                })
            end
        end
        table.insert(lines, { isHeader = true, left = "SAVED FARM SESSIONS  |cff64748b(Click START SESSION before a cave run)|r", right = "" })
        if #sessions == 0 then
            table.insert(lines, { isMuted = true, left = "  No saved farm sessions yet — click START SESSION or type /am farm.", right = "" })
        else
            for sIdx, s in ipairs(sessions) do
                table.insert(lines, {
                    left = string.format("|cff64748b%s|r  %s  |cff64748b(%s · %d kills, %d veins · +%s)|r",
                        AM.Core.FormatTimeShort(s.t), s.zone or "?", AM.MobLoot.FormatDuration(s.elapsed), s.kills or 0, s.veins or 0, AM.Core.FormatGold(s.totalVal or 0, true)),
                    right = "~" .. AM.Core.FormatGold(s.goldPerHour or 0, true) .. " / hr",
                    color = COLORS.cyan,
                    delSession = sIdx,
                })
            end
        end

        for _, r in ipairs(p._rows) do r:Hide() end
        local shown = math.min(#lines, 80)
        for i = 1, shown do
            local ln = lines[i]
            local r = p._rows[i]
            if not r then
                r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
                r:SetSize(rowW, 24)
                r._txt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._txt:SetPoint("LEFT", 8, 0)
                r._txt:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._amt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._amt:SetPoint("RIGHT", -8, 0)
                r._amt:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
                p._rows[i] = r
            end
            r:SetSize(rowW, 24)
            if ln.isHeader then
                styleBox(r, COLORS.panel, COLORS.border)
                r._txt:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            elseif ln.isLive then
                styleBox(r, COLORS.panelHi, COLORS.emerald)
                r._txt:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            else
                styleBox(r, COLORS.bg, COLORS.border)
                r._txt:SetTextColor(ln.isMuted and COLORS.muted[1] or COLORS.text[1], ln.isMuted and COLORS.muted[2] or COLORS.text[2], ln.isMuted and COLORS.muted[3] or COLORS.text[3], 1)
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 26)
            r._txt:SetText(ln.left or "")
            local c = ln.color or COLORS.muted
            r._amt:SetTextColor(c[1], c[2], c[3], 1)
            r._amt:SetText(ln.right or "")
            r:Show()
        end
        p._content:SetHeight(math.max(1, shown * 26))
        return
    end

    if isMobs then
        p._subLbl:SetText("Best mobs by observed coin + live AH loot value / kill")
        p._mobFilterBtn._label:SetText(ledgerMobMinKills >= 10 and "10+ KILLS" or "ALL MOBS")
        p._mobFilterBtn:SetActive(ledgerMobMinKills >= 10)
        p._chart:Hide()
        p._scroll:ClearAllPoints()
        p._scroll:SetPoint("TOPLEFT", p._kpiStrip, "BOTTOMLEFT", 0, -8)
        p._scroll:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)

        local data = (AM.MobLoot and AM.MobLoot.GetRankedMobs) and AM.MobLoot.GetRankedMobs(ledgerMobMinKills) or { mobs = {}, totalMobs = 0, calibratedMobs = 0, totalKills = 0, bestEV = 0, weightedEV = 0 }
        p._kpis[1]._title:SetText("MOBS TRACKED")
        p._kpis[1]._val:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        p._kpis[1]._val:SetText(string.format("%d (%d cal)", data.totalMobs, data.calibratedMobs))
        p._kpis[2]._title:SetText("TOTAL KILLS")
        p._kpis[2]._val:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        p._kpis[2]._val:SetText(tostring(data.totalKills))
        p._kpis[3]._title:SetText("BEST MOB / KILL")
        p._kpis[3]._val:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
        p._kpis[3]._val:SetText(data.bestEV > 0 and ("~" .. AM.Core.FormatGold(data.bestEV, true)) or "--")
        p._kpis[4]._title:SetText("AVG EV / KILL")
        p._kpis[4]._val:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        p._kpis[4]._val:SetText(data.weightedEV > 0 and ("~" .. AM.Core.FormatGold(data.weightedEV, true)) or "--")

        -- Identify the #1 calibrated mob ("Azeroth's Most Wanted") when >= 3 calibrated mobs exist
        local mostWantedID = nil
        if data.calibratedMobs and data.calibratedMobs >= 3 then
            local bestCalEV = -1
            for _, cm in ipairs(data.mobs) do
                if cm.calibrated and (cm.evPerKill or 0) > bestCalEV then
                    bestCalEV = cm.evPerKill or 0
                    mostWantedID = cm.npcID
                end
            end
        end

        for _, r in ipairs(p._rows) do r:Hide() end
        local shown = math.min(#data.mobs, 80)
        for i = 1, shown do
            local m = data.mobs[i]
            local r = p._rows[i]
            if not r then
                r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
                r:SetSize(rowW, 24)
                r._txt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._txt:SetPoint("LEFT", 8, 0)
                r._txt:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._amt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._amt:SetPoint("RIGHT", -8, 0)
                r._amt:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
                p._rows[i] = r
            end
            local isMostWanted = (mostWantedID ~= nil and m.npcID == mostWantedID)
            r:SetSize(rowW, 24)
            styleBox(r, isMostWanted and COLORS.panelHi or COLORS.bg, isMostWanted and COLORS.amber or COLORS.border)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 26)
            local calTag = m.calibrated and ("|cff34d399n=" .. m.kills .. "|r") or ("|cfff59e0b" .. m.kills .. "/10|r")
            local crownTag = isMostWanted and "|cffffd700[MOST WANTED]|r  " or ""
            local topStr = ""
            if m.topDrops and m.topDrops[1] then
                topStr = string.format("  |cff64748b· Top: %s (%.0f%%)|r", m.topDrops[1].name, m.topDrops[1].ratePct)
            end
            local zStr = (m.zone and m.zone ~= "") and (" |cff64748b(" .. m.zone .. ")|r") or ""
            r._txt:SetText(string.format("|cff64748b#%d|r  %s%s%s  [%s]%s", i, crownTag, m.name, zStr, calTag, topStr))
            local vc = isMostWanted and COLORS.amber or (m.calibrated and COLORS.emerald or COLORS.amber)
            r._amt:SetTextColor(vc[1], vc[2], vc[3], 1)
            r._amt:SetText("~" .. AM.Core.FormatGold(m.evPerKill, true) .. " / kill")
            r:Show()
        end
        p._content:SetHeight(math.max(1, shown * 26))
        return
    end

    p._subLbl:SetText("Account-wide sales & AH buys via Mailbox")
    p._chart:Show()
    p._scroll:ClearAllPoints()
    p._scroll:SetPoint("TOPLEFT", p._chart, "BOTTOMLEFT", 0, -8)
    p._scroll:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    p._charBtn._label:SetText(ledgerCharFilter == "ALL" and "ALL CHARS" or ledgerCharFilter)
    for d, b in pairs(p._hBtns) do b:SetActive(d == ledgerHorizon) end

    p._kpis[1]._title:SetText("GROSS SALES")
    p._kpis[2]._title:SetText("AH SPENT")
    p._kpis[3]._title:SetText("NET PROFIT")
    p._kpis[4]._title:SetText("AH CUT PAID")

    local an = AM.Stats.AnalyzeLedger(AM.region.ledger.txs, ledgerHorizon, ledgerCharFilter)
    p._kpis[1]._val:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
    p._kpis[1]._val:SetText(AM.Core.FormatGold(an.grossSales))
    p._kpis[2]._val:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
    p._kpis[2]._val:SetText(AM.Core.FormatGold(an.totalSpent))
    local nc = an.netProfit >= 0 and COLORS.cyan or COLORS.crimson
    p._kpis[3]._val:SetTextColor(nc[1], nc[2], nc[3], 1)
    p._kpis[3]._val:SetText((an.netProfit >= 0 and "+" or "") .. AM.Core.FormatGold(an.netProfit))
    p._kpis[4]._val:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    p._kpis[4]._val:SetText(AM.Core.FormatGold(an.totalCut))

    p._chart:SetCashflow(an.buckets)

    local txs = an.txs
    local n = #txs
    for _, r in ipairs(p._rows) do r:Hide() end
    local shown = math.min(n, 80)
    for i = 1, shown do
        local tx = txs[n - i + 1] -- newest first
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetSize(rowW, 22)
            r._txt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._txt:SetPoint("LEFT", 8, 0)
            r._txt:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._amt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._amt:SetPoint("RIGHT", -8, 0)
            r._amt:SetFont(STANDARD_TEXT_FONT, 10, "")
            p._rows[i] = r
        end
        r:SetSize(rowW, 22)
        styleBox(r, COLORS.bg, COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 24)
        local tag = (tx.kind == "SALE") and "|cff34d399SALE|r" or "|cfff87171BUY |r"
        local flipStr = ""
        if tx.kind == "SALE" and tx.realizedProfit ~= nil then
            local fc = (tx.realizedProfit >= 0) and "|cff34d399" or "|cfff87171"
            local fs = (tx.realizedProfit >= 0) and "+" or ""
            local fq = (tx.flipQty and tx.qty and tx.flipQty < tx.qty) and (" x" .. tostring(tx.flipQty)) or ""
            flipStr = string.format("  %s[FLIP%s %s%s (%+.0f%%)]|r", fc, fq, fs, AM.Core.FormatGold(tx.realizedProfit, true), tx.realizedPct or 0)
        end
        r._txt:SetText(string.format("|cff64748b%s|r  [%s]  %s  %s x%d%s",
            AM.Core.FormatTimeShort(tx.t), tx.char or "?", tag, tx.item or "?", tx.qty or 1, flipStr))
        local c = (tx.kind == "SALE") and COLORS.emerald or COLORS.crimson
        r._amt:SetTextColor(c[1], c[2], c[3], 1)
        r._amt:SetText((tx.kind == "SALE" and "+" or "-") .. AM.Core.FormatGold(tx.kind == "SALE" and (tx.net or tx.gross) or tx.gross))
        r:Show()
    end
    p._content:SetHeight(math.max(1, shown * 24))
end

local function refreshAssets(p)
    local list, grandTotal = AM.Ledger.GetAggregatedAssets()
    local nw = AM.Ledger.GetNetWorthBreakdown(grandTotal)
    p._summary:SetText(string.format("ACCOUNT EMPIRE NET WORTH: %s   |cff64748b(%d char%s · %d distinct items)|r",
        AM.Core.FormatGold(nw.total), nw.charCount, nw.charCount == 1 and "" or "s", #list))
    if p._kpis then
        p._kpis[1]._val:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
        p._kpis[1]._val:SetText(AM.Core.FormatGold(nw.total))
        p._kpis[2]._val:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        p._kpis[2]._val:SetText(AM.Core.FormatGold(nw.walletTotal))
        p._kpis[3]._val:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        p._kpis[3]._val:SetText(AM.Core.FormatGold(nw.assetsTotal))
        p._kpis[4]._val:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        p._kpis[4]._val:SetText(AM.Core.FormatGold(nw.ordersTotal))

        local deSum = (AM.Ledger and AM.Ledger.GetDESnipeSummary) and AM.Ledger.GetDESnipeSummary() or nil
        local k5 = p._kpis[5]
        if k5 and deSum then
            if deSum.snipeCount > 0 then
                local pos = (deSum.snipeProfit >= 0)
                k5._val:SetTextColor(pos and COLORS.emerald[1] or COLORS.crimson[1], pos and COLORS.emerald[2] or COLORS.crimson[2], pos and COLORS.emerald[3] or COLORS.crimson[3], 1)
                k5._val:SetText((pos and "+" or "") .. AM.Core.FormatGold(deSum.snipeProfit, true))
            elseif deSum.dropCount > 0 then
                local pos = (deSum.dropBonus >= 0)
                k5._val:SetTextColor(pos and 0.85 or COLORS.crimson[1], pos and 0.45 or COLORS.crimson[2], pos and 0.94 or COLORS.crimson[3], 1)
                k5._val:SetText((pos and "+" or "") .. AM.Core.FormatGold(deSum.dropBonus, true) .. " (drops)")
            else
                k5._val:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                k5._val:SetText("--")
            end
            k5:EnableMouse(true)
            k5:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
                GameTooltip:AddLine("DE Sniping Profit & Loss", 0.85, 0.27, 0.94)
                if deSum.snipeCount > 0 then
                    GameTooltip:AddDoubleLine("Bought Gear Sniped:", tostring(deSum.snipeCount) .. " items", 0.85, 0.90, 0.95, 0.22, 0.74, 0.97)
                    GameTooltip:AddDoubleLine("Total Spent on Gear:", AM.Core.FormatGold(deSum.snipeSpent), 0.85, 0.90, 0.95, 0.96, 0.62, 0.04)
                    GameTooltip:AddDoubleLine("Net Mats Recovered (after 5%):", AM.Core.FormatGold(deSum.snipeRecovered), 0.85, 0.90, 0.95, 0.85, 0.27, 0.94)
                    local pos = deSum.snipeProfit >= 0
                    GameTooltip:AddDoubleLine("Net DE Snipe Profit:",
                        string.format("%s%s (%+.0f%% ROI)", pos and "+" or "", AM.Core.FormatGold(deSum.snipeProfit), deSum.snipeRoiPct or 0),
                        0.85, 0.90, 0.95, pos and 0.20 or 0.96, pos and 0.83 or 0.36, pos and 0.60 or 0.36)
                else
                    GameTooltip:AddLine("No AH-bought DE snipes logged yet.", 0.65, 0.72, 0.80)
                    GameTooltip:AddLine("Buy gear from MARKET -> DE SNIPE, loot mail, then Disenchant!", 0.55, 0.64, 0.74, true)
                end
                if deSum.dropCount > 0 then
                    local dPos = deSum.dropBonus >= 0
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddDoubleLine(string.format("Dropped BoEs Shattered (%d):", deSum.dropCount),
                        string.format("%s%s vs NPC", dPos and "+" or "", AM.Core.FormatGold(deSum.dropBonus, true)),
                        0.75, 0.82, 0.90, dPos and 0.20 or 0.96, dPos and 0.83 or 0.36, dPos and 0.60 or 0.36)
                end
                if deSum.recent and #deSum.recent > 0 then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Recent Disenchants:", 0.58, 0.64, 0.72)
                    for idx = 1, math.min(6, #deSum.recent) do
                        local re = deSum.recent[idx]
                        local rPos = (re.profit or 0) >= 0
                        local tag = (re.kind == "SNIPE") and "[SNIPE]" or "[DROP]"
                        GameTooltip:AddDoubleLine(
                            string.format("  %s %s", tag, tostring(re.name or "?")),
                            string.format("%s%s", rPos and "+" or "", AM.Core.FormatGold(re.profit or 0, true)),
                            0.85, 0.90, 0.95, rPos and 0.20 or 0.96, rPos and 0.83 or 0.36, rPos and 0.60 or 0.36)
                    end
                end
                GameTooltip:Show()
            end)
            k5:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
    end
    if p._chart then p._chart:SetNetWorth(nw.history) end

    for _, r in ipairs(p._rows) do r:Hide() end
    local shown = math.min(#list, 120)
    for i = 1, shown do
        local a = list[i]
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetSize(780, 30)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(20, 20)
            r._ico:SetPoint("LEFT", 6, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._who = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._who:SetPoint("LEFT", r, "LEFT", 280, 0)
            r._who:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._who:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._val = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._val:SetPoint("RIGHT", -60, 0)
            r._val:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._val:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            r._badge = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._badge:SetPoint("RIGHT", -8, 0)
            r._badge:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
            p._rows[i] = r
        end
        local an = AM.Stats.Analyze(AM.Core.GetHistory(a.id), AM.settings.horizonDays or 14, AM.settings.minSamples or 5)
        styleBox(r, COLORS.bg, COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 32)
        r._ico:SetTexture(a.icon)
        r._name:SetText(string.format("%s  |cff64748bx%d|r", a.name, a.totalQty))
        r._who:SetText(a.breakdown)
        r._val:SetText(a.totalValue > 0 and AM.Core.FormatGold(a.totalValue) or "--")
        r._badge:SetTextColor(an.color[1], an.color[2], an.color[3], 1)
        r._badge:SetText(an.verdictCode)
        r:Show()
    end
    p._content:SetHeight(math.max(1, shown * 32))
end

local function refreshOrders(p)
    local orders = AM.Ledger.GetAllOwnedOrders()
    local curChar = AM.Ledger.GetCharKey()
    local ahOpen = AM.Scanner.GetStatus().ahOpen
    local totalVal = 0
    for _, o in ipairs(orders) do totalVal = totalVal + (o.totalPrice or 0) end
    p._summary:SetText(string.format("ACTIVE AUCTION ORDERS: %d   ·   LISTED VALUE: %s", #orders, AM.Core.FormatGold(totalVal)))

    for _, r in ipairs(p._rows) do r:Hide() end
    for i, o in ipairs(orders) do
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetSize(780, 30)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(20, 20)
            r._ico:SetPoint("LEFT", 6, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._price:SetPoint("RIGHT", -200, 0)
            r._price:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._status = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._status:SetPoint("RIGHT", -84, 0)
            r._status:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
            r._cancel = makeButton(r, "Cancel", 64, 20, nil)
            r._cancel:SetPoint("RIGHT", -6, 0)
            p._rows[i] = r
        end
        styleBox(r, COLORS.bg, COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 32)
        r._ico:SetTexture(o.icon)
        r._name:SetText(string.format("[%s]  %s  |cff64748bx%d|r", o.char or "?", o.name or "?", o.qty or 1))
        r._price:SetText("Yours: " .. AM.Core.FormatGold(o.unitPrice))

        local mktMin = AM.Core.GetBestKnownPrice(o.itemID)
        if mktMin and mktMin < o.unitPrice then
            r._status:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            r._status:SetText("UNDERCUT (" .. AM.Core.FormatGold(mktMin, true) .. ")")
        elseif mktMin then
            r._status:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            r._status:SetText("TOP")
        else
            r._status:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._status:SetText("UNSCANNED")
        end

        local canCancel = ahOpen and (o.char == curChar) and o.auctionID
        r._cancel:SetShown(canCancel and true or false)
        r._cancel:SetScript("OnClick", function()
            AM.Ledger.CancelOrder(o.auctionID)
        end)
        r:Show()
    end
    p._content:SetHeight(math.max(1, #orders * 32))
end


local function refreshAnalytics(p)
    for k, b in pairs(p._lensBtns) do b:SetActive(k == analyticsLens) end
    for k, b in pairs(p._sortBtns) do b:SetActive(k == analyticsSort) end
    p._filterBtn._label:SetText(analyticsMinListings == 2 and "2+ LISTINGS" or "ALL LISTINGS")
    p._filterBtn:SetActive(analyticsMinListings == 2)

    local data = AM.Stats.BuildAnalytics(AM.region.realmLatest, analyticsLens, analyticsSub, analyticsSort, analyticsMinListings, AM.region.realmStats)

    -- Rebuild subcategory filter chips (ALL + top 7 subcategories that fit cleanly)
    for _, b in ipairs(p._subBtns) do b:Hide() end
    local chipNames = { "ALL" }
    for i = 1, math.min(#data.subcats, 7) do
        table.insert(chipNames, data.subcats[i].name)
    end
    local xOff = 6
    local maxW = (p._subBar:GetWidth() or 820) - 8
    for i, cname in ipairs(chipNames) do
        local b = p._subBtns[i]
        if not b then
            b = makeButton(p._subBar, cname, 70, 20, nil)
            p._subBtns[i] = b
        end
        local short = (#cname > 14) and (cname:sub(1, 13) .. ".") or cname
        b._label:SetText(short)
        local bw = math.max(38, math.min(108, (b._label:GetStringWidth() or 40) + 14))
        if xOff + bw > maxW then break end
        b:SetSize(bw, 20)
        b:ClearAllPoints()
        b:SetPoint("LEFT", p._subBar, "LEFT", xOff, 0)
        b:SetActive(analyticsSub == cname)
        b:SetScript("OnClick", function()
            analyticsSub = cname
            UI.Refresh()
        end)
        b:Show()
        xOff = xOff + bw + 4
    end

    -- Top 4 subcategory summary cards
    for i = 1, 4 do
        local c = p._cards[i]
        local sm = data.subcats[i]
        if sm then
            c._title:SetText(string.upper(sm.name))
            c._val:SetText(string.format("Top: %s\nCap: %s (%d)",
                AM.Core.FormatGold(sm.maxPrice, true),
                AM.Core.FormatGold(sm.totalCap, true),
                sm.count))
        else
            c._title:SetText("--")
            c._val:SetText("")
        end
    end

    -- Ranked rows
    for _, r in ipairs(p._rows) do r:Hide() end
    if #data.items == 0 then
        if data.totalScanned == 0 then
            p._empty:SetText("NO FULL-AH DATA YET\nClick 'FULL AH' at the Auction House to index the realm economy.")
        else
            p._empty:SetText("No matching items in this category.\nTry switching to ALL LISTINGS or another subcategory.")
        end
        p._empty:Show()
        p._content:SetHeight(1)
        return
    end
    p._empty:Hide()

    local rowW = math.max(660, (p._scroll:GetWidth() or 760) - 6)
    p._content:SetWidth(rowW)

    for i, item in ipairs(data.items) do
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetHeight(30)
            r._rank = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._rank:SetPoint("LEFT", 6, 0)
            r._rank:SetWidth(24)
            r._rank:SetJustifyH("RIGHT")
            r._rank:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._rank:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(20, 20)
            r._ico:SetPoint("LEFT", r._rank, "RIGHT", 6, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._sub = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._sub:SetPoint("RIGHT", r, "RIGHT", -330, 0)
            r._sub:SetFont(STANDARD_TEXT_FONT, 9, "")
            r._sub:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._price:SetPoint("RIGHT", r, "RIGHT", -220, 0)
            r._price:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
            r._price:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            r._cap = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._cap:SetPoint("RIGHT", r, "RIGHT", -84, 0)
            r._cap:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._cap:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            r._track = makeButton(r, "+ Track", 64, 20, nil)
            r._track:SetPoint("RIGHT", -6, 0)
            p._rows[i] = r
        end

        local tracked = AM.region.watchlist[item.id] ~= nil
        r:SetWidth(rowW)
        styleBox(r, COLORS.bg, COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 32)
        r._rank:SetText("#" .. i)
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetItemByID then
                GameTooltip:SetItemByID(item.id)
            else
                GameTooltip:SetHyperlink("item:" .. tostring(item.id))
            end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r._ico:SetTexture(item.icon)
        r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        r._name:SetText(item.name)
        local frontStr = ""
        if item.frontTag and item.frontTag ~= "STEADY" then
            local fc = (item.frontTag == "SURGE") and "|cff34d399" or ((item.frontTag == "DRAIN") and "|cff38bdf8" or "|cfff87171")
            frontStr = " · " .. fc .. item.frontTag .. "|r"
        elseif item.priceDeltaPct and math.abs(item.priceDeltaPct) >= 5 then
            local fc = item.priceDeltaPct > 0 and "|cff34d399" or "|cfff87171"
            frontStr = string.format(" · %s%+.0f%%|r", fc, item.priceDeltaPct)
        end
        r._sub:SetText(item.sub .. " · x" .. AM.Core.FormatQty(item.qty) .. frontStr)
        r._price:SetText(AM.Core.FormatGold(item.min))
        r._cap:SetText("Cap " .. AM.Core.FormatGold(item.cap, true))
        r._track._label:SetText(tracked and "Tracked" or "+ Track")
        r._track:SetActive(tracked)
        r._track:SetScript("OnClick", function()
            if AM.region.watchlist[item.id] then
                selectedKey = item.id
                activeTab = "MARKET"
                UI.Refresh()
            else
                AM.Core.AddWatchItem(item.id)
                UI.Refresh()
            end
        end)
        r:Show()
    end
    p._content:SetHeight(math.max(1, #data.items * 32))
end

local QUAL_COLORS = {
    [2] = { 0.12, 1.00, 0.00 },
    [3] = { 0.25, 0.65, 1.00 },
    [4] = { 0.68, 0.35, 0.96 },
    [5] = { 1.00, 0.50, 0.00 },
}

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

    -- Render left-rail slots
    for _, r in ipairs(p._slotRows) do r:Hide() end
    for i, s in ipairs(audit.slots) do
        local r = p._slotRows[i]
        if not r then
            r = CreateFrame("Button", nil, p._slotContent, "BackdropTemplate")
            r:SetSize(194, 28)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(18, 18)
            r._ico:SetPoint("LEFT", 5, 0)
            r._lbl = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._lbl:SetPoint("LEFT", r._ico, "RIGHT", 6, 0)
            r._lbl:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._lag = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._lag:SetPoint("RIGHT", -6, 0)
            r._lag:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
            p._slotRows[i] = r
        end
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
        r:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(s.label .. ": " .. s.name, 0.22, 0.74, 0.97)
            if s.isEmpty then
                GameTooltip:AddLine("No item equipped in this slot.", 0.96, 0.36, 0.36)
            else
                GameTooltip:AddLine(string.format("Equipped iLvl %d (Req %d)", s.ilvl, s.reqLevel), 0.85, 0.90, 0.95)
                if s.lag > 0 then
                    GameTooltip:AddLine(string.format("%d levels behind your current level (%d).", s.lag, audit.playerLevel), 0.96, 0.62, 0.04)
                else
                    GameTooltip:AddLine("Up to date for your level.", 0.20, 0.83, 0.60)
                end
            end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:SetScript("OnClick", function()
            gearSlotKey = s.key
            UI.Refresh()
        end)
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
            r._alert = makeButton(r, "+Alert", 46, 22, nil)
            r._alert:SetPoint("RIGHT", -56, 0)
            r._find = makeButton(r, "Find", 46, 22, nil)
            r._find:SetPoint("RIGHT", -6, 0)
            r._divLbl = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            r._divLbl:SetPoint("LEFT", 8, 0)
            r._divLbl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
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
            r:EnableMouse(false)
            r:SetScript("OnEnter", nil)
            r:SetScript("OnLeave", nil)
            yCursor = yCursor + 25
        else
            r:SetSize(rowW, 38)
            r:EnableMouse(true)
            r:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if GameTooltip.SetItemByID then
                    GameTooltip:SetItemByID(it.id)
                else
                    GameTooltip:SetHyperlink("item:" .. tostring(it.id))
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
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
            local wlEntry = AM.region and AM.region.watchlist and AM.region.watchlist[it.id]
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
            r._alert:SetScript("OnClick", function()
                if not (AM.region and AM.region.watchlist and AM.region.watchlist[it.id]) then
                    AM.Core.AddWatchItem(it.id)
                end
                marketSideMode = "WATCHLIST"
                marketLens = "BUY"
                selectedKey = it.id
                openAlertPopupOnRefresh = true
                activeTab = "MARKET"
                UI.Refresh()
            end)
            r._find:SetActive(ahOpen)
            r._find:SetScript("OnClick", function()
                local ok, msg = AM.Core.SearchAHItem(it.name)
                if not ok then print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg)) end
            end)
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

local function refreshKeepers(p)
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}
    local isUtil = AM.Logistics and AM.Logistics.IsProtectedUtilityItem

    -- 1. Build Locked Keepers list
    local lockedList = {}
    for itemID in pairs(ignored) do
        if tonumber(itemID) then
            local name, _, quality, _, _, _, _, _, _, icon = AM.Core.GetItemInfo(itemID)
            table.insert(lockedList, {
                id = tonumber(itemID),
                name = name or ("Item #" .. tostring(itemID)),
                quality = quality or 1,
                icon = icon or AM.Core.GetItemIcon(itemID),
            })
        end
    end
    table.sort(lockedList, function(a, b) return a.name:lower() < b.name:lower() end)
    p._lHdr:SetText(string.format("LOCKED KEEPERS (%d PROTECTED)", #lockedList))

    local lw = math.max(240, (p._lScroll:GetWidth() or 320) - 4)
    p._lContent:SetWidth(lw)
    for _, r in ipairs(p._lRows) do r:Hide() end
    for i, it in ipairs(lockedList) do
        local r = p._lRows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._lContent, "BackdropTemplate")
            r:SetHeight(28)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(18, 18)
            r._ico:SetPoint("LEFT", 5, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 6, 0)
            r._name:SetPoint("RIGHT", r, "RIGHT", -64, 0)
            r._name:SetJustifyH("LEFT")
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._btn = makeButton(r, "Unlock", 54, 18, nil)
            r._btn:SetPoint("RIGHT", -5, 0)
            p._lRows[i] = r
        end
        r:SetWidth(lw)
        styleBox(r, COLORS.panel, COLORS.emerald)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 30)
        r._ico:SetTexture(it.icon)
        local qc = QUAL_COLORS[it.quality] or COLORS.text
        r._name:SetTextColor(qc[1], qc[2], qc[3], 1)
        r._name:SetText(it.name)
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetItemByID then GameTooltip:SetItemByID(it.id) else GameTooltip:SetHyperlink("item:" .. tostring(it.id)) end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r._btn:SetScript("OnClick", function() AM.Core.ToggleIgnoreSell(it.id) end)
        r:Show()
    end
    p._lContent:SetHeight(math.max(1, #lockedList * 30))

    -- 2. Build Quick-Lock list from current character bags + saved bank/bag snapshots (gear first!)
    local seenCand = {}
    local cands = {}
    local function addCand(itemID, whereTag)
        if not itemID or ignored[itemID] or seenCand[itemID] then return end
        if isUtil and isUtil(itemID) then return end
        seenCand[itemID] = true
        local name, _, quality, _, _, _, _, _, equipLoc, icon = AM.Core.GetItemInfo(itemID)
        if (quality or 1) < 1 then return end
        local isGear = (equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG") and true or false
        table.insert(cands, {
            id = itemID,
            name = name or ("Item #" .. tostring(itemID)),
            quality = quality or 1,
            icon = icon or AM.Core.GetItemIcon(itemID),
            isGear = isGear,
            where = whereTag,
        })
    end
    for _, it in ipairs(AM.Core.GetSellableBagItems()) do
        addCand(it.id, "Bag")
    end
    if AM.region and type(AM.region.assets) == "table" then
        for charName, data in pairs(AM.region.assets) do
            if type(data.bank) == "table" then
                for itemID, qty in pairs(data.bank) do
                    if qty and qty > 0 then addCand(itemID, charName .. " Bank") end
                end
            end
            if type(data.bags) == "table" then
                for itemID, qty in pairs(data.bags) do
                    if qty and qty > 0 then addCand(itemID, charName .. " Bag") end
                end
            end
        end
    end
    table.sort(cands, function(a, b)
        if a.isGear ~= b.isGear then return a.isGear end
        if a.quality ~= b.quality then return a.quality > b.quality end
        return a.name:lower() < b.name:lower()
    end)

    local rw = math.max(240, (p._rScroll:GetWidth() or 320) - 4)
    p._rContent:SetWidth(rw)
    for _, r in ipairs(p._rRows) do r:Hide() end
    local shown = math.min(#cands, 80)
    for i = 1, shown do
        local it = cands[i]
        local r = p._rRows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._rContent, "BackdropTemplate")
            r:SetHeight(28)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(18, 18)
            r._ico:SetPoint("LEFT", 5, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 6, 0)
            r._name:SetPoint("RIGHT", r, "RIGHT", -60, 0)
            r._name:SetJustifyH("LEFT")
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._btn = makeButton(r, "+ Lock", 50, 18, nil)
            r._btn:SetPoint("RIGHT", -5, 0)
            p._rRows[i] = r
        end
        r:SetWidth(rw)
        styleBox(r, COLORS.panel, it.isGear and COLORS.cyan or COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 30)
        r._ico:SetTexture(it.icon)
        local qc = QUAL_COLORS[it.quality] or COLORS.text
        r._name:SetTextColor(qc[1], qc[2], qc[3], 1)
        r._name:SetText(it.name .. " |cff64748b(" .. it.where .. ")|r")
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetItemByID then GameTooltip:SetItemByID(it.id) else GameTooltip:SetHyperlink("item:" .. tostring(it.id)) end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r._btn:SetScript("OnClick", function() AM.Core.ToggleIgnoreSell(it.id) end)
        r:Show()
    end
    p._rContent:SetHeight(math.max(1, shown * 30))
end

function UI.Refresh()
    if not mainFrame or not mainFrame:IsShown() or not AM.region then return end
    local f = mainFrame
    local st = AM.Scanner.GetStatus()

    f._statusText:SetText(st.statusText or "AH CLOSED")
    f._tipsBtn._label:SetText(AM.settings.showTooltips and "TIPS: ON" or "TIPS: OFF")
    f._tipsBtn:SetActive(AM.settings.showTooltips)
    f._autoBtn._label:SetText(AM.settings.autoScanOnAH and "AUTO: ON" or "AUTO: OFF")
    f._autoBtn:SetActive(AM.settings.autoScanOnAH)

    if st.fullScanning then
        f._fullBtn._label:SetText("FULL...")
        f._fullBtn:SetActive(true)
    elseif st.fullCooldown and st.fullCooldown > 0 then
        f._fullBtn._label:SetText(string.format("%dm", math.ceil(st.fullCooldown / 60)))
        f._fullBtn:SetActive(false)
    else
        f._fullBtn._label:SetText("FULL AH")
        f._fullBtn:SetActive(false)
    end

    for key, btn in pairs(f._tabBtns) do btn:SetActive(key == activeTab) end
    for key, panel in pairs(f._tabs) do panel:SetShown(key == activeTab) end
    if activeTab ~= "GEAR" and f._tabs.GEAR and f._tabs.GEAR._charMenu then
        f._tabs.GEAR._charMenu:Hide()
    end
    if activeTab ~= "MARKET" and f._tabs.MARKET and f._tabs.MARKET._alertPop then
        f._tabs.MARKET._alertPop:Hide()
    end

    if activeTab == "MARKET" then
        refreshMarket(f._tabs.MARKET)
    elseif activeTab == "SELL" then
        refreshSell(f._tabs.SELL)
    elseif activeTab == "GEAR" then
        refreshGear(f._tabs.GEAR)
    elseif activeTab == "LEDGER" then
        refreshLedger(f._tabs.LEDGER)
    elseif activeTab == "ASSETS" then
        refreshAssets(f._tabs.ASSETS)
    elseif activeTab == "ORDERS" then
        refreshOrders(f._tabs.ORDERS)
    elseif activeTab == "KEEPERS" then
        refreshKeepers(f._tabs.KEEPERS)
    elseif activeTab == "ANALYTICS" then
        refreshAnalytics(f._tabs.ANALYTICS)
    end
end

function UI.OpenTab(tabKey)
    local f = createMainFrame()
    if tabKey and f._tabs[tabKey] then activeTab = tabKey end
    f:Show()
    UI.Refresh()
end

function UI.Toggle()
    local f = createMainFrame()
    if f:IsShown() then
        f:Hide()
    else
        f:Show()
        UI.Refresh()
    end
end

-- Crisp, pull-only "AM" button docked at top-right of AH frame (Shift-draggable)
local function ensureAHDock()
    local ah = AuctionHouseFrame or AuctionFrame
    if not ah then return end
    if ahDockBtn then
        ahDockBtn:SetParent(ah)
        ahDockBtn:SetFrameLevel(ah:GetFrameLevel() + 50)
        ahDockBtn:Show()
        return
    end

    ahDockBtn = makeButton(ah, "AM", 36, 22, function() UI.Toggle() end)
    ahDockBtn:SetBackdropColor(0.06, 0.11, 0.17, 0.98)
    ahDockBtn:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.95)
    ahDockBtn._label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    ahDockBtn._label:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    ahDockBtn:SetFrameLevel(ah:GetFrameLevel() + 50)

    local dp = AM.settings and AM.settings.dockPos
    if dp and dp.x and dp.y then
        ahDockBtn:SetPoint("TOPRIGHT", ah, "TOPRIGHT", dp.x, dp.y)
    else
        ahDockBtn:SetPoint("TOPRIGHT", ah, "TOPRIGHT", -14, -28)
    end

    ahDockBtn:SetMovable(true)
    ahDockBtn:RegisterForDrag("LeftButton")
    ahDockBtn:SetScript("OnDragStart", function(self)
        if IsShiftKeyDown() then
            self._dragging = true
            self:StartMoving()
        end
    end)
    ahDockBtn:SetScript("OnDragStop", function(self)
        if self._dragging then
            self._dragging = false
            self:StopMovingOrSizing()
            local ahRight = ah:GetRight() or 0
            local ahTop = ah:GetTop() or 0
            local bRight = self:GetRight() or ahRight
            local bTop = self:GetTop() or ahTop
            local dx = math.floor((bRight - ahRight) + 0.5)
            local dy = math.floor((bTop - ahTop) + 0.5)
            self:ClearAllPoints()
            self:SetPoint("TOPRIGHT", ah, "TOPRIGHT", dx, dy)
            if AM.settings then AM.settings.dockPos = { x = dx, y = dy } end
        end
    end)

    ahDockBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Azeroth Meteorology", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Click: Toggle Trading Terminal (/am)", 0.85, 0.90, 0.95)
        GameTooltip:AddLine("Shift-Drag: Reposition button", 0.55, 0.65, 0.75)
        GameTooltip:Show()
    end)
    ahDockBtn:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.95)
        GameTooltip:Hide()
    end)
    ahDockBtn:Show()
end

-- Draggable AM button orbiting the Minimap ring for quick access anywhere
local minimapBtn = nil

local function positionMinimapBtn(btn, angleDeg)
    if not btn or not Minimap then return end
    local rad = math.rad(angleDeg or 115)
    local r = ((Minimap:GetWidth() or 140) * 0.5) + 6
    local x = math.cos(rad) * r
    local y = math.sin(rad) * r
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function ensureMinimapButton()
    if not Minimap then return end
    if not minimapBtn then
        local b = CreateFrame("Button", "AzerothMeteorologyMinimapBtn", Minimap, "BackdropTemplate")
        b:SetSize(28, 28)
        b:SetFrameStrata("MEDIUM")
        b:SetFrameLevel(8)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:RegisterForDrag("LeftButton")
        styleBox(b, { 0.05, 0.09, 0.14, 0.96 }, COLORS.cyan)

        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lbl:SetPoint("CENTER", 0, 0)
        lbl:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        lbl:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        lbl:SetText("AM")
        b._label = lbl

        b:SetScript("OnClick", function(_, button)
            if button == "RightButton" then
                UI.OpenTab("GEAR")
            else
                UI.Toggle()
            end
        end)

        b:SetScript("OnDragStart", function(self)
            self._dragging = true
            self:SetScript("OnUpdate", function()
                local mx, my = Minimap:GetCenter()
                local cx, cy = GetCursorPosition()
                local scale = Minimap:GetEffectiveScale() or 1
                cx, cy = cx / scale, cy / scale
                local deg = math.deg(math.atan2(cy - my, cx - mx))
                if AM.settings then AM.settings.minimapAngle = deg end
                positionMinimapBtn(self, deg)
            end)
        end)
        b:SetScript("OnDragStop", function(self)
            self._dragging = false
            self:SetScript("OnUpdate", nil)
        end)

        b:SetScript("OnEnter", function(self)
            self:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:AddLine("Azeroth Meteorology", 0.22, 0.74, 0.97)
            if AM.Logistics and AM.Logistics.GetBagFutureGains then
                local g = AM.Logistics.GetBagFutureGains()
                GameTooltip:AddDoubleLine("Bag Future Gains:", "+" .. AM.Core.FormatGold(g.total, true), 0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
            end
            if AM.MobLoot and AM.MobLoot.GetActiveSessionStats then
                local st = AM.MobLoot.GetActiveSessionStats()
                if st then
                    GameTooltip:AddDoubleLine("Farm (" .. st.elapsedStr .. "):", "~" .. AM.Core.FormatGold(st.goldPerHour, true) .. "/hr", 0.22, 0.74, 0.97, 0.20, 0.83, 0.60)
                end
            end
            GameTooltip:AddLine("Left-Click: Toggle Terminal (/am)", 0.85, 0.90, 0.95)
            GameTooltip:AddLine("Right-Click: Gear Upgrade Finder", 0.85, 0.90, 0.95)
            GameTooltip:AddLine("Drag: Move along minimap ring", 0.58, 0.64, 0.72)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            GameTooltip:Hide()
        end)
        minimapBtn = b
    end
    positionMinimapBtn(minimapBtn, (AM.settings and AM.settings.minimapAngle) or 115)
    local show = (not AM.settings) or (AM.settings.showMinimap ~= false)
    minimapBtn:SetShown(show)
end

local dockWatcher = CreateFrame("Frame")
dockWatcher:RegisterEvent("ADDON_LOADED")
dockWatcher:RegisterEvent("AUCTION_HOUSE_SHOW")
dockWatcher:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and (arg1 == "Blizzard_AuctionHouseUI" or arg1 == "Blizzard_AuctionUI") then
        C_Timer.After(0.1, ensureAHDock)
    elseif event == "AUCTION_HOUSE_SHOW" then
        ensureAHDock()
        C_Timer.After(0.15, ensureAHDock)
    end
end)

AM.Subscribe(function(event)
    if event == "DB_READY" then
        ensureAHDock()
        ensureMinimapButton()
    elseif event == "MINIMAP_TOGGLE" then
        ensureMinimapButton()
    elseif event == "SCAN_PROGRESS" then
        if mainFrame and mainFrame:IsShown() and mainFrame._statusText then
            mainFrame._statusText:SetText(AM.Scanner.GetStatus().statusText or "")
        end
    elseif event == "SCAN_STATUS" then
        if AM.Scanner.GetStatus().ahOpen then ensureAHDock() end
        UI.Refresh()
    elseif event == "ITEM_CACHE_UPDATED" then
        if mainFrame and mainFrame:IsShown() then
            if activeTab == "GEAR" then
                local gp = mainFrame._tabs and mainFrame._tabs.GEAR
                if gp and gp._refBtn then
                    gp._hasNewCache = true
                    gp._refBtn._label:SetText("New Data")
                    gp._refBtn:SetActive(true)
                end
            elseif activeTab == "ANALYTICS" or activeTab == "ASSETS" or activeTab == "SELL" or activeTab == "LEDGER" then
                UI.Refresh()
            end
        end
    elseif event == "ASSETS_UPDATED" or event == "ORDERS_UPDATED" or event == "LEDGER_UPDATED" or event == "SELL_REFRESH" or event == "MOB_LOOT_UPDATED" then
        if event == "SELL_REFRESH" then deSnipeCache = nil end
        if activeTab ~= "GEAR" then
            UI.Refresh()
        end
    elseif event == "WATCHLIST_CHANGED" or event == "HISTORY_UPDATED" or event == "FULL_SCAN_COMPLETE" or event == "ESSENTIALS_BUY_UPDATED" then
        if event == "FULL_SCAN_COMPLETE" then
            flipperCache = nil
            deSnipeCache = nil
        end
        UI.Refresh()
    end
end)
