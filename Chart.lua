local _, AM = ...

AM.Chart = {}
local Chart = AM.Chart

local PAD_LEFT = 12
local PAD_RIGHT = 62
local PAD_TOP = 16
local PAD_BOTTOM = 24
local VOL_RATIO = 0.22 -- bottom 22% reserved for supply volume histogram

local function makePool(factory)
    local pool = { items = {}, used = 0 }
    function pool:Acquire()
        self.used = self.used + 1
        local obj = self.items[self.used]
        if not obj then
            obj = factory()
            self.items[self.used] = obj
        end
        obj:Show()
        return obj
    end
    function pool:ReleaseAll()
        for i = 1, self.used do
            self.items[i]:Hide()
        end
        self.used = 0
    end
    return pool
end

function Chart.Create(parent)
    local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    f:SetBackdropColor(0.04, 0.06, 0.09, 0.96)
    f:SetBackdropBorderColor(0.12, 0.18, 0.25, 1.0)
    f:EnableMouse(true)

    local gridPool = makePool(function()
        local l = f:CreateLine(nil, "BACKGROUND")
        l:SetThickness(1)
        return l
    end)

    local linePool = makePool(function()
        local l = f:CreateLine(nil, "ARTWORK")
        return l
    end)

    local texPool = makePool(function()
        return f:CreateTexture(nil, "BORDER")
    end)

    local dotPool = makePool(function()
        local t = f:CreateTexture(nil, "OVERLAY")
        t:SetSize(4, 4)
        return t
    end)

    local labelPool = makePool(function()
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetFont(STANDARD_TEXT_FONT, 10, "")
        return fs
    end)

    -- Empty state message
    local emptyText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    emptyText:SetPoint("CENTER", f, "CENTER", 0, 0)
    emptyText:SetTextColor(0.45, 0.54, 0.64, 1)
    emptyText:Hide()

    -- Hover crosshair + floating telemetry readout
    local crossV = f:CreateLine(nil, "OVERLAY")
    crossV:SetThickness(1)
    crossV:SetColorTexture(0.96, 0.62, 0.04, 0.55)
    crossV:Hide()

    local crossDot = f:CreateTexture(nil, "OVERLAY")
    crossDot:SetSize(7, 7)
    crossDot:SetColorTexture(0.96, 0.62, 0.04, 1.0)
    crossDot:Hide()

    local tip = CreateFrame("Frame", nil, f, "BackdropTemplate")
    tip:SetFrameStrata("TOOLTIP")
    tip:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    tip:SetBackdropColor(0.06, 0.09, 0.14, 0.96)
    tip:SetBackdropBorderColor(0.22, 0.74, 0.97, 0.85)
    tip:Hide()

    local tipText = tip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    tipText:SetPoint("TOPLEFT", tip, "TOPLEFT", 7, -6)
    tipText:SetJustifyH("LEFT")
    tipText:SetFont(STANDARD_TEXT_FONT, 10, "")
    tipText:SetTextColor(0.88, 0.93, 0.98, 1)

    f._points = {}
    f._analysis = nil
    f._isIndex = false
    f._cashflow = nil
    f._networth = nil
    f._liquidity = nil

    local function clearAll()
        gridPool:ReleaseAll()
        linePool:ReleaseAll()
        texPool:ReleaseAll()
        dotPool:ReleaseAll()
        labelPool:ReleaseAll()
        crossV:Hide()
        crossDot:Hide()
        tip:Hide()
        f._points = {}
        f._lastHoverBest = nil
    end

    function f:SetData(analysis, isIndex)
        f._cashflow = nil
        f._networth = nil
        f._liquidity = nil
        f._analysis = analysis
        f._isIndex = isIndex and true or false
        f:Redraw()
    end

    function f:SetPointRemoveHandler(handler)
        f._pointRemoveHandler = handler
    end

    function f:SetCashflow(buckets)
        f._analysis = nil
        f._networth = nil
        f._liquidity = nil
        f._cashflow = buckets
        f:Redraw()
    end

    function f:SetNetWorth(points, horizonLabel)
        f._analysis = nil
        f._cashflow = nil
        f._liquidity = nil
        f._networth = points
        f._networthHorizon = horizonLabel
        f:Redraw()
    end

    function f:SetLiquidity(points, horizonLabel)
        f._analysis = nil
        f._cashflow = nil
        f._networth = nil
        f._liquidity = points
        f._liquidityHorizon = horizonLabel
        f:Redraw()
    end

    function f:Redraw()
        clearAll()
        local w = f:GetWidth()
        local h = f:GetHeight()
        if not w or w < 120 or not h or h < 80 then return end

        if f._liquidity then
            local raw = f._liquidity
            local pts = {}
            for i = 1, #raw do
                local pt = raw[i]
                if pt then
                    local wv = math.max(0, pt.wallet or 0)
                    local av = math.max(0, pt.assets or 0)
                    local ov = math.max(0, pt.orders or 0)
                    if wv + av + ov > 0 then
                        pts[#pts + 1] = { t = pt.t, wallet = wv, assets = av, orders = ov, total = wv + av + ov }
                    end
                end
            end
            if #pts == 0 then
                emptyText:SetText("RECORDING DAILY LIQUIDITY\nLiquid vs non-liquid ratio will plot here across days.")
                emptyText:Show()
                return
            end
            emptyText:Hide()
            local plotX0 = PAD_LEFT
            local plotX1 = w - 42
            local plotW = math.max(10, plotX1 - plotX0)
            local y0 = PAD_BOTTOM
            local y1 = h - PAD_TOP
            local plotH = math.max(20, y1 - y0)

            for _, frac in ipairs({ 0, 0.5, 1 }) do
                local gy = y0 + frac * plotH
                local gl = gridPool:Acquire()
                if frac == 0.5 then
                    gl:SetColorTexture(0.26, 0.36, 0.48, 0.85)
                else
                    gl:SetColorTexture(0.14, 0.22, 0.30, 0.6)
                end
                gl:SetStartPoint("BOTTOMLEFT", f, plotX0, gy)
                gl:SetEndPoint("BOTTOMLEFT", f, plotX1, gy)
                local lbl = labelPool:Acquire()
                lbl:ClearAllPoints()
                lbl:SetPoint("LEFT", f, "BOTTOMLEFT", plotX1 + 5, gy)
                lbl:SetTextColor(0.55, 0.65, 0.76, 1)
                lbl:SetText(string.format("%.0f%%", frac * 100))
            end

            local n = #pts
            local barW = math.max(4, math.min(18, (plotW / math.max(1, n)) * 0.56))
            local prevX, prevY = nil, nil
            local hoverPts = {}
            for i = 1, n do
                local pt = pts[i]
                local x = (n == 1) and (plotX0 + plotW * 0.5) or (plotX0 + ((i - 1) / (n - 1)) * plotW)
                local wFrac = pt.wallet / pt.total
                local aFrac = pt.assets / pt.total
                local oFrac = pt.orders / pt.total
                local wH = wFrac * plotH
                local aH = aFrac * plotH
                local oH = oFrac * plotH

                if wH >= 1 then
                    local bw = texPool:Acquire()
                    bw:ClearAllPoints()
                    bw:SetColorTexture(0.22, 0.74, 0.97, 0.36)
                    bw:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x - barW * 0.5, y0)
                    bw:SetSize(barW, wH)
                end
                if aH >= 1 then
                    local ba = texPool:Acquire()
                    ba:ClearAllPoints()
                    ba:SetColorTexture(0.96, 0.62, 0.04, 0.32)
                    ba:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x - barW * 0.5, y0 + wH)
                    ba:SetSize(barW, aH)
                end
                if oH >= 1 then
                    local bo = texPool:Acquire()
                    bo:ClearAllPoints()
                    bo:SetColorTexture(0.70, 0.42, 0.86, 0.34)
                    bo:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x - barW * 0.5, y0 + wH + aH)
                    bo:SetSize(barW, oH)
                end

                local yLiq = y0 + wH
                hoverPts[i] = {
                    x = x,
                    y = yLiq,
                    kind = "LIQUIDITY",
                    point = pt,
                    wPct = wFrac * 100,
                    aPct = aFrac * 100,
                    oPct = oFrac * 100,
                    nonLiqPct = (aFrac + oFrac) * 100,
                    nonLiqVal = pt.assets + pt.orders,
                }
                local d = dotPool:Acquire()
                d:ClearAllPoints()
                d:SetColorTexture(0.22, 0.74, 0.97, 1)
                d:SetSize(5, 5)
                d:SetPoint("CENTER", f, "BOTTOMLEFT", x, yLiq)
                if prevX then
                    local seg = linePool:Acquire()
                    seg:SetThickness(2)
                    seg:SetColorTexture(0.22, 0.74, 0.97, 0.95)
                    seg:SetStartPoint("BOTTOMLEFT", f, prevX, prevY)
                    seg:SetEndPoint("BOTTOMLEFT", f, x, yLiq)
                end
                prevX, prevY = x, yLiq
            end
            f._points = hoverPts

            local xIds = (n == 1) and { 1 } or ((n == 2) and { 1, 2 } or { 1, math.floor((n + 1) / 2), n })
            local seenDates = {}
            for _, idx in ipairs(xIds) do
                local hp = hoverPts[idx]
                local dTxt = AM.Core.FormatDateAxis(hp.point.t)
                if dTxt ~= "" and not seenDates[dTxt] then
                    seenDates[dTxt] = true
                    local xl = labelPool:Acquire()
                    xl:ClearAllPoints()
                    xl:SetPoint("TOP", f, "BOTTOMLEFT", hp.x, PAD_BOTTOM - 5)
                    xl:SetTextColor(0.50, 0.60, 0.70, 1)
                    xl:SetText(dTxt)
                end
            end

            local latest = hoverPts[n]
            local hLbl = f._liquidityHorizon and (" " .. f._liquidityHorizon) or ""
            local leg = labelPool:Acquire()
            leg:ClearAllPoints()
            leg:SetPoint("TOPLEFT", f, "TOPLEFT", plotX0 + 4, -4)
            leg:SetTextColor(0.58, 0.70, 0.82, 0.9)
            leg:SetText(string.format("|cff38bdf8— Liquid %.0f%%|r   |cfff59e0bBags/Bank|r   |cffb36bdbAH|r%s",
                latest and latest.wPct or 0, hLbl ~= "" and ("   |cff64748b(" .. hLbl:sub(2) .. ")|r") or ""))
            return
        end

        if f._networth then
            local pts = f._networth
            if #pts == 0 then
                emptyText:SetText("RECORDING DAILY NET WORTH\nYour wealth curve will plot here across days.")
                emptyText:Show()
                return
            end
            emptyText:Hide()
            local plotX0 = PAD_LEFT
            local plotX1 = w - PAD_RIGHT
            local plotW = math.max(10, plotX1 - plotX0)
            local y0 = PAD_BOTTOM
            local y1 = h - PAD_TOP
            local plotH = math.max(20, y1 - y0)

            local maxV = 1000
            for i = 1, #pts do
                if (pts[i].total or 0) > maxV then maxV = pts[i].total end
            end
            maxV = maxV * 1.12
            local function mapNW(v)
                return y0 + (math.max(0, v or 0) / maxV) * plotH
            end

            for _, frac in ipairs({ 0, 0.5, 1 }) do
                local gy = y0 + frac * plotH
                local gl = gridPool:Acquire()
                gl:SetColorTexture(0.14, 0.22, 0.30, 0.6)
                gl:SetStartPoint("BOTTOMLEFT", f, plotX0, gy)
                gl:SetEndPoint("BOTTOMLEFT", f, plotX1, gy)
                local lbl = labelPool:Acquire()
                lbl:ClearAllPoints()
                lbl:SetPoint("LEFT", f, "BOTTOMLEFT", plotX1 + 6, gy)
                lbl:SetTextColor(0.55, 0.65, 0.76, 1)
                lbl:SetText(AM.Core.FormatGold(frac * maxV, true))
            end

            local n = #pts
            local prevX, prevT, prevW, prevA = nil, nil, nil, nil
            local hoverPts = {}
            for i = 1, n do
                local pt = pts[i]
                local x = (n == 1) and (plotX0 + plotW * 0.5) or (plotX0 + ((i - 1) / (n - 1)) * plotW)
                local yt = mapNW(pt.total)
                local yw = mapNW(pt.wallet)
                local ya = mapNW(pt.assets)
                hoverPts[i] = { x = x, y = yt, kind = "NETWORTH", point = pt }
                local d = dotPool:Acquire()
                d:ClearAllPoints()
                d:SetColorTexture(0.20, 0.83, 0.60, 1)
                d:SetSize(5, 5)
                d:SetPoint("CENTER", f, "BOTTOMLEFT", x, yt)
                if prevX then
                    local segT = linePool:Acquire()
                    segT:SetThickness(2)
                    segT:SetColorTexture(0.20, 0.83, 0.60, 0.95)
                    segT:SetStartPoint("BOTTOMLEFT", f, prevX, prevT)
                    segT:SetEndPoint("BOTTOMLEFT", f, x, yt)
                    local segA = linePool:Acquire()
                    segA:SetThickness(1.5)
                    segA:SetColorTexture(0.96, 0.62, 0.04, 0.80)
                    segA:SetStartPoint("BOTTOMLEFT", f, prevX, prevA)
                    segA:SetEndPoint("BOTTOMLEFT", f, x, ya)
                    local segW = linePool:Acquire()
                    segW:SetThickness(1.5)
                    segW:SetColorTexture(0.22, 0.74, 0.97, 0.75)
                    segW:SetStartPoint("BOTTOMLEFT", f, prevX, prevW)
                    segW:SetEndPoint("BOTTOMLEFT", f, x, yw)
                end
                prevX, prevT, prevW, prevA = x, yt, yw, ya
            end
            f._points = hoverPts

            -- Deduplicated X-axis date labels
            local xIds = (n == 1) and { 1 } or ((n == 2) and { 1, 2 } or { 1, math.floor((n + 1) / 2), n })
            local seenDates = {}
            for _, idx in ipairs(xIds) do
                local hp = hoverPts[idx]
                local dTxt = AM.Core.FormatDateAxis(hp.point.t)
                if dTxt ~= "" and not seenDates[dTxt] then
                    seenDates[dTxt] = true
                    local xl = labelPool:Acquire()
                    xl:ClearAllPoints()
                    xl:SetPoint("TOP", f, "BOTTOMLEFT", hp.x, PAD_BOTTOM - 5)
                    xl:SetTextColor(0.50, 0.60, 0.70, 1)
                    xl:SetText(dTxt)
                end
            end

            local deltaStr = ""
            if n >= 2 then
                local firstT = pts[1].total or 0
                local lastT = pts[n].total or 0
                local diff = lastT - firstT
                local sign = diff >= 0 and "+" or ""
                local dc = diff >= 0 and "|cff34d399" or "|cfff87171"
                local pctStr = (firstT > 0) and string.format(" (%+.0f%%)", (diff / firstT) * 100) or ""
                local hLbl = f._networthHorizon and (" " .. f._networthHorizon) or ""
                deltaStr = string.format("   %s%s%s%s%s|r", dc, sign, AM.Core.FormatGold(diff, true), pctStr, hLbl)
            end

            local leg = labelPool:Acquire()
            leg:ClearAllPoints()
            leg:SetPoint("TOPLEFT", f, "TOPLEFT", plotX0 + 4, -4)
            leg:SetTextColor(0.58, 0.70, 0.82, 0.9)
            leg:SetText("|cff34d399— Net Worth|r   |cfff59e0b— Assets|r   |cff38bdf8— Wallet|r" .. deltaStr .. "   |cff64748b(hover for daily)|r")
            return
        end

        if f._cashflow then
            local buckets = f._cashflow
            if #buckets == 0 then
                emptyText:SetText("NO LEDGER TRANSACTIONS YET\nOpen your Mailbox after sales or AH buys to log cashflow.")
                emptyText:Show()
                return
            end
            emptyText:Hide()
            local plotX0 = PAD_LEFT
            local plotX1 = w - PAD_RIGHT
            local plotW = math.max(10, plotX1 - plotX0)
            local y0 = PAD_BOTTOM
            local y1 = h - PAD_TOP
            local plotH = math.max(20, y1 - y0)

            local maxMag = 100
            for i = 1, #buckets do
                local b = buckets[i]
                if b.inflow > maxMag then maxMag = b.inflow end
                if b.outflow > maxMag then maxMag = b.outflow end
                if math.abs(b.cumNet) > maxMag then maxMag = math.abs(b.cumNet) end
            end
            maxMag = maxMag * 1.15
            local zeroY = y0 + plotH * 0.5
            local function mapCF(v)
                return zeroY + (v / maxMag) * (plotH * 0.46)
            end

            for _, frac in ipairs({ -1, -0.5, 0, 0.5, 1 }) do
                local gy = zeroY + frac * (plotH * 0.46)
                local gl = gridPool:Acquire()
                gl:SetColorTexture(frac == 0 and 0.30 or 0.14, frac == 0 and 0.40 or 0.20, frac == 0 and 0.50 or 0.28, frac == 0 and 0.85 or 0.5)
                gl:SetStartPoint("BOTTOMLEFT", f, plotX0, gy)
                gl:SetEndPoint("BOTTOMLEFT", f, plotX1, gy)
                if frac == -1 or frac == 0 or frac == 1 then
                    local lbl = labelPool:Acquire()
                    lbl:ClearAllPoints()
                    lbl:SetPoint("LEFT", f, "BOTTOMLEFT", plotX1 + 6, gy)
                    lbl:SetTextColor(0.55, 0.65, 0.76, 1)
                    lbl:SetText(AM.Core.FormatGold(frac * maxMag, true))
                end
            end

            local n = #buckets
            local barW = math.max(4, math.min(18, (plotW / math.max(1, n)) * 0.42))
            local prevX, prevY = nil, nil
            local hoverPts = {}
            for i = 1, n do
                local b = buckets[i]
                local x = (n == 1) and (plotX0 + plotW * 0.5) or (plotX0 + ((i - 1) / (n - 1)) * plotW)
                if b.inflow > 0 then
                    local bh = math.max(2, (b.inflow / maxMag) * (plotH * 0.46))
                    local bar = texPool:Acquire()
                    bar:ClearAllPoints()
                    bar:SetColorTexture(0.20, 0.83, 0.60, 0.70)
                    bar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x - barW, zeroY)
                    bar:SetSize(barW, bh)
                end
                if b.outflow > 0 then
                    local bh = math.max(2, (b.outflow / maxMag) * (plotH * 0.46))
                    local bar = texPool:Acquire()
                    bar:ClearAllPoints()
                    bar:SetColorTexture(0.96, 0.36, 0.36, 0.70)
                    bar:SetPoint("TOPLEFT", f, "BOTTOMLEFT", x, zeroY)
                    bar:SetSize(barW, bh)
                end
                local cy = mapCF(b.cumNet)
                hoverPts[i] = { x = x, y = cy, kind = "CASHFLOW", bucket = b }
                local d = dotPool:Acquire()
                d:ClearAllPoints()
                d:SetColorTexture(0.22, 0.74, 0.97, 1)
                d:SetSize(4, 4)
                d:SetPoint("CENTER", f, "BOTTOMLEFT", x, cy)
                if prevX then
                    local seg = linePool:Acquire()
                    seg:SetThickness(2)
                    seg:SetColorTexture(0.22, 0.74, 0.97, 0.95)
                    seg:SetStartPoint("BOTTOMLEFT", f, prevX, prevY)
                    seg:SetEndPoint("BOTTOMLEFT", f, x, cy)
                end
                prevX, prevY = x, cy
            end
            f._points = hoverPts

            -- Deduplicated X-axis date labels
            local xIds = (n == 1) and { 1 } or ((n == 2) and { 1, 2 } or { 1, math.floor((n + 1) / 2), n })
            local seenDates = {}
            for _, idx in ipairs(xIds) do
                local hp = hoverPts[idx]
                local dTxt = AM.Core.FormatDateAxis(hp.bucket.t)
                if dTxt ~= "" and not seenDates[dTxt] then
                    seenDates[dTxt] = true
                    local xl = labelPool:Acquire()
                    xl:ClearAllPoints()
                    xl:SetPoint("TOP", f, "BOTTOMLEFT", hp.x, PAD_BOTTOM - 5)
                    xl:SetTextColor(0.50, 0.60, 0.70, 1)
                    xl:SetText(dTxt)
                end
            end

            local leg = labelPool:Acquire()
            leg:ClearAllPoints()
            leg:SetPoint("TOPLEFT", f, "TOPLEFT", plotX0 + 4, -4)
            leg:SetTextColor(0.58, 0.70, 0.82, 0.9)
            leg:SetText("|cff34d399[+] Sales Inflow|r   |cfff87171[-] AH Spent|r   |cff38bdf8— Cumulative Net|r   |cff64748b(hover for daily totals)|r")
            return
        end

        local analysis = f._analysis
        local samples = analysis and analysis.windowSamples
        if not samples or #samples == 0 then
            emptyText:SetText("NO AUCTION HOUSE DATA YET\nVisit any Auctioneer and click FULL AH (or SCAN AH) in the top-right\nto light up prices, tooltips, flips, and deal alerts.")
            emptyText:Show()
            return
        end
        emptyText:Hide()

        local plotX0 = PAD_LEFT
        local plotX1 = w - PAD_RIGHT
        local plotW = math.max(10, plotX1 - plotX0)

        local volH = f._isIndex and 0 or math.floor((h - PAD_TOP - PAD_BOTTOM) * VOL_RATIO)
        local volGap = f._isIndex and 0 or 8
        local priceY0 = PAD_BOTTOM + volH + volGap
        local priceY1 = h - PAD_TOP
        local priceH = math.max(20, priceY1 - priceY0)

        -- Determine Y bounds (include p10/p90 and all sample prices with 8% headroom)
        local minP, maxP = math.huge, -math.huge
        local maxQ = 1
        for i = 1, #samples do
            local s = samples[i]
            if s.min and s.min > 0 then
                if s.min < minP then minP = s.min end
                if s.min > maxP then maxP = s.min end
            end
            if s.qty and s.qty > maxQ then maxQ = s.qty end
        end
        if analysis.p10 and analysis.p10 < minP then minP = analysis.p10 end
        if analysis.p90 and analysis.p90 > maxP then maxP = analysis.p90 end
        if minP == math.huge then return end

        local span = maxP - minP
        if span <= 0 then
            span = math.max(100, minP * 0.15)
            minP = math.max(0, minP - span * 0.5)
            maxP = maxP + span * 0.5
        else
            minP = math.max(0, minP - span * 0.10)
            maxP = maxP + span * 0.10
        end

        local function mapY(price)
            local norm = (price - minP) / math.max(1, maxP - minP)
            if norm < 0 then norm = 0 elseif norm > 1 then norm = 1 end
            return priceY0 + norm * priceH
        end

        local n = #samples
        local tMin = samples[1].t
        local tMax = samples[n].t
        local useTimeAxis = (n > 1 and (tMax - tMin) >= 3600)

        local function mapX(idx, ts)
            if n == 1 then return plotX0 + plotW * 0.5 end
            if useTimeAxis then
                return plotX0 + ((ts - tMin) / (tMax - tMin)) * plotW
            else
                return plotX0 + ((idx - 1) / (n - 1)) * plotW
            end
        end

        -- 1. Horizontal gridlines & right-axis price ticks
        local ticks = 4
        for i = 0, ticks do
            local frac = i / ticks
            local y = priceY0 + frac * priceH
            local gl = gridPool:Acquire()
            gl:SetColorTexture(0.14, 0.20, 0.28, 0.55)
            gl:SetStartPoint("BOTTOMLEFT", f, plotX0, y)
            gl:SetEndPoint("BOTTOMLEFT", f, plotX1, y)

            local val = minP + frac * (maxP - minP)
            local lbl = labelPool:Acquire()
            lbl:ClearAllPoints()
            lbl:SetPoint("LEFT", f, "BOTTOMLEFT", plotX1 + 6, y)
            lbl:SetTextColor(0.55, 0.65, 0.76, 1)
            lbl:SetText(f._isIndex and string.format("%.1f", val) or AM.Core.FormatGold(val, true))
        end

        -- Volume separator line
        if volH > 0 then
            local sep = gridPool:Acquire()
            sep:SetColorTexture(0.18, 0.26, 0.36, 0.85)
            sep:SetStartPoint("BOTTOMLEFT", f, plotX0, PAD_BOTTOM + volH)
            sep:SetEndPoint("BOTTOMLEFT", f, plotX1, PAD_BOTTOM + volH)

            local vlbl = labelPool:Acquire()
            vlbl:ClearAllPoints()
            vlbl:SetPoint("LEFT", f, "BOTTOMLEFT", plotX1 + 6, PAD_BOTTOM + volH * 0.5)
            vlbl:SetTextColor(0.42, 0.54, 0.68, 0.9)
            vlbl:SetText("VOL " .. AM.Core.FormatQty(maxQ))
        end

        -- 2. Shaded P10-P90 uncertainty band & P25-P75 IQR band (when >= 3 samples)
        if n >= 3 and analysis.p10 and analysis.p90 then
            local y10 = mapY(analysis.p10)
            local y90 = mapY(analysis.p90)
            if y90 > y10 + 1 then
                local band = texPool:Acquire()
                band:ClearAllPoints()
                band:SetColorTexture(0.22, 0.74, 0.97, 0.08)
                band:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", plotX0, y10)
                band:SetSize(plotW, y90 - y10)
            end
        end
        if n >= 3 and analysis.p25 and analysis.p75 then
            local y25 = mapY(analysis.p25)
            local y75 = mapY(analysis.p75)
            if y75 > y25 + 1 then
                local iqr = texPool:Acquire()
                iqr:ClearAllPoints()
                iqr:SetColorTexture(0.22, 0.74, 0.97, 0.14)
                iqr:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", plotX0, y25)
                iqr:SetSize(plotW, y75 - y25)
            end
        end

        -- 3. Median reference line (EVE amber)
        if n >= 2 and analysis.median then
            local yMed = mapY(analysis.median)
            local ml = linePool:Acquire()
            ml:SetThickness(1.2)
            ml:SetColorTexture(0.96, 0.62, 0.04, 0.75)
            ml:SetStartPoint("BOTTOMLEFT", f, plotX0, yMed)
            ml:SetEndPoint("BOTTOMLEFT", f, plotX1, yMed)
        end

        -- 4. Supply volume histogram bars (lower sub-panel)
        if volH > 0 then
            local barW = math.max(2, math.min(10, (plotW / math.max(1, n)) * 0.65))
            for i = 1, n do
                local s = samples[i]
                local x = mapX(i, s.t)
                local bh = math.max(1, ((s.qty or 0) / maxQ) * (volH - 3))
                local bar = texPool:Acquire()
                bar:ClearAllPoints()
                bar:SetColorTexture(0.26, 0.48, 0.68, 0.55)
                bar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x - barW * 0.5, PAD_BOTTOM)
                bar:SetSize(barW, bh)
            end
        end

        -- 5. Price polyline & data point nodes
        local pts = {}
        for i = 1, n do
            local s = samples[i]
            local x = mapX(i, s.t)
            local y = mapY(s.min)
            pts[i] = { x = x, y = y, sample = s }

            if i > 1 then
                local prev = pts[i - 1]
                local seg = linePool:Acquire()
                seg:SetThickness(2)
                seg:SetColorTexture(0.22, 0.74, 0.97, 0.95)
                seg:SetStartPoint("BOTTOMLEFT", f, prev.x, prev.y)
                seg:SetEndPoint("BOTTOMLEFT", f, x, y)
            end

            if n <= 90 or i == n then
                local d = dotPool:Acquire()
                d:ClearAllPoints()
                if i == n then
                    d:SetSize(6, 6)
                    d:SetColorTexture(0.96, 0.62, 0.04, 1.0)
                else
                    d:SetSize(4, 4)
                    d:SetColorTexture(0.56, 0.86, 1.0, 0.9)
                end
                d:SetPoint("CENTER", f, "BOTTOMLEFT", x, y)
            end
        end
        f._points = pts

        -- 6. X-axis date/time labels (deduplicated; uses HH:MM on same day, MM/DD HHh on <= 52h micro-trend views)
        local xIndices = (n == 1) and { 1 } or ((n == 2) and { 1, 2 } or { 1, math.floor((n + 1) / 2), n })
        local spanSec = (n > 1) and (pts[n].sample.t - pts[1].sample.t) or 0
        local firstDay = AM.Core.FormatDateAxis(pts[1].sample.t)
        local lastDay = AM.Core.FormatDateAxis(pts[n].sample.t)
        local sameDay = (n > 1 and firstDay == lastDay)
        local shortSpan = (n > 1 and spanSec <= (52 * 3600))
        local seenLabels = {}
        for _, idx in ipairs(xIndices) do
            local p = pts[idx]
            local lblTxt
            if sameDay then
                lblTxt = date("%H:%M", p.sample.t)
            elseif shortSpan then
                lblTxt = date("%m/%d %Hh", p.sample.t)
            else
                lblTxt = AM.Core.FormatDateAxis(p.sample.t)
            end
            if lblTxt ~= "" and not seenLabels[lblTxt] then
                seenLabels[lblTxt] = true
                local xl = labelPool:Acquire()
                xl:ClearAllPoints()
                xl:SetPoint("TOP", f, "BOTTOMLEFT", p.x, PAD_BOTTOM - 5)
                xl:SetTextColor(0.50, 0.60, 0.70, 1)
                xl:SetText(lblTxt)
            end
        end

        -- Chart legend in top-left
        local leg = labelPool:Acquire()
        leg:ClearAllPoints()
        leg:SetPoint("TOPLEFT", f, "TOPLEFT", plotX0 + 4, -4)
        leg:SetTextColor(0.58, 0.70, 0.82, 0.9)
        leg:SetText("|cff38bdf8— Cheapest AH|r   |cfff59e0b— Typical|r   |cff64a8cc[=] Normal Range|r")
    end

    -- Hover crosshair snapping to nearest point (zero CPU when mouse is outside chart; zero GC on stationary point)
    local function hideCrosshair()
        f._lastHoverBest = nil
        if crossV:IsShown() then
            crossV:Hide()
            crossDot:Hide()
            tip:Hide()
        end
    end

    local function pointUnderCursor(self)
        local scale = self:GetEffectiveScale()
        local cx, cy = GetCursorPosition()
        local left, bottom = self:GetLeft(), self:GetBottom()
        if not left or not bottom then return nil end
        local x, y = cx / scale - left, cy / scale - bottom
        local best, bestDist = nil, 12 * 12
        for i = 1, #self._points do
            local p = self._points[i]
            local dx, dy = p.x - x, p.y - y
            local d = dx * dx + dy * dy
            if d <= bestDist then
                best, bestDist = p, d
            end
        end
        return best
    end

    local function onChartHoverUpdate(self)
        if not self:IsMouseOver() or #self._points == 0 then
            hideCrosshair()
            return
        end
        local scale = self:GetEffectiveScale()
        local cx = GetCursorPosition() / scale
        local left = self:GetLeft()
        if not left then return end
        local localX = cx - left

        local best = pointUnderCursor(self)
        if not best then
            local bestDist = math.huge
            for i = 1, #self._points do
                local p = self._points[i]
                local d = math.abs(p.x - localX)
                if d < bestDist then
                    bestDist = d
                    best = p
                end
            end
            if not best or bestDist > 48 then
                hideCrosshair()
                return
            end
        end
        if best == self._lastHoverBest and tip:IsShown() then
            return
        end
        self._lastHoverBest = best

        local h = self:GetHeight()
        crossV:SetStartPoint("BOTTOMLEFT", self, best.x, PAD_BOTTOM)
        crossV:SetEndPoint("BOTTOMLEFT", self, best.x, h - PAD_TOP)
        crossV:Show()

        crossDot:ClearAllPoints()
        crossDot:SetPoint("CENTER", self, "BOTTOMLEFT", best.x, best.y)
        crossDot:Show()

        local lines
        if best.kind == "LIQUIDITY" then
            local pt = best.point
            lines = {
                "|cfff59e0b" .. AM.Core.FormatDateAxis(pt.t) .. "|r",
                string.format("Liquid (Wallet): |cff38bdf8%.1f%%|r (%s)", best.wPct, AM.Core.FormatGold(pt.wallet, true)),
                string.format("Non-Liquid:      |cfff59e0b%.1f%%|r (%s)", best.nonLiqPct, AM.Core.FormatGold(best.nonLiqVal, true)),
                string.format("  Bags & Bank:   %.1f%% (%s)", best.aPct, AM.Core.FormatGold(pt.assets, true)),
                string.format("  Active AH:     %.1f%% (%s)", best.oPct, AM.Core.FormatGold(pt.orders, true)),
                "Total Empire:    " .. AM.Core.FormatGold(pt.total, true),
            }
        elseif best.kind == "NETWORTH" then
            local pt = best.point
            lines = {
                "|cfff59e0b" .. AM.Core.FormatDateAxis(pt.t) .. "|r",
                "Total:  |cff34d399" .. AM.Core.FormatGold(pt.total) .. "|r",
                "Wallet: |cff38bdf8" .. AM.Core.FormatGold(pt.wallet) .. "|r",
                "Assets: " .. AM.Core.FormatGold(pt.assets),
                "Orders: " .. AM.Core.FormatGold(pt.orders),
            }
        elseif best.kind == "CASHFLOW" then
            local b = best.bucket
            local ns = (b.net or 0) >= 0 and "+" or ""
            local cs = (b.cumNet or 0) >= 0 and "+" or ""
            lines = {
                "|cfff59e0b" .. AM.Core.FormatDateAxis(b.t) .. "|r",
                "Sales:   |cff34d399+" .. AM.Core.FormatGold(b.inflow) .. "|r",
                "Spent:   |cfff87171-" .. AM.Core.FormatGold(b.outflow) .. "|r",
                "Day Net: " .. ns .. AM.Core.FormatGold(b.net),
                "Cum Net: |cff38bdf8" .. cs .. AM.Core.FormatGold(b.cumNet) .. "|r",
            }
        else
            local s = best.sample
            local med = self._analysis and self._analysis.median
            local deltaStr = ""
            if med and med > 0 then
                local d = ((s.min - med) / med) * 100
                deltaStr = string.format(" (%s%.1f%% vs typical)", d >= 0 and "+" or "", d)
            end
            lines = {
                "|cfff59e0b" .. AM.Core.FormatTimeShort(s.t) .. "|r",
                (self._isIndex and ("Index: |cff38bdf8" .. string.format("%.1f", s.min) .. "|r" .. deltaStr) or ("Cheapest: |cff38bdf8" .. AM.Core.FormatGold(s.min) .. "|r" .. deltaStr)),
            }
            if not self._isIndex then
                if s.med and s.med ~= s.min then
                    table.insert(lines, "Mid Book: " .. AM.Core.FormatGold(s.med))
                end
                table.insert(lines, "Listed: " .. AM.Core.FormatQty(s.qty) .. (s.top5Qty and (" (" .. AM.Core.FormatQty(s.top5Qty) .. " near floor)") or ""))
                if self._pointRemoveHandler and AM.settings and AM.settings.chartPointDelete == true then
                    table.insert(lines, "Right-click the point to remove")
                end
            end
        end
        tipText:SetText(table.concat(lines, "\n"))
        local tw = math.max(140, tipText:GetStringWidth() + 16)
        local th = tipText:GetStringHeight() + 12
        tip:SetSize(tw, th)
        tip:ClearAllPoints()
        local placeRight = (best.x + tw + 16) < (self:GetWidth() - PAD_RIGHT)
        if placeRight then
            tip:SetPoint("LEFT", self, "BOTTOMLEFT", best.x + 10, math.min(h - th * 0.6 - 8, math.max(PAD_BOTTOM + th * 0.6, best.y)))
        else
            tip:SetPoint("RIGHT", self, "BOTTOMLEFT", best.x - 10, math.min(h - th * 0.6 - 8, math.max(PAD_BOTTOM + th * 0.6, best.y)))
        end
        tip:Show()
    end

    f:SetScript("OnEnter", function(self)
        self:SetScript("OnUpdate", onChartHoverUpdate)
    end)
    f:SetScript("OnLeave", function(self)
        self:SetScript("OnUpdate", nil)
        hideCrosshair()
    end)
    f:SetScript("OnHide", function(self)
        self:SetScript("OnUpdate", nil)
        hideCrosshair()
    end)

    f:SetScript("OnMouseUp", function(self, button)
        if button ~= "RightButton" or not self._pointRemoveHandler or not AM.settings
            or AM.settings.chartPointDelete ~= true or self._isIndex
            or self._cashflow or self._networth or self._liquidity then return end
        local point = pointUnderCursor(self)
        if point and point.sample then self._pointRemoveHandler(point.sample) end
    end)

    f:SetScript("OnSizeChanged", function(self)
        self:Redraw()
    end)

    return f
end
