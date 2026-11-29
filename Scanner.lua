local _, AM = ...

AM.Scanner = {}
local Scanner = AM.Scanner

local state = {
    ahOpen = false,
    scanning = false,
    fullScanning = false,
    queue = {},
    index = 0,
    currentID = nil,
    awaitingBrowseFor = nil,
    retried = false,
    timer = nil,
    statusText = "AH CLOSED",
}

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
    local rem = (AM.region.lastFullScan + FULL_SCAN_COOLDOWN) - time()
    return rem > 0 and rem or 0
end

function Scanner.GetStatus()
    return {
        ahOpen = state.ahOpen,
        scanning = state.scanning,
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

local function advanceQueue()
    cancelTimer()
    state.awaitingBrowseFor = nil
    state.index = state.index + 1
    state.timer = C_Timer.NewTimer(PACE_SECONDS, function()
        Scanner._sendNext()
    end)
end

-- Extract clearing min, quantity-weighted quartiles, total supply, and +5% wall depth for COMMODITIES
local function processCommodityResults(itemID)
    if not C_AuctionHouse then return false end
    local numRows = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
    local totalQty = C_AuctionHouse.GetCommoditySearchResultsQuantity(itemID) or 0
    if numRows == 0 or totalQty == 0 then return false end

    local minPrice = nil
    local cumQty = 0
    local q25Target = totalQty * 0.25
    local q50Target = totalQty * 0.50
    local q75Target = totalQty * 0.75
    local p25, med, p75 = nil, nil, nil
    local top5Qty = 0
    local top5Cap = nil

    for i = 1, numRows do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and info.quantity and info.quantity > 0 then
            if not minPrice then
                minPrice = info.unitPrice
                top5Cap = minPrice * 1.05
            end
            if info.unitPrice <= top5Cap then
                top5Qty = top5Qty + info.quantity
            end
            cumQty = cumQty + info.quantity
            if not p25 and cumQty >= q25Target then p25 = info.unitPrice end
            if not med and cumQty >= q50Target then med = info.unitPrice end
            if not p75 and cumQty >= q75Target then p75 = info.unitPrice end
        end
    end

    if not minPrice then return false end
    if AM.region and AM.region.realmLatest then
        AM.region.realmLatest[itemID] = { min = minPrice, qty = totalQty, listings = numRows, t = time() }
    end
    AM.Core.RecordSnapshot(itemID, {
        t = time(),
        min = minPrice,
        p25 = p25 or minPrice,
        med = med or minPrice,
        p75 = p75 or med or minPrice,
        qty = totalQty,
        top5Qty = top5Qty,
        listings = numRows,
    })
    return true
end

-- Extract clearing min, quartiles, and count for NON-COMMODITY GEAR / WEAPONS (e.g. Shadowhide Battle Axe)
local function processItemResults(itemKey)
    if not C_AuctionHouse or not itemKey or not itemKey.itemID then return false end
    local numRows = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
    if numRows == 0 then return false end

    local prices = {}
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

    if AM.region and AM.region.realmLatest then
        AM.region.realmLatest[itemKey.itemID] = { min = minPrice, qty = totalQty, listings = #prices, t = time() }
    end
    AM.Core.RecordSnapshot(itemKey.itemID, {
        t = time(),
        min = minPrice,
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
    local entry = AM.region and AM.region.watchlist[itemID]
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
    if AM.region and AM.region.realmLatest then
        AM.region.realmLatest[targetItemID] = { min = minPrice, qty = totalQty, listings = listings, t = time() }
    end
    AM.Core.RecordSnapshot(targetItemID, {
        t = time(),
        min = minPrice,
        p25 = AM.Stats.Quantile(prices, 0.25) or minPrice,
        med = AM.Stats.Quantile(prices, 0.50) or minPrice,
        p75 = AM.Stats.Quantile(prices, 0.75) or minPrice,
        qty = totalQty,
        top5Qty = totalQty,
        listings = listings,
    })
    return true
end

function Scanner._sendNext()
    cancelTimer()
    if not state.ahOpen or not state.scanning then
        finishScan()
        return
    end
    if state.index > #state.queue then
        finishScan("SCAN COMPLETE (" .. #state.queue .. " tracked)")
        return
    end

    if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
        state.timer = C_Timer.NewTimer(0.5, function() Scanner._sendNext() end)
        return
    end

    local itemID = state.queue[state.index]
    state.currentID = itemID
    state.awaitingBrowseFor = nil
    state.retried = false
    setStatus(string.format("SCANNING %d/%d", state.index, #state.queue))

    local itemKey = C_AuctionHouse.MakeItemKey(itemID)
    local sorts = {
        { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
    }
    C_AuctionHouse.SendSearchQuery(itemKey, sorts, false)

    state.timer = C_Timer.NewTimer(TIMEOUT_SECONDS, function()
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

function Scanner.ScanItemList(itemIDs)
    if not state.ahOpen then
        print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House first to scan bag items.")
        return
    end
    if state.scanning or state.fullScanning or not itemIDs or #itemIDs == 0 then return end
    state.queue = {}
    for _, id in ipairs(itemIDs) do table.insert(state.queue, id) end
    state.index = 1
    state.scanning = true
    Scanner._sendNext()
end

-- =========================================================================
-- FULL-AH SNAPSHOT SCAN (C_AuctionHouse.ReplicateItems, time-sliced <= 4ms)
-- =========================================================================
local fullFrame = CreateFrame("Frame")
local fullCtx = nil
local fullReqTimer = nil

local function cancelFullReqTimer()
    if fullReqTimer then
        fullReqTimer:Cancel()
        fullReqTimer = nil
    end
end

local function abortFullScan(msg)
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

        -- Process in <= 8ms frame slices so FPS stays smooth
        local watchlist = AM.region and AM.region.watchlist
        while ctx.idx < ctx.total do
            local repName, _, count, _, _, _, _, minBid, _, buyoutPrice, _, _, _, _, _, _, itemId =
                C_AuctionHouse.GetReplicateItemInfo(ctx.idx)
            ctx.idx = ctx.idx + 1

            if itemId and itemId > 0 then
                local price = (buyoutPrice and buyoutPrice > 0) and buyoutPrice or minBid
                local qty = (count and count > 0) and count or 1
                if price and price > 0 then
                    local unit = math.floor(price / qty + 0.5)
                    local rec = byItem[itemId]
                    if not rec then
                        rec = { min = unit, secondMin = nil, qty = qty, listings = 1, name = (repName and repName ~= "") and repName or nil }
                        if watchlist and watchlist[itemId] then
                            rec.book = { { p = unit, q = qty } }
                        end
                        byItem[itemId] = rec
                        ctx.distinct = ctx.distinct + 1
                    else
                        if unit < rec.min then
                            rec.secondMin = rec.min
                            rec.min = unit
                        elseif unit > rec.min and (not rec.secondMin or unit < rec.secondMin) then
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
            if (now - (st.lastSampleT or 0)) >= 600 then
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
            latest[itemID] = {
                min = rec.min,
                secondMin = rec.secondMin,
                qty = rec.qty,
                listings = rec.listings,
                t = now,
                name = rec.name or (prev and prev.name) or nil,
            }
        end

        local updatedWatched = 0
        for itemID in pairs(AM.region.watchlist) do
            local rec = byItem[itemID]
            if rec then
                local p25, med, p75, top5Qty = rec.min, rec.min, rec.min, rec.qty
                local hasDepth = false
                if rec.book and #rec.book > 0 then
                    table.sort(rec.book, function(a, b) return a.p < b.p end)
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
                })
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
        fullCtx = nil
        state.fullScanning = false
        setStatus(string.format("FULL AH: %s items (%.1fs)", AM.Core.FormatQty(ctx.distinct), elapsed))
        AM.Notify("FULL_SCAN_COMPLETE", ctx.total, ctx.distinct, updatedWatched)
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
    if AM.region then
        AM.region.lastFullScan = time()
    end
    setStatus("FULL AH: WAITING ON SERVER...")
    C_AuctionHouse.ReplicateItems()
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
        print("|cff38bdf8[Azeroth Meteorology]|r Open the Auction House first to scan Essentials.")
        return
    end
    if state.scanning or state.fullScanning then return end
    if type(idList) ~= "table" or #idList == 0 then return end
    state.queue = {}
    for _, id in ipairs(idList) do
        local n = tonumber(id)
        if n and n > 0 then table.insert(state.queue, n) end
    end
    if #state.queue == 0 then return end
    state.scanning = true
    state.index = 1
    Scanner._sendNext()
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
        if itemID and AM.region and (AM.region.watchlist[itemID] or isPendingSearch or (state.scanning and itemID == state.currentID)) then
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
        if state.scanning and itemID == state.currentID then
            advanceQueue()
        end

    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        local itemKey = arg1
        local itemID = itemKey and itemKey.itemID
        local found = false
        if itemID and AM.region and (AM.region.watchlist[itemID] or (state.scanning and itemID == state.currentID)) then
            found = processItemResults(itemKey)
        end
        if state.scanning and itemID == state.currentID then
            if not found and sendBrowseFallback(itemID) then
                -- Wait for AUCTION_HOUSE_BROWSE_RESULTS_UPDATED (guarded by existing timeout)
                return
            end
            advanceQueue()
        end

    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        if state.scanning and state.awaitingBrowseFor then
            processBrowseFallback(state.awaitingBrowseFor)
            advanceQueue()
        end

    elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
        -- Blizzard fires this repeatedly as item metadata streams in; only start ONCE!
        if state.fullScanning and not fullCtx then
            beginReplicateProcessing()
        end

    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if state.scanning and state.currentID and not state.retried then
            state.retried = true
            cancelTimer()
            state.timer = C_Timer.NewTimer(1.0, function() Scanner._sendNext() end)
        end

    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if state.scanning and not state.timer then
            Scanner._sendNext()
        end
    end
end)
