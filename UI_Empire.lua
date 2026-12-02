local _, AM = ...

local UI = AM.UI
local COLORS = UI.COLORS
local styleBox = UI.StyleBox
local makeButton = UI.MakeButton
local state = UI.State

local ledgerHorizon = 14        -- 1=24H, 7=7D, 14=14D, 30=30D, 0=ALL
local ledgerCharFilter = "ALL"
local ledgerView = "AUCTIONS"   -- AUCTIONS | TRADES | MOBS | FARM
local ledgerMobMinKills = 1     -- 1 or 10 (synced with AM.settings.hideUncalibratedMobs)
local ledgerMobPruneArmedUntil = 0
local ledgerTradeSort = "PROFIT" -- PROFIT | SPREAD | VOL
local assetsHorizon = 30        -- 7=7D, 30=30D, 0=ALL
local assetsSearch = ""

local function buildLedgerTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(32)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local aucBtn = makeButton(bar, "AUCTIONS", 72, 22, function()
        ledgerView = "AUCTIONS"
        UI.Refresh()
    end)
    aucBtn:SetPoint("LEFT", 6, 0)
    UI.AttachTooltip(aucBtn, {
        title = "Auction Cashflow & History",
        lines = { "Every AH sale and purchase captured from your mailbox, with daily inflow/outflow chart." },
    }, "ANCHOR_BOTTOMRIGHT")
    p._aucBtn = aucBtn

    local trdBtn = makeButton(bar, "MY TRADES", 76, 22, function()
        ledgerView = "TRADES"
        UI.Refresh()
    end)
    trdBtn:SetPoint("LEFT", aucBtn, "RIGHT", 4, 0)
    UI.AttachTooltip(trdBtn, {
        title = "Personal Flip & Trade Scorecard",
        lines = {
            "Compares your average buy price vs your average sell price (after 5% AH cut) per item.",
            "Shows which flips actually made you gold and how much inventory you are still holding.",
        },
    }, "ANCHOR_BOTTOMRIGHT")
    p._trdBtn = trdBtn

    local mobBtn = makeButton(bar, "MOB EV", 60, 22, function()
        ledgerView = "MOBS"
        UI.Refresh()
    end)
    mobBtn:SetPoint("LEFT", trdBtn, "RIGHT", 4, 0)
    UI.AttachTooltip(mobBtn, {
        title = "Mob Expected Value (Gold per Kill)",
        lines = {
            "Ranks monsters you have killed by average coin + AH loot value per kill.",
            "Mobs become calibrated ('cal') once you have logged 10+ kills.",
        },
    }, "ANCHOR_BOTTOMRIGHT")
    p._mobBtn = mobBtn

    local farmBtn = makeButton(bar, "FARM & NODES", 94, 22, function()
        ledgerView = "FARM"
        UI.Refresh()
    end)
    farmBtn:SetPoint("LEFT", mobBtn, "RIGHT", 4, 0)
    UI.AttachTooltip(farmBtn, {
        title = "Mining/Herb Value & Timed Farm Sessions",
        lines = { "Tracks average gold per ore vein/herb node and timed Gold-per-Hour farming sessions (/am farm)." },
    }, "ANCHOR_BOTTOMRIGHT")
    p._farmBtn = farmBtn

    local lbl = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("LEFT", farmBtn, "RIGHT", 8, 0)
    lbl:SetFont(STANDARD_TEXT_FONT, 10, "")
    lbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    lbl:SetText("Account-wide sales, buys & mob gold/kill")
    p._subLbl = lbl

    local charBtn = makeButton(bar, "ALL CHARS", 82, 22, function()
        if ledgerCharFilter == "ALL" then
            ledgerCharFilter = AM.Ledger.GetCharKey()
        else
            ledgerCharFilter = "ALL"
        end
        UI.Refresh()
    end)
    charBtn:SetPoint("RIGHT", -6, 0)
    UI.AttachTooltip(charBtn, {
        title = "Character Filter",
        lines = { "Toggle between all characters on your account or only the character you are logged into." },
    })
    p._charBtn = charBtn

    p._hBtns = {}
    local hs = { { "ALL", 0 }, { "30D", 30 }, { "7D", 7 }, { "24H", 1 } }
    local prev = charBtn
    for _, h in ipairs(hs) do
        local hb = makeButton(bar, h[1], 34, 22, function()
            ledgerHorizon = h[2]
            UI.Refresh()
        end)
        hb:SetPoint("RIGHT", prev, "LEFT", -4, 0)
        UI.AttachTooltip(hb, {
            title = "Time Window: " .. h[1],
            lines = { "Filters sales, buys, and flip metrics to this time range." },
        })
        p._hBtns[h[2]] = hb
        prev = hb
    end

    local trdSortBtn = makeButton(bar, "PROFIT", 60, 22, function()
        if ledgerTradeSort == "PROFIT" then
            ledgerTradeSort = "SPREAD"
        elseif ledgerTradeSort == "SPREAD" then
            ledgerTradeSort = "VOL"
        else
            ledgerTradeSort = "PROFIT"
        end
        UI.Refresh()
    end)
    trdSortBtn:SetPoint("RIGHT", prev, "LEFT", -4, 0)
    UI.AttachTooltip(trdSortBtn, {
        title = "Trade Sort Mode",
        lines = {
            "PROFIT = Highest total realized gold profit first.",
            "SPREAD = Highest % profit margin per item first (two-way flips only).",
            "VOL = Highest total units bought/sold first.",
        },
    })
    trdSortBtn:Hide()
    p._trdSortBtn = trdSortBtn

    local mobFilterBtn = makeButton(bar, "HIDE <10", 74, 22, function()
        local hideNow = not (AM.settings and AM.settings.hideUncalibratedMobs)
        if AM.settings then AM.settings.hideUncalibratedMobs = hideNow end
        ledgerMobMinKills = hideNow and 10 or 1
        UI.Refresh()
    end)
    mobFilterBtn:SetPoint("RIGHT", -6, 0)
    UI.AttachTooltip(mobFilterBtn, {
        title = "Calibrated Mobs Filter (10+ Kills)",
        lines = {
            "10+ ONLY hides mobs with fewer than 10 kills so lucky 1-kill green drops don't skew your rankings.",
            "Click to toggle between 10+ ONLY and ALL MOBS.",
        },
    })
    mobFilterBtn:Hide()
    p._mobFilterBtn = mobFilterBtn

    local mobPruneBtn = makeButton(bar, "PRUNE <10", 84, 22, function()
        if not (AM.MobLoot and AM.MobLoot.CountUncalibratedMobs) then return end
        local cnt = AM.MobLoot.CountUncalibratedMobs(10)
        if cnt <= 0 then
            print("|cff38bdf8[Azeroth Meteorology]|r No uncalibrated (n<10) mobs to prune.")
            ledgerMobPruneArmedUntil = 0
            UI.Refresh()
            return
        end
        local now = time()
        if now <= ledgerMobPruneArmedUntil then
            ledgerMobPruneArmedUntil = 0
            local removed = AM.MobLoot.PruneUncalibratedMobs(10)
            print(string.format("|cff38bdf8[Azeroth Meteorology]|r Pruned %d uncalibrated (n<10) mob entr%s.", removed, removed == 1 and "y" or "ies"))
        else
            ledgerMobPruneArmedUntil = now + 4
            UI.Refresh()
            C_Timer.After(4.1, function()
                if ledgerMobPruneArmedUntil > 0 and time() > ledgerMobPruneArmedUntil then
                    ledgerMobPruneArmedUntil = 0
                    UI.RequestRefresh()
                end
            end)
        end
    end)
    mobPruneBtn:SetPoint("RIGHT", mobFilterBtn, "LEFT", -4, 0)
    UI.AttachTooltip(mobPruneBtn, {
        title = "Prune Low-Sample Mobs (<10 Kills)",
        lines = {
            "Permanently clears out one-off quest mobs you killed fewer than 10 times to keep your database clean.",
            "Requires a second click within 4 seconds to confirm.",
        },
    })
    mobPruneBtn:Hide()
    p._mobPruneBtn = mobPruneBtn

    local sessBtn = makeButton(bar, "START SESSION", 104, 22, function()
        if AM.MobLoot then
            if AM.MobLoot.IsSessionActive() then AM.MobLoot.StopSession() else AM.MobLoot.StartSession() end
        end
        UI.Refresh()
    end)
    sessBtn:SetPoint("RIGHT", -6, 0)
    UI.AttachTooltip(sessBtn, {
        title = "Timed Farm Session (/am farm)",
        lines = { "Starts or stops a live Gold-per-Hour timer that counts every coin, looted item, and mined vein." },
    })
    sessBtn:Hide()
    p._sessBtn = sessBtn

    -- 4 KPI cards
    local kpiStrip = CreateFrame("Frame", nil, p)
    kpiStrip:SetHeight(52)
    kpiStrip:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
    kpiStrip:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -8)
    p._kpis = {}
    local kTitles = { "GROSS SALES", "AH SPENT", "NET PROFIT", "AH CUT PAID" }
    local LEDGER_KPI_TIPS = {
        AUCTIONS = {
            { "Gross AH Sales", "Total gold received from sold auctions before subtracting what you bought." },
            { "Total AH Spent", "Total gold spent buying items on the Auction House in this window." },
            { "Net Cashflow Profit", "Gross Sales minus AH Spent (and 5% AH cut). Negative just means you stocked up on inventory!" },
            { "5% Auction House Cut", "Total brokerage fees kept by the Auction House on your completed sales." },
        },
        TRADES = {
            { "Items Traded", "Total distinct items bought or sold, and how many were two-way flips (both bought AND sold)." },
            { "Two-Way Flip Net", "Realized profit on items you both bought AND resold on the AH (already net of 5% cut)." },
            { "Average Flip Margin", "Average percentage profit per unit across all your two-way flips." },
            { "Top Flip Item", "Your single most profitable flipped item in this time window." },
        },
        MOBS = {
            { "Mobs Tracked (Calibrated)", "Total distinct monsters logged. 'cal' = mobs with 10+ kills (reliable gold/kill average)." },
            { "Total Mob Kills", "Total looted kills recorded across all tracked monsters." },
            { "Best Mob / Kill", "Highest average coin + AH loot value per kill among your filtered mobs." },
            { "Average EV / Kill", "Expected Value (EV) = weighted average coin + AH loot value across all tracked kills." },
        },
        FARM = {
            { "Farm Session Status", "Shows whether a timed /am farm session is currently recording." },
            { "Gold Per Hour", "Estimated total coin + loot + ore/herb value earned per hour." },
            { "Gathering Nodes Tracked", "Distinct ore veins & herb types logged and total gathers." },
            { "Best Node / Vein", "Highest average AH gold value earned per single vein or herb gather." },
        },
    }
    for i = 1, 4 do
        local c = CreateFrame("Frame", nil, kpiStrip, "BackdropTemplate")
        c:EnableMouse(true)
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
        local cardIdx = i
        UI.AttachTooltip(c, function()
            local tipSet = LEDGER_KPI_TIPS[ledgerView] or LEDGER_KPI_TIPS.AUCTIONS
            local pair = tipSet[cardIdx]
            if pair then
                GameTooltip:AddLine(pair[1], 0.22, 0.74, 0.97)
                GameTooltip:AddLine(pair[2], 0.85, 0.90, 0.95, true)
            end
        end, "ANCHOR_BOTTOMRIGHT")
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
    p._tradeRows = {}

    p:SetScript("OnSizeChanged", function(self)
        local h = self:GetHeight()
        if h and h > 300 and self._chart then
            local ch = math.max(155, math.min(230, math.floor(h * 0.34)))
            self._chart:SetHeight(ch)
        end
    end)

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
        if AM.Ledger.QueryOwnedOrders then AM.Ledger.QueryOwnedOrders() end
        UI.Refresh()
    end)
    snapBtn:SetPoint("RIGHT", -6, 0)
    UI.AttachTooltip(snapBtn, {
        title = "Snapshot Bags & Active Orders",
        lines = { "Updates this character's bag/gold count and refreshes active AH order values." },
    })

    p._hBtns = {}
    local ahs = { { "ALL", 0 }, { "30D", 30 }, { "7D", 7 } }
    local prevH = snapBtn
    for _, h in ipairs(ahs) do
        local hb = makeButton(bar, h[1], 36, 22, function()
            assetsHorizon = h[2]
            UI.Refresh()
        end)
        hb:SetPoint("RIGHT", prevH, "LEFT", -4, 0)
        UI.AttachTooltip(hb, {
            title = "Net Worth Chart Window: " .. h[1],
            lines = { "Controls how many days of daily net-worth history are drawn on the graph." },
        })
        p._hBtns[h[2]] = hb
        prevH = hb
    end

    local searchBox = CreateFrame("EditBox", nil, bar, "BackdropTemplate")
    searchBox:SetSize(136, 22)
    searchBox:SetPoint("RIGHT", prevH, "LEFT", -6, 0)
    searchBox:SetAutoFocus(false)
    searchBox:SetFont(STANDARD_TEXT_FONT, 10, "")
    searchBox:SetTextInsets(6, 6, 0, 0)
    searchBox:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    styleBox(searchBox, COLORS.panel, COLORS.border)
    local sph = searchBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sph:SetPoint("LEFT", 6, 0)
    sph:SetFont(STANDARD_TEXT_FONT, 9, "")
    sph:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 0.7)
    sph:SetText("Search item or alt...")
    searchBox:SetScript("OnTextChanged", function(self)
        local txt = self:GetText() or ""
        sph:SetShown(txt == "")
        assetsSearch = txt:lower():match("^%s*(.-)%s*$") or ""
        UI.RequestRefresh()
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    searchBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)
    UI.AttachTooltip(searchBox, {
        title = "Search Across All Alts",
        lines = { "Filter your empire inventory by item name (e.g. 'iron') or character name (e.g. 'vaehl'). Press Esc to clear." },
    })
    p._searchBox = searchBox

    -- 5 Net-Worth & DE Snipe Profit KPI cards
    local kpiStrip = CreateFrame("Frame", nil, p)
    kpiStrip:SetHeight(50)
    kpiStrip:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -6)
    kpiStrip:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -6)
    p._kpis = {}
    local aTitles = { "TOTAL NET WORTH", "WALLET GOLD (ALL)", "BAG & BANK ASSETS", "ACTIVE AH ORDERS", "DE SNIPE PROFIT" }
    local assetCardTips = {
        { "Account Empire Net Worth", "Wallet Gold + Bag & Bank Items + Active AH Listings across all your snapshotted characters." },
        { "Wallet Gold (All Chars)", "Liquid coin sitting directly in your characters' pockets." },
        { "Bag & Bank Inventory Value", "Estimated AH value of tradeable items stored in your bags and banks." },
        { "Active Auction Orders", "Total buyout value of auctions you currently have listed on the AH." },
    }
    for i = 1, 5 do
        local c = CreateFrame("Frame", nil, kpiStrip, "BackdropTemplate")
        c:EnableMouse(true)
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
        if assetCardTips[i] then
            UI.AttachTooltip(c, { title = assetCardTips[i][1], lines = { assetCardTips[i][2] } }, "ANCHOR_BOTTOMRIGHT")
        end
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
    p._scroll = sf
    p._content = content
    p._rows = {}

    p:SetScript("OnSizeChanged", function(self)
        local h = self:GetHeight()
        if h and h > 300 and self._chart then
            local ch = math.max(125, math.min(190, math.floor(h * 0.28)))
            self._chart:SetHeight(ch)
        end
    end)

    return p
end


local function onLedgerRowDelClick(self)
    if self._delMobID and AM.MobLoot and AM.MobLoot.DeleteMob then
        AM.MobLoot.DeleteMob(self._delMobID)
    elseif self._delNodeID and AM.MobLoot and AM.MobLoot.DeleteNode then
        AM.MobLoot.DeleteNode(self._delNodeID)
    elseif self._delSessionIdx and AM.MobLoot and AM.MobLoot.DeleteFarmSession then
        AM.MobLoot.DeleteFarmSession(self._delSessionIdx)
    end
end

local function ensureLedgerRow(p, i, rowW)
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
        r._del = makeButton(r, "×", 18, 18, onLedgerRowDelClick)
        r._del:SetPoint("RIGHT", -4, 0)
        r._del._label:SetFont(STANDARD_TEXT_FONT, 9, "")
        r._del:Hide()
        p._rows[i] = r
    end
    return r
end

local function onTradeRowEnter(self)
    local it = self._tradeData
    if not it then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if it.itemID and GameTooltip.SetItemByID then
        GameTooltip:SetItemByID(it.itemID)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Your Personal Trade Record:", 0.22, 0.74, 0.97)
    else
        GameTooltip:AddLine(it.name or "Item", 0.22, 0.74, 0.97)
    end
    if it.avgBuy and (it.buyQty or 0) > 0 then
        GameTooltip:AddDoubleLine("Your Avg Buy:", AM.Core.FormatGold(it.avgBuy) .. " (x" .. it.buyQty .. ")", 0.75, 0.82, 0.90, 0.96, 0.36, 0.36)
    else
        GameTooltip:AddDoubleLine("Source:", "Farmed / Looted (0 bought on AH)", 0.75, 0.82, 0.90, 0.65, 0.72, 0.80)
    end
    if it.avgSellNet and (it.sellQty or 0) > 0 then
        GameTooltip:AddDoubleLine("Your Avg Sell (net 5%):", AM.Core.FormatGold(it.avgSellNet) .. " (x" .. it.sellQty .. ")", 0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
    end
    if it.openQty and it.openQty > 0 then
        GameTooltip:AddDoubleLine("Still Holding [hold]:", tostring(it.openQty) .. " unsold units", 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Profit shown is only for units already resold — held stock isn't counted as a loss.", 0.55, 0.65, 0.75, true)
    end
    GameTooltip:AddLine("Click row to jump to this item's Market chart.", 0.52, 0.62, 0.72)
    GameTooltip:Show()
end

local function onTradeRowClick(self)
    local it = self._tradeData
    if it and it.itemID then
        state.selectedKey = it.itemID
        state.activeTab = "MARKET"
        UI.Refresh()
    end
end

local function onDECardEnter(self)
    local deSum = self._deSum
    if not deSum then return end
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
        if not pos then
            GameTooltip:AddLine("Note: Negative usually means bad RNG on a small sample OR mats priced low right now.", 0.58, 0.68, 0.78, true)
        end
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
end

local function refreshLedger(p)
    local isTrd  = (ledgerView == "TRADES")
    local isMobs = (ledgerView == "MOBS")
    local isFarm = (ledgerView == "FARM")
    local isAuc  = (not isTrd) and (not isMobs) and (not isFarm)
    p._aucBtn:SetActive(isAuc)
    if p._trdBtn then p._trdBtn:SetActive(isTrd) end
    p._mobBtn:SetActive(isMobs)
    p._farmBtn:SetActive(isFarm)
    local showTimeFilter = isAuc or isTrd
    p._charBtn:SetShown(showTimeFilter)
    for _, b in pairs(p._hBtns) do b:SetShown(showTimeFilter) end
    if p._trdSortBtn then p._trdSortBtn:SetShown(isTrd) end
    p._mobFilterBtn:SetShown(isMobs)
    if p._mobPruneBtn then p._mobPruneBtn:SetShown(isMobs) end
    p._sessBtn:SetShown(isFarm)

    local rowW = math.max(660, (p._scroll:GetWidth() or 760) - 6)
    p._content:SetWidth(rowW)

    if p._tradeRows then
        for _, r in ipairs(p._tradeRows) do r:Hide() end
    end

    if isTrd then
        for _, r in ipairs(p._rows) do r:Hide() end
        p._subLbl:SetText("Buy vs. Sell Avg (net 5%)")
        p._charBtn._label:SetText(ledgerCharFilter == "ALL" and "ALL CHARS" or ledgerCharFilter)
        for d, b in pairs(p._hBtns) do b:SetActive(d == ledgerHorizon) end
        if p._trdSortBtn then
            p._trdSortBtn._label:SetText(ledgerTradeSort)
            p._trdSortBtn:SetActive(true)
        end
        p._chart:Hide()
        p._scroll:ClearAllPoints()
        p._scroll:SetPoint("TOPLEFT", p._kpiStrip, "BOTTOMLEFT", 0, -8)
        p._scroll:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)

        local td = (AM.Ledger and AM.Ledger.GetAllPersonalTrades)
            and AM.Ledger.GetAllPersonalTrades(ledgerHorizon, ledgerCharFilter, ledgerTradeSort)
            or { items = {}, uniqueCount = 0, twoWayCount = 0, totalRealizedFlip = 0 }

        p._kpis[1]._title:SetText("ITEMS TRADED")
        p._kpis[1]._val:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        p._kpis[1]._val:SetText(string.format("%d  |cff64748b(%d flipped)|r", td.uniqueCount or 0, td.twoWayCount or 0))

        p._kpis[2]._title:SetText("TWO-WAY FLIP NET")
        local fp = td.totalRealizedFlip or 0
        local fc = (fp >= 0) and COLORS.emerald or COLORS.crimson
        p._kpis[2]._val:SetTextColor(fc[1], fc[2], fc[3], 1)
        p._kpis[2]._val:SetText((fp >= 0 and "+" or "") .. AM.Core.FormatGold(fp, true))

        p._kpis[3]._title:SetText("AVG FLIP MARGIN")
        if td.avgFlipMarginPct ~= nil then
            local mc = (td.avgFlipMarginPct >= 0) and COLORS.cyan or COLORS.crimson
            p._kpis[3]._val:SetTextColor(mc[1], mc[2], mc[3], 1)
            p._kpis[3]._val:SetText(string.format("%+.1f%%", td.avgFlipMarginPct))
        else
            p._kpis[3]._val:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            p._kpis[3]._val:SetText("--")
        end

        p._kpis[4]._title:SetText("TOP FLIP ITEM")
        if td.bestItem and td.bestItem.estFlipProfit then
            p._kpis[4]._val:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            local bName = td.bestItem.name or "?"
            if #bName > 16 then bName = bName:sub(1, 13) .. "..." end
            local bs = td.bestItem.estFlipProfit >= 0 and "+" or ""
            p._kpis[4]._val:SetText(bName .. " " .. bs .. AM.Core.FormatGold(td.bestItem.estFlipProfit, true))
        else
            p._kpis[4]._val:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            p._kpis[4]._val:SetText("--")
        end

        local items = td.items or {}
        local shown = math.min(#items, 120)
        local buyX = math.max(220, math.floor(rowW * 0.34))
        local sellX = math.max(380, math.floor(rowW * 0.56))
        for i = 1, shown do
            local it = items[i]
            local r = p._tradeRows[i]
            if not r then
                r = CreateFrame("Button", nil, p._content, "BackdropTemplate")
                r:SetSize(rowW, 30)
                r._ico = r:CreateTexture(nil, "ARTWORK")
                r._ico:SetSize(20, 20)
                r._ico:SetPoint("LEFT", 6, 0)
                r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
                r._name:SetJustifyH("LEFT")
                r._name:SetWordWrap(false)
                r._name:SetHeight(14)
                r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._buy = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._buy:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._sell = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._sell:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._spread = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._spread:SetPoint("RIGHT", -92, 0)
                r._spread:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
                r._net = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._net:SetPoint("RIGHT", -8, 0)
                r._net:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
                r:EnableMouse(true)
                r:SetScript("OnEnter", onTradeRowEnter)
                r:SetScript("OnLeave", UI.HideTooltip)
                r:SetScript("OnClick", onTradeRowClick)
                p._tradeRows[i] = r
            end
            r._tradeData = it

            r:SetSize(rowW, 30)
            local borderCol = it.isTwoWay and ((it.unitSpread or 0) >= 0 and COLORS.emerald or COLORS.crimson)
                or (it.isSmeltFlip and ((it.unitSpread or 0) >= 0 and COLORS.amber or COLORS.crimson) or COLORS.border)
            styleBox(r, COLORS.bg, borderCol)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 32)
            r._name:ClearAllPoints()
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetWidth(math.max(120, buyX - 42))
            r._buy:ClearAllPoints()
            r._buy:SetPoint("LEFT", r, "LEFT", buyX, 0)
            r._sell:ClearAllPoints()
            r._sell:SetPoint("LEFT", r, "LEFT", sellX, 0)

            r._ico:SetTexture(it.icon or 134400)
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            local holdTag = (it.openQty and it.openQty > 0) and string.format(" |cff38bdf8[hold %d]|r", it.openQty) or ""
            r._name:SetText((it.name or "?") .. holdTag)

            if it.buyQty > 0 and it.avgBuy then
                r._buy:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
                r._buy:SetText(string.format("Buy %s |cff64748b(x%d)|r", AM.Core.FormatGold(it.avgBuy, true), it.buyQty))
            elseif it.isSmeltFlip and it.smeltUnitCost then
                r._buy:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                r._buy:SetText(string.format("Smelt %s |cff64748b(%s)|r", AM.Core.FormatGold(it.smeltUnitCost, true), it.smeltLabel or "Ore"))
            else
                r._buy:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                r._buy:SetText("Farmed / 0 bought")
            end

            if it.sellQty > 0 and it.avgSellNet then
                r._sell:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
                r._sell:SetText(string.format("Sell %s |cff64748b(x%d)|r", AM.Core.FormatGold(it.avgSellNet, true), it.sellQty))
            else
                r._sell:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                r._sell:SetText("Holding / 0 sold")
            end

            if it.isTwoWay and it.unitSpread ~= nil then
                local sc = (it.unitSpread >= 0) and COLORS.emerald or COLORS.crimson
                local sg = (it.unitSpread >= 0) and "+" or ""
                r._spread:SetTextColor(sc[1], sc[2], sc[3], 1)
                r._spread:SetText(string.format("%s%s (%+.0f%%)", sg, AM.Core.FormatGold(it.unitSpread, true), it.spreadPct or 0))

                local nVal = it.estFlipProfit or 0
                local nc = (nVal >= 0) and COLORS.emerald or COLORS.crimson
                r._net:SetTextColor(nc[1], nc[2], nc[3], 1)
                r._net:SetText((nVal >= 0 and "+" or "") .. AM.Core.FormatGold(nVal, true))
            elseif it.isSmeltFlip and it.unitSpread ~= nil then
                local sc = (it.unitSpread >= 0) and COLORS.amber or COLORS.crimson
                local sg = (it.unitSpread >= 0) and "+" or ""
                r._spread:SetTextColor(sc[1], sc[2], sc[3], 1)
                r._spread:SetText(string.format("SMELT %s%s (%+.0f%%)", sg, AM.Core.FormatGold(it.unitSpread, true), it.spreadPct or 0))

                local nVal = it.estSmeltProfit or 0
                local nc = (nVal >= 0) and COLORS.emerald or COLORS.crimson
                r._net:SetTextColor(nc[1], nc[2], nc[3], 1)
                r._net:SetText((nVal >= 0 and "+" or "") .. AM.Core.FormatGold(nVal, true))
            elseif it.sellQty > 0 then
                r._spread:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
                r._spread:SetText("FARMED")
                r._net:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
                r._net:SetText("+" .. AM.Core.FormatGold(it.sellNetTotal, true))
            else
                r._spread:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
                r._spread:SetText("STOCKED")
                r._net:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
                r._net:SetText("-" .. AM.Core.FormatGold(it.buyTotal, true))
            end

            r:Show()
        end
        p._content:SetHeight(math.max(1, shown * 32))
        return
    end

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
                    delNodeID = nd.objID,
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
            local r = ensureLedgerRow(p, i, rowW)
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
            r._amt:ClearAllPoints()
            if ln.delSession then
                r._amt:SetPoint("RIGHT", -28, 0)
                r._del._delMobID = nil
                r._del._delNodeID = nil
                r._del._delSessionIdx = ln.delSession
                r._del:Show()
            elseif ln.delNodeID then
                r._amt:SetPoint("RIGHT", -28, 0)
                r._del._delMobID = nil
                r._del._delNodeID = ln.delNodeID
                r._del._delSessionIdx = nil
                r._del:Show()
            else
                r._amt:SetPoint("RIGHT", -8, 0)
                r._del:Hide()
            end
            r._mobData = nil
            r:SetScript("OnEnter", nil)
            r:SetScript("OnLeave", nil)
            r:Show()
        end
        p._content:SetHeight(math.max(1, shown * 26))
        return
    end

    if isMobs then
        local hideUncal = (AM.settings and AM.settings.hideUncalibratedMobs) and true or false
        ledgerMobMinKills = hideUncal and 10 or 1
        p._subLbl:SetText("Best mobs by coin + AH loot/kill")
        p._mobFilterBtn._label:SetText(hideUncal and "10+ ONLY" or "ALL MOBS")
        p._mobFilterBtn:SetActive(hideUncal)
        if p._mobPruneBtn then
            local uncalN = (AM.MobLoot and AM.MobLoot.CountUncalibratedMobs) and AM.MobLoot.CountUncalibratedMobs(10) or 0
            local armed = (ledgerMobPruneArmedUntil > 0 and time() <= ledgerMobPruneArmedUntil and uncalN > 0)
            if armed then
                p._mobPruneBtn._label:SetText("CONFIRM (" .. uncalN .. ")")
                p._mobPruneBtn:SetActive(true)
                p._mobPruneBtn:SetBackdropBorderColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
                p._mobPruneBtn._label:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            else
                p._mobPruneBtn._label:SetText(uncalN > 0 and ("PRUNE <10 (" .. uncalN .. ")") or "PRUNE <10")
                p._mobPruneBtn:SetActive(false)
            end
        end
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
            local r = ensureLedgerRow(p, i, rowW)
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
            r._amt:ClearAllPoints()
            r._amt:SetPoint("RIGHT", -28, 0)
            r._del._delMobID = m.npcID
            r._del._delNodeID = nil
            r._del._delSessionIdx = nil
            r._del:Show()
            r:EnableMouse(true)
            r._mobData = m
            r._isMostWanted = isMostWanted
            r:SetScript("OnEnter", function(self)
                local md = self._mobData
                if not md then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine((self._isMostWanted and "[MOST WANTED] " or "") .. tostring(md.name), self._isMostWanted and 1.00 or 0.22, self._isMostWanted and 0.84 or 0.74, self._isMostWanted and 0.00 or 0.97)
                if md.zone and md.zone ~= "" then
                    GameTooltip:AddDoubleLine("Zone:", md.zone, 0.75, 0.82, 0.90, 0.89, 0.92, 0.96)
                end
                GameTooltip:AddDoubleLine("Expected Value / Kill:", "~" .. AM.Core.FormatGold(md.evPerKill, true) .. " (coin + AH loot)", 0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
                GameTooltip:AddDoubleLine("Kills Logged (n):", string.format("%d %s", md.kills or 0, md.calibrated and "(calibrated)" or "(needs 10+ to calibrate)"),
                    0.75, 0.82, 0.90, md.calibrated and 0.20 or 0.96, md.calibrated and 0.83 or 0.62, md.calibrated and 0.60 or 0.04)
                if md.topDrops and #md.topDrops > 0 then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Top Valuable Drops:", 0.58, 0.64, 0.72)
                    for di = 1, math.min(4, #md.topDrops) do
                        local td = md.topDrops[di]
                        GameTooltip:AddDoubleLine("  " .. tostring(td.name), string.format("%.0f%% drop rate", td.ratePct or 0), 0.85, 0.90, 0.95, 0.68, 0.76, 0.86)
                    end
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", UI.HideTooltip)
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
        local r = ensureLedgerRow(p, i, rowW)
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
        r._amt:ClearAllPoints()
        r._amt:SetPoint("RIGHT", -8, 0)
        if r._del then r._del:Hide() end
        r._mobData = nil
        r:SetScript("OnEnter", nil)
        r:SetScript("OnLeave", nil)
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
            k5._deSum = deSum
            if not k5._deHoverBound then
                k5._deHoverBound = true
                k5:EnableMouse(true)
                k5:SetScript("OnEnter", onDECardEnter)
                k5:SetScript("OnLeave", UI.HideTooltip)
            end
        end
    end
    if p._hBtns then
        for d, b in pairs(p._hBtns) do b:SetActive(d == assetsHorizon) end
    end
    if p._chart then
        local hist = nw.history or {}
        local filtered = hist
        if assetsHorizon and assetsHorizon > 0 and #hist > 0 then
            local cutoff = (math.floor(time() / 86400) - (assetsHorizon - 1)) * 86400
            filtered = {}
            for _, pt in ipairs(hist) do
                if pt and (pt.t or 0) >= cutoff then
                    table.insert(filtered, pt)
                end
            end
            if #filtered == 0 then filtered = { hist[#hist] } end
        end
        local hLbl = (assetsHorizon == 7 and "7D") or (assetsHorizon == 30 and "30D") or "ALL"
        p._chart:SetNetWorth(filtered, hLbl)
    end

    local rowW = math.max(660, (p._scroll and p._scroll:GetWidth() or 780) - 6)
    p._content:SetWidth(rowW)
    local whoX = math.max(260, math.floor(rowW * 0.36))

    local displayList = list
    if assetsSearch and assetsSearch ~= "" then
        displayList = {}
        for _, a in ipairs(list) do
            local nm = (a.name or ""):lower()
            local wh = (a.breakdown or ""):lower()
            if nm:find(assetsSearch, 1, true) or wh:find(assetsSearch, 1, true) then
                table.insert(displayList, a)
            end
        end
    end

    for _, r in ipairs(p._rows) do r:Hide() end
    local shown = math.min(#displayList, 120)
    for i = 1, shown do
        local a = displayList[i]
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetSize(rowW, 30)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(20, 20)
            r._ico:SetPoint("LEFT", 6, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._who = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._who:SetPoint("LEFT", r, "LEFT", whoX, 0)
            r._who:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._who:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._val = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._val:SetPoint("RIGHT", -60, 0)
            r._val:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._val:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            r._badge = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._badge:SetPoint("RIGHT", -8, 0)
            r._badge:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
            r:EnableMouse(true)
            r:SetScript("OnEnter", function(self)
                local ad = self._assetData
                local anData = self._assetAnalysis
                if not ad then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if ad.id and GameTooltip.SetItemByID then
                    GameTooltip:SetItemByID(ad.id)
                    GameTooltip:AddLine(" ")
                else
                    GameTooltip:AddLine(tostring(ad.name), 0.22, 0.74, 0.97)
                end
                GameTooltip:AddDoubleLine("Stored Across:", tostring(ad.breakdown or ""), 0.75, 0.82, 0.90, 0.89, 0.92, 0.96)
                if ad.totalValue and ad.totalValue > 0 then
                    GameTooltip:AddDoubleLine("Est. Stack Value:", AM.Core.FormatGold(ad.totalValue), 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
                end
                if anData and anData.verdictCode then
                    local code = anData.verdictCode
                    local desc = (code == "HOLD") and "Current AH price is below normal — hold onto your stash until prices rebound."
                        or ((code == "CAL") and "Calibrating — needs a few more AH scans to know this item's normal price."
                        or ((code == "SELL" or code == "SELL NOW") and "Price is above normal right now — great time to sell!"
                        or "Fair market price right now."))
                    GameTooltip:AddDoubleLine("Market Signal:", tostring(code), 0.75, 0.82, 0.90, anData.color[1], anData.color[2], anData.color[3])
                    GameTooltip:AddLine(desc, 0.72, 0.80, 0.88, true)
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", UI.HideTooltip)
            p._rows[i] = r
        end
        local an = AM.Stats.Analyze(AM.Core.GetHistory(a.id), AM.settings.horizonDays or 14, AM.settings.minSamples or 5)
        r._assetData = a
        r._assetAnalysis = an
        r:SetSize(rowW, 30)
        r._who:ClearAllPoints()
        r._who:SetPoint("LEFT", r, "LEFT", whoX, 0)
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


UI.RegisterTab("LEDGER", buildLedgerTab, refreshLedger)
UI.RegisterTab("ASSETS", buildAssetsTab, refreshAssets)
