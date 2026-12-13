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

-- Filter snapshots to horizonDays (0 = all); second return is true when window was empty and fell back to all-time
function Stats.SliceHorizon(samples, horizonDays)
    if not samples or #samples == 0 then return {}, false end
    if not horizonDays or horizonDays <= 0 then
        return samples, false
    end
    local cutoff = time() - (horizonDays * 86400)
    local out = {}
    for i = 1, #samples do
        if samples[i] and type(samples[i].t) == "number" and samples[i].t >= cutoff then
            table.insert(out, samples[i])
        end
    end
    -- If horizon window is empty but older history exists, fall back to full history and flag it honestly
    if #out == 0 then
        return samples, true
    end
    return out, false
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
        horizonFallback = false,
        windowSamples = {},
    }

    if not samples or #samples == 0 then
        return res
    end

    local win, fellBack = Stats.SliceHorizon(samples, horizonDays)
    res.horizonFallback = fellBack and true or false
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

    -- Day-of-week & Time-of-day patterns across ALL history (median-based to resist single buyout spikes)
    local byWday = {}
    local byTod = {}
    local distinctDays = 0
    local allPrices = {}
    for i = 1, #samples do
        local s = samples[i]
        if s and type(s.t) == "number" and s.t > 0 and s.min and s.min > 0 then
            local wd = (tonumber(date("%w", s.t)) or 0) + 1 -- 1=Sun..7=Sat
            if not byWday[wd] then
                byWday[wd] = {}
                distinctDays = distinctDays + 1
            end
            table.insert(byWday[wd], s.min)

            -- Skip compacted daily rollups in TOD buckets so they don't bias Prime-time averages
            if not s.daily then
                local hr = tonumber(date("%H", s.t)) or 0
                local tod = math.floor(hr / 6) + 1 -- 1=Night, 2=Morn, 3=Aftn, 4=Prime
                if not byTod[tod] then
                    byTod[tod] = {}
                end
                table.insert(byTod[tod], s.min)
            end

            table.insert(allPrices, s.min)
        end
    end
    res.distinctDays = distinctDays

    local qualTods = 0
    for _, arr in pairs(byTod) do
        if #arr >= 2 then qualTods = qualTods + 1 end
    end
    res.todQualified = qualTods

    if #allPrices >= 6 then
        table.sort(allPrices)
        local overallMed = Stats.Quantile(allPrices, 0.50)
        if overallMed and overallMed > 0 then
            if distinctDays >= 4 and #allPrices >= 8 then
                local bestD, bestV = nil, -1e9
                local worstD, worstV = nil, 1e9
                for wd, arr in pairs(byWday) do
                    table.sort(arr)
                    local medW = Stats.Quantile(arr, 0.50)
                    local delta = ((medW - overallMed) / overallMed) * 100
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
                for tod, arr in pairs(byTod) do
                    if #arr >= 2 then
                        table.sort(arr)
                        local medT = Stats.Quantile(arr, 0.50)
                        local delta = ((medT - overallMed) / overallMed) * 100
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

    local horizonLabel = "all-time"
    if horizonDays == 1 then
        horizonLabel = "24h"
    elseif horizonDays == 2 then
        horizonLabel = "48h"
    elseif horizonDays and horizonDays > 0 then
        horizonLabel = horizonDays .. "d"
    end
    if res.horizonFallback and horizonLabel ~= "all-time" then
        horizonLabel = "all-time (0 in " .. horizonLabel .. ")"
    end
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

-- Hot-path hover/tooltip caches (epoch-invalidated on scan/history/DE updates -> zero repeated sorts on hover)
local statsCacheEpoch = 0
local medCache = {}
local velCache = {}
local deCache = {}
local weatherCache = {}
local sectorIndexCache = {}
local NONE_SENTINEL = {}

function Stats.InvalidateCaches()
    statsCacheEpoch = statsCacheEpoch + 1
    medCache = {}
    velCache = {}
    deCache = {}
    weatherCache = {}
    sectorIndexCache = {}
end

AM.Subscribe(function(event)
    if event == "DB_READY" or event == "FULL_SCAN_COMPLETE" or event == "HISTORY_UPDATED"
        or event == "SELL_REFRESH" or event == "WATCHLIST_CHANGED" or event == "ASSETS_UPDATED" then
        Stats.InvalidateCaches()
    end
end)

-- Rolling median for any itemID (prefers watchlist history, falls back to realmStats from FULL AH)
function Stats.GetRollingMedian(itemID)
    if not AM.region or not itemID then return nil, 0 end
    local hit = medCache[itemID]
    if hit ~= nil then
        if hit == NONE_SENTINEL then return nil, 0, nil, nil end
        return hit[1], hit[2], hit[3], hit[4]
    end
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
            local m = math.floor(Stats.Quantile(vals, 0.5) + 0.5)
            medCache[itemID] = { m, #vals, vals[1], vals[#vals] }
            return m, #vals, vals[1], vals[#vals]
        end
    end
    local st = AM.region.realmStats and AM.region.realmStats[itemID]
    if st and type(st.p) == "table" and #st.p >= 2 then
        local vals = {}
        local cached = AM.region.realmLatest and AM.region.realmLatest[itemID]
        local pulses = type(AM.region.macroPulses) == "table" and AM.region.macroPulses or {}
        for i = 1, #st.p do
            local p = st.p[i]
            local t = AM.Core.GetRealmSampleTime(st, cached, pulses, i, #st.p)
            if p and p > 0 and not AM.Core.IsExcludedHistoryPoint(itemID, t, p) then
                table.insert(vals, p)
            end
        end
        if #vals >= 2 then
            table.sort(vals)
            local m = math.floor(Stats.Quantile(vals, 0.5) + 0.5)
            medCache[itemID] = { m, #vals, vals[1], vals[#vals] }
            return m, #vals, vals[1], vals[#vals]
        end
    end
    medCache[itemID] = NONE_SENTINEL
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

-- Empirical Supply Burn Rate / Velocity (time-normalized buyer drawdown turnover across scans)
function Stats.GetSupplyVelocity(itemID)
    if not AM.region or not itemID then return nil end
    local hit = velCache[itemID]
    if hit ~= nil then
        return (hit == NONE_SENTINEL) and nil or hit
    end
    local qs = {}
    local ts = {}
    local st = AM.region.realmStats and AM.region.realmStats[itemID]
    if type(st) == "table" and type(st.q) == "table" and #st.q >= 4 then
        local hasTs = (type(st.ts) == "table" and #st.ts == #st.q)
        for i = 1, #st.q do
            local qv = st.q[i]
            if type(qv) == "number" and qv > 0 then
                table.insert(qs, qv)
                if hasTs and type(st.ts[i]) == "number" and st.ts[i] > 0 then
                    table.insert(ts, st.ts[i])
                end
            end
        end
    end
    if #qs < 4 then
        local hist = AM.region.history and AM.region.history[itemID]
        if type(hist) == "table" and #hist >= 4 then
            qs = {}
            ts = {}
            local startIdx = math.max(1, #hist - 23)
            for i = startIdx, #hist do
                local qv = hist[i] and hist[i].qty
                if type(qv) == "number" and qv > 0 then
                    table.insert(qs, qv)
                    local tv = hist[i] and hist[i].t
                    if type(tv) == "number" and tv > 0 then
                        table.insert(ts, tv)
                    end
                end
            end
        end
    end
    if #qs < 4 then
        velCache[itemID] = NONE_SENTINEL
        return nil
    end

    local sorted = {}
    for i = 1, #qs do sorted[i] = qs[i] end
    table.sort(sorted)
    local medQ = Stats.Quantile(sorted, 0.50)
    -- Skip single/tiny-listing gear (e.g. 1-2 BoE shoulders bouncing 1->2 fakes high % burn)
    if not medQ or medQ < 5 then
        velCache[itemID] = NONE_SENTINEL
        return nil
    end

    local drops, dropUnits = 0, 0
    local steps = #qs - 1
    for i = 2, #qs do
        local diff = qs[i] - qs[i - 1]
        if diff < 0 then
            drops = drops + 1
            dropUnits = dropUnits + (-diff)
        end
    end
    local burnPct = (dropUnits / (steps * medQ)) * 100
    local avgDropUnits = dropUnits / steps
    local dropFreqPct = (drops / steps) * 100

    local spanHours = nil
    local unitsPerHr = nil
    local burnPct24h = nil
    if #ts == #qs and ts[#ts] > ts[1] then
        local spanSec = ts[#ts] - ts[1]
        if spanSec >= 1800 then
            spanHours = spanSec / 3600.0
            unitsPerHr = dropUnits / spanHours
            burnPct24h = ((unitsPerHr * 24.0) / medQ) * 100.0
        end
    end

    local tier = "SLOW"
    if burnPct24h ~= nil then
        local unitsPerDay = unitsPerHr * 24.0
        if unitsPerDay >= 5 and (burnPct24h >= 35 or (unitsPerDay >= 300 and burnPct24h >= 15)) then
            tier = "FAST"
        elseif unitsPerDay >= 3 and burnPct24h >= 12 then
            tier = "MED"
        end
    else
        if avgDropUnits >= 1 and (burnPct >= 11 or (avgDropUnits >= 150 and burnPct >= 5)) then
            tier = "FAST"
        elseif avgDropUnits >= 1 and burnPct >= 4.5 then
            tier = "MED"
        end
    end
    local res = {
        tier = tier,
        burnPct = burnPct,
        burnPct24h = burnPct24h,
        unitsPerHr = unitsPerHr,
        spanHours = spanHours,
        avgDropUnits = avgDropUnits,
        dropFreqPct = dropFreqPct,
        medQty = medQ,
        samples = #qs,
    }
    velCache[itemID] = res
    return res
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
    local deInfo = Stats.GetDisenchantValue and Stats.GetDisenchantValue(item.id) or nil
    local shouldDE = (deInfo ~= nil and deInfo.bestAction == "DE" and (deInfo.deVsVendor or 0) >= 100)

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
        local dDisp = (math.abs(d) < 0.5) and 0 or d
        if d >= 8 then
            trendIcon = "^"
            trendColor = { 0.20, 0.83, 0.60 }
            trendText = string.format("+%.0f%%", dDisp)
        elseif d <= -8 then
            trendIcon = "v"
            trendColor = { 0.96, 0.36, 0.36 }
            trendText = string.format("%.0f%%", dDisp)
        else
            trendIcon = "="
            trendColor = { 0.96, 0.62, 0.04 }
            trendText = string.format("%+.0f%%", dDisp)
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
        deInfo = deInfo,
        shouldDE = shouldDE,
        deltaPct = d,
        trendIcon = trendIcon,
        trendColor = trendColor,
        trendText = trendText,
    }
end

-- Aggregate account-wide Ledger transactions (+ optional lost AH deposits) for KPI cards & EVE cashflow chart
function Stats.AnalyzeLedger(txs, horizonDays, charFilter, lostDeposits)
    local cutoff = (horizonDays and horizonDays > 0) and (time() - horizonDays * 86400) or 0
    local grossSales, totalSpent, totalCut, netProfit = 0, 0, 0, 0
    local totalDepositsLost, boomerangCount, expiredCount, cancelledCount = 0, 0, 0, 0
    local saleCount, buyCount = 0, 0
    local filtered = {}
    local byDay = {}

    local getDayKey = (AM.Core and AM.Core.GetLocalDayBucket)
        or function(ts) return math.floor((tonumber(ts) or 0) / 86400) * 86400 end
    local trueSaleNetFn = (AM.Ledger and AM.Ledger.ComputeTrueSaleNet)

    if type(txs) == "table" then
        for i = 1, #txs do
            local tx = txs[i]
            if tx and (tx.t or 0) >= cutoff then
                if (not charFilter) or charFilter == "ALL" or tx.char == charFilter then
                    table.insert(filtered, tx)
                    local dayKey = getDayKey(tx.t or 0)
                    local b = byDay[dayKey]
                    if not b then
                        b = { t = dayKey, inflow = 0, outflow = 0, net = 0 }
                        byDay[dayKey] = b
                    end
                    if tx.kind == "SALE" then
                        grossSales = grossSales + (tx.gross or 0)
                        totalCut = totalCut + (tx.cut or 0)
                        -- Strip refunded listing deposit so netProfit & daily inflow reflect true auction proceeds!
                        local n = trueSaleNetFn and trueSaleNetFn(tx.gross, tx.net, tx.cut, tx.deposit)
                            or (tx.net or ((tx.gross or 0) - (tx.cut or 0)))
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

    if type(lostDeposits) == "table" then
        for i = 1, #lostDeposits do
            local ev = lostDeposits[i]
            if type(ev) == "table" and (ev.t or 0) >= cutoff then
                if (not charFilter) or charFilter == "ALL" or ev.char == charFilter then
                    boomerangCount = boomerangCount + 1
                    if ev.kind == "CANCELLED" then
                        cancelledCount = cancelledCount + 1
                    else
                        expiredCount = expiredCount + 1
                    end
                    local dep = tonumber(ev.deposit) or 0
                    if dep > 0 then
                        totalDepositsLost = totalDepositsLost + dep
                        netProfit = netProfit - dep
                        local dayKey = getDayKey(ev.t or 0)
                        local b = byDay[dayKey]
                        if not b then
                            b = { t = dayKey, inflow = 0, outflow = 0, net = 0 }
                            byDay[dayKey] = b
                        end
                        b.outflow = b.outflow + dep
                        b.net = b.net - dep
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
        totalDepositsLost = totalDepositsLost,
        boomerangCount = boomerangCount,
        expiredCount = expiredCount,
        cancelledCount = cancelledCount,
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
    local lastScan = (AM.region and AM.region.lastFullScan) or 0

    for itemID, rec in pairs(realmLatest) do
        local isFresh = (lastScan <= 0) or (type(rec) == "table" and ((lastScan - (rec.t or 0)) <= 14400))
        if isFresh then
            out.totalScanned = out.totalScanned + 1
        end
        if isFresh and type(rec) == "table" and rec.min and rec.min > 0 then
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
    sellThresholdPct = sellThresholdPct or 15
    buyThresholdPct = buyThresholdPct or -15
    if not AM.region then
        return { sellAlerts = {}, buyAlerts = {}, dealAlerts = {}, sellThreshold = sellThresholdPct, buyThreshold = buyThresholdPct }
    end
    local wKey = tostring(sellThresholdPct) .. ":" .. tostring(buyThresholdPct)
    local cachedW = weatherCache[wKey]
    if cachedW then return cachedW end
    local sellAlerts = {}
    local buyAlerts = {}
    local dealAlerts = {}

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
    local wl = AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()
    if type(wl) == "table" then
        for itemID, entry in pairs(wl) do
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

    local wRes = {
        sellAlerts = sellAlerts,
        buyAlerts = buyAlerts,
        dealAlerts = dealAlerts,
        sellThreshold = sellThresholdPct,
        buyThreshold = buyThresholdPct,
    }
    weatherCache[wKey] = wRes
    return wRes
end

-- Gathering commodities (Trade Goods classID=7): Cloth(5), Leather/Skins(6), Metal/Ore/Stone(7), Herb(9)
local GATHER_SUBCLASSES = {
    [5] = true,
    [6] = true,
    [7] = true,
    [9] = true,
}

local function getItemClassSub(itemID)
    local classID, subClassID = nil, nil
    if C_Item and C_Item.GetItemInfoInstant then
        _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
    elseif GetItemInfoInstant then
        _, _, _, _, _, classID, subClassID = GetItemInfoInstant(itemID)
    end
    if (classID == nil or subClassID == nil) and AM.db and type(AM.db.itemCache) == "table" then
        local c = AM.db.itemCache[itemID]
        if type(c) == "table" then
            if classID == nil then classID = c.cl end
            if subClassID == nil then subClassID = c.sc end
        end
    end
    return classID, subClassID
end

function Stats.IsGatheringCommodity(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return false end
    local classID, subClassID = getItemClassSub(itemID)
    return (classID == 7 and GATHER_SUBCLASSES[subClassID] == true)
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
    local gatherOnly     = (opts.gatherOnly == true)
    local matsOnly       = (opts.matsOnly ~= false)
    local requireFlood   = (opts.requireFlood ~= false)
    local minDiscountPct = opts.minDiscountPct or -15
    local minListings    = opts.minListings or 5
    local minQty         = opts.minQty or 20
    local minSamples     = opts.minSamples or 5

    local rl = AM.region.realmLatest
    local rs = AM.region.realmStats
    local lastScan = AM.region.lastFullScan or 0

    for itemID, rec in pairs(rl) do
        local isFresh = (lastScan <= 0) or (type(rec) == "table" and ((lastScan - (rec.t or 0)) <= 14400))
        if isFresh and type(itemID) == "number" and type(rec) == "table" then
            local cur = rec.min or 0
            local qty = rec.qty or 0
            local listings = rec.listings or 0
            if cur >= 30 and qty >= minQty and listings >= minListings then
                -- Optional pool filter:
                -- gatherOnly = strictly Ore/Bars/Stone, Herbs, Cloth, Skins/Leather (classID=7, sc=5/6/7/9)
                -- matsOnly   = broad stackable mats & consumables (excludes armor/weapons & non-stackables)
                local passMats = true
                if gatherOnly then
                    if not Stats.IsGatheringCommodity(itemID) then
                        passMats = false
                    elseif qty <= listings then
                        local _, _, _, _, _, _, _, maxStack = AM.Core.GetItemInfo(itemID)
                        if type(maxStack) == "number" and maxStack <= 1 then
                            passMats = false
                        end
                    end
                elseif matsOnly then
                    local classID = getItemClassSub(itemID)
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
                                        local vel = Stats.GetSupplyVelocity(itemID)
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
                                            velTier = vel and vel.tier or nil,
                                            burnPct = vel and vel.burnPct or nil,
                                            avgDropUnits = vel and vel.avgDropUnits or nil,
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

-- =========================================================================
-- COMMODITY ORDER-BOOK AIR-GAP SCANNER (Ignores Historical Median Completely)
-- Surfaces Trade Goods (herbs, ore, leather, cloth, enchanting, etc.) where a
-- cheap undercut pocket sits >= 10% below the next listing wall & bulk supply.
-- =========================================================================
local TG_SUBCLASS_LABELS = {
    [1]  = "Parts",
    [4]  = "Gem",
    [5]  = "Cloth",
    [6]  = "Leather",
    [7]  = "Ore/Metal",
    [8]  = "Cooking",
    [9]  = "Herb",
    [10] = "Elemental",
    [12] = "Enchant",
}

function Stats.GetCommodityAirGaps(opts)
    local out = {}
    if not AM.region or type(AM.region.realmLatest) ~= "table" then
        return out
    end
    opts = opts or {}
    local gatherOnly    = (opts.gatherOnly == true)
    local minWallProfit = opts.minWallProfit or 100
    local rl = AM.region.realmLatest
    local now = time()
    local lastScan = AM.region.lastFullScan or 0

    for itemID, rec in pairs(rl) do
        local isFresh = (lastScan <= 0) or (type(rec) == "table" and ((lastScan - (rec.t or 0)) <= 14400))
        local gap = (isFresh and type(itemID) == "number" and type(rec) == "table") and rec.gap or nil
        if type(gap) == "table" and (gap.sq or 0) > 0 and (gap.sc or 0) > 0 and (gap.wp or 0) >= minWallProfit then
            local classID, subClassID = getItemClassSub(itemID)
            if classID == 7 and ((not gatherOnly) or GATHER_SUBCLASSES[subClassID] == true) then
                local name, _, quality, _, _, _, _, maxStack, _, ic = AM.Core.GetItemInfo(itemID)
                if (not maxStack) or maxStack > 1 then
                    local wallRoiPct = (gap.wp / gap.sc) * 100
                    local bulkProfit = gap.bp2 or gap.wp
                    local bulkRoiPct = (bulkProfit / gap.sc) * 100
                    local totalQty = math.max(gap.sq, rec.qty or gap.sq)
                    local pocketPct = (gap.sq / totalQty) * 100
                    local vel = Stats.GetSupplyVelocity(itemID)
                    table.insert(out, {
                        isAirGap = true,
                        id = itemID,
                        name = name or rec.name or ("Item #" .. itemID),
                        quality = quality or 1,
                        icon = ic or AM.Core.GetItemIcon(itemID),
                        category = TG_SUBCLASS_LABELS[subClassID] or "Trade",
                        scoopQty = gap.sq,
                        scoopCost = gap.sc,
                        avgBuy = gap.ab or rec.min or 0,
                        min = rec.min or gap.ab or 0,
                        nextWall = gap.nw or 0,
                        bulkPrice = gap.bp or gap.nw or 0,
                        wallProfit = gap.wp,
                        wallRoiPct = wallRoiPct,
                        bulkProfit = bulkProfit,
                        bulkRoiPct = bulkRoiPct,
                        gapPct = gap.gp or 0,
                        qty = totalQty,
                        listings = rec.listings or 1,
                        pocketPct = pocketPct,
                        scanAge = math.max(0, now - (gap.t or rec.t or now)),
                        velTier = vel and vel.tier or nil,
                        burnPct = vel and vel.burnPct or nil,
                        avgDropUnits = vel and vel.avgDropUnits or nil,
                    })
                end
            end
        end
    end

    table.sort(out, function(a, b)
        if a.wallProfit ~= b.wallProfit then return a.wallProfit > b.wallProfit end
        if a.wallRoiPct ~= b.wallRoiPct then return a.wallRoiPct > b.wallRoiPct end
        return a.gapPct > b.gapPct
    end)

    if #out > 50 then
        local trimmed = {}
        for i = 1, 50 do trimmed[i] = out[i] end
        return trimmed
    end
    return out
end

-- =========================================================================
-- DISENCHANT VALUATION & SNIPE SCANNER (Classic 1.12 Prior + Forever Auto-Cal)
-- =========================================================================
local DE_MAT_NAMES = {
    [10940] = "Strange Dust",
    [11083] = "Soul Dust",
    [11137] = "Vision Dust",
    [11176] = "Dream Dust",
    [16204] = "Illusion Dust",
    [10938] = "Lesser Magic Essence",
    [10939] = "Greater Magic Essence",
    [10998] = "Lesser Astral Essence",
    [11082] = "Greater Astral Essence",
    [11134] = "Lesser Mystic Essence",
    [11135] = "Greater Mystic Essence",
    [11174] = "Lesser Nether Essence",
    [11175] = "Greater Nether Essence",
    [16202] = "Lesser Eternal Essence",
    [16203] = "Greater Eternal Essence",
    [10978] = "Small Glimmering Shard",
    [11084] = "Large Glimmering Shard",
    [11138] = "Small Glowing Shard",
    [11139] = "Large Glowing Shard",
    [11177] = "Small Radiant Shard",
    [11178] = "Large Radiant Shard",
    [14343] = "Small Brilliant Shard",
    [14344] = "Large Brilliant Shard",
}

Stats.DE_MAT_NAMES = DE_MAT_NAMES
Stats.DE_MAT_GROUPS = {
    {
        title = "DUSTS",
        items = {
            { id = 10940, name = "Strange Dust",  short = "Strange Dust" },
            { id = 11083, name = "Soul Dust",     short = "Soul Dust" },
            { id = 11137, name = "Vision Dust",   short = "Vision Dust" },
            { id = 11176, name = "Dream Dust",    short = "Dream Dust" },
            { id = 16204, name = "Illusion Dust", short = "Illusion Dust" },
        },
    },
    {
        title = "ESSENCES",
        items = {
            { id = 10938, name = "Lesser Magic Essence",    short = "L. Magic" },
            { id = 10939, name = "Greater Magic Essence",   short = "G. Magic" },
            { id = 10998, name = "Lesser Astral Essence",   short = "L. Astral" },
            { id = 11082, name = "Greater Astral Essence",  short = "G. Astral" },
            { id = 11134, name = "Lesser Mystic Essence",   short = "L. Mystic" },
            { id = 11135, name = "Greater Mystic Essence",  short = "G. Mystic" },
            { id = 11174, name = "Lesser Nether Essence",   short = "L. Nether" },
            { id = 11175, name = "Greater Nether Essence",  short = "G. Nether" },
            { id = 16202, name = "Lesser Eternal Essence",  short = "L. Eternal" },
            { id = 16203, name = "Greater Eternal Essence", short = "G. Eternal" },
        },
    },
    {
        title = "SHARDS",
        items = {
            { id = 10978, name = "Small Glimmering Shard", short = "Sm Glimmer" },
            { id = 11084, name = "Large Glimmering Shard", short = "Lg Glimmer" },
            { id = 11138, name = "Small Glowing Shard",    short = "Sm Glowing" },
            { id = 11139, name = "Large Glowing Shard",    short = "Lg Glowing" },
            { id = 11177, name = "Small Radiant Shard",    short = "Sm Radiant" },
            { id = 11178, name = "Large Radiant Shard",    short = "Lg Radiant" },
            { id = 14343, name = "Small Brilliant Shard",  short = "Sm Bril." },
            { id = 14344, name = "Large Brilliant Shard",  short = "Lg Bril." },
        },
    },
}

local DE_GREEN_ARMOR = {
    { 5,  15, { { 0.80, 1.5, 10940 }, { 0.20, 1.5, 10938 } } },
    { 16, 20, { { 0.75, 2.5, 10940 }, { 0.20, 1.5, 10939 }, { 0.05, 1.0, 10978 } } },
    { 21, 25, { { 0.75, 5.0, 10940 }, { 0.20, 1.5, 10998 }, { 0.05, 1.0, 10978 } } },
    { 26, 30, { { 0.75, 1.5, 11083 }, { 0.20, 1.5, 11082 }, { 0.05, 1.0, 11084 } } },
    { 31, 35, { { 0.75, 3.5, 11083 }, { 0.20, 1.5, 11134 }, { 0.05, 1.0, 11138 } } },
    { 36, 40, { { 0.75, 1.5, 11137 }, { 0.20, 1.5, 11135 }, { 0.05, 1.0, 11139 } } },
    { 41, 45, { { 0.75, 3.5, 11137 }, { 0.20, 1.5, 11174 }, { 0.05, 1.0, 11177 } } },
    { 46, 50, { { 0.75, 1.5, 11176 }, { 0.20, 1.5, 11175 }, { 0.05, 1.0, 11178 } } },
    { 51, 55, { { 0.75, 3.5, 11176 }, { 0.20, 1.5, 16202 }, { 0.05, 1.0, 14343 } } },
    { 56, 60, { { 0.75, 1.5, 16204 }, { 0.20, 1.5, 16203 }, { 0.05, 1.0, 14344 } } },
    { 61, 65, { { 0.75, 3.5, 16204 }, { 0.20, 2.5, 16203 }, { 0.05, 1.0, 14344 } } },
}

local DE_GREEN_WEAPON = {
    { 6,  15, { { 0.20, 1.5, 10940 }, { 0.80, 1.5, 10938 } } },
    { 16, 20, { { 0.20, 2.5, 10940 }, { 0.75, 1.5, 10939 }, { 0.05, 1.0, 10978 } } },
    { 21, 25, { { 0.20, 5.0, 10940 }, { 0.75, 1.5, 10998 }, { 0.05, 1.0, 10978 } } },
    { 26, 30, { { 0.20, 1.5, 11083 }, { 0.75, 1.5, 11082 }, { 0.05, 1.0, 11084 } } },
    { 31, 35, { { 0.20, 3.5, 11083 }, { 0.75, 1.5, 11134 }, { 0.05, 1.0, 11138 } } },
    { 36, 40, { { 0.20, 1.5, 11137 }, { 0.75, 1.5, 11135 }, { 0.05, 1.0, 11139 } } },
    { 41, 45, { { 0.20, 3.5, 11137 }, { 0.75, 1.5, 11174 }, { 0.05, 1.0, 11177 } } },
    { 46, 50, { { 0.20, 1.5, 11176 }, { 0.75, 1.5, 11175 }, { 0.05, 1.0, 11178 } } },
    { 51, 55, { { 0.20, 3.5, 11176 }, { 0.75, 1.5, 16202 }, { 0.05, 1.0, 14343 } } },
    { 56, 60, { { 0.20, 1.5, 16204 }, { 0.75, 1.5, 16203 }, { 0.05, 1.0, 14344 } } },
    { 61, 65, { { 0.20, 3.5, 16204 }, { 0.75, 2.5, 16203 }, { 0.05, 1.0, 14344 } } },
}

local DE_BLUE_ANY = {
    { 11, 25, { { 1.00, 1.0, 10978 } } },
    { 26, 30, { { 1.00, 1.0, 11084 } } },
    { 31, 35, { { 1.00, 1.0, 11138 } } },
    { 36, 40, { { 1.00, 1.0, 11139 } } },
    { 41, 45, { { 1.00, 1.0, 11177 } } },
    { 46, 50, { { 1.00, 1.0, 11178 } } },
    { 51, 55, { { 1.00, 1.0, 14343 } } },
    { 56, 65, { { 1.00, 1.0, 14344 } } },
}

local DE_CAL_THRESHOLD = 10

-- Crafted Enchanting wands & known non-disenchantable items (plus Forever ID remaps)
local DE_NON_DISENCHANTABLE_IDS = {
    [11287]  = true, -- Lesser Magic Wand
    [11288]  = true, -- Greater Magic Wand
    [11289]  = true, -- Lesser Mystic Wand
    [11290]  = true, -- Greater Mystic Wand (Classic)
    [217287] = true, -- Greater Mystic Wand (Forever)
}

local DE_NON_DISENCHANTABLE_NAMES = {
    ["lesser magic wand"]   = true,
    ["greater magic wand"]  = true,
    ["lesser mystic wand"]  = true,
    ["greater mystic wand"] = true,
}

local DE_SKIP_EQUIP_LOC = {
    INVTYPE_BAG    = true,
    INVTYPE_TABARD = true,
    INVTYPE_BODY   = true,
    INVTYPE_THROWN = true,
    INVTYPE_AMMO   = true,
    INVTYPE_QUIVER = true,
}

function Stats.GetDisenchantBucket(quality, classID, ilvl)
    if (quality ~= 2 and quality ~= 3) or (classID ~= 2 and classID ~= 4) then return nil end
    if type(ilvl) ~= "number" or ilvl < 5 then return nil end
    local tbl, kind
    if quality == 3 then
        tbl = DE_BLUE_ANY
        kind = (classID == 2) and "WPN" or "ARM"
    elseif classID == 2 then
        tbl = DE_GREEN_WEAPON
        kind = "WPN"
    else
        tbl = DE_GREEN_ARMOR
        kind = "ARM"
    end
    for _, row in ipairs(tbl) do
        if ilvl >= row[1] and ilvl <= row[2] then
            local bk = string.format("%d:%s:%d-%d", quality, (quality == 3) and "ANY" or kind, row[1], row[2])
            return bk, row[1], row[2], (classID == 2) and "Weapon" or "Armor", row[3]
        end
    end
    return nil
end

function Stats.GetDisenchantValue(itemID)
    if not AM.region or not itemID then return nil end
    local hit = deCache[itemID]
    if hit ~= nil then
        return (hit == NONE_SENTINEL) and nil or hit
    end
    if DE_NON_DISENCHANTABLE_IDS[itemID] then deCache[itemID] = NONE_SENTINEL; return nil end
    if AM.db and AM.db.nonDE and AM.db.nonDE[itemID] then deCache[itemID] = NONE_SENTINEL; return nil end
    if AM.Logistics and AM.Logistics.IsProtectedUtilityItem and AM.Logistics.IsProtectedUtilityItem(itemID) then
        deCache[itemID] = NONE_SENTINEL
        return nil
    end

    local name, _, quality, ilvl, _, _, _, maxStack, equipLoc, icon, sellPrice, classID = AM.Core.GetItemInfo(itemID)
    local c = AM.db and AM.db.itemCache and AM.db.itemCache[itemID]
    if not name and type(c) == "table" then
        name = c.n
        quality = c.q
        ilvl = c.il
        equipLoc = c.el
        icon = c.ic
        sellPrice = c.sp
        classID = c.cl
    else
        if (not ilvl or ilvl <= 0) and type(c) == "table" then ilvl = c.il end
        if sellPrice == nil and type(c) == "table" then sellPrice = c.sp end
        if classID == nil and type(c) == "table" then classID = c.cl end
        if (not equipLoc or equipLoc == "") and type(c) == "table" then equipLoc = c.el end
    end

    if type(name) == "string" and DE_NON_DISENCHANTABLE_NAMES[name:lower()] then return nil end
    if type(maxStack) == "number" and maxStack > 1 then return nil end
    if (quality ~= 2 and quality ~= 3) or (classID ~= 2 and classID ~= 4) then return nil end
    if equipLoc and DE_SKIP_EQUIP_LOC[equipLoc] then return nil end
    if type(ilvl) ~= "number" or ilvl < 5 then return nil end

    local bucketKey, lo, hi, kind, drops = Stats.GetDisenchantBucket(quality, classID, ilvl)
    if not bucketKey or not drops then return nil end

    local emp = AM.db and AM.db.deLog and AM.db.deLog[bucketKey]
    local empCasts = (type(emp) == "table" and type(emp.casts) == "number") and emp.casts or 0
    local calibrated = (empCasts >= DE_CAL_THRESHOLD and type(emp.mats) == "table" and next(emp.mats) ~= nil)

    local ev = 0
    local pricedCount = 0
    local dropList = {}

    if calibrated then
        for matID, totalQty in pairs(emp.mats) do
            local avgPerCast = totalQty / empCasts
            local mp = AM.Core.GetBestKnownPrice(matID) or 0
            if mp > 0 then
                ev = ev + (avgPerCast * mp)
                pricedCount = pricedCount + 1
            end
            local mn = DE_MAT_NAMES[matID] or (AM.Core.GetItemInfo(matID)) or ("Item #" .. matID)
            table.insert(dropList, { id = matID, name = mn, avgQty = avgPerCast, price = mp, ev = avgPerCast * mp })
        end
        table.sort(dropList, function(a, b) return a.ev > b.ev end)
    else
        for _, d in ipairs(drops) do
            local prob, avgQ, matID = d[1], d[2], d[3]
            local mp = AM.Core.GetBestKnownPrice(matID) or 0
            local contrib = prob * avgQ * mp
            if mp > 0 then
                ev = ev + contrib
                pricedCount = pricedCount + 1
            end
            table.insert(dropList, {
                id = matID,
                name = DE_MAT_NAMES[matID] or (AM.Core.GetItemInfo(matID)) or ("Item #" .. matID),
                prob = prob,
                avgQty = avgQ,
                price = mp,
                ev = contrib,
            })
        end
    end

    if pricedCount == 0 or ev <= 0 then return nil end

    local grossEV = math.floor(ev + 0.5)
    local netEV = math.floor(ev * 0.95 + 0.5)
    local vendor = sellPrice or 0
    local ahMin = AM.Core.GetBestKnownPrice(itemID)
    local estDeposit = math.floor(vendor * 0.15)
    local ahNet = (ahMin and ahMin > 0) and math.floor(ahMin * 0.95 - estDeposit) or nil

    -- Recommend AH only when net AH meaningfully beats both DE and Vendor (covers BoE relist risk)
    local bestAction = "VENDOR"
    local bestFloor = math.max(vendor, netEV)
    if ahNet and ahNet > bestFloor and (ahNet - bestFloor) >= math.max(1000, math.floor(bestFloor * 0.15)) then
        bestAction = "AH"
    elseif netEV > vendor then
        bestAction = "DE"
    end

    local res = {
        grossEV = grossEV,
        netEV = netEV,
        vendor = vendor,
        ahMin = ahMin,
        ahNet = ahNet,
        bestAction = bestAction,
        deVsVendor = netEV - vendor,
        deVsAh = (ahMin and ahMin > 0) and (netEV - ahMin) or nil,
        bracket = string.format("%d-%d", lo, hi),
        ilvl = ilvl,
        quality = quality,
        kind = kind,
        bucketKey = bucketKey,
        empCasts = empCasts,
        calibrated = calibrated,
        topMatName = dropList[1] and dropList[1].name or "Mats",
        drops = dropList,
    }
    deCache[itemID] = res
    return res
end

-- Live AH Disenchant & Below-Vendor Snipe Scanner (powers MARKET -> DE SNIPE)
function Stats.GetDisenchantSnipes(opts)
    local out = {}
    if not AM.region or type(AM.region.realmLatest) ~= "table" then return out end
    opts = opts or {}
    local minRoiPct = opts.minRoiPct or 10
    local minProfit = opts.minProfit or 100 -- 1s minimum for DE snipes
    local includeVendor = (opts.includeVendor ~= false)
    local lastScan = AM.region.lastFullScan or 0

    for itemID, rec in pairs(AM.region.realmLatest) do
        if type(itemID) == "number" and type(rec) == "table" and rec.min and rec.min > 0 then
            local fresh = (lastScan <= 0) or ((lastScan - (rec.t or 0)) <= 14400)
            if fresh then
                local c = AM.db and AM.db.itemCache and AM.db.itemCache[itemID]
                local q = c and c.q
                local cl = c and c.cl
                if not q then
                    local _, _, qq, _, _, _, _, _, _, _, _, ccl = AM.Core.GetItemInfo(itemID)
                    q, cl = qq, ccl
                end
                if (q == 2 or q == 3) and (cl == 2 or cl == 4) then
                    local de = Stats.GetDisenchantValue(itemID)
                    if de then
                        local buy = rec.min
                        local nm = rec.name or (c and c.n) or AM.Core.GetItemInfo(itemID) or ("Item #" .. itemID)
                        local ic = (c and c.ic) or AM.Core.GetItemIcon(itemID)
                        local vendProfit = (de.vendor or 0) - buy
                        local deProfit = (de.netEV or 0) - buy
                        local deRoi = (buy > 0) and ((deProfit / buy) * 100) or 0

                        if includeVendor and vendProfit >= 1 and vendProfit >= deProfit then
                            table.insert(out, {
                                id = itemID,
                                name = nm,
                                icon = ic,
                                mode = "VENDOR",
                                min = buy,
                                targetVal = de.vendor,
                                profit = vendProfit,
                                roiPct = (vendProfit / buy) * 100,
                                ilvl = de.ilvl,
                                quality = de.quality,
                                kind = de.kind,
                                bracket = de.bracket,
                                listings = rec.listings or 1,
                                qty = rec.qty or 1,
                                de = de,
                            })
                        elseif deProfit >= minProfit and deRoi >= minRoiPct then
                            table.insert(out, {
                                id = itemID,
                                name = nm,
                                icon = ic,
                                mode = "DE",
                                min = buy,
                                targetVal = de.netEV,
                                profit = deProfit,
                                roiPct = deRoi,
                                ilvl = de.ilvl,
                                quality = de.quality,
                                kind = de.kind,
                                bracket = de.bracket,
                                listings = rec.listings or 1,
                                qty = rec.qty or 1,
                                de = de,
                            })
                        end
                    end
                end
            end
        end
    end

    table.sort(out, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return a.roiPct > b.roiPct
    end)

    if #out > 50 then
        local trimmed = {}
        for i = 1, 50 do trimmed[i] = out[i] end
        return trimmed
    end
    return out
end

-- Static (uncalibrated, unpriced-OK) DE drop profile straight from the bracket tables.
-- Used by the mat-sourcing list when GetDisenchantValue returns nil because no drop mats have AH prices yet.
local function getStaticDeProfile(itemID)
    if not itemID or DE_NON_DISENCHANTABLE_IDS[itemID] then return nil end
    if AM.db and AM.db.nonDE and AM.db.nonDE[itemID] then return nil end
    if AM.Logistics and AM.Logistics.IsProtectedUtilityItem and AM.Logistics.IsProtectedUtilityItem(itemID) then return nil end
    local name, _, quality, ilvl, _, _, _, maxStack, equipLoc, _, sellPrice, classID = AM.Core.GetItemInfo(itemID)
    local c = AM.db and AM.db.itemCache and AM.db.itemCache[itemID]
    if type(c) == "table" then
        if not name then name = c.n end
        if quality == nil then quality = c.q end
        if not ilvl or ilvl <= 0 then ilvl = c.il end
        if not equipLoc or equipLoc == "" then equipLoc = c.el end
        if sellPrice == nil then sellPrice = c.sp end
        if classID == nil then classID = c.cl end
    end
    if type(name) == "string" and DE_NON_DISENCHANTABLE_NAMES[name:lower()] then return nil end
    if type(maxStack) == "number" and maxStack > 1 then return nil end
    if equipLoc and DE_SKIP_EQUIP_LOC[equipLoc] then return nil end
    local bucketKey, lo, hi, kind, drops = Stats.GetDisenchantBucket(quality, classID, ilvl)
    if not bucketKey or not drops then return nil end
    local dropList = {}
    for _, d in ipairs(drops) do
        local prob, avgQ, mID = d[1], d[2], d[3]
        local mp = AM.Core.GetBestKnownPrice(mID) or 0
        table.insert(dropList, {
            id = mID,
            name = DE_MAT_NAMES[mID] or (AM.Core.GetItemInfo(mID)) or ("Item #" .. mID),
            prob = prob,
            avgQty = avgQ,
            price = mp,
            ev = prob * avgQ * mp,
        })
    end
    return {
        vendor = sellPrice or 0,
        bracket = string.format("%d-%d", lo, hi),
        ilvl = ilvl,
        quality = quality,
        kind = kind,
        bucketKey = bucketKey,
        empCasts = 0,
        calibrated = false,
        isStatic = true,
        topMatName = dropList[1] and dropList[1].name or "Mats",
        drops = dropList,
    }
end

-- Find live AH greens/blues that DE into a specific enchanting material for LESS than buying it directly
function Stats.GetDisenchantSourcesForMat(matID)
    local out = {}
    if not matID or not AM.region or type(AM.region.realmLatest) ~= "table" then return out, nil end
    local matName = DE_MAT_NAMES[matID] or AM.Core.GetItemInfo(matID) or ("Item #" .. tostring(matID))
    local matAhPrice = AM.Core.GetBestKnownPrice(matID)
    local lastScan = AM.region.lastFullScan or 0

    for itemID, rec in pairs(AM.region.realmLatest) do
        if type(itemID) == "number" and type(rec) == "table" and rec.min and rec.min > 0 then
            local fresh = (lastScan <= 0) or ((lastScan - (rec.t or 0)) <= 14400)
            if fresh then
                local c = AM.db and AM.db.itemCache and AM.db.itemCache[itemID]
                local q = c and c.q
                local cl = c and c.cl
                if not q then
                    local _, _, qq, _, _, _, _, _, _, _, _, ccl = AM.Core.GetItemInfo(itemID)
                    q, cl = qq, ccl
                end
                if (q == 2 or q == 3) and (cl == 2 or cl == 4) then
                    local de = Stats.GetDisenchantValue(itemID)
                    if not de and not (matAhPrice and matAhPrice > 0) then
                        -- No priced drop mats yet: degrade to the static bracket table so the list still ranks by cost/unit
                        de = getStaticDeProfile(itemID)
                    end
                    if de and type(de.drops) == "table" then
                        local expectedUnits = 0
                        local targetProb = nil
                        local targetAvgQty = nil
                        local otherGrossEV = 0
                        for _, dr in ipairs(de.drops) do
                            local u = dr.prob and (dr.prob * (dr.avgQty or 1)) or (dr.avgQty or 0)
                            if dr.id == matID then
                                expectedUnits = expectedUnits + u
                                targetProb = dr.prob
                                targetAvgQty = dr.avgQty
                            else
                                otherGrossEV = otherGrossEV + (dr.ev or 0)
                            end
                        end

                        if expectedUnits >= 0.15 then
                            local buy = rec.min
                            local otherNetEV = math.floor(otherGrossEV * 0.95 + 0.5)
                            local rawEffCost = math.floor((buy / expectedUnits) + 0.5)
                            local netEffCost = math.floor((math.max(1, buy - otherNetEV) / expectedUnits) + 0.5)

                            -- netEffCost <= rawEffCost always (otherNetEV >= 0), so raw needs no separate check
                            local cheaper = (not matAhPrice) or (matAhPrice <= 0)
                                or (netEffCost < matAhPrice)
                            if cheaper then
                                local nm = rec.name or (c and c.n) or AM.Core.GetItemInfo(itemID) or ("Item #" .. itemID)
                                local ic = (c and c.ic) or AM.Core.GetItemIcon(itemID)
                                local savePct = (matAhPrice and matAhPrice > 0) and (((matAhPrice - netEffCost) / matAhPrice) * 100) or 0
                                local rawSavePct = (matAhPrice and matAhPrice > 0) and (((matAhPrice - rawEffCost) / matAhPrice) * 100) or 0
                                local totalSaved = (matAhPrice and matAhPrice > 0) and math.floor(((matAhPrice - netEffCost) * expectedUnits) + 0.5) or 0
                                table.insert(out, {
                                    id = itemID,
                                    name = nm,
                                    icon = ic,
                                    mode = "MAT",
                                    matID = matID,
                                    matName = matName,
                                    matAhPrice = matAhPrice,
                                    min = buy,
                                    expectedUnits = expectedUnits,
                                    targetProb = targetProb,
                                    targetAvgQty = targetAvgQty,
                                    otherNetEV = otherNetEV,
                                    rawEffCost = rawEffCost,
                                    netEffCost = netEffCost,
                                    savePct = savePct,
                                    rawSavePct = rawSavePct,
                                    profit = totalSaved,
                                    roiPct = savePct,
                                    ilvl = de.ilvl,
                                    quality = de.quality,
                                    kind = de.kind,
                                    bracket = de.bracket,
                                    listings = rec.listings or 1,
                                    qty = rec.qty or 1,
                                    de = de,
                                })
                            end
                        end
                    end
                end
            end
        end
    end

    table.sort(out, function(a, b)
        if a.netEffCost ~= b.netEffCost then return a.netEffCost < b.netEffCost end
        return a.rawEffCost < b.rawEffCost
    end)

    if #out > 50 then
        local trimmed = {}
        for i = 1, 50 do trimmed[i] = out[i] end
        return trimmed, matAhPrice
    end
    return out, matAhPrice
end

-- =========================================================================
-- 3.0-C QUANT ENGINE: 2D TIDES HEATMAP (Weekday x Time-of-Day Medians)
-- =========================================================================
local TOD_HOURS = { "00-06", "06-12", "12-18", "18-24" }

function Stats.BuildTidesHeatmap(samples, isIndex)
    local res = {
        weekdays = WEEKDAYS,
        tods = TOD_LABELS,
        todHours = TOD_HOURS,
        isIndex = isIndex and true or false,
        overallMed = nil,
        totalSamples = 0,
        filledCells = 0,
        cells = {},
        bestBuy = nil,
        bestSell = nil,
    }
    for wd = 1, 7 do
        res.cells[wd] = {}
        for tod = 1, 4 do
            res.cells[wd][tod] = {
                wd = wd,
                tod = tod,
                wdLabel = WEEKDAYS[wd],
                todLabel = TOD_LABELS[tod],
                hours = TOD_HOURS[tod],
                n = 0,
                median = nil,
                deltaPct = nil,
            }
        end
    end
    if type(samples) ~= "table" or #samples == 0 then return res end

    local buckets = {}
    local allPrices = {}
    for i = 1, #samples do
        local s = samples[i]
        if s and (not s.daily) and type(s.t) == "number" and s.t > 0 and type(s.min) == "number" and s.min > 0 then
            local wd = (tonumber(date("%w", s.t)) or 0) + 1
            local hr = tonumber(date("%H", s.t)) or 0
            local tod = math.floor(hr / 6) + 1
            if wd >= 1 and wd <= 7 and tod >= 1 and tod <= 4 then
                local bk = wd * 10 + tod
                local arr = buckets[bk]
                if not arr then
                    arr = {}
                    buckets[bk] = arr
                end
                table.insert(arr, s.min)
                table.insert(allPrices, s.min)
            end
        end
    end
    res.totalSamples = #allPrices
    if #allPrices == 0 then return res end

    table.sort(allPrices)
    local overallMed = Stats.Quantile(allPrices, 0.50)
    res.overallMed = overallMed
    if not overallMed or overallMed <= 0 then return res end

    local multiCount = 0
    for wd = 1, 7 do
        for tod = 1, 4 do
            local arr = buckets[wd * 10 + tod]
            if arr and #arr > 0 then
                table.sort(arr)
                local med = Stats.Quantile(arr, 0.50)
                local delta = ((med - overallMed) / overallMed) * 100
                local c = res.cells[wd][tod]
                c.n = #arr
                c.median = med
                c.deltaPct = delta
                res.filledCells = res.filledCells + 1
                if #arr >= 2 then multiCount = multiCount + 1 end
            end
        end
    end

    -- Prefer cells with >= 2 scans when at least 2 multi-sample cells exist, else use any filled cell
    local minN = (multiCount >= 2) and 2 or 1
    local bestBuy, bestSell = nil, nil
    for wd = 1, 7 do
        for tod = 1, 4 do
            local c = res.cells[wd][tod]
            if c.n >= minN and c.deltaPct ~= nil then
                if (not bestBuy) or (c.deltaPct < bestBuy.deltaPct) then bestBuy = c end
                if (not bestSell) or (c.deltaPct > bestSell.deltaPct) then bestSell = c end
            end
        end
    end
    res.bestBuy = bestBuy
    res.bestSell = bestSell
    return res
end

-- =========================================================================
-- 3.0-C QUANT ENGINE: ORDER BOOK DEPTH & "BUYOUT TO WALL" CALCULATOR
-- =========================================================================
function Stats.GetDepthProfile(itemID)
    if not AM.region or type(itemID) ~= "number" or itemID <= 0 then return nil end
    local rec = AM.region.realmLatest and AM.region.realmLatest[itemID]
    if type(rec) ~= "table" or not rec.min or rec.min <= 0 then return nil end

    local rawLadder = rec.ladder
    local isFallback = false
    local srcTiers = {}
    if type(rawLadder) == "table" and #rawLadder > 0 then
        for i = 1, #rawLadder do
            local t = rawLadder[i]
            if type(t) == "table" and (t.p or 0) > 0 and (t.q or 0) > 0 then
                table.insert(srcTiers, { p = t.p, q = t.q })
            end
        end
    end
    if #srcTiers == 0 then
        isFallback = true
        local totalQ = math.max(1, rec.qty or 1)
        local topQ = math.min(totalQ, math.max(1, rec.topPriceQty or totalQ))
        table.insert(srcTiers, { p = rec.min, q = topQ })
        if rec.secondMin and rec.secondMin > rec.min and totalQ > topQ then
            table.insert(srcTiers, { p = rec.secondMin, q = totalQ - topQ })
        end
    end

    local totalBookQty = math.max(rec.qty or 0, 1)
    local cumQty = 0
    local cumCost = 0
    local maxTierQty = 1
    local tiers = {}
    for i = 1, #srcTiers do
        local p = srcTiers[i].p
        local q = srcTiers[i].q
        cumQty = cumQty + q
        cumCost = cumCost + (p * q)
        if q > maxTierQty then maxTierQty = q end
        local avgBuy = math.floor((cumCost / cumQty) + 0.5)
        local breakeven = math.ceil(avgBuy / 0.95)
        tiers[i] = {
            idx = i,
            price = p,
            qty = q,
            cumQty = cumQty,
            cumCost = cumCost,
            avgBuy = avgBuy,
            breakeven = breakeven,
            pctOfBook = (cumQty / math.max(totalBookQty, cumQty)) * 100,
            isWall = false,
        }
    end

    -- Identify the primary supply wall (largest tier after tier 1 if 2+ tiers exist)
    local wallIdx = 1
    local wallQty = 0
    local startWall = (#tiers >= 2) and 2 or 1
    for i = startWall, #tiers do
        if tiers[i].qty > wallQty then
            wallQty = tiers[i].qty
            wallIdx = i
        end
    end
    if tiers[wallIdx] then tiers[wallIdx].isWall = true end

    -- Compute buyout-and-relist economics if you scoop tiers 1..i and relist 1c under tier i+1
    -- Recommend the best realistic scoop (<= 50% of live book & >= 5% net ROI) so we don't suggest buying out the wall itself
    local bestScoopIdx = nil
    local bestProfit = 0
    for i = 1, #tiers do
        local t = tiers[i]
        local nxt = tiers[i + 1]
        if nxt and nxt.price > t.price then
            t.nextPrice = nxt.price
            t.relistPrice = math.max(1, nxt.price - 1)
            local netPerUnit = math.floor(t.relistPrice * 0.95)
            t.estNetProfit = (netPerUnit * t.cumQty) - t.cumCost
            t.estRoiPct = (t.cumCost > 0) and ((t.estNetProfit / t.cumCost) * 100) or 0
            if t.estNetProfit > bestProfit and (t.pctOfBook or 0) <= 50 and (t.estRoiPct or 0) >= 5 then
                bestProfit = t.estNetProfit
                bestScoopIdx = i
            end
        end
    end

    local defaultFocus = bestScoopIdx or ((wallIdx > 1) and (wallIdx - 1) or 1)
    local nowTs = time()
    return {
        itemID = itemID,
        tiers = tiers,
        totalQty = math.max(totalBookQty, cumQty),
        ladderQty = cumQty,
        totalListings = rec.listings or #tiers,
        maxTierQty = maxTierQty,
        wallIdx = wallIdx,
        bestScoopIdx = bestScoopIdx,
        defaultFocus = defaultFocus,
        isFallback = isFallback,
        scanAge = math.max(0, nowTs - (rec.t or nowTs)),
        scanT = rec.t or nowTs,
    }
end

-- =========================================================================
-- 3.0-C QUANT ENGINE: SECTOR INDICES & MACRO AH VOLUME
-- =========================================================================
Stats.SECTOR_DEFS = {
    { key = "ALL",     label = "BASKET",  title = "Gathering Basket Index (Base 100)",   desc = "Your watchlisted items + total realm AH listing volume" },
    { key = "ORE",     label = "ORE",     title = "Ore & Metal Index (Base 100)",        desc = "All scanned Ore, Bars & Stone across the realm AH",    subClass = 7 },
    { key = "HERB",    label = "HERBS",   title = "Herbs Index (Base 100)",              desc = "All scanned Herbs across the realm AH",                subClass = 9 },
    { key = "CLOTH",   label = "CLOTH",   title = "Cloth Index (Base 100)",              desc = "All scanned Cloth across the realm AH",                subClass = 5 },
    { key = "LEATHER", label = "LEATHER", title = "Leather & Skins Index (Base 100)",    desc = "All scanned Leather & Hides across the realm AH",      subClass = 6 },
    { key = "STASH",   label = "STASH",   title = "My Stash Index (Base 100)",           desc = "Value-weighted price index of items you own across alts" },
}

function Stats.GetSectorDef(sectorKey)
    for _, def in ipairs(Stats.SECTOR_DEFS) do
        if def.key == sectorKey then return def end
    end
    return Stats.SECTOR_DEFS[1]
end

local function attachMacroPulseVolume(series)
    if type(series) ~= "table" or #series == 0 then return series end
    local pulses = AM.region and AM.region.macroPulses
    if type(pulses) ~= "table" or #pulses == 0 then return series end
    local out = {}
    local pIdx = 1
    local nP = #pulses
    for i = 1, #series do
        local pt = series[i]
        while pIdx < nP and (pulses[pIdx + 1].t or 0) <= (pt.t or 0) do
            pIdx = pIdx + 1
        end
        local bestP = pulses[pIdx]
        if pIdx < nP then
            local d1 = math.abs((pulses[pIdx].t or 0) - (pt.t or 0))
            local d2 = math.abs((pulses[pIdx + 1].t or 0) - (pt.t or 0))
            if d2 < d1 then bestP = pulses[pIdx + 1] end
        end
        local auc = (bestP and math.abs((bestP.t or 0) - (pt.t or 0)) <= 7200 and bestP.auctions) or nil
        out[i] = {
            t = pt.t,
            min = pt.min,
            med = pt.med,
            qty = auc or pt.qty or 0,
            constituents = pt.qty or 0,
            auctions = auc,
        }
    end
    return out
end

function Stats.BuildSectorIndexHistory(sectorKey)
    sectorKey = sectorKey or "ALL"
    if not AM.region then return {} end
    local hit = sectorIndexCache[sectorKey]
    if hit then return hit end

    if sectorKey == "ALL" then
        local baseSeries = (AM.Core and AM.Core.BuildMacroIndexHistory) and AM.Core.BuildMacroIndexHistory() or {}
        local res = attachMacroPulseVolume(baseSeries)
        sectorIndexCache[sectorKey] = res
        return res
    end

    local def = Stats.GetSectorDef(sectorKey)
    local isStash = (sectorKey == "STASH")
    local targetSub = def and def.subClass or nil

    -- Collect owned quantities for STASH weighting
    local ownedQty = nil
    if isStash then
        ownedQty = {}
        local ignored = (AM.settings and AM.settings.ignoredSell) or {}
        if type(AM.region.assets) == "table" then
            for _, data in pairs(AM.region.assets) do
                if type(data) == "table" then
                    if type(data.bags) == "table" then
                        for id, q in pairs(data.bags) do
                            if type(id) == "number" and (q or 0) > 0 and not ignored[id] then
                                ownedQty[id] = (ownedQty[id] or 0) + q
                            end
                        end
                    end
                    if type(data.bank) == "table" then
                        for id, q in pairs(data.bank) do
                            if type(id) == "number" and (q or 0) > 0 and not ignored[id] then
                                ownedQty[id] = (ownedQty[id] or 0) + q
                            end
                        end
                    end
                end
            end
        end
    end

    -- Gather eligible item IDs from history + realmStats
    local candidates = {}
    local function considerID(id)
        if type(id) ~= "number" or id <= 0 or candidates[id] ~= nil then return end
        if isStash then
            if ownedQty[id] and ownedQty[id] > 0 then
                candidates[id] = ownedQty[id]
            else
                candidates[id] = false
            end
        elseif targetSub then
            local cl, sc = getItemClassSub(id)
            candidates[id] = (cl == 7 and sc == targetSub) and 1 or false
        else
            candidates[id] = false
        end
    end
    if type(AM.region.history) == "table" then
        for id in pairs(AM.region.history) do considerID(id) end
    end
    if type(AM.region.realmStats) == "table" then
        for id in pairs(AM.region.realmStats) do considerID(id) end
    end

    local pulses = (type(AM.region.macroPulses) == "table") and AM.region.macroPulses or {}
    local winSec = AM.COALESCE_WINDOW or 900
    local buckets = {}
    local basePrice = {}
    local itemWeights = {}
    local itemIDs = {}

    for id, weight in pairs(candidates) do
        if weight and weight > 0 then
            -- Prefer watchlist history if >= 2 points, else fall back to realmStats
            local pts = {}
            local h = AM.region.history and AM.region.history[id]
            if type(h) == "table" and #h >= 2 then
                for i = 1, #h do
                    local s = h[i]
                    if s and s.t and s.min and s.min > 0 then
                        table.insert(pts, { t = s.t, p = s.min, q = s.qty or 0 })
                    end
                end
            else
                local st = AM.region.realmStats and AM.region.realmStats[id]
                local cached = AM.region.realmLatest and AM.region.realmLatest[id]
                if type(st) == "table" and type(st.p) == "table" and #st.p >= 2 then
                    local nP = #st.p
                    local qArr = (type(st.q) == "table") and st.q or nil
                    for i = 1, nP do
                        local p = st.p[i]
                        if type(p) == "number" and p > 0 then
                            local t = AM.Core.GetRealmSampleTime(st, cached, pulses, i, nP)
                            if not AM.Core.IsExcludedHistoryPoint(id, t, p) then
                                local q = (qArr and type(qArr[i]) == "number" and qArr[i] > 0) and qArr[i] or ((cached and cached.qty) or 0)
                                table.insert(pts, { t = t, p = p, q = q })
                            end
                        end
                    end
                end
            end

            if #pts >= 2 then
                -- Baseline = median of first 3 samples when >= 3 points exist (guards bait outliers), else first sample
                local bp = pts[1].p
                if #pts >= 3 then
                    local initVals = { pts[1].p, pts[2].p, pts[3].p }
                    table.sort(initVals)
                    bp = initVals[2]
                end
                if bp and bp > 0 then
                    basePrice[id] = bp
                    itemWeights[id] = isStash and (weight * bp) or 1
                    table.insert(itemIDs, id)
                    for i = 1, #pts do
                        local pt = pts[i]
                        local b = math.floor(pt.t / winSec) * winSec
                        local bk = buckets[b]
                        if not bk then
                            bk = { t = pt.t, vals = {}, qtys = {} }
                            buckets[b] = bk
                        end
                        if pt.t > bk.t then bk.t = pt.t end
                        bk.vals[id] = pt.p
                        bk.qtys[id] = pt.q
                    end
                end
            end
        end
    end

    local keys = {}
    for b in pairs(buckets) do table.insert(keys, b) end
    table.sort(keys)

    local lastKnown = {}
    local lastQty = {}
    local out = {}
    for _, b in ipairs(keys) do
        local bk = buckets[b]
        for id, v in pairs(bk.vals) do lastKnown[id] = v end
        for id, q in pairs(bk.qtys) do lastQty[id] = q end

        local totalSupply = 0
        local count = 0
        local idxVal = nil

        if isStash then
            local wSum, valSum = 0, 0
            for _, id in ipairs(itemIDs) do
                if lastKnown[id] and basePrice[id] and basePrice[id] > 0 then
                    local raw = (lastKnown[id] / basePrice[id]) * 100.0
                    if raw > 250.0 then raw = 250.0 elseif raw < 35.0 then raw = 35.0 end
                    local w = itemWeights[id] or 1
                    valSum = valSum + (raw * w)
                    wSum = wSum + w
                    totalSupply = totalSupply + (lastQty[id] or 0)
                    count = count + 1
                end
            end
            if wSum > 0 then idxVal = valSum / wSum end
        else
            local idxList = {}
            for _, id in ipairs(itemIDs) do
                if lastKnown[id] and basePrice[id] and basePrice[id] > 0 then
                    local raw = (lastKnown[id] / basePrice[id]) * 100.0
                    if raw > 250.0 then raw = 250.0 elseif raw < 35.0 then raw = 35.0 end
                    table.insert(idxList, raw)
                    totalSupply = totalSupply + (lastQty[id] or 0)
                    count = count + 1
                end
            end
            local n = #idxList
            if n > 0 then
                table.sort(idxList)
                local trim = (n >= 5) and math.max(1, math.floor(n * 0.12)) or 0
                local lo = 1 + trim
                local hi = n - trim
                if hi < lo then lo, hi = 1, n end
                local sumIdx, used = 0, 0
                for i = lo, hi do
                    sumIdx = sumIdx + idxList[i]
                    used = used + 1
                end
                idxVal = sumIdx / used
            end
        end

        if idxVal then
            table.insert(out, {
                t = bk.t,
                min = idxVal,
                med = idxVal,
                qty = totalSupply,
                constituents = count,
            })
        end
    end

    sectorIndexCache[sectorKey] = out
    return out
end
