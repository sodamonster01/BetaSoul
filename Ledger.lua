local _, AM = ...

AM.Ledger = {}
local Ledger = AM.Ledger

local bankOpen = false
local pendingBuy = nil
local recentBuys = {} -- [lowerName] = { qty = n, spent = copper, t = ts }

function Ledger.GetCharKey()
    local name = (UnitName and UnitName("player")) or "Unknown"
    return tostring(name)
end

-- =========================================================================
-- 1. MAILBOX INVOICE CAPTURE (Sales, AH Buys, & Lost Deposits / Boomerangs)
-- =========================================================================
local function parseSubjectItem(raw)
    if not raw then return "Unknown Item", 1 end
    local base, qStr = raw:match("^(.-)%s*%((%d+)%)%s*$")
    if base and qStr then
        return base, tonumber(qStr) or 1
    end
    return raw, 1
end

-- Estimate Classic AH deposit when exact post-time deposit wasn't captured
function Ledger.EstimateDeposit(itemID, qty, durIdx)
    qty = math.max(1, tonumber(qty) or 1)
    durIdx = tonumber(durIdx) or (AM.settings and tonumber(AM.settings.sellDuration)) or 2
    if itemID and itemID > 0 and C_AuctionHouse and C_AuctionHouse.CalculateCommodityDeposit then
        local ok, dep = pcall(C_AuctionHouse.CalculateCommodityDeposit, itemID, durIdx, qty)
        if ok and type(dep) == "number" and dep > 0 then
            return math.floor(dep + 0.5)
        end
    end
    local sellPrice = 0
    if itemID and itemID > 0 then
        local _, _, _, _, _, _, _, _, _, _, sp = AM.Core.GetItemInfo(itemID)
        sellPrice = tonumber(sp) or 0
        if sellPrice <= 0 and AM.db and type(AM.db.itemCache) == "table" and type(AM.db.itemCache[itemID]) == "table" then
            sellPrice = tonumber(AM.db.itemCache[itemID].sp) or 0
        end
    end
    if sellPrice <= 0 then return 0 end
    local mult = (durIdx == 1) and 0.15 or ((durIdx == 3) and 0.60 or 0.30)
    return math.max(1, math.floor(sellPrice * qty * mult + 0.5))
end

-- Record exact deposit paid at auction-post time so expired/cancelled boomerangs log true copper lost
function Ledger.RecordPostedDeposit(itemID, itemName, qty, deposit, durIdx)
    if not AM.region or not AM.region.ledger then return end
    deposit = math.floor((tonumber(deposit) or 0) + 0.5)
    if deposit <= 0 then return end
    qty = math.max(1, tonumber(qty) or 1)
    local name = itemName
    if (not name or name == "") and itemID and AM.Core and AM.Core.GetItemInfo then
        name = AM.Core.GetItemInfo(itemID)
    end
    local norm = (type(name) == "string" and name ~= "") and name:lower() or nil
    if not norm then return end
    local ledger = AM.region.ledger
    if type(ledger.postedDeps) ~= "table" then ledger.postedDeps = {} end
    local qList = ledger.postedDeps[norm]
    if type(qList) ~= "table" then
        qList = {}
        ledger.postedDeps[norm] = qList
    end
    local now = time()
    table.insert(qList, {
        t = now,
        char = Ledger.GetCharKey(),
        itemID = tonumber(itemID),
        qty = qty,
        deposit = deposit,
        dur = tonumber(durIdx) or 2,
    })
    -- Keep per-item queue compact (<= 25 recent posts, <= 7 days old)
    local cutoff = now - (7 * 86400)
    while #qList > 25 or (#qList > 0 and (qList[1].t or 0) < cutoff) do
        table.remove(qList, 1)
    end
end

local function consumePostedDeposit(normName, charKey, qty)
    if not AM.region or not AM.region.ledger or type(AM.region.ledger.postedDeps) ~= "table" then
        return nil
    end
    local qList = AM.region.ledger.postedDeps[normName]
    if type(qList) ~= "table" or #qList == 0 then return nil end
    local now = time()
    local cutoff = now - (7 * 86400)
    -- Prune stale entries first
    while #qList > 0 and (qList[1].t or 0) < cutoff do
        table.remove(qList, 1)
    end
    if #qList == 0 then
        AM.region.ledger.postedDeps[normName] = nil
        return nil
    end
    -- Prefer oldest exact (char + qty) match, then same char, then oldest any-char match
    local matchIdx = nil
    for idx = 1, #qList do
        local e = qList[idx]
        if e.char == charKey and e.qty == qty then matchIdx = idx; break end
    end
    if not matchIdx then
        for idx = 1, #qList do
            if qList[idx].char == charKey then matchIdx = idx; break end
        end
    end
    if not matchIdx then matchIdx = 1 end
    local entry = table.remove(qList, matchIdx)
    if #qList == 0 then AM.region.ledger.postedDeps[normName] = nil end
    local dep = tonumber(entry.deposit) or 0
    if dep <= 0 then return nil end
    if entry.qty and entry.qty > 0 and qty and qty > 0 and entry.qty ~= qty then
        -- Partial stack returned (e.g. partial commodity sale): prorate forfeited deposit
        dep = math.max(1, math.floor(dep * (qty / entry.qty) + 0.5))
    end
    return dep, entry.itemID
end

-- Lookup helper forward-declared so RecordMailIndex can resolve itemIDs by name if attachment is missing
local resolveItemMetaByName

local function makeMailKey(charKey, kind, itemName, count, amount, daysLeft, ordinal, bucketOffset)
    -- Constant 5-minute expiry bucket (excludes party so unread "Auction House" -> read "BuyerName" never double-counts!)
    local expBucket = math.floor((time() + ((daysLeft or 0) * 86400)) / 300 + 0.5) + (bucketOffset or 0)
    local base = string.format("%s|%s|%s|%d|%d|%d",
        charKey, kind, tostring(itemName or ""), tonumber(count) or 1,
        tonumber(amount) or 0, expBucket)
    if ordinal and ordinal > 1 then
        return base .. "#" .. tostring(ordinal)
    end
    return base
end

local function isMailKeySeen(seen, charKey, kind, itemName, count, amount, daysLeft, ord)
    local key = makeMailKey(charKey, kind, itemName, count, amount, daysLeft, ord, 0)
    if seen[key] then return true, key end
    -- Guard against 1-second float jitter across a 5-minute bucket midpoint on single occurrences
    if (ord or 1) == 1 then
        if seen[makeMailKey(charKey, kind, itemName, count, amount, daysLeft, 1, -1)]
            or seen[makeMailKey(charKey, kind, itemName, count, amount, daysLeft, 1, 1)] then
            return true, key
        end
    end
    return false, key
end

function Ledger.RecordMailIndex(i, passCounts)
    if not AM.region or not i or not GetInboxHeaderInfo then return false end
    local _, _, sender, subject, money, _, daysLeft = GetInboxHeaderInfo(i)
    local invType, itemName, playerName, bid, buyout, deposit, consignment, _, _, _, count, commerceAuction
    if GetInboxInvoiceInfo then
        invType, itemName, playerName, bid, buyout, deposit, consignment, _, _, _, count, commerceAuction = GetInboxInvoiceInfo(i)
    end

    local ledger = AM.region.ledger
    if type(ledger.expired) ~= "table" then ledger.expired = {} end
    local seen = ledger.seenMail
    local charKey = Ledger.GetCharKey()

    -- Track expired & cancelled (boomerang) auctions + forfeited AH deposits from mail headers
    if type(subject) == "string" then
        local boomKind, rawBoom = nil, nil
        local expRaw = subject:match("^Auction expired:%s*(.+)$")
        if expRaw then
            boomKind, rawBoom = "EXPIRED", expRaw
        else
            local cancRaw = subject:match("^Auction cancell?ed:%s*(.+)$")
            if cancRaw then
                boomKind, rawBoom = "CANCELLED", cancRaw
            end
        end
        if boomKind and rawBoom then
            local bName, bQty = parseSubjectItem(rawBoom)
            local attachedQty = 0
            local attachedItemID = nil
            if GetInboxItem then
                local maxA = ATTACHMENTS_MAX_RECEIVE or 12
                for a = 1, maxA do
                    local aName, aID, _, aCount = GetInboxItem(i, a)
                    if aName then
                        attachedQty = attachedQty + math.max(1, tonumber(aCount) or 1)
                        if not attachedItemID and tonumber(aID) then attachedItemID = tonumber(aID) end
                    end
                end
            end
            local qty = math.max(tonumber(bQty) or 0, attachedQty, 1)
            local baseKey = makeMailKey(charKey, boomKind, bName, qty, 0, daysLeft, 1, 0)
            local ord = 1
            if type(passCounts) == "table" then
                ord = (passCounts[baseKey] or 0) + 1
                passCounts[baseKey] = ord
            end
            local alreadySeen, bKey = isMailKeySeen(seen, charKey, boomKind, bName, qty, 0, daysLeft, ord)
            if not alreadySeen then
                local now = time()
                seen[bKey] = now
                local norm = tostring(bName or ""):lower()
                if boomKind == "EXPIRED" and norm ~= "" then
                    local cur = ledger.expired[norm]
                    if type(cur) ~= "table" then cur = { count = 0, lastT = 0 } end
                    cur.count = (cur.count or 0) + 1
                    cur.lastT = now
                    ledger.expired[norm] = cur
                end
                local exactDep, postID = nil, nil
                if norm ~= "" then
                    exactDep, postID = consumePostedDeposit(norm, charKey, qty)
                end
                local resolvedID = attachedItemID or postID
                if not resolvedID and resolveItemMetaByName then
                    resolvedID = select(1, resolveItemMetaByName(bName))
                end
                local depLost = exactDep
                local isEst = false
                if not depLost or depLost <= 0 then
                    depLost = Ledger.EstimateDeposit(resolvedID, qty)
                    isEst = true
                end
                if type(ledger.lostDeposits) ~= "table" then ledger.lostDeposits = {} end
                table.insert(ledger.lostDeposits, {
                    t = now,
                    char = charKey,
                    kind = boomKind,
                    item = bName or "Unknown Item",
                    itemID = resolvedID,
                    qty = qty,
                    deposit = depLost or 0,
                    estimated = isEst,
                })
                while #ledger.lostDeposits > 1500 do
                    table.remove(ledger.lostDeposits, 1)
                end
                return true
            end
            return false
        end
    end

    local kind, gross, cut, dep, net, qty, party, buyItemID = nil, 0, 0, 0, 0, 1, "", nil
    if invType == "seller" or invType == "seller_temp_invoice" then
        -- Skip post-loot empty seller mail re-scans (prevents duplicate SALE row at gross-cut 3-4s after TakeInboxMoney)
        if invType == "seller" and (not money or money <= 0) then
            return false
        end
        kind = "SALE"
        gross = math.max(buyout or 0, bid or 0)
        cut = consignment or 0
        dep = deposit or 0
        qty = (count and count > 0) and count or 1
        if money and money > 0 then
            local derivedGross = math.max(money, money - dep + cut)
            if gross < derivedGross then
                gross = derivedGross
            end
            net = money
        else
            net = math.max(0, gross - cut)
        end
        party = playerName or ""
    elseif invType == "buyer" then
        -- WoW: Forever 1.60.1 commodity buyer invoices return bogus qty/1c values in GetInboxInvoiceInfo
        -- (often with commerceAuction == false/nil!). Commodity buys are logged directly at ConfirmCommoditiesPurchase.
        if commerceAuction then
            return false
        end
        kind = "BUY"
        local rawAmt = (buyout and buyout > 0) and buyout or (bid or 0)
        -- Sum actual attached item stacks
        local attachedQty = 0
        local attachedItemID = nil
        if GetInboxItem then
            local maxA = ATTACHMENTS_MAX_RECEIVE or 12
            for a = 1, maxA do
                local aName, aID, _, aCount = GetInboxItem(i, a)
                if aName then
                    attachedQty = attachedQty + math.max(1, tonumber(aCount) or 1)
                    if not attachedItemID and tonumber(aID) then attachedItemID = tonumber(aID) end
                end
            end
        end
        qty = math.max(tonumber(count) or 0, attachedQty, 1)
        -- Skip all stackable/commodity buyer mails (already recorded with exact wallet delta at AH purchase)
        local isStackable = false
        if attachedItemID and AM.Core and AM.Core.GetItemInfo then
            local _, _, _, _, _, _, _, maxStack = AM.Core.GetItemInfo(attachedItemID)
            if type(maxStack) == "number" and maxStack > 1 then
                isStackable = true
            end
        end
        if isStackable or qty > 1 then
            return false
        end
        -- Ignore post-loot empty mail re-scans and bogus <=1c/unit invoices
        if attachedQty == 0 or rawAmt <= qty then
            return false
        end
        buyItemID = attachedItemID
        gross = rawAmt
        -- Skip if this exact item purchase was already logged directly via ConfirmCommoditiesPurchase
        local normName = itemName and tostring(itemName):lower() or ""
        local rb = normName ~= "" and recentBuys[normName]
        if rb and (time() - (rb.t or 0)) <= 600 and (rb.remQty or 0) > 0 then
            rb.remQty = math.max(0, (rb.remQty or 0) - qty)
            return false
        end
        net = -gross
        party = playerName or ""
    elseif type(subject) == "string" and money and money > 0 then
        -- Header fallback: GetInboxInvoiceInfo often returns nil on unread mail or Open All
        local soldRaw = subject:match("^Auction successful:%s*(.+)$")
        if soldRaw then
            kind = "SALE"
            itemName, qty = parseSubjectItem(soldRaw)
            gross = money
            cut = 0
            dep = 0
            net = money
            party = sender or "Auction House"
        end
    end

    if not kind or gross <= 0 then return false end
    if (not itemName or itemName == "") and type(subject) == "string" then
        local raw = subject:match("^Auction %a+:%s*(.+)$") or subject
        itemName, qty = parseSubjectItem(raw)
    end

    local keyAmt = (kind == "SALE") and net or gross
    local baseKey = makeMailKey(charKey, kind, itemName, qty, keyAmt, daysLeft, 1, 0)
    local ord = 1
    if type(passCounts) == "table" then
        ord = (passCounts[baseKey] or 0) + 1
        passCounts[baseKey] = ord
    end
    local alreadySeen, key = isMailKeySeen(seen, charKey, kind, itemName, qty, keyAmt, daysLeft, ord)
    if alreadySeen then return false end

    local now = time()
    seen[key] = now
    local costBasis, realizedProfit, realizedPct, flipQty = nil, nil, nil, nil
    local txItemID = buyItemID
    if kind == "SALE" and itemName then
        local norm = tostring(itemName):lower()
        ledger.expired[norm] = nil
        -- Pop refunded listing from postedDeps FIFO so sold auctions never skew later expired deposit lookups
        local _, postID = nil, nil
        if norm ~= "" then
            _, postID = consumePostedDeposit(norm, charKey, qty)
        end
        local saleItemID = postID or (resolveItemMetaByName and select(1, resolveItemMetaByName(itemName))) or nil
        txItemID = saleItemID
        -- Strip refunded listing deposit before computing flip profit & sale stats!
        local trueSaleNet = Ledger.ComputeTrueSaleNet and Ledger.ComputeTrueSaleNet(gross, net, cut, dep) or net
        costBasis, realizedProfit, realizedPct, flipQty = Ledger.ConsumePurchaseBasis(saleItemID, itemName, qty, trueSaleNet)
        Ledger.RecordSaleStats(saleItemID, itemName, qty, gross, net, cut, dep, now, costBasis, realizedProfit, flipQty)
    elseif kind == "BUY" and gross > 0 then
        Ledger.RecordPurchaseBasis(buyItemID, itemName, qty, gross, now)
    end
    table.insert(ledger.txs, {
        t = now,
        char = charKey,
        kind = kind,
        item = itemName or "Unknown Item",
        itemID = txItemID,
        qty = qty,
        gross = gross,
        cut = cut,
        deposit = dep,
        net = net,
        party = party,
        costBasis = costBasis,
        realizedProfit = realizedProfit,
        realizedPct = realizedPct,
        flipQty = flipQty,
    })
    return true
end

function Ledger.GetExpiredCount(itemName)
    if not AM.region or not AM.region.ledger or not AM.region.ledger.expired or not itemName then return 0 end
    local rec = AM.region.ledger.expired[tostring(itemName):lower()]
    return (rec and rec.count) or 0
end

function Ledger.RecordPurchaseBasis(itemID, itemName, qty, totalPaid, ts, openOnly)
    if not AM.region or not totalPaid or totalPaid <= 0 then return end
    if type(AM.region.purchaseBasis) ~= "table" then AM.region.purchaseBasis = {} end
    qty = math.max(1, tonumber(qty) or 1)
    local unit = math.floor((totalPaid / qty) + 0.5)
    local numID = tonumber(itemID)
    if numID and numID <= 0 then numID = nil end
    local nameKey = (type(itemName) == "string" and itemName ~= "") and itemName:lower() or nil

    local function upsert(key)
        if not key then return end
        local rec = AM.region.purchaseBasis[key]
        if type(rec) ~= "table" then
            rec = {
                lastUnit = unit,
                lastQty = qty,
                totalPaid = totalPaid,
                totalQty = qty,
                avgUnit = unit,
                openQty = qty,
                openCost = totalPaid,
                lastT = ts or time(),
            }
            AM.region.purchaseBasis[key] = rec
        else
            if not openOnly then
                rec.lastUnit = unit
                rec.lastQty = qty
                rec.totalPaid = (rec.totalPaid or 0) + totalPaid
                rec.totalQty = (rec.totalQty or 0) + qty
                rec.avgUnit = math.floor((rec.totalPaid / math.max(1, rec.totalQty)) + 0.5)
                rec.lastT = ts or time()
            end
            rec.openQty = (rec.openQty or 0) + qty
            rec.openCost = (rec.openCost or 0) + totalPaid
        end
        if numID then rec.id = numID end
        if nameKey then rec.nameKey = nameKey end
    end
    if numID then upsert(numID) end
    if nameKey then upsert(nameKey) end
end

-- Match a sale against remaining bought flip inventory (moving-average lot pool)
-- Returns costBasis, realizedProfit, realizedPct, flipQty (or nil if no bought units remain)
function Ledger.ConsumePurchaseBasis(itemID, itemName, saleQty, saleNet)
    local basis = Ledger.GetPurchaseBasis(itemID, itemName)
    if not basis then return nil, nil, nil, nil end
    local openQty = tonumber(basis.openQty) or 0
    local openCost = tonumber(basis.openCost) or 0
    if openQty <= 0 or openCost <= 0 then return nil, nil, nil, nil end

    local qty = math.max(1, tonumber(saleQty) or 1)
    local matchedQty = math.min(qty, openQty)
    local unitCost = openCost / openQty
    local costBasis = math.floor((unitCost * matchedQty) + 0.5)
    if costBasis <= 0 then return nil, nil, nil, nil end

    local net = tonumber(saleNet) or 0
    local matchedNet = (matchedQty == qty) and net or math.floor((net * (matchedQty / qty)) + 0.5)
    local realizedProfit = matchedNet - costBasis
    local realizedPct = (realizedProfit / costBasis) * 100

    local newOpenQty = math.max(0, openQty - matchedQty)
    local newOpenCost = (newOpenQty == 0) and 0 or math.max(0, math.floor(openCost - (unitCost * matchedQty) + 0.5))

    -- Keep both itemID and nameKey aliases synchronized across reloads
    local pb = AM.region and AM.region.purchaseBasis
    if type(pb) == "table" then
        local keys = {}
        local idKey = tonumber(itemID) or basis.id
        local nKey = (type(itemName) == "string" and itemName ~= "" and itemName:lower()) or basis.nameKey
        if idKey then keys[idKey] = true end
        if nKey then keys[nKey] = true end
        for k in pairs(keys) do
            if type(pb[k]) == "table" then
                pb[k].openQty = newOpenQty
                pb[k].openCost = newOpenCost
            end
        end
    end
    basis.openQty = newOpenQty
    basis.openCost = newOpenCost

    return costBasis, realizedProfit, realizedPct, matchedQty
end

function Ledger.GetPurchaseBasis(itemID, itemName)
    if not AM.region or type(AM.region.purchaseBasis) ~= "table" then return nil end
    if tonumber(itemID) and AM.region.purchaseBasis[tonumber(itemID)] then
        return AM.region.purchaseBasis[tonumber(itemID)]
    end
    if type(itemName) == "string" and itemName ~= "" then
        return AM.region.purchaseBasis[itemName:lower()]
    end
    return nil
end

-- Compute honest net proceeds of a SALE excluding any refunded listing deposit
local function computeTrueSaleNet(gross, net, cut, deposit)
    gross = tonumber(gross) or 0
    net = tonumber(net) or 0
    cut = tonumber(cut) or 0
    deposit = tonumber(deposit) or 0
    if gross > 0 and cut > 0 then
        return math.max(0, gross - cut)
    elseif deposit > 0 and net > deposit then
        return net - deposit
    elseif net > 0 then
        return net
    end
    return gross
end
Ledger.ComputeTrueSaleNet = computeTrueSaleNet

-- Record compact running personal SALE summary (~100 bytes per unique sold item)
-- costBasis/realizedProfit/flipQty come from the moving-average open-lot match, so flip
-- margins only count units you actually bought (farmed units never inflate them).
function Ledger.RecordSaleStats(itemID, itemName, qty, gross, net, cut, deposit, ts, costBasis, realizedProfit, flipQty)
    if not AM.region then return end
    local trueNet = computeTrueSaleNet(gross, net, cut, deposit)
    if trueNet <= 0 then return end
    if type(AM.region.saleStats) ~= "table" then AM.region.saleStats = {} end
    qty = math.max(1, tonumber(qty) or 1)
    local grossVal = math.max(tonumber(gross) or 0, trueNet)
    local unitNet = math.floor((trueNet / qty) + 0.5)
    local numID = tonumber(itemID)
    if numID and numID <= 0 then numID = nil end
    local nameKey = (type(itemName) == "string" and itemName ~= "") and itemName:lower() or nil
    local fQty = tonumber(flipQty) or 0
    local fCost = tonumber(costBasis) or 0
    local fProfit = tonumber(realizedProfit) or 0
    local hasFlip = (fQty > 0 and fCost > 0)

    local function upsert(key)
        if not key then return end
        local rec = AM.region.saleStats[key]
        if type(rec) ~= "table" then
            rec = {
                totalQty = 0,
                totalGross = 0,
                totalNet = 0,
                flipQty = 0,
                flipCost = 0,
                flipProfit = 0,
            }
            AM.region.saleStats[key] = rec
        end
        rec.totalQty = (rec.totalQty or 0) + qty
        rec.totalGross = (rec.totalGross or 0) + grossVal
        rec.totalNet = (rec.totalNet or 0) + trueNet
        rec.avgGross = math.floor((rec.totalGross / math.max(1, rec.totalQty)) + 0.5)
        rec.avgNet = math.floor((rec.totalNet / math.max(1, rec.totalQty)) + 0.5)
        rec.lastNet = unitNet
        rec.lastT = math.max(rec.lastT or 0, ts or time())
        if hasFlip then
            rec.flipQty = (rec.flipQty or 0) + fQty
            rec.flipCost = (rec.flipCost or 0) + fCost
            rec.flipProfit = (rec.flipProfit or 0) + fProfit
        end
        if itemName and itemName ~= "" then rec.name = itemName end
        if numID then rec.id = numID end
        if nameKey then rec.nameKey = nameKey end
    end
    if numID then upsert(numID) end
    if nameKey and nameKey ~= numID then upsert(nameKey) end
end

function Ledger.GetSaleStats(itemID, itemName)
    if not AM.region or type(AM.region.saleStats) ~= "table" then return nil end
    if tonumber(itemID) and AM.region.saleStats[tonumber(itemID)] then
        return AM.region.saleStats[tonumber(itemID)]
    end
    if type(itemName) == "string" and itemName ~= "" then
        return AM.region.saleStats[itemName:lower()]
    end
    return nil
end

-- Personal Ore -> Bar / Alloy Smelt Cost-Basis Linking
-- Links your personal ore buy averages into smelted bar profitability so bars aren't
-- mislabeled as pure "FARMED" when you bought the underlying ore to smelt & flip.
local SMELT_RECIPES = {
    ["copper bar"]     = { label = "Copper Ore",  inputs = { { id = 2770,  name = "copper ore",     qty = 1 } } },
    ["tin bar"]        = { label = "Tin Ore",     inputs = { { id = 2771,  name = "tin ore",        qty = 1 } } },
    ["bronze bar"]     = { label = "Cu+Sn",       inputs = { { id = 2770,  name = "copper ore",     qty = 0.5 }, { id = 2771, name = "tin ore", qty = 0.5 } } },
    ["silver bar"]     = { label = "Silver Ore",  inputs = { { id = 2775,  name = "silver ore",     qty = 1 } } },
    ["iron bar"]       = { label = "Iron Ore",    inputs = { { id = 2772,  name = "iron ore",       qty = 1 } } },
    ["steel bar"]      = { label = "Iron+Coal",   inputs = { { id = 2772,  name = "iron ore",       qty = 1 }, { id = 3857, name = "coal", qty = 1, vendorCap = 500 } } },
    ["gold bar"]       = { label = "Gold Ore",    inputs = { { id = 2776,  name = "gold ore",       qty = 1 } } },
    ["mithril bar"]    = { label = "Mithril Ore", inputs = { { id = 3858,  name = "mithril ore",    qty = 1 } } },
    ["truesilver bar"] = { label = "Truesilver",  inputs = { { id = 7911,  name = "truesilver ore", qty = 1 } } },
    ["thorium bar"]    = { label = "Thorium Ore", inputs = { { id = 10620, name = "thorium ore",    qty = 1 } } },
}
local SMELT_BY_ID = {
    [2840]  = "copper bar",
    [3576]  = "tin bar",
    [2841]  = "bronze bar",
    [2842]  = "silver bar",
    [3575]  = "iron bar",
    [3859]  = "steel bar",
    [3577]  = "gold bar",
    [3860]  = "mithril bar",
    [6037]  = "truesilver bar",
    [12359] = "thorium bar",
}

function Ledger.GetSmeltCostBasis(itemID, itemName)
    if not AM.region then return nil end
    local key = (tonumber(itemID) and SMELT_BY_ID[tonumber(itemID)])
        or (type(itemName) == "string" and SMELT_RECIPES[itemName:lower()] and itemName:lower())
    local recipe = key and SMELT_RECIPES[key]
    if not recipe then return nil end

    local totalCost = 0
    local primaryBoughtQty = 0
    local hasPersonalOreBuy = false
    for idx, inp in ipairs(recipe.inputs) do
        local pb = Ledger.GetPurchaseBasis(inp.id, inp.name)
        local unit = pb and ((pb.avgUnit and pb.avgUnit > 0) and pb.avgUnit or pb.lastUnit) or nil
        if unit and unit > 0 then
            if idx == 1 or not inp.vendorCap then
                hasPersonalOreBuy = true
                primaryBoughtQty = primaryBoughtQty + (tonumber(pb.totalQty) or 0)
            end
            if inp.vendorCap and unit > inp.vendorCap then
                unit = inp.vendorCap
            end
        elseif inp.vendorCap then
            unit = inp.vendorCap
        else
            -- Missing personal buy for secondary alloy ore: fall back to live realm price if known
            local live = AM.Core and AM.Core.GetBestKnownPrice and AM.Core.GetBestKnownPrice(inp.id) or nil
            if live and live > 0 then
                unit = live
            else
                return nil
            end
        end
        totalCost = totalCost + (unit * inp.qty)
    end
    if not hasPersonalOreBuy or totalCost <= 0 then return nil end

    return {
        unitCost = math.floor(totalCost + 0.5),
        label = recipe.label,
        boughtQty = primaryBoughtQty,
    }
end

-- O(1) lazily-cached name -> { id, icon } lookup for LEDGER -> MY TRADES rows
local nameMetaCache = nil

function Ledger.InvalidateNameCache()
    nameMetaCache = nil
end

local function ensureNameMetaCache()
    if nameMetaCache then return nameMetaCache end
    local map = {}
    if AM.db and AM.db.itemCache then
        for id, c in pairs(AM.db.itemCache) do
            if type(c) == "table" and type(c.n) == "string" and c.n ~= "" then
                local numID = tonumber(id)
                if numID then
                    map[c.n:lower()] = { id = numID, icon = c.ic }
                end
            end
        end
    end
    local wl = AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()
    if wl then
        for id, w in pairs(wl) do
            if type(w) == "table" and type(w.name) == "string" and w.name ~= "" then
                local numID = tonumber(id)
                if numID then
                    map[w.name:lower()] = { id = numID, icon = w.icon }
                end
            end
        end
    end
    if AM.region and AM.region.purchaseBasis then
        for k, pb in pairs(AM.region.purchaseBasis) do
            if type(pb) == "table" and pb.id and type(k) == "string" then
                local prev = map[k]
                map[k] = { id = tonumber(pb.id), icon = prev and prev.icon or nil }
            end
        end
    end
    nameMetaCache = map
    return map
end

resolveItemMetaByName = function(name)
    if type(name) ~= "string" or name == "" then return nil, 134400 end
    local lower = name:lower()
    local hit = ensureNameMetaCache()[lower]
    if hit and hit.id then
        if not hit.icon and AM.Core and AM.Core.GetItemIcon then
            hit.icon = AM.Core.GetItemIcon(hit.id)
        end
        return hit.id, hit.icon or 134400
    end
    return nil, 134400
end

-- Aggregate forfeited AH deposits & boomerang return counts per item + daily Flip Profit vs Deposits Lost series (powers LEDGER -> BOOMERANGS)
function Ledger.GetLostDepositsReport(horizonDays, charFilter, sortBy)
    local out = {
        items = {},
        totalLost = 0,
        totalCount = 0,
        expiredCount = 0,
        cancelledCount = 0,
        avgPerReturn = 0,
        hasEstimated = false,
        worstItem = nil,
        totalFlipProfit = 0,
        flipCount = 0,
        netAfterDeposits = 0,
        depositDragPct = nil,
        dailyBuckets = {},
    }
    if not AM.region or not AM.region.ledger then
        return out
    end
    local cutoff = (horizonDays and horizonDays > 0) and (time() - horizonDays * 86400) or 0
    local byKey = {}
    local byDay = {}
    local function ensureDay(ts)
        local dayKey = (AM.Core and AM.Core.GetLocalDayBucket) and AM.Core.GetLocalDayBucket(ts)
            or (math.floor((tonumber(ts) or 0) / 86400) * 86400)
        local bk = byDay[dayKey]
        if not bk then
            bk = {
                t = dayKey,
                flipProfit = 0,
                flipCount = 0,
                depositsLost = 0,
                boomerangs = 0,
                dayNet = 0,
                cumFlip = 0,
                cumLost = 0,
                cumNet = 0,
            }
            byDay[dayKey] = bk
        end
        return bk
    end

    if type(AM.region.ledger.lostDeposits) == "table" then
        for _, ev in ipairs(AM.region.ledger.lostDeposits) do
            if type(ev) == "table" and (ev.t or 0) >= cutoff
                and (not charFilter or charFilter == "ALL" or ev.char == charFilter) then
                local name = ev.item or "Unknown Item"
                local key = name:lower()
                local r = byKey[key]
                if not r then
                    local rid = tonumber(ev.itemID)
                    local ric = rid and (AM.Core and AM.Core.GetItemIcon and AM.Core.GetItemIcon(rid)) or nil
                    r = {
                        key = key,
                        name = name,
                        itemID = rid,
                        icon = ric,
                        count = 0,
                        expiredCount = 0,
                        cancelledCount = 0,
                        totalQty = 0,
                        totalDeposit = 0,
                        exactCount = 0,
                        hasEstimated = false,
                        lastT = 0,
                    }
                    byKey[key] = r
                end
                if not r.itemID and tonumber(ev.itemID) then r.itemID = tonumber(ev.itemID) end
                r.count = r.count + 1
                if ev.kind == "CANCELLED" then
                    r.cancelledCount = r.cancelledCount + 1
                    out.cancelledCount = out.cancelledCount + 1
                else
                    r.expiredCount = r.expiredCount + 1
                    out.expiredCount = out.expiredCount + 1
                end
                r.totalQty = r.totalQty + math.max(1, tonumber(ev.qty) or 1)
                local dep = tonumber(ev.deposit) or 0
                r.totalDeposit = r.totalDeposit + dep
                if ev.estimated then
                    r.hasEstimated = true
                    out.hasEstimated = true
                else
                    r.exactCount = r.exactCount + 1
                end
                if (ev.t or 0) > r.lastT then r.lastT = ev.t or 0 end
                out.totalLost = out.totalLost + dep
                out.totalCount = out.totalCount + 1

                if (ev.t or 0) > 0 then
                    local bk = ensureDay(ev.t)
                    bk.depositsLost = bk.depositsLost + dep
                    bk.boomerangs = bk.boomerangs + 1
                end
            end
        end
    end

    if type(AM.region.ledger.txs) == "table" then
        for _, tx in ipairs(AM.region.ledger.txs) do
            if type(tx) == "table" and tx.kind == "SALE" and tx.realizedProfit ~= nil
                and (tx.t or 0) >= cutoff and (tx.t or 0) > 0
                and (not charFilter or charFilter == "ALL" or tx.char == charFilter) then
                local prof = tonumber(tx.realizedProfit) or 0
                out.totalFlipProfit = out.totalFlipProfit + prof
                out.flipCount = out.flipCount + 1
                local bk = ensureDay(tx.t)
                bk.flipProfit = bk.flipProfit + prof
                bk.flipCount = bk.flipCount + 1
            end
        end
    end

    local dayKeys = {}
    for dk in pairs(byDay) do table.insert(dayKeys, dk) end
    table.sort(dayKeys)
    local runFlip, runLost = 0, 0
    for _, dk in ipairs(dayKeys) do
        local bk = byDay[dk]
        bk.dayNet = bk.flipProfit - bk.depositsLost
        runFlip = runFlip + bk.flipProfit
        runLost = runLost + bk.depositsLost
        bk.cumFlip = runFlip
        bk.cumLost = runLost
        bk.cumNet = runFlip - runLost
        table.insert(out.dailyBuckets, bk)
    end
    out.netAfterDeposits = out.totalFlipProfit - out.totalLost
    if out.totalFlipProfit > 0 then
        out.depositDragPct = (out.totalLost / out.totalFlipProfit) * 100
    end

    for _, r in pairs(byKey) do
        if not r.itemID or not r.icon then
            local rid, ric = resolveItemMetaByName(r.name)
            r.itemID = r.itemID or rid
            r.icon = r.icon or ric
        end
        r.avgDeposit = (r.count > 0) and math.floor((r.totalDeposit / r.count) + 0.5) or 0
        if r.itemID and AM.Core and AM.Core.GetBestKnownPrice then
            r.curPrice = AM.Core.GetBestKnownPrice(r.itemID)
        end
        if r.curPrice and r.curPrice > 0 then
            r.depositPctOfUnit = (r.totalDeposit / r.curPrice) * 100
        end
        if not out.worstItem or r.totalDeposit > out.worstItem.totalDeposit
            or (r.totalDeposit == out.worstItem.totalDeposit and r.count > out.worstItem.count) then
            out.worstItem = r
        end
        table.insert(out.items, r)
    end

    if out.totalCount > 0 then
        out.avgPerReturn = math.floor((out.totalLost / out.totalCount) + 0.5)
    end

    table.sort(out.items, function(a, b)
        if sortBy == "COUNT" then
            if a.count ~= b.count then return a.count > b.count end
            if a.totalDeposit ~= b.totalDeposit then return a.totalDeposit > b.totalDeposit end
        elseif sortBy == "RECENT" then
            if a.lastT ~= b.lastT then return a.lastT > b.lastT end
            if a.totalDeposit ~= b.totalDeposit then return a.totalDeposit > b.totalDeposit end
        else -- COST (default: highest gold burned in deposits first)
            if a.totalDeposit ~= b.totalDeposit then return a.totalDeposit > b.totalDeposit end
            if a.count ~= b.count then return a.count > b.count end
        end
        return (a.lastT or 0) > (b.lastT or 0)
    end)

    return out
end

-- Aggregate personal BUY & SELL stats per unique item within horizon/char filter for LEDGER -> MY TRADES
function Ledger.GetAllPersonalTrades(horizonDays, charFilter, sortBy)
    local out = {
        items = {},
        uniqueCount = 0,
        twoWayCount = 0,
        totalRealizedFlip = 0,
        totalFlipCost = 0,
        avgFlipMarginPct = nil,
        bestItem = nil,
    }
    if not AM.region or not AM.region.ledger or type(AM.region.ledger.txs) ~= "table" then
        return out
    end

    local cutoff = (horizonDays and horizonDays > 0) and (time() - horizonDays * 86400) or 0
    local byKey = {}

    for _, tx in ipairs(AM.region.ledger.txs) do
        if tx and (tx.t or 0) >= cutoff and (not charFilter or charFilter == "ALL" or tx.char == charFilter) then
            local name = tx.item or "Unknown Item"
            local key = name:lower()
            local r = byKey[key]
            if not r then
                local resolvedID = tonumber(tx.itemID)
                local icon = resolvedID and (AM.Core and AM.Core.GetItemIcon and AM.Core.GetItemIcon(resolvedID)) or nil
                r = {
                    key = key,
                    name = name,
                    itemID = resolvedID,
                    icon = icon,
                    buyQty = 0,
                    buyTotal = 0,
                    sellQty = 0,
                    sellNetTotal = 0,
                    sellGrossTotal = 0,
                    realizedProfit = 0,
                    realizedCost = 0,
                    realizedQty = 0,
                    lastT = 0,
                }
                byKey[key] = r
            end
            if not r.itemID and tonumber(tx.itemID) then
                r.itemID = tonumber(tx.itemID)
            end
            if (tx.t or 0) > r.lastT then r.lastT = tx.t or 0 end
            local q = math.max(1, tonumber(tx.qty) or 1)
            if tx.kind == "BUY" then
                r.buyQty = r.buyQty + q
                r.buyTotal = r.buyTotal + (tonumber(tx.gross) or 0)
            elseif tx.kind == "SALE" then
                local trueNet = computeTrueSaleNet(tx.gross, tx.net, tx.cut, tx.deposit)
                r.sellQty = r.sellQty + q
                r.sellNetTotal = r.sellNetTotal + trueNet
                r.sellGrossTotal = r.sellGrossTotal + math.max(tonumber(tx.gross) or 0, trueNet)
                if tx.realizedProfit ~= nil and (tx.costBasis or 0) > 0 then
                    r.realizedProfit = r.realizedProfit + tx.realizedProfit
                    r.realizedCost = r.realizedCost + tx.costBasis
                    r.realizedQty = r.realizedQty + (tx.flipQty or q)
                end
            end
        end
    end

    for _, r in pairs(byKey) do
        if not r.itemID or not r.icon then
            local rid, ric = resolveItemMetaByName(r.name)
            r.itemID = r.itemID or rid
            r.icon = r.icon or ric
        end
        r.avgBuy = (r.buyQty > 0) and math.floor((r.buyTotal / r.buyQty) + 0.5) or nil
        r.avgSellNet = (r.sellQty > 0) and math.floor((r.sellNetTotal / r.sellQty) + 0.5) or nil
        r.avgSellGross = (r.sellQty > 0) and math.floor((r.sellGrossTotal / r.sellQty) + 0.5) or nil
        r.totalVol = r.buyQty + r.sellQty
        r.cashflowNet = r.sellNetTotal - r.buyTotal

        local pb = Ledger.GetPurchaseBasis(r.itemID, r.name)
        if pb and (pb.openQty or 0) > 0 and (pb.openCost or 0) > 0 then
            r.openQty = pb.openQty
            r.openAvgCost = math.floor((pb.openCost / pb.openQty) + 0.5)
        end

        if r.avgBuy and r.avgBuy > 0 and r.avgSellNet and r.avgSellNet > 0 then
            r.isTwoWay = true
            r.unitSpread = r.avgSellNet - r.avgBuy
            r.spreadPct = (r.unitSpread / r.avgBuy) * 100
            r.matchedUnits = math.min(r.buyQty, r.sellQty)
            r.estFlipProfit = (r.realizedQty > 0) and r.realizedProfit or (r.unitSpread * r.matchedUnits)
            local refCost = (r.realizedCost > 0) and r.realizedCost or (r.avgBuy * r.matchedUnits)
            out.twoWayCount = out.twoWayCount + 1
            out.totalRealizedFlip = out.totalRealizedFlip + r.estFlipProfit
            out.totalFlipCost = out.totalFlipCost + refCost
            if not out.bestItem or (r.estFlipProfit or -999999999) > (out.bestItem.estFlipProfit or -999999999) then
                out.bestItem = r
            end
        elseif r.sellQty > 0 and r.avgSellNet and r.avgSellNet > 0 then
            local smelt = Ledger.GetSmeltCostBasis(r.itemID, r.name)
            if smelt and smelt.unitCost and smelt.unitCost > 0 then
                r.isSmeltFlip = true
                r.smeltUnitCost = smelt.unitCost
                r.smeltLabel = smelt.label
                r.smeltOreQty = smelt.boughtQty
                r.unitSpread = r.avgSellNet - smelt.unitCost
                r.spreadPct = (r.unitSpread / smelt.unitCost) * 100
                r.estSmeltProfit = r.unitSpread * r.sellQty
            end
        end
        table.insert(out.items, r)
    end

    out.uniqueCount = #out.items
    if out.totalFlipCost > 0 then
        out.avgFlipMarginPct = (out.totalRealizedFlip / out.totalFlipCost) * 100
    end

    table.sort(out.items, function(a, b)
        if sortBy == "SPREAD" then
            local sa = a.spreadPct or -999999
            local sb = b.spreadPct or -999999
            if sa ~= sb then return sa > sb end
        elseif sortBy == "VOL" then
            if a.totalVol ~= b.totalVol then return a.totalVol > b.totalVol end
        else -- PROFIT (default: two-way flips & smelt flips by profit, then highest net sales)
            local pa = a.isTwoWay and (a.estFlipProfit or 0) or (a.isSmeltFlip and (a.estSmeltProfit or 0) or (a.sellNetTotal - a.buyTotal * 0.25))
            local pb2 = b.isTwoWay and (b.estFlipProfit or 0) or (b.isSmeltFlip and (b.estSmeltProfit or 0) or (b.sellNetTotal - b.buyTotal * 0.25))
            if pa ~= pb2 then return pa > pb2 end
        end
        return (a.lastT or 0) > (b.lastT or 0)
    end)

    return out
end

function Ledger.GetDESnipeSummary()
    local out = {
        snipeCount = 0,
        snipeSpent = 0,
        snipeRecovered = 0,
        snipeProfit = 0,
        snipeRoiPct = 0,
        dropCount = 0,
        dropBonus = 0,
        recent = {},
    }
    if not AM.region or type(AM.region.deLedger) ~= "table" then return out end
    local list = AM.region.deLedger
    for i = 1, #list do
        local e = list[i]
        if type(e) == "table" then
            if e.kind == "SNIPE" then
                out.snipeCount = out.snipeCount + 1
                out.snipeSpent = out.snipeSpent + (e.cost or 0)
                out.snipeRecovered = out.snipeRecovered + (e.matVal or 0)
                out.snipeProfit = out.snipeProfit + (e.profit or 0)
            elseif e.kind == "DROP" then
                out.dropCount = out.dropCount + 1
                out.dropBonus = out.dropBonus + (e.profit or 0)
            end
        end
    end
    if out.snipeSpent > 0 then
        out.snipeRoiPct = (out.snipeProfit / out.snipeSpent) * 100
    end
    for i = #list, math.max(1, #list - 7), -1 do
        if type(list[i]) == "table" then
            table.insert(out.recent, list[i])
        end
    end
    return out
end

-- Snapshot all attached non-COD items sitting in this character's mailbox into AM.region.assets[char].mail
function Ledger.SnapshotMailboxItems()
    if not AM.region or not GetInboxNumItems or not GetInboxItem then return end
    if type(AM.region.assets) ~= "table" then AM.region.assets = {} end
    local charKey = Ledger.GetCharKey()
    local entry = AM.region.assets[charKey]
    if type(entry) ~= "table" then
        entry = { bags = {}, bank = {}, mail = {}, updatedAt = 0 }
        AM.region.assets[charKey] = entry
    end
    local mailCounts = {}
    local numItems = GetInboxNumItems() or 0
    local maxA = ATTACHMENTS_MAX_RECEIVE or 12
    for i = 1, numItems do
        local cod = 0
        if GetInboxHeaderInfo then
            local _, _, _, _, _, codAmt = GetInboxHeaderInfo(i)
            cod = tonumber(codAmt) or 0
        end
        if cod <= 0 then
            for a = 1, maxA do
                local aName, aID, _, aCount = GetInboxItem(i, a)
                local idNum = tonumber(aID)
                if aName and idNum and idNum > 0 then
                    mailCounts[idNum] = (mailCounts[idNum] or 0) + math.max(1, tonumber(aCount) or 1)
                end
            end
        end
    end
    entry.mail = mailCounts
    entry.mailUpdatedAt = time()
    AM.Notify("ASSETS_UPDATED", charKey)
end

-- Record outgoing mail attachments as in-transit into a known alt's mailbox snapshot
function Ledger.RecordSentMailInTransit(recipient, items)
    if not AM.region or type(recipient) ~= "string" or recipient == "" or type(items) ~= "table" or #items == 0 then
        return false
    end
    local clean = recipient:match("^%s*([^%-]+)") or recipient
    clean = clean:match("^%s*(.-)%s*$") or ""
    local low = clean:lower()
    local selfLow = Ledger.GetCharKey():lower()
    if low == "" or low == selfLow then return false end

    local matched = nil
    local sources = { AM.region.assets, AM.region.wallets, AM.region.characters }
    for _, tbl in ipairs(sources) do
        if type(tbl) == "table" then
            for k in pairs(tbl) do
                if type(k) == "string" and k:lower() == low then
                    matched = k
                    break
                end
            end
        end
        if matched then break end
    end
    if not matched then return false end

    if type(AM.region.assets) ~= "table" then AM.region.assets = {} end
    local entry = AM.region.assets[matched]
    if type(entry) ~= "table" then
        entry = { bags = {}, bank = {}, mail = {}, updatedAt = 0 }
        AM.region.assets[matched] = entry
    end
    if type(entry.mail) ~= "table" then entry.mail = {} end
    for _, it in ipairs(items) do
        local idNum = tonumber(it.itemID or it.id)
        local qty = math.max(1, tonumber(it.qty) or 1)
        if idNum and idNum > 0 then
            entry.mail[idNum] = (entry.mail[idNum] or 0) + qty
        end
    end
    entry.mailUpdatedAt = time()
    AM.Notify("ASSETS_UPDATED", matched)
    return true
end

function Ledger.ScanMailbox()
    if not AM.region or not GetInboxNumItems then return end
    local numItems = GetInboxNumItems() or 0
    if numItems == 0 then
        Ledger.SnapshotMailboxItems()
        return
    end

    local added = 0
    local passCounts = {}
    for i = 1, numItems do
        if Ledger.RecordMailIndex(i, passCounts) then
            added = added + 1
        end
    end

    Ledger.SnapshotMailboxItems()

    if added > 0 then
        local ledger = AM.region.ledger
        local seen = ledger.seenMail
        local cutoff = time() - (45 * 86400)
        for k, ts in pairs(seen) do
            if type(ts) == "number" and ts < cutoff then
                seen[k] = nil
            end
        end
        while #ledger.txs > 2000 do
            table.remove(ledger.txs, 1)
        end
        AM.Notify("LEDGER_UPDATED", added)
    end
end

-- Capture sales/purchases right at the moment of looting (including Open All)
if hooksecurefunc then
    local function onLootMail(index)
        if Ledger.RecordMailIndex(index) then
            AM.Notify("LEDGER_UPDATED", 1)
        end
    end
    if TakeInboxMoney then hooksecurefunc("TakeInboxMoney", onLootMail) end
    if TakeInboxItem then hooksecurefunc("TakeInboxItem", onLootMail) end
    if AutoLootMailItem then hooksecurefunc("AutoLootMailItem", onLootMail) end
    -- Track in-transit items sent between your own alts (staged until MAIL_SEND_SUCCESS so failed sends never leave phantoms!)
    local pendingSentMail = nil
    Ledger._commitPendingSentMail = function()
        if pendingSentMail and pendingSentMail.recipient and pendingSentMail.items then
            Ledger.RecordSentMailInTransit(pendingSentMail.recipient, pendingSentMail.items)
        end
        pendingSentMail = nil
    end
    Ledger._clearPendingSentMail = function()
        pendingSentMail = nil
    end
    if SendMail then
        hooksecurefunc("SendMail", function(recipient)
            if type(recipient) ~= "string" or recipient == "" or not GetSendMailItem then return end
            local sent = {}
            local maxS = ATTACHMENTS_MAX_SEND or 12
            for idx = 1, maxS do
                local sName, sID, _, sCount = GetSendMailItem(idx)
                local idNum = tonumber(sID)
                if (not idNum) and GetSendMailItemLink then
                    local link = GetSendMailItemLink(idx)
                    idNum = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
                end
                if sName and idNum and idNum > 0 then
                    table.insert(sent, { itemID = idNum, qty = math.max(1, tonumber(sCount) or 1) })
                end
            end
            if #sent > 0 then
                pendingSentMail = { recipient = recipient, items = sent }
            end
        end)
    end
    if C_AuctionHouse and C_AuctionHouse.ConfirmCommoditiesPurchase then
        hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(itemID, quantity, totalPrice)
            local name = itemID and (AM.Core.GetItemInfo(itemID) or (AM.Core.GetCachedItemBasic and select(1, AM.Core.GetCachedItemBasic(itemID))))
            pendingBuy = {
                itemID = tonumber(itemID),
                name = name,
                qty = math.max(1, tonumber(quantity) or 1),
                quotedTotal = tonumber(totalPrice) or 0,
                moneyBefore = (GetMoney and GetMoney()) or 0,
                t = time(),
            }
        end)
    end
    -- Hook PostCommodity & PostItem to capture exact copper deposits paid at listing time
    if C_AuctionHouse and C_AuctionHouse.PostCommodity then
        hooksecurefunc(C_AuctionHouse, "PostCommodity", function(itemLoc, duration, quantity)
            if not itemLoc or not C_Item or not C_Item.GetItemID then return end
            local okID, itemID = pcall(C_Item.GetItemID, itemLoc)
            if not okID or not itemID then return end
            local okN, itemName = pcall(C_Item.GetItemName, itemLoc)
            local dep = Ledger.EstimateDeposit(itemID, quantity or 1, duration or 2)
            if dep and dep > 0 then
                Ledger.RecordPostedDeposit(itemID, (okN and itemName) or nil, quantity or 1, dep, duration or 2)
            end
        end)
    end
    if C_AuctionHouse and C_AuctionHouse.PostItem then
        hooksecurefunc(C_AuctionHouse, "PostItem", function(itemLoc, duration, quantity)
            if not itemLoc or not C_Item or not C_Item.GetItemID then return end
            local okID, itemID = pcall(C_Item.GetItemID, itemLoc)
            if not okID or not itemID then return end
            local okN, itemName = pcall(C_Item.GetItemName, itemLoc)
            local dep = nil
            if C_AuctionHouse.CalculateItemDeposit then
                local okD, dVal = pcall(C_AuctionHouse.CalculateItemDeposit, itemLoc, duration or 2, quantity or 1)
                if okD and type(dVal) == "number" and dVal > 0 then dep = dVal end
            end
            if not dep or dep <= 0 then
                dep = Ledger.EstimateDeposit(itemID, quantity or 1, duration or 2)
            end
            if dep and dep > 0 then
                Ledger.RecordPostedDeposit(itemID, (okN and itemName) or nil, quantity or 1, dep, duration or 2)
            end
        end)
    end
end

-- =========================================================================
-- 2. CROSS-CHARACTER ASSETS SNAPSHOT (Bags + Bank per Character)
-- =========================================================================
local function scanBagRange(bagList)
    local counts = {}
    for _, bag in ipairs(bagList) do
        local slots = (C_Container and C_Container.GetContainerNumSlots(bag)) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID then
                local info = C_Container.GetContainerItemInfo(bag, slot)
                local qty = (info and info.stackCount) or 1
                local isBound = info and info.isBound
                if not isBound and ItemLocation and C_Item and C_Item.IsBound then
                    local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
                    if loc and loc:IsValid() then
                        local ok, b = pcall(C_Item.IsBound, loc)
                        if ok and b then isBound = true end
                    end
                end
                if not isBound then
                    counts[itemID] = (counts[itemID] or 0) + qty
                end
            end
        end
    end
    return counts
end

function Ledger.SnapshotBags()
    if not AM.region then return end
    local charKey = Ledger.GetCharKey()
    local entry = AM.region.assets[charKey]
    if not entry then
        entry = { bags = {}, bank = {}, updatedAt = 0 }
        AM.region.assets[charKey] = entry
    end
    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)
    local bags = {}
    for b = 0, maxBag do table.insert(bags, b) end
    entry.bags = scanBagRange(bags)
    entry.updatedAt = time()
    AM.Notify("ASSETS_UPDATED", charKey)
end

function Ledger.SnapshotBank()
    if not AM.region or not bankOpen then return end
    local bankBags = (AM.Core and AM.Core.GetBankBagIDs) and AM.Core.GetBankBagIDs() or { -1, 6, 7, 8, 9, 10, 11 }
    -- Safety guard: confirm bank container slots are actually readable before overwriting entry.bank
    local totalSlots = 0
    if C_Container and C_Container.GetContainerNumSlots then
        for _, b in ipairs(bankBags) do
            totalSlots = totalSlots + (C_Container.GetContainerNumSlots(b) or 0)
        end
    end
    if totalSlots <= 0 then return end

    local charKey = Ledger.GetCharKey()
    local entry = AM.region.assets[charKey]
    if not entry then
        entry = { bags = {}, bank = {}, updatedAt = 0 }
        AM.region.assets[charKey] = entry
    end
    entry.bank = scanBagRange(bankBags)
    entry.updatedAt = time()
    AM.Notify("ASSETS_UPDATED", charKey)
end

-- Aggregate cross-character liquid holdings sorted by estimated market value
function Ledger.GetAggregatedAssets()
    if not AM.region then return {}, 0 end
    local byItem = {}
    for charName, data in pairs(AM.region.assets) do
        local ignored = (AM.settings and AM.settings.ignoredSell) or {}
        local isUtil = AM.Logistics and AM.Logistics.IsProtectedUtilityItem
        local function addMap(tbl)
            if type(tbl) ~= "table" then return end
            for itemID, qty in pairs(tbl) do
                if qty and qty > 0 and (not ignored[itemID]) and (not (isUtil and isUtil(itemID))) then
                    local rec = byItem[itemID]
                    if not rec then
                        rec = { id = itemID, totalQty = 0, chars = {} }
                        byItem[itemID] = rec
                    end
                    rec.totalQty = rec.totalQty + qty
                    rec.chars[charName] = (rec.chars[charName] or 0) + qty
                end
            end
        end
        addMap(data.bags)
        addMap(data.bank)
        addMap(data.mail)
    end

    local list = {}
    local grandTotal = 0
    for itemID, rec in pairs(byItem) do
        local name, _, quality, _, _, _, _, _, _, icon, sellPrice = AM.Core.GetItemInfo(itemID)
        local qualityUnknown = quality == nil
        quality = quality or 1
        if quality >= 1 then
            local vendorUnknown = sellPrice == nil
            sellPrice = sellPrice or 0
            local unitPrice = AM.Core.GetBestKnownPrice(itemID)
            -- Honest liquidation value: net AH (after 5% cut) if above vendor floor, else vendor value
            local liqUnit = sellPrice
            if unitPrice and unitPrice > 0 then
                local netAH = math.floor(unitPrice * 0.95)
                local estDep = math.floor(sellPrice * 0.15)
                if (netAH - estDep) > sellPrice then
                    liqUnit = netAH
                end
            end
            local totalVal = liqUnit * rec.totalQty
            grandTotal = grandTotal + totalVal

            local parts = {}
            for cn, q in pairs(rec.chars) do
                table.insert(parts, cn .. ":" .. q)
            end
            table.sort(parts)

            table.insert(list, {
                id = itemID,
                name = name or ("Item #" .. itemID),
                icon = icon or AM.Core.GetItemIcon(itemID),
                quality = quality,
                totalQty = rec.totalQty,
                unitPrice = liqUnit,
                totalValue = totalVal,
                vendorValue = sellPrice * rec.totalQty,
                breakdown = table.concat(parts, " · "),
                owners = rec.chars,
                valuationUncertain = qualityUnknown or vendorUnknown or not (unitPrice and unitPrice > 0),
            })
        end
    end

    table.sort(list, function(a, b)
        if a.totalValue ~= b.totalValue then return a.totalValue > b.totalValue end
        return a.totalQty > b.totalQty
    end)
    return list, grandTotal
end

local function ownedOrderNetValue(order)
    local askTotal = order.totalPrice or 0
    local mktMin = order.itemID and AM.Core.GetBestKnownPrice(order.itemID) or nil
    local qty = math.max(1, order.qty or 1)
    local capped = (mktMin and mktMin > 0) and math.min(askTotal, mktMin * qty) or askTotal
    return math.floor(capped * 0.95), mktMin and mktMin > 0
end
Ledger.GetOwnedOrderNetValue = ownedOrderNetValue

-- Divide the existing bag/bank valuation by its actual snapshot owners.
function Ledger.GetCharacterAssetBreakdown(assets)
    if not AM.region then return {}, 0, 0 end
    if not assets then assets = Ledger.GetAggregatedAssets() end
    local byName = {}
    local function entry(name)
        if not byName[name] then
            local char = type(AM.region.characters) == "table" and AM.region.characters[name]
            local classFile = type(char) == "table" and char.classFile or nil
            byName[name] = { name = name, classFile = classFile, wallet = nil, assets = nil, uncertain = 0 }
        end
        return byName[name]
    end
    if type(AM.region.characters) == "table" then
        for name in pairs(AM.region.characters) do entry(name) end
    end
    if type(AM.region.wallets) == "table" then
        for name, value in pairs(AM.region.wallets) do
            local row = entry(name)
            if type(value) == "number" and value >= 0 and value == value and value < math.huge then row.wallet = value end
        end
    end
    if type(AM.region.assets) == "table" then
        for name, data in pairs(AM.region.assets) do
            if type(data) == "table" then entry(name).assets = 0 end
        end
    end
    if type(AM.region.ownedOrders) == "table" then
        local now = time()
        for name, orders in pairs(AM.region.ownedOrders) do
            local row = entry(name)
            if type(orders) == "table" then
                for _, order in ipairs(orders) do
                    local valid = type(order) == "table" and (order.char == nil or order.char == name)
                        and type(order.itemID) == "number" and order.itemID > 0
                        and type(order.qty) == "number" and order.qty > 0 and order.qty < math.huge
                        and type(order.totalPrice) == "number" and order.totalPrice > 0 and order.totalPrice < math.huge
                        and type(order.t) == "number" and order.t > 0 and order.t <= now
                    if valid then
                        local net, hasMarket = ownedOrderNetValue(order)
                        row.orders = (row.orders or 0) + net
                        row.ordersOldest = math.min(row.ordersOldest or order.t, order.t)
                        if not hasMarket then row.ordersUncertain = true end
                    else
                        row.ordersSkipped = (row.ordersSkipped or 0) + 1
                    end
                end
            end
        end
    end
    for _, item in ipairs(assets) do
        for name, qty in pairs(item.owners or {}) do
            local row = entry(name)
            row.assets = (row.assets or 0) + item.unitPrice * qty
            if item.valuationUncertain then row.uncertain = row.uncertain + 1 end
        end
    end
    local rows, walletTotal, assetsTotal = {}, 0, 0
    for _, row in pairs(byName) do
        table.insert(rows, row)
        walletTotal = walletTotal + (row.wallet or 0)
        assetsTotal = assetsTotal + (row.assets or 0)
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    return rows, walletTotal, assetsTotal
end

-- Cross-alt ownership lookup for item tooltips & crafting profit (bags + bank + mailbox/in-transit + active AH orders)
function Ledger.GetOwnedSummary(itemID)
    if not AM.region or not itemID or itemID <= 0 then return nil end
    local byChar = {}
    local total = 0
    local ahTotal = 0
    local mailTotal = 0

    if type(AM.region.assets) == "table" then
        for charName, data in pairs(AM.region.assets) do
            if type(data) == "table" then
                local bq = (type(data.bags) == "table" and tonumber(data.bags[itemID])) or 0
                local kq = (type(data.bank) == "table" and tonumber(data.bank[itemID])) or 0
                local mq = (type(data.mail) == "table" and tonumber(data.mail[itemID])) or 0
                local sum = bq + kq + mq
                if sum > 0 then
                    byChar[charName] = { total = sum, bags = bq, bank = kq, mail = mq }
                    total = total + sum
                    mailTotal = mailTotal + mq
                end
            end
        end
    end

    if type(AM.region.ownedOrders) == "table" then
        for _, list in pairs(AM.region.ownedOrders) do
            if type(list) == "table" then
                for _, o in ipairs(list) do
                    if type(o) == "table" and o.itemID == itemID then
                        local q = math.max(1, tonumber(o.qty) or 1)
                        ahTotal = ahTotal + q
                        total = total + q
                    end
                end
            end
        end
    end

    if total <= 0 then return nil end

    local rows = {}
    for cn, info in pairs(byChar) do
        table.insert(rows, { name = cn, total = info.total, bags = info.bags, bank = info.bank, mail = info.mail or 0 })
    end
    table.sort(rows, function(a, b)
        if a.total ~= b.total then return a.total > b.total end
        return a.name < b.name
    end)

    local parts = {}
    for _, r in ipairs(rows) do
        local locTag = ""
        if r.mail > 0 and r.bags == 0 and r.bank == 0 then
            locTag = " mail"
        elseif r.bank > 0 and r.bags == 0 and r.mail == 0 then
            locTag = " bank"
        end
        table.insert(parts, string.format("%s:%s%s", r.name, AM.Core.FormatQty(r.total), locTag))
    end
    if ahTotal > 0 then
        table.insert(parts, "AH:" .. AM.Core.FormatQty(ahTotal))
    end

    return {
        total = total,
        ahTotal = ahTotal,
        mailTotal = mailTotal,
        byChar = byChar,
        parts = parts,
        text = table.concat(parts, " · "),
    }
end

-- Stash Cash-Out Finder: scans ALL alts' bags & banks for items spiked above typical price right now
function Ledger.GetCashOutOpportunities(minDeltaPct)
    if not AM.region or not AM.Stats or not AM.Stats.GetItemMarketSummary then return {}, 0 end
    local minPct = tonumber(minDeltaPct) or 8
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}
    local isUtil = AM.Logistics and AM.Logistics.IsProtectedUtilityItem
    local curChar = Ledger.GetCharKey()

    local byItem = {}
    if type(AM.region.assets) == "table" then
        for charName, data in pairs(AM.region.assets) do
            if type(data) == "table" then
                local function addLoc(tbl, locKey)
                    if type(tbl) ~= "table" then return end
                    for itemID, qty in pairs(tbl) do
                        if qty and qty > 0 and (not ignored[itemID]) and (not (isUtil and isUtil(itemID))) then
                            local rec = byItem[itemID]
                            if not rec then
                                rec = { id = itemID, totalQty = 0, locs = {}, onCurrentBags = 0 }
                                byItem[itemID] = rec
                            end
                            rec.totalQty = rec.totalQty + qty
                            if charName == curChar and locKey == "bags" then
                                rec.onCurrentBags = rec.onCurrentBags + qty
                            end
                            local cEntry = rec.locs[charName]
                            if not cEntry then
                                cEntry = { bags = 0, bank = 0 }
                                rec.locs[charName] = cEntry
                            end
                            cEntry[locKey] = cEntry[locKey] + qty
                        end
                    end
                end
                addLoc(data.bags, "bags")
                addLoc(data.bank, "bank")
            end
        end
    end

    local out = {}
    local totalEstNet = 0
    for itemID, rec in pairs(byItem) do
        local sum = AM.Stats.GetItemMarketSummary(itemID)
        if sum and sum.min and sum.min > 0 and sum.median and sum.median > 0
            and (sum.samples or 0) >= 2 and sum.deltaPct and sum.deltaPct >= minPct then
            local name, _, quality, _, _, _, _, _, _, icon, sellPrice = AM.Core.GetItemInfo(itemID)
            quality = quality or 1
            sellPrice = sellPrice or 0
            local netUnit = math.floor(sum.min * 0.95)
            local estDep = math.floor(sellPrice * 0.15)
            if quality >= 1 and (netUnit - estDep) > sellPrice then
                local netTotal = netUnit * rec.totalQty
                local bonusTotal = math.max(0, math.floor((sum.min - sum.median) * 0.95) * rec.totalQty)
                totalEstNet = totalEstNet + netTotal

                local locParts = {}
                local locList = {}
                for cn, ce in pairs(rec.locs) do
                    local cTot = (ce.bags or 0) + (ce.bank or 0)
                    table.insert(locList, { name = cn, total = cTot, bags = ce.bags or 0, bank = ce.bank or 0 })
                end
                table.sort(locList, function(a, b)
                    if a.total ~= b.total then return a.total > b.total end
                    return a.name < b.name
                end)
                for _, l in ipairs(locList) do
                    local where = (l.bank > 0 and l.bags > 0) and "bag+bank"
                        or (l.bank > 0 and "bank" or "bag")
                    table.insert(locParts, string.format("%s:%s (%s)", l.name, AM.Core.FormatQty(l.total), where))
                end

                table.insert(out, {
                    id = itemID,
                    name = name or ("Item #" .. tostring(itemID)),
                    icon = icon or AM.Core.GetItemIcon(itemID),
                    quality = quality,
                    totalQty = rec.totalQty,
                    onCurrentBags = rec.onCurrentBags,
                    curMin = sum.min,
                    median = sum.median,
                    deltaPct = sum.deltaPct,
                    samples = sum.samples or 0,
                    netUnit = netUnit,
                    netTotal = netTotal,
                    bonusTotal = bonusTotal,
                    frontTag = sum.frontTag,
                    whereText = table.concat(locParts, " · "),
                })
            end
        end
    end

    table.sort(out, function(a, b)
        if a.netTotal ~= b.netTotal then return a.netTotal > b.netTotal end
        return (a.deltaPct or 0) > (b.deltaPct or 0)
    end)
    return out, totalEstNet
end

-- =========================================================================
-- ACTIVE FLIPS POSITION BOOK (3.0 Live Open-Lot Tracker & Portfolio Risk)
-- Tracks open bought lots you ACTUALLY still hold unbound (bags/bank/AH):
--   * Skips Keepers (ignoredSell)
--   * Skips soulbound / equipped / consumed lots (0 unbound in bags/bank/AH)
--   * Caps active qty to math.min(openQty, stashedQty + ahQty) so smelted or
--     crafted-away mats don't inflate open flip exposure
--   * Optional matsOnly (default true) hides BoE weapons & armor (classID 2/4)
-- =========================================================================
function Ledger.GetActiveFlips(opts)
    local out = {}
    local totals = {
        count = 0,
        profitCount = 0,
        waterCount = 0,
        totalCost = 0,
        totalNetMarket = 0,
        totalUnrealized = 0,
    }
    if not AM.region or type(AM.region.purchaseBasis) ~= "table" then
        return out, totals
    end

    opts = opts or {}
    local matsOnly = (opts.matsOnly ~= false)
    local ignored = (AM.settings and type(AM.settings.ignoredSell) == "table") and AM.settings.ignoredSell or {}

    local now = time()
    local seenIDs = {}
    for k, rec in pairs(AM.region.purchaseBasis) do
        if type(k) == "number" and k > 0 and type(rec) == "table" and not seenIDs[k] and not ignored[k] then
            local openQty = tonumber(rec.openQty) or 0
            local openCost = tonumber(rec.openCost) or 0
            if openQty > 0 and openCost > 0 then
                seenIDs[k] = true

                -- Check actual unbound/listed stock (bags + bank + AH). Soulbound/equipped/consumed items have 0!
                local owned = Ledger.GetOwnedSummary(k)
                local ahQty = (owned and owned.ahTotal) or 0
                local stashedQty = owned and math.max(0, (owned.total or 0) - ahQty) or 0
                local heldTotal = stashedQty + ahQty

                -- Optional commodities-only filter (excludes weapons classID=2 and armor classID=4)
                local passClass = true
                if matsOnly then
                    local classID = nil
                    if C_Item and C_Item.GetItemInfoInstant then
                        _, _, _, _, _, classID = C_Item.GetItemInfoInstant(k)
                    elseif GetItemInfoInstant then
                        _, _, _, _, _, classID = GetItemInfoInstant(k)
                    end
                    if classID == nil and AM.db and type(AM.db.itemCache) == "table" and type(AM.db.itemCache[k]) == "table" then
                        classID = AM.db.itemCache[k].cl
                    end
                    if classID == 2 or classID == 4 then
                        passClass = false
                    end
                end

                if heldTotal > 0 and passClass then
                    local avgCost = math.floor((openCost / openQty) + 0.5)
                    local activeQty = math.min(openQty, heldTotal)
                    local activeCost = math.floor((avgCost * activeQty) + 0.5)
                    local lastUnit = (tonumber(rec.lastUnit) and tonumber(rec.lastUnit) > 0) and tonumber(rec.lastUnit) or avgCost
                    local breakeven = math.ceil(avgCost / 0.95)

                    local name, _, quality, _, _, _, _, _, _, icon = AM.Core.GetItemInfo(k)
                    if not name and AM.Core.GetCachedItemBasic then
                        local cn, cq, _, cic = AM.Core.GetCachedItemBasic(k)
                        name = cn
                        quality = quality or cq
                        icon = icon or cic
                    end
                    name = name or rec.nameKey or ("Item #" .. tostring(k))

                    local liveMin = AM.Core.GetBestKnownPrice(k)
                    local med = (AM.Stats and AM.Stats.GetRollingMedian) and AM.Stats.GetRollingMedian(k) or nil
                    local netUnit = (liveMin and liveMin > 0) and math.floor(liveMin * 0.95 + 0.5) or nil
                    local marketNetTotal = netUnit and (netUnit * activeQty) or nil
                    local unrealizedProfit = netUnit and ((netUnit - avgCost) * activeQty) or nil
                    local unrealizedPct = (netUnit and avgCost > 0) and (((netUnit - avgCost) / avgCost) * 100) or nil

                    local status = "UNSCANNED"
                    local prio = 3
                    if unrealizedPct then
                        if unrealizedPct >= 10 then
                            status = "PROFIT"
                            prio = 1
                            totals.profitCount = totals.profitCount + 1
                        elseif unrealizedPct >= 0 then
                            status = "GREEN"
                            prio = 2
                        else
                            status = "WATER"
                            prio = 4
                            totals.waterCount = totals.waterCount + 1
                        end
                    end

                    local daysHeld = (tonumber(rec.lastT) and tonumber(rec.lastT) > 0)
                        and math.max(0, (now - tonumber(rec.lastT)) / 86400.0) or 0
                    local expired = Ledger.GetExpiredCount(name)

                    totals.count = totals.count + 1
                    totals.totalCost = totals.totalCost + activeCost
                    if marketNetTotal then
                        totals.totalNetMarket = totals.totalNetMarket + marketNetTotal
                        totals.totalUnrealized = totals.totalUnrealized + (unrealizedProfit or 0)
                    end

                    table.insert(out, {
                        id = k,
                        name = name,
                        icon = icon or AM.Core.GetItemIcon(k),
                        quality = quality or 1,
                        openQty = activeQty,
                        rawOpenQty = openQty,
                        openCost = activeCost,
                        avgCost = avgCost,
                        lastUnit = lastUnit,
                        lastQty = tonumber(rec.lastQty) or 0,
                        breakeven = breakeven,
                        liveMin = liveMin,
                        median = med,
                        netUnit = netUnit,
                        marketNetTotal = marketNetTotal,
                        unrealizedProfit = unrealizedProfit,
                        unrealizedPct = unrealizedPct,
                        stashedQty = stashedQty,
                        ahQty = ahQty,
                        ownedText = owned and owned.text or "",
                        daysHeld = daysHeld,
                        expired = expired,
                        status = status,
                        prio = prio,
                    })
                end
            end
        end
    end

    for _, row in ipairs(out) do
        row.concentrationPct = (totals.totalCost > 0) and ((row.openCost / totals.totalCost) * 100) or 0
    end

    table.sort(out, function(a, b)
        if a.prio ~= b.prio then return a.prio < b.prio end
        local ap = a.unrealizedProfit or -1
        local bp = b.unrealizedProfit or -1
        if ap ~= bp then return ap > bp end
        return a.openCost > b.openCost
    end)

    return out, totals
end

-- Manually close an open flip lot (e.g., if you used/crafted/consumed the items outside the AH)
function Ledger.CloseFlipLot(itemID, itemName)
    if not AM.region or type(AM.region.purchaseBasis) ~= "table" then return false end
    local pb = AM.region.purchaseBasis
    local closed = false
    local idNum = tonumber(itemID)
    local nKey = (type(itemName) == "string" and itemName ~= "" and itemName:lower()) or nil
    if idNum and type(pb[idNum]) == "table" then
        if not nKey and type(pb[idNum].nameKey) == "string" then nKey = pb[idNum].nameKey end
        pb[idNum].openQty = 0
        pb[idNum].openCost = 0
        closed = true
    end
    if nKey and type(pb[nKey]) == "table" then
        pb[nKey].openQty = 0
        pb[nKey].openCost = 0
        closed = true
    end
    if closed then
        AM.Notify("LEDGER_UPDATED")
    end
    return closed
end

-- Build Chart.lua overlay data: personal Avg Cost, Breakeven (+5% cut), and timestamped BUY/SALE fills
function Ledger.GetItemTradeOverlay(itemID, itemName)
    if not AM.region or not itemID or itemID <= 0 then return nil end
    local name = itemName
    if not name or name == "" then
        name = AM.Core.GetItemInfo(itemID)
        if not name and AM.Core.GetCachedItemBasic then
            name = AM.Core.GetCachedItemBasic(itemID)
        end
    end
    local nameLow = (type(name) == "string" and name ~= "") and name:lower() or nil

    local basis = Ledger.GetPurchaseBasis(itemID, name)
    local avgCost, lastBuy, breakeven, openQty = nil, nil, nil, 0
    if basis then
        openQty = tonumber(basis.openQty) or 0
        if openQty > 0 and (tonumber(basis.openCost) or 0) > 0 then
            avgCost = math.floor((basis.openCost / openQty) + 0.5)
        elseif (tonumber(basis.avgUnit) or 0) > 0 then
            avgCost = tonumber(basis.avgUnit)
        end
        if (tonumber(basis.lastUnit) or 0) > 0 then
            lastBuy = tonumber(basis.lastUnit)
        end
        if avgCost and avgCost > 0 then
            breakeven = math.ceil(avgCost / 0.95)
        end
    end

    local fills = {}
    local txs = AM.region.ledger and AM.region.ledger.txs
    if type(txs) == "table" then
        for i = #txs, 1, -1 do
            local tx = txs[i]
            if type(tx) == "table" and (tx.kind == "BUY" or tx.kind == "SALE") and (tx.t or 0) > 0 then
                local match = (tonumber(tx.itemID) == itemID)
                    or (nameLow and type(tx.item) == "string" and tx.item:lower() == nameLow)
                if match then
                    local qty = math.max(1, tonumber(tx.qty) or 1)
                    local amt = (tx.kind == "BUY") and (tonumber(tx.gross) or tonumber(tx.net) or 0)
                        or (tonumber(tx.gross) or tonumber(tx.net) or 0)
                    if amt > 0 then
                        table.insert(fills, {
                            t = tx.t,
                            kind = tx.kind,
                            unit = math.floor((amt / qty) + 0.5),
                            qty = qty,
                        })
                        if #fills >= 40 then break end
                    end
                end
            end
        end
    end

    if (not avgCost) and #fills == 0 then return nil end
    return {
        avgCost = avgCost,
        lastBuy = lastBuy,
        breakeven = breakeven,
        openQty = openQty,
        fills = fills,
    }
end

-- Evaluate live undercut / LIFO queue / bait status & deposit economics for an active AH order
function Ledger.EvaluateOrderStatus(order)
    if type(order) ~= "table" then return nil end
    local unit = type(order.unitPrice) == "number" and order.unitPrice > 0 and order.unitPrice < math.huge and order.unitPrice or nil
    if not unit or order.priceKind ~= "buyout" then
        return { code = "PRICE_UNKNOWN", label = "PRICE ?", severity = 0 }
    end

    local itemID = tonumber(order.itemID)
    if not itemID or itemID <= 0 then
        return { code = "UNSCANNED", label = "UNSCANNED", severity = 0 }
    end
    local mktMin, rec = AM.Core.GetBestKnownPrice(itemID)
    if not mktMin or mktMin <= 0 then
        return { code = "UNSCANNED", label = "UNSCANNED", severity = 0 }
    end

    local skipBait = AM.settings and AM.settings.skipBait
    local secondMin = (type(rec) == "table" and tonumber(rec.secondMin)) or nil
    local topPriceQty = (type(rec) == "table" and tonumber(rec.topPriceQty)) or nil
    local scanAge = (type(rec) == "table" and tonumber(rec.t)) and math.max(0, time() - tonumber(rec.t)) or nil
    local qty = math.max(1, tonumber(order.qty) or 1)
    local expired = Ledger.GetExpiredCount(order.name)

    -- Estimate relist deposit (Classic standard: 15% / 30% / 60% of vendor price for 12h / 24h / 48h)
    local _, _, _, _, _, _, _, _, _, _, sp = AM.Core.GetItemInfo(itemID)
    local durIdx = (AM.settings and AM.settings.sellDuration) or 2
    local depMult = (durIdx == 1) and 0.15 or ((durIdx == 3) and 0.60 or 0.30)
    local estDeposit = (type(sp) == "number" and sp > 0) and math.max(1, math.floor(sp * qty * depMult + 0.5)) or 0

    if mktMin < unit then
        local isBait = skipBait and secondMin and secondMin > 0
            and (mktMin < secondMin * 0.85)
            and (not topPriceQty or topPriceQty <= 3)
            and (secondMin >= unit)
        if isBait then
            return {
                code = "BAIT",
                label = "BAIT (" .. AM.Core.FormatGold(mktMin, true) .. ")",
                severity = 1,
                mktMin = mktMin,
                secondMin = secondMin,
                topPriceQty = topPriceQty,
                scanAge = scanAge,
                estDeposit = estDeposit,
                expired = expired,
                advice = "Tiny bait listing below real wall (" .. AM.Core.FormatGold(secondMin, true) .. ") — HOLD!",
            }
        end
        local diff = unit - mktMin
        local relistNet = math.floor(mktMin * 0.95 * qty) - estDeposit
        local advice = (estDeposit > 0 and relistNet <= 0)
            and "Relist deposit eats margin — let expire or hold."
            or ((expired >= 3) and ("Expired " .. expired .. "x before — cancel & undercut cleanly.") or "Cancel & relist at current wall.")
        return {
            code = "UNDERCUT",
            label = "UNDERCUT (" .. AM.Core.FormatGold(mktMin, true) .. ")",
            severity = 3,
            mktMin = mktMin,
            diff = diff,
            topPriceQty = topPriceQty,
            scanAge = scanAge,
            estDeposit = estDeposit,
            expired = expired,
            advice = advice,
        }
    elseif mktMin == unit and topPriceQty and topPriceQty > qty then
        local otherQty = topPriceQty - qty
        return {
            code = "SHARED",
            label = "TIED (+" .. AM.Core.FormatQty(otherQty) .. ")",
            severity = 2,
            mktMin = mktMin,
            topPriceQty = topPriceQty,
            otherQty = otherQty,
            scanAge = scanAge,
            estDeposit = estDeposit,
            expired = expired,
            advice = string.format("%s other units share your exact price (LIFO queue risk if posted after you).", AM.Core.FormatQty(otherQty)),
        }
    end

    return {
        code = "TOP",
        label = (scanAge and scanAge <= 300) and "LIVE TOP" or "TOP",
        severity = 0,
        mktMin = mktMin,
        topPriceQty = topPriceQty,
        scanAge = scanAge,
        estDeposit = estDeposit,
        expired = expired,
        advice = "Cheapest on the board — let it sell.",
    }
end

-- Remove a deleted/retired alt from SavedVariables cleanly (/am forget <name>)
function Ledger.ForgetCharacter(targetName)
    if not AM.region or type(targetName) ~= "string" then return false, "Specify a character name." end
    local want = targetName:match("^%s*(.-)%s*$")
    if not want or want == "" then return false, "Usage: /am forget <CharacterName>" end
    local lowWant = want:lower()
    local curLow = Ledger.GetCharKey():lower()
    if lowWant == curLow then
        return false, "Cannot forget the character you are currently logged into."
    end

    local removedAny = false
    local matchedName = want
    local tables = { AM.region.assets, AM.region.wallets, AM.region.ownedOrders, AM.region.characters }
    for _, tbl in ipairs(tables) do
        if type(tbl) == "table" then
            local toDel = {}
            for k in pairs(tbl) do
                if type(k) == "string" and k:lower() == lowWant then
                    table.insert(toDel, k)
                    matchedName = k
                end
            end
            for _, k in ipairs(toDel) do
                tbl[k] = nil
                removedAny = true
            end
        end
    end

    if not removedAny then
        return false, "No saved data found for '" .. want .. "' on this realm/faction."
    end
    AM.Notify("ASSETS_UPDATED")
    AM.Notify("ORDERS_UPDATED")
    return true, "Removed saved bags, bank, wallet, orders, and gear snapshot for " .. matchedName .. "."
end

-- =========================================================================
-- 3. ACTIVE ORDERS MONITOR (Owned Auctions across Characters)
-- =========================================================================
local ownedQueryPending = false

function Ledger.QueryOwnedOrders()
    if not AM.Scanner or not AM.Scanner.GetStatus().ahOpen then return end
    if C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions then
        pcall(C_AuctionHouse.QueryOwnedAuctions, {})
    end
end

local function requestOwnedOrdersRefresh()
    if ownedQueryPending then return end
    ownedQueryPending = true
    C_Timer.After(0.6, function()
        ownedQueryPending = false
        Ledger.QueryOwnedOrders()
    end)
end

local function captureOwnedAuctions()
    if not AM.region or not C_AuctionHouse or not C_AuctionHouse.GetNumOwnedAuctions then return end
    local charKey = Ledger.GetCharKey()
    local n = C_AuctionHouse.GetNumOwnedAuctions() or 0
    local list = {}
    local now = time()
    for i = 1, n do
        local info = C_AuctionHouse.GetOwnedAuctionInfo(i)
        if info and info.status == 0 and info.itemKey and info.itemKey.itemID then -- 0 = Active
            local itemID = info.itemKey.itemID
            local qty = math.max(1, tonumber(info.quantity) or 1)
            -- In WoW 12.x / Forever C_AuctionHouse, buyoutAmount is per-unit for commodities
            -- (and qty == 1 for non-commodity gear), so total listing value is unit * qty.
            local unit = info.buyoutAmount or info.bidAmount or 0
            local totalBuy = unit * qty
            local name, _, _, _, _, _, _, _, _, icon = AM.Core.GetItemInfo(itemID)
            table.insert(list, {
                auctionID = info.auctionID,
                itemID = itemID,
                name = name or ("Item #" .. itemID),
                icon = icon or AM.Core.GetItemIcon(itemID),
                qty = qty,
                unitPrice = unit,
                totalPrice = totalBuy,
                priceKind = info.buyoutAmount and info.buyoutAmount > 0 and "buyout"
                    or (not info.buyoutAmount and info.bidAmount and info.bidAmount > 0 and "bid" or nil),
                timeLeft = info.timeLeftSeconds or 0,
                char = charKey,
                t = now,
            })
        end
    end
    AM.region.ownedOrders[charKey] = list
    AM.Notify("ORDERS_UPDATED", charKey)
end

function Ledger.SnapshotWallet()
    if not AM.region or not GetMoney then return end
    if type(AM.region.wallets) ~= "table" then AM.region.wallets = {} end
    AM.region.wallets[Ledger.GetCharKey()] = GetMoney() or 0
end

function Ledger.GetNetWorthBreakdown(precomputedAssetsTotal)
    Ledger.SnapshotWallet()
    local walletTotal = 0
    local charCount = 0
    if AM.region and type(AM.region.wallets) == "table" then
        for _, c in pairs(AM.region.wallets) do
            walletTotal = walletTotal + (tonumber(c) or 0)
            charCount = charCount + 1
        end
    end
    local assetsTotal = precomputedAssetsTotal
    if assetsTotal == nil then
        local _, computed = Ledger.GetAggregatedAssets()
        assetsTotal = computed or 0
    end
    local orders = Ledger.GetAllOwnedOrders()
    local ordersTotal = 0
    for _, o in ipairs(orders) do
        ordersTotal = ordersTotal + ownedOrderNetValue(o)
    end
    local total = walletTotal + assetsTotal + ordersTotal

    -- Record daily net-worth snapshot (coalesced per calendar day)
    if AM.region then
        if type(AM.region.wealthHistory) ~= "table" then AM.region.wealthHistory = {} end
        local hist = AM.region.wealthHistory
        local dayKey = (AM.Core and AM.Core.GetLocalDayBucket) and AM.Core.GetLocalDayBucket(time())
            or (math.floor(time() / 86400) * 86400)
        local last = hist[#hist]
        if last and last.t == dayKey then
            last.total = total
            last.wallet = walletTotal
            last.assets = assetsTotal
            last.orders = ordersTotal
        else
            table.insert(hist, {
                t = dayKey,
                total = total,
                wallet = walletTotal,
                assets = assetsTotal,
                orders = ordersTotal,
            })
            while #hist > 365 do table.remove(hist, 1) end
        end
    end

    return {
        total = total,
        walletTotal = walletTotal,
        assetsTotal = assetsTotal,
        ordersTotal = ordersTotal,
        charCount = charCount,
        history = (AM.region and AM.region.wealthHistory) or {},
    }
end

function Ledger.GetAllOwnedOrders()
    if not AM.region then return {} end
    local entries, out = {}, {}
    for charName, list in pairs(AM.region.ownedOrders) do
        if type(list) == "table" then
            for index, o in ipairs(list) do
                table.insert(entries, { order = o, owner = charName, index = index })
            end
        end
    end
    table.sort(entries, function(a, b)
        local ac, bc = a.order.char or "", b.order.char or ""
        if ac ~= bc then return ac < bc end
        local an, bn = a.order.name or "", b.order.name or ""
        if an ~= bn then return an < bn end
        if a.owner ~= b.owner then return a.owner < b.owner end
        return a.index < b.index
    end)
    for i, entry in ipairs(entries) do out[i] = entry.order end
    return out
end

function Ledger.CancelOrder(auctionID)
    if not auctionID or not C_AuctionHouse or not C_AuctionHouse.CancelAuction then return false end
    if not AM.Scanner.GetStatus().ahOpen then return false end
    local ok = pcall(C_AuctionHouse.CancelAuction, auctionID)
    if ok then
        C_Timer.After(0.4, function()
            Ledger.QueryOwnedOrders()
        end)
    end
    return ok
end

-- Event hooks (debounced bursts prevent O(N^2) stutter on Open All mail!)
local mailScanPending = false
local bagSnapPending = false
local bankSnapPending = false

local function scheduleMailScan(delay)
    if mailScanPending then return end
    mailScanPending = true
    C_Timer.After(delay or 0.15, function()
        mailScanPending = false
        Ledger.ScanMailbox()
    end)
end

local function scheduleBagSnap(delay)
    if bagSnapPending then return end
    bagSnapPending = true
    C_Timer.After(delay or 0.45, function()
        bagSnapPending = false
        Ledger.SnapshotBags()
    end)
end

local function scheduleBankSnap(delay)
    if bankSnapPending then return end
    bankSnapPending = true
    C_Timer.After(delay or 0.25, function()
        bankSnapPending = false
        if bankOpen then Ledger.SnapshotBank() end
    end)
end

local evFrame = CreateFrame("Frame")
evFrame:RegisterEvent("MAIL_SHOW")
evFrame:RegisterEvent("MAIL_INBOX_UPDATE")
pcall(evFrame.RegisterEvent, evFrame, "MAIL_SEND_SUCCESS")
pcall(evFrame.RegisterEvent, evFrame, "MAIL_FAILED")
pcall(evFrame.RegisterEvent, evFrame, "MAIL_CLOSED")
evFrame:RegisterEvent("BAG_UPDATE_DELAYED")
evFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
evFrame:RegisterEvent("BANKFRAME_OPENED")
evFrame:RegisterEvent("BANKFRAME_CLOSED")
pcall(evFrame.RegisterEvent, evFrame, "PLAYER_BANKSLOTS_CHANGED")
pcall(evFrame.RegisterEvent, evFrame, "BANK_TABS_CHANGED")
evFrame:RegisterEvent("OWNED_AUCTIONS_UPDATED")
evFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
pcall(evFrame.RegisterEvent, evFrame, "AUCTION_HOUSE_AUCTION_CREATED")
evFrame:RegisterEvent("PLAYER_MONEY")
evFrame:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
pcall(evFrame.RegisterEvent, evFrame, "COMMODITY_PURCHASE_FAILED")

evFrame:SetScript("OnEvent", function(_, event)
    if event == "MAIL_SHOW" then
        Ledger.ScanMailbox()
    elseif event == "MAIL_INBOX_UPDATE" then
        scheduleMailScan(0.15)
    elseif event == "MAIL_SEND_SUCCESS" then
        if Ledger._commitPendingSentMail then Ledger._commitPendingSentMail() end
    elseif event == "MAIL_FAILED" or event == "MAIL_CLOSED" then
        if Ledger._clearPendingSentMail then Ledger._clearPendingSentMail() end
    elseif event == "COMMODITY_PURCHASE_FAILED" then
        pendingBuy = nil
    elseif event == "BAG_UPDATE_DELAYED" or event == "PLAYER_ENTERING_WORLD" then
        Ledger.SnapshotWallet()
        scheduleBagSnap(0.45)
        if bankOpen then
            scheduleBankSnap(0.25)
        end
        if event == "BAG_UPDATE_DELAYED" and AM.Scanner and AM.Scanner.GetStatus().ahOpen then
            requestOwnedOrdersRefresh()
        end
    elseif event == "PLAYER_BANKSLOTS_CHANGED" or event == "BANK_TABS_CHANGED" then
        if bankOpen then
            scheduleBankSnap(0.2)
        end
    elseif event == "BANKFRAME_OPENED" then
        bankOpen = true
        scheduleBankSnap(0.3)
    elseif event == "BANKFRAME_CLOSED" then
        Ledger.SnapshotBank()
        bankOpen = false
    elseif event == "AUCTION_HOUSE_SHOW" then
        C_Timer.After(1.2, Ledger.QueryOwnedOrders)
    elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
        requestOwnedOrdersRefresh()
    elseif event == "OWNED_AUCTIONS_UPDATED" then
        captureOwnedAuctions()
    elseif event == "PLAYER_MONEY" and not pendingBuy then
        Ledger.SnapshotWallet()
    elseif (event == "PLAYER_MONEY" or event == "COMMODITY_PURCHASE_SUCCEEDED") and pendingBuy then
        Ledger.SnapshotWallet()
        local now = time()
        if (now - (pendingBuy.t or 0)) <= 6 then
            local curMoney = (GetMoney and GetMoney()) or 0
            local spent = (pendingBuy.moneyBefore or 0) - curMoney
            if spent <= 0 and event == "COMMODITY_PURCHASE_SUCCEEDED" and (pendingBuy.quotedTotal or 0) > 0 then
                spent = pendingBuy.quotedTotal
            end
            if spent > 0 then
                local itemID = pendingBuy.itemID
                local qty = math.max(1, pendingBuy.qty or 1)
                local nm = pendingBuy.name or (itemID and AM.Core.GetItemInfo(itemID)) or (itemID and ("Item #" .. itemID)) or "Commodity"
                local norm = tostring(nm):lower()
                -- Track remaining mailbox qty so split commodity mails never double-log
                local prevRB = recentBuys[norm]
                local prevRem = (prevRB and (now - (prevRB.t or 0)) <= 600 and prevRB.remQty) or 0
                recentBuys[norm] = { qty = qty, remQty = prevRem + qty, spent = spent, t = now }

                -- Log 1 exact commodity BUY transaction immediately (no split-mail or bogus 1c invoice drift)
                if AM.region and AM.region.ledger and type(AM.region.ledger.txs) == "table" then
                    Ledger.RecordPurchaseBasis(itemID, nm, qty, spent, now)
                    table.insert(AM.region.ledger.txs, {
                        t = now,
                        char = Ledger.GetCharKey(),
                        kind = "BUY",
                        item = nm,
                        itemID = itemID,
                        qty = qty,
                        gross = spent,
                        cut = 0,
                        deposit = 0,
                        net = -spent,
                        party = "Auction House",
                    })
                    while #AM.region.ledger.txs > 2000 do
                        table.remove(AM.region.ledger.txs, 1)
                    end
                    AM.Notify("LEDGER_UPDATED", 1)
                end
                pendingBuy = nil
            end
        else
            pendingBuy = nil
        end
    end
end)

-- Roll transactions older than retentionDays (default 90d) into daily per-item summaries
-- and prune mail-dedupe keys older than 45d (WoW mail expires after 30d). Preserves exact
-- cashflow, MY TRADES totals, and realized flip profit while keeping SavedVariables lean.
function Ledger.CompactOldTransactions(retentionDays)
    if not AM.region or not AM.region.ledger then return 0 end
    local now = time()

    -- 1) Prune expired mail-dedupe keys (> 45 days old)
    local seenCutoff = now - (45 * 86400)
    if type(AM.region.ledger.seenMail) == "table" then
        for k, ts in pairs(AM.region.ledger.seenMail) do
            if type(ts) == "number" and ts < seenCutoff then
                AM.region.ledger.seenMail[k] = nil
            end
        end
    end
    if type(AM.region.ledger.seen) == "table" then
        for k, ts in pairs(AM.region.ledger.seen) do
            if type(ts) == "number" and ts < seenCutoff then
                AM.region.ledger.seen[k] = nil
            end
        end
    end
    if type(AM.region.ledger.postedDeps) == "table" then
        local depCutoff = now - (7 * 86400)
        for nm, qList in pairs(AM.region.ledger.postedDeps) do
            if type(qList) == "table" then
                while #qList > 0 and (qList[1].t or 0) < depCutoff do
                    table.remove(qList, 1)
                end
                if #qList == 0 then AM.region.ledger.postedDeps[nm] = nil end
            else
                AM.region.ledger.postedDeps[nm] = nil
            end
        end
    end

    -- 2) Compact old ledger transactions into daily (day, char, kind, item) buckets
    local txs = AM.region.ledger.txs
    if type(txs) ~= "table" or #txs <= 400 then return 0 end
    local cutoff = now - ((retentionDays or 90) * 86400)

    local hasOld = false
    for _, tx in ipairs(txs) do
        if tx and (tx.t or 0) < cutoff and not tx.compacted then
            hasOld = true
            break
        end
    end
    if not hasOld then return 0 end

    local buckets = {}
    local bucketList = {}
    local kept = {}
    for _, tx in ipairs(txs) do
        if tx and (tx.t or 0) < cutoff then
            local dayKey = date("%Y-%m-%d", tx.t or 0)
            local itemLower = tostring(tx.item or "Unknown Item"):lower()
            local bk = dayKey .. "|" .. tostring(tx.char or "?") .. "|" .. tostring(tx.kind or "?") .. "|" .. itemLower
            local b = buckets[bk]
            if not b then
                b = {
                    t = tx.t or 0,
                    char = tx.char or "?",
                    kind = tx.kind,
                    item = tx.item or "Unknown Item",
                    itemID = tx.itemID,
                    qty = 0,
                    gross = 0,
                    cut = 0,
                    deposit = 0,
                    net = 0,
                    party = "",
                    costBasis = nil,
                    realizedProfit = nil,
                    realizedPct = nil,
                    flipQty = nil,
                    compacted = true,
                }
                buckets[bk] = b
                table.insert(bucketList, b)
            end
            if (tx.t or 0) > b.t then b.t = tx.t or 0 end
            if not b.itemID and tx.itemID then b.itemID = tx.itemID end
            b.qty = b.qty + math.max(1, tonumber(tx.qty) or 1)
            b.gross = b.gross + (tonumber(tx.gross) or 0)
            b.cut = b.cut + (tonumber(tx.cut) or 0)
            b.deposit = b.deposit + (tonumber(tx.deposit) or 0)
            b.net = b.net + (tonumber(tx.net) or 0)
            if tx.realizedProfit ~= nil and (tx.costBasis or 0) > 0 then
                b.costBasis = (b.costBasis or 0) + tx.costBasis
                b.realizedProfit = (b.realizedProfit or 0) + tx.realizedProfit
                b.flipQty = (b.flipQty or 0) + (tx.flipQty or tonumber(tx.qty) or 1)
                if b.costBasis > 0 then
                    b.realizedPct = (b.realizedProfit / b.costBasis) * 100
                end
            end
        elseif tx then
            table.insert(kept, tx)
        end
    end

    table.sort(bucketList, function(a, b) return (a.t or 0) < (b.t or 0) end)
    local merged = {}
    for _, b in ipairs(bucketList) do table.insert(merged, b) end
    for _, tx in ipairs(kept) do table.insert(merged, tx) end

    local saved = #txs - #merged
    if saved > 0 then
        AM.region.ledger.txs = merged
    end
    return saved
end

-- Auto-heal prior SALE rows, scrub pre-v1.7.0 duplicate/1c commodity BUY ghosts, & rebuild honest flip lots
AM.Subscribe(function(event)
    if event == "ITEM_CACHE_UPDATED" or event == "WATCHLIST_CHANGED" or event == "FULL_SCAN_COMPLETE" then
        nameMetaCache = nil
        return
    end
    if event == "DB_READY" and AM.region and AM.region.ledger and type(AM.region.ledger.txs) == "table" then
        nameMetaCache = nil
        if type(AM.region.purchaseBasis) ~= "table" then AM.region.purchaseBasis = {} end
        local txs = AM.region.ledger.txs
        local needReplay = (not AM.region.flipBasisV141)

        if not AM.region.buyGhostFixV170 then
            AM.region.buyGhostFixV170 = true
            local cleaned = {}
            local removed = 0
            for idx, tx in ipairs(txs) do
                local drop = false
                if tx and tx.kind == "BUY" and (tx.qty or 0) > 1 then
                    local g = tx.gross or 0
                    local q = tx.qty or 0
                    -- 1) Drop 1c-per-unit post-loot ghost invoices (gross == qty)
                    if g == q then
                        drop = true
                    -- 2) Drop qty*qty duplicate invoice logged within 15s of the real wallet-delta BUY
                    elseif g == (q * q) then
                        for j, other in ipairs(txs) do
                            if j ~= idx and other and other.kind == "BUY"
                                and other.item == tx.item and other.char == tx.char
                                and other.qty == q and math.abs((other.t or 0) - (tx.t or 0)) <= 15
                                and (other.gross or 0) > q and (other.gross or 0) ~= (q * q) then
                                drop = true
                                break
                            end
                        end
                    end
                end
                if drop then
                    removed = removed + 1
                else
                    table.insert(cleaned, tx)
                end
            end
            if removed > 0 then
                AM.region.ledger.txs = cleaned
                txs = cleaned
                needReplay = true
            end
        end

        if not AM.region.ledgerCleanV171 then
            AM.region.ledgerCleanV171 = true
            local cleaned = {}
            local removed = 0
            local lastSale = nil
            for _, tx in ipairs(txs) do
                local drop = false
                if tx and tx.kind == "BUY" and (tx.qty or 0) > 1 and (tx.gross or 0) <= (tx.qty or 0) then
                    -- Bogus <=1c/unit Forever commodity buyer mail invoice
                    drop = true
                elseif tx and tx.kind == "SALE" and lastSale
                    and lastSale.char == tx.char and lastSale.item == tx.item
                    and (lastSale.qty or 1) == (tx.qty or 1)
                    and (lastSale.cut or 0) == (tx.cut or 0)
                    and (tx.deposit or 0) > 0
                    and math.abs((tx.t or 0) - (lastSale.t or 0)) <= 15
                    and ((lastSale.net or 0) - (tx.net or 0)) == (tx.deposit or 0) then
                    -- Post-TakeInboxMoney duplicate SALE row missing refunded deposit
                    drop = true
                end
                if drop then
                    removed = removed + 1
                else
                    table.insert(cleaned, tx)
                    if tx and tx.kind == "SALE" then lastSale = tx end
                end
            end
            if removed > 0 then
                AM.region.ledger.txs = cleaned
                txs = cleaned
                needReplay = true
            end
        end

        local hasBasis = next(AM.region.purchaseBasis) ~= nil
        for _, tx in ipairs(txs) do
            if tx and tx.kind == "SALE" and (tx.net or 0) > 0 and (tx.gross or 0) < tx.net then
                tx.gross = tx.net + (tx.cut or 0)
            elseif (not hasBasis) and tx and tx.kind == "BUY" and (tx.gross or 0) > 0 then
                Ledger.RecordPurchaseBasis(tx.itemID, tx.item, tx.qty or 1, tx.gross, tx.t, false)
            end
        end

        if needReplay or not AM.region.flipBasisV311 then
            AM.region.flipBasisV141 = true
            AM.region.flipBasisV311 = true
            AM.region.purchaseBasis = {}
            for _, tx in ipairs(txs) do
                if tx and tx.kind == "BUY" and (tx.gross or 0) > 0 then
                    Ledger.RecordPurchaseBasis(tx.itemID, tx.item, tx.qty or 1, tx.gross, tx.t, false)
                elseif tx and tx.kind == "SALE" and tx.item then
                    local trueSaleNet = computeTrueSaleNet(tx.gross, tx.net, tx.cut, tx.deposit)
                    local cb, rp, rpct, fq = Ledger.ConsumePurchaseBasis(tx.itemID, tx.item, tx.qty or 1, trueSaleNet)
                    tx.costBasis = cb
                    tx.realizedProfit = rp
                    tx.realizedPct = rpct
                    tx.flipQty = fq
                end
            end
        end

        -- Build/backfill compact personal SALE averages including lot-matched flip P&L (O(1) tooltip lookup)
        if type(AM.region.saleStats) ~= "table" or next(AM.region.saleStats) == nil or needReplay or not AM.region.saleStatsV311 then
            AM.region.saleStatsV220 = true
            AM.region.saleStatsV311 = true
            AM.region.saleStats = {}
            for _, tx in ipairs(txs) do
                if tx and tx.kind == "SALE" and tx.item then
                    Ledger.RecordSaleStats(tx.itemID, tx.item, tx.qty or 1, tx.gross, tx.net, tx.cut, tx.deposit, tx.t, tx.costBasis, tx.realizedProfit, tx.flipQty)
                end
            end
        end

        -- One-time repair for pre-v2.3.0 commodity ownedOrders where unitPrice was divided by qty
        if not AM.region.ownedOrdersUnitFixV230 and type(AM.region.ownedOrders) == "table" then
            AM.region.ownedOrdersUnitFixV230 = true
            for _, olist in pairs(AM.region.ownedOrders) do
                if type(olist) == "table" then
                    for _, o in ipairs(olist) do
                        if type(o) == "table" and (o.qty or 1) > 1 and (o.totalPrice or 0) > 0 and (o.unitPrice or 0) < o.totalPrice then
                            o.unitPrice = o.totalPrice
                            o.totalPrice = o.unitPrice * o.qty
                        end
                    end
                end
            end
        end

        Ledger.CompactOldTransactions(90)
        -- Defer SnapshotWallet to PLAYER_ENTERING_WORLD so GetMoney()==0 on early ADDON_LOADED never clobbers saved gold!
    end
end)
