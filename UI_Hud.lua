local _, AM = ...

AM.Hud = {}
local Hud = AM.Hud

-- =========================================================================
-- 3.0-D OPTIONAL BREAKER-GATED COMPACT TICKER HUD (AM.settings.miniHud)
-- Ultra-compact draggable status bar: Farm G/hr (or Active Flips P&L),
-- Undercut alerts, and Watchlist Deal Hits. Zero CPU when OFF or idle.
-- =========================================================================
local hudFrame = nil
local farmTicker = nil

local function isHudEnabled()
    return AM.settings and AM.settings.miniHud == true
end

function Hud.CollectMetrics()
    local res = {
        farming = false,
        farmGph = 0,
        farmZone = "",
        flipsCount = 0,
        flipsNet = 0,
        undercutCount = 0,
        orderCount = 0,
        dealCount = 0,
        spikeCount = 0,
    }
    if not AM.region then return res end

    if AM.MobLoot and AM.MobLoot.IsSessionActive and AM.MobLoot.IsSessionActive() then
        local st = AM.MobLoot.GetActiveSessionStats and AM.MobLoot.GetActiveSessionStats()
        if st then
            res.farming = true
            res.farmGph = st.goldPerHour or 0
            res.farmZone = st.zone or ""
        end
    end

    if (not res.farming) and AM.Ledger and AM.Ledger.GetActiveFlips then
        local lots, tot = AM.Ledger.GetActiveFlips({ matsOnly = true })
        res.flipsCount = #lots
        res.flipsNet = (tot and tot.totalUnrealized) or 0
    end

    if AM.Ledger and AM.Ledger.GetAllOwnedOrders and AM.Ledger.EvaluateOrderStatus then
        local orders = AM.Ledger.GetAllOwnedOrders()
        res.orderCount = #orders
        for _, o in ipairs(orders) do
            local st = AM.Ledger.EvaluateOrderStatus(o)
            if st and st.code == "UNDERCUT" then
                res.undercutCount = res.undercutCount + 1
            end
        end
    end

    if AM.Stats and AM.Stats.GetActionableWeather then
        local w = AM.Stats.GetActionableWeather(15, -15)
        res.dealCount = (w and w.dealAlerts and #w.dealAlerts) or 0
        res.spikeCount = (w and w.sellAlerts and #w.sellAlerts) or 0
    end

    return res
end

local function stopFarmTicker()
    if farmTicker then
        farmTicker:Cancel()
        farmTicker = nil
    end
end

local function ensureFarmTicker(active)
    if active and isHudEnabled() then
        if not farmTicker and C_Timer and C_Timer.NewTicker then
            farmTicker = C_Timer.NewTicker(2.0, function()
                if not isHudEnabled() or not (AM.MobLoot and AM.MobLoot.IsSessionActive and AM.MobLoot.IsSessionActive()) then
                    stopFarmTicker()
                    return
                end
                Hud.Refresh()
            end)
        end
    else
        stopFarmTicker()
    end
end

local function restorePosition(f)
    f:ClearAllPoints()
    local pos = AM.settings and AM.settings.hudPos
    if type(pos) == "table" and pos.point and type(pos.x) == "number" and type(pos.y) == "number" then
        f:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x, pos.y)
    else
        f:SetPoint("TOP", UIParent, "TOP", 0, -72)
    end
end

local function ensureHudFrame()
    if hudFrame then return hudFrame end
    local f = CreateFrame("Button", "AzMetMiniHud", UIParent, "BackdropTemplate")
    f:SetSize(280, 24)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    f:SetBackdropColor(0.043, 0.063, 0.090, 0.92)
    f:SetBackdropBorderColor(0.220, 0.741, 0.973, 0.75)

    local txt = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    txt:SetPoint("CENTER", 0, 0)
    txt:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    txt:SetJustifyH("CENTER")
    f._txt = txt

    f:SetScript("OnDragStart", function(self)
        if InCombatLockdown and InCombatLockdown() then return end
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        if AM.settings and point then
            AM.settings.hudPos = {
                point = point,
                relPoint = relPoint or point,
                x = math.floor((x or 0) + 0.5),
                y = math.floor((y or 0) + 0.5),
            }
        end
    end)
    f:SetScript("OnClick", function(self, btn)
        if InCombatLockdown and InCombatLockdown() then
            print("|cff38bdf8[Azeroth Meteorology]|r Cannot open Trading Terminal during combat.")
            return
        end
        local m = self._metrics
        local canOpen = function(tabKey)
            return AM.UI and AM.UI.OpenTab and ((not AM.UI.IsTabVisible) or AM.UI.IsTabVisible(tabKey))
        end
        if btn == "RightButton" then
            if m and m.undercutCount > 0 and canOpen("ORDERS") then
                AM.UI.OpenTab("ORDERS")
            elseif canOpen("MARKET") then
                AM.UI.OpenTab("MARKET")
            elseif AM.UI and AM.UI.Toggle then
                AM.UI.Toggle()
            end
            return
        end
        if AM.UI and AM.UI.OpenTab then
            if m and m.farming and canOpen("LEDGER") then
                AM.UI.OpenTab("LEDGER")
            elseif m and m.undercutCount > 0 and canOpen("ORDERS") then
                AM.UI.OpenTab("ORDERS")
            elseif m and m.dealCount > 0 and canOpen("MARKET") then
                AM.UI.OpenTab("MARKET")
            else
                AM.UI.Toggle()
            end
        elseif AM.UI and AM.UI.Toggle then
            AM.UI.Toggle()
        end
    end)
    f:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(0.22, 0.74, 0.97, 1)
        local m = self._metrics or Hud.CollectMetrics()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Azeroth Meteorology — Compact Ticker HUD", 0.22, 0.74, 0.97)
        if m.farming then
            GameTooltip:AddDoubleLine("Live Farm Session:", "~" .. AM.Core.FormatGold(m.farmGph, true) .. "/hr (" .. tostring(m.farmZone) .. ")", 0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
        else
            local fc = (m.flipsNet >= 0) and 0.20 or 0.96
            local fg = (m.flipsNet >= 0) and 0.83 or 0.36
            local fb = (m.flipsNet >= 0) and 0.60 or 0.36
            GameTooltip:AddDoubleLine("Active Flips (" .. m.flipsCount .. "):", (m.flipsNet >= 0 and "+" or "") .. AM.Core.FormatGold(m.flipsNet, true), 0.75, 0.82, 0.90, fc, fg, fb)
        end
        GameTooltip:AddDoubleLine("Active AH Orders:", string.format("%d total · %d undercut", m.orderCount, m.undercutCount),
            0.75, 0.82, 0.90, m.undercutCount > 0 and 0.96 or 0.20, m.undercutCount > 0 and 0.36 or 0.83, m.undercutCount > 0 and 0.36 or 0.60)
        GameTooltip:AddDoubleLine("Market Weather:", string.format("%d deal hit(s) · %d sell spike(s)", m.dealCount, m.spikeCount),
            0.75, 0.82, 0.90, m.dealCount > 0 and 1.00 or 0.58, m.dealCount > 0 and 0.84 or 0.64, m.dealCount > 0 and 0.00 or 0.72)
        GameTooltip:AddLine("Left-Click: open relevant tab · Drag: move · /am hud to hide", 0.52, 0.62, 0.72, true)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(0.220, 0.741, 0.973, 0.75)
        GameTooltip:Hide()
    end)

    restorePosition(f)
    hudFrame = f
    return f
end

function Hud.Refresh()
    if not isHudEnabled() then
        stopFarmTicker()
        if hudFrame then hudFrame:Hide() end
        return
    end
    local f = ensureHudFrame()
    local m = Hud.CollectMetrics()
    f._metrics = m
    ensureFarmTicker(m.farming)

    local parts = { "|cff38bdf8AM|r" }
    if m.farming then
        table.insert(parts, "|cff34d399FARM ~" .. AM.Core.FormatGold(m.farmGph, true) .. "/hr|r")
    elseif m.flipsCount > 0 then
        local pc = (m.flipsNet >= 0) and "|cff34d399+" or "|cfff87171"
        table.insert(parts, string.format("FLIPS %s%s|r", pc, AM.Core.FormatGold(m.flipsNet, true)))
    else
        table.insert(parts, "|cff64748bFLIPS 0|r")
    end

    if m.undercutCount > 0 then
        table.insert(parts, string.format("|cfff87171%d UC|r", m.undercutCount))
    elseif m.orderCount > 0 then
        table.insert(parts, string.format("|cff34d399%d TOP|r", m.orderCount))
    end

    if m.dealCount > 0 then
        table.insert(parts, string.format("|cffffd700%d DEAL%s|r", m.dealCount, m.dealCount == 1 and "" or "S"))
    elseif m.spikeCount > 0 then
        table.insert(parts, string.format("|cff34d399%d SPIKE%s|r", m.spikeCount, m.spikeCount == 1 and "" or "S"))
    end

    f._txt:SetText(table.concat(parts, "  |cff334155·|r  "))
    local w = math.max(170, math.min(380, math.floor((f._txt:GetStringWidth() or 200) + 22)))
    f:SetWidth(w)
    f:Show()
end

function Hud.Toggle()
    if not AM.settings then AM.settings = {} end
    AM.settings.miniHud = not isHudEnabled()
    Hud.Refresh()
    AM.Notify("BREAKERS_SYNC")
    return AM.settings.miniHud
end

AM.Subscribe(function(event)
    if event == "POSITIONS_RESET" then
        if hudFrame then restorePosition(hudFrame) end
    elseif event == "DB_READY" or event == "BREAKERS_SYNC" or event == "LEDGER_UPDATED"
        or event == "ORDERS_UPDATED" or event == "FULL_SCAN_COMPLETE" or event == "HISTORY_UPDATED"
        or event == "MOB_LOOT_UPDATED" or event == "ASSETS_UPDATED" then
        if isHudEnabled() or hudFrame then
            Hud.Refresh()
        end
    end
end)
