local _, AM = ...

local UI = AM.UI
local COLORS = UI.COLORS
local styleBox = UI.StyleBox
local makeButton = UI.MakeButton
local state = UI.State

local bagPicker = nil
local essentialsTargetChar = nil   -- nil = current player, or snapshotted alt name
local flipperAirGap = false
local flipperFloodOnly = true
local flipperCacheKey = nil

local function getFlipperPool()
    local p = AM.settings and AM.settings.flipperPool
    if p == "GATHER" or p == "MATS" or p == "ALL" then return p end
    return "MATS"
end

local function setFlipperPool(pool)
    if AM.settings then AM.settings.flipperPool = pool end
end
local deSnipeMinRoi = 10
local deSnipeIncludeVendor = true
local deSnipeTargetMat = nil       -- nil = All DE/Vendor profit snipes, or mat itemID (e.g. 11083 Soul Dust)
local deSnipeMatAhPrice = nil
local deSnipeCacheKey = nil
local deMatPicker = nil
local marketPanel = nil            -- set in buildMarketTab (lets module-level helpers reach p._wlScroll)

local function buildMarketChartBar(main, baro, p)
    local bar = CreateFrame("Frame", nil, main)
    bar:SetHeight(22)
    bar:SetPoint("TOPLEFT", baro, "BOTTOMLEFT", 0, -4)
    bar:SetPoint("TOPRIGHT", baro, "BOTTOMRIGHT", 0, -4)

    local modeDefs = {
        { key = "PRICE", label = "PRICE", w = 48, title = "Price & Volume Chart",
          lines = { "Shows historical cheapest AH price, typical median band, and listed supply over time.", "Personal Avg Cost, Breakeven (+5% cut), and Buy/Sell fills appear automatically when you trade." } },
        { key = "TIDES", label = "TIDES", w = 48, title = "2D Tides Heatmap (Day x Time of Day)",
          lines = { "Maps median prices across all 7 days of the week and 4 daily time blocks.", "Green boxes = cheapest times to BUY. Gold boxes = priciest times to SELL." } },
        { key = "DEPTH", label = "DEPTH", w = 52, title = "Order Book Depth & Wall Buyout Calculator",
          lines = { "Shows the live top-10 AH price ladder and calculates exact gold outlay, average buy, breakeven (+5% cut), and net profit for scooping up to any price wall.", "Click any tier row inside the chart to test a different buyout level!" } },
    }
    p._chartModeBtns = {}
    local prevM = nil
    for _, md in ipairs(modeDefs) do
        local b = makeButton(bar, md.label, md.w, 20, function()
            state.marketChartMode = md.key
            UI.Refresh()
        end)
        if not prevM then
            b:SetPoint("LEFT", bar, "LEFT", 0, 0)
        else
            b:SetPoint("LEFT", prevM, "RIGHT", 3, 0)
        end
        b._label:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
        UI.AttachTooltip(b, { title = md.title, lines = md.lines }, "ANCHOR_TOP")
        p._chartModeBtns[md.key] = b
        prevM = b
    end

    -- Sector Index pills (shown only when viewing the Market Index)
    local secRow = CreateFrame("Frame", nil, bar)
    secRow:SetHeight(20)
    secRow:SetPoint("LEFT", p._chartModeBtns["TIDES"], "RIGHT", 8, 0)
    secRow:SetPoint("RIGHT", bar, "RIGHT", 0, 0)
    secRow:Hide()
    p._sectorRow = secRow
    p._sectorBtns = {}
    local secWidths = { ALL = 50, ORE = 34, HERB = 44, CLOTH = 42, LEATHER = 54, STASH = 44 }
    local prevS = nil
    local defs = (AM.Stats and AM.Stats.SECTOR_DEFS) or {}
    for _, sd in ipairs(defs) do
        local sb = makeButton(secRow, sd.label, secWidths[sd.key] or 46, 20, function()
            state.marketSectorKey = sd.key
            UI.Refresh()
        end)
        if not prevS then
            sb:SetPoint("LEFT", secRow, "LEFT", 0, 0)
        else
            sb:SetPoint("LEFT", prevS, "RIGHT", 3, 0)
        end
        sb._label:SetFont(STANDARD_TEXT_FONT, 8, "")
        UI.AttachTooltip(sb, { title = sd.title, lines = { sd.desc, "Base 100 = initial baseline. Above 100 = prices rose; below 100 = prices dipped." } }, "ANCHOR_TOP")
        p._sectorBtns[sd.key] = sb
        prevS = sb
    end

    local hint = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
    hint:SetJustifyH("RIGHT")
    hint:SetWordWrap(false)
    hint:SetFont(STANDARD_TEXT_FONT, 9, "")
    hint:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    p._chartBarHint = hint
    p._chartBar = bar
    return bar
end

StaticPopupDialogs["AZMET_REMOVE_CHART_POINT"] = {
    text = "Remove this chart sample?\n\n%s\n\nOnly this item's history is changed. The chart and basket recalculate; the separate full-scan cache is kept.",
    button1 = "Remove",
    button2 = "Cancel",
    OnAccept = function(_, data)
        if not AM.settings or AM.settings.chartPointDelete ~= true then
            print("|cffff7777[Azeroth Meteorology]|r Chart point removal is disabled; nothing was removed.")
            return
        end
        if not data or not AM.Core.RemoveHistoryPoint(data.region, data.itemID, data.sample, data.t, data.price) then
            print("|cffff7777[Azeroth Meteorology]|r The sample changed or is no longer available; nothing was removed.")
        end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local function resetMarketSideScroll()
    local sc = marketPanel and marketPanel._wlScroll
    if sc and sc.SetVerticalScroll then sc:SetVerticalScroll(0) end
end

local function selectDeTargetMat(matID)
    deSnipeTargetMat = matID
    state.deSnipeCache = nil
    deSnipeCacheKey = nil
    if deMatPicker then deMatPicker:Hide() end
    resetMarketSideScroll()
    UI.Refresh()
end

function UI.OpenDeMat(matID)
    state.activeTab = "MARKET"
    state.marketSideMode = "DESNIPE"
    deSnipeTargetMat = matID
    state.deSnipeCache = nil
    deSnipeCacheKey = nil
    if deMatPicker then deMatPicker:Hide() end
    resetMarketSideScroll()
    UI.OpenTab("MARKET")
end

local function onDeMatOptionClick(self)
    selectDeTargetMat(self._matID)
end

local function toggleDeMatPicker(anchorBtn)
    if not UI.GetMainFrame() then return end
    if deMatPicker and deMatPicker:IsShown() then
        deMatPicker:Hide()
        return
    end
    if not deMatPicker then
        local mf = CreateFrame("Frame", "AMDeMatPicker", UI.GetMainFrame(), "BackdropTemplate")
        mf:SetSize(468, 286)
        mf:SetFrameStrata("DIALOG")
        mf:SetToplevel(true)
        mf:SetClampedToScreen(true)
        mf:EnableMouse(true)
        styleBox(mf, COLORS.bg, { 0.85, 0.27, 0.94, 1 })

        local title = mf:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOPLEFT", 10, -8)
        title:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        title:SetTextColor(0.85, 0.27, 0.94, 1)
        title:SetText("SOURCE ENCHANTING MAT (CHEAPER VIA DE THAN DIRECT AH)")

        local closeB = makeButton(mf, "×", 20, 18, function() mf:Hide() end)
        closeB:SetPoint("TOPRIGHT", -6, -6)

        local allB = makeButton(mf, "ALL (PROFIT SNIPES)", 130, 20, function() selectDeTargetMat(nil) end)
        allB:SetPoint("TOPLEFT", 10, -28)
        allB._label:SetFont(STANDARD_TEXT_FONT, 9, "")
        mf._allBtn = allB

        local hint = mf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hint:SetPoint("LEFT", allB, "RIGHT", 8, 0)
        hint:SetFont(STANDARD_TEXT_FONT, 9, "")
        hint:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        hint:SetText("Click any mat to find AH greens/blues cheaper than buying it direct")

        mf._optBtns = {}
        local groups = (AM.Stats and AM.Stats.DE_MAT_GROUPS) or {}
        local colW = 146
        for gIdx, grp in ipairs(groups) do
            local xOff = 10 + (gIdx - 1) * (colW + 6)
            local hdr = mf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            hdr:SetPoint("TOPLEFT", xOff + 2, -54)
            hdr:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
            hdr:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            hdr:SetText(grp.title)

            for rIdx, item in ipairs(grp.items) do
                local b = makeButton(mf, item.short, colW, 20, onDeMatOptionClick)
                b:SetPoint("TOPLEFT", xOff, -68 - (rIdx - 1) * 21)
                b._label:ClearAllPoints()
                b._label:SetPoint("LEFT", 6, 0)
                b._label:SetJustifyH("LEFT")
                b._label:SetFont(STANDARD_TEXT_FONT, 9, "")
                local pLbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                pLbl:SetPoint("RIGHT", -5, 0)
                pLbl:SetJustifyH("RIGHT")
                pLbl:SetFont(STANDARD_TEXT_FONT, 8, "")
                pLbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                b._priceLbl = pLbl
                b._matID = item.id
                b._matName = item.name
                b._matShort = item.short
                table.insert(mf._optBtns, b)
            end
        end
        deMatPicker = mf
    end

    deMatPicker:ClearAllPoints()
    if anchorBtn then
        deMatPicker:SetPoint("TOPLEFT", anchorBtn, "BOTTOMLEFT", 0, -4)
    else
        deMatPicker:SetPoint("CENTER", UI.GetMainFrame(), "CENTER", 0, 20)
    end
    deMatPicker._allBtn:SetActive(deSnipeTargetMat == nil)
    for _, b in ipairs(deMatPicker._optBtns) do
        b:SetActive(deSnipeTargetMat == b._matID)
        local p = AM.Core and AM.Core.GetBestKnownPrice and AM.Core.GetBestKnownPrice(b._matID)
        b._priceLbl:SetText((p and p > 0) and AM.Core.FormatGold(p, true) or "--")
    end
    deMatPicker:Show()
end

-- Bag commodity picker modal (for adding to Market watchlist)
local function toggleBagPicker()
    if not UI.GetMainFrame() then return end
    if bagPicker and bagPicker:IsShown() then
        bagPicker:Hide()
        return
    end
    if not bagPicker then
        bagPicker = CreateFrame("Frame", nil, UI.GetMainFrame(), "BackdropTemplate")
        bagPicker:SetSize(300, 340)
        bagPicker:SetPoint("BOTTOMLEFT", UI.GetMainFrame(), "BOTTOMLEFT", 14, 44)
        bagPicker:SetFrameStrata("DIALOG")
        bagPicker:SetClampedToScreen(true)
        bagPicker:EnableMouse(true)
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
        local emptyTxt = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        emptyTxt:SetPoint("TOPLEFT", 6, -6)
        emptyTxt:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        emptyTxt:SetText("No stackable trade goods found in bags.")
        emptyTxt:Hide()
        bagPicker._emptyTxt = emptyTxt
        bagPicker._content = content
        bagPicker._rows = {}
    end

    local items = AM.Core.GetBagCommodities()
    local content = bagPicker._content
    for _, r in ipairs(bagPicker._rows) do r:Hide() end

    if #items == 0 then
        if bagPicker._emptyTxt then bagPicker._emptyTxt:Show() end
        content:SetHeight(32)
    else
        if bagPicker._emptyTxt then bagPicker._emptyTxt:Hide() end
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
                if AM.Core.GetWatchlist()[item.id] then
                    AM.Core.RemoveWatchItem(item.id)
                else
                    AM.Core.AddWatchItem(item.id)
                    state.selectedKey = item.id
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
    marketPanel = p
    -- Main-tab switches hide this panel; floating pickers are parented to mainFrame, so close them too
    p:HookScript("OnHide", function()
        if deMatPicker then deMatPicker:Hide() end
        if bagPicker then bagPicker:Hide() end
    end)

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
                state.selectedKey = w.dealAlerts[1].id
                state.marketLens = "BUY"
                UI.Refresh()
            elseif w.buyAlerts and w.buyAlerts[1] then
                state.selectedKey = w.buyAlerts[1].id
                state.marketLens = "BUY"
                UI.Refresh()
            end
        else
            if w.sellAlerts and w.sellAlerts[1] then
                local top = w.sellAlerts[1]
                if (AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()[top.id]) or not UI.IsTabVisible("ASSETS") then
                    state.selectedKey = top.id
                    state.marketLens = "SELL"
                    UI.Refresh()
                else
                    UI.OpenTab("ASSETS")
                end
            elseif w.dealAlerts and w.dealAlerts[1] then
                state.selectedKey = w.dealAlerts[1].id
                state.marketLens = "BUY"
                UI.Refresh()
            elseif w.buyAlerts and w.buyAlerts[1] then
                state.selectedKey = w.buyAlerts[1].id
                state.marketLens = "BUY"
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
    p._side = side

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
        state.selectedKey = AM.INDEX_KEY
        UI.Refresh()
    end)
    UI.AttachTooltip(tokenBtn, {
        title = "Realm Gathering Basket Index (Base 100)",
        lines = {
            "Tracks overall realm material prices compared to their baseline (100).",
            "Below 100 = Buyer's Market (mats are cheaper than usual — good time to stock up).",
            "Above 100 = Seller's Market (mats are pricey — great time to sell!).",
            "Click to view the Basket Index chart.",
        },
    }, "ANCHOR_RIGHT")
    p._tokenBtn = tokenBtn

    local modeRow = CreateFrame("Frame", nil, side)
    modeRow:SetHeight(20)
    modeRow:SetPoint("TOPLEFT", tokenBtn, "BOTTOMLEFT", 0, -5)
    modeRow:SetPoint("TOPRIGHT", tokenBtn, "BOTTOMRIGHT", 0, -5)
    local wlModeBtn = makeButton(modeRow, "WATCH", 54, 20, function()
        state.marketSideMode = "WATCHLIST"
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    wlModeBtn:SetPoint("LEFT", 0, 0)
    wlModeBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(wlModeBtn, {
        title = "Watchlist",
        lines = { "Your tracked items with price history, alerts, and Buy/Sell signals." },
    }, "ANCHOR_RIGHT")
    local essModeBtn = makeButton(modeRow, "RESTOCK", 60, 20, function()
        state.marketSideMode = "ESSENTIALS"
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    essModeBtn:SetPoint("LEFT", wlModeBtn, "RIGHT", 3, 0)
    essModeBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(essModeBtn, {
        title = "Consumable Restock",
        lines = { "Shows level-appropriate food, water, potions, and bandages you're low on — compares AH vs NPC vendor price." },
    }, "ANCHOR_RIGHT")
    local flipModeBtn = makeButton(modeRow, "FLIP", 46, 20, function()
        state.marketSideMode = "FLIPPER"
        state.flipperCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    flipModeBtn:SetPoint("LEFT", essModeBtn, "RIGHT", 3, 0)
    flipModeBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(flipModeBtn, {
        title = "AH Flip Finder",
        lines = {
            "Finds items currently listed way below their normal price so you can buy low and relist high.",
            "Ranked by estimated Net Profit % (after the 5% AH cut).",
        },
    }, "ANCHOR_RIGHT")
    local deModeBtn = makeButton(modeRow, "DE SNIPE", 61, 20, function()
        state.marketSideMode = "DESNIPE"
        state.deSnipeCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    deModeBtn:SetPoint("RIGHT", 0, 0)
    deModeBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(deModeBtn, {
        title = "Disenchant & Vendor Snipes",
        lines = {
            "Finds cheap AH gear worth MORE when disenchanted into dust/essences — or sold straight to an NPC vendor!",
        },
    }, "ANCHOR_RIGHT")
    p._wlModeBtn = wlModeBtn
    p._essModeBtn = essModeBtn
    p._flipModeBtn = flipModeBtn
    p._deModeBtn = deModeBtn

    local lensRow = CreateFrame("Frame", nil, side)
    lensRow:SetHeight(22)
    lensRow:SetPoint("TOPLEFT", modeRow, "BOTTOMLEFT", 0, -4)
    lensRow:SetPoint("TOPRIGHT", modeRow, "BOTTOMRIGHT", 0, -4)
    local buyLensBtn = makeButton(lensRow, "BUY LENS", 112, 20, function()
        state.marketLens = "BUY"
        UI.Refresh()
    end)
    buyLensBtn:SetPoint("LEFT", 0, 0)
    UI.AttachTooltip(buyLensBtn, {
        title = "Buy Lens (Bargain Hunter)",
        lines = { "Highlights items cheaper than their normal price in green so you can spot deals to buy." },
    }, "ANCHOR_RIGHT")
    local sellLensBtn = makeButton(lensRow, "SELL LENS", 112, 20, function()
        state.marketLens = "SELL"
        UI.Refresh()
    end)
    sellLensBtn:SetPoint("RIGHT", 0, 0)
    UI.AttachTooltip(sellLensBtn, {
        title = "Sell Lens (Profit Taker)",
        lines = { "Highlights items priced ABOVE normal in green so you know when to unload your stash." },
    }, "ANCHOR_RIGHT")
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
    UI.AttachTooltip(essCharBtn, {
        title = "Switch Restock Character",
        lines = { "Click to cycle between your characters and see consumables tuned for that character's level." },
    }, "ANCHOR_RIGHT")
    local essScanBtn = makeButton(essRow, "Scan", 50, 20, function()
        local list = p._lastEssentials or {}
        local ids = {}
        for _, it in ipairs(list) do table.insert(ids, it.id) end
        if AM.Scanner and AM.Scanner.ScanItemList then
            AM.Scanner.ScanItemList(ids)
        end
    end)
    essScanBtn:SetPoint("RIGHT", 0, 0)
    UI.AttachTooltip(essScanBtn, {
        title = "Scan Restock Items",
        lines = { "Checks live AH prices for every consumable in this restock list." },
    }, "ANCHOR_RIGHT")
    p._essRow = essRow
    p._essCharBtn = essCharBtn
    p._essScanBtn = essScanBtn

    -- Flipper sub-header (same vertical slot as lensRow when in FLIPPER mode)
    local flipRow = CreateFrame("Frame", nil, side)
    flipRow:SetHeight(22)
    flipRow:SetPoint("TOPLEFT", modeRow, "BOTTOMLEFT", 0, -4)
    flipRow:SetPoint("TOPRIGHT", modeRow, "BOTTOMRIGHT", 0, -4)
    flipRow:Hide()
    local flipGapBtn = makeButton(flipRow, "AIR GAP", 56, 20, function()
        flipperAirGap = not flipperAirGap
        state.flipperCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    flipGapBtn:SetPoint("LEFT", 0, 0)
    flipGapBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(flipGapBtn, {
        title = "Air-Gap Scoop Mode",
        lines = {
            "Finds sudden price gaps on the live AH where a few cheap listings sit way below the next price wall.",
            "Buy the cheap pocket and relist just under the wall — no long wait for a market rebound!",
        },
    }, "ANCHOR_RIGHT")
    local flipMatsBtn = makeButton(flipRow, "MATS", 50, 20, function()
        local cur = getFlipperPool()
        if flipperAirGap then
            setFlipperPool(cur == "GATHER" and "MATS" or "GATHER")
        else
            if cur == "MATS" then
                setFlipperPool("GATHER")
            elseif cur == "GATHER" then
                setFlipperPool("ALL")
            else
                setFlipperPool("MATS")
            end
        end
        state.flipperCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    flipMatsBtn:SetPoint("LEFT", flipGapBtn, "RIGHT", 3, 0)
    flipMatsBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(flipMatsBtn, {
        title = "Flip Commodity Pool (Click to Cycle)",
        lines = {
            "GATHER: Only Ore/Bars/Stone, Herbs, Cloth & Skins/Leather (pure gathering commodities).",
            "MATS: All stackable trade goods & consumables (hides BoE gear).",
            "ALL: Everything on the AH including BoE weapons & armor.",
            "Saved across reloads — works in both FLIP and AIR GAP modes.",
        },
    }, "ANCHOR_RIGHT")
    local flipFloodBtn = makeButton(flipRow, "FLOOD", 52, 20, function()
        flipperFloodOnly = not flipperFloodOnly
        state.flipperCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    flipFloodBtn:SetPoint("LEFT", flipMatsBtn, "RIGHT", 3, 0)
    flipFloodBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(flipFloodBtn, {
        title = "Supply-Flood Dips Only",
        lines = {
            "Only shows items whose current AH supply is higher than normal (e.g. 2x flood).",
            "Floods happen when lots of farmers list at once and temporarily tank the price — prime rebound targets!",
        },
    }, "ANCHOR_RIGHT")
    local flipCountLbl = flipRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    flipCountLbl:SetPoint("RIGHT", -2, 0)
    flipCountLbl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    flipCountLbl:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
    p._flipRow = flipRow
    p._flipGapBtn = flipGapBtn
    p._flipMatsBtn = flipMatsBtn
    p._flipFloodBtn = flipFloodBtn
    p._flipCountLbl = flipCountLbl

    -- DE Snipe sub-header (same vertical slot as lensRow when in DESNIPE mode)
    local deRow = CreateFrame("Frame", nil, side)
    deRow:SetHeight(22)
    deRow:SetPoint("TOPLEFT", modeRow, "BOTTOMLEFT", 0, -4)
    deRow:SetPoint("TOPRIGHT", modeRow, "BOTTOMRIGHT", 0, -4)
    deRow:Hide()
    local deMatBtn = makeButton(deRow, "MAT: ALL", 68, 20, function(self, btn)
        if btn == "RightButton" then
            selectDeTargetMat(nil)
        else
            toggleDeMatPicker(self)
        end
    end)
    deMatBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    deMatBtn:SetPoint("LEFT", 0, 0)
    deMatBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(deMatBtn, {
        title = "Target Enchanting Material Sourcing",
        lines = {
            "Pick a specific Dust, Essence, or Shard (e.g. Soul Dust) to find AH greens/blues that DE into it for LESS than buying the mat directly!",
            "Left-Click: choose material  ·  Right-Click: reset to ALL profit snipes.",
        },
    }, "ANCHOR_RIGHT")

    local deRoiBtn = makeButton(deRow, "ROI 10%+", 54, 20, function()
        if deSnipeMinRoi == 10 then
            deSnipeMinRoi = 20
        elseif deSnipeMinRoi == 20 then
            deSnipeMinRoi = 5
        else
            deSnipeMinRoi = 10
        end
        state.deSnipeCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    deRoiBtn:SetPoint("LEFT", deMatBtn, "RIGHT", 3, 0)
    deRoiBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(deRoiBtn, {
        title = "Minimum Return on Investment (ROI)",
        lines = {
            "Filters out thin-margin deals. Cycles minimum profit % between 5%+, 10%+, and 20%+ (after 5% AH cut).",
        },
    }, "ANCHOR_RIGHT")
    local deVendBtn = makeButton(deRow, "+VEND", 50, 20, function()
        deSnipeIncludeVendor = not deSnipeIncludeVendor
        state.deSnipeCache = nil
        if p._wlScroll and p._wlScroll.SetVerticalScroll then p._wlScroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    deVendBtn:SetPoint("LEFT", deRoiBtn, "RIGHT", 3, 0)
    deVendBtn._label:SetFont(STANDARD_TEXT_FONT, 8, "")
    UI.AttachTooltip(deVendBtn, {
        title = "Include Below-Vendor Deals",
        lines = {
            "Also highlights gear listed on the AH for LESS than an NPC vendor pays — instant, zero-risk profit!",
        },
    }, "ANCHOR_RIGHT")
    local deCountLbl = deRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    deCountLbl:SetPoint("LEFT", deVendBtn, "RIGHT", 4, 0) -- re-anchored in refreshMarket (deMatBtn when mat-filtered)
    deCountLbl:SetPoint("RIGHT", -2, 0)
    deCountLbl:SetJustifyH("RIGHT")
    deCountLbl:SetWordWrap(false)
    deCountLbl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    deCountLbl:SetTextColor(0.85, 0.27, 0.94, 1)
    p._deRow = deRow
    p._deMatBtn = deMatBtn
    p._deRoiBtn = deRoiBtn
    p._deVendBtn = deVendBtn
    p._deCountLbl = deCountLbl

    local wlScroll = CreateFrame("ScrollFrame", nil, side, "UIPanelScrollFrameTemplate")
    wlScroll:SetPoint("TOPLEFT", lensRow, "BOTTOMLEFT", 0, -5)
    wlScroll:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -24, 34)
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

    local watchEmpty = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    watchEmpty:SetPoint("TOPLEFT", wlScroll, "TOPLEFT", 8, -14)
    watchEmpty:SetPoint("RIGHT", wlScroll, "RIGHT", -8, 0)
    watchEmpty:SetJustifyH("LEFT")
    watchEmpty:SetWordWrap(true)
    watchEmpty:SetFont(STANDARD_TEXT_FONT, 10, "")
    watchEmpty:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    watchEmpty:SetText("No tracked items yet.\nDrop an item in the box below, enter an item ID and press Enter, or use + BAGS.")
    watchEmpty:Hide()
    p._watchEmpty = watchEmpty

    local deFooter = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    deFooter:SetPoint("BOTTOMLEFT", 8, 5)
    deFooter:SetPoint("BOTTOMRIGHT", -8, 5)
    deFooter:SetHeight(24)
    deFooter:SetJustifyH("LEFT")
    deFooter:SetJustifyV("MIDDLE")
    deFooter:SetWordWrap(true)
    deFooter:SetFont(STANDARD_TEXT_FONT, 8, "")
    deFooter:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    deFooter:SetText("Sorted by net profit (DE mats or NPC vendor).")
    deFooter:Hide()
    p._deFooter = deFooter

    local flipFooter = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    flipFooter:SetPoint("BOTTOMLEFT", 8, 5)
    flipFooter:SetPoint("BOTTOMRIGHT", -8, 5)
    flipFooter:SetHeight(24)
    flipFooter:SetJustifyH("LEFT")
    flipFooter:SetJustifyV("MIDDLE")
    flipFooter:SetWordWrap(true)
    flipFooter:SetFont(STANDARD_TEXT_FONT, 8, "")
    flipFooter:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    flipFooter:SetText("Sorted by net Flip ROI (after 5% cut). Click for chart.")
    flipFooter:Hide()
    p._flipFooter = flipFooter

    local essFooter = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    essFooter:SetPoint("BOTTOMLEFT", 8, 5)
    essFooter:SetPoint("BOTTOMRIGHT", -8, 5)
    essFooter:SetHeight(24)
    essFooter:SetJustifyH("LEFT")
    essFooter:SetJustifyV("MIDDLE")
    essFooter:SetWordWrap(true)
    essFooter:SetFont(STANDARD_TEXT_FONT, 8, "")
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
                state.selectedKey = id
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
            state.selectedKey = itemID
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
    local itemIconHit = CreateFrame("Frame", nil, main)
    itemIconHit:SetAllPoints(itemIcon)
    itemIconHit:EnableMouse(true)
    itemIconHit:SetScript("OnEnter", UI.ShowItemTooltip)
    itemIconHit:SetScript("OnLeave", UI.HideTooltip)
    p._itemIconHit = itemIconHit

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

    local horizons = { { "24H", 1 }, { "48H", 2 }, { "7D", 7 }, { "14D", 14 }, { "30D", 30 }, { "ALL", 0 } }
    p._horizonBtns = {}
    local prevH = nil
    for i = #horizons, 1, -1 do
        local label, days = horizons[i][1], horizons[i][2]
        local hb = makeButton(main, label, 32, 20, function()
            AM.settings.horizonDays = days
            UI.Refresh()
        end)
        if not prevH then
            hb:SetPoint("TOPRIGHT", main, "TOPRIGHT", -12, -10)
        else
            hb:SetPoint("RIGHT", prevH, "LEFT", -3, 0)
        end
        p._horizonBtns[days] = hb
        prevH = hb
    end
    if prevH then
        itemTitle:SetPoint("RIGHT", prevH, "LEFT", -8, 0)
        itemTitle:SetJustifyH("LEFT")
        itemTitle:SetWordWrap(false)
    end

    local baro = CreateFrame("Frame", nil, main, "BackdropTemplate")
    baro:SetHeight(40)
    baro:SetPoint("TOPLEFT", 12, -48)
    baro:SetPoint("TOPRIGHT", -12, -48)
    styleBox(baro, COLORS.bg, COLORS.border)
    p._baro = baro

    local baroVerdict = baro:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    baroVerdict:SetPoint("TOPLEFT", 10, -5)
    baroVerdict:SetJustifyH("LEFT")
    baroVerdict:SetWordWrap(false)
    baroVerdict:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    p._baroVerdict = baroVerdict

    -- Compact Deal Alert popup editor for Shopping Radar
    local alertPop = CreateFrame("Frame", nil, main, "BackdropTemplate")
    alertPop:SetSize(268, 86)
    alertPop:SetFrameStrata("DIALOG")
    alertPop:SetClampedToScreen(true)
    alertPop:EnableMouse(true)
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
        if state.selectedKey == AM.INDEX_KEY then alertPop:Hide(); return end
        local kind, val = AM.Core.ParseDealTarget(apBox:GetText() or "")
        if not kind then
            print("|cff38bdf8[Azeroth Meteorology]|r Enter a price (e.g. 1s 20c, 5g), % below typical (-10%), or clear.")
            return
        end
        local _, msg = AM.Core.SetWatchTarget(state.selectedKey, val, kind)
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
        if state.selectedKey == AM.INDEX_KEY then return end
        local an = p._lastAnalysis
        if an and an.buyTarget and an.buyTarget > 0 then
            AM.Core.SetWatchTarget(state.selectedKey, an.buyTarget)
            alertPop:Hide()
        else
            print("|cff38bdf8[Azeroth Meteorology]|r No bargain target calculated yet — enter a custom price.")
        end
    end)
    apP25:SetPoint("LEFT", apSave, "RIGHT", 6, 0)

    local apClear = makeButton(alertPop, "Clear", 50, 20, function()
        if state.selectedKey ~= AM.INDEX_KEY then AM.Core.SetWatchTarget(state.selectedKey, 0) end
        alertPop:Hide()
    end)
    apClear:SetPoint("LEFT", apP25, "RIGHT", 6, 0)

    local apClose = makeButton(alertPop, "×", 20, 20, function() alertPop:Hide() end)
    apClose:SetPoint("TOPRIGHT", -6, -5)
    p._alertPop = alertPop

    local alertBtn = makeButton(baro, "+ Deal Alert", 112, 30, function()
        if state.selectedKey == AM.INDEX_KEY then return end
        if alertPop:IsShown() then
            alertPop:Hide()
            return
        end
        local entry = AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()[state.selectedKey]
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
    alertBtn:SetPoint("RIGHT", baro, "RIGHT", -6, 0)
    alertBtn._label:SetFont(STANDARD_TEXT_FONT, 10, "")
    p._alertBtn = alertBtn

    local findBtn = makeButton(baro, "Find (AH)", 112, 30, function(self)
        if state.selectedKey == AM.INDEX_KEY then return end
        local nm = p._selectedItemName
        local opener = (AM.Core and AM.Core.OpenItemToBuy) or (AM.Core and AM.Core.SearchAHItem)
        if opener then
            local ok, msg
            if AM.Core and AM.Core.OpenItemToBuy then
                ok, msg = AM.Core.OpenItemToBuy(state.selectedKey, nm)
            else
                ok, msg = AM.Core.SearchAHItem(nm)
            end
            if not ok and msg then
                print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
            end
        end
    end)
    findBtn:SetPoint("RIGHT", alertBtn, "LEFT", -6, 0)
    findBtn._buyHoverWired = true
    findBtn:SetScript("OnEnter", function(self)
        local c = self._buyHoverBorder or COLORS.cyan
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        local info = self._buyTip
        if info then
            GameTooltip:AddLine(info.title, info.r, info.g, info.b)
            if info.line1 then GameTooltip:AddLine(info.line1, 0.85, 0.90, 0.95, true) end
            if info.line2 then GameTooltip:AddLine(info.line2, 0.62, 0.70, 0.80, true) end
        else
            GameTooltip:AddLine("Open in Auction House", 0.22, 0.74, 0.97)
        end
        GameTooltip:Show()
    end)
    findBtn:SetScript("OnLeave", function(self)
        local b = self._buyBorder or COLORS.border
        self:SetBackdropBorderColor(b[1], b[2], b[3], 1)
        GameTooltip:Hide()
    end)
    baroVerdict:SetPoint("RIGHT", findBtn, "LEFT", -10, 0)
    p._findBtn = findBtn

    local baroReceipt = baro:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    baroReceipt:SetPoint("BOTTOMLEFT", 10, 5)
    baroReceipt:SetPoint("RIGHT", findBtn, "LEFT", -10, 0)
    baroReceipt:SetJustifyH("LEFT")
    baroReceipt:SetWordWrap(false)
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
        { "Best Time to Trade", "Peak = local 6-hour block with highest median prices (best to sell).\nDip = cheapest 6-hour block (best to buy).\nSwitch the chart to TIDES for the full 7-day x 4-block heatmap." },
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

    local chartBar = buildMarketChartBar(main, baro, p)

    local chart = AM.Chart.Create(main)
    chart:SetPoint("TOPLEFT", chartBar, "BOTTOMLEFT", 0, -4)
    chart:SetPoint("BOTTOMRIGHT", strip, "TOPRIGHT", 0, 8)
    p._chart = chart
    chart:SetPointRemoveHandler(function(sample)
        local itemID = state.selectedKey
        if type(itemID) ~= "number" or not AM.region then return end
        local detail = string.format("%s (ID %d)\n%s\nCheapest: %s",
            p._selectedItemName or ("Item #" .. itemID), itemID,
            date("%Y-%m-%d %H:%M:%S", sample.t), AM.Core.FormatGold(sample.min))
        StaticPopup_Show("AZMET_REMOVE_CHART_POINT", detail, nil, {
            region = AM.region, itemID = itemID, sample = sample, t = sample.t, price = sample.min,
        })
    end)

    local function layoutSide()
        local pw = p:GetWidth()
        if not pw or pw < 400 then return end
        local sideW = math.min(310, math.max(242, math.floor(pw * 0.25)))
        side:SetWidth(sideW)
        local innerW = sideW - 12
        -- Proportionally distribute the 4 mode buttons across innerW
        local gap = 3
        local avail = innerW - gap * 3
        local w1 = math.floor(avail * 0.24)
        local w2 = math.floor(avail * 0.27)
        local w3 = math.floor(avail * 0.21)
        local w4 = avail - w1 - w2 - w3
        wlModeBtn:SetWidth(w1)
        essModeBtn:SetWidth(w2)
        flipModeBtn:SetWidth(w3)
        deModeBtn:SetWidth(w4)
        local halfW = math.floor((innerW - 4) / 2)
        buyLensBtn:SetWidth(halfW)
        sellLensBtn:SetWidth(innerW - 4 - halfW)
        essCharBtn:SetWidth(math.max(150, innerW - 56))
    end
    p:SetScript("OnSizeChanged", layoutSide)
    layoutSide()

    return p
end


-- Price-vs-median color styling for morphing Find -> BUY buttons
local BUY_PALETTE = {
    BARGAIN = {
        bg = { 0.05, 0.30, 0.18, 1 },
        border = { 0.20, 0.88, 0.56, 1 },
        hover = { 0.36, 1.00, 0.72, 1 },
        text = { 0.32, 1.00, 0.68, 1 },
    },
    FAIR = {
        bg = { 0.24, 0.16, 0.04, 1 },
        border = { 0.96, 0.62, 0.04, 1 },
        hover = { 1.00, 0.78, 0.28, 1 },
        text = { 1.00, 0.78, 0.25, 1 },
    },
    OVERPRICED = {
        bg = { 0.34, 0.06, 0.07, 1 },
        border = { 0.96, 0.26, 0.26, 1 },
        hover = { 1.00, 0.45, 0.45, 1 },
        text = { 1.00, 0.42, 0.42, 1 },
    },
    CAL = {
        bg = { 0.07, 0.18, 0.26, 1 },
        border = { 0.22, 0.74, 0.97, 1 },
        hover = { 0.45, 0.86, 1.00, 1 },
        text = { 0.28, 0.80, 1.00, 1 },
    },
    CLOSED = {
        bg = COLORS.panel,
        border = COLORS.border,
        hover = COLORS.cyan,
        text = COLORS.muted,
    },
}

local function classifyBuyTone(deltaPct, buyCode, hitTarget)
    if hitTarget or buyCode == "BUY" or (type(deltaPct) == "number" and deltaPct <= -10) then
        return "BARGAIN"
    elseif buyCode == "WAIT" or (type(deltaPct) == "number" and deltaPct >= 10) then
        return "OVERPRICED"
    elseif buyCode == "FLAT" or type(deltaPct) == "number" then
        return "FAIR"
    end
    return "CAL"
end

local function styleMorphBuyButton(btn, ahOpen, deltaPct, buyCode, hitTarget, isHero, curPrice, medPrice)
    if not btn then return end
    if not btn._buyHoverWired then
        btn._buyHoverWired = true
        btn:SetScript("OnEnter", function(self)
            local c = self._buyHoverBorder or COLORS.cyan
            self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        end)
        btn:SetScript("OnLeave", function(self)
            local b = self._buyBorder or COLORS.border
            self:SetBackdropBorderColor(b[1], b[2], b[3], 1)
        end)
    end
    if not ahOpen then
        local pal = BUY_PALETTE.CLOSED
        btn._buyBorder = pal.border
        btn._buyHoverBorder = pal.hover
        btn:SetBackdropColor(pal.bg[1], pal.bg[2], pal.bg[3], 1)
        btn:SetBackdropBorderColor(pal.border[1], pal.border[2], pal.border[3], 1)
        btn._label:SetTextColor(pal.text[1], pal.text[2], pal.text[3], 1)
        if isHero then
            btn:SetSize(112, 30)
            btn._label:SetFont(STANDARD_TEXT_FONT, 10, "")
            btn._label:SetText("Find (AH)")
            btn._buyTip = {
                title = "Open Auction House to Buy",
                r = 0.58, g = 0.64, b = 0.72,
                line1 = "When you are at the Auction House, this morphs into a color-coded BUY button.",
                line2 = "Green = bargain below typical · Amber = fair · Red = overpriced (hold off!).",
            }
        else
            btn._label:SetText("Find")
        end
        return
    end

    local tone = classifyBuyTone(deltaPct, buyCode, hitTarget)
    local pal = BUY_PALETTE[tone] or BUY_PALETTE.CAL
    btn._buyBorder = pal.border
    btn._buyHoverBorder = pal.hover
    btn:SetBackdropColor(pal.bg[1], pal.bg[2], pal.bg[3], 1)
    btn:SetBackdropBorderColor(pal.border[1], pal.border[2], pal.border[3], 1)
    btn._label:SetTextColor(pal.text[1], pal.text[2], pal.text[3], 1)

    if isHero then
        btn:SetSize(112, 30)
        btn._label:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
        local pctTag = (type(deltaPct) == "number") and string.format("%+.0f%%", deltaPct) or nil
        if tone == "BARGAIN" then
            btn._label:SetText(hitTarget and "BUY (DEAL!)" or (pctTag and ("BUY (" .. pctTag .. ")") or "BUY"))
        elseif tone == "OVERPRICED" then
            btn._label:SetText(pctTag and ("BUY (" .. pctTag .. "!)") or "BUY (HIGH!)")
        elseif tone == "FAIR" then
            btn._label:SetText(pctTag and ("BUY (" .. pctTag .. ")") or "BUY (FAIR)")
        else
            btn._label:SetText("BUY")
        end

        local priceLine = (curPrice and medPrice)
            and string.format("Current AH: %s  vs  Typical Median: %s (%s)",
                AM.Core.FormatGold(curPrice, true), AM.Core.FormatGold(medPrice, true), pctTag or "--")
            or (curPrice and ("Current AH: " .. AM.Core.FormatGold(curPrice, true)) or "Click to jump straight to this item's Buy screen.")

        if tone == "BARGAIN" then
            btn._buyTip = {
                title = "GOOD TIME TO BUY — Click to Open Buy Screen",
                r = 0.20, g = 0.88, b = 0.56,
                line1 = priceLine,
                line2 = "Jumps straight to this item's live Buy pane in Blizzard's Auction House.",
            }
        elseif tone == "OVERPRICED" then
            btn._buyTip = {
                title = "HOLD OFF — OVERPRICED ABOVE TYPICAL!",
                r = 0.98, g = 0.32, b = 0.32,
                line1 = priceLine,
                line2 = "Red warning: you are paying above normal market value. Click only if you need it now.",
            }
        elseif tone == "FAIR" then
            btn._buyTip = {
                title = "FAIR PRICE — Click to Open Buy Screen",
                r = 0.96, g = 0.68, b = 0.14,
                line1 = priceLine,
                line2 = "Near typical market median. Click to jump straight to Blizzard's Buy screen.",
            }
        else
            btn._buyTip = {
                title = "BUY — Open Item in Auction House",
                r = 0.22, g = 0.74, b = 0.97,
                line1 = priceLine,
                line2 = "Still calibrating typical median price. Click to open Blizzard's Buy screen.",
            }
        end
    else
        btn._label:SetText("Buy")
    end
end

local function onMarketFindClick(self)
    local nm = self._itemName
    local id = self._itemID
    if AM.Core and AM.Core.OpenItemToBuy then
        local ok, msg = AM.Core.OpenItemToBuy(id, nm)
        if not ok and msg then
            print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
        end
    elseif nm and nm ~= "" and AM.Core and AM.Core.SearchAHItem then
        local ok, msg = AM.Core.SearchAHItem(nm)
        if not ok and msg then
            print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
        end
    end
end

local function onMarketInspectClick(self)
    local p = self._panel
    if p and p._alertPop then p._alertPop:Hide() end
    local id = self._itemID
    if not id then return end
    if self._seedFromRealm and AM.Core and AM.Core.SeedHistoryFromRealmStats then
        AM.Core.SeedHistoryFromRealmStats(id)
    end
    state.selectedKey = id
    if self._forceBuyLens then
        state.marketLens = "BUY"
    end
    UI.Refresh()
end

local function onMarketWatchDelClick(self)
    if self._itemID then
        AM.Core.RemoveWatchItem(self._itemID)
    end
end

local function onDeRowEnter(self)
    local d = self._deData
    if not d then return end
    local isVend = (d.mode == "VENDOR")
    local isMat = (d.mode == "MAT")
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if isMat then
        GameTooltip:AddLine(d.name .. "  (Source: " .. tostring(d.matName) .. ")", 0.22, 0.74, 0.97)
        GameTooltip:AddDoubleLine("Cheapest AH Buyout:", AM.Core.FormatGold(d.min), 0.85, 0.90, 0.95, 0.22, 0.74, 0.97)
        if d.matAhPrice and d.matAhPrice > 0 then
            GameTooltip:AddDoubleLine("Buying " .. tostring(d.matName) .. " Direct:", AM.Core.FormatGold(d.matAhPrice) .. " / ea",
                0.85, 0.90, 0.95, 0.96, 0.62, 0.04)
        end
        local oddsNote = d.targetProb and string.format(" (%.0f%% x%.1f)", d.targetProb * 100, d.targetAvgQty or 1) or ""
        GameTooltip:AddDoubleLine("Expected " .. tostring(d.matName) .. ":", string.format("~%.2f / DE%s", d.expectedUnits or 0, oddsNote),
            0.85, 0.90, 0.95, 0.85, 0.27, 0.94)
        local rawSaveStr = (d.matAhPrice and d.matAhPrice > 0) and string.format(" (%+.0f%% vs AH)", -(d.rawSavePct or 0)) or ""
        GameTooltip:AddDoubleLine("Pure Cost / Unit (ignoring extras):", AM.Core.FormatGold(d.rawEffCost) .. rawSaveStr,
            0.85, 0.90, 0.95, (d.rawSavePct or 0) > 0 and 0.20 or 0.96, (d.rawSavePct or 0) > 0 and 0.83 or 0.62, (d.rawSavePct or 0) > 0 and 0.60 or 0.04)
        if (d.otherNetEV or 0) > 0 then
            local netSaveStr = (d.matAhPrice and d.matAhPrice > 0) and string.format(" (-%.0f%% vs AH!)", d.savePct or 0) or ""
            GameTooltip:AddDoubleLine("Net Cost / Unit (after bonus mats):", AM.Core.FormatGold(d.netEffCost) .. netSaveStr,
                0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
        end
    else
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
    end
    if d.de and d.de.drops and #d.de.drops > 0 then
        GameTooltip:AddLine(" ")
        local srcTag = d.de.calibrated and string.format("cal n=%d", d.de.empCasts or 0) or ("bracket " .. tostring(d.bracket or "?"))
        GameTooltip:AddLine(string.format("Expected Yields (ilvl %d %s · %s):", d.ilvl or 0, d.kind or "Gear", srcTag), 0.58, 0.64, 0.72)
        for _, dr in ipairs(d.de.drops) do
            local odds = dr.prob and string.format("%.0f%% x%.1f", dr.prob * 100, dr.avgQty or 1)
                or string.format("avg %.2f/DE", dr.avgQty or 0)
            local isTgt = isMat and (dr.id == d.matID)
            GameTooltip:AddDoubleLine("  " .. tostring(dr.name), odds .. " @ " .. AM.Core.FormatGold(dr.price or 0, true),
                isTgt and 0.22 or 0.85, isTgt and 0.74 or 0.90, isTgt and 0.97 or 0.95, 0.68, 0.76, 0.86)
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Click row for price history · Click Find at AH to open.", 0.55, 0.65, 0.75, true)
    GameTooltip:Show()
end

local function onFlipRowEnter(self)
    local d = self._flipData
    if not d then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if d.isAirGap then
        GameTooltip:AddLine(d.name .. "  (Commodity Air-Gap Scoop)", 0.22, 0.74, 0.97)
        GameTooltip:AddDoubleLine("Scoop Pocket:", string.format("x%s @ avg %s (Total: %s)",
            AM.Core.FormatQty(d.scoopQty), AM.Core.FormatGold(d.avgBuy), AM.Core.FormatGold(d.scoopCost)),
            0.85, 0.90, 0.95, 0.22, 0.74, 0.97)
        GameTooltip:AddDoubleLine("Next Listing Wall:", AM.Core.FormatGold(d.nextWall) .. string.format(" (+%d%% air gap)", d.gapPct or 0),
            0.85, 0.90, 0.95, 0.96, 0.62, 0.04)
        GameTooltip:AddDoubleLine("Bulk Supply (50% Book):", AM.Core.FormatGold(d.bulkPrice) .. string.format(" (%s listed · %d sellers)",
            AM.Core.FormatQty(d.qty), d.listings), 0.85, 0.90, 0.95, 0.89, 0.91, 0.94)
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Net @ Next Wall (after 5%):", "+" .. AM.Core.FormatGold(d.wallProfit) .. string.format(" (+%.0f%% ROI)", d.wallRoiPct or 0),
            0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
        if d.bulkProfit and d.bulkProfit > d.wallProfit then
            GameTooltip:AddDoubleLine("Net @ Bulk Supply (after 5%):", "+" .. AM.Core.FormatGold(d.bulkProfit) .. string.format(" (+%.0f%% ROI)", d.bulkRoiPct or 0),
                0.85, 0.90, 0.95, 0.20, 0.92, 0.55)
        end
        GameTooltip:AddDoubleLine("Pocket Share:", string.format("%.0f%% of live supply · %s", d.pocketPct or 0, d.category or "Trade"),
            0.75, 0.82, 0.90, 0.89, 0.91, 0.94)
        if d.velTier then
            local vr, vg, vb = (d.velTier == "FAST") and 0.20 or ((d.velTier == "MED") and 0.22 or 0.96),
                (d.velTier == "FAST") and 0.83 or ((d.velTier == "MED") and 0.74 or 0.62),
                (d.velTier == "FAST") and 0.60 or ((d.velTier == "MED") and 0.97 or 0.04)
            GameTooltip:AddDoubleLine("Supply Burn (Velocity):",
                string.format("%s (%.0f%%/scan · ~%su/scan)", d.velTier, d.burnPct or 0, AM.Core.FormatQty(math.floor((d.avgDropUnits or 0) + 0.5))),
                0.75, 0.82, 0.90, vr, vg, vb)
        end
        local ageMin = math.floor((d.scanAge or 0) / 60)
        local ageStr = (ageMin < 1) and "just now" or (ageMin < 60 and (ageMin .. "m ago") or string.format("%dh %dm ago", math.floor(ageMin / 60), ageMin % 60))
        GameTooltip:AddDoubleLine("Scan Freshness:", ageStr .. " (ignores historical median)", 0.58, 0.64, 0.72, 0.75, 0.82, 0.90)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click Find at AH to open & scoop immediately.", 0.55, 0.65, 0.75, true)
        GameTooltip:Show()
        return
    end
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
    GameTooltip:AddDoubleLine("Proven Rebounds (bnc):", string.format("%d of %d past dips bounced back (%d scans · %s)", d.rebounds, d.dips, d.samples, d.confidence), 0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("FAST/MED/SLOW = how fast listings sell · flood = extra supply pushing price down.", 0.52, 0.62, 0.72, true)
    GameTooltip:AddLine("Click row to inspect price chart · Click Buy/Find at AH to open.", 0.55, 0.65, 0.75, true)
    GameTooltip:Show()
end

local function onEssBuyClick(self)
    if self._essMode == "CLOSED" then
        print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House to quote or open Essentials.")
        return
    end
    local item = self._essItem
    if not item then return end
    if self._essMode == "OPEN" then
        if AM.Scanner and AM.Scanner.OpenEssentialInAH then
            AM.Scanner.OpenEssentialInAH(item.name)
        end
    elseif self._essMode == "QUOTE" then
        if AM.Scanner and AM.Scanner.StartEssentialQuote then
            AM.Scanner.StartEssentialQuote(item.id, item.stack, item.name)
        end
    end
end

local function onEssRowEnter(self)
    local item = self._essItem
    if not item then return end
    local pb = self._essPB
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(item.name .. " (x" .. item.stack .. " stack)", 0.22, 0.74, 0.97)
    GameTooltip:AddDoubleLine("In Your Bags:", tostring(item.inBags or 0), 0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
    if pb and pb.status == "QUOTED" and pb.totalPrice then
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
end

local function refreshMarket(p)
    local horizon = AM.settings.horizonDays or 7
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
    local tc = (state.selectedKey == AM.INDEX_KEY) and COLORS.cyan or COLORS.border
    p._tokenBtn:SetBackdropBorderColor(tc[1], tc[2], tc[3], 1)

    local wl = AM.Core.GetSortedWatchlist()
    local isEssMode = (state.marketSideMode == "ESSENTIALS")
    local isFlipMode = (state.marketSideMode == "FLIPPER")
    local isDeMode = (state.marketSideMode == "DESNIPE")
    local isWlMode = (not isEssMode) and (not isFlipMode) and (not isDeMode)
    if isWlMode and (not state.selectedKey) then
        state.selectedKey = (#wl > 0) and wl[1].id or AM.INDEX_KEY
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
    p._watchEmpty:SetShown(isWlMode and #wl == 0)
    if p._essFooter then p._essFooter:SetShown(isEssMode) end
    if p._flipFooter then p._flipFooter:SetShown(isFlipMode) end
    if p._deFooter then p._deFooter:SetShown(isDeMode) end
    if not isDeMode and deMatPicker then deMatPicker:Hide() end

    for _, r in ipairs(p._wlRows) do r:Hide() end
    for _, r in ipairs(p._essRows or {}) do r:Hide() end
    for _, r in ipairs(p._flipRows or {}) do r:Hide() end
    for _, r in ipairs(p._deRows or {}) do r:Hide() end

    local essByID = {}
    local flipByID = {}
    local deByID = {}
    local wlW = math.max(206, (p._wlScroll and p._wlScroll:GetWidth() or 212) - 4)
    p._wlContent:SetWidth(wlW)

    if isDeMode then
        local cacheKey = tostring(deSnipeTargetMat or "ALL") .. "|" .. tostring(deSnipeMinRoi) .. "|" .. tostring(deSnipeIncludeVendor) .. "|" .. tostring(AM.region and AM.region.lastFullScan or 0)
        if not state.deSnipeCache or deSnipeCacheKey ~= cacheKey then
            if deSnipeTargetMat and AM.Stats and AM.Stats.GetDisenchantSourcesForMat then
                local list, ahP = AM.Stats.GetDisenchantSourcesForMat(deSnipeTargetMat)
                state.deSnipeCache = list or {}
                deSnipeMatAhPrice = ahP
            else
                state.deSnipeCache = (AM.Stats and AM.Stats.GetDisenchantSnipes)
                    and AM.Stats.GetDisenchantSnipes({ minRoiPct = deSnipeMinRoi, includeVendor = deSnipeIncludeVendor }) or {}
                deSnipeMatAhPrice = nil
            end
            deSnipeCacheKey = cacheKey
        end
        local snipes = state.deSnipeCache
        local isMatFilter = (deSnipeTargetMat ~= nil)
        if p._deMatBtn then
            if isMatFilter then
                local mn = (AM.Stats and AM.Stats.DE_MAT_NAMES and AM.Stats.DE_MAT_NAMES[deSnipeTargetMat]) or ("Mat #" .. tostring(deSnipeTargetMat))
                if #mn > 15 then mn = mn:sub(1, 13) .. ".." end
                p._deMatBtn:SetWidth(116)
                p._deMatBtn._label:SetText(mn .. " ×")
                p._deMatBtn:SetActive(true)
            else
                p._deMatBtn:SetWidth(68)
                p._deMatBtn._label:SetText("MAT: ALL")
                p._deMatBtn:SetActive(false)
            end
        end
        if p._deRoiBtn then
            p._deRoiBtn:SetShown(not isMatFilter)
            p._deRoiBtn._label:SetText(string.format("ROI %d%%+", deSnipeMinRoi))
            p._deRoiBtn:SetActive(true)
        end
        if p._deVendBtn then
            p._deVendBtn:SetShown(not isMatFilter)
            p._deVendBtn._label:SetText(deSnipeIncludeVendor and "+VEND" or "DE ONLY")
            p._deVendBtn:SetActive(deSnipeIncludeVendor)
        end
        if p._deCountLbl then
            p._deCountLbl:ClearAllPoints()
            p._deCountLbl:SetPoint("RIGHT", -2, 0)
            if isMatFilter then
                -- ROI/VEND buttons are hidden in mat mode: start right after the (wider) mat button so text never overlaps it
                p._deCountLbl:SetPoint("LEFT", p._deMatBtn, "RIGHT", 4, 0)
                if deSnipeMatAhPrice and deSnipeMatAhPrice > 0 then
                    p._deCountLbl:SetText(string.format("%d · AH %s", #snipes, AM.Core.FormatGold(deSnipeMatAhPrice, true)))
                else
                    local shortMat = nil
                    for _, grp in ipairs((AM.Stats and AM.Stats.DE_MAT_GROUPS) or {}) do
                        for _, it in ipairs(grp.items or {}) do
                            if it.id == deSnipeTargetMat then shortMat = it.short or it.name break end
                        end
                        if shortMat then break end
                    end
                    shortMat = shortMat or (AM.Stats and AM.Stats.DE_MAT_NAMES and AM.Stats.DE_MAT_NAMES[deSnipeTargetMat]) or "mat"
                    p._deCountLbl:SetText("Scan AH for " .. shortMat)
                end
            else
                p._deCountLbl:SetPoint("LEFT", p._deVendBtn or p._deMatBtn, "RIGHT", 4, 0)
                p._deCountLbl:SetText(string.format("%d", #snipes))
            end
        end

        local ahOpen = AM.Scanner and AM.Scanner.GetStatus().ahOpen
        local rowH = 58
        for i, d in ipairs(snipes) do
            deByID[d.id] = d
            local r = p._deRows[i]
            if not r then
                r = CreateFrame("Button", nil, p._wlContent, "BackdropTemplate")
                r:SetSize(wlW, rowH)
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
                r._find = makeButton(r, "Find", 38, 16, onMarketFindClick)
                r._find:SetPoint("BOTTOMRIGHT", -5, 4)
                r._find._label:SetFont(STANDARD_TEXT_FONT, 8, "")
                r._panel = p
                r._seedFromRealm = true
                r._forceBuyLens = true
                r:SetScript("OnEnter", onDeRowEnter)
                r:SetScript("OnLeave", UI.HideTooltip)
                r:SetScript("OnClick", onMarketInspectClick)
                p._deRows[i] = r
            end

            local isSel = (state.selectedKey == d.id)
            local isVend = (d.mode == "VENDOR")
            local isMat = (d.mode == "MAT")
            local borderCol = isSel and COLORS.cyan or (isMat and { 0.22, 0.74, 0.97, 0.85 } or (isVend and COLORS.emerald or { 0.65, 0.25, 0.78, 1 }))
            r:SetSize(wlW, rowH)
            styleBox(r, isSel and COLORS.panelHi or COLORS.bg, borderCol)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * (rowH + 4))
            r._ico:SetTexture(d.icon or AM.Core.GetItemIcon(d.id))
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(d.name)

            if isMat then
                r._prof:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
                if d.matAhPrice and d.matAhPrice > 0 then
                    r._prof:SetText(string.format("-%.0f%%", math.max(0, d.savePct or 0)))
                else
                    r._prof:SetText(AM.Core.FormatGold(d.netEffCost, true) .. "/ea")
                end
                r._prices:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                local vsStr = (d.matAhPrice and d.matAhPrice > 0) and (" vs " .. AM.Core.FormatGold(d.matAhPrice, true)) or ""
                r._prices:SetText(string.format("%s -> ~%s/ea%s",
                    AM.Core.FormatGold(d.min, true), AM.Core.FormatGold(d.netEffCost, true), vsStr))
                local qTag = (d.quality == 3) and "Blue" or "Grn"
                local kTag = (d.kind == "Weapon") and "Wpn" or "Arm"
                r._meta:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                r._meta:SetText(string.format("|cff38bdf8~%.1fx|r · %s %s i%d · %dL", d.expectedUnits or 0, qTag, kTag, d.ilvl or 0, d.listings or 1))
            else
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
            end

            r._deData = d
            r._itemID = d.id
            r._find._itemID = d.id
            r._find._itemName = d.name
            styleMorphBuyButton(r._find, ahOpen, -25, "BUY", true, false)
            r:Show()
        end
        p._wlContent:SetHeight(math.max(1, #snipes * (rowH + 4)))
    elseif isFlipMode then
        local flipPool = getFlipperPool()
        local isGather = (flipPool == "GATHER")
        local cacheKey = tostring(flipperAirGap) .. "|" .. tostring(flipPool) .. "|" .. tostring(flipperFloodOnly) .. "|" .. tostring(AM.region and AM.region.lastFullScan or 0)
        if not state.flipperCache or flipperCacheKey ~= cacheKey then
            if flipperAirGap then
                state.flipperCache = (AM.Stats and AM.Stats.GetCommodityAirGaps)
                    and AM.Stats.GetCommodityAirGaps({ gatherOnly = isGather }) or {}
            else
                state.flipperCache = (AM.Stats and AM.Stats.GetFlipperOpportunities)
                    and AM.Stats.GetFlipperOpportunities({
                        gatherOnly = isGather,
                        matsOnly = (flipPool ~= "ALL"),
                        requireFlood = flipperFloodOnly,
                    }) or {}
            end
            flipperCacheKey = cacheKey
        end
        local deals = state.flipperCache
        if p._flipGapBtn then
            p._flipGapBtn:SetActive(flipperAirGap)
        end
        if p._flipMatsBtn then
            p._flipMatsBtn:Show()
            if flipperAirGap then
                p._flipMatsBtn._label:SetText(isGather and "GATHER" or "TRADE")
                p._flipMatsBtn:SetActive(isGather)
            else
                p._flipMatsBtn._label:SetText(flipPool)
                p._flipMatsBtn:SetActive(flipPool ~= "ALL")
            end
        end
        if p._flipFloodBtn then
            p._flipFloodBtn:SetShown(not flipperAirGap)
            p._flipFloodBtn._label:SetText(flipperFloodOnly and "FLOOD" or "DIPS")
            p._flipFloodBtn:SetActive(flipperFloodOnly)
        end
        if p._flipCountLbl then
            if flipperAirGap then
                p._flipCountLbl:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
                p._flipCountLbl:SetText(string.format("%d gap%s", #deals, (#deals == 1) and "" or "s"))
            else
                p._flipCountLbl:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
                p._flipCountLbl:SetText(string.format("%d deal%s", #deals, (#deals == 1) and "" or "s"))
            end
        end
        if p._flipFooter then
            if flipperAirGap then
                p._flipFooter:SetText(isGather
                    and "Live gaps: Ore, Herbs, Cloth & Skins. Full AH to refresh."
                    or "Live price gaps (ignores history). Full AH to refresh.")
            else
                p._flipFooter:SetText(isGather
                    and "Gathering only (Ore, Herbs, Cloth, Skins). Click for chart."
                    or "Sorted by net Flip ROI (after 5% cut). Click for chart.")
            end
        end

        local ahOpen = AM.Scanner and AM.Scanner.GetStatus().ahOpen
        local rowH = 58
        for i, d in ipairs(deals) do
            flipByID[d.id] = d
            local r = p._flipRows[i]
            if not r then
                r = CreateFrame("Button", nil, p._wlContent, "BackdropTemplate")
                r:SetSize(wlW, rowH)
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
                r._find = makeButton(r, "Find", 38, 16, onMarketFindClick)
                r._find:SetPoint("BOTTOMRIGHT", -5, 4)
                r._find._label:SetFont(STANDARD_TEXT_FONT, 8, "")
                r._panel = p
                r._seedFromRealm = true
                r._forceBuyLens = true
                r:SetScript("OnEnter", onFlipRowEnter)
                r:SetScript("OnLeave", UI.HideTooltip)
                r:SetScript("OnClick", onMarketInspectClick)
                p._flipRows[i] = r
            end

            local isSel = (state.selectedKey == d.id)
            r:SetSize(wlW, rowH)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * (rowH + 4))
            r._ico:SetTexture(d.icon or AM.Core.GetItemIcon(d.id))
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(d.name)

            if d.isAirGap then
                local borderCol = isSel and COLORS.cyan or (((d.wallProfit or 0) >= 5000 or (d.gapPct or 0) >= 25) and COLORS.amber or COLORS.emerald)
                styleBox(r, isSel and COLORS.panelHi or COLORS.bg, borderCol)
                local rc = ((d.wallProfit or 0) >= 5000) and COLORS.amber or COLORS.emerald
                r._roi:SetTextColor(rc[1], rc[2], rc[3], 1)
                r._roi:SetText("+" .. AM.Core.FormatGold(d.wallProfit, true))

                r._prices:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                r._prices:SetText(string.format("%s -> %s (bulk %s)",
                    AM.Core.FormatGold(d.avgBuy, true), AM.Core.FormatGold(d.nextWall, true), AM.Core.FormatGold(d.bulkPrice, true)))

                r._meta:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
                r._meta:SetText(string.format("x%s (%s) · +%.0f%% · %s",
                    AM.Core.FormatQty(d.scoopQty), AM.Core.FormatGold(d.scoopCost, true), d.wallRoiPct or 0, d.category or "Trade"))
            else
                local borderCol = isSel and COLORS.cyan or ((d.confidence == "HIGH") and COLORS.emerald or COLORS.border)
                styleBox(r, isSel and COLORS.panelHi or COLORS.bg, borderCol)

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
            end

            r._flipData = d
            r._itemID = d.id
            r._find._itemID = d.id
            r._find._itemName = d.name
            styleMorphBuyButton(r._find, ahOpen, -20, "BUY", false, false)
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
                r:SetSize(wlW, rowH)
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
                r._buy = makeButton(r, "Quote", 72, 20, onEssBuyClick)
                r._buy:SetPoint("BOTTOMRIGHT", -6, 5)
                r._cancel = makeButton(r, "×", 18, 20, function()
                    if AM.Scanner and AM.Scanner.CancelPendingBuy then AM.Scanner.CancelPendingBuy() end
                end)
                r._cancel:SetPoint("RIGHT", r._buy, "LEFT", -3, 0)
                r._cancel:Hide()
                r._panel = p
                r._seedFromRealm = true
                r._forceBuyLens = true
                r:SetScript("OnEnter", onEssRowEnter)
                r:SetScript("OnLeave", UI.HideTooltip)
                r:SetScript("OnClick", onMarketInspectClick)
                p._essRows[i] = r
            end

            local isSel = (state.selectedKey == item.id)
            local isThisPB = pb and pb.itemID == item.id and pb.qty == item.stack
            local borderCol = isSel and COLORS.cyan or (item.vendorTrap and COLORS.amber or COLORS.border)
            r:SetSize(wlW, rowH)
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
                r._buy._essMode = "CLOSED"
            elseif isThisPB and pb.status == "SEARCHING" then
                r._buy:SetWidth(72)
                r._buy._label:SetText("Quoting...")
                r._buy:SetActive(true)
                r._buy:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
                r._buy._label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
                r._buy._essMode = nil
            elseif isThisPB and pb.status == "QUOTED" then
                r._buy:SetWidth(76)
                r._buy._label:SetText("AH: " .. AM.Core.FormatGold(pb.totalPrice, true))
                r._buy:SetActive(true)
                r._buy:SetBackdropColor(0.08, 0.24, 0.17, 1)
                r._buy:SetBackdropBorderColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
                r._buy._label:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
                r._cancel:Show()
                r._buy._essMode = "OPEN"
            else
                r._buy:SetWidth(72)
                r._buy._label:SetText("Quote x" .. item.stack)
                r._buy:SetActive(false)
                r._buy._essMode = "QUOTE"
            end

            r._itemID = item.id
            r._essItem = item
            r._essPB = isThisPB and pb or nil
            r._buy._essItem = item
            r:Show()
        end
        p._wlContent:SetHeight(math.max(1, #essList * (rowH + 4)))
    else
        for i, entry in ipairs(wl) do
            local r = p._wlRows[i]
            if not r then
                r = CreateFrame("Button", nil, p._wlContent, "BackdropTemplate")
                r:SetSize(wlW, 38)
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
                r._find = makeButton(r, "Find", 38, 15, onMarketFindClick)
                r._find:SetPoint("BOTTOMRIGHT", -4, 3)
                r._find._label:SetFont(STANDARD_TEXT_FONT, 8, "")
                r._panel = p
                r:SetScript("OnClick", onMarketInspectClick)
                r:SetScript("OnEnter", UI.ShowItemTooltip)
                r:SetScript("OnLeave", UI.HideTooltip)
                r._del:SetScript("OnClick", onMarketWatchDelClick)
                p._wlRows[i] = r
            end

            local hist = AM.Core.GetHistory(entry.id)
            local an = AM.Stats.Analyze(hist, horizon, minSamples)
            local isSel = (state.selectedKey == entry.id)
            local ahOpenNow = AM.Scanner and AM.Scanner.GetStatus().ahOpen

            r:SetSize(wlW, 38)
            styleBox(r, isSel and COLORS.panelHi or COLORS.bg, isSel and COLORS.cyan or COLORS.border)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 41)
            r._ico:SetTexture(entry.icon or AM.Core.GetItemIcon(entry.id))
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(entry.name or ("Item #" .. entry.id))
            r._price:SetText(an.current and AM.Core.FormatGold(an.current, true) or "unscanned")
            local isBuyLens = (state.marketLens == "BUY")
            local effTgt = AM.Core.GetEffectiveWatchTarget(entry, an.median)
            local hitTarget = (effTgt and effTgt > 0 and an.current and an.current > 0 and an.current <= effTgt)
            local bc = hitTarget and COLORS.amber or (isBuyLens and (an.buyColor or an.color) or an.color)
            local bTxt = hitTarget and "DEAL!" or (isBuyLens and (an.buyCode or an.verdictCode) or (an.isBait and "BAIT" or an.verdictCode))
            r._badge:SetTextColor(bc[1], bc[2], bc[3], 1)
            r._badge:SetText(bTxt)
            r._itemID = entry.id
            r._tooltipItemID = entry.id
            r._del._itemID = entry.id
            r._find._itemID = entry.id
            r._find._itemName = entry.name
            styleMorphBuyButton(r._find, ahOpenNow, an.deltaPct, an.buyCode, hitTarget, false)
            r:Show()
        end
        p._wlContent:SetHeight(math.max(1, #wl * 41))
    end

    local isIndex = (state.selectedKey == AM.INDEX_KEY)
    local sectorKey = state.marketSectorKey or "ALL"
    local hist
    if isIndex and AM.Stats and AM.Stats.BuildSectorIndexHistory then
        hist = AM.Stats.BuildSectorIndexHistory(sectorKey)
    else
        hist = AM.Core.GetHistory(state.selectedKey)
    end
    local an = AM.Stats.Analyze(hist, horizon, minSamples)
    p._lastAnalysis = an

    local chartMode = state.marketChartMode or "PRICE"
    if isIndex and chartMode == "DEPTH" then chartMode = "PRICE" end
    if p._chartModeBtns then
        for k, b in pairs(p._chartModeBtns) do
            if k == "DEPTH" then
                b:SetShown(not isIndex)
            else
                b:Show()
            end
            b:SetActive(k == chartMode)
        end
    end
    if p._sectorRow then
        p._sectorRow:SetShown(isIndex)
        if isIndex and p._sectorBtns then
            for k, sb in pairs(p._sectorBtns) do
                sb:SetActive(k == sectorKey)
            end
        end
    end
    if p._chartBarHint then
        if isIndex then
            p._chartBarHint:SetText("")
        elseif chartMode == "TIDES" then
            p._chartBarHint:SetText("|cff64748b2D Median Heatmap (hover boxes)|r")
        elseif chartMode == "DEPTH" then
            p._chartBarHint:SetText("|cff38bdf8Wall Buyout Calc (click any tier)|r")
        elseif an.horizonFallback and horizon > 0 then
            p._chartBarHint:SetText("|cfff59e0bShowing all-time (0 scans in window)|r")
        else
            p._chartBarHint:SetText("")
        end
    end

    if isIndex then
        p._selectedItemName = nil
        if p._itemIconHit then p._itemIconHit._tooltipItemID = nil end
        p._itemIcon:SetTexture(133784)
        local sDef = (AM.Stats and AM.Stats.GetSectorDef) and AM.Stats.GetSectorDef(sectorKey) or nil
        p._itemTitle:SetText(sDef and sDef.title or "Gathering Basket Index (Base 100)")
        local latestPt = hist and hist[#hist]
        local cCount = latestPt and latestPt.constituents or nil
        local cTag = (cCount and cCount > 0) and string.format("  ·  %d items", cCount) or ""
        p._itemSub:SetText(an.current
            and string.format("Index: %.1f  ·  %d points%s  ·  %s", an.current, an.nTotal, cTag, sDef and sDef.desc or "Trimmed equal-weight")
            or ("Run FULL AH or scan items to build " .. (sDef and sDef.title or "this index")))
        if p._alertBtn then p._alertBtn:Hide() end
        if p._findBtn then p._findBtn:Hide() end
        if p._alertPop then p._alertPop:Hide() end
        if p._baroReceipt then
            p._baroReceipt:ClearAllPoints()
            p._baroReceipt:SetPoint("BOTTOMLEFT", 10, 5)
            p._baroReceipt:SetPoint("RIGHT", p._baroReceipt:GetParent(), "RIGHT", -10, 0)
        end
    else
        if p._baroReceipt and p._findBtn then
            p._baroReceipt:ClearAllPoints()
            p._baroReceipt:SetPoint("BOTTOMLEFT", 10, 5)
            p._baroReceipt:SetPoint("RIGHT", p._findBtn, "LEFT", -10, 0)
        end
        local entry = AM.Core.GetWatchlist()[state.selectedKey]
        local essItem = essByID[state.selectedKey]
        local flipItem = flipByID[state.selectedKey]
        local deItem = deByID[state.selectedKey]
        local cName, _, _, cIcon
        if (not entry) and AM.Core and AM.Core.GetCachedItemBasic then
            cName, _, _, cIcon = AM.Core.GetCachedItemBasic(state.selectedKey)
        end
        local dispName = (entry and entry.name) or (essItem and essItem.name) or (flipItem and flipItem.name) or (deItem and deItem.name) or cName or ("Item #" .. tostring(state.selectedKey))
        p._selectedItemName = dispName
        if p._itemIconHit then p._itemIconHit._tooltipItemID = state.selectedKey end
        p._itemIcon:SetTexture((entry and entry.icon) or (essItem and essItem.icon) or (flipItem and flipItem.icon) or (deItem and deItem.icon) or cIcon or AM.Core.GetItemIcon(state.selectedKey))
        p._itemTitle:SetText(dispName)
        local curStr = an.current and AM.Core.FormatGold(an.current) or "--"
        local qtyStr = an.supplyCur and (AM.Core.FormatQty(an.supplyCur) .. " listed") or "no scans yet"
        p._itemSub:SetText(string.format("Cheapest AH: %s   ·   %s   ·   ID %d", curStr, qtyStr, state.selectedKey))
        local effTgt, tgtLbl = AM.Core.GetEffectiveWatchTarget(entry, an.median)
        local hitDeal = (effTgt and effTgt > 0 and an.current and an.current > 0 and an.current <= effTgt)
        local ahOpenHero = AM.Scanner and AM.Scanner.GetStatus().ahOpen
        if p._findBtn then
            p._findBtn:Show()
            styleMorphBuyButton(p._findBtn, ahOpenHero, an.deltaPct, an.buyCode, hitDeal, true, an.current, an.median)
        end
        if p._alertBtn then
            p._alertBtn:Show()
            if tgtLbl then
                p._alertBtn._label:SetText((hitDeal and "DEAL <= " or "Alert <= ") .. tgtLbl)
                p._alertBtn:SetActive(true)
                if hitDeal then
                    p._alertBtn:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                    p._alertBtn._label:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                end
            else
                p._alertBtn._label:SetText("+ Deal Alert")
                p._alertBtn:SetActive(false)
            end
        end
        if state.openAlertPopupOnRefresh and p._alertPop and p._alertBtn then
            state.openAlertPopupOnRefresh = false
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

    if p._buyLensBtn then p._buyLensBtn:SetActive(state.marketLens == "BUY") end
    if p._sellLensBtn then p._sellLensBtn:SetActive(state.marketLens == "SELL") end
    local isBuyLens = (state.marketLens == "BUY") and (not isIndex)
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
        local vel = AM.Stats and AM.Stats.GetSupplyVelocity and AM.Stats.GetSupplyVelocity(state.selectedKey)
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

    if chartMode == "TIDES" and AM.Stats and AM.Stats.BuildTidesHeatmap then
        p._chart:SetTides(AM.Stats.BuildTidesHeatmap(hist, isIndex))
    elseif chartMode == "DEPTH" and (not isIndex) and AM.Stats and AM.Stats.GetDepthProfile then
        p._chart:SetDepth(AM.Stats.GetDepthProfile(state.selectedKey))
    else
        local tradeOv = (not isIndex and AM.Ledger and AM.Ledger.GetItemTradeOverlay)
            and AM.Ledger.GetItemTradeOverlay(state.selectedKey, p._selectedItemName) or nil
        p._chart:SetData(an, isIndex, tradeOv)
    end
end


UI.RegisterTab("MARKET", buildMarketTab, refreshMarket)
