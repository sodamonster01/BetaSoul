local _, AM = ...

AM.Scanner = {}
local Scanner = AM.Scanner

local state = {
    ahOpen = false,
    scanning = false,
    pausedForBuy = false,
    fullScanning = false,
    queue = {},
    index = 0,
    currentID = nil,
    awaitingBrowseFor = nil,
    retried = false,
    timer = nil,
    statusText = "AH CLOSED",
}
local displayModeHooked = false

local function getUserAHBusyReason()
    if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return nil end
    if (AuctionHouseFrame.ItemSellFrame and AuctionHouseFrame.ItemSellFrame:IsShown())
        or (AuctionHouseFrame.CommoditiesSellFrame and AuctionHouseFrame.CommoditiesSellFrame:IsShown())
        or (AuctionHouseFrame.WoWTokenSellFrame and AuctionHouseFrame.WoWTokenSellFrame:IsShown()) then
        return "SELLING"
    end
    if (AuctionHouseFrame.CommoditiesBuyFrame and AuctionHouseFrame.CommoditiesBuyFrame:IsShown())
        or (AuctionHouseFrame.ItemBuyFrame and AuctionHouseFrame.ItemBuyFrame:IsShown()) then
        return "BUYING"
    end
    local dm = AuctionHouseFrameDisplayMode
    if not dm then return nil end
    local mode = AuctionHouseFrame.GetDisplayMode and AuctionHouseFrame:GetDisplayMode()
    if mode == dm.ItemSell or mode == dm.CommoditiesSell or mode == dm.WoWTokenSell then
        return "SELLING"
    end
    if mode == dm.CommoditiesBuy or mode == dm.ItemBuy then
        return "BUYING"
    end
    return nil
end

local function isUserBuyingInAH()
    return getUserAHBusyReason() ~= nil
end

local PACE_SECONDS = 0.35
local TIMEOUT_SECONDS = 4.5
local FULL_SCAN_COOLDOWN = 900 -- 15 min Blizzard ReplicateItems cooldown

local function cancelTimer()
    if state.timer then
        state.timer:Cancel()
        state.timer = nil
    end
end

function Scanner.GetFullScanCooldownRemaining()
    if not AM.region or not AM.region.lastFullScan then return 0 end
    local now = time()
    -- Protect against backward clock jumps (new-PC timezone/NTP sync or DST fall-back)
    if AM.region.lastFullScan > now then
        AM.region.lastFullScan = 0
        return 0
    end
    local rem = (AM.region.lastFullScan + FULL_SCAN_COOLDOWN) - now
    if rem > FULL_SCAN_COOLDOWN then
        AM.region.lastFullScan = 0
        return 0
    end
    return rem > 0 and rem or 0
end

function Scanner.GetStatus()
    return {
        ahOpen = state.ahOpen,
        scanning = state.scanning,
        pausedForBuy = state.pausedForBuy,
        fullScanning = state.fullScanning,
        index = state.index,
        total = #state.queue,
        statusText = state.statusText,
        fullCooldown = Scanner.GetFullScanCooldownRemaining(),
    }
end

local function setStatus(text)
    state.statusText = text
    AM.Notify("SCAN_STATUS", Scanner.GetStatus())
end

local function finishScan(reason)
    cancelTimer()
    state.scanning = false
    state.pausedForBuy = false
    state.currentID = nil
    state.awaitingBrowseFor = nil
    state.queue = {}
    state.index = 0
    if reason then
        setStatus(reason)
    elseif state.ahOpen then
        setStatus("IDLE · READY")
    else
        setStatus("AH CLOSED")
    end
end

local function pauseScanForBuy()
    if not state.scanning then return end
    cancelTimer()
    state.pausedForBuy = true
    state.currentID = nil
    state.awaitingBrowseFor = nil
    local nextStatus = "PAUSED (" .. (getUserAHBusyReason() or "BUSY") .. ")"
    if state.statusText ~= nextStatus then
        setStatus(nextStatus)
    end
    -- Lightweight safety poll in case SetDisplayMode wasn't hookable on this client
    state.timer = C_Timer.NewTimer(1.0, function()
        state.timer = nil
        if not state.ahOpen or not state.scanning then return end
        if isUserBuyingInAH() then
            pauseScanForBuy()
        else
            state.pausedForBuy = false
            Scanner._sendNext()
        end
    end)
end

local function ensureDisplayModeHook()
    if displayModeHooked then return end
    if hooksecurefunc and AuctionHouseFrame and AuctionHouseFrame.SetDisplayMode then
        displayModeHooked = true
        hooksecurefunc(AuctionHouseFrame, "SetDisplayMode", function()
            if not state.ahOpen or not state.scanning then return end
            if isUserBuyingInAH() then
                if not state.pausedForBuy then
                    pauseScanForBuy()
                end
            elseif state.pausedForBuy then
                cancelTimer()
                state.pausedForBuy = false
                state.timer = C_Timer.NewTimer(0.8, function()
                    if state.ahOpen and state.scanning and not isUserBuyingInAH() then
                        Scanner._sendNext()
                    elseif state.ahOpen and state.scanning then
                        pauseScanForBuy()
                    end
                end)
            end
        end)
    end
end

-- =========================================================================
-- DEAL ALERT CHAT PINGS (Breaker: AM.settings.dealAlertChat; nil/true = ON)
-- Announces watchlisted items at/below their Deal Alert target after a scan.
-- Once per item per AH visit, re-pinging only if the price drops further.
-- =========================================================================
local dealPinged = {}
local MAX_DEAL_PING_LINES = 5

local function announceDealHits()
    if not AM.settings or AM.settings.dealAlertChat == false then return end
    local wl = AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()
    if not AM.region or type(wl) ~= "table" then return end
    if not (AM.Stats and AM.Stats.GetItemMarketSummary and AM.Core and AM.Core.GetEffectiveWatchTarget) then return end
    local hits = 0
    for itemID, entry in pairs(wl) do
        if type(entry) == "table" and (entry.targetBuy or entry.targetPct) then
            local okS, sum = pcall(AM.Stats.GetItemMarketSummary, itemID)
            if okS and type(sum) == "table" and sum.min and sum.min > 0 then
                local eff, lbl = AM.Core.GetEffectiveWatchTarget(entry, sum.median)
                if eff and eff > 0 and sum.min <= eff then
                    local last = dealPinged[itemID]
                    if not last or sum.min < last then
                        dealPinged[itemID] = sum.min
                        hits = hits + 1
                        if hits <= MAX_DEAL_PING_LINES then
                            print(string.format("|cffffd700[AzMet DEAL HIT]|r %s at |cff34d399%s|r (target %s) — /am to open MARKET",
                                tostring(entry.name or ("Item #" .. itemID)), AM.Core.FormatGold(sum.min),
                                tostring(lbl or AM.Core.FormatGold(eff))))
                        end
                    end
                end
            end
        end
    end
    if hits > MAX_DEAL_PING_LINES then
        print(string.format("|cffffd700[AzMet DEAL HIT]|r ...and %d more deal hit(s) on your Watchlist.", hits - MAX_DEAL_PING_LINES))
    end
end

local function advanceQueue()
    cancelTimer()
    state.awaitingBrowseFor = nil
    state.index = state.index + 1
    state.timer = C_Timer.NewTimer(PACE_SECONDS, function()
        Scanner._sendNext()
    end)
end

-- Trade Goods commodity check (Herbs, Ore/Bars/Stone, Leather, Cloth, Enchanting, Elemental, Cooking mats)
local function isTradeGoodCommodity(itemID)
    if not itemID then return false end
    local classID = nil
    if C_Item and C_Item.GetItemInfoInstant then
        _, _, _, _, _, classID = C_Item.GetItemInfoInstant(itemID)
    elseif GetItemInfoInstant then
        _, _, _, _, _, classID = GetItemInfoInstant(itemID)
    end
    return classID == 7
end

-- Build a compact ascending price ladder (top N distinct price tiers) for Order Book Depth & Wall Buyout views
function Scanner.BuildCompactLadder(rawBook, maxTiers, alreadySorted)
    if type(rawBook) ~= "table" or #rawBook == 0 then return nil end
    maxTiers = maxTiers or 10
    if not alreadySorted then
        table.sort(rawBook, function(a, b) return (a.p or 0) < (b.p or 0) end)
    end
    local tiers = {}
    local tCount = 0
    for i = 1, #rawBook do
        local row = rawBook[i]
        local p = row and row.p
        local q = row and row.q
        if type(p) == "number" and p > 0 and type(q) == "number" and q > 0 then
            if tCount > 0 and tiers[tCount].p == p then
                tiers[tCount].q = tiers[tCount].q + q
            else
                if tCount >= maxTiers then break end
                tCount = tCount + 1
                tiers[tCount] = { p = p, q = q }
            end
        end
    end
    return (tCount > 0) and tiers or nil
end

-- Live order-book Air-Gap / Wall-Reset detector for commodities (ignores historical median completely).
-- Finds a cheap undercut pocket (<= 35% of live supply) with a >= 10% price gap to the next wall
-- where bulk supply (50% book median) sits at/above that wall and scooping + relisting 1c under the wall
-- clears >= 1s net profit and >= 6% ROI after the 5% AH cut.
function Scanner.ComputeCommodityAirGap(rawBook, totalQty, listings, nowTs, alreadySorted)
    if type(rawBook) ~= "table" or #rawBook < 2 then return nil end
    if (totalQty or 0) < 15 or (listings or 0) < 3 then return nil end

    if not alreadySorted then
        table.sort(rawBook, function(a, b) return a.p < b.p end)
    end
    local tiers = {}
    local tCount = 0
    for i = 1, #rawBook do
        local row = rawBook[i]
        local p, q = row.p, row.q
        if p and p > 0 and q and q > 0 then
            if tCount > 0 and tiers[tCount].p == p then
                tiers[tCount].q = tiers[tCount].q + q
            else
                tCount = tCount + 1
                tiers[tCount] = { p = p, q = q }
            end
        end
    end
    if tCount < 2 then return nil end

    -- Volume-weighted 50% bulk supply price of TODAY's live order book
    local halfTarget = totalQty * 0.50
    local cum = 0
    local bulkPrice = tiers[tCount].p
    for i = 1, tCount do
        cum = cum + tiers[i].q
        if cum >= halfTarget then
            bulkPrice = tiers[i].p
            break
        end
    end
    if not bulkPrice or bulkPrice <= 0 then return nil end

    local maxScoopQty = math.floor(totalQty * 0.35)
    if maxScoopQty < 1 then return nil end

    local scoopQty = 0
    local scoopCost = 0
    local best = nil

    for k = 1, tCount - 1 do
        scoopQty = scoopQty + tiers[k].q
        scoopCost = scoopCost + (tiers[k].p * tiers[k].q)
        if scoopQty > maxScoopQty then break end

        local topBuy = tiers[k].p
        local nextWall = tiers[k + 1].p
        local avgBuy = math.floor((scoopCost / scoopQty) + 0.5)
        if avgBuy >= 10 and nextWall > topBuy then
            local gapPct = ((nextWall - topBuy) / topBuy) * 100
            if gapPct >= 10 and bulkPrice >= (nextWall * 0.98) then
                local wallRelist = math.max(1, nextWall - 1)
                local wallNetUnit = math.floor(wallRelist * 0.95)
                local wallProfit = (wallNetUnit * scoopQty) - scoopCost
                local wallRoiPct = (scoopCost > 0) and ((wallProfit / scoopCost) * 100) or 0
                if wallProfit >= 100 and wallRoiPct >= 6 then
                    local bulkRelist = math.max(wallRelist, bulkPrice - 1)
                    local bulkNetUnit = math.floor(bulkRelist * 0.95)
                    local bulkProfit = (bulkNetUnit * scoopQty) - scoopCost
                    if (not best) or (wallProfit > best.wp) then
                        best = {
                            sq = scoopQty,
                            sc = scoopCost,
                            ab = avgBuy,
                            nw = nextWall,
                            bp = bulkPrice,
                            wp = wallProfit,
                            bp2 = bulkProfit,
                            gp = math.floor(gapPct + 0.5),
                            t = nowTs or time(),
                        }
                    end
                end
            end
        end
    end

    return best
end

-- Extract clearing min, quantity-weighted quartiles, total supply, and +5% wall depth for COMMODITIES
local function processCommodityResults(itemID)
    if not C_AuctionHouse then return false end
    local numRows = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
    local totalQty = C_AuctionHouse.GetCommoditySearchResultsQuantity(itemID) or 0
    if numRows == 0 or totalQty == 0 then return false end

    local minPrice = nil
    local secondMin = nil
    local topPriceQty = 0
    local cumQty = 0
    local q25Target = totalQty * 0.25
    local q50Target = totalQty * 0.50
    local q75Target = totalQty * 0.75
    local p25, med, p75 = nil, nil, nil
    local top5Qty = 0
    local top5Cap = nil
    local collectGap = isTradeGoodCommodity(itemID)
    local book = {}

    for i = 1, numRows do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and info.quantity and info.quantity > 0 then
            if not minPrice then
                minPrice = info.unitPrice
                top5Cap = minPrice * 1.05
                if info.quantity >= 2 then
                    secondMin = info.unitPrice
                end
            elseif not secondMin then
                secondMin = info.unitPrice
            end
            if info.unitPrice == minPrice then
                topPriceQty = topPriceQty + info.quantity
            end
            if info.unitPrice <= top5Cap then
                top5Qty = top5Qty + info.quantity
            end
            cumQty = cumQty + info.quantity
            if not p25 and cumQty >= q25Target then p25 = info.unitPrice end
            if not med and cumQty >= q50Target then med = info.unitPrice end
            if not p75 and cumQty >= q75Target then p75 = info.unitPrice end
            table.insert(book, { p = info.unitPrice, q = info.quantity })
        end
    end

    if not minPrice then return false end
    local nowTs = time()
    local gap = collectGap and Scanner.ComputeCommodityAirGap(book, totalQty, numRows, nowTs) or nil
    local ladder = Scanner.BuildCompactLadder(book, 10)
    if AM.region and AM.region.realmLatest then
        local prev = AM.region.realmLatest[itemID]
        AM.region.realmLatest[itemID] = {
            min = minPrice,
            secondMin = secondMin or minPrice,
            topPriceQty = topPriceQty,
            qty = totalQty,
            listings = numRows,
            t = nowTs,
            name = prev and prev.name or nil,
            gap = gap,
            ladder = ladder,
        }
    end
    AM.Core.RecordSnapshot(itemID, {
        t = nowTs,
        min = minPrice,
        secondMin = secondMin or minPrice,
        p25 = p25 or minPrice,
        med = med or minPrice,
        p75 = p75 or med or minPrice,
        qty = totalQty,
        top5Qty = top5Qty,
        listings = numRows,
        hasDepth = true,
    })
    return true
end

-- Extract clearing min, quartiles, and count for NON-COMMODITY GEAR / WEAPONS (e.g. Shadowhide Battle Axe)
local function processItemResults(itemKey)
    if not C_AuctionHouse or not itemKey or not itemKey.itemID then return false end
    local numRows = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
    if numRows == 0 then return false end

    local prices = {}
    local book = {}
    local totalQty = 0
    for i = 1, numRows do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info then
            local price = info.buyoutAmount
            if not price or price <= 0 then
                price = info.bidAmount
            end
            local qty = info.quantity or 1
            if price and price > 0 then
                local unit = math.floor(price / math.max(1, qty) + 0.5)
                table.insert(prices, unit)
                table.insert(book, { p = unit, q = qty })
                totalQty = totalQty + qty
            end
        end
    end

    if #prices == 0 then return false end
    table.sort(prices)
    local minPrice = prices[1]
    local top5Cap = minPrice * 1.05
    local top5Qty = 0
    for i = 1, #prices do
        if prices[i] <= top5Cap then top5Qty = top5Qty + 1 end
    end

    local secondMin = prices[2] or minPrice
    local ladder = Scanner.BuildCompactLadder(book, 10)
    if AM.region and AM.region.realmLatest then
        local prev = AM.region.realmLatest[itemKey.itemID]
        AM.region.realmLatest[itemKey.itemID] = {
            min = minPrice,
            secondMin = secondMin,
            qty = totalQty,
            listings = #prices,
            t = time(),
            name = prev and prev.name or nil,
            gap = prev and prev.gap or nil,
            ladder = ladder,
        }
    end
    AM.Core.RecordSnapshot(itemKey.itemID, {
        t = time(),
        min = minPrice,
        secondMin = secondMin,
        p25 = AM.Stats.Quantile(prices, 0.25) or minPrice,
        med = AM.Stats.Quantile(prices, 0.50) or minPrice,
        p75 = AM.Stats.Quantile(prices, 0.75) or minPrice,
        qty = totalQty,
        top5Qty = top5Qty,
        listings = #prices,
    })
    return true
end

-- Fallback for random-suffix gear (e.g. "Defender Boots of the Owl / Eagle"):
-- Queries Browse by exact item name and aggregates every matching itemID across all suffixes.
local function sendBrowseFallback(itemID)
    if isUserBuyingInAH() then return false end
    local wl = AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()
    local entry = wl and wl[itemID]
    local name = entry and entry.name
    if not name or name == "" or name:match("^Item #") or not C_AuctionHouse or not C_AuctionHouse.SendBrowseQuery then
        return false
    end
    state.awaitingBrowseFor = itemID
    local query = {
        searchString = name,
        sorts = {
            { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
        },
        filters = {},
    }
    local ok = pcall(C_AuctionHouse.SendBrowseQuery, query)
    return ok
end

local function processBrowseFallback(targetItemID)
    if not C_AuctionHouse or not C_AuctionHouse.GetBrowseResults then return false end
    local results = C_AuctionHouse.GetBrowseResults()
    if not results or #results == 0 then return false end

    local minPrice = nil
    local prices = {}
    local totalQty = 0
    local listings = 0
    for i = 1, #results do
        local r = results[i]
        if r and r.itemKey and r.itemKey.itemID == targetItemID and r.minPrice and r.minPrice > 0 then
            if not minPrice or r.minPrice < minPrice then
                minPrice = r.minPrice
            end
            table.insert(prices, r.minPrice)
            totalQty = totalQty + (r.totalQuantity or 1)
            listings = listings + 1
        end
    end

    if not minPrice then return false end
    table.sort(prices)
    local secondMin = prices[2] or minPrice
    if AM.region and AM.region.realmLatest then
        local prev = AM.region.realmLatest[targetItemID]
        AM.region.realmLatest[targetItemID] = {
            min = minPrice,
            secondMin = secondMin,
            qty = totalQty,
            listings = listings,
            t = time(),
            name = prev and prev.name or nil,
            gap = prev and prev.gap or nil,
            ladder = prev and prev.ladder or nil,
        }
    end
    AM.Core.RecordSnapshot(targetItemID, {
        t = time(),
        min = minPrice,
        secondMin = secondMin,
        p25 = AM.Stats.Quantile(prices, 0.25) or minPrice,
        med = AM.Stats.Quantile(prices, 0.50) or minPrice,
        p75 = AM.Stats.Quantile(prices, 0.75) or minPrice,
        qty = totalQty,
        top5Qty = totalQty,
        listings = listings,
    })
    return true
end

function Scanner._sendNext(isRetry)
    cancelTimer()
    if not state.ahOpen or not state.scanning then
        finishScan()
        return
    end
    if isUserBuyingInAH() then
        pauseScanForBuy()
        return
    end
    state.pausedForBuy = false
    if state.index > #state.queue then
        finishScan("SCAN COMPLETE (" .. #state.queue .. " tracked)")
        pcall(announceDealHits)
        return
    end

    if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
        state.timer = C_Timer.NewTimer(0.5, function()
            state.timer = nil
            Scanner._sendNext(isRetry)
        end)
        return
    end

    local itemID = state.queue[state.index]
    state.currentID = itemID
    state.awaitingBrowseFor = nil
    if not isRetry then
        state.retried = false
    end
    setStatus(string.format("SCANNING %d/%d", state.index, #state.queue))

    local itemKey = C_AuctionHouse.MakeItemKey(itemID)
    local sorts = {
        { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
    }
    local ok = pcall(C_AuctionHouse.SendSearchQuery, itemKey, sorts, false)
    if not ok then
        advanceQueue()
        return
    end

    state.timer = C_Timer.NewTimer(TIMEOUT_SECONDS, function()
        state.timer = nil
        if state.scanning and state.currentID == itemID then
            advanceQueue()
        end
    end)
end

function Scanner.StartScan(manual)
    if not state.ahOpen then
        if manual then
            print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House first to scan.")
        end
        return
    end
    if state.scanning or state.fullScanning then return end

    local wl = AM.Core.GetSortedWatchlist()
    if #wl == 0 then
        setStatus("NO ITEMS TRACKED")
        return
    end

    state.queue = {}
    for _, entry in ipairs(wl) do
        table.insert(state.queue, entry.id)
    end
    state.index = 1
    state.scanning = true
    Scanner._sendNext()
end

function Scanner.ScanSingle(itemID)
    if not state.ahOpen or state.scanning or state.fullScanning then return end
    state.queue = { itemID }
    state.index = 1
    state.scanning = true
    Scanner._sendNext()
end

function Scanner.StopScan()
    if state.scanning then
        finishScan("AH OPEN")
    end
end

-- =========================================================================
-- FULL-AH SNAPSHOT SCAN (C_AuctionHouse.ReplicateItems, time-sliced <= 4ms)
-- =========================================================================
local fullFrame = CreateFrame("Frame")
local fullCtx = nil
local fullReqTimer = nil

local function probeCall(method, ...)
    local probe = AM.SuffixProbe
    if not probe or not probe.IsEnabled() then return end
    local ok = pcall(probe[method], ...)
    if not ok then probe.Failed() end
end

local function cancelFullReqTimer()
    if fullReqTimer then
        fullReqTimer:Cancel()
        fullReqTimer = nil
    end
end

local function abortFullScan(msg)
    probeCall("FullFinished", "aborted")
    cancelFullReqTimer()
    fullFrame:SetScript("OnUpdate", nil)
    fullCtx = nil
    state.fullScanning = false
    setStatus(msg or (state.ahOpen and "IDLE · READY" or "AH CLOSED"))
end

local function beginReplicateProcessing()
    if not C_AuctionHouse or not C_AuctionHouse.GetNumReplicateItems then
        abortFullScan("REPLICATE UNAVAILABLE")
        return
    end
    local total = C_AuctionHouse.GetNumReplicateItems() or 0
    if total == 0 then
        abortFullScan("FULL SCAN: 0 AUCTIONS")
        return
    end

    cancelFullReqTimer()
    fullCtx = {
        idx = 0,
        total = total,
        byItem = {}, -- [itemID] = { min = copper, qty = n, listings = n }
        isTG = {},   -- memoized classID == 7 Trade Goods commodity flag
        distinct = 0,
        startedAt = debugprofilestop(),
        lastUiTick = 0,
    }

    fullFrame:SetScript("OnUpdate", function()
        if not fullCtx then
            fullFrame:SetScript("OnUpdate", nil)
            return
        end
        local sliceStart = debugprofilestop()
        local ctx = fullCtx
        local byItem = ctx.byItem
        local isTG = ctx.isTG

        -- Process in <= 8ms frame slices so FPS stays smooth
        local watchlist = AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()
        while ctx.idx < ctx.total do
            local repName, _, count, _, _, _, _, minBid, _, buyoutPrice, _, _, _, _, _, _, itemId =
                C_AuctionHouse.GetReplicateItemInfo(ctx.idx)
            probeCall("ObserveFull", ctx.idx, ctx.total, itemId, buyoutPrice, minBid)
            ctx.idx = ctx.idx + 1

            if itemId and itemId > 0 then
                local hasBuyout = (buyoutPrice and buyoutPrice > 0)
                local qty = (count and count > 0) and count or 1
                -- Only use buyout auctions for market floor/order-book pricing (prevents 1c bid-only auctions from poisoning deals & Air-Gap!)
                if hasBuyout then
                    local unit = math.floor(buyoutPrice / qty + 0.5)
                    if unit > 0 then
                        local rec = byItem[itemId]
                        if not rec then
                            local tg = isTG[itemId]
                            if tg == nil then
                                tg = isTradeGoodCommodity(itemId)
                                isTG[itemId] = tg
                            end
                            rec = {
                                min = unit,
                                secondMin = (qty >= 2) and unit or nil,
                                topPriceQty = qty,
                                qty = qty,
                                listings = 1,
                                isTG = tg,
                                name = (repName and repName ~= "") and repName or nil,
                            }
                            if (watchlist and watchlist[itemId]) or tg then
                                rec.book = { { p = unit, q = qty } }
                            end
                            byItem[itemId] = rec
                            ctx.distinct = ctx.distinct + 1
                        else
                            if unit < rec.min then
                                rec.secondMin = (qty >= 2) and unit or rec.min
                                rec.min = unit
                                rec.topPriceQty = qty
                            elseif unit == rec.min then
                                rec.secondMin = rec.min
                                rec.topPriceQty = (rec.topPriceQty or 0) + qty
                            elseif (not rec.secondMin) or unit < rec.secondMin then
                                rec.secondMin = unit
                            end
                            rec.qty = rec.qty + qty
                            rec.listings = rec.listings + 1
                            if (not rec.name) and repName and repName ~= "" then rec.name = repName end
                            if rec.book then
                                table.insert(rec.book, { p = unit, q = qty })
                            end
                        end
                    end
                end
            end

            if (ctx.idx % 400 == 0) and (debugprofilestop() - sliceStart) >= 8.0 then
                local nowMs = debugprofilestop()
                if (nowMs - ctx.lastUiTick) >= 250 then
                    ctx.lastUiTick = nowMs
                    local pct = math.floor((ctx.idx / ctx.total) * 100)
                    state.statusText = string.format("INDEXING AH %d%% (%s/%s)", pct, AM.Core.FormatQty(ctx.idx), AM.Core.FormatQty(ctx.total))
                    AM.Notify("SCAN_PROGRESS", state.statusText)
                end
                return
            end
        end

        -- Done! Commit realmLatest + update every tracked watchlist item + record realm pulse
        fullFrame:SetScript("OnUpdate", nil)
        local now = time()
        AM.region.lastFullScan = now
        local latest = AM.region.realmLatest
        if type(AM.region.realmStats) ~= "table" then AM.region.realmStats = {} end
        local rStats = AM.region.realmStats
        local pulses = (type(AM.region.macroPulses) == "table") and AM.region.macroPulses or {}
        local nPulses = #pulses
        for itemID, rec in pairs(byItem) do
            local prev = latest[itemID]
            local st = rStats[itemID]
            if not st then
                st = { p = {}, ts = {}, q = {} }
                rStats[itemID] = st
            end
            if type(st.p) ~= "table" then st.p = {} end
            -- Keep parallel timestamp & qty arrays aligned with any legacy price-only realmStats
            if type(st.ts) ~= "table" or #st.ts < #st.p then
                local newTs = (type(st.ts) == "table") and st.ts or {}
                local nP = #st.p
                local fbEnd = (st.lastSampleT and st.lastSampleT > 0) and st.lastSampleT or (prev and prev.t) or now
                for i = 1, nP do
                    if type(newTs[i]) ~= "number" or newTs[i] <= 0 then
                        local pulse = (nPulses >= nP) and pulses[nPulses - nP + i] or nil
                        newTs[i] = (pulse and pulse.t) or (fbEnd - ((nP - i) * 900))
                    end
                end
                st.ts = newTs
            end
            if type(st.q) ~= "table" or #st.q < #st.p then
                local newQ = (type(st.q) == "table") and st.q or {}
                for i = 1, #st.p do
                    if type(newQ[i]) ~= "number" then newQ[i] = 0 end
                end
                st.q = newQ
            end
            if prev and prev.t and (now - prev.t) >= 60 then
                st.prevMin = prev.min
                st.prevQty = prev.qty
                st.prevT = prev.t
            end
            if (now >= (st.lastSampleT or 0)) and (now - (st.lastSampleT or 0)) >= 600 then
                table.insert(st.p, rec.min)
                table.insert(st.ts, now)
                table.insert(st.q, rec.qty or 1)
                while #st.p > 24 do
                    table.remove(st.p, 1)
                    if #st.ts > 0 then table.remove(st.ts, 1) end
                    if #st.q > 0 then table.remove(st.q, 1) end
                end
                st.lastSampleT = now
            elseif #st.p == 0 then
                st.p[1] = rec.min
                st.ts[1] = now
                st.q[1] = rec.qty or 1
                st.lastSampleT = now
            else
                local idx = #st.p
                st.p[idx] = rec.min
                st.ts[idx] = now
                st.q[idx] = rec.qty or 1
            end
            local gap = nil
            local ladder = nil
            if rec.book and #rec.book > 0 then
                -- Sort ONCE per item (instead of 3x across AirGap, Ladder, and Watchlist quartiles!)
                table.sort(rec.book, function(a, b) return (a.p or 0) < (b.p or 0) end)
                rec._sorted = true
                if rec.isTG then
                    gap = Scanner.ComputeCommodityAirGap(rec.book, rec.qty, rec.listings, now, true)
                end
                ladder = Scanner.BuildCompactLadder(rec.book, 10, true)
            end
            latest[itemID] = {
                min = rec.min,
                secondMin = rec.secondMin,
                topPriceQty = rec.topPriceQty,
                qty = rec.qty,
                listings = rec.listings,
                t = now,
                name = rec.name or (prev and prev.name) or nil,
                gap = gap,
                ladder = ladder,
            }
        end

        local updatedWatched = 0
        for itemID in pairs(AM.Core.GetWatchlist()) do
            local rec = byItem[itemID]
            if rec then
                local p25, med, p75, top5Qty = rec.min, rec.min, rec.min, rec.qty
                local hasDepth = false
                if rec.book and #rec.book > 0 then
                    if not rec._sorted then
                        table.sort(rec.book, function(a, b) return (a.p or 0) < (b.p or 0) end)
                    end
                    local totalQty = rec.qty or 0
                    local q25Target = totalQty * 0.25
                    local q50Target = totalQty * 0.50
                    local q75Target = totalQty * 0.75
                    local cumQty = 0
                    local top5Cap = rec.min * 1.05
                    local t5 = 0
                    local bp25, bmed, bp75 = nil, nil, nil
                    for i = 1, #rec.book do
                        local row = rec.book[i]
                        if row.p <= top5Cap then t5 = t5 + row.q end
                        cumQty = cumQty + row.q
                        if not bp25 and cumQty >= q25Target then bp25 = row.p end
                        if not bmed and cumQty >= q50Target then bmed = row.p end
                        if not bp75 and cumQty >= q75Target then bp75 = row.p end
                    end
                    p25 = bp25 or rec.min
                    med = bmed or p25
                    p75 = bp75 or med
                    top5Qty = t5 > 0 and t5 or rec.qty
                    hasDepth = true
                end
                AM.Core.RecordSnapshot(itemID, {
                    t = now,
                    min = rec.min,
                    secondMin = rec.secondMin,
                    p25 = p25,
                    med = med,
                    p75 = p75,
                    qty = rec.qty,
                    top5Qty = top5Qty,
                    listings = rec.listings,
                    hasDepth = hasDepth,
                }, true)
                updatedWatched = updatedWatched + 1
            end
        end

        table.insert(AM.region.macroPulses, {
            t = now,
            auctions = ctx.total,
            items = ctx.distinct,
        })
        while #AM.region.macroPulses > 360 do
            table.remove(AM.region.macroPulses, 1)
        end

        local elapsed = (debugprofilestop() - ctx.startedAt) / 1000.0
        probeCall("FullFinished", "complete")
        fullCtx = nil
        state.fullScanning = false
        setStatus(string.format("FULL AH: %s items (%.1fs)", AM.Core.FormatQty(ctx.distinct), elapsed))
        AM.Notify("FULL_SCAN_COMPLETE", ctx.total, ctx.distinct, updatedWatched)
        pcall(announceDealHits)
    end)
end

function Scanner.StartFullScan()
    if not state.ahOpen then
        print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House first for a Full AH scan.")
        return
    end
    if state.fullScanning then return end
    if state.scanning then finishScan() end

    local cd = Scanner.GetFullScanCooldownRemaining()
    if cd > 0 then
        local m = math.floor(cd / 60)
        local s = cd % 60
        setStatus(string.format("FULL AH CD %dm%02ds", m, s))
        return
    end
    if not C_AuctionHouse or not C_AuctionHouse.ReplicateItems then
        setStatus("REPLICATE UNSUPPORTED")
        return
    end

    state.fullScanning = true
    setStatus("FULL AH: WAITING ON SERVER...")
    local ok = pcall(C_AuctionHouse.ReplicateItems)
    if not ok then
        abortFullScan("FULL AH FAILED")
        return
    end
    if AM.region then
        AM.region.lastFullScan = time()
    end
    cancelFullReqTimer()
    fullReqTimer = C_Timer.NewTimer(45.0, function()
        if state.fullScanning and not fullCtx then
            abortFullScan("FULL AH TIMED OUT (15m CD)")
        end
    end)
end

-- =========================================================================
-- LIVE COMMODITY STACK QUOTER (MARKET -> ESSENTIALS, 100% TAINT-FREE)
-- Forever 1.60.1 restricts StartCommoditiesPurchase to Blizzard's own AH UI.
-- Click 1: SendSearchQuery -> computes exact multi-tier copper cost for 1 stack.
-- Click 2: Opens that exact item directly in Blizzard's Auction House pane.
-- =========================================================================
local pendingBuy = nil
local buyTimeoutTimer = nil

local function clearBuyTimeout()
    if buyTimeoutTimer then
        buyTimeoutTimer:Cancel()
        buyTimeoutTimer = nil
    end
end

function Scanner.GetPendingBuy()
    if pendingBuy and pendingBuy.expiresAt and time() > pendingBuy.expiresAt then
        clearBuyTimeout()
        pendingBuy = nil
    end
    return pendingBuy
end

function Scanner.CancelPendingBuy()
    clearBuyTimeout()
    pendingBuy = nil
    AM.Notify("ESSENTIALS_BUY_UPDATED")
end

-- Calculate exact copper cost for buying `qty` units from currently loaded commodity search results
local function calcLoadedCommodityStackCost(itemID, qty)
    if not C_AuctionHouse or not C_AuctionHouse.GetNumCommoditySearchResults then return nil, 0 end
    local numRows = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
    local avail = (C_AuctionHouse.GetCommoditySearchResultsQuantity and C_AuctionHouse.GetCommoditySearchResultsQuantity(itemID)) or 0
    if numRows == 0 or avail < qty then return nil, avail end
    local rem = qty
    local total = 0
    for i = 1, numRows do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and info.quantity and info.quantity > 0 then
            local take = math.min(rem, info.quantity)
            total = total + (take * info.unitPrice)
            rem = rem - take
            if rem <= 0 then break end
        end
    end
    if rem > 0 then return nil, avail end
    return total, avail
end

function Scanner.StartEssentialQuote(itemID, qty, itemName)
    itemID = tonumber(itemID)
    qty = tonumber(qty) or 1
    if not state.ahOpen then
        print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House first to quote Essentials.")
        return false
    end
    if InCombatLockdown and InCombatLockdown() then return false end
    if not itemID or itemID <= 0 or qty <= 0 then return false end

    if not (C_AuctionHouse and C_AuctionHouse.SendSearchQuery and C_AuctionHouse.MakeItemKey) then
        if AM.Core and AM.Core.SearchAHItem and itemName then
            AM.Core.SearchAHItem(itemName)
        end
        return false
    end

    if state.scanning then finishScan() end
    clearBuyTimeout()

    pendingBuy = {
        itemID = itemID,
        qty = qty,
        name = itemName or ("Item #" .. itemID),
        status = "SEARCHING",
        unitPrice = nil,
        totalPrice = nil,
        avail = 0,
        expiresAt = time() + 15,
    }
    AM.Notify("ESSENTIALS_BUY_UPDATED")

    local itemKey = C_AuctionHouse.MakeItemKey(itemID)
    local sorts = {
        { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
    }
    local ok = pcall(C_AuctionHouse.SendSearchQuery, itemKey, sorts, false)
    if not ok then
        pendingBuy = nil
        AM.Notify("ESSENTIALS_BUY_UPDATED")
        if AM.Core and AM.Core.SearchAHItem and itemName then
            AM.Core.SearchAHItem(itemName)
        end
        return false
    end

    buyTimeoutTimer = C_Timer.NewTimer(5.0, function()
        buyTimeoutTimer = nil
        if pendingBuy and pendingBuy.status == "SEARCHING" and pendingBuy.itemID == itemID then
            print(string.format("|cff38bdf8[Azeroth Meteorology]|r Search timed out for %s — try clicking again.",
                tostring(pendingBuy.name)))
            pendingBuy = nil
            AM.Notify("ESSENTIALS_BUY_UPDATED")
        end
    end)
    return true
end

function Scanner.OpenEssentialInAH(itemName)
    if not state.ahOpen then
        print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House first.")
        return false
    end
    if AM.Core and AM.Core.SearchAHItem and itemName then
        local ok, msg = AM.Core.SearchAHItem(itemName)
        if not ok and msg then
            print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
        end
        return ok
    end
    return false
end

function Scanner.ScanItemList(idList)
    if not state.ahOpen then
        print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House first to scan items.")
        return
    end
    if state.scanning or state.fullScanning then return end
    if type(idList) ~= "table" or #idList == 0 then return end
    local seen = {}
    state.queue = {}
    for _, id in ipairs(idList) do
        local n = tonumber(id)
        if n and n > 0 and not seen[n] then
            seen[n] = true
            table.insert(state.queue, n)
        end
    end
    if #state.queue == 0 then return end
    state.scanning = true
    state.index = 1
    Scanner._sendNext()
end

-- Targeted 1-click Live Undercut Scan: refreshes current char's owned auctions & scans ONLY those item IDs
function Scanner.ScanOwnedOrders()
    if not state.ahOpen then
        print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House first to check undercuts.")
        return false
    end
    if state.scanning or state.fullScanning then
        print("|cff38bdf8[Azeroth Meteorology]|r A scan is already running.")
        return false
    end
    if AM.Ledger and AM.Ledger.QueryOwnedOrders then
        AM.Ledger.QueryOwnedOrders()
    end
    local curChar = AM.Ledger and AM.Ledger.GetCharKey and AM.Ledger.GetCharKey() or nil
    local list = (curChar and AM.region and AM.region.ownedOrders) and AM.region.ownedOrders[curChar] or nil
    if type(list) ~= "table" or #list == 0 then
        print("|cff38bdf8[Azeroth Meteorology]|r No active auctions found for " .. tostring(curChar or "this character") .. ". Click QUERY ORDERS first if you just posted.")
        return false
    end
    local ids = {}
    local seen = {}
    for _, o in ipairs(list) do
        local id = type(o) == "table" and tonumber(o.itemID) or nil
        if id and id > 0 and not seen[id] then
            seen[id] = true
            table.insert(ids, id)
        end
    end
    if #ids == 0 then return false end
    setStatus(string.format("UNDERCUT CHECK (%d items)", #ids))
    Scanner.ScanItemList(ids)
    return true
end

-- Event driver
local evFrame = CreateFrame("Frame")
evFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
evFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
evFrame:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
evFrame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
evFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
evFrame:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
evFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
evFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")

evFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "AUCTION_HOUSE_SHOW" then
        state.ahOpen = true
        ensureDisplayModeHook()
        for k in pairs(dealPinged) do dealPinged[k] = nil end
        setStatus("AH OPEN")
        if AM.settings and AM.settings.autoScanOnAH then
            C_Timer.After(0.6, function()
                if state.ahOpen and not state.scanning and not state.fullScanning then
                    Scanner.StartScan(false)
                end
            end)
        end

    elseif event == "AUCTION_HOUSE_CLOSED" then
        state.ahOpen = false
        clearBuyTimeout()
        if pendingBuy then
            pendingBuy = nil
            AM.Notify("ESSENTIALS_BUY_UPDATED")
        end
        if state.fullScanning then
            abortFullScan("AH CLOSED")
        else
            finishScan("AH CLOSED")
        end

    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        local itemID = arg1
        local isPendingSearch = pendingBuy and pendingBuy.status == "SEARCHING" and pendingBuy.itemID == itemID
        if itemID and AM.region and (AM.Core.GetWatchlist()[itemID] or isPendingSearch or (state.scanning and itemID == state.currentID)) then
            processCommodityResults(itemID)
        end
        if isPendingSearch then
            clearBuyTimeout()
            local totalCost, avail = calcLoadedCommodityStackCost(itemID, pendingBuy.qty or 1)
            if not totalCost then
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Only %d %s listed on AH right now (need %d).",
                    avail or 0, tostring(pendingBuy.name), pendingBuy.qty or 1))
                pendingBuy = nil
            else
                pendingBuy.status = "QUOTED"
                pendingBuy.totalPrice = totalCost
                pendingBuy.unitPrice = math.floor(totalCost / math.max(1, pendingBuy.qty or 1) + 0.5)
                pendingBuy.avail = avail or 0
                pendingBuy.expiresAt = time() + 60
                print(string.format("|cff34d399[Azeroth Meteorology]|r Live quote: %s x%d = %s (%s on AH). Click Open AH to buy.",
                    tostring(pendingBuy.name), pendingBuy.qty or 1,
                    AM.Core.FormatGold(totalCost), AM.Core.FormatQty(avail or 0)))
            end
            AM.Notify("ESSENTIALS_BUY_UPDATED")
        end
        if state.scanning and (not state.pausedForBuy) and itemID == state.currentID then
            advanceQueue()
        end

    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        probeCall("ObserveItem", arg1)
        local itemKey = arg1
        local itemID = itemKey and itemKey.itemID
        local found = false
        if itemID and AM.region and (AM.Core.GetWatchlist()[itemID] or (state.scanning and itemID == state.currentID)) then
            found = processItemResults(itemKey)
        end
        if state.scanning and (not state.pausedForBuy) and itemID == state.currentID then
            if not found and sendBrowseFallback(itemID) then
                -- Wait for AUCTION_HOUSE_BROWSE_RESULTS_UPDATED (guarded by existing timeout)
                return
            end
            advanceQueue()
        end

    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        probeCall("ObserveBrowse")
        if state.scanning and (not state.pausedForBuy) and state.awaitingBrowseFor then
            processBrowseFallback(state.awaitingBrowseFor)
            advanceQueue()
        end

    elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
        -- Blizzard fires this repeatedly as item metadata streams in; only start ONCE!
        if state.fullScanning and not fullCtx then
            beginReplicateProcessing()
        end

    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if state.scanning and (not state.pausedForBuy) and state.currentID and not state.retried then
            state.retried = true
            cancelTimer()
            state.timer = C_Timer.NewTimer(1.0, function()
                state.timer = nil
                Scanner._sendNext(true)
            end)
        end

    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if state.scanning and (not state.pausedForBuy) and (not state.timer) and (not isUserBuyingInAH()) then
            Scanner._sendNext()
        end
    end
end)
