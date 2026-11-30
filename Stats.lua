local _, AM = ...

AM.Stats = {}
local Stats = AM.Stats

local WEEKDAYS = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
local TOD_LABELS = { "Night", "Morn", "Aftn", "Prime" } -- 00-05, 06-11, 12-17, 18-23 local time

-- Linear-interpolated quantile on a sorted numeric array
function Stats.Quantile(sorted, q)
    local n = #sorted
    if n == 0 then return nil end
    if n == 1 then return sorted[1] end
    local pos = 1 + (n - 1) * q
    local lo = math.floor(pos)
    local hi = math.ceil(pos)
    if lo == hi then return sorted[lo] end
    local frac = pos - lo
    return sorted[lo] + (sorted[hi] - sorted[lo]) * frac
end

-- Filter snapshots to horizonDays (0 = all)
function Stats.SliceHorizon(samples, horizonDays)
    if not samples or #samples == 0 then return {} end
    if not horizonDays or horizonDays <= 0 then
        return samples
    end
    local cutoff = time() - (horizonDays * 86400)
    local out = {}
    for i = 1, #samples do
        if samples[i].t >= cutoff then
            table.insert(out, samples[i])
        end
    end
    -- If horizon window is empty but older history exists, fall back to full history
    if #out == 0 then
        return samples
    end
    return out
end

-- Analyze a commodity's historical snapshots and emit an honest Sell Barometer verdict
function Stats.Analyze(samples, horizonDays, minSamples)
    minSamples = minSamples or 5
    local res = {
        n = 0,
        nTotal = samples and #samples or 0,
        verdict = "CALIBRATING",
        verdictCode = "CAL",
        color = { 0.58, 0.64, 0.72 }, -- neutral slate
        receipt = "No scans recorded yet. Visit the Auction House to log your first point.",
        current = nil,
        median = nil,
        p10 = nil,
        p25 = nil,
        p75 = nil,
        p90 = nil,
        iqr = nil,
        deltaPct = nil,
        percentile = nil,
        zScore = nil,
        supplyCur = nil,
        supplyMed = nil,
        supplyRatio = nil,
        volPct = nil,
        liquidity = "THIN",
        isBait = false,
        safeListPrice = nil,
        bestDay = nil,
        bestDayDelta = nil,
        worstDay = nil,
        worstDayDelta = nil,
        distinctDays = 0,
        bestTod = nil,
        bestTodDelta = nil,
        worstTod = nil,
        worstTodDelta = nil,
        todQualified = 0,
        windowSamples = {},
    }

    if not samples or #samples == 0 then
        return res
    end

    local win = Stats.SliceHorizon(samples, horizonDays)
    res.windowSamples = win
    res.n = #win

    local latest = win[#win]
    res.current = latest.min
    res.supplyCur = latest.qty
    res.latest = latest

    local prices = {}
    local qtys = {}
    local sumP = 0
    for i = 1, #win do
        local p = win[i].min
        if type(p) == "number" and p > 0 then
            table.insert(prices, p)
            sumP = sumP + p
        end
        local q = win[i].qty
        if type(q) == "number" and q > 0 then
            table.insert(qtys, q)
        end
    end

    if #prices == 0 then
        return res
    end

    table.sort(prices)
    table.sort(qtys)

    res.p10 = Stats.Quantile(prices, 0.10)
    res.p25 = Stats.Quantile(prices, 0.25)
    res.median = Stats.Quantile(prices, 0.50)
    res.p75 = Stats.Quantile(prices, 0.75)
    res.p90 = Stats.Quantile(prices, 0.90)
    res.iqr = (res.p75 or 0) - (res.p25 or 0)
    res.minPrice = prices[1]
    res.maxPrice = prices[#prices]

    local mean = sumP / #prices
    local varSum = 0
    for i = 1, #prices do
        local d = prices[i] - mean
        varSum = varSum + d * d
    end
    local sd = (#prices > 1) and math.sqrt(varSum / (#prices - 1)) or 0
    res.mean = mean
    res.stddev = sd

    if res.median and res.median > 0 and res.current then
        res.deltaPct = ((res.current - res.median) / res.median) * 100
        res.volPct = ((res.iqr or 0) / res.median) * 100
    end
    local curQ = res.supplyCur or 0
    local curL = (latest and latest.listings) or 0
    if curQ >= 200 or curL >= 20 then
        res.liquidity = "HIGH"
    elseif curQ >= 25 or curL >= 5 then
        res.liquidity = "MED"
    else
        res.liquidity = "THIN"
    end
    local bookP25 = latest and latest.p25
    local top5 = latest and latest.top5Qty
    if res.current and bookP25 and bookP25 > 0 and res.current < (bookP25 * 0.72) then
        if (not top5) or (curQ > 0 and (top5 / curQ) <= 0.08) or (top5 <= 5) then
            res.isBait = true
            res.safeListPrice = bookP25
        end
    end
    if not res.safeListPrice then
        res.safeListPrice = res.current
    end
    if sd > 0 and res.current then
        res.zScore = (res.current - mean) / sd
    else
        res.zScore = 0
    end

    -- Empirical percentile rank of current price in window
    if res.current then
        local below, equal = 0, 0
        for i = 1, #prices do
            if prices[i] < res.current then
                below = below + 1
            elseif prices[i] == res.current then
                equal = equal + 1
            end
        end
        res.percentile = math.floor(((below + 0.5 * equal) / #prices) * 100 + 0.5)
    end

    -- Supply pressure (current AH quantity vs historical median quantity)
    if #qtys > 0 then
        res.supplyMed = Stats.Quantile(qtys, 0.50)
        if res.supplyMed and res.supplyMed > 0 and res.supplyCur then
            res.supplyRatio = res.supplyCur / res.supplyMed
        end
    end

    -- Day-of-week & Time-of-day patterns across ALL history
    local byWday = {}
    local byTod = {}
    local distinctDays = 0
    local allPrices = {}
    for i = 1, #samples do
        local s = samples[i]
        if s.t and s.min and s.min > 0 then
            local wd = tonumber(date("%w", s.t)) + 1 -- 1=Sun..7=Sat
            if not byWday[wd] then
                byWday[wd] = { sum = 0, n = 0 }
                distinctDays = distinctDays + 1
            end
            byWday[wd].sum = byWday[wd].sum + s.min
            byWday[wd].n = byWday[wd].n + 1

            local hr = tonumber(date("%H", s.t)) or 0
            local tod = math.floor(hr / 6) + 1 -- 1=Night, 2=Morn, 3=Aftn, 4=Prime
            if not byTod[tod] then
                byTod[tod] = { sum = 0, n = 0 }
            end
            byTod[tod].sum = byTod[tod].sum + s.min
            byTod[tod].n = byTod[tod].n + 1

            table.insert(allPrices, s.min)
        end
    end
    res.distinctDays = distinctDays

    local qualTods = 0
    for _, info in pairs(byTod) do
        if info.n >= 2 then qualTods = qualTods + 1 end
    end
    res.todQualified = qualTods

    if #allPrices >= 6 then
        table.sort(allPrices)
        local overallMed = Stats.Quantile(allPrices, 0.50)
        if overallMed and overallMed > 0 then
            if distinctDays >= 4 and #allPrices >= 8 then
                local bestD, bestV = nil, -1e9
                local worstD, worstV = nil, 1e9
                for wd, info in pairs(byWday) do
                    local avg = info.sum / info.n
                    local delta = ((avg - overallMed) / overallMed) * 100
                    if delta > bestV then bestV = delta; bestD = WEEKDAYS[wd] end
                    if delta < worstV then worstV = delta; worstD = WEEKDAYS[wd] end
                end
                res.bestDay = bestD
                res.bestDayDelta = bestV
                res.worstDay = worstD
                res.worstDayDelta = worstV
            end
            if qualTods >= 2 then
                local bestT, bestTV = nil, -1e9
                local worstT, worstTV = nil, 1e9
                for tod, info in pairs(byTod) do
                    if info.n >= 2 then
                        local avg = info.sum / info.n
                        local delta = ((avg - overallMed) / overallMed) * 100
                        if delta > bestTV then bestTV = delta; bestT = TOD_LABELS[tod] end
                        if delta < worstTV then worstTV = delta; worstT = TOD_LABELS[tod] end
                    end
                end
                res.bestTod = bestT
                res.bestTodDelta = bestTV
                res.worstTod = worstT
                res.worstTodDelta = worstTV
            end
        end
    end

    -- Smart Target Buy Price (P25 of window, fallback to median)
    res.buyTarget = (res.p25 and res.p25 > 0) and math.floor(res.p25 + 0.5) or (res.median and math.floor(res.median + 0.5) or nil)

    -- Honest Sell & Buy Barometer verdicts (never calls weather on thin data)
    if #prices < minSamples then
        local rem = minSamples - #prices
        res.verdict = "CALIBRATING"
        res.verdictCode = "CAL"
        res.color = { 0.58, 0.64, 0.72 }
        res.buyVerdict = "CALIBRATING"
        res.buyCode = "CAL"
        res.buyColor = { 0.58, 0.64, 0.72 }
        res.receipt = string.format(
            "Learning (%d/%d scans) — need %d more AH visit%s before calling the market.",
            #prices, minSamples, rem, rem == 1 and "" or "s"
        )
        return res
    end

    local pct = res.percentile or 50
    local delta = res.deltaPct or 0
    local sr = res.supplyRatio
    local supplyTag = ""
    if sr then
        if sr <= 0.75 then
            supplyTag = string.format(" · Supply %.2fx (scarce)", sr)
        elseif sr >= 1.35 then
            supplyTag = string.format(" · Supply %.2fx (flooded)", sr)
        else
            supplyTag = string.format(" · Supply %.2fx", sr)
        end
    end

    local horizonLabel = (horizonDays and horizonDays > 0) and (horizonDays .. "d") or "all-time"
    local sign = delta >= 0 and "+" or ""

    if (pct >= 75 or delta >= 12) and (not sr or sr < 1.6) then
        res.verdict = "FAVORABLE — SELL"
        res.verdictCode = "SELL"
        res.color = { 0.20, 0.83, 0.60 } -- EVE emerald/cyan
        res.receipt = string.format(
            "Rank %d/100 · %s%.1f%% vs %s typical%s · %d scans",
            pct, sign, delta, horizonLabel, supplyTag, #prices
        )
    elseif pct <= 25 or delta <= -12 then
        res.verdict = "DEPRESSED — HOLD"
        res.verdictCode = "HOLD"
        res.color = { 0.96, 0.36, 0.36 } -- muted warning red
        res.receipt = string.format(
            "Rank %d/100 · %s%.1f%% vs %s typical%s · %d scans",
            pct, sign, delta, horizonLabel, supplyTag, #prices
        )
    else
        res.verdict = "NEUTRAL — NORMAL"
        res.verdictCode = "NEUT"
        res.color = { 0.96, 0.62, 0.04 } -- EVE amber
        res.receipt = string.format(
            "Rank %d/100 · %s%.1f%% vs %s typical (normal range)%s · %d scans",
            pct, sign, delta, horizonLabel, supplyTag, #prices
        )
    end

    -- Informed Buyer Advice (BUY / FLAT / WAIT)
    if (pct <= 25 or delta <= -10) and (not sr or sr >= 0.65) then
        res.buyVerdict = "NOW IS A GOOD TIME TO BUY"
        res.buyCode = "BUY"
        res.buyColor = { 0.20, 0.83, 0.60 }
    elseif pct >= 72 or delta >= 12 then
        res.buyVerdict = "HOLD OFF — OVERPRICED"
        res.buyCode = "WAIT"
        res.buyColor = { 0.96, 0.36, 0.36 }
    else
        res.buyVerdict = "FLAT — FAIR PRICE"
        res.buyCode = "FLAT"
        res.buyColor = { 0.96, 0.62, 0.04 }
    end

    return res
end

-- Rolling median for any itemID (prefers watchlist history, falls back to realmStats from FULL AH)
function Stats.GetRollingMedian(itemID)
    if not AM.region or not itemID then return nil, 0 end
    local hist = AM.region.history and AM.region.history[itemID]
    if hist and #hist >= 2 then
        local vals = {}
        local startIdx = math.max(1, #hist - 23)
        for i = startIdx, #hist do
            local pt = hist[i]
            if pt and pt.min and pt.min > 0 then table.insert(vals, pt.min) end
        end
        if #vals >= 2 then
            table.sort(vals)
            return math.floor(Stats.Quantile(vals, 0.5) + 0.5), #vals, vals[1], vals[#vals]
        end
    end
    local st = AM.region.realmStats and AM.region.realmStats[itemID]
    if st and type(st.p) == "table" and #st.p >= 2 then
        local vals = {}
        for i = 1, #st.p do
            if st.p[i] and st.p[i] > 0 then table.insert(vals, st.p[i]) end
        end
        if #vals >= 2 then
            table.sort(vals)
            return math.floor(Stats.Quantile(vals, 0.5) + 0.5), #vals, vals[1], vals[#vals]
        end
    end
    return nil, 0, nil, nil
end

local function computeFront(rec, st)
    if not rec or not st or not st.prevMin or st.prevMin <= 0 then
        return nil, nil, "STEADY"
    end
    local pDelta = ((rec.min - st.prevMin) / st.prevMin) * 100
    local qDelta = nil
    if st.prevQty and st.prevQty > 0 and rec.qty then
        qDelta = ((rec.qty - st.prevQty) / st.prevQty) * 100
    end
    local tag = "STEADY"
    if pDelta >= 10 and (qDelta == nil or qDelta <= -10) then
        tag = "SURGE"
    elseif qDelta and qDelta <= -20 then
        tag = "DRAIN"
    elseif pDelta <= -10 and (qDelta and qDelta >= 25) then
        tag = "FLOOD"
    end
    return pDelta, qDelta, tag
end

-- Unified market summary for Tooltips, Sell, Radar, and Analytics
function Stats.GetItemMarketSummary(itemID)
    if not AM.region or not itemID then return nil end
    local curPrice, rec = AM.Core.GetBestKnownPrice(itemID)
    local med, n, histLow, histHigh = Stats.GetRollingMedian(itemID)
    local _, _, _, _, _, _, _, _, _, _, vendorPrice = AM.Core.GetItemInfo(itemID)
    vendorPrice = vendorPrice or 0
    local deltaPct = nil
    if curPrice and med and med > 0 then
        deltaPct = ((curPrice - med) / med) * 100
    end
    local vendorFlipProfit = 0
    if curPrice and curPrice > 0 and vendorPrice > curPrice then
        vendorFlipProfit = vendorPrice - curPrice
    end
    local estDeposit = math.floor(vendorPrice * 0.15)
    local isVendorFloor = (curPrice ~= nil and vendorPrice > 0 and math.floor(curPrice * 0.95 - estDeposit) <= vendorPrice)
    local rRec = AM.region.realmLatest and AM.region.realmLatest[itemID]
    local rSt = AM.region.realmStats and AM.region.realmStats[itemID]
    local pDelta, qDelta, frontTag = computeFront(rRec or rec, rSt)
    return {
        min = curPrice,
        secondMin = rRec and rRec.secondMin or nil,
        qty = (rec and rec.qty) or (rRec and rRec.qty) or 0,
        listings = (rec and rec.listings) or (rRec and rRec.listings) or 0,
        median = med,
        histLow = histLow,
        histHigh = histHigh,
        samples = n,
        deltaPct = deltaPct,
        vendorPrice = vendorPrice,
        vendorFlipProfit = vendorFlipProfit,
        isVendorFloor = isVendorFloor,
        priceDeltaPct = pDelta,
        qtyDeltaPct = qDelta,
        frontTag = frontTag,
    }
end

-- Vendor-floor, bait-skip, and min-floor-guard evaluation for a sellable bag item
function Stats.EvaluateSell(item, analysis, skipBait, minFloorPct)
    local curPrice = AM.Core.GetBestKnownPrice(item.id)
    local listPrice = curPrice
    local isBait = analysis and analysis.isBait or false
    if skipBait and isBait and analysis and analysis.safeListPrice then
        listPrice = analysis.safeListPrice
    end

    local rollingMed, medSamples = Stats.GetRollingMedian(item.id)
    if analysis and analysis.median and analysis.n >= 2 then
        rollingMed = analysis.median
        medSamples = analysis.n
    end

    minFloorPct = minFloorPct or 0
    local belowFloor = false
    local floorPrice = nil
    if minFloorPct > 0 and listPrice and rollingMed and rollingMed > 0 and medSamples >= 2 then
        floorPrice = math.floor(rollingMed * (minFloorPct / 100) + 0.5)
        if listPrice < floorPrice then
            belowFloor = true
            listPrice = floorPrice
        end
    end

    local vendor = item.sellPrice or 0
    local estDeposit = math.floor(vendor * 0.15)
    local netProceeds = listPrice and math.floor(listPrice * 0.95 - estDeposit) or nil
    local vendorFloor = (netProceeds ~= nil and vendor > 0 and netProceeds <= vendor)

    local trendIcon = "·"
    local trendColor = { 0.58, 0.64, 0.72 }
    local trendText = "CAL"
    local d = nil
    if analysis and analysis.n >= 2 and analysis.deltaPct then
        d = analysis.deltaPct
    elseif curPrice and rollingMed and rollingMed > 0 and medSamples >= 2 then
        d = ((curPrice - rollingMed) / rollingMed) * 100
    end
    if d ~= nil then
        if d >= 8 then
            trendIcon = "▲"
            trendColor = { 0.20, 0.83, 0.60 }
            trendText = string.format("+%.0f%%", d)
        elseif d <= -8 then
            trendIcon = "▼"
            trendColor = { 0.96, 0.36, 0.36 }
            trendText = string.format("%.0f%%", d)
        else
            trendIcon = "●"
            trendColor = { 0.96, 0.62, 0.04 }
            trendText = string.format("%+.0f%%", d)
        end
    end

    return {
        curPrice = curPrice,
        listPrice = listPrice,
        rollingMed = rollingMed,
        floorPrice = floorPrice,
        belowFloor = belowFloor,
        isBait = isBait,
        vendorFloor = vendorFloor,
        netProceeds = netProceeds,
        deltaPct = d,
        trendIcon = trendIcon,
        trendColor = trendColor,
        trendText = trendText,
    }
end

-- Aggregate account-wide Ledger transactions for KPI cards & EVE cashflow chart
function Stats.AnalyzeLedger(txs, horizonDays, charFilter)
    local cutoff = (horizonDays and horizonDays > 0) and (time() - horizonDays * 86400) or 0
    local grossSales, totalSpent, totalCut, netProfit = 0, 0, 0, 0
    local saleCount, buyCount = 0, 0
    local filtered = {}
    local byDay = {}

    if type(txs) == "table" then
        for i = 1, #txs do
            local tx = txs[i]
            if tx and (tx.t or 0) >= cutoff then
                if (not charFilter) or charFilter == "ALL" or tx.char == charFilter then
                    table.insert(filtered, tx)
                    local dayKey = math.floor((tx.t or 0) / 86400) * 86400
                    local b = byDay[dayKey]
                    if not b then
                        b = { t = dayKey, inflow = 0, outflow = 0, net = 0 }
                        byDay[dayKey] = b
                    end
                    if tx.kind == "SALE" then
                        grossSales = grossSales + (tx.gross or 0)
                        totalCut = totalCut + (tx.cut or 0)
                        local n = tx.net or ((tx.gross or 0) - (tx.cut or 0))
                        netProfit = netProfit + n
                        b.inflow = b.inflow + n
                        b.net = b.net + n
                        saleCount = saleCount + 1
                    else
                        local g = tx.gross or 0
                        totalSpent = totalSpent + g
                        netProfit = netProfit - g
                        b.outflow = b.outflow + g
                        b.net = b.net - g
                        buyCount = buyCount + 1
                    end
                end
            end
        end
    end

    local buckets = {}
    for _, b in pairs(byDay) do table.insert(buckets, b) end
    table.sort(buckets, function(a, b) return a.t < b.t end)
    local cum = 0
    for _, b in ipairs(buckets) do
        cum = cum + b.net
        b.cumNet = cum
    end

    return {
        grossSales = grossSales,
        totalSpent = totalSpent,
        totalCut = totalCut,
        netProfit = netProfit,
        saleCount = saleCount,
        buyCount = buyCount,
        txs = filtered,
        buckets = buckets,
    }
end

-- Friendly labels for WoW inventory equip slot tokens
local SLOT_LABELS = {
    INVTYPE_HEAD = "Head",
    INVTYPE_NECK = "Neck",
    INVTYPE_SHOULDER = "Shoulder",
    INVTYPE_CLOAK = "Back",
    INVTYPE_CHEST = "Chest",
    INVTYPE_ROBE = "Chest",
    INVTYPE_WRIST = "Wrist",
    INVTYPE_HAND = "Hands",
    INVTYPE_WAIST = "Waist",
    INVTYPE_LEGS = "Legs",
    INVTYPE_FEET = "Feet",
    INVTYPE_FINGER = "Finger",
    INVTYPE_TRINKET = "Trinket",
    INVTYPE_SHIELD = "Shield",
    INVTYPE_HOLDABLE = "Off-Hand",
}

local function getItemInstant(itemID)
    if C_Item and C_Item.GetItemInfoInstant then
        return C_Item.GetItemInfoInstant(itemID)
    elseif GetItemInfoInstant then
        return GetItemInfoInstant(itemID)
    end
    return nil
end

-- Transform Full-AH realmLatest into ranked high-value items by category lens:
-- lens: "COMMODITIES" | "WEAPONS" | "ARMOR_TYPE" | "ARMOR_SLOT"
-- subFilter: "ALL" or specific subcategory label
-- sortBy: "PRICE" | "CAP" | "QTY"
-- minListings: 2 (filters 1-of-1 troll buyouts) or 1 (all)
function Stats.BuildAnalytics(realmLatest, lens, subFilter, sortBy, minListings, realmStats)
    local out = {
        items = {},
        subcats = {}, -- sorted list of { name, count, totalCap, maxPrice }
        totalScanned = 0,
        matchedCount = 0,
    }
    if type(realmLatest) ~= "table" then return out end

    minListings = minListings or 2
    subFilter = subFilter or "ALL"
    sortBy = sortBy or "PRICE"

    local subMap = {}
    local rows = {}

    for itemID, rec in pairs(realmLatest) do
        out.totalScanned = out.totalScanned + 1
        if type(rec) == "table" and rec.min and rec.min > 0 then
            local listings = rec.listings or 1
            if listings >= minListings then
                local _, itemType, itemSubType, equipLoc, icon, classID = getItemInstant(itemID)
                local matchLens = false
                local subKey = nil

                if lens == "COMMODITIES" then
                    -- Tradegoods (7), Consumable (0), Gem (3), Recipe (9)
                    if classID == 7 or classID == 0 or classID == 3 or classID == 9 then
                        matchLens = true
                        subKey = (itemSubType and itemSubType ~= "") and itemSubType or (itemType or "Other")
                    end
                elseif lens == "WEAPONS" then
                    if classID == 2 then
                        matchLens = true
                        subKey = (itemSubType and itemSubType ~= "") and itemSubType or "Weapon"
                    end
                elseif lens == "ARMOR_TYPE" then
                    if classID == 4 then
                        matchLens = true
                        subKey = (itemSubType and itemSubType ~= "") and itemSubType or "Armor"
                    end
                elseif lens == "ARMOR_SLOT" then
                    if classID == 4 then
                        local sl = equipLoc and SLOT_LABELS[equipLoc]
                        if sl then
                            matchLens = true
                            subKey = sl
                        end
                    end
                end

                if matchLens and subKey then
                    local qty = rec.qty or 1
                    local cap = rec.min * qty
                    local sm = subMap[subKey]
                    if not sm then
                        sm = { name = subKey, count = 0, totalCap = 0, maxPrice = 0 }
                        subMap[subKey] = sm
                    end
                    sm.count = sm.count + 1
                    sm.totalCap = sm.totalCap + cap
                    if rec.min > sm.maxPrice then sm.maxPrice = rec.min end

                    if subFilter == "ALL" or subFilter == subKey then
                        local st = realmStats and realmStats[itemID]
                        local pDelta, qDelta, frontTag = computeFront(rec, st)
                        local moverScore = (pDelta or 0) - ((qDelta or 0) * 0.4)
                        table.insert(rows, {
                            id = itemID,
                            icon = icon,
                            sub = subKey,
                            min = rec.min,
                            qty = qty,
                            listings = listings,
                            cap = cap,
                            cachedName = rec.name,
                            priceDeltaPct = pDelta,
                            qtyDeltaPct = qDelta,
                            frontTag = frontTag,
                            moverScore = moverScore,
                        })
                    end
                end
            end
        end
    end

    for _, sm in pairs(subMap) do
        table.insert(out.subcats, sm)
    end
    table.sort(out.subcats, function(a, b)
        if a.totalCap ~= b.totalCap then return a.totalCap > b.totalCap end
        return a.name < b.name
    end)

    table.sort(rows, function(a, b)
        if sortBy == "CAP" then
            if a.cap ~= b.cap then return a.cap > b.cap end
            return a.min > b.min
        elseif sortBy == "QTY" then
            if a.qty ~= b.qty then return a.qty > b.qty end
            return a.min > b.min
        elseif sortBy == "MOVERS" then
            if a.moverScore ~= b.moverScore then return a.moverScore > b.moverScore end
            return a.cap > b.cap
        else
            if a.min ~= b.min then return a.min > b.min end
            return a.cap > b.cap
        end
    end)

    out.matchedCount = #rows
    -- Populate display names for top 60 rows only (keeps frame time instant)
    local limit = math.min(#rows, 60)
    for i = 1, limit do
        local r = rows[i]
        local name, _, quality, _, _, _, _, _, _, ic = AM.Core.GetItemInfo(r.id)
        r.name = name or r.cachedName or ("Item #" .. r.id)
        if not name and C_Item and C_Item.RequestLoadItemDataByID then
            pcall(C_Item.RequestLoadItemDataByID, r.id)
        end
        r.quality = quality or 1
        r.icon = ic or r.icon or AM.Core.GetItemIcon(r.id)
        out.items[i] = r
    end

    return out
end

-- Cross-check held cross-character inventory (bags + bank), target-price alerts, and watchlist against live AH spikes/dips
function Stats.GetActionableWeather(sellThresholdPct, buyThresholdPct)
    local sellAlerts = {}
    local buyAlerts = {}
    local dealAlerts = {}
    sellThresholdPct = sellThresholdPct or 15
    buyThresholdPct = buyThresholdPct or -15
    if not AM.region then
        return { sellAlerts = sellAlerts, buyAlerts = buyAlerts, dealAlerts = dealAlerts, sellThreshold = sellThresholdPct, buyThreshold = buyThresholdPct }
    end

    local ignored = (AM.settings and AM.settings.ignoredSell) or {}
    local isUtil = AM.Logistics and AM.Logistics.IsProtectedUtilityItem

    -- 1. Held items across all characters' bags & banks currently spiking above rolling median
    local held = {}
    if type(AM.region.assets) == "table" then
        for charName, data in pairs(AM.region.assets) do
            local function collect(tbl, locTag)
                if type(tbl) ~= "table" then return end
                for itemID, qty in pairs(tbl) do
                    if qty and qty > 0 and (not ignored[itemID]) and (not (isUtil and isUtil(itemID))) then
                        local rec = held[itemID]
                        if not rec then
                            rec = { id = itemID, totalQty = 0, locs = {} }
                            held[itemID] = rec
                        end
                        rec.totalQty = rec.totalQty + qty
                        local k = charName .. " " .. locTag
                        rec.locs[k] = (rec.locs[k] or 0) + qty
                    end
                end
            end
            collect(data.bags, "Bag")
            collect(data.bank, "Bank")
        end
    end

    for itemID, rec in pairs(held) do
        local name, _, quality = AM.Core.GetItemInfo(itemID)
        if (quality or 1) >= 1 then
            local sum = Stats.GetItemMarketSummary(itemID)
            if sum and (sum.samples or 0) >= 2 and sum.min and sum.median and sum.median > 0
                and sum.deltaPct and sum.deltaPct >= sellThresholdPct and not sum.isVendorFloor then
                local locParts = {}
                for k, q in pairs(rec.locs) do
                    table.insert(locParts, k .. ":" .. q)
                end
                table.sort(locParts)
                local gainAboveMed = math.floor((sum.min - sum.median) * rec.totalQty * 0.95 + 0.5)
                table.insert(sellAlerts, {
                    id = itemID,
                    name = name or (AM.region.realmLatest and AM.region.realmLatest[itemID] and AM.region.realmLatest[itemID].name) or ("Item #" .. itemID),
                    qty = rec.totalQty,
                    where = table.concat(locParts, ", "),
                    deltaPct = sum.deltaPct,
                    min = sum.min,
                    median = sum.median,
                    gainAboveMed = gainAboveMed,
                    frontTag = sum.frontTag,
                })
            end
        end
    end
    table.sort(sellAlerts, function(a, b)
        if a.gainAboveMed ~= b.gainAboveMed then return a.gainAboveMed > b.gainAboveMed end
        return a.deltaPct > b.deltaPct
    end)

    -- 2. Watchlisted items currently on sale below rolling median + custom Target-Price Deal Hits
    if type(AM.region.watchlist) == "table" then
        for itemID, entry in pairs(AM.region.watchlist) do
            local sum = Stats.GetItemMarketSummary(itemID)
            local itemName = (entry and entry.name) or AM.Core.GetItemInfo(itemID) or ("Item #" .. itemID)
            local effTarget, tgtLabel = AM.Core.GetEffectiveWatchTarget(entry, sum and sum.median)
            if effTarget and effTarget > 0 and sum and sum.min and sum.min > 0 and sum.min <= effTarget then
                local savings = effTarget - sum.min
                local belowPct = (savings / effTarget) * 100
                table.insert(dealAlerts, {
                    id = itemID,
                    name = itemName,
                    min = sum.min,
                    targetBuy = effTarget,
                    targetLabel = tgtLabel,
                    targetPct = entry and entry.targetPct or nil,
                    savings = savings,
                    belowPct = belowPct,
                    qty = sum.qty or 0,
                    listings = sum.listings or 1,
                })
            end
            if sum and (sum.samples or 0) >= 2 and sum.min and sum.median and sum.median > 0
                and sum.deltaPct and sum.deltaPct <= buyThresholdPct then
                table.insert(buyAlerts, {
                    id = itemID,
                    name = itemName,
                    deltaPct = sum.deltaPct,
                    min = sum.min,
                    median = sum.median,
                    qty = sum.qty or 0,
                    frontTag = sum.frontTag,
                })
            end
        end
    end
    table.sort(dealAlerts, function(a, b)
        if a.belowPct ~= b.belowPct then return a.belowPct > b.belowPct end
        return a.min < b.min
    end)
    table.sort(buyAlerts, function(a, b)
        if a.deltaPct ~= b.deltaPct then return a.deltaPct < b.deltaPct end
        return a.min < b.min
    end)

    return {
        sellAlerts = sellAlerts,
        buyAlerts = buyAlerts,
        dealAlerts = dealAlerts,
        sellThreshold = sellThresholdPct,
        buyThreshold = buyThresholdPct,
    }
end

-- =========================================================================
-- MARKET FLIPPER (Deep-Book Overflooded Mean-Reversion Deal Finder)
-- 1) Real market book depth (multi-listing, real volume, anti-1-off-bait guard)
-- 2) Significantly below rolling median due to supply flooding
-- 3) Statistically proven historical rebounds (anti-falling-knife check)
-- =========================================================================
function Stats.GetFlipperOpportunities(opts)
    local out = {}
    if not AM.region or type(AM.region.realmLatest) ~= "table" or type(AM.region.realmStats) ~= "table" then
        return out
    end
    opts = opts or {}
    local matsOnly       = (opts.matsOnly ~= false)
    local requireFlood   = (opts.requireFlood ~= false)
    local minDiscountPct = opts.minDiscountPct or -15
    local minListings    = opts.minListings or 5
    local minQty         = opts.minQty or 20
    local minSamples     = opts.minSamples or 5

    local rl = AM.region.realmLatest
    local rs = AM.region.realmStats

    for itemID, rec in pairs(rl) do
        if type(itemID) == "number" and type(rec) == "table" then
            local cur = rec.min or 0
            local qty = rec.qty or 0
            local listings = rec.listings or 0
            if cur >= 30 and qty >= minQty and listings >= minListings then
                -- Optional commodity/mats filter (excludes non-stackable skill-up armor/weapons)
                local passMats = true
                if matsOnly then
                    local classID = nil
                    if C_Item and C_Item.GetItemInfoInstant then
                        _, _, _, _, _, classID = C_Item.GetItemInfoInstant(itemID)
                    elseif GetItemInfoInstant then
                        _, _, _, _, _, classID = GetItemInfoInstant(itemID)
                    end
                    if classID == 2 or classID == 4 then
                        passMats = false
                    elseif qty <= listings then
                        local _, _, _, _, _, _, _, maxStack = AM.Core.GetItemInfo(itemID)
                        if type(maxStack) == "number" and maxStack <= 1 then
                            passMats = false
                        end
                    end
                end

                local st = passMats and rs[itemID] or nil
                if type(st) == "table" and type(st.p) == "table" and #st.p >= minSamples then
                    local prices = {}
                    local sorted = {}
                    for i = 1, #st.p do
                        local pv = st.p[i]
                        if type(pv) == "number" and pv > 0 then
                            table.insert(prices, pv)
                            table.insert(sorted, pv)
                        end
                    end

                    if #prices >= minSamples then
                        table.sort(sorted)
                        local med = Stats.Quantile(sorted, 0.50)
                        if med and med >= 50 then
                            -- Condition 1b: Anti-1-off-bait guard (second cheapest listing must also sit <= -10% vs median)
                            local secondOk = (not rec.secondMin) or (rec.secondMin <= 0) or (rec.secondMin <= med * 0.90)
                            local deltaPct = ((cur - med) / med) * 100
                            local netSell = math.floor(med * 0.95 + 0.5)
                            local netGain = netSell - cur
                            local netRoiPct = (netGain / cur) * 100

                            if secondOk and deltaPct <= minDiscountPct and netRoiPct >= 10 then
                                -- Condition 2: Supply flood ratio (current qty vs rolling median qty)
                                local supplyMult = nil
                                if type(st.q) == "table" and #st.q >= 3 then
                                    local qs = {}
                                    for i = 1, #st.q do
                                        local qv = st.q[i]
                                        if type(qv) == "number" and qv > 0 then table.insert(qs, qv) end
                                    end
                                    if #qs >= 3 then
                                        table.sort(qs)
                                        local medQ = Stats.Quantile(qs, 0.50)
                                        if medQ and medQ > 0 then
                                            supplyMult = qty / medQ
                                        end
                                    end
                                end

                                local passFlood = (not requireFlood) or (supplyMult == nil) or (supplyMult >= 1.15)
                                if passFlood then
                                    -- Condition 3: Proven historical dip -> rebound cycles + anti-falling-knife recency
                                    local dips, rebounds = 0, 0
                                    local inDip = false
                                    local atOrAboveMed = 0
                                    local lastGoodIdx = 0
                                    for i = 1, #prices do
                                        local pv = prices[i]
                                        if pv >= med * 0.98 then
                                            atOrAboveMed = atOrAboveMed + 1
                                            lastGoodIdx = i
                                            if inDip and i < #prices then
                                                rebounds = rebounds + 1
                                                inDip = false
                                            end
                                        elseif pv <= med * 0.94 and i < #prices then
                                            if not inDip then
                                                dips = dips + 1
                                                inDip = true
                                            end
                                        end
                                    end

                                    local recencyOk = (lastGoodIdx >= math.floor(#prices * 0.35))
                                    if rebounds >= 1 and atOrAboveMed >= 3 and recencyOk then
                                        local bounceRate = (rebounds / math.max(1, dips)) * 100
                                        local conf = (rebounds >= 2 and bounceRate >= 60) and "HIGH" or "MED"
                                        local nm = rec.name
                                        local ic = nil
                                        if (not nm or nm == "") and AM.Core and AM.Core.GetCachedItemBasic then
                                            local cn, _, _, cic = AM.Core.GetCachedItemBasic(itemID)
                                            nm = cn
                                            ic = cic
                                        end
                                        table.insert(out, {
                                            id = itemID,
                                            name = nm or ("Item #" .. itemID),
                                            icon = ic or AM.Core.GetItemIcon(itemID),
                                            min = cur,
                                            secondMin = rec.secondMin,
                                            median = math.floor(med + 0.5),
                                            netSell = netSell,
                                            netGain = netGain,
                                            deltaPct = deltaPct,
                                            netRoiPct = netRoiPct,
                                            qty = qty,
                                            listings = listings,
                                            supplyMult = supplyMult,
                                            rebounds = rebounds,
                                            dips = dips,
                                            samples = #prices,
                                            confidence = conf,
                                        })
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    table.sort(out, function(a, b)
        if a.netRoiPct ~= b.netRoiPct then return a.netRoiPct > b.netRoiPct end
        if a.rebounds ~= b.rebounds then return a.rebounds > b.rebounds end
        return a.qty > b.qty
    end)

    if #out > 50 then
        local trimmed = {}
        for i = 1, 50 do trimmed[i] = out[i] end
        return trimmed
    end
    return out
end

