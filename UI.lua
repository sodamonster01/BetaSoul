local _, AM = ...

AM.UI = {}
local UI = AM.UI

local mainFrame = nil
local ahDockBtn = nil
local minimapBtn = nil
local refreshPending = false
local resizePending = false

-- Shared cross-tab state (read/written by UI_Market, UI_Trade, UI_Empire, UI_Gear)
UI.State = {
    activeTab = "MARKET",
    selectedKey = AM.INDEX_KEY,
    marketLens = "BUY",             -- BUY | SELL
    marketSideMode = "WATCHLIST",   -- WATCHLIST | ESSENTIALS | FLIPPER | DESNIPE
    openAlertPopupOnRefresh = false,
    flipperCache = nil,
    deSnipeCache = nil,
}
local state = UI.State

-- Tab registry populated by UI_Market.lua, UI_Trade.lua, UI_Empire.lua, UI_Gear.lua
UI.Tabs = {}
function UI.RegisterTab(key, buildFn, refreshFn)
    UI.Tabs[key] = { build = buildFn, refresh = refreshFn }
end

function UI.GetMainFrame()
    return mainFrame
end

-- =========================================================================
-- THEME PALETTE & SHARED WIDGET PRIMITIVES
-- =========================================================================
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
UI.COLORS = COLORS

UI.QUAL_COLORS = {
    [2] = { 0.12, 1.00, 0.00 },
    [3] = { 0.25, 0.65, 1.00 },
    [4] = { 0.68, 0.35, 0.96 },
    [5] = { 1.00, 0.50, 0.00 },
}

local BACKDROP_SOLID = {
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Buttons\\WHITE8x8",
    edgeSize = 1,
}

local function styleBox(frame, bg, border)
    if not frame._amBackdropSet then
        frame:SetBackdrop(BACKDROP_SOLID)
        frame._amBackdropSet = true
    end
    bg = bg or COLORS.panel
    border = border or COLORS.border
    local bgR, bgG, bgB, bgA = bg[1], bg[2], bg[3], bg[4] or 1
    if frame._amBgR ~= bgR or frame._amBgG ~= bgG or frame._amBgB ~= bgB or frame._amBgA ~= bgA then
        frame:SetBackdropColor(bgR, bgG, bgB, bgA)
        frame._amBgR, frame._amBgG, frame._amBgB, frame._amBgA = bgR, bgG, bgB, bgA
    end
    local bR, bG, bB, bA = border[1], border[2], border[3], border[4] or 1
    if frame._amBdR ~= bR or frame._amBdG ~= bG or frame._amBdB ~= bB or frame._amBdA ~= bA then
        frame:SetBackdropBorderColor(bR, bG, bB, bA)
        frame._amBdR, frame._amBdG, frame._amBdB, frame._amBdA = bR, bG, bB, bA
    end
end
UI.StyleBox = styleBox

function UI.ShowItemTooltip(self)
    local id = self and self._tooltipItemID
    if not id then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if GameTooltip.SetItemByID then
        GameTooltip:SetItemByID(id)
    else
        GameTooltip:SetHyperlink("item:" .. tostring(id))
    end
    GameTooltip:Show()
end

function UI.HideTooltip()
    GameTooltip:Hide()
end

function UI.AttachTooltip(frame, tipProvider, anchor)
    if not frame then return end
    frame._amTipProvider = tipProvider
    frame._amTipAnchor = anchor or "ANCHOR_BOTTOMLEFT"
    if not frame._amTipHooked then
        frame._amTipHooked = true
        frame:HookScript("OnEnter", function(self)
            local p = self._amTipProvider
            if not p then return end
            GameTooltip:SetOwner(self, self._amTipAnchor or "ANCHOR_BOTTOMLEFT")
            if type(p) == "function" then
                p(self)
            elseif type(p) == "table" then
                if p.title then
                    GameTooltip:AddLine(p.title, 0.22, 0.74, 0.97)
                end
                if type(p.lines) == "table" then
                    for _, line in ipairs(p.lines) do
                        if type(line) == "table" then
                            GameTooltip:AddLine(line[1], line[2] or 0.85, line[3] or 0.90, line[4] or 0.95, true)
                        else
                            GameTooltip:AddLine(tostring(line), 0.85, 0.90, 0.95, true)
                        end
                    end
                end
            end
            GameTooltip:Show()
        end)
        frame:HookScript("OnLeave", function()
            GameTooltip:Hide()
        end)
    end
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
    if onClick then b:SetScript("OnClick", onClick) end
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
UI.MakeButton = makeButton

-- =========================================================================
-- WINDOW SIZE PRESETS (STD / WIDE / MAX) + DRAG RESIZE
-- =========================================================================
local function computePresetSize(mode)
    local sw = (UIParent and UIParent.GetWidth and UIParent:GetWidth()) or 1600
    local sh = (UIParent and UIParent.GetHeight and UIParent:GetHeight()) or 900
    local maxW = math.max(840, math.min(1480, math.floor(sw * 0.90)))
    local maxH = math.max(520, math.min(900, math.floor(sh * 0.86)))
    if mode == "MAX" then
        return maxW, maxH
    elseif mode == "WIDE" then
        return math.min(1120, maxW), math.min(690, maxH)
    else
        return math.min(880, maxW), math.min(550, maxH)
    end
end

local function updateSizeButton(f)
    if not f or not f._sizeBtn then return end
    local mode = (AM.settings and AM.settings.window and AM.settings.window.sizeMode) or "STD"
    local lbl = (mode == "WIDE" and "WIDE") or (mode == "MAX" and "MAX") or (mode == "CUSTOM" and "CUST") or "STD"
    f._sizeBtn._label:SetText(lbl)
    f._sizeBtn:SetActive(mode == "WIDE" or mode == "MAX")
end

local function applyWindowSizeMode(f, mode, recenter)
    if not f then return end
    local w, h = computePresetSize(mode)
    f:SetSize(w, h)
    if recenter or mode == "MAX" then
        f:ClearAllPoints()
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    if AM.settings then
        if type(AM.settings.window) ~= "table" then AM.settings.window = {} end
        AM.settings.window.sizeMode = mode
        AM.settings.window.w = w
        AM.settings.window.h = h
        if recenter or mode == "MAX" then
            AM.settings.window.point = "CENTER"
            AM.settings.window.x = 0
            AM.settings.window.y = 0
        end
    end
    updateSizeButton(f)
    UI.Refresh()
end

-- =========================================================================
-- MAIN WINDOW
-- =========================================================================
local function createMainFrame()
    if mainFrame then return mainFrame end

    local f = CreateFrame("Frame", "AzerothMeteorologyFrame", UIParent, "BackdropTemplate")
    local win = AM.settings and AM.settings.window or { point = "CENTER", x = 0, y = 0, w = 880, h = 550, sizeMode = "STD" }
    local initW, initH
    if win.sizeMode == "STD" or win.sizeMode == "WIDE" or win.sizeMode == "MAX" then
        initW, initH = computePresetSize(win.sizeMode)
    else
        initW = math.max(800, win.w or 880)
        initH = math.max(500, win.h or 550)
    end
    f:SetSize(initW, initH)
    f:SetPoint(win.point or "CENTER", UIParent, win.point or "CENTER", win.x or 0, win.y or 0)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then f:SetResizeBounds(800, 500, 1600, 960) end
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local pt, _, _, x, y = self:GetPoint()
        if AM.settings then
            if type(AM.settings.window) ~= "table" then AM.settings.window = {} end
            AM.settings.window.point = pt
            AM.settings.window.x = math.floor(x + 0.5)
            AM.settings.window.y = math.floor(y + 0.5)
        end
    end)
    f:SetScript("OnSizeChanged", function(self)
        if not self:IsShown() or resizePending then return end
        resizePending = true
        C_Timer.After(0.06, function()
            resizePending = false
            if mainFrame and mainFrame:IsShown() then
                UI.Refresh()
            end
        end)
    end)
    styleBox(f, COLORS.bg, COLORS.border)
    tinsert(UISpecialFrames, "AzerothMeteorologyFrame")

    -- Bottom-right drag-resize grip
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetFrameLevel(f:GetFrameLevel() + 20)
    local gt = grip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    gt:SetPoint("CENTER")
    gt:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    gt:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 0.85)
    gt:SetText("//")
    grip:SetScript("OnEnter", function(self)
        gt:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        GameTooltip:AddLine("Resize Terminal", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Drag to resize the window, or use STD/WIDE/MAX in the top-right bar.", 0.85, 0.90, 0.95, true)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function()
        gt:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 0.85)
        GameTooltip:Hide()
    end)
    grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        if AM.settings then
            if type(AM.settings.window) ~= "table" then AM.settings.window = {} end
            AM.settings.window.w = math.floor(f:GetWidth() + 0.5)
            AM.settings.window.h = math.floor(f:GetHeight() + 0.5)
            AM.settings.window.sizeMode = "CUSTOM"
        end
        updateSizeButton(f)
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

    local sizeBtn = makeButton(header, "STD", 44, 20, nil)
    sizeBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
    sizeBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    sizeBtn:SetScript("OnClick", function(_, button)
        local cur = (AM.settings and AM.settings.window and AM.settings.window.sizeMode) or "STD"
        if button == "RightButton" then
            applyWindowSizeMode(f, "STD", true)
            return
        end
        local nextMode = (cur == "STD" and "WIDE") or (cur == "WIDE" and "MAX") or "STD"
        applyWindowSizeMode(f, nextMode, nextMode == "MAX")
    end)
    sizeBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Terminal Window Size", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Left-Click: Cycle STD -> WIDE -> MAX", 0.85, 0.90, 0.95)
        GameTooltip:AddLine("Right-Click: Reset to STD (centered)", 0.85, 0.90, 0.95)
        GameTooltip:AddLine("Or drag the bottom-right corner handle.", 0.55, 0.65, 0.75)
        GameTooltip:Show()
    end)
    sizeBtn:SetScript("OnLeave", function(self)
        local c = self._active and COLORS.cyan or COLORS.border
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        GameTooltip:Hide()
    end)
    f._sizeBtn = sizeBtn

    local tipsBtn = makeButton(header, "TIPS: ON", 64, 20, function()
        AM.settings.showTooltips = not AM.settings.showTooltips
        UI.Refresh()
    end)
    tipsBtn:SetPoint("RIGHT", sizeBtn, "LEFT", -4, 0)
    UI.AttachTooltip(tipsBtn, function()
        local on = AM.settings and AM.settings.showTooltips
        GameTooltip:AddLine("Item Price Tooltips: " .. (on and "ON" or "OFF"), on and 0.20 or 0.96, on and 0.83 or 0.36, on and 0.60 or 0.36)
        GameTooltip:AddLine("Adds live AH price, typical median, buy/sell signal, and Disenchant value onto every WoW item tooltip.", 0.85, 0.90, 0.95, true)
    end)
    f._tipsBtn = tipsBtn

    local autoBtn = makeButton(header, "AUTO: ON", 68, 20, function()
        AM.settings.autoScanOnAH = not AM.settings.autoScanOnAH
        UI.Refresh()
    end)
    autoBtn:SetPoint("RIGHT", tipsBtn, "LEFT", -4, 0)
    UI.AttachTooltip(autoBtn, function()
        local on = AM.settings and AM.settings.autoScanOnAH
        GameTooltip:AddLine("Auto-Scan at AH: " .. (on and "ON" or "OFF"), on and 0.20 or 0.96, on and 0.83 or 0.36, on and 0.60 or 0.36)
        GameTooltip:AddLine("Automatically runs a quick Watchlist price check whenever you open the Auction House.", 0.85, 0.90, 0.95, true)
    end)
    f._autoBtn = autoBtn

    local scanBtn = makeButton(header, "SCAN AH", 66, 20, function()
        AM.Scanner.StartScan(true)
    end)
    scanBtn:SetPoint("RIGHT", autoBtn, "LEFT", -5, 0)
    UI.AttachTooltip(scanBtn, {
        title = "Quick Watchlist Scan",
        lines = {
            "Scans only the items on your Watchlist (fast, zero cooldown).",
            "Use this to refresh your tracked items anytime at the Auction House.",
        },
    })
    f._scanBtn = scanBtn

    local fullBtn = makeButton(header, "FULL AH", 66, 20, function()
        AM.Scanner.StartFullScan()
    end)
    fullBtn:SetPoint("RIGHT", scanBtn, "LEFT", -5, 0)
    fullBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Full Auction House Snapshot", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Downloads every active auction on the realm in one fast burst (15-min Blizzard cooldown).", 0.85, 0.90, 0.95, true)
        GameTooltip:AddLine("Powers FLIP deals, DE SNIPE, GEAR upgrades, and ANALYTICS.", 0.58, 0.68, 0.78, true)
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
        { "MARKET",    "MARKET",    "Market Charts, Watchlist & Deals",
            "Track item price history, restock consumables, hunt underpriced Flips, and spot Disenchant/Vendor snipes." },
        { "SELL",      "SELL",      "Safe One-Click Bag Selling",
            "Lists sellable items from your bags with Floor, Bait, Vendor, and Disenchant safety guards." },
        { "GEAR",      "GEAR",      "AH Gear Upgrade Finder",
            "Audits your equipped gear (or any alt's) and finds cheap AH upgrades ranked by stats and value." },
        { "ANALYTICS", "ANALYTICS", "Realm Economy Explorer",
            "Browse the entire realm's AH by category, market cap, supply volume, and biggest price movers." },
        { "LEDGER",    "LEDGER",    "Sales, Flips, Mob EV & Farm Log",
            "Track account-wide AH cashflow, your personal flip margins, gold/kill per mob, and timed farm sessions." },
        { "ASSETS",    "ASSETS",    "Account Net Worth & Inventory",
            "Total empire net worth across all characters (wallet + bags + banks + active AH listings) and DE profit." },
        { "ORDERS",    "ORDERS",    "Active Auction Monitor",
            "See all your active auctions across characters and spot which listings are TOP or UNDERCUT." },
        { "KEEPERS",   "KEEPERS",   "Protected Item Vault",
            "Lock items you never want sold, auto-mailed, or alerted on (gear, tools, leveling mats)." },
    }
    f._tabBtns = {}
    local prevT = nil
    for _, td in ipairs(tabDefs) do
        local key, label, tipTitle, tipDesc = td[1], td[2], td[3], td[4]
        local tb = makeButton(tabBar, label, 74, 22, function()
            state.activeTab = key
            if key == "ORDERS" or key == "ASSETS" then AM.Ledger.QueryOwnedOrders() end
            UI.Refresh()
        end)
        UI.AttachTooltip(tb, { title = tipTitle, lines = { tipDesc } }, "ANCHOR_BOTTOMRIGHT")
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

    f._tabs = {}
    for _, td in ipairs(tabDefs) do
        local key = td[1]
        local reg = UI.Tabs[key]
        if reg and reg.build then
            f._tabs[key] = reg.build(body)
        end
    end

    updateSizeButton(f)
    f:Hide()
    mainFrame = f
    return f
end

-- =========================================================================
-- REFRESH PIPELINE (IMMEDIATE + DEBOUNCED EVENT COALESCING)
-- =========================================================================
function UI.Refresh()
    refreshPending = false
    if not mainFrame or not mainFrame:IsShown() or not AM.region then return end
    local f = mainFrame
    local st = AM.Scanner.GetStatus()

    f._statusText:SetText(st.statusText or "AH CLOSED")
    updateSizeButton(f)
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

    local active = state.activeTab
    for key, btn in pairs(f._tabBtns) do btn:SetActive(key == active) end
    for key, panel in pairs(f._tabs) do panel:SetShown(key == active) end

    if active ~= "GEAR" and f._tabs.GEAR and f._tabs.GEAR._charMenu then
        f._tabs.GEAR._charMenu:Hide()
    end
    if active ~= "MARKET" and f._tabs.MARKET and f._tabs.MARKET._alertPop then
        f._tabs.MARKET._alertPop:Hide()
    end

    local reg = UI.Tabs[active]
    local panel = f._tabs[active]
    if reg and reg.refresh and panel then
        reg.refresh(panel)
    end
end

-- Coalesces rapid burst events (ITEM_CACHE_UPDATED, ASSETS_UPDATED, etc.) into one redraw
function UI.RequestRefresh()
    if not mainFrame or not mainFrame:IsShown() then return end
    if refreshPending then return end
    refreshPending = true
    C_Timer.After(0.05, function()
        if refreshPending then
            UI.Refresh()
        end
    end)
end

function UI.OpenTab(tabKey)
    local f = createMainFrame()
    if tabKey and f._tabs[tabKey] then state.activeTab = tabKey end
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

-- =========================================================================
-- AUCTION HOUSE DOCK BUTTON & MINIMAP BUTTON
-- =========================================================================
local function ensureAHDock()
    local ah = AuctionHouseFrame or AuctionFrame
    if not ah then return end
    if ahDockBtn then
        ahDockBtn:SetParent(ah)
        ahDockBtn:SetFrameLevel(ah:GetFrameLevel() + 50)
        ahDockBtn:Show()
        return
    end

    ahDockBtn = makeButton(ah, "AM", 34, 20, function() UI.Toggle() end)
    ahDockBtn:SetBackdropColor(0.06, 0.11, 0.17, 0.98)
    ahDockBtn:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.95)
    ahDockBtn._label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    ahDockBtn._label:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    ahDockBtn:SetFrameLevel(ah:GetFrameLevel() + 50)

    local dp = AM.settings and AM.settings.dockPos
    if dp and dp.x and dp.y then
        ahDockBtn:SetPoint("TOPRIGHT", ah, "TOPRIGHT", dp.x, dp.y)
    else
        ahDockBtn:SetPoint("TOPRIGHT", ah, "TOPRIGHT", -32, -3)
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
        local b = CreateFrame("Button", "AzerothMeteorologyMinimapBtn", Minimap)
        b:SetSize(30, 30)
        b:SetFrameStrata("MEDIUM")
        b:SetFrameLevel(8)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:RegisterForDrag("LeftButton")

        local ringTex = b:CreateTexture(nil, "BACKGROUND")
        ringTex:SetSize(30, 30)
        ringTex:SetPoint("CENTER", 0, 0)
        ringTex:SetTexture("Interface\\Buttons\\WHITE8X8")
        ringTex:SetVertexColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.95)
        if b.CreateMaskTexture then
            local ringMask = b:CreateMaskTexture()
            ringMask:SetAllPoints(ringTex)
            ringMask:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            ringTex:AddMaskTexture(ringMask)
        end
        b._ring = ringTex

        local bgTex = b:CreateTexture(nil, "BORDER")
        bgTex:SetSize(26, 26)
        bgTex:SetPoint("CENTER", 0, 0)
        bgTex:SetTexture("Interface\\Buttons\\WHITE8X8")
        bgTex:SetVertexColor(0.05, 0.09, 0.14, 0.96)
        if b.CreateMaskTexture then
            local bgMask = b:CreateMaskTexture()
            bgMask:SetAllPoints(bgTex)
            bgMask:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            bgTex:AddMaskTexture(bgMask)
        end

        b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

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
            if self._ring then self._ring:SetVertexColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1) end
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
            if self._ring then self._ring:SetVertexColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 0.95) end
            GameTooltip:Hide()
        end)
        minimapBtn = b
    end
    positionMinimapBtn(minimapBtn, (AM.settings and AM.settings.minimapAngle) or 115)
    local show = (not AM.settings) or (AM.settings.showMinimap ~= false)
    minimapBtn:SetShown(show)
end

-- =========================================================================
-- EVENT SUBSCRIPTIONS
-- =========================================================================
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
        UI.RequestRefresh()
    elseif event == "ITEM_CACHE_UPDATED" then
        if mainFrame and mainFrame:IsShown() then
            if state.activeTab == "GEAR" then
                local gp = mainFrame._tabs and mainFrame._tabs.GEAR
                if gp and gp._refBtn then
                    gp._hasNewCache = true
                    gp._refBtn._label:SetText("New Data")
                    gp._refBtn:SetActive(true)
                end
            elseif state.activeTab == "ANALYTICS" or state.activeTab == "ASSETS" or state.activeTab == "SELL" or state.activeTab == "LEDGER" then
                UI.RequestRefresh()
            end
        end
    elseif event == "ASSETS_UPDATED" or event == "ORDERS_UPDATED" or event == "LEDGER_UPDATED" or event == "SELL_REFRESH" or event == "MOB_LOOT_UPDATED" then
        if event == "SELL_REFRESH" then state.deSnipeCache = nil end
        if state.activeTab ~= "GEAR" then
            UI.RequestRefresh()
        end
    elseif event == "WATCHLIST_CHANGED" or event == "HISTORY_UPDATED" or event == "FULL_SCAN_COMPLETE" or event == "ESSENTIALS_BUY_UPDATED" then
        if event == "FULL_SCAN_COMPLETE" or event == "HISTORY_UPDATED" then
            state.flipperCache = nil
            if event == "FULL_SCAN_COMPLETE" then state.deSnipeCache = nil end
        end
        UI.RequestRefresh()
    end
end)
