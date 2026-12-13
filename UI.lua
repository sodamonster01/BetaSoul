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

-- Canonical main terminal tabs & Modular Experience Presets (LITE / STANDARD / ADVANCED)
local TAB_DEFS = {
    { key = "MARKET",    label = "MARKET",    title = "Market Charts, Watchlist & Deals",
      desc = "Track item price history, Tides/Depth charts, restock essentials, Flips, and DE snipes." },
    { key = "SELL",      label = "SELL",      title = "Safe One-Click Bag Selling",
      desc = "List sellable items with safety guards, track Active Flips, Cash Out spikes, and Craft Arb." },
    { key = "GEAR",      label = "GEAR",      title = "AH Gear Upgrade Finder",
      desc = "Audits your equipped gear (or any alt's) and finds cheap AH upgrades ranked by stats and value." },
    { key = "ANALYTICS", label = "ANALYTICS", title = "Realm Economy Explorer",
      desc = "Browse the entire realm's AH by category, market cap, supply volume, and biggest price movers." },
    { key = "LEDGER",    label = "LEDGER",    title = "Sales, Flips, Boomerangs & Farm Log",
      desc = "Track account-wide AH cashflow, flip margins, deposits lost, Mob EV, and timed farm sessions." },
    { key = "ASSETS",    label = "ASSETS",    title = "Account Net Worth & Inventory",
      desc = "Total empire net worth across all characters (wallet + bags + banks + active AH orders) and DE profit." },
    { key = "ORDERS",    label = "ORDERS",    title = "Active Auction Monitor",
      desc = "See all your active auctions across characters and spot which listings are TOP or UNDERCUT." },
    { key = "KEEPERS",   label = "KEEPERS",   title = "Protected Item Vault",
      desc = "Lock items you never want sold, auto-mailed, or alerted on (gear, tools, leveling mats)." },
}
UI.TAB_DEFS = TAB_DEFS

local PRESET_TABS = {
    LITE     = { MARKET = true, SELL = true, ORDERS = true },
    STANDARD = { MARKET = true, SELL = true, GEAR = true, LEDGER = true, ASSETS = true, ORDERS = true },
    ADVANCED = { MARKET = true, SELL = true, GEAR = true, ANALYTICS = true, LEDGER = true, ASSETS = true, ORDERS = true, KEEPERS = true },
}
UI.PRESET_TABS = PRESET_TABS

function UI.IsTabVisible(key)
    if not key then return false end
    local hidden = AM.settings and AM.settings.hiddenTabs
    if type(hidden) == "table" and hidden[key] == true then
        return false
    end
    return true
end

function UI.GetVisibleTabs()
    local out = {}
    for _, td in ipairs(TAB_DEFS) do
        if UI.IsTabVisible(td.key) then
            table.insert(out, td.key)
        end
    end
    if #out == 0 then
        -- Safety rail: never allow 0 visible tabs even if SavedVariables were manually edited
        if AM.settings and type(AM.settings.hiddenTabs) == "table" then
            AM.settings.hiddenTabs["MARKET"] = nil
        end
        table.insert(out, "MARKET")
    end
    return out
end

function UI.GetActivePreset()
    for _, pName in ipairs({ "LITE", "STANDARD", "ADVANCED" }) do
        local spec = PRESET_TABS[pName]
        local match = true
        for _, td in ipairs(TAB_DEFS) do
            if UI.IsTabVisible(td.key) ~= (spec[td.key] == true) then
                match = false
                break
            end
        end
        if match then return pName end
    end
    return "CUSTOM"
end

local function layoutTabBar(f)
    if not f or not f._tabBtns or not f._tabBar then return end
    local prevT = nil
    for _, td in ipairs(TAB_DEFS) do
        local tb = f._tabBtns[td.key]
        if tb then
            if UI.IsTabVisible(td.key) then
                tb:ClearAllPoints()
                if not prevT then
                    tb:SetPoint("LEFT", f._tabBar, "LEFT", 0, 0)
                else
                    tb:SetPoint("LEFT", prevT, "RIGHT", 4, 0)
                end
                tb:Show()
                prevT = tb
            else
                tb:Hide()
            end
        end
    end
end

local function layoutWelcomeBanner(f)
    if not f or not f._body or not f._tabBar then return end
    local show = AM.settings and (AM.settings.presetWelcomeSeen == false)
    if f._welcomeBar then
        f._welcomeBar:SetShown(show)
    end
    f._body:ClearAllPoints()
    if show and f._welcomeBar then
        f._body:SetPoint("TOPLEFT", f._welcomeBar, "BOTTOMLEFT", 0, -6)
    else
        f._body:SetPoint("TOPLEFT", f._tabBar, "BOTTOMLEFT", 0, -6)
    end
    f._body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 8)
end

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
-- HEADER GEAR BUTTON (opens Breaker Panel) — hoisted handlers, zero per-refresh closures
-- =========================================================================
local GEAR_ICON_IDLE  = { 0.78, 0.88, 0.95, 0.95 } -- light cyan/silver
local GEAR_ICON_HOVER = { 0.40, 0.90, 1.00, 1.00 } -- bright cyan

local function tintGearIcon(btn, hover)
    if not btn or not btn._icon then return end
    local c = (hover or btn._active) and GEAR_ICON_HOVER or GEAR_ICON_IDLE
    btn._icon:SetVertexColor(c[1], c[2], c[3], c[4])
end

local function gearBtn_OnClick()
    if UI.ToggleBreakerPanel then UI.ToggleBreakerPanel() end
end

local function gearBtn_OnEnter(self)
    self:SetBackdropBorderColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    tintGearIcon(self, true)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Breaker Panel", 0.22, 0.74, 0.97)
    GameTooltip:AddLine("Flip any Azeroth Meteorology module ON or OFF.", 0.85, 0.90, 0.95, true)
    GameTooltip:AddLine("Also: /am breakers  ·  /am settings", 0.55, 0.65, 0.75)
    GameTooltip:Show()
end

local function gearBtn_OnLeave(self)
    local c = self._active and COLORS.cyan or COLORS.border
    self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
    tintGearIcon(self, false)
    GameTooltip:Hide()
end

-- Header TIPS / AUTO toggle labels (shared by UI.Refresh and the Breaker Panel)
local function updateHeaderToggles(f)
    if not f or not AM.settings then return end
    if f._tipsBtn then
        f._tipsBtn._label:SetText(AM.settings.showTooltips and "TIPS: ON" or "TIPS: OFF")
        f._tipsBtn:SetActive(AM.settings.showTooltips)
    end
    if f._autoBtn then
        f._autoBtn._label:SetText(AM.settings.autoScanOnAH and "AUTO: ON" or "AUTO: OFF")
        f._autoBtn:SetActive(AM.settings.autoScanOnAH)
    end
end

local function syncBreakerPanel()
    if UI.RefreshBreakerPanel then UI.RefreshBreakerPanel() end
end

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

    -- Breaker Panel gear: [AUTO][TIPS][STD][gear][x] — each anchored to its right neighbour's LEFT, -4 gap
    local gearBtn = makeButton(header, "", 22, 20, gearBtn_OnClick)
    gearBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
    local gearIcon = gearBtn:CreateTexture(nil, "ARTWORK")
    gearIcon:SetSize(14, 14)
    gearIcon:SetPoint("CENTER", 0, 0)
    gearIcon:SetTexture("Interface\\Buttons\\UI-OptionsButton")
    gearBtn._icon = gearIcon
    tintGearIcon(gearBtn, false)
    gearBtn:SetScript("OnEnter", gearBtn_OnEnter)
    gearBtn:SetScript("OnLeave", gearBtn_OnLeave)
    f._gearBtn = gearBtn

    local sizeBtn = makeButton(header, "STD", 44, 20, nil)
    sizeBtn:SetPoint("RIGHT", gearBtn, "LEFT", -4, 0)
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
        syncBreakerPanel()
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
        syncBreakerPanel()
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
    -- Clamp left edge to the title so long scan status truncates instead of overlapping it
    statusText:SetPoint("LEFT", title, "RIGHT", 10, 0)
    statusText:SetJustifyH("RIGHT")
    if statusText.SetWordWrap then statusText:SetWordWrap(false) end
    statusText:SetFont(STANDARD_TEXT_FONT, 10, "")
    statusText:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    statusText:SetText("AH CLOSED")
    f._statusText = statusText

    -- Tab Strip
    local tabBar = CreateFrame("Frame", nil, f)
    tabBar:SetHeight(24)
    tabBar:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 8, -6)
    tabBar:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", -8, -6)
    f._tabBar = tabBar

    f._tabBtns = {}
    for _, td in ipairs(TAB_DEFS) do
        local key, label, tipTitle, tipDesc = td.key, td.label, td.title, td.desc
        local tb = makeButton(tabBar, label, 74, 22, function()
            state.activeTab = key
            if key == "ORDERS" or key == "ASSETS" then AM.Ledger.QueryOwnedOrders() end
            UI.Refresh()
        end)
        UI.AttachTooltip(tb, { title = tipTitle, lines = { tipDesc } }, "ANCHOR_BOTTOMRIGHT")
        f._tabBtns[key] = tb
    end
    layoutTabBar(f)

    -- First-run (or /am welcome preview) Cockpit Preset Picker Banner
    local wBar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    wBar:SetHeight(32)
    wBar:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, -4)
    wBar:SetPoint("TOPRIGHT", tabBar, "BOTTOMRIGHT", 0, -4)
    styleBox(wBar, COLORS.panelHi, COLORS.cyan)

    local wClose = makeButton(wBar, "×", 22, 20, function()
        if AM.settings then AM.settings.presetWelcomeSeen = true end
        UI.Refresh()
    end)
    wClose:SetPoint("RIGHT", wBar, "RIGHT", -6, 0)
    UI.AttachTooltip(wClose, {
        title = "Dismiss Preset Picker",
        lines = { "Keeps your current tab layout. You can switch presets or toggle individual tabs anytime via the gear icon (/am breakers)." },
    })

    local wAdv = makeButton(wBar, "ADVANCED (All 8)", 112, 20, function()
        if UI.ApplyExperiencePreset then UI.ApplyExperiencePreset("ADVANCED") end
    end)
    wAdv:SetPoint("RIGHT", wClose, "LEFT", -6, 0)
    wAdv._label:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
    UI.AttachTooltip(wAdv, {
        title = "ADVANCED — Full Command Center (All 8 Tabs)",
        lines = { "Every tab & world module unlocked: Market, Sell, Gear, Analytics, Ledger, Assets, Orders, and Keepers." },
    })

    local wStd = makeButton(wBar, "STANDARD (6)", 96, 20, function()
        if UI.ApplyExperiencePreset then UI.ApplyExperiencePreset("STANDARD") end
    end)
    wStd:SetPoint("RIGHT", wAdv, "LEFT", -5, 0)
    wStd._label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    UI.AttachTooltip(wStd, {
        title = "STANDARD — Everyday Goldmaker (6 Tabs)",
        lines = { "Shows Market, Sell, Gear, Ledger, Assets, and Orders with standard world helpers. Hides Analytics & Keepers until needed." },
    })

    local wLite = makeButton(wBar, "LITE (3)", 68, 20, function()
        if UI.ApplyExperiencePreset then UI.ApplyExperiencePreset("LITE") end
    end)
    wLite:SetPoint("RIGHT", wStd, "LEFT", -5, 0)
    wLite._label:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    UI.AttachTooltip(wLite, {
        title = "LITE — Clean Auction Addon (3 Tabs)",
        lines = { "Streamlined to Market, Sell, and Orders + tooltips & AH dock. Hides extra tabs and heavy world overlays." },
    })

    local wTxt = wBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    wTxt:SetPoint("LEFT", wBar, "LEFT", 10, 0)
    wTxt:SetPoint("RIGHT", wLite, "LEFT", -8, 0)
    wTxt:SetJustifyH("LEFT")
    if wTxt.SetWordWrap then wTxt:SetWordWrap(false) end
    wTxt:SetFont(STANDARD_TEXT_FONT, 10, "")
    wTxt:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    wTxt:SetText("|cff38bdf8PICK YOUR COCKPIT:|r  Curate which tabs appear (change anytime in |cff34d399Breakers|r)")
    wBar:Hide()
    f._welcomeBar = wBar

    -- Body Container
    local body = CreateFrame("Frame", nil, f)
    body:SetPoint("TOPLEFT", tabBar, "BOTTOMLEFT", 0, -6)
    body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 8)
    f._body = body

    f._tabs = {}
    for _, td in ipairs(TAB_DEFS) do
        local key = td.key
        local reg = UI.Tabs[key]
        if reg and reg.build then
            f._tabs[key] = reg.build(body)
        end
    end

    layoutWelcomeBanner(f)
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
    updateHeaderToggles(f)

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

    layoutTabBar(f)
    layoutWelcomeBanner(f)
    local active = state.activeTab
    if not UI.IsTabVisible(active) then
        local vis = UI.GetVisibleTabs()
        active = vis[1] or "MARKET"
        state.activeTab = active
    end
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

function UI.NavigateToTab(tabKey)
    if not tabKey then return false end
    if not UI.IsTabVisible(tabKey) then
        print(string.format("|cff38bdf8[Azeroth Meteorology]|r %s tab is hidden in your Modular setup — enable it under Breakers -> Modular Tabs (/am modular).", tostring(tabKey)))
        return false
    end
    state.activeTab = tabKey
    UI.Refresh()
    return true
end

-- Inspect any itemID directly on the MARKET price chart (used by FLIPS, CRAFT ARB, CASH OUT, LEDGER, BOOMERANGS)
function UI.InspectItem(itemID, lens)
    itemID = tonumber(itemID)
    if not itemID or itemID <= 0 then return false end
    if InCombatLockdown and InCombatLockdown() then
        print("|cff38bdf8[Azeroth Meteorology]|r Cannot open terminal during combat.")
        return false
    end
    local f = createMainFrame()
    if AM.Core and AM.Core.CacheItemMeta then
        AM.Core.CacheItemMeta(itemID)
    end
    state.selectedKey = itemID
    if lens == "BUY" or lens == "SELL" then
        state.marketLens = lens
    end
    if not UI.IsTabVisible("MARKET") then
        print("|cff38bdf8[Azeroth Meteorology]|r MARKET tab is hidden in your Modular setup — enable it under Breakers -> Modular Tabs (/am modular).")
        return false
    end
    state.activeTab = "MARKET"
    f:Show()
    UI.Refresh()
    return true
end

function UI.OpenTab(tabKey)
    if InCombatLockdown and InCombatLockdown() then
        print("|cff38bdf8[Azeroth Meteorology]|r Cannot open terminal during combat.")
        return
    end
    local f = createMainFrame()
    if tabKey and f._tabs[tabKey] then
        if UI.IsTabVisible(tabKey) then
            state.activeTab = tabKey
        else
            print(string.format("|cff38bdf8[Azeroth Meteorology]|r %s tab is hidden in your Modular setup — enable it under Breakers -> Modular Tabs (/am breakers).", tostring(tabKey)))
        end
    end
    f:Show()
    UI.Refresh()
end

function UI.Toggle()
    if mainFrame and mainFrame:IsShown() then
        mainFrame:Hide()
        return
    end
    if InCombatLockdown and InCombatLockdown() then
        print("|cff38bdf8[Azeroth Meteorology]|r Cannot open terminal during combat.")
        return
    end
    local f = createMainFrame()
    f:Show()
    UI.Refresh()
end

-- =========================================================================
-- AUCTION HOUSE DOCK BUTTON & MINIMAP BUTTON
-- =========================================================================
local function ensureAHDock()
    -- Breaker: AH Dock Button (AM.settings.showAHDock; nil/true = ON)
    if AM.settings and AM.settings.showAHDock == false then
        if ahDockBtn then ahDockBtn:Hide() end
        return
    end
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
                if UI.IsTabVisible("GEAR") then
                    UI.OpenTab("GEAR")
                else
                    UI.Toggle()
                end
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
        b:SetScript("OnHide", function(self)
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
            if UI.IsTabVisible("GEAR") then
                GameTooltip:AddLine("Right-Click: Gear Upgrade Finder", 0.85, 0.90, 0.95)
            end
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
            elseif state.activeTab == "MARKET" or state.activeTab == "ANALYTICS" or state.activeTab == "ASSETS" or state.activeTab == "SELL" or state.activeTab == "LEDGER" or state.activeTab == "ORDERS" or state.activeTab == "KEEPERS" then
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

-- =========================================================================
-- BREAKER PANEL — modular ON/OFF switch for every AM module
-- Open via header gear button, /am breakers, or /am settings. Escape closes.
-- Every switch persists in SavedVariables (AzerothMeteorologyDB) and applies instantly.
-- =========================================================================
local BP_W, BP_H     = 500, 520
local BP_CONTENT_W   = 460
local BP_ROW_H       = 32
local BP_ROW_GAP     = 4
local BP_SECTION_H   = 26

local SW_ON_TRACK       = { 0.10, 0.56, 0.34, 0.95 }
local SW_ON_BORDER      = { 0.20, 0.85, 0.52, 1 }
local SW_ON_THUMB       = { 0.90, 1.00, 0.94, 1 }
local SW_ON_THUMB_EDGE  = { 0.05, 0.30, 0.18, 1 }
local SW_OFF_TRACK      = { 0.16, 0.18, 0.22, 0.95 }
local SW_OFF_BORDER     = { 0.35, 0.38, 0.44, 0.90 }
local SW_OFF_THUMB      = { 0.46, 0.50, 0.56, 1 }
local SW_OFF_THUMB_EDGE = { 0.10, 0.12, 0.15, 1 }
local BP_ROW_BG         = { 0.060, 0.086, 0.122, 0.96 }
local BP_ROW_BG_HOVER   = { 0.090, 0.130, 0.185, 0.98 }

local breakerPanel = nil

-- Apply hooks: each makes a flip visible/functional in-game immediately
local function bpApplyMinimap()
    ensureMinimapButton()
end

local function bpApplyAHDock()
    ensureAHDock()
end

local function bpApplyBagVals()
    AM.Notify("BAGVALS_TOGGLE")
end

local function bpApplyLogistics()
    if AM.Logistics and AM.Logistics.ApplyBreakers then AM.Logistics.ApplyBreakers() end
end

local function bpApplyCraft()
    if AM.CraftProfit and AM.CraftProfit.ApplyBreaker then AM.CraftProfit.ApplyBreaker() end
end

local function bpApplyNodeMap()
    if AM.NodeMap and AM.NodeMap.Refresh then AM.NodeMap.Refresh() end
end

local function bpApplyMiniHud()
    if AM.Hud and AM.Hud.Refresh then
        AM.Hud.Refresh()
    elseif AM.settings and AM.settings.miniHud == true then
        print("|cff38bdf8[Azeroth Meteorology]|r Compact Ticker HUD requires a full WoW client restart to load the new UI_Hud.lua module.")
    end
end

local function bpApplyWatchlist()
    AM.Notify("WATCHLIST_CHANGED")
end

local function bpApplyChartPointDelete()
    UI.RequestRefresh()
end

-- store = "db" reads AM.db (account root); default reads AM.settings.
-- minimal: true = MINIMAL keeps ON · false = MINIMAL turns OFF · nil = MINIMAL leaves as-is
local BREAKER_GROUPS = {
    {
        title = "A // INTERFACE & BUTTONS",
        rows = {
            { key = "showMinimap", name = "Minimap Icon", cmd = "/am minimap", apply = bpApplyMinimap, minimal = true,
              desc = "Shows the circular AM ring button on the edge of your minimap. Left-Click opens the Trading Terminal, Right-Click opens the Gear Upgrade Finder, Drag moves it around the ring.",
              off = "The minimap button is hidden immediately. Open the terminal with /am or the AH dock button instead." },
            { key = "showAHDock", name = "AH Dock Button", apply = bpApplyAHDock, minimal = true,
              desc = "Docks a small AM button on the Auction House title bar (left of the AH close X) that toggles the Trading Terminal. Shift-Drag repositions it.",
              off = "The AM button is removed from the Auction House frame. /am still opens the terminal." },
            { key = "showTooltips", name = "Item & World Tooltips", cmd = "/am tooltips", minimal = true,
              desc = "Adds live AH price, typical price, seen range, buy/sell signal, supply burn, Disenchant EV, owned-across-alts, your buy/sell averages and Craft Cost to item tooltips, plus Mob EV / bounty rank on mob tooltips and Ore/Herb value on gathering-node tooltips.",
              off = "Every AM line disappears from item, mob and gathering-node tooltips. Same switch as the header TIPS button." },
            { key = "shiftOnlyTooltips", name = "Shift-Only Tooltips", default = false, minimal = false,
              desc = "When ON, AM keeps item, mob and gathering tooltips completely vanilla unless you are holding Shift (requires Item & World Tooltips ON).",
              off = "AM tooltip blocks show normally on every mouseover whenever Item & World Tooltips is ON (default)." },
            { key = "loginBanner", name = "Login Chat Banner", default = false, minimal = false,
              desc = "Prints a startup summary line in chat when logging in or reloading.",
              off = "Silent login with zero chat messages on login or /reload (default)." },
            { key = "chartPointDelete", name = "Right-Click Delete Individual Data Point", default = false, minimal = false, apply = bpApplyChartPointDelete,
              desc = "Allows right-clicking a price point on an individual item's Market chart and confirming its item, time and price to remove that one history sample. The basket and chart statistics recalculate; the separate full-scan cache is kept. Use Revert All to restore deleted samples in this market.",
              off = "Right-clicking chart points cannot remove data. Existing history and previously removed samples are kept." },
            { key = "showBagValues", name = "Bag Value Overlays", cmd = "/am bagvals", apply = bpApplyBagVals, minimal = false,
              desc = "Draws compact per-stack value text (e.g. 7.6g, 85s) on bag and bank item icons. Green = sell (above typical), Orange = flat, Red = hold (below typical).",
              off = "All slot value overlays are hidden immediately on bags and bank." },
            { key = "miniHud", name = "Compact Ticker HUD", cmd = "/am hud", default = false, apply = bpApplyMiniHud, minimal = false,
              desc = "Shows a compact, draggable EVE-style ticker bar on your screen with live Farm G/hr (or Active Flips P&L), Undercut alerts, and Deal Hits. Opt-in (OFF by default).",
              off = "The Compact Ticker HUD is hidden and uses zero CPU." },
        },
    },
    {
        title = "B // LOGISTICS & BAGS",
        rows = {
            { key = "showBagPill", name = "Bag Gains Pill", apply = bpApplyLogistics, minimal = false,
              desc = "Shows the 'Bag: +Xg' Future Gains pill beside the money display on your bag frames: AH net value + vendor value of everything sellable. Click it to open SELL.",
              off = "The pill is removed from bag frames and its bag-value math stops running on every bag update." },
            { key = "showDropHelper", name = "Bag Drop Helper", apply = bpApplyLogistics, minimal = false,
              desc = "Shows the 'Drop (N)' button next to the bag search box. Each click deletes your single lowest-value gray or vendor-floor stack (never tools, food, keepers or uncommon+ gear).",
              off = "The Drop button is removed from bag frames; AM can no longer delete bag items." },
            { key = "showMerchantFloor", name = "Merchant Floor Button", apply = bpApplyLogistics, minimal = false,
              desc = "Adds the 'AM Floor (N)' button to vendor windows. Each click sells one scanned item whose AH net is at or below its vendor price.",
              off = "The AM Floor button no longer appears on the Merchant window." },
            { key = "showBankButtons", name = "Bank Flood/Worth Buttons", apply = bpApplyLogistics, minimal = false,
              desc = "Adds 'Flood (N)' (moves bag stock trading 10%+ below typical into the bank) and 'Worth (N)' (pulls banked stock trading above typical back to bags) to the Bank window.",
              off = "Both buttons are removed from the Bank window." },
            { key = "showMailBar", name = "Mail Auto-Loader Bar", cmd = "/am bankalt <Name>", apply = bpApplyLogistics, minimal = false,
              desc = "Docks the Bank-Alt bar under the Send Mail tab: shows your saved bank alt, 'Set' saves the To: name, and 'Load AH Loot (N)' attaches up to 12 non-soulbound AH-worthy stacks.",
              off = "The bar is removed from the mailbox. Your saved bank alt name is kept." },
            { key = "keepOwnProfMats", name = "Prof Auto-Keepers", apply = bpApplyLogistics, minimal = nil,
              desc = "Load AH Loot skips trade goods your own crafting professions use (e.g. dusts on an enchanter, cloth on a tailor). Same switch as the Mail bar 'Prof: KEEP / SEND' button.",
              off = "Profession mats are loaded into mail like any other AH loot (Prof: SEND)." },
        },
    },
    {
        title = "C // CRAFTING & WORLD MAP",
        rows = {
            { key = "showCraftProfit", name = "Craft Profit Bar", apply = bpApplyCraft, minimal = false,
              desc = "Docks the AM Craft bar above profession windows (Mat Cost vs AH Net Profit for the selected recipe, hover for reagent breakdown) plus the 'Top Crafts (N)' ranking drawer. It also keeps the 'Craft Cost' tooltip cache fresh.",
              off = "Bar and drawer are hidden and all recipe profit scans stop. Saved Craft Cost tooltip data is kept but no longer refreshed." },
            { key = "showNodeMap", name = "World Map Node Pins", cmd = "/am nodetest", apply = bpApplyNodeMap, minimal = false,
              desc = "Draws your recorded Ore (Cu/Sn/Fe/Au/Mi...), Herb (H) and Fishing (Fi/Wr) pins on the World Map, continent node-count badges, and the 'AM NODES' filter toolbar.",
              off = "Pins, badges and the AM NODES toolbar are hidden. Your ALL/ORE/HERB/FISH filter is remembered for when you flip it back." },
            { store = "db", key = "showFarmHeat", name = "Farm Silver/Hr Heatmap", cmd = "/am heat", apply = bpApplyNodeMap, minimal = false,
              desc = "Shades a 20x20 grid on the World Map with your live silver/hour from mobs killed & looted in each spot, recomputed from current AH prices. Same switch as the map HEAT button.",
              off = "Heat tiles are hidden from the World Map. /am heat top still prints your hotspots." },
        },
    },
    {
        title = "D // SCANNING & TRACKING",
        rows = {
            { key = "autoScanOnAH", name = "Auto-Scan on AH Open", cmd = "/am scan", minimal = false,
              desc = "Automatically runs a quick Watchlist price scan right after you open the Auction House. Same switch as the header AUTO button.",
              off = "Nothing scans until you click SCAN AH / FULL AH or type /am scan." },
            { key = "dealAlertChat", name = "Deal Alert Chat Pings", cmd = "/am target <item> <price>", minimal = false,
              desc = "After each Watchlist or FULL AH scan, prints a gold [AzMet DEAL HIT] chat line for every watched item listed at or below your Deal Alert target (once per item per AH visit, again only if it drops further).",
              off = "No deal chat lines. DEAL! badges, the DEAL HIT weather bar and tooltip alert status still work." },
            { key = "trackLoot", name = "Mob & Node Loot Tracking", cmd = "/am farm", minimal = true,
              desc = "Records every loot window: Mob EV per kill (incl. skinning), gathering node EV, World Map node pin locations, Farm Heatmap kills, and active Farm Session gold/hr.",
              off = "Looting records nothing: Mob EV, node EV, new node pins, heatmap cells and farm sessions stop growing. Existing data is kept." },
            { key = "sharedWatchlist", name = "Shared Alt Watchlist", default = true, apply = bpApplyWatchlist, minimal = nil,
              desc = "When ON, all characters on this realm/faction share one unified Watchlist (full parity across alts). AH price history is always shared either way.",
              off = "Each character keeps its own independent Watchlist (seeded from your shared list the first time you decouple so it does not start blank). Flipping back ON restores the shared list without deleting per-alt lists." },
        },
    },
}

local BREAKER_DEFS = {}
for _, grp in ipairs(BREAKER_GROUPS) do
    for _, def in ipairs(grp.rows) do
        table.insert(BREAKER_DEFS, def)
    end
end

local function breakerGet(def)
    local tbl = (def.store == "db") and AM.db or AM.settings
    if type(tbl) ~= "table" then return def.default ~= false end
    local v = tbl[def.key]
    if v == nil then return def.default ~= false end
    return v == true
end

local function breakerSet(def, value)
    local tbl = (def.store == "db") and AM.db or AM.settings
    if type(tbl) ~= "table" then return end
    tbl[def.key] = value and true or false
end

local function runBreakerApply(fn)
    if not fn then return end
    local ok, err = pcall(fn)
    if not ok and geterrorhandler then geterrorhandler()(err) end
end

local function afterBreakerChange()
    UI.RefreshBreakerPanel()
    if mainFrame then
        updateHeaderToggles(mainFrame)
        if mainFrame:IsShown() then UI.Refresh() else layoutTabBar(mainFrame) end
    end
end

function UI.SetTabVisible(key, visible)
    if not AM.settings then return false end
    if type(AM.settings.hiddenTabs) ~= "table" then AM.settings.hiddenTabs = {} end
    local want = (visible == true)
    if not want then
        local curVis = UI.GetVisibleTabs()
        if #curVis <= 1 and curVis[1] == key then
            print("|cff38bdf8[Azeroth Meteorology]|r At least one terminal tab must stay visible.")
            return false
        end
        AM.settings.hiddenTabs[key] = true
    else
        AM.settings.hiddenTabs[key] = nil
    end
    if state.activeTab == key and not want then
        local nextVis = UI.GetVisibleTabs()
        state.activeTab = nextVis[1] or "MARKET"
    end
    afterBreakerChange()
    return true
end

function UI.ShowPresetWelcome()
    if AM.settings then AM.settings.presetWelcomeSeen = false end
    local f = createMainFrame()
    f:Show()
    UI.Refresh()
end

local function bpSetSwitch(row, on)
    if row._on == on then return end
    row._on = on
    local sw = row._sw
    if on then
        styleBox(sw, SW_ON_TRACK, SW_ON_BORDER)
        sw._txt:ClearAllPoints()
        sw._txt:SetPoint("LEFT", sw, "LEFT", 8, 0)
        sw._txt:SetText("ON")
        sw._txt:SetTextColor(0.92, 1.00, 0.95, 1)
        sw._thumb:ClearAllPoints()
        sw._thumb:SetPoint("RIGHT", sw, "RIGHT", -3, 0)
        styleBox(sw._thumb, SW_ON_THUMB, SW_ON_THUMB_EDGE)
        row._accent:SetColorTexture(SW_ON_BORDER[1], SW_ON_BORDER[2], SW_ON_BORDER[3], 1)
        row._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    else
        styleBox(sw, SW_OFF_TRACK, SW_OFF_BORDER)
        sw._txt:ClearAllPoints()
        sw._txt:SetPoint("RIGHT", sw, "RIGHT", -7, 0)
        sw._txt:SetText("OFF")
        sw._txt:SetTextColor(0.62, 0.66, 0.72, 1)
        sw._thumb:ClearAllPoints()
        sw._thumb:SetPoint("LEFT", sw, "LEFT", 3, 0)
        styleBox(sw._thumb, SW_OFF_THUMB, SW_OFF_THUMB_EDGE)
        row._accent:SetColorTexture(SW_OFF_BORDER[1], SW_OFF_BORDER[2], SW_OFF_BORDER[3], 0.8)
        row._name:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    end
end

-- Hoisted row handlers (bound once at row creation)
local function bpRow_ShowTooltip(row)
    local def = row and row._def
    if not def then return end
    local on = breakerGet(def)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddDoubleLine(def.name, on and "[ON]" or "[OFF]",
        COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3],
        on and 0.20 or 0.62, on and 0.85 or 0.66, on and 0.52 or 0.72)
    GameTooltip:AddLine(def.desc, 0.85, 0.90, 0.95, true)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("When OFF: " .. def.off, 0.96, 0.62, 0.04, true)
    if def.cmd then
        GameTooltip:AddLine("Slash: " .. def.cmd, 0.55, 0.65, 0.75)
    end
    GameTooltip:AddLine("Click anywhere on this row to flip it " .. (on and "OFF" or "ON") .. ".", 0.45, 0.52, 0.60)
    GameTooltip:Show()
end

local function bpRow_OnEnter(self)
    styleBox(self, BP_ROW_BG_HOVER, COLORS.cyan)
    bpRow_ShowTooltip(self)
end

local function bpRow_OnLeave(self)
    styleBox(self, BP_ROW_BG, COLORS.border)
    GameTooltip:Hide()
end

local function bpRow_OnClick(self)
    local def = self._def
    if not def then return end
    breakerSet(def, not breakerGet(def))
    runBreakerApply(def.apply)
    afterBreakerChange()
    if GameTooltip.IsOwned and GameTooltip:IsOwned(self) then bpRow_ShowTooltip(self) end
end

local function bpApplyBulk(mode)
    local pending = {}
    local changed = 0
    for _, def in ipairs(BREAKER_DEFS) do
        local target
        if mode == "ALL" then
            target = (def.key ~= "shiftOnlyTooltips")
        elseif mode == "DEFAULTS" then
            target = (def.default ~= false)
        else
            target = def.minimal
        end
        if target ~= nil and breakerGet(def) ~= target then
            breakerSet(def, target)
            changed = changed + 1
            if def.apply then pending[def.apply] = true end
        end
    end
    for fn in pairs(pending) do runBreakerApply(fn) end
    afterBreakerChange()
    return changed
end

function UI.ApplyExperiencePreset(presetName)
    local key = tostring(presetName or ""):upper()
    if key ~= "LITE" and key ~= "STANDARD" and key ~= "ADVANCED" then return nil, 0 end
    if not AM.settings then return nil, 0 end
    local spec = PRESET_TABS[key]
    AM.settings.hiddenTabs = {}
    local visCount = 0
    for _, td in ipairs(TAB_DEFS) do
        if spec[td.key] then
            visCount = visCount + 1
        else
            AM.settings.hiddenTabs[td.key] = true
        end
    end
    AM.settings.presetWelcomeSeen = true
    -- Sync world breakers cleanly to match the chosen cockpit tier
    if key == "LITE" then
        bpApplyBulk("MINIMAL")
        AM.settings.autoScanOnAH = true
    else
        bpApplyBulk("DEFAULTS")
    end
    if not UI.IsTabVisible(state.activeTab) then
        local vis = UI.GetVisibleTabs()
        state.activeTab = vis[1] or "MARKET"
    end
    afterBreakerChange()
    local label = (key == "LITE") and "LITE (Market · Sell · Orders)"
        or ((key == "STANDARD") and "STANDARD (6 tabs)" or "ADVANCED (All 8 tabs)")
    print(string.format("|cff38bdf8[Azeroth Meteorology]|r Cockpit preset applied: %s.", label))
    return key, visCount
end

local function bpAllOn_OnClick()
    local n = bpApplyBulk("ALL")
    print(string.format("|cff38bdf8[Azeroth Meteorology]|r Breaker Panel: ALL ON — %d module(s) switched on.", n))
end

local function bpDefaults_OnClick()
    local n = bpApplyBulk("DEFAULTS")
    print(string.format("|cff38bdf8[Azeroth Meteorology]|r Breaker Panel reset to factory defaults (%d change(s)).", n))
end

local function bpMinimal_OnClick()
    local n = bpApplyBulk("MINIMAL")
    print(string.format("|cff38bdf8[Azeroth Meteorology]|r Breaker Panel: MINIMAL — %d module(s) switched off. Click DEFAULTS or ALL ON to restore.", n))
end

local function bpResetPos_OnClick()
    if AM.Core and AM.Core.ResetPositions then AM.Core.ResetPositions() end
end

local function bpClose_OnClick()
    if breakerPanel then breakerPanel:Hide() end
end

local function bpPanel_OnDragStart(self)
    self:StartMoving()
end

local function bpPanel_OnDragStop(self)
    self:StopMovingOrSizing()
end

local function bpPanel_OnShow()
    local g = mainFrame and mainFrame._gearBtn
    if g then
        g:SetActive(true)
        tintGearIcon(g, false)
    end
end

local function bpPanel_OnHide()
    local g = mainFrame and mainFrame._gearBtn
    if g then
        g:SetActive(false)
        tintGearIcon(g, false)
    end
    GameTooltip:Hide()
end

StaticPopupDialogs["AZMET_RESTORE_CHART_POINTS"] = {
    text = "Revert ALL chart point deletions in this market?\n\n%s\n\nRestores saved deleted points for every item in this realm/faction market. Other markets are unchanged. Charts, basket and statistics will recalculate; outliers may return. Normal history limits apply on future scans.",
    button1 = "Revert All",
    button2 = "Cancel",
    OnAccept = function(_, data)
        if not data or data.region ~= AM.region or data.marketKey ~= AM.Core.GetMarketKey() then
            print("|cffff7777[Azeroth Meteorology]|r Market changed; no chart points were restored.")
            return
        end
        local restored, duplicates, skipped = AM.Core.RestoreExcludedHistory(data.region)
        if restored == nil then
            print("|cffff7777[Azeroth Meteorology]|r Market history is unavailable; no chart points were restored.")
            return
        end
        print(string.format("|cff38bdf8[Azeroth Meteorology]|r Restored %d chart point(s); %d already present (recovery copies kept); %d invalid item(s) or sample(s) left unchanged.",
            restored, duplicates, skipped))
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local function bpRevertChartPoints()
    if not AM.region then
        print("|cffff7777[Azeroth Meteorology]|r Market history is unavailable; no chart points were restored.")
        return
    end
    local key = AM.Core.GetMarketKey()
    StaticPopup_Show("AZMET_RESTORE_CHART_POINTS", key, nil, { region = AM.region, marketKey = key })
end

local function bpCreateRow(parent, def)
    local row = CreateFrame("Button", nil, parent, "BackdropTemplate")
    row:SetHeight(BP_ROW_H)
    row:RegisterForClicks("LeftButtonUp")
    styleBox(row, BP_ROW_BG, COLORS.border)

    local accent = row:CreateTexture(nil, "ARTWORK")
    accent:SetWidth(3)
    accent:SetPoint("TOPLEFT", row, "TOPLEFT", 1, -1)
    accent:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 1, 1)
    row._accent = accent

    local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    name:SetPoint("LEFT", row, "LEFT", 14, 0)
    name:SetPoint("RIGHT", row, "RIGHT", def.key == "chartPointDelete" and -188 or -74, 0)
    name:SetJustifyH("LEFT")
    if name.SetWordWrap then name:SetWordWrap(false) end
    name:SetFont(STANDARD_TEXT_FONT, 11, "")
    name:SetText(def.name)
    row._name = name

    -- Tactile 54x20 switch (mouse-transparent so clicks/hover anywhere hit the row)
    local sw = CreateFrame("Frame", nil, row, "BackdropTemplate")
    sw:SetSize(54, 20)
    sw:SetPoint("RIGHT", row, "RIGHT", -10, 0)
    sw:EnableMouse(false)
    local swTxt = sw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    swTxt:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    sw._txt = swTxt
    local thumb = CreateFrame("Frame", nil, sw, "BackdropTemplate")
    thumb:SetSize(14, 14)
    thumb:EnableMouse(false)
    sw._thumb = thumb
    row._sw = sw

    if def.key == "chartPointDelete" then
        local revert = makeButton(row, "Revert All", 108, 20, bpRevertChartPoints)
        revert:SetPoint("RIGHT", sw, "LEFT", -5, 0)
        UI.AttachTooltip(revert, {
            title = "Revert all deletions",
            lines = {
                "Restore deleted chart points for every item in the current realm/faction market, even when the deletion breaker is OFF. Confirmation required.",
                "Other markets are unchanged. Outliers return and chart, basket and history statistics recalculate. Normal history limits apply on later scans.",
            },
        })
        row._revert = revert
    end

    row._def = def
    row:SetScript("OnClick", bpRow_OnClick)
    row:SetScript("OnEnter", bpRow_OnEnter)
    row:SetScript("OnLeave", bpRow_OnLeave)
    return row
end

-- Modular Tabs row handlers (hoisted for zero per-refresh closures)
local function bpModRow_ShowTooltip(row)
    local td = row and row._tabDef
    if not td then return end
    local on = UI.IsTabVisible(td.key)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddDoubleLine(td.label .. " Tab", on and "[VISIBLE]" or "[HIDDEN]",
        COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3],
        on and 0.20 or 0.62, on and 0.85 or 0.66, on and 0.52 or 0.72)
    GameTooltip:AddLine(td.title .. " — " .. td.desc, 0.85, 0.90, 0.95, true)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("When HIDDEN: Removed from the top tab bar for a cleaner workspace. Passive tracking still runs under the hood — zero data is lost.", 0.96, 0.62, 0.04, true)
    GameTooltip:AddLine("Click anywhere on this row to " .. (on and "hide" or "show") .. " this tab.", 0.45, 0.52, 0.60)
    GameTooltip:Show()
end

local function bpModRow_OnEnter(self)
    styleBox(self, BP_ROW_BG_HOVER, COLORS.cyan)
    bpModRow_ShowTooltip(self)
end

local function bpModRow_OnLeave(self)
    styleBox(self, BP_ROW_BG, COLORS.border)
    GameTooltip:Hide()
end

local function bpModRow_OnClick(self)
    local td = self._tabDef
    if not td then return end
    UI.SetTabVisible(td.key, not UI.IsTabVisible(td.key))
    if GameTooltip.IsOwned and GameTooltip:IsOwned(self) then bpModRow_ShowTooltip(self) end
end

local function bpCreateModRow(parent, td)
    local row = CreateFrame("Button", nil, parent, "BackdropTemplate")
    row:SetHeight(BP_ROW_H)
    styleBox(row, BP_ROW_BG, COLORS.border)

    local acc = row:CreateTexture(nil, "ARTWORK")
    acc:SetWidth(3)
    acc:SetPoint("TOPLEFT", row, "TOPLEFT", 1, -1)
    acc:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 1, 1)
    row._accent = acc

    local sw = CreateFrame("Frame", nil, row, "BackdropTemplate")
    sw:SetSize(56, 20)
    sw:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    local thumb = CreateFrame("Frame", nil, sw, "BackdropTemplate")
    thumb:SetSize(14, 14)
    sw._thumb = thumb
    local swTxt = sw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    swTxt:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    sw._txt = swTxt
    row._sw = sw

    local nm = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    nm:SetPoint("LEFT", row, "LEFT", 12, 0)
    nm:SetPoint("RIGHT", sw, "LEFT", -8, 0)
    nm:SetJustifyH("LEFT")
    if nm.SetWordWrap then nm:SetWordWrap(false) end
    nm:SetFont(STANDARD_TEXT_FONT, 11, "")
    nm:SetText(td.label .. "  |cff64748b— " .. td.title .. "|r")
    row._name = nm

    row._tabDef = td
    row:SetScript("OnClick", bpModRow_OnClick)
    row:SetScript("OnEnter", bpModRow_OnEnter)
    row:SetScript("OnLeave", bpModRow_OnLeave)
    return row
end

local function bpSwitchPage(p, page)
    p._page = page
    local isMod = (page == "MODULAR")
    if p._tabWorld then p._tabWorld:SetActive(not isMod) end
    if p._tabMod then p._tabMod:SetActive(isMod) end
    if p._sf then p._sf:SetShown(not isMod) end
    if p._modPane then p._modPane:SetShown(isMod) end
    UI.RefreshBreakerPanel()
end

local function buildModularPane(parent, topAnchor)
    local pane = CreateFrame("Frame", nil, parent)
    pane:SetPoint("TOPLEFT", topAnchor, "BOTTOMLEFT", 9, -6)
    pane:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -10, 28)

    local pBox = CreateFrame("Frame", nil, pane, "BackdropTemplate")
    pBox:SetHeight(52)
    pBox:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, 0)
    pBox:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, 0)
    styleBox(pBox, COLORS.panel, COLORS.border)

    local pLbl = pBox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    pLbl:SetPoint("TOPLEFT", pBox, "TOPLEFT", 8, -6)
    pLbl:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    pLbl:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    pLbl:SetText("COCKPIT PRESETS")

    local pState = pBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pState:SetPoint("TOPRIGHT", pBox, "TOPRIGHT", -8, -6)
    pState:SetFont(STANDARD_TEXT_FONT, 9, "")
    pState:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    pane._presetState = pState

    local bLite = makeButton(pBox, "LITE (3 Tabs)", 104, 22, function() UI.ApplyExperiencePreset("LITE") end)
    bLite:SetPoint("BOTTOMLEFT", pBox, "BOTTOMLEFT", 8, 6)
    UI.AttachTooltip(bLite, {
        title = "LITE — Clean Auction Addon",
        lines = {
            "Visible Tabs: MARKET, SELL, ORDERS.",
            "Keeps tooltips, minimap & AH dock ON while hiding extra tabs and heavy world overlays.",
        },
    })

    local bStd = makeButton(pBox, "STANDARD (6 Tabs)", 122, 22, function() UI.ApplyExperiencePreset("STANDARD") end)
    bStd:SetPoint("LEFT", bLite, "RIGHT", 6, 0)
    UI.AttachTooltip(bStd, {
        title = "STANDARD — Everyday Goldmaker",
        lines = {
            "Visible Tabs: MARKET, SELL, GEAR, LEDGER, ASSETS, ORDERS.",
            "Standard world helpers ON; tucks ANALYTICS & KEEPERS out of sight until wanted.",
        },
    })

    local bAdv = makeButton(pBox, "ADVANCED (All 8)", 118, 22, function() UI.ApplyExperiencePreset("ADVANCED") end)
    bAdv:SetPoint("LEFT", bStd, "RIGHT", 6, 0)
    UI.AttachTooltip(bAdv, {
        title = "ADVANCED — Full EVE Command Center",
        lines = {
            "Visible Tabs: All 8 tabs (MARKET, SELL, GEAR, ANALYTICS, LEDGER, ASSETS, ORDERS, KEEPERS).",
            "Full standard world suite ON.",
        },
    })
    pane._presetBtns = { LITE = bLite, STANDARD = bStd, ADVANCED = bAdv }

    local sec = pane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    sec:SetPoint("TOPLEFT", pBox, "BOTTOMLEFT", 2, -10)
    sec:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    sec:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    sec:SetText("INDIVIDUAL TERMINAL TABS  |cff64748b(Hide visual clutter · passive tracking stays ON)|r")

    local rows = {}
    local y = 78
    for _, td in ipairs(TAB_DEFS) do
        local row = bpCreateModRow(pane, td)
        row:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -y)
        row:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, -y)
        table.insert(rows, row)
        y = y + BP_ROW_H + BP_ROW_GAP
    end
    pane._modRows = rows
    pane:Hide()
    return pane
end

local function buildBreakerPanel()
    if breakerPanel then return breakerPanel end

    local p = CreateFrame("Frame", "AzerothMeteorologyBreakerPanel", UIParent, "BackdropTemplate")
    p:SetSize(BP_W, BP_H)
    p:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    p:SetFrameStrata("DIALOG")
    p:SetToplevel(true)
    p:SetMovable(true)
    p:SetClampedToScreen(true)
    p:EnableMouse(true)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", bpPanel_OnDragStart)
    p:SetScript("OnDragStop", bpPanel_OnDragStop)
    p:SetScript("OnShow", bpPanel_OnShow)
    p:SetScript("OnHide", bpPanel_OnHide)
    styleBox(p, COLORS.bg, COLORS.cyan)
    tinsert(UISpecialFrames, "AzerothMeteorologyBreakerPanel")

    -- Header: title + ALL ON / MINIMAL / close on row 1, legend subtitle on row 2
    local hdr = CreateFrame("Frame", nil, p, "BackdropTemplate")
    hdr:SetHeight(50)
    hdr:SetPoint("TOPLEFT", 1, -1)
    hdr:SetPoint("TOPRIGHT", -1, -1)
    styleBox(hdr, COLORS.panel, COLORS.border)

    local closeBtn = makeButton(hdr, "×", 22, 20, bpClose_OnClick)
    closeBtn:SetPoint("TOPRIGHT", hdr, "TOPRIGHT", -6, -5)

    local minBtn = makeButton(hdr, "MINIMAL", 54, 20, bpMinimal_OnClick)
    minBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
    minBtn._label:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)

    local defBtn = makeButton(hdr, "DEFAULTS", 60, 20, bpDefaults_OnClick)
    defBtn:SetPoint("RIGHT", minBtn, "LEFT", -4, 0)
    defBtn._label:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)

    local allBtn = makeButton(hdr, "ALL ON", 48, 20, bpAllOn_OnClick)
    allBtn:SetPoint("RIGHT", defBtn, "LEFT", -4, 0)
    allBtn._label:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)

    local title = hdr:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("LEFT", hdr, "TOPLEFT", 12, -15)
    title:SetPoint("RIGHT", allBtn, "LEFT", -8, 0)
    title:SetJustifyH("LEFT")
    if title.SetWordWrap then title:SetWordWrap(false) end
    title:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    title:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    title:SetText("AZEROTH METEOROLOGY |cff64748b// BREAKERS|r")

    local sub = hdr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sub:SetPoint("LEFT", hdr, "BOTTOMLEFT", 12, 12)
    sub:SetPoint("RIGHT", hdr, "BOTTOMRIGHT", -10, 12)
    sub:SetJustifyH("LEFT")
    if sub.SetWordWrap then sub:SetWordWrap(false) end
    sub:SetFont(STANDARD_TEXT_FONT, 10, "")
    sub:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    sub:SetText("|cff34d399Green|r = ON  ·  |cff8a94a3Grey|r = OFF  ·  Hover any row for full description")

    UI.AttachTooltip(allBtn, {
        title = "ALL ON",
        lines = {
            "Flips all feature breakers ON (keeps Shift-Only Tooltips OFF so tooltips stay visible without holding Shift).",
            { "No data is touched; this only re-enables modules.", 0.58, 0.64, 0.72 },
        },
    })
    UI.AttachTooltip(defBtn, {
        title = "DEFAULTS",
        lines = {
            "Resets every breaker to its factory default (standard features ON; Shift-Only Tooltips, Login Chat Banner and Right-Click Delete OFF).",
        },
    })

    local offNames, keepNames, asIsNames = {}, {}, {}
    for _, def in ipairs(BREAKER_DEFS) do
        if def.minimal == false then
            table.insert(offNames, def.name)
        elseif def.minimal == true then
            table.insert(keepNames, def.name)
        else
            table.insert(asIsNames, def.name)
        end
    end
    UI.AttachTooltip(minBtn, {
        title = "MINIMAL — Bare-Bones Terminal",
        lines = {
            "Strips AM down to the Trading Terminal + manual AH scanning (SCAN AH / FULL AH).",
            { "Turns OFF: " .. table.concat(offNames, ", ") .. ".", 0.96, 0.62, 0.04 },
            { "Keeps ON: " .. table.concat(keepNames, ", ") .. ".", 0.20, 0.83, 0.60 },
            { "Left as-is: " .. table.concat(asIsNames, ", ") .. ".", 0.58, 0.64, 0.72 },
            { "No data is deleted. Flip any row back ON, or click ALL ON to restore everything.", 0.55, 0.65, 0.75 },
        },
    })

    -- Breaker Panel 2-Tab Mode Bar: WORLD & UI | MODULAR TABS
    local modeBar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    modeBar:SetHeight(26)
    modeBar:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 9, -6)
    modeBar:SetPoint("TOPRIGHT", hdr, "BOTTOMRIGHT", -10, -6)
    styleBox(modeBar, COLORS.panel, COLORS.border)

    local tabWorld = makeButton(modeBar, "WORLD & UI", 112, 20, function() bpSwitchPage(p, "WORLD") end)
    tabWorld:SetPoint("LEFT", modeBar, "LEFT", 4, 0)
    UI.AttachTooltip(tabWorld, {
        title = "World & UI Breakers",
        lines = { "Switch individual tooltips, bag/bank/mail buttons, World Map pins, Compact HUD, and scan helpers ON or OFF." },
    })

    local tabMod = makeButton(modeBar, "MODULAR TABS", 122, 20, function() bpSwitchPage(p, "MODULAR") end)
    tabMod:SetPoint("LEFT", tabWorld, "RIGHT", 4, 0)
    UI.AttachTooltip(tabMod, {
        title = "Modular Terminal Tabs & Presets",
        lines = { "Curate which of the 8 main terminal tabs appear, or apply LITE / STANDARD / ADVANCED cockpit presets." },
    })

    local prevWelBtn = makeButton(modeBar, "PREVIEW WELCOME", 114, 20, function()
        UI.ShowPresetWelcome()
    end)
    prevWelBtn:SetPoint("RIGHT", modeBar, "RIGHT", -4, 0)
    UI.AttachTooltip(prevWelBtn, {
        title = "Preview First-Run Preset Bar",
        lines = { "Shows the inline LITE / STANDARD / ADVANCED welcome banner at the top of the Trading Terminal (same as /am welcome)." },
    })

    p._tabWorld = tabWorld
    p._tabMod = tabMod
    p._page = "WORLD"

    -- Scrollable body (WORLD & UI breakers)
    local sf = CreateFrame("ScrollFrame", "AzerothMeteorologyBreakerScroll", p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", modeBar, "BOTTOMLEFT", 0, -6)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -30, 28)
    p._sf = sf
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(BP_CONTENT_W, 10)
    sf:SetScrollChild(content)

    -- Modular Tabs & Experience Presets pane
    p._modPane = buildModularPane(p, modeBar)
    tabWorld:SetActive(true)
    tabMod:SetActive(false)

    p._rows = {}
    local y = 0
    for _, grp in ipairs(BREAKER_GROUPS) do
        local sec = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        sec:SetPoint("TOPLEFT", content, "TOPLEFT", 2, -(y + 6))
        sec:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
        sec:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        sec:SetText(grp.title)

        local rule = content:CreateTexture(nil, "ARTWORK")
        rule:SetHeight(1)
        rule:SetPoint("TOPLEFT", content, "TOPLEFT", 2, -(y + 20))
        rule:SetPoint("TOPRIGHT", content, "TOPRIGHT", -2, -(y + 20))
        rule:SetColorTexture(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)

        y = y + BP_SECTION_H
        for _, def in ipairs(grp.rows) do
            local row = bpCreateRow(content, def)
            row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
            row:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, -y)
            table.insert(p._rows, row)
            y = y + BP_ROW_H + BP_ROW_GAP
        end
        y = y + 6
    end
    content:SetHeight(math.max(10, y))

    local resetPosBtn = makeButton(p, "RESET POS", 68, 18, bpResetPos_OnClick)
    resetPosBtn:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -10, 6)
    UI.AttachTooltip(resetPosBtn, {
        title = "Reset Positions",
        lines = { "Resets the Trading Terminal size/position (STD centered), AM minimap icon, AH dock, and Drop button back to defaults." },
    })

    local footer = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    footer:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 12, 9)
    footer:SetPoint("RIGHT", resetPosBtn, "LEFT", -8, 0)
    footer:SetJustifyH("LEFT")
    footer:SetFont(STANDARD_TEXT_FONT, 9, "")
    footer:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    p._footer = footer

    p:Hide()
    breakerPanel = p
    return p
end

function UI.RefreshBreakerPanel()
    local p = breakerPanel
    if not p or not p:IsShown() then return end
    local onCount = 0
    for _, row in ipairs(p._rows) do
        local on = breakerGet(row._def)
        if on then onCount = onCount + 1 end
        bpSetSwitch(row, on)
    end
    local visTabs = 0
    if p._modPane and p._modPane._modRows then
        for _, row in ipairs(p._modPane._modRows) do
            local on = UI.IsTabVisible(row._tabDef.key)
            if on then visTabs = visTabs + 1 end
            bpSetSwitch(row, on)
        end
        local activePreset = UI.GetActivePreset()
        if p._modPane._presetBtns then
            for k, btn in pairs(p._modPane._presetBtns) do
                btn:SetActive(k == activePreset)
            end
        end
        if p._modPane._presetState then
            p._modPane._presetState:SetText(string.format("ACTIVE: |cff34d399%s|r (%d/%d tabs)", activePreset, visTabs, #TAB_DEFS))
        end
    end
    if p._page == "MODULAR" then
        p._footer:SetText(string.format("|cff34d399%d|r / %d tabs visible  ·  Preset: %s  ·  Persists across /reload",
            visTabs, #TAB_DEFS, UI.GetActivePreset()))
    else
        p._footer:SetText(string.format("|cff34d399%d|r / %d breakers ON  ·  Saved instantly  ·  Persists across /reload",
            onCount, #p._rows))
    end
end

function UI.OpenBreakerPanel(initialPage)
    if InCombatLockdown and InCombatLockdown() then
        print("|cff38bdf8[Azeroth Meteorology]|r Cannot open Breaker Panel during combat.")
        return
    end
    local p = buildBreakerPanel()
    p:Show()
    p:Raise()
    if initialPage == "MODULAR" or initialPage == "WORLD" then
        bpSwitchPage(p, initialPage)
    else
        UI.RefreshBreakerPanel()
    end
end

function UI.ToggleBreakerPanel()
    if breakerPanel and breakerPanel:IsShown() then
        breakerPanel:Hide()
        return
    end
    UI.OpenBreakerPanel()
end

-- =========================================================================
-- NATIVE BLIZZARD OPTIONS -> ADDONS PANEL (Esc -> Options -> AddOns)
-- =========================================================================
local amOptionsRegistered = false
local function registerBlizzardOptions()
    if amOptionsRegistered then return end
    amOptionsRegistered = true
    local panel = CreateFrame("Frame", "AzerothMeteorologyOptionsPanel")
    panel.name = "Azeroth Meteorology"

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("Azeroth Meteorology  |cff64748bv" .. tostring(AM.VERSION) .. "|r")

    local desc = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    desc:SetWidth(540)
    desc:SetJustifyH("LEFT")
    desc:SetText("Local macro-economy observatory, AH scanners, Target-Mat DE sourcing, Craft Profit, Farm Heatmap, and Bank-Alt logistics for WoW: Forever.")

    local openBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    openBtn:SetSize(180, 26)
    openBtn:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -18)
    openBtn:SetText("Open Trading Terminal")
    openBtn:SetScript("OnClick", function()
        if UI.Toggle then UI.Toggle() end
    end)

    local brkBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    brkBtn:SetSize(170, 26)
    brkBtn:SetPoint("LEFT", openBtn, "RIGHT", 10, 0)
    brkBtn:SetText("Open Breaker Panel")
    brkBtn:SetScript("OnClick", function()
        if UI.OpenBreakerPanel then UI.OpenBreakerPanel() end
    end)

    local rstBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    rstBtn:SetSize(170, 26)
    rstBtn:SetPoint("LEFT", brkBtn, "RIGHT", 10, 0)
    rstBtn:SetText("Reset Window Positions")
    rstBtn:SetScript("OnClick", function()
        if AM.Core and AM.Core.ResetPositions then AM.Core.ResetPositions() end
    end)

    local cmds = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cmds:SetPoint("TOPLEFT", openBtn, "BOTTOMLEFT", 0, -18)
    cmds:SetWidth(540)
    cmds:SetJustifyH("LEFT")
    cmds:SetText("|cff38bdf8Slash Commands:|r  /am (terminal)  ·  /am breakers (settings)  ·  /am de <mat>  ·  /am heat  ·  /am help")

    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, panel, panel.name)
        if ok and cat then pcall(Settings.RegisterAddOnCategory, cat) end
    elseif InterfaceOptions_AddCategory then
        pcall(InterfaceOptions_AddCategory, panel)
    end
end

-- Keep switches + header TIPS/AUTO in sync with slash commands, map HEAT, and Mail Prof toggles
AM.Subscribe(function(event)
    if event == "DB_READY" then
        registerBlizzardOptions()
    elseif event == "POSITIONS_RESET" then
        ensureMinimapButton()
        if ahDockBtn then
            local ah = AuctionHouseFrame or AuctionFrame
            if ah then
                ahDockBtn:ClearAllPoints()
                ahDockBtn:SetPoint("TOPRIGHT", ah, "TOPRIGHT", -32, -3)
            end
        end
        ensureAHDock()
        if mainFrame then applyWindowSizeMode(mainFrame, "STD", true) end
        if AM.Logistics and AM.Logistics.ApplyBreakers then AM.Logistics.ApplyBreakers() end
    elseif event == "BREAKERS_SYNC" or event == "MINIMAP_TOGGLE" or event == "BAGVALS_TOGGLE" then
        UI.RefreshBreakerPanel()
        if mainFrame then updateHeaderToggles(mainFrame) end
    end
end)
