local _, AM = ...

local UI = AM.UI
local COLORS = UI.COLORS
local styleBox = UI.StyleBox
local makeButton = UI.MakeButton
local state = UI.State

local ledgerHorizon = 14        -- 1=24H, 7=7D, 14=14D, 30=30D, 0=ALL
local ledgerCharFilter = "ALL"
local ledgerView = "AUCTIONS"   -- AUCTIONS | TRADES | BOOMERANGS | MOBS | FARM
local ledgerMobMinKills = 1     -- 1 or 10 (synced with AM.settings.hideUncalibratedMobs)
local ledgerMobPruneArmedUntil = 0
local ledgerTradeSort = "PROFIT" -- PROFIT | SPREAD | VOL
local ledgerBoomSort = "COST"    -- COST | COUNT | RECENT
local assetsHorizon = 30        -- 7=7D, 30=30D, 0=ALL
local assetsSearch = ""

local CLASS_COLORS = {
    WARRIOR = { 0xc7/255, 0x9c/255, 0x6e/255 }, PALADIN = { 0xf5/255, 0x8c/255, 0xba/255 },
    HUNTER = { 0xab/255, 0xd4/255, 0x73/255 }, ROGUE = { 1, 0xf5/255, 0x69/255 },
    PRIEST = { 1, 1, 1 }, SHAMAN = { 0, 0x70/255, 0xde/255 },
    MAGE = { 0x40/255, 0xc7/255, 0xeb/255 }, WARLOCK = { 0x87/255, 0x87/255, 0xed/255 },
    DRUID = { 1, 0x7d/255, 0x0a/255 }, DEATHKNIGHT = { 0xc4/255, 0x1f/255, 0x3b/255 },
    MONK = { 0, 1, 0x96/255 }, DEMONHUNTER = { 0xa3/255, 0x30/255, 0xc9/255 },
    EVOKER = { 0x33/255, 0x93/255, 0x7f/255 },
}

local function characterColor(classFile)
    local fallback = CLASS_COLORS[classFile]
    if not fallback then return 0.55, 0.55, 0.55 end
    local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if c and c.r and c.g and c.b then return c.r, c.g, c.b end
    return fallback[1], fallback[2], fallback[3]
end

local function makePiePalette()
    local palette = {}
    for hue = 0, 11 do
        local h = hue / 2
        local sector, fraction = math.floor(h), h - math.floor(h)
        for _, saturation in ipairs({ 0.65, 0.95 }) do
            for _, value in ipairs({ 0.80, 1 }) do
                local p = value * (1 - saturation)
                local q = value * (1 - saturation * fraction)
                local t = value * (1 - saturation * (1 - fraction))
                local colors = {
                    { value, t, p }, { q, value, p }, { p, value, t },
                    { p, q, value }, { t, p, value }, { value, p, q },
                }
                table.insert(palette, colors[sector + 1])
            end
        end
    end
    return palette
end

local PIE_PALETTE = makePiePalette()

local function assignPieColors(rows)
    local sorted, used, assignedClass = {}, {}, {}
    for _, row in ipairs(rows) do table.insert(sorted, row) end
    table.sort(sorted, function(a, b) return a.name < b.name end)
    for _, row in ipairs(sorted) do
        local class = CLASS_COLORS[row.classFile] and row.classFile or "UNKNOWN"
        local r, g, b = characterColor(row.classFile)
        local color = { r, g, b }
        local collision = false
        for _, taken in ipairs(used) do
            if math.abs(r - taken[1]) < 0.001 and math.abs(g - taken[2]) < 0.001
                and math.abs(b - taken[3]) < 0.001 then collision = true; break end
        end
        if not assignedClass[class] and not collision then
            row.pieColor, row.pieAdjusted = color, false
            table.insert(used, color)
            assignedClass[class] = true
        else
            row.pieColor, row.pieAdjusted = nil, true
        end
    end
    local available, reuse = {}, 0
    for i = 1, #PIE_PALETTE do available[i] = true end
    for _, row in ipairs(sorted) do
        if not row.pieColor then
            local best, bestDistance = nil, 0
            for i, candidate in ipairs(PIE_PALETTE) do
                if available[i] then
                    local minDistance = math.huge
                    for _, taken in ipairs(used) do
                        local dr, dg, db = candidate[1] - taken[1], candidate[2] - taken[2], candidate[3] - taken[3]
                        minDistance = math.min(minDistance, dr * dr + dg * dg + db * db)
                    end
                    if minDistance > bestDistance then best, bestDistance = i, minDistance end
                end
            end
            if best then
                available[best] = false
                row.pieColor = PIE_PALETTE[best]
                table.insert(used, row.pieColor)
            else
                reuse = reuse + 1
                row.pieColor = PIE_PALETTE[(reuse - 1) % #PIE_PALETTE + 1]
            end
        end
    end
end

local function showPieOutline(pie, show)
    if show and not pie._outline then
        pie._outline = {}
        for i = 1, 96 do
            local line = pie:CreateLine(nil, "OVERLAY")
            local a, b = (i - 1) * 2 * math.pi / 96, i * 2 * math.pi / 96
            line:SetThickness(3)
            line:SetColorTexture(0.65, 0.72, 0.78, 1)
            line:SetStartPoint("CENTER", pie, math.cos(a) * 90, math.sin(a) * 90)
            line:SetEndPoint("CENTER", pie, math.cos(b) * 90, math.sin(b) * 90)
            pie._outline[i] = line
        end
    end
    for _, line in ipairs(pie._outline or {}) do line:SetShown(show) end
end

local function drawAssetPie(pie, rows, key, total)
    local positive = {}
    for _, row in ipairs(rows) do
        if row[key] and row[key] > 0 then table.insert(positive, row) end
    end
    table.sort(positive, function(a, b)
        if a[key] ~= b[key] then return a[key] > b[key] end
        return a.name < b.name
    end)
    local sigParts = { tostring(total or 0), tostring(#positive) }
    for i = 1, #positive do
        local row = positive[i]
        local c = row.pieColor
        sigParts[#sigParts + 1] = string.format("%s:%.0f:%.4f:%.4f:%.4f",
            tostring(row.name), row[key] or 0, c[1], c[2], c[3])
    end
    local sig = table.concat(sigParts, "|")
    if pie._lastSig == sig then
        return positive
    end
    pie._lastSig = sig
    local edges, sum = {}, 0
    for i, row in ipairs(positive) do
        sum = sum + row[key]
        edges[i] = sum / total
    end
    local n, runs = 80, {}
    local tooMany = #positive > 200
    if total > 0 and not tooMany then
        for y = 0, n - 1 do
            local run, start = nil, 0
            for x = 0, n do
                local index
                if x < n then
                    local dx, dy = x + 0.5 - n / 2, y + 0.5 - n / 2
                    if dx * dx + dy * dy <= (n / 2) ^ 2 then
                        local angle = math.atan2(dx, dy) / (2 * math.pi)
                        if angle < 0 then angle = angle + 1 end
                        for i = 1, #edges do
                            if angle < edges[i] or i == #edges then index = i; break end
                        end
                    end
                end
                if index ~= run then
                    if run then table.insert(runs, { x = start, y = y, width = x - start, index = run }) end
                    run, start = index, x
                end
            end
        end
    end
    tooMany = tooMany or #runs > 800
    if tooMany then runs = {} end
    for i, run in ipairs(runs) do
        local texture = pie._pixels[i]
        if not texture then
            texture = pie:CreateTexture(nil, "ARTWORK")
            pie._pixels[i] = texture
        end
        local color = positive[run.index].pieColor
        texture:SetColorTexture(color[1], color[2], color[3], 1)
        texture:SetSize(run.width * 2.25, 2.25)
        texture:ClearAllPoints()
        texture:SetPoint("BOTTOMLEFT", pie, "BOTTOMLEFT", run.x * 2.25, run.y * 2.25)
        texture:Show()
    end
    for i = #runs + 1, #pie._pixels do pie._pixels[i]:Hide() end
    for i, row in ipairs(tooMany and {} or positive) do
        local line = pie._lines[i]
        if not line then
            line = pie:CreateLine(nil, "OVERLAY")
            line:SetThickness(1)
            line:SetColorTexture(0.04, 0.06, 0.09, 1)
            pie._lines[i] = line
        end
        local previous = i == 1 and 0 or edges[i - 1]
        local angle = previous * 2 * math.pi
        line:SetStartPoint("CENTER", pie, 0, 0)
        line:SetEndPoint("CENTER", pie, math.sin(angle) * 90, math.cos(angle) * 90)
        line:SetShown(#positive > 1)
    end
    for i = (tooMany and 1 or #positive + 1), #pie._lines do pie._lines[i]:Hide() end
    showPieOutline(pie, total > 0 and not tooMany)
    if total <= 0 then
        pie._empty:SetText("No positive known value")
    elseif tooMany then
        pie._empty:SetText("Too many slices to draw; see list")
    else
        pie._empty:SetText("")
    end
    return positive
end

local function createAssetPiePanel(parent, title, x)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetSize(310, 420)
    panel:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -42)
    local heading = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    heading:SetPoint("TOP", 0, 0)
    heading:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
    heading:SetText(title)
    local pie = CreateFrame("Frame", nil, panel)
    pie:SetSize(180, 180)
    pie:SetPoint("TOP", 0, -22)
    pie._pixels, pie._lines = {}, {}
    pie._empty = pie:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pie._empty:SetPoint("CENTER")
    pie._empty:SetWidth(170)
    pie._empty:SetFont(STANDARD_TEXT_FONT, 10, "")
    panel._pie = pie
    local total = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    total:SetPoint("TOP", pie, "BOTTOM", 0, -5)
    total:SetFont(STANDARD_TEXT_FONT, 10, "")
    panel._total = total
    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 0, -230)
    scroll:SetPoint("BOTTOMRIGHT", -24, 0)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(280, 1)
    scroll:SetScrollChild(content)
    panel._content, panel._rows = content, {}
    return panel
end

local function updateAssetPiePanel(panel, rows, key, total)
    local positive = drawAssetPie(panel._pie, rows, key, total)
    local ordered, used = {}, {}
    for _, row in ipairs(positive) do table.insert(ordered, row); used[row] = true end
    for _, row in ipairs(rows) do if not used[row] then table.insert(ordered, row) end end
    panel._total:SetText((key == "wallet" and "Known total: " or "Estimated total: ") .. AM.Core.FormatGold(total))
    for i, row in ipairs(ordered) do
        local line = panel._rows[i]
        if not line then
            line = CreateFrame("Frame", nil, panel._content)
            line:SetSize(274, 20)
            line:SetPoint("TOPLEFT", 4, -(i - 1) * 20)
            line._name = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            line._name:SetPoint("LEFT")
            line._name:SetWidth(115)
            line._name:SetJustifyH("LEFT")
            line._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            line._value = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            line._value:SetPoint("RIGHT")
            line._value:SetWidth(155)
            line._value:SetJustifyH("RIGHT")
            line._value:SetFont(STANDARD_TEXT_FONT, 10, "")
            panel._rows[i] = line
        end
        local value = row[key]
        local amount = value ~= nil and AM.Core.FormatGold(value) or "No snapshot"
        local share = value ~= nil and total > 0 and string.format(" (%.1f%%)", value / total * 100) or ""
        local mark = key == "assets" and row.uncertain > 0 and " *" or ""
        local class = CLASS_COLORS[row.classFile] and "" or " ?"
        line._name:SetText(row.name .. class .. (row.pieAdjusted and " ~" or ""))
        line._value:SetText(amount .. share .. mark)
        line._name:SetTextColor(row.pieColor[1], row.pieColor[2], row.pieColor[3])
        line:Show()
    end
    for i = #ordered + 1, #panel._rows do panel._rows[i]:Hide() end
    panel._content:SetHeight(math.max(1, #ordered * 20))
end

local function createWealthPanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetPoint("TOPLEFT", 14, -42)
    panel:SetPoint("BOTTOMRIGHT", -14, 42)
    local heading = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    heading:SetPoint("TOPLEFT", 0, 0)
    heading:SetFont(STANDARD_TEXT_FONT, 10, "")
    heading:SetText("|cff38bdf8WALLET|r + |cfff59e0bBAG/BANK|r (stacked)       |cffb36bdbAH SAVED|r (separate; live unknown)")
    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 0, -24)
    scroll:SetPoint("BOTTOMRIGHT", -24, 0)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(620, 1)
    scroll:SetScrollChild(content)
    panel._content, panel._rows = content, {}
    panel:Hide()
    return panel
end

local function updateWealthPanel(panel, rows)
    local maxValue = 0
    for _, row in ipairs(rows) do
        maxValue = math.max(maxValue, (row.wallet or 0) + (row.assets or 0), row.orders or 0)
    end
    for i, row in ipairs(rows) do
        local line = panel._rows[i]
        if not line then
            line = CreateFrame("Frame", nil, panel._content)
            line:SetSize(620, 60)
            line:SetPoint("TOPLEFT", 0, -(i - 1) * 62)
            line._name = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            line._name:SetPoint("TOPLEFT", 4, -4)
            line._name:SetWidth(115)
            line._name:SetJustifyH("LEFT")
            line._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            line._wallet = line:CreateTexture(nil, "ARTWORK")
            line._wallet:SetColorTexture(0.22, 0.74, 0.97, 1)
            line._assets = line:CreateTexture(nil, "ARTWORK")
            line._assets:SetColorTexture(0.96, 0.62, 0.04, 1)
            line._orders = line:CreateTexture(nil, "ARTWORK")
            line._orders:SetColorTexture(0.70, 0.42, 0.86, 1)
            line._values = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            line._values:SetPoint("TOPLEFT", 126, -33)
            line._values:SetWidth(480)
            line._values:SetJustifyH("LEFT")
            line._values:SetFont(STANDARD_TEXT_FONT, 10, "")
            line:EnableMouse(true)
            UI.AttachTooltip(line, function(self)
                local data = self._wealthData
                if not data then return end
                GameTooltip:AddLine(data.name, 0.22, 0.74, 0.97)
                GameTooltip:AddLine("Wallet: " .. (data.wallet ~= nil and AM.Core.FormatGold(data.wallet) or "unknown"))
                GameTooltip:AddLine("Bags/bank: " .. (data.assets ~= nil and AM.Core.FormatGold(data.assets) or "unknown")
                    .. (data.uncertain > 0 and " (item values incomplete)" or ""))
                GameTooltip:AddLine("AH saved: " .. (data.orders ~= nil and AM.Core.FormatGold(data.orders) or "unknown")
                    .. " (live status unknown)", 0.85, 0.90, 0.95, true)
                if data.ordersOldest then
                    GameTooltip:AddLine("Oldest included AH record: " .. date("%Y-%m-%d %H:%M", data.ordersOldest))
                end
                if data.ordersSkipped and data.ordersSkipped > 0 then
                    GameTooltip:AddLine("Some saved auction records lack reliable attribution or price and were omitted.", 1, 0.7, 0.3, true)
                end
                if data.ordersUncertain then
                    GameTooltip:AddLine("Some saved auctions have no market price; their saved listing value was used.", 1, 0.7, 0.3, true)
                end
                GameTooltip:AddLine("Saved listing values may reflect a bid or buyout.", 0.85, 0.90, 0.95, true)
                GameTooltip:AddLine("AH snapshots may overlap bag/bank snapshots; they are not added.", 0.85, 0.90, 0.95, true)
            end, "ANCHOR_RIGHT")
            panel._rows[i] = line
        end
        line._wealthData = row
        local class = CLASS_COLORS[row.classFile] and "" or " ?"
        line._name:SetText(row.name .. class .. (row.pieAdjusted and " ~" or ""))
        line._name:SetTextColor(row.pieColor[1], row.pieColor[2], row.pieColor[3])
        local scale = maxValue > 0 and 460 / maxValue or 0
        local walletWidth = (row.wallet or 0) * scale
        local assetWidth = (row.assets or 0) * scale
        local orderWidth = (row.orders or 0) * scale
        local function setBar(texture, x, y, width, height)
            if width > 0 then
                texture:ClearAllPoints()
                texture:SetPoint("TOPLEFT", line, "TOPLEFT", x, y)
                texture:SetSize(width, height)
                texture:Show()
            else
                texture:Hide()
            end
        end
        setBar(line._wallet, 126, -3, walletWidth, 10)
        setBar(line._assets, 126 + walletWidth, -3, assetWidth, 10)
        setBar(line._orders, 126, -19, orderWidth, 8)
        local wallet = row.wallet ~= nil and AM.Core.FormatGold(row.wallet) or "?"
        local assets = row.assets ~= nil and AM.Core.FormatGold(row.assets) or "?"
        local orders = row.orders ~= nil and AM.Core.FormatGold(row.orders) or "?"
        local orderMark = (row.ordersSkipped or row.ordersUncertain) and "*" or ""
        line._values:SetText("W " .. wallet .. "   B " .. assets .. (row.uncertain > 0 and "*" or "")
            .. "   AH saved " .. orders .. orderMark .. " (live ?)")
        line:Show()
    end
    for i = #rows + 1, #panel._rows do panel._rows[i]:Hide() end
    panel._content:SetHeight(math.max(1, #rows * 62))
end

local function createLiquidityPanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetPoint("TOPLEFT", 14, -42)
    panel:SetPoint("BOTTOMRIGHT", -14, 42)

    local pieHeading = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    pieHeading:SetPoint("TOPLEFT", 0, 0)
    pieHeading:SetWidth(248)
    pieHeading:SetJustifyH("CENTER")
    pieHeading:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    pieHeading:SetText("EMPIRE LIQUIDITY MIX")

    local pie = CreateFrame("Frame", nil, panel)
    pie:SetSize(180, 180)
    pie:SetPoint("TOPLEFT", 34, -20)
    pie._pixels, pie._lines = {}, {}
    pie._empty = pie:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pie._empty:SetPoint("CENTER")
    pie._empty:SetWidth(170)
    pie._empty:SetFont(STANDARD_TEXT_FONT, 10, "")
    panel._pie = pie

    local headline = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    headline:SetPoint("TOPLEFT", 4, -208)
    headline:SetWidth(240)
    headline:SetJustifyH("CENTER")
    headline:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    panel._headline = headline

    local barFrame = CreateFrame("Frame", nil, panel)
    barFrame:SetSize(240, 12)
    barFrame:SetPoint("TOPLEFT", 4, -228)
    local barBg = barFrame:CreateTexture(nil, "BACKGROUND")
    barBg:SetAllPoints(barFrame)
    barBg:SetColorTexture(0.08, 0.11, 0.16, 1)
    panel._barWallet = barFrame:CreateTexture(nil, "ARTWORK")
    panel._barWallet:SetColorTexture(0.22, 0.74, 0.97, 1)
    panel._barAssets = barFrame:CreateTexture(nil, "ARTWORK")
    panel._barAssets:SetColorTexture(0.96, 0.62, 0.04, 1)
    panel._barOrders = barFrame:CreateTexture(nil, "ARTWORK")
    panel._barOrders:SetColorTexture(0.70, 0.42, 0.86, 1)
    panel._barFrame = barFrame

    local function makeLegendRow(y, label, r, g, b)
        local l = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        l:SetPoint("TOPLEFT", 4, y)
        l:SetWidth(112)
        l:SetJustifyH("LEFT")
        l:SetFont(STANDARD_TEXT_FONT, 10, "")
        l:SetTextColor(r, g, b, 1)
        l:SetText(label)
        local v = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        v:SetPoint("TOPLEFT", 116, y)
        v:SetWidth(128)
        v:SetJustifyH("RIGHT")
        v:SetFont(STANDARD_TEXT_FONT, 10, "")
        v:SetTextColor(0.88, 0.92, 0.96, 1)
        return v
    end

    panel._legWallet = makeLegendRow(-250, "Liquid (Wallet)", 0.22, 0.74, 0.97)
    panel._legAssets = makeLegendRow(-270, "Bags & Bank", 0.96, 0.62, 0.04)
    panel._legOrders = makeLegendRow(-290, "Active AH Orders", 0.70, 0.42, 0.86)

    local div = panel:CreateTexture(nil, "ARTWORK")
    div:SetSize(240, 1)
    div:SetPoint("TOPLEFT", 4, -310)
    div:SetColorTexture(0.20, 0.28, 0.36, 0.9)

    panel._legNonLiq = makeLegendRow(-318, "Non-Liquid Total", 0.96, 0.76, 0.38)
    panel._legTotal = makeLegendRow(-338, "Empire Total", 0.20, 0.83, 0.60)

    local trendHeading = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    trendHeading:SetPoint("TOPLEFT", 262, 0)
    trendHeading:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    trendHeading:SetText("DAILY LIQUIDITY RATIO TREND")

    local trendChart = AM.Chart.Create(panel)
    trendChart:SetSize(390, 158)
    trendChart:SetPoint("TOPLEFT", 262, -16)
    panel._chart = trendChart

    local altHeading = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    altHeading:SetPoint("TOPLEFT", 262, -184)
    altHeading:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    altHeading:SetText("PER-CHARACTER LIQUID VS NON-LIQUID")

    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 262, -202)
    scroll:SetPoint("BOTTOMRIGHT", -22, 0)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(364, 1)
    scroll:SetScrollChild(content)
    panel._content, panel._rows = content, {}

    panel:Hide()
    return panel
end

local function updateLiquidityPanel(panel, nw, rows, filteredHistory, horizonLabel)
    local walletTotal = math.max(0, (nw and nw.walletTotal) or 0)
    local assetsTotal = math.max(0, (nw and nw.assetsTotal) or 0)
    local ordersTotal = math.max(0, (nw and nw.ordersTotal) or 0)
    local nonLiqTotal = assetsTotal + ordersTotal
    local grand = walletTotal + nonLiqTotal

    local slices = {
        { name = "Liquid (Wallet)", value = walletTotal, pieColor = { 0.22, 0.74, 0.97 } },
        { name = "Bags & Bank", value = assetsTotal, pieColor = { 0.96, 0.62, 0.04 } },
        { name = "Active AH Orders", value = ordersTotal, pieColor = { 0.70, 0.42, 0.86 } },
    }
    drawAssetPie(panel._pie, slices, "value", grand)

    local wPct = grand > 0 and (walletTotal / grand * 100) or 0
    local aPct = grand > 0 and (assetsTotal / grand * 100) or 0
    local oPct = grand > 0 and (ordersTotal / grand * 100) or 0
    local nonLiqPct = grand > 0 and (nonLiqTotal / grand * 100) or 0

    if grand > 0 then
        panel._headline:SetText(string.format("|cff38bdf8LIQUID %.1f%%|r   |cfff59e0bNON-LIQ %.1f%%|r", wPct, nonLiqPct))
    else
        panel._headline:SetText("|cff64748bNo known empire value|r")
    end

    local function setSeg(tex, parentBar, x, width)
        if width and width > 0 then
            tex:ClearAllPoints()
            tex:SetPoint("TOPLEFT", parentBar, "TOPLEFT", x, 0)
            tex:SetSize(width, parentBar:GetHeight() or 12)
            tex:Show()
        else
            tex:Hide()
        end
    end
    local barW = 240
    local bw = grand > 0 and (walletTotal / grand * barW) or 0
    local ba = grand > 0 and (assetsTotal / grand * barW) or 0
    local bo = grand > 0 and (ordersTotal / grand * barW) or 0
    setSeg(panel._barWallet, panel._barFrame, 0, bw)
    setSeg(panel._barAssets, panel._barFrame, bw, ba)
    setSeg(panel._barOrders, panel._barFrame, bw + ba, bo)

    local function fmtLeg(val, pct)
        if grand > 0 then
            return string.format("%s (%.1f%%)", AM.Core.FormatGold(val, true), pct)
        end
        return AM.Core.FormatGold(val, true)
    end
    panel._legWallet:SetText(fmtLeg(walletTotal, wPct))
    panel._legAssets:SetText(fmtLeg(assetsTotal, aPct))
    panel._legOrders:SetText(fmtLeg(ordersTotal, oPct))
    panel._legNonLiq:SetText(fmtLeg(nonLiqTotal, nonLiqPct))
    panel._legTotal:SetText(AM.Core.FormatGold(grand, true))

    if panel._chart and panel._chart.SetLiquidity then
        panel._chart:SetLiquidity(filteredHistory or (nw and nw.history) or {}, horizonLabel)
    end

    local sorted = {}
    for _, row in ipairs(rows or {}) do table.insert(sorted, row) end
    table.sort(sorted, function(a, b)
        local ta = (a.wallet or 0) + (a.assets or 0) + (a.orders or 0)
        local tb = (b.wallet or 0) + (b.assets or 0) + (b.orders or 0)
        if ta ~= tb then return ta > tb end
        return a.name < b.name
    end)

    local rowBarW = 160
    for i, row in ipairs(sorted) do
        local line = panel._rows[i]
        if not line then
            line = CreateFrame("Frame", nil, panel._content)
            line:SetSize(362, 24)
            line:SetPoint("TOPLEFT", 0, -(i - 1) * 26)
            line._name = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            line._name:SetPoint("LEFT", 4, 0)
            line._name:SetWidth(94)
            line._name:SetJustifyH("LEFT")
            line._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            local rBar = CreateFrame("Frame", nil, line)
            rBar:SetSize(rowBarW, 10)
            rBar:SetPoint("LEFT", 102, 0)
            local rBg = rBar:CreateTexture(nil, "BACKGROUND")
            rBg:SetAllPoints(rBar)
            rBg:SetColorTexture(0.08, 0.11, 0.16, 1)
            line._bar = rBar
            line._wallet = rBar:CreateTexture(nil, "ARTWORK")
            line._wallet:SetColorTexture(0.22, 0.74, 0.97, 1)
            line._assets = rBar:CreateTexture(nil, "ARTWORK")
            line._assets:SetColorTexture(0.96, 0.62, 0.04, 1)
            line._orders = rBar:CreateTexture(nil, "ARTWORK")
            line._orders:SetColorTexture(0.70, 0.42, 0.86, 1)
            line._pct = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            line._pct:SetPoint("RIGHT", -4, 0)
            line._pct:SetWidth(92)
            line._pct:SetJustifyH("RIGHT")
            line._pct:SetFont(STANDARD_TEXT_FONT, 10, "")
            line:EnableMouse(true)
            UI.AttachTooltip(line, function(self)
                local d = self._liqData
                if not d then return end
                local wv = math.max(0, d.wallet or 0)
                local av = math.max(0, d.assets or 0)
                local ov = math.max(0, d.orders or 0)
                local nl = av + ov
                local tot = wv + nl
                GameTooltip:AddLine(d.name, 0.22, 0.74, 0.97)
                if tot > 0 then
                    GameTooltip:AddLine(string.format("Liquid (Wallet): %s (%.1f%%)", AM.Core.FormatGold(wv, true), wv / tot * 100), 0.22, 0.74, 0.97)
                    GameTooltip:AddLine(string.format("Non-Liquid Total: %s (%.1f%%)", AM.Core.FormatGold(nl, true), nl / tot * 100), 0.96, 0.76, 0.38)
                    GameTooltip:AddLine(string.format("  Bags & Bank: %s (%.1f%%)", AM.Core.FormatGold(av, true), av / tot * 100), 0.96, 0.62, 0.04)
                    GameTooltip:AddLine(string.format("  Active AH Orders: %s (%.1f%%)", AM.Core.FormatGold(ov, true), ov / tot * 100), 0.70, 0.42, 0.86)
                    GameTooltip:AddLine("Character Total: " .. AM.Core.FormatGold(tot, true), 0.88, 0.92, 0.96)
                else
                    GameTooltip:AddLine("No positive known value.", 0.58, 0.64, 0.72)
                end
                if d.uncertain and d.uncertain > 0 then
                    GameTooltip:AddLine("Some bag/bank items lack market prices.", 1, 0.7, 0.3, true)
                end
                if d.ordersSkipped and d.ordersSkipped > 0 then
                    GameTooltip:AddLine("Some saved AH records were omitted.", 1, 0.7, 0.3, true)
                end
            end, "ANCHOR_RIGHT")
            panel._rows[i] = line
        end
        line._liqData = row
        local classMark = CLASS_COLORS[row.classFile] and "" or " ?"
        line._name:SetText(row.name .. classMark .. (row.pieAdjusted and " ~" or ""))
        line._name:SetTextColor(row.pieColor[1], row.pieColor[2], row.pieColor[3])
        local wv = math.max(0, row.wallet or 0)
        local av = math.max(0, row.assets or 0)
        local ov = math.max(0, row.orders or 0)
        local tot = wv + av + ov
        if tot > 0 then
            local rw = wv / tot * rowBarW
            local ra = av / tot * rowBarW
            local ro = ov / tot * rowBarW
            setSeg(line._wallet, line._bar, 0, rw)
            setSeg(line._assets, line._bar, rw, ra)
            setSeg(line._orders, line._bar, rw + ra, ro)
            local lPct = wv / tot * 100
            line._pct:SetText(string.format("%.0f%% Liq", lPct))
            if lPct >= 50 then
                line._pct:SetTextColor(0.22, 0.74, 0.97, 1)
            else
                line._pct:SetTextColor(0.96, 0.62, 0.04, 1)
            end
        else
            line._wallet:Hide()
            line._assets:Hide()
            line._orders:Hide()
            line._pct:SetText("--")
            line._pct:SetTextColor(0.50, 0.58, 0.66, 1)
        end
        line:Show()
    end
    for i = #sorted + 1, #panel._rows do panel._rows[i]:Hide() end
    panel._content:SetHeight(math.max(1, #sorted * 26))
end

local function createAssetsPiePopout(parent)
    local f = CreateFrame("Frame", "AzerothMeteorologyAssetsPiePopout", parent, "BackdropTemplate")
    f:SetSize(680, 500)
    f:SetPoint("CENTER", UIParent, "CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    if UISpecialFrames then
        local registered = false
        for _, name in ipairs(UISpecialFrames) do
            if name == "AzerothMeteorologyAssetsPiePopout" then registered = true; break end
        end
        if not registered then table.insert(UISpecialFrames, "AzerothMeteorologyAssetsPiePopout") end
    end
    styleBox(f, COLORS.panel, COLORS.border)
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetFont(STANDARD_TEXT_FONT, 13, "OUTLINE")
    title:SetText("Character wealth")
    local close = makeButton(f, "Close", 58, 22, function() f:Hide() end)
    close:SetPoint("TOPRIGHT", -8, -8)
    f._wallet = createAssetPiePanel(f, "WALLET", 20)
    f._assets = createAssetPiePanel(f, "BAGS & BANK", 350)
    f._wealth = createWealthPanel(f)
    f._liquidity = createLiquidityPanel(f)
    f._mode = "PIES"
    f._wealthMode = false
    local function setPopoutMode(mode)
        f._mode = mode
        f._wealthMode = (mode == "WEALTH")
        f._wallet:SetShown(mode == "PIES")
        f._assets:SetShown(mode == "PIES")
        f._wealth:SetShown(mode == "WEALTH")
        f._liquidity:SetShown(mode == "LIQUIDITY")
        f._pieModeBtn:SetActive(mode == "PIES")
        f._wealthModeBtn:SetActive(mode == "WEALTH")
        f._liquidityModeBtn:SetActive(mode == "LIQUIDITY")
        UI.Refresh()
    end
    local liquidityBtn = makeButton(f, "LIQUIDITY", 78, 22, function()
        setPopoutMode("LIQUIDITY")
    end)
    liquidityBtn:SetPoint("RIGHT", close, "LEFT", -5, 0)
    f._liquidityModeBtn = liquidityBtn
    local wealthBtn = makeButton(f, "WEALTH", 68, 22, function()
        setPopoutMode("WEALTH")
    end)
    wealthBtn:SetPoint("RIGHT", liquidityBtn, "LEFT", -5, 0)
    f._wealthModeBtn = wealthBtn
    local pieBtn = makeButton(f, "PIES", 50, 22, function()
        setPopoutMode("PIES")
    end)
    pieBtn:SetPoint("RIGHT", wealthBtn, "LEFT", -5, 0)
    f._pieModeBtn = pieBtn
    pieBtn:SetActive(true)
    local note = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetPoint("BOTTOMLEFT", 12, 10)
    note:SetPoint("BOTTOMRIGHT", -12, 10)
    note:SetJustifyH("LEFT")
    note:SetFont(STANDARD_TEXT_FONT, 9, "")
    note:SetText("W = wallet, B = bag/bank, AH = saved auctions. AH is separate: live status unknown and may overlap bags.\n? unknown; ~ adjusted class color; * incomplete data. Snapshots may be stale and unaligned; tiny slices may not render.\nBags exclude bound, grey, ignored and utility items; orders may be sold, expired or missing.")
    f:Hide()
    return f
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

    local aucBtn = makeButton(bar, "AUCTIONS", 68, 22, function()
        ledgerView = "AUCTIONS"
        UI.Refresh()
    end)
    aucBtn:SetPoint("LEFT", 6, 0)
    UI.AttachTooltip(aucBtn, {
        title = "Auction Cashflow & History",
        lines = { "Every AH sale, purchase, and lost deposit captured from your mailbox, with daily inflow/outflow chart." },
    }, "ANCHOR_BOTTOMRIGHT")
    p._aucBtn = aucBtn

    local trdBtn = makeButton(bar, "MY TRADES", 72, 22, function()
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

    local boomBtn = makeButton(bar, "BOOMERANGS", 84, 22, function()
        ledgerView = "BOOMERANGS"
        UI.Refresh()
    end)
    boomBtn:SetPoint("LEFT", trdBtn, "RIGHT", 4, 0)
    UI.AttachTooltip(boomBtn, {
        title = "Deposits Lost & Boomerang Tracker",
        lines = {
            "Tracks every expired or cancelled auction that bounced back to your mailbox and the AH deposits you lost.",
            "Highlights which items are silently bleeding your gold so you can shorten duration, undercut faster, or vendor/DE them!",
        },
    }, "ANCHOR_BOTTOMRIGHT")
    p._boomBtn = boomBtn

    local mobBtn = makeButton(bar, "MOB EV", 56, 22, function()
        ledgerView = "MOBS"
        UI.Refresh()
    end)
    mobBtn:SetPoint("LEFT", boomBtn, "RIGHT", 4, 0)
    UI.AttachTooltip(mobBtn, {
        title = "Mob Expected Value (Gold per Kill)",
        lines = {
            "Ranks monsters you have killed by average coin + AH loot value per kill.",
            "Mobs become calibrated ('cal') once you have logged 10+ kills.",
        },
    }, "ANCHOR_BOTTOMRIGHT")
    p._mobBtn = mobBtn

    local farmBtn = makeButton(bar, "FARM & NODES", 88, 22, function()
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
        if ledgerView == "BOOMERANGS" then
            if ledgerBoomSort == "COST" then
                ledgerBoomSort = "COUNT"
            elseif ledgerBoomSort == "COUNT" then
                ledgerBoomSort = "RECENT"
            else
                ledgerBoomSort = "COST"
            end
        else
            if ledgerTradeSort == "PROFIT" then
                ledgerTradeSort = "SPREAD"
            elseif ledgerTradeSort == "SPREAD" then
                ledgerTradeSort = "VOL"
            else
                ledgerTradeSort = "PROFIT"
            end
        end
        UI.Refresh()
    end)
    trdSortBtn:SetPoint("RIGHT", prev, "LEFT", -4, 0)
    UI.AttachTooltip(trdSortBtn, function()
        if ledgerView == "BOOMERANGS" then
            GameTooltip:AddLine("Boomerang Sort Mode", 0.22, 0.74, 0.97)
            GameTooltip:AddLine("COST = Highest total lost deposit gold first.", 0.85, 0.90, 0.95, true)
            GameTooltip:AddLine("COUNT = Most times bounced back to your mailbox first.", 0.85, 0.90, 0.95, true)
            GameTooltip:AddLine("RECENT = Most recently expired or cancelled first.", 0.85, 0.90, 0.95, true)
        else
            GameTooltip:AddLine("Trade Sort Mode", 0.22, 0.74, 0.97)
            GameTooltip:AddLine("PROFIT = Highest total realized gold profit first.", 0.85, 0.90, 0.95, true)
            GameTooltip:AddLine("SPREAD = Highest % profit margin per item first (two-way flips only).", 0.85, 0.90, 0.95, true)
            GameTooltip:AddLine("VOL = Highest total units bought/sold first.", 0.85, 0.90, 0.95, true)
        end
    end)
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

    -- 5 KPI cards (5 shown on AUCTIONS including DEPOSITS LOST; 4 shown on other views)
    local kpiStrip = CreateFrame("Frame", nil, p)
    kpiStrip:SetHeight(52)
    kpiStrip:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
    kpiStrip:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -8)
    p._kpis = {}
    p._kpiCount = 5
    local kTitles = { "GROSS SALES", "AH SPENT", "NET PROFIT", "AH CUT PAID", "DEPOSITS LOST" }
    local LEDGER_KPI_TIPS = {
        AUCTIONS = {
            { "Gross AH Sales", "Total gold received from sold auctions before subtracting what you bought." },
            { "Total AH Spent", "Total gold spent buying items on the Auction House in this window." },
            { "Net Cashflow Profit", "Gross Sales minus AH Spent, 5% AH cut, and Lost Deposits. Negative just means you stocked up on inventory!" },
            { "5% Auction House Cut", "Total brokerage fees kept by the Auction House on your completed sales." },
            { "Deposits Lost (Expired & Cancelled)", "Gold forfeited on auctions that expired or were cancelled and boomeranged back to your mailbox.\nClick this card to open the BOOMERANGS breakdown!" },
        },
        TRADES = {
            { "Items Traded", "Total distinct items bought or sold, and how many were two-way flips (both bought AND sold)." },
            { "Two-Way Flip Net", "Realized profit on items you both bought AND resold on the AH (already net of 5% cut)." },
            { "Average Flip Margin", "Average percentage profit per unit across all your two-way flips." },
            { "Top Flip Item", "Your single most profitable flipped item in this time window." },
        },
        BOOMERANGS = {
            { "Total Deposits Lost", "Total gold burned on expired and cancelled auctions in this time window. (~ indicates vendor/duration estimate for pre-tracked posts.)" },
            { "Total Boomerangs", "How many times auctions bounced back to your mailbox (Expired + Cancelled)." },
            { "Worst Offender", "The single item burning the most gold in forfeited deposits — prime candidate for 12h posts, faster undercuts, or vendoring/DE!" },
            { "Avg Deposit / Return", "Average copper burned each time an auction boomerangs back to your mailbox." },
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
    for i = 1, 5 do
        local c = CreateFrame("Frame", nil, kpiStrip, "BackdropTemplate")
        c:EnableMouse(true)
        styleBox(c, COLORS.bg, (i == 5) and { 0.52, 0.22, 0.24, 1 } or COLORS.border)
        local ct = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ct:SetPoint("TOPLEFT", 8, -5)
        ct:SetFont(STANDARD_TEXT_FONT, 9, "")
        ct:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
        ct:SetText(kTitles[i])
        local cv = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        cv:SetPoint("BOTTOMLEFT", 8, 7)
        cv:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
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
        if i == 5 then
            c:SetScript("OnMouseUp", function()
                ledgerView = "BOOMERANGS"
                UI.Refresh()
            end)
        end
        p._kpis[i] = c
    end
    local function layoutKpis()
        local sw = kpiStrip:GetWidth()
        if not sw or sw < 100 then return end
        local cnt = p._kpiCount or 4
        local cw = (sw - 6 * (cnt - 1)) / cnt
        for i = 1, 5 do
            if i <= cnt then
                p._kpis[i]:ClearAllPoints()
                p._kpis[i]:SetSize(cw, 52)
                p._kpis[i]:SetPoint("TOPLEFT", kpiStrip, "TOPLEFT", (i - 1) * (cw + 6), 0)
                p._kpis[i]:Show()
            else
                p._kpis[i]:Hide()
            end
        end
    end
    p._layoutKpis = layoutKpis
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
    p._boomRows = {}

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
        if p._scroll and p._scroll.SetVerticalScroll then p._scroll:SetVerticalScroll(0) end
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

    local piBtn = makeButton(bar, "Pi", 30, 22, function()
        if InCombatLockdown and InCombatLockdown() then
            print("|cffff7777[Azeroth Meteorology]|r Character wealth is unavailable in combat.")
            return
        end
        if not p._piePopout then p._piePopout = createAssetsPiePopout(p) end
        if p._piePopout:IsShown() then
            p._piePopout:Hide()
        else
            p._piePopout:Show()
            UI.Refresh()
        end
    end)
    piBtn:SetPoint("RIGHT", searchBox, "LEFT", -4, 0)
    summary:SetPoint("RIGHT", piBtn, "LEFT", -6, 0)
    summary:SetJustifyH("LEFT")
    UI.AttachTooltip(piBtn, {
        title = "Character wealth & liquidity",
        lines = { "Compare wallets, bag/bank assets, stacked character wealth, and Liquid vs Non-Liquid ratios." },
    })
    p._piBtn = piBtn
    p:SetScript("OnHide", function(self)
        if self._piePopout then self._piePopout:Hide() end
    end)

    -- 5 Net-Worth & DE Snipe Profit KPI cards
    local kpiStrip = CreateFrame("Frame", nil, p)
    kpiStrip:SetHeight(50)
    kpiStrip:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -6)
    kpiStrip:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -6)
    p._kpis = {}
    local aTitles = { "TOTAL NET WORTH", "WALLET GOLD (ALL)", "BAG & BANK ASSETS", "ACTIVE AH ORDERS", "DE SNIPE PROFIT" }
    local assetCardTips = {
        { "Account Empire Net Worth", "Wallet Gold + Bag/Bank/Mail Assets (net after 5% AH cut) + Active AH Orders (net after 5% cut & market cap)." },
        { "Wallet Gold (All Chars)", "Liquid coin sitting directly in your characters' pockets." },
        { "Bag & Bank Inventory Value (Net)", "Honest liquidation value of tradeable items in bags, banks, and mail — live AH price minus the 5% AH cut (or vendor floor if higher)." },
        { "Active Auction Orders (Net)", "Expected mailbox payout from listed auctions after the 5% AH cut (undercut listings are capped at live market price; see ORDERS tab for gross buyout)." },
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
        if UI.NavigateToTab then UI.NavigateToTab("MARKET") else state.activeTab = "MARKET"; UI.Refresh() end
    end
end

local function onBoomRowEnter(self)
    local it = self._boomData
    if not it then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if it.itemID and GameTooltip.SetItemByID then
        GameTooltip:SetItemByID(it.itemID)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Boomerang & Lost Deposit Record:", 0.96, 0.36, 0.36)
    else
        GameTooltip:AddLine((it.name or "Item") .. "  (Boomerang Record)", 0.96, 0.36, 0.36)
    end
    GameTooltip:AddDoubleLine("Times Returned to Mailbox:",
        string.format("%dx  (%d expired · %d cancelled)", it.count or 0, it.expiredCount or 0, it.cancelledCount or 0),
        0.75, 0.82, 0.90, 0.96, 0.62, 0.04)
    GameTooltip:AddDoubleLine("Total Units Returned:", AM.Core.FormatQty(it.totalQty or 0), 0.75, 0.82, 0.90, 0.89, 0.92, 0.96)
    local estTag = it.hasEstimated and " (includes est.)" or " (exact)"
    GameTooltip:AddDoubleLine("Total Deposits Lost:", "-" .. AM.Core.FormatGold(it.totalDeposit or 0) .. estTag,
        0.75, 0.82, 0.90, 0.96, 0.36, 0.36)
    GameTooltip:AddDoubleLine("Avg Deposit / Return:", AM.Core.FormatGold(it.avgDeposit or 0),
        0.75, 0.82, 0.90, 0.89, 0.92, 0.96)
    if it.curPrice and it.curPrice > 0 then
        GameTooltip:AddDoubleLine("Current Cheapest AH:", AM.Core.FormatGold(it.curPrice), 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
        if it.depositPctOfUnit and it.depositPctOfUnit >= 25 then
            GameTooltip:AddLine(" ", 1, 1, 1)
            GameTooltip:AddLine(string.format("Warning: Lost deposits equal %.0f%% of one unit's AH price — consider 12h posts, faster undercuts, or vendoring/DE!", it.depositPctOfUnit), 0.96, 0.62, 0.04, true)
        end
    end
    if it.lastT and it.lastT > 0 then
        GameTooltip:AddDoubleLine("Last Boomeranged:", AM.Core.FormatTimeShort(it.lastT), 0.58, 0.64, 0.72, 0.75, 0.82, 0.90)
    end
    if it.itemID then
        GameTooltip:AddLine("Click row to inspect this item's Market chart.", 0.52, 0.62, 0.72)
    end
    GameTooltip:Show()
end

local function onBoomRowClick(self)
    local it = self._boomData
    if it and it.itemID then
        state.selectedKey = it.itemID
        if UI.NavigateToTab then UI.NavigateToTab("MARKET") else state.activeTab = "MARKET"; UI.Refresh() end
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
    local isBoom = (ledgerView == "BOOMERANGS")
    local isMobs = (ledgerView == "MOBS")
    local isFarm = (ledgerView == "FARM")
    local isAuc  = (not isTrd) and (not isBoom) and (not isMobs) and (not isFarm)
    p._aucBtn:SetActive(isAuc)
    if p._trdBtn then p._trdBtn:SetActive(isTrd) end
    if p._boomBtn then p._boomBtn:SetActive(isBoom) end
    p._mobBtn:SetActive(isMobs)
    p._farmBtn:SetActive(isFarm)
    local showTimeFilter = isAuc or isTrd or isBoom
    p._charBtn:SetShown(showTimeFilter)
    for _, b in pairs(p._hBtns) do b:SetShown(showTimeFilter) end
    if p._trdSortBtn then p._trdSortBtn:SetShown(isTrd or isBoom) end
    p._mobFilterBtn:SetShown(isMobs)
    if p._mobPruneBtn then p._mobPruneBtn:SetShown(isMobs) end
    p._sessBtn:SetShown(isFarm)

    local desiredKpis = isAuc and 5 or 4
    if p._kpiCount ~= desiredKpis then
        p._kpiCount = desiredKpis
        if p._layoutKpis then p._layoutKpis() end
    end

    local rowW = math.max(660, (p._scroll:GetWidth() or 760) - 6)
    p._content:SetWidth(rowW)

    if p._tradeRows then
        for _, r in ipairs(p._tradeRows) do r:Hide() end
    end
    if p._boomRows then
        for _, r in ipairs(p._boomRows) do r:Hide() end
    end

    if isBoom then
        for _, r in ipairs(p._rows) do r:Hide() end
        p._subLbl:SetText("Expired & cancelled auctions + deposits lost")
        p._charBtn._label:SetText(ledgerCharFilter == "ALL" and "ALL CHARS" or ledgerCharFilter)
        for d, b in pairs(p._hBtns) do b:SetActive(d == ledgerHorizon) end
        if p._trdSortBtn then
            p._trdSortBtn._label:SetText(ledgerBoomSort)
            p._trdSortBtn:SetActive(true)
        end
        local rep = (AM.Ledger and AM.Ledger.GetLostDepositsReport)
            and AM.Ledger.GetLostDepositsReport(ledgerHorizon, ledgerCharFilter, ledgerBoomSort)
            or { items = {}, dailyBuckets = {}, totalLost = 0, totalCount = 0, expiredCount = 0, cancelledCount = 0, avgPerReturn = 0, totalFlipProfit = 0 }

        p._chart:Show()
        p._scroll:ClearAllPoints()
        p._scroll:SetPoint("TOPLEFT", p._chart, "BOTTOMLEFT", 0, -8)
        p._scroll:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
        if p._chart.SetBoomerangVsFlip then
            p._chart:SetBoomerangVsFlip(rep.dailyBuckets or {}, rep)
        end

        p._kpis[1]._title:SetText("DEPOSITS LOST")
        p._kpis[1]._val:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
        local estPre = (rep.hasEstimated and rep.totalLost > 0) and "~" or ""
        p._kpis[1]._val:SetText(rep.totalLost > 0 and ("-" .. estPre .. AM.Core.FormatGold(rep.totalLost, true)) or "0c")

        p._kpis[2]._title:SetText("BOOMERANGS")
        p._kpis[2]._val:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        p._kpis[2]._val:SetText(string.format("%d  |cff64748b(%d exp · %d canc)|r", rep.totalCount or 0, rep.expiredCount or 0, rep.cancelledCount or 0))

        p._kpis[3]._title:SetText("WORST OFFENDER")
        if rep.worstItem then
            p._kpis[3]._val:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            local wn = rep.worstItem.name or "?"
            if #wn > 15 then wn = wn:sub(1, 12) .. "..." end
            p._kpis[3]._val:SetText(string.format("%s (-%s)", wn, AM.Core.FormatGold(rep.worstItem.totalDeposit or 0, true)))
        else
            p._kpis[3]._val:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            p._kpis[3]._val:SetText("--")
        end

        p._kpis[4]._title:SetText("AVG LOSS / RETURN")
        p._kpis[4]._val:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
        p._kpis[4]._val:SetText((rep.avgPerReturn and rep.avgPerReturn > 0) and AM.Core.FormatGold(rep.avgPerReturn, true) or "--")

        local items = rep.items or {}
        if #items == 0 then
            local r = ensureLedgerRow(p, 1, rowW)
            r:SetSize(rowW, 28)
            styleBox(r, COLORS.bg, COLORS.border)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, 0)
            r._txt:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._txt:SetText("No expired or cancelled auctions logged in this window. Open your mailbox after returns to track lost deposits!")
            r._amt:SetText("")
            r._del:Hide()
            r:SetScript("OnEnter", nil)
            r:SetScript("OnLeave", nil)
            r:Show()
            p._content:SetHeight(32)
            return
        end

        local shown = math.min(#items, 120)
        local cntX = math.max(240, math.floor(rowW * 0.40))
        local avgX = math.max(440, math.floor(rowW * 0.68))
        for i = 1, shown do
            local it = items[i]
            local r = p._boomRows[i]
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
                r._cnt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._cnt:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._avg = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._avg:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._lost = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._lost:SetPoint("RIGHT", -8, 0)
                r._lost:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
                r:EnableMouse(true)
                r:SetScript("OnEnter", onBoomRowEnter)
                r:SetScript("OnLeave", UI.HideTooltip)
                r:SetScript("OnClick", onBoomRowClick)
                p._boomRows[i] = r
            end
            r._boomData = it
            r:SetSize(rowW, 30)
            local heavy = (it.count >= 5) or (it.depositPctOfUnit and it.depositPctOfUnit >= 25)
            styleBox(r, COLORS.bg, heavy and COLORS.crimson or ((it.count >= 3) and COLORS.amber or COLORS.border))
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 32)
            r._name:ClearAllPoints()
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetWidth(math.max(120, cntX - 42))
            r._cnt:ClearAllPoints()
            r._cnt:SetPoint("LEFT", r, "LEFT", cntX, 0)
            r._avg:ClearAllPoints()
            r._avg:SetPoint("LEFT", r, "LEFT", avgX, 0)

            r._ico:SetTexture(it.icon or 134400)
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(string.format("|cff64748b#%d|r  %s", i, it.name or "?"))

            r._cnt:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            r._cnt:SetText(string.format("%dx |cff64748b(%de · %dc · %su)|r",
                it.count or 0, it.expiredCount or 0, it.cancelledCount or 0, AM.Core.FormatQty(it.totalQty or 0)))

            r._avg:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._avg:SetText((it.avgDeposit and it.avgDeposit > 0) and (AM.Core.FormatGold(it.avgDeposit, true) .. " / post") or "--")

            r._lost:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            local tilde = it.hasEstimated and "~" or ""
            r._lost:SetText("-" .. tilde .. AM.Core.FormatGold(it.totalDeposit or 0, true))
            r:Show()
        end
        p._content:SetHeight(math.max(1, shown * 32))
        return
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
        if AM.RouteOptimizer and AM.RouteOptimizer.GetRankedZoneRoutes then
            local routes = AM.RouteOptimizer.GetRankedZoneRoutes("ALL")
            table.insert(lines, { isHeader = true, left = "OPTIMAL ZONE FARM LOOPS  |cff64748b(Click LOOP on World Map or /am loop to draw circuit)|r", right = "" })
            if #routes == 0 then
                table.insert(lines, { isMuted = true, left = "  Mine or pick 3+ nodes in any zone to calculate your shortest non-crossing loop.", right = "" })
            else
                for rIdx = 1, math.min(#routes, 6) do
                    local rt = routes[rIdx]
                    local pvpTag = ""
                    if rt.pvpDanger and rt.pvpDanger.recentSightings > 0 then
                        pvpTag = string.format("  |cfff87171[PvP: %d]|r", rt.pvpDanger.recentSightings)
                    end
                    table.insert(lines, {
                        left = string.format("|cff64748b#%d|r  %s  [|cff38bdf8%d spots|r]%s", rIdx, rt.zoneName, rt.nodeCount, pvpTag),
                        right = (rt.estLapValue > 0) and ("~" .. AM.Core.FormatGold(rt.estLapValue, true) .. " / lap") or (rt.nodeCount .. " nodes"),
                        color = COLORS.emerald,
                    })
                end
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
    if p._kpis[5] then p._kpis[5]._title:SetText("DEPOSITS LOST") end

    local an = AM.Stats.AnalyzeLedger(AM.region.ledger.txs, ledgerHorizon, ledgerCharFilter, AM.region.ledger.lostDeposits)
    p._kpis[1]._val:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
    p._kpis[1]._val:SetText(AM.Core.FormatGold(an.grossSales))
    p._kpis[2]._val:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
    p._kpis[2]._val:SetText(AM.Core.FormatGold(an.totalSpent))
    local nc = an.netProfit >= 0 and COLORS.cyan or COLORS.crimson
    p._kpis[3]._val:SetTextColor(nc[1], nc[2], nc[3], 1)
    p._kpis[3]._val:SetText((an.netProfit >= 0 and "+" or "") .. AM.Core.FormatGold(an.netProfit))
    p._kpis[4]._val:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    p._kpis[4]._val:SetText(AM.Core.FormatGold(an.totalCut))
    if p._kpis[5] then
        local dl = an.totalDepositsLost or 0
        local dc = (dl > 0) and COLORS.crimson or COLORS.muted
        p._kpis[5]._val:SetTextColor(dc[1], dc[2], dc[3], 1)
        if (an.boomerangCount or 0) > 0 then
            p._kpis[5]._val:SetText(string.format("-%s |cff64748b(%dx)|r", AM.Core.FormatGold(dl, true), an.boomerangCount))
        else
            p._kpis[5]._val:SetText("0c")
        end
    end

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

    if p._piePopout and p._piePopout:IsShown() then
        local rows, wallets, assets = AM.Ledger.GetCharacterAssetBreakdown(list)
        assignPieColors(rows)
        if p._piePopout._mode == "LIQUIDITY" then
            updateLiquidityPanel(p._piePopout._liquidity, nw, rows, filtered, hLbl)
        elseif p._piePopout._wealthMode then
            updateWealthPanel(p._piePopout._wealth, rows)
        else
            updateAssetPiePanel(p._piePopout._wallet, rows, "wallet", wallets)
            updateAssetPiePanel(p._piePopout._assets, rows, "assets", assets)
        end
    end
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
