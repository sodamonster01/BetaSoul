local ADDON_NAME, AM = ...

AM.VERSION = "3.1.1"
AM.INDEX_KEY = "MACRO_INDEX"
AM.COALESCE_WINDOW = 900      -- 15 min: update latest point instead of duplicating rapid AH re-opens
AM.MAX_HISTORY = 720          -- ~1 year at 2 scans/day per commodity

AM.Core = {}
local Core = AM.Core

AM.listeners = {}

function AM.Subscribe(fn)
    table.insert(AM.listeners, fn)
end

function AM.Notify(event, ...)
    for _, fn in ipairs(AM.listeners) do
        local ok, err = pcall(fn, event, ...)
        if not ok and geterrorhandler then
            geterrorhandler()(err)
        end
    end
end

-- Safe wrappers for Retail 10.0+ / 12.x C_Item & C_Container APIs
function Core.GetItemInfo(itemID)
    if C_Item and C_Item.GetItemInfo then
        return C_Item.GetItemInfo(itemID)
    elseif GetItemInfo then
        return GetItemInfo(itemID)
    end
    return nil
end

function Core.GetItemIcon(itemID)
    if C_Item and C_Item.GetItemIconByID then
        return C_Item.GetItemIconByID(itemID)
    elseif GetItemIcon then
        return GetItemIcon(itemID)
    end
    return 134400 -- question mark
end

-- Permanent item metadata cache helper (prevents WoW client cache eviction -> "Item #..." & 0c vendor EV)
local itemLoadRequested = {}

function Core.CacheItemMeta(itemID, fallbackName)
    itemID = tonumber(itemID)
    if not itemID or itemID <= 0 or not AM.db or type(AM.db.itemCache) ~= "table" then return end
    local cache = AM.db.itemCache
    local prev = cache[itemID]
    local name, _, quality, ilvl, reqLevel, _, _, _, equipLoc, icon, sellPrice, classID, subClassID = Core.GetItemInfo(itemID)
    if name then
        if type(prev) ~= "table" then prev = {}; cache[itemID] = prev end
        prev.n = name
        prev.q = quality or prev.q or 1
        if ilvl and ilvl > 0 then prev.il = ilvl end
        if reqLevel and reqLevel > 0 then prev.rl = reqLevel end
        prev.ic = icon or prev.ic or Core.GetItemIcon(itemID)
        if equipLoc and equipLoc ~= "" then prev.el = equipLoc end
        if classID ~= nil then prev.cl = classID end
        if subClassID ~= nil then prev.sc = subClassID end
        if sellPrice ~= nil then prev.sp = sellPrice end
        prev.t = time()
    elseif type(fallbackName) == "string" and fallbackName ~= "" then
        if type(prev) ~= "table" then prev = {}; cache[itemID] = prev end
        if not prev.n then prev.n = fallbackName end
        if not prev.ic then prev.ic = Core.GetItemIcon(itemID) end
        if not prev.t then prev.t = time() end
        if not itemLoadRequested[itemID] and C_Item and C_Item.RequestLoadItemDataByID then
            itemLoadRequested[itemID] = true
            pcall(C_Item.RequestLoadItemDataByID, itemID)
        end
    end
end

-- Returns name, quality, sellPrice, icon using live WoW cache with persistent itemCache fallback + auto self-heal
function Core.GetCachedItemBasic(itemID)
    itemID = tonumber(itemID)
    if not itemID or itemID <= 0 then return nil, 1, 0, 134400 end
    local name, _, quality, ilvl, reqLevel, _, _, _, equipLoc, icon, sellPrice, classID, subClassID = Core.GetItemInfo(itemID)
    local cache = AM.db and AM.db.itemCache
    if name then
        if type(cache) == "table" then
            local prev = cache[itemID]
            if type(prev) ~= "table" then prev = {}; cache[itemID] = prev end
            prev.n = name
            prev.q = quality or prev.q or 1
            if ilvl and ilvl > 0 then prev.il = ilvl end
            if reqLevel and reqLevel > 0 then prev.rl = reqLevel end
            prev.ic = icon or prev.ic or Core.GetItemIcon(itemID)
            if equipLoc and equipLoc ~= "" then prev.el = equipLoc end
            if classID ~= nil then prev.cl = classID end
            if subClassID ~= nil then prev.sc = subClassID end
            if sellPrice ~= nil then prev.sp = sellPrice end
            prev.t = time()
        end
        return name, quality or 1, sellPrice or 0, icon or Core.GetItemIcon(itemID)
    end
    local c = (type(cache) == "table") and cache[itemID] or nil
    if (not c or not c.n or c.sp == nil) and not itemLoadRequested[itemID] and C_Item and C_Item.RequestLoadItemDataByID then
        itemLoadRequested[itemID] = true
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
    if type(c) == "table" then
        return c.n, c.q or 1, c.sp or 0, c.ic or Core.GetItemIcon(itemID)
    end
    return nil, 1, 0, Core.GetItemIcon(itemID)
end

function Core.GetBagItemCount(itemID)
    itemID = tonumber(itemID)
    if not itemID or itemID <= 0 then return 0 end
    if C_Item and C_Item.GetItemCount then
        local ok, n = pcall(C_Item.GetItemCount, itemID, false, false, false)
        if ok and type(n) == "number" then return n end
    elseif GetItemCount then
        local ok, n = pcall(GetItemCount, itemID, false)
        if ok and type(n) == "number" then return n end
    end
    return 0
end

-- Exact bank container IDs for WoW 12.x / Forever 1.60.1 (explicitly excludes 0..ReagentBag so Bag 5 is NEVER double-counted!)
function Core.GetBankBagIDs()
    local maxPlayerBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)
    local out = {}
    local seen = {}
    local function add(id)
        if type(id) == "number" and not seen[id] then
            if id < 0 or id > maxPlayerBag then
                seen[id] = true
                table.insert(out, id)
            end
        end
    end

    if Enum and Enum.BagIndex then
        if Enum.BagIndex.Bank then add(Enum.BagIndex.Bank) else add(-1) end
        for i = 1, 7 do
            if Enum.BagIndex["BankBag_" .. i] then add(Enum.BagIndex["BankBag_" .. i]) end
            if Enum.BagIndex["CharacterBankTab_" .. i] then add(Enum.BagIndex["CharacterBankTab_" .. i]) end
        end
    else
        add(-1)
    end
    -- Fallback numeric bank bag range starting strictly AFTER maxPlayerBag (e.g. 6..12)
    if #out <= 1 then
        local numBank = math.max(6, NUM_BANKBAGSLOTS or 6)
        for b = maxPlayerBag + 1, maxPlayerBag + numBank do
            add(b)
        end
    end
    return out
end

-- Level-scaled Town-Run Essentials catalog (Classic / WoW: Forever 1.60.1)
local ESSENTIALS_WATER = {
    { minLvl = 45, id = 8766, name = "Morning Glory Dew",       stack = 20, vendorUnit = 800 },
    { minLvl = 35, id = 1645, name = "Moonberry Juice",         stack = 20, vendorUnit = 400 },
    { minLvl = 25, id = 1708, name = "Sweet Nectar",            stack = 20, vendorUnit = 200 },
    { minLvl = 15, id = 1205, name = "Melon Juice",             stack = 20, vendorUnit = 100 },
    { minLvl = 5,  id = 1179, name = "Ice Cold Milk",           stack = 20, vendorUnit = 25  },
    { minLvl = 1,  id = 159,  name = "Refreshing Spring Water", stack = 20, vendorUnit = 5   },
}

local ESSENTIALS_BANDAGE = {
    { minLvl = 55, id = 14530, name = "Heavy Runecloth Bandage", stack = 20 },
    { minLvl = 50, id = 8545,  name = "Heavy Mageweave Bandage", stack = 20 },
    { minLvl = 42, id = 8544,  name = "Mageweave Bandage",       stack = 20 },
    { minLvl = 32, id = 6451,  name = "Heavy Silk Bandage",      stack = 20 },
    { minLvl = 22, id = 6450,  name = "Silk Bandage",            stack = 20 },
    { minLvl = 12, id = 3531,  name = "Heavy Wool Bandage",      stack = 20 },
    { minLvl = 1,  id = 2581,  name = "Heavy Linen Bandage",     stack = 20 },
}

local ESSENTIALS_HEAL_POT = {
    { minLvl = 45, id = 13446, name = "Major Healing Potion",    stack = 5 },
    { minLvl = 35, id = 3928,  name = "Superior Healing Potion", stack = 5 },
    { minLvl = 21, id = 1710,  name = "Greater Healing Potion",  stack = 5 },
    { minLvl = 12, id = 929,   name = "Healing Potion",          stack = 5 },
    { minLvl = 3,  id = 858,   name = "Lesser Healing Potion",   stack = 5 },
    { minLvl = 1,  id = 118,   name = "Minor Healing Potion",    stack = 5 },
}

local ESSENTIALS_MANA_POT = {
    { minLvl = 49, id = 13444, name = "Major Mana Potion",       stack = 5 },
    { minLvl = 41, id = 13443, name = "Superior Mana Potion",    stack = 5 },
    { minLvl = 31, id = 6149,  name = "Greater Mana Potion",     stack = 5 },
    { minLvl = 22, id = 3827,  name = "Mana Potion",             stack = 5 },
    { minLvl = 14, id = 3385,  name = "Lesser Mana Potion",      stack = 5 },
    { minLvl = 5,  id = 2455,  name = "Minor Mana Potion",       stack = 5 },
}

local function pickTier(tbl, lvl)
    for _, row in ipairs(tbl) do
        if lvl >= row.minLvl then return row end
    end
    return tbl[#tbl]
end

function Core.GetEssentialsForCharacter(level, classFile)
    level = tonumber(level) or (UnitLevel and UnitLevel("player")) or 1
    if not classFile and UnitClass then
        local _, cf = UnitClass("player")
        classFile = cf
    end
    local usesMana = (classFile ~= "WARRIOR" and classFile ~= "ROGUE")
    local raw = {}
    if usesMana then
        table.insert(raw, { cat = "WATER",   item = pickTier(ESSENTIALS_WATER, level) })
    end
    table.insert(raw, { cat = "BANDAGE", item = pickTier(ESSENTIALS_BANDAGE, level) })
    table.insert(raw, { cat = "HEAL",    item = pickTier(ESSENTIALS_HEAL_POT, level) })
    if usesMana and level >= 5 then
        table.insert(raw, { cat = "MANA", item = pickTier(ESSENTIALS_MANA_POT, level) })
    end

    local out = {}
    for _, r in ipairs(raw) do
        local it = r.item
        local liveName, _, _, _, _, _, _, maxStack, _, liveIcon = Core.GetItemInfo(it.id)
        local stackSize = (type(maxStack) == "number" and maxStack > 0) and maxStack or it.stack
        local ahMin = Core.GetBestKnownPrice(it.id)
        local stackPrice = (ahMin and ahMin > 0) and (ahMin * stackSize) or nil
        local vendorStack = (it.vendorUnit and it.vendorUnit > 0) and (it.vendorUnit * stackSize) or nil
        local vendorTrap = (ahMin and it.vendorUnit and ahMin > it.vendorUnit) and true or false
        table.insert(out, {
            cat = r.cat,
            id = it.id,
            name = liveName or it.name,
            icon = liveIcon or Core.GetItemIcon(it.id),
            stack = stackSize,
            inBags = Core.GetBagItemCount(it.id),
            ahUnit = ahMin,
            stackPrice = stackPrice,
            vendorUnit = it.vendorUnit,
            vendorStack = vendorStack,
            vendorTrap = vendorTrap,
            minLvl = it.minLvl,
        })
    end
    return out
end

function Core.GetMarketKey()
    local region = (GetCurrentRegionName and GetCurrentRegionName()) or "LOCAL"
    local realm = (GetRealmName and GetRealmName()) or "Realm"
    local faction = (UnitFactionGroup and UnitFactionGroup("player")) or "Neutral"
    return string.format("%s-%s-%s", tostring(region), tostring(realm), tostring(faction))
end

function Core.InitDB()
    local isBrandNew = (type(AzerothMeteorologyDB) ~= "table") or (next(AzerothMeteorologyDB) == nil)
    if type(AzerothMeteorologyDB) ~= "table" then
        AzerothMeteorologyDB = {}
    end
    local db = AzerothMeteorologyDB
    db.schemaVersion = 1
    if type(db.settings) ~= "table" then
        db.settings = {}
    end
    local s = db.settings
    if s.autoScanOnAH == nil then s.autoScanOnAH = true end
    if s.horizonDays == nil then s.horizonDays = 7 end
    if s.minSamples == nil then s.minSamples = 5 end
    if s.sellDuration == nil then s.sellDuration = 2 end -- 1=12h, 2=24h, 3=48h
    if s.skipBait == nil then s.skipBait = true end
    if s.showTooltips == nil then s.showTooltips = true end
    if s.showBagValues == nil then s.showBagValues = true end
    if s.minFloorPct == nil then s.minFloorPct = 60 end
    if type(s.ignoredSell) ~= "table" then s.ignoredSell = {} end
    if type(s.bankAlt) ~= "string" then s.bankAlt = "" end
    if s.keepOwnProfMats == nil then s.keepOwnProfMats = true end
    if type(s.nodeMapMode) ~= "string" then s.nodeMapMode = "ALL" end
    if s.flipperPool ~= "GATHER" and s.flipperPool ~= "MATS" and s.flipperPool ~= "ALL" then
        s.flipperPool = "MATS"
    end
    if s.showMinimap == nil then s.showMinimap = true end
    if type(s.minimapAngle) ~= "number" then s.minimapAngle = 115 end
    -- Breaker Panel module switches: existing features default ON; opt-in features default OFF.
    -- Pre-existing toggles are
    -- reused directly: showMinimap, showTooltips, showBagValues, keepOwnProfMats, autoScanOnAH, db.showFarmHeat.
    if s.showAHDock == nil then s.showAHDock = true end
    if s.showBagPill == nil then s.showBagPill = true end
    if s.showDropHelper == nil then s.showDropHelper = true end
    if s.showMerchantFloor == nil then s.showMerchantFloor = true end
    if s.showBankButtons == nil then s.showBankButtons = true end
    if s.showMailBar == nil then s.showMailBar = true end
    if s.showCraftProfit == nil then s.showCraftProfit = true end
    if s.showNodeMap == nil then s.showNodeMap = true end
    if s.dealAlertChat == nil then s.dealAlertChat = true end
    if s.trackLoot == nil then s.trackLoot = true end
    if s.sharedWatchlist == nil then s.sharedWatchlist = true end
    if s.shiftOnlyTooltips == nil then s.shiftOnlyTooltips = false end
    if s.loginBanner == nil then s.loginBanner = false end
    if s.chartPointDelete == nil then s.chartPointDelete = false end
    if type(s.hiddenTabs) ~= "table" then s.hiddenTabs = {} end
    if s.presetWelcomeSeen == nil then s.presetWelcomeSeen = (not isBrandNew) end
    if type(s.window) ~= "table" then
        s.window = { point = "CENTER", x = 0, y = 0, w = 860, h = 540 }
    end

    if type(db.regions) ~= "table" then
        db.regions = {}
    end
    if type(db.itemCache) ~= "table" then
        db.itemCache = {}
    end
    if type(db.deLog) ~= "table" then
        db.deLog = {}
    end
    if type(db.nonDE) ~= "table" then
        db.nonDE = {}
    end
    if db.showFarmHeat == nil then
        db.showFarmHeat = true
    end
    local rk = Core.GetMarketKey()
    if type(db.regions[rk]) ~= "table" then
        db.regions[rk] = {
            watchlist = {},
            history = {},
            realmLatest = {},
            macroPulses = {},
        }
    end
    local r = db.regions[rk]
    if type(r.watchlist) ~= "table" then r.watchlist = {} end
    if type(r.charWatchlists) ~= "table" then r.charWatchlists = {} end
    if type(r.history) ~= "table" then r.history = {} end
    if type(r.realmLatest) ~= "table" then r.realmLatest = {} end
    if type(r.realmStats) ~= "table" then r.realmStats = {} end
    if type(r.macroPulses) ~= "table" then r.macroPulses = {} end
    if type(r.lastFullScan) ~= "number" then r.lastFullScan = 0 end
    if type(r.ledger) ~= "table" then r.ledger = { txs = {}, seenMail = {} } end
    if type(r.ledger.txs) ~= "table" then r.ledger.txs = {} end
    if type(r.ledger.seenMail) ~= "table" then r.ledger.seenMail = {} end
    if type(r.ledger.expired) ~= "table" then r.ledger.expired = {} end
    if type(r.assets) ~= "table" then r.assets = {} end
    if type(r.ownedOrders) ~= "table" then r.ownedOrders = {} end
    if type(r.mobLoot) ~= "table" then r.mobLoot = {} end
    if type(r.nodeLoot) ~= "table" then r.nodeLoot = {} end
    if type(r.nodePins) ~= "table" then r.nodePins = {} end
    if type(r.farmSessions) ~= "table" then r.farmSessions = {} end
    if type(r.purchaseBasis) ~= "table" then r.purchaseBasis = {} end
    if type(r.wallets) ~= "table" then r.wallets = {} end
    if type(r.wealthHistory) ~= "table" then r.wealthHistory = {} end
    if type(r.characters) ~= "table" then r.characters = {} end
    if type(r.deLedger) ~= "table" then r.deLedger = {} end
    if type(r.knownCrafts) ~= "table" then r.knownCrafts = {} end

    AM.db = db
    AM.region = r
    AM.settings = s
end

-- Money formatting (copper -> EVE-crisp gold readout)
function Core.FormatGold(copper, compact)
    if type(copper) ~= "number" or copper ~= copper then
        return "--"
    end
    local neg = copper < 0
    copper = math.abs(math.floor(copper + 0.5))
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local prefix = neg and "-" or ""

    if compact then
        if g >= 1000000 then
            return string.format("%s%.2fMg", prefix, g / 1000000)
        elseif g >= 1000 then
            return string.format("%s%.1fkg", prefix, g / 1000)
        elseif g >= 10 then
            return string.format("%s%dg", prefix, g)
        elseif g >= 1 then
            return string.format("%s%.2fg", prefix, copper / 10000)
        elseif s >= 1 then
            return string.format("%s%.1fs", prefix, copper / 100)
        else
            return string.format("%s%dc", prefix, copper)
        end
    end

    if g >= 1000 then
        local gs = tostring(g)
        local formatted = gs:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
        return string.format("%s%sg", prefix, formatted)
    elseif g > 0 then
        if s > 0 then
            return string.format("%s%dg %02ds", prefix, g, s)
        end
        return string.format("%s%dg", prefix, g)
    elseif s > 0 then
        local c = copper % 100
        if c > 0 then
            return string.format("%s%ds %02dc", prefix, s, c)
        end
        return string.format("%s%ds", prefix, s)
    else
        return string.format("%s%dc", prefix, copper)
    end
end

-- Metallic color-coded gold/silver/copper readout for instant tooltip scanning
function Core.FormatGoldColored(copper, compact)
    if type(copper) ~= "number" or copper ~= copper then return "--" end
    local neg = copper < 0
    copper = math.abs(math.floor(copper + 0.5))
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local prefix = neg and "-" or ""
    local G, S, C = "|cffffd700", "|cffc7c7cf", "|cffeda55f"

    if compact then
        if g >= 1000 then
            return string.format("%s%s%.1fkg|r", prefix, G, g / 1000)
        elseif g > 0 then
            if s > 0 then return string.format("%s%s%dg|r %s%02ds|r", prefix, G, g, S, s) end
            return string.format("%s%s%dg|r", prefix, G, g)
        elseif s > 0 then
            if c > 0 then return string.format("%s%s%ds|r %s%02dc|r", prefix, S, s, C, c) end
            return string.format("%s%s%ds|r", prefix, S, s)
        else
            return string.format("%s%s%dc|r", prefix, C, c)
        end
    end

    if g >= 1000 then
        local gs = tostring(g):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
        return string.format("%s%s%sg|r", prefix, G, gs)
    elseif g > 0 then
        if s > 0 then return string.format("%s%s%dg|r %s%02ds|r", prefix, G, g, S, s) end
        return string.format("%s%s%dg|r", prefix, G, g)
    elseif s > 0 then
        if c > 0 then return string.format("%s%s%ds|r %s%02dc|r", prefix, S, s, C, c) end
        return string.format("%s%s%ds|r", prefix, S, s)
    else
        return string.format("%s%s%dc|r", prefix, C, c)
    end
end

function Core.FormatQty(q)
    if type(q) ~= "number" then return "--" end
    if q >= 1000000 then
        return string.format("%.2fM", q / 1000000)
    elseif q >= 1000 then
        return string.format("%.1fk", q / 1000)
    end
    return tostring(math.floor(q + 0.5))
end

function Core.FormatTimeShort(ts)
    if not ts then return "--" end
    return date("%m/%d %H:%M", ts)
end

function Core.FormatDateAxis(ts)
    if not ts then return "" end
    return date("%m/%d", ts)
end

-- Local calendar midnight bucket (avoids UTC-midnight splitting evening US sessions & off-by-one dates)
function Core.GetLocalDayBucket(ts)
    ts = tonumber(ts) or time()
    if ts <= 0 then return 0 end
    local ok, d = pcall(date, "*t", ts)
    if ok and type(d) == "table" and d.year and d.month and d.day then
        local okT, midnight = pcall(time, { year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 })
        if okT and type(midnight) == "number" and midnight > 0 then
            return midnight
        end
    end
    return math.floor(ts / 86400) * 86400
end

-- Watchlist management
function Core.ParseItemID(input)
    if type(input) == "number" then
        return math.floor(input)
    end
    if type(input) ~= "string" then return nil end
    local trimmed = input:match("^%s*(.-)%s*$")
    local direct = tonumber(trimmed)
    if direct and direct > 0 then
        return math.floor(direct)
    end
    -- Item link: |Hitem:210796:...|h[Name]|h
    local fromLink = trimmed:match("item:(%d+)")
    if fromLink then
        return tonumber(fromLink)
    end
    return nil
end

-- Backfill watchlist chart history from past FULL AH scans stored in realmStats (+ macroPulses timestamps)
function Core.GetRealmSampleTime(st, cached, pulses, i, n)
    if type(st.ts) == "table" and type(st.ts[i]) == "number" and st.ts[i] > 0 then
        return st.ts[i]
    end
    if #pulses >= n then
        local pulse = pulses[#pulses - n + i]
        if pulse and pulse.t and pulse.t > 0 then return pulse.t end
    end
    local fallbackEnd = (st.lastSampleT and st.lastSampleT > 0 and st.lastSampleT)
        or (cached and cached.t) or time()
    return fallbackEnd - ((n - i) * 900)
end

function Core.IsExcludedHistoryPoint(itemID, timestamp, price)
    local excluded = AM.region and AM.region.excludedHistory and AM.region.excludedHistory[itemID]
    if type(excluded) ~= "table" then return false end
    for i = 1, #excluded do
        local sample = excluded[i]
        if sample.t == timestamp and sample.min == price then return true end
    end
    return false
end

function Core.RemoveHistoryPoint(region, itemID, sample, timestamp, price)
    if region ~= AM.region or type(itemID) ~= "number" or itemID <= 0
        or type(sample) ~= "table" or sample.t ~= timestamp or sample.min ~= price then
        return false
    end
    local hist = region and region.history and region.history[itemID]
    if type(hist) ~= "table" then return false end
    for i = 1, #hist do
        if hist[i] == sample then
            if type(region.excludedHistory) ~= "table" then region.excludedHistory = {} end
            if type(region.excludedHistory[itemID]) ~= "table" then region.excludedHistory[itemID] = {} end
            table.insert(region.excludedHistory[itemID], sample)
            table.remove(hist, i)
            AM.Notify("HISTORY_UPDATED", itemID)
            return true
        end
    end
    return false
end

function Core.RestoreExcludedHistory(region)
    if not region or region ~= AM.region then return nil end
    local excluded = region.excludedHistory
    if type(excluded) ~= "table" then return 0, 0, 0 end
    if type(region.history) ~= "table" then return nil end
    local restored, duplicates, skipped = 0, 0, 0
    for itemID, samples in pairs(excluded) do
        local hist = region.history[itemID]
        local validHistory = type(itemID) == "number" and itemID > 0 and (hist == nil or type(hist) == "table")
        if validHistory and hist then
            for i = 1, #hist do
                if type(hist[i]) ~= "table" or type(hist[i].t) ~= "number" or hist[i].t ~= hist[i].t then
                    validHistory = false
                    break
                end
            end
        end
        local validList = type(samples) == "table"
        if validList then
            for key in pairs(samples) do
                if type(key) ~= "number" or key < 1 or key > #samples or key ~= math.floor(key) then
                    validList = false
                    break
                end
            end
        end
        if not validList or not validHistory then
            skipped = skipped + 1
        else
            local remaining = {}
            local itemRestored = 0
            for i = 1, #samples do
                local sample = samples[i]
                if type(sample) ~= "table" or type(sample.t) ~= "number" or sample.t ~= sample.t
                    or type(sample.min) ~= "number" or sample.min ~= sample.min or sample.min <= 0 then
                    table.insert(remaining, sample)
                    skipped = skipped + 1
                else
                    if not hist then hist = {}; region.history[itemID] = hist end
                    local exists = false
                    for j = 1, #hist do
                        local current = hist[j]
                        if current and current.t == sample.t and current.min == sample.min then
                            exists = true
                            break
                        end
                    end
                    if exists then
                        local archive = region.restoredHistoryDuplicates
                        if archive == nil then archive = {}; region.restoredHistoryDuplicates = archive end
                        if type(archive) ~= "table" or (archive[itemID] ~= nil and type(archive[itemID]) ~= "table") then
                            table.insert(remaining, sample)
                            skipped = skipped + 1
                        else
                            if not archive[itemID] then archive[itemID] = {} end
                            table.insert(archive[itemID], sample)
                            duplicates = duplicates + 1
                        end
                    else
                        table.insert(hist, sample)
                        restored = restored + 1
                        itemRestored = itemRestored + 1
                    end
                end
            end
            if itemRestored > 0 then
                table.sort(hist, function(a, b) return (a.t or 0) < (b.t or 0) end)
            end
            excluded[itemID] = #remaining > 0 and remaining or nil
        end
    end
    if restored + duplicates > 0 then AM.Notify("HISTORY_UPDATED") end
    return restored, duplicates, skipped
end

function Core.SeedHistoryFromRealmStats(itemID)
    if not AM.region or not itemID then return 0 end
    local hist = AM.region.history[itemID]
    if type(hist) ~= "table" then
        hist = {}
        AM.region.history[itemID] = hist
    end

    local st = AM.region.realmStats and AM.region.realmStats[itemID]
    local cached = AM.region.realmLatest and AM.region.realmLatest[itemID]
    local added = 0

    if st and type(st.p) == "table" and #st.p > 0 then
        local prices = st.p
        local nP = #prices
        local qArr = (type(st.q) == "table") and st.q or nil
        local pulses = (type(AM.region.macroPulses) == "table") and AM.region.macroPulses or {}
        local defaultQty = (cached and cached.qty) or 1
        local defaultListings = (cached and cached.listings) or 1

        for i = 1, nP do
            local p = prices[i]
            if type(p) == "number" and p > 0 then
                local t = Core.GetRealmSampleTime(st, cached, pulses, i, nP)

                -- Skip if history already has a point within 10 minutes of this timestamp
                local dup = Core.IsExcludedHistoryPoint(itemID, t, p)
                for j = 1, #hist do
                    if hist[j] and hist[j].t and math.abs(hist[j].t - t) < 600 then
                        dup = true
                        break
                    end
                end
                if not dup then
                    local q = (qArr and type(qArr[i]) == "number" and qArr[i] > 0) and qArr[i] or defaultQty
                    table.insert(hist, {
                        t = t,
                        min = p,
                        p25 = p,
                        med = p,
                        p75 = p,
                        qty = q,
                        top5Qty = q,
                        listings = defaultListings,
                    })
                    added = added + 1
                end
            end
        end
    elseif cached and cached.min and cached.min > 0 and #hist == 0
        and not Core.IsExcludedHistoryPoint(itemID, cached.t, cached.min) then
        table.insert(hist, {
            t = cached.t or time(),
            min = cached.min,
            p25 = cached.min,
            med = cached.min,
            p75 = cached.min,
            qty = cached.qty or 1,
            top5Qty = cached.qty or 1,
            listings = cached.listings or 1,
        })
        added = 1
    end

    if added > 0 then
        table.sort(hist, function(a, b) return (a.t or 0) < (b.t or 0) end)
        while #hist > AM.MAX_HISTORY do
            table.remove(hist, 1)
        end
    end
    return added
end

function Core.GetWatchlistCharKey()
    local n = (UnitName and UnitName("player")) or "Unknown"
    local r = (GetRealmName and GetRealmName()) or "Realm"
    return n .. "-" .. r
end

-- Returns shared AM.region.watchlist when Shared Alt Watchlist is ON, or this character's own
-- decoupled watchlist when OFF (first-time decoupled alts seed a non-destructive copy of shared).
function Core.GetWatchlist()
    if not AM.region then return {} end
    if type(AM.region.watchlist) ~= "table" then AM.region.watchlist = {} end
    if AM.settings and AM.settings.sharedWatchlist == false then
        if type(AM.region.charWatchlists) ~= "table" then AM.region.charWatchlists = {} end
        local ck = Core.GetWatchlistCharKey()
        local cwl = AM.region.charWatchlists[ck]
        if type(cwl) ~= "table" then
            cwl = {}
            for id, entry in pairs(AM.region.watchlist) do
                if type(entry) == "table" then
                    local copy = {}
                    for k, v in pairs(entry) do copy[k] = v end
                    cwl[id] = copy
                end
            end
            AM.region.charWatchlists[ck] = cwl
        end
        return cwl
    end
    return AM.region.watchlist
end

function Core.ResetPositions()
    if not AM.settings then return end
    AM.settings.window = { point = "CENTER", x = 0, y = 0, w = 880, h = 550, sizeMode = "STD" }
    AM.settings.minimapAngle = 115
    AM.settings.dropBtnPos = nil
    AM.settings.ahDockPos = nil
    AM.settings.dockPos = nil
    AM.settings.hudPos = nil
    AM.Notify("POSITIONS_RESET")
    print("|cff38bdf8[Azeroth Meteorology]|r Window, Minimap icon, AH dock, Compact Ticker HUD & Drop button positions reset.")
end

function Core.AddWatchItem(itemID)
    itemID = Core.ParseItemID(itemID)
    if not itemID or itemID <= 0 then
        return false, "Invalid item ID or link."
    end
    local wl = Core.GetWatchlist()
    if wl[itemID] then
        Core.RefreshItemMeta(itemID)
        Core.SeedHistoryFromRealmStats(itemID)
        return true, "Already tracking " .. (wl[itemID].name or ("Item " .. itemID))
    end

    local name, _, quality, _, _, _, subType, _, _, icon, _, classID = Core.GetItemInfo(itemID)
    if not name then
        local cn, cq, _, cic = Core.GetCachedItemBasic(itemID)
        name = cn
        quality = quality or cq
        icon = icon or cic
    end
    wl[itemID] = {
        id = itemID,
        name = name or ("Item #" .. itemID),
        icon = icon or Core.GetItemIcon(itemID),
        quality = quality or 1,
        group = subType or "Commodity",
        classID = classID,
        addedAt = time(),
    }
    if not AM.region.history[itemID] then
        AM.region.history[itemID] = {}
    end
    -- Seed full historical trajectory from past FULL AH scans (realmStats + macroPulses)
    Core.SeedHistoryFromRealmStats(itemID)
    AM.Notify("WATCHLIST_CHANGED", itemID)
    return true, "Now tracking " .. wl[itemID].name
end

function Core.RemoveWatchItem(itemID)
    itemID = tonumber(itemID)
    local wl = Core.GetWatchlist()
    if not itemID or not wl[itemID] then return false end
    wl[itemID] = nil
    AM.Notify("WATCHLIST_CHANGED", itemID)
    return true
end

-- Parse human-friendly gold/silver/copper input ("8g", "2.5g", "1g 20s", "1s 20c", "45s", "clear") -> copper or 0
function Core.ParseGoldInput(text)
    if type(text) == "number" then
        return math.max(0, math.floor(text + 0.5))
    end
    if type(text) ~= "string" then return nil end
    local s = text:lower():match("^%s*(.-)%s*$")
    if s == "" or s == "0" or s == "clear" or s == "off" or s == "none" then
        return 0
    end
    local g = tonumber(s:match("(%d+%.?%d*)%s*g"))
    local sv = tonumber(s:match("(%d+%.?%d*)%s*s"))
    local c = tonumber(s:match("(%d+%.?%d*)%s*c"))
    if g or sv or c then
        local total = math.floor(((g or 0) * 10000) + ((sv or 0) * 100) + (c or 0) + 0.5)
        return total > 0 and total or 0
    end
    -- Bare number interpreted as gold (e.g. "2.5" -> 2g 50s)
    local bare = tonumber(s)
    if bare and bare >= 0 then
        return math.floor(bare * 10000 + 0.5)
    end
    return nil
end

-- Parse deal alert input: fixed gold ("8g", "2s 50c"), % below typical ("-10%", "15%"), or "clear"
function Core.ParseDealTarget(text)
    if type(text) == "number" then
        if text <= 0 then return "CLEAR", 0 end
        return "GOLD", math.floor(text + 0.5)
    end
    if type(text) ~= "string" then return nil, nil end
    local s = text:lower():match("^%s*(.-)%s*$")
    if s == "" or s == "0" or s == "clear" or s == "off" or s == "none" then
        return "CLEAR", 0
    end
    local pct = tonumber(s:match("^%-?(%d+%.?%d*)%s*%%$"))
    if pct then
        pct = math.max(1, math.min(95, pct))
        return "PCT", -pct
    end
    local copper = Core.ParseGoldInput(s)
    if copper ~= nil then
        if copper <= 0 then return "CLEAR", 0 end
        return "GOLD", copper
    end
    return nil, nil
end

function Core.GetEffectiveWatchTarget(entry, median)
    if type(entry) ~= "table" then return nil, nil, false end
    if type(entry.targetPct) == "number" and entry.targetPct < 0 then
        local lbl = string.format("%.0f%%", entry.targetPct)
        local eff = (type(median) == "number" and median > 0)
            and math.max(1, math.floor(median * (1 + entry.targetPct / 100) + 0.5))
            or nil
        return eff, lbl, true
    elseif type(entry.targetBuy) == "number" and entry.targetBuy > 0 then
        return entry.targetBuy, Core.FormatGold(entry.targetBuy, true), false
    end
    return nil, nil, false
end

function Core.SetWatchTarget(itemID, value, kind)
    itemID = Core.ParseItemID(itemID)
    if not itemID or not AM.region then
        return false, "Invalid item."
    end
    local wl = Core.GetWatchlist()
    if not wl[itemID] then
        Core.AddWatchItem(itemID)
    end
    local entry = wl[itemID]
    if not entry then return false, "Could not watch item." end
    if kind == "PCT" and type(value) == "number" and value ~= 0 then
        local p = -math.max(1, math.min(95, math.abs(value)))
        entry.targetPct = p
        entry.targetBuy = nil
        AM.Notify("WATCHLIST_CHANGED", itemID)
        return true, string.format("Deal alert set: %s <= %.0f%% below typical", entry.name or ("Item #" .. itemID), math.abs(p))
    end
    if kind == "CLEAR" or (not value) or value <= 0 then
        entry.targetBuy = nil
        entry.targetPct = nil
        AM.Notify("WATCHLIST_CHANGED", itemID)
        return true, "Cleared target deal alert for " .. (entry.name or ("Item #" .. itemID))
    end
    entry.targetBuy = math.floor(value + 0.5)
    entry.targetPct = nil
    AM.Notify("WATCHLIST_CHANGED", itemID)
    return true, string.format("Deal alert set: %s <= %s", entry.name or ("Item #" .. itemID), Core.FormatGold(entry.targetBuy))
end

function Core.RefreshItemMeta(itemID)
    local wl = Core.GetWatchlist()
    local entry = wl and wl[itemID]
    if not entry then return end
    local name, _, quality, _, _, _, subType, _, _, icon, _, classID = Core.GetItemInfo(itemID)
    if name then
        entry.name = name
        entry.quality = quality or entry.quality
        entry.icon = icon or entry.icon
        entry.group = subType or entry.group
        entry.classID = classID or entry.classID
    end
end

function Core.GetSortedWatchlist()
    local list = {}
    if not AM.region then return list end
    for itemID, entry in pairs(Core.GetWatchlist()) do
        Core.RefreshItemMeta(itemID)
        table.insert(list, entry)
    end
    table.sort(list, function(a, b)
        local an = (a.name or ""):lower()
        local bn = (b.name or ""):lower()
        if an ~= bn then return an < bn end
        return (a.id or 0) < (b.id or 0)
    end)
    return list
end

-- Scan player's bags for stackable trade goods / consumables (gathering items!)
function Core.GetBagCommodities()
    local found = {}
    local list = {}
    local numBags = NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4
    -- Include reagent bag (slot 5 in Retail)
    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or numBags)

    for bag = 0, maxBag do
        local slots = C_Container and C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID and not found[itemID] then
                local name, _, quality, _, _, _, subType, stackCount, _, icon, _, classID = Core.GetItemInfo(itemID)
                -- Filter to stackable trade goods, consumables, or gems/reagents
                local isTrade = (classID == (Enum.ItemClass and Enum.ItemClass.Tradegoods or 7))
                local isConsumable = (classID == (Enum.ItemClass and Enum.ItemClass.Consumable or 0))
                local isGem = (classID == (Enum.ItemClass and Enum.ItemClass.Gem or 3))
                if (isTrade or isConsumable or isGem) and (stackCount or 1) > 1 then
                    found[itemID] = true
                    table.insert(list, {
                        id = itemID,
                        name = name or ("Item #" .. itemID),
                        icon = icon or Core.GetItemIcon(itemID),
                        quality = quality or 1,
                        group = subType or "Trade",
                        tracked = Core.GetWatchlist()[itemID] ~= nil,
                    })
                end
            end
        end
    end
    table.sort(list, function(a, b)
        return (a.name or ""):lower() < (b.name or ""):lower()
    end)
    return list
end

-- Record a commodity snapshot with 15-minute coalescing and rolling cap
function Core.RecordSnapshot(itemID, snap, silent)
    if not AM.region then return end
    local hist = AM.region.history[itemID]
    if not hist then
        hist = {}
        AM.region.history[itemID] = hist
    end
    local now = snap.t or time()
    snap.t = now

    local last = hist[#hist]
    if last and now >= (last.t or 0) and (now - (last.t or 0)) < AM.COALESCE_WINDOW then
        -- Coalesce rapid re-scans into latest point without losing order-book depth
        local lastHasDepth = last.hasDepth or (last.p25 and last.min and last.p25 > last.min) or (last.top5Qty and last.qty and last.top5Qty < last.qty)
        local snapHasDepth = snap.hasDepth or (snap.p25 and snap.min and snap.p25 > snap.min) or (snap.top5Qty and snap.qty and snap.top5Qty < snap.qty)
        if lastHasDepth and not snapHasDepth and snap.min == last.min then
            snap.p25 = last.p25
            snap.med = last.med
            snap.p75 = last.p75
            snap.top5Qty = last.top5Qty
            snap.hasDepth = true
        end
        hist[#hist] = snap
    else
        table.insert(hist, snap)
        while #hist > AM.MAX_HISTORY do
            table.remove(hist, 1)
        end
    end
    if not silent then
        AM.Notify("HISTORY_UPDATED", itemID)
    end
end

-- =========================================================================
-- STORAGE COMPACTION & MULTI-RESOLUTION HISTORY ROLLUP (3.0 Hygiene Engine)
-- Keeps full 15-min history for 30 days, rolls older watched points into
-- 1 daily median point, and evicts stale/orphaned non-watched cache entries.
-- =========================================================================
function Core.CompactStorage(opts)
    if not AM.db or not AM.region then return nil end
    opts = opts or {}
    local now = opts.now or time()
    local detailCutoff = now - ((opts.detailDays or 30) * 86400)
    local staleCutoff  = now - ((opts.staleDays or 45) * 86400)
    local cacheCutoff  = now - ((opts.cacheDays or 60) * 86400)

    local report = {
        historyRolled = 0,
        orphanHistRemoved = 0,
        realmEvicted = 0,
        cachePruned = 0,
    }

    -- Build protected ID set (all watchlists + owned bags/bank/AH + open purchaseBasis)
    local protected = {}
    local function markTableKeys(tbl)
        if type(tbl) ~= "table" then return end
        for k in pairs(tbl) do
            if type(k) == "number" then protected[k] = true end
        end
    end
    markTableKeys(AM.region.watchlist)
    if type(AM.region.charWatchlists) == "table" then
        for _, cwl in pairs(AM.region.charWatchlists) do markTableKeys(cwl) end
    end
    if type(AM.region.assets) == "table" then
        for _, data in pairs(AM.region.assets) do
            if type(data) == "table" then
                markTableKeys(data.bags)
                markTableKeys(data.bank)
                markTableKeys(data.mail)
            end
        end
    end
    if type(AM.region.ownedOrders) == "table" then
        for _, list in pairs(AM.region.ownedOrders) do
            if type(list) == "table" then
                for _, o in ipairs(list) do
                    if type(o) == "table" and type(o.itemID) == "number" then protected[o.itemID] = true end
                end
            end
        end
    end
    if type(AM.region.purchaseBasis) == "table" then
        for k, rec in pairs(AM.region.purchaseBasis) do
            if type(k) == "number" and type(rec) == "table" and (rec.openQty or 0) > 0 then
                protected[k] = true
            end
        end
    end

    -- 1) Multi-resolution history rollup + orphan history pruning
    if type(AM.region.history) == "table" then
        for itemID, hist in pairs(AM.region.history) do
            if type(hist) == "table" then
                local newestT = (#hist > 0 and hist[#hist] and hist[#hist].t) or 0
                if (not protected[itemID]) and newestT < staleCutoff then
                    AM.region.history[itemID] = nil
                    report.orphanHistRemoved = report.orphanHistRemoved + 1
                elseif #hist > 10 then
                    local dayBuckets = {}
                    local dayOrder = {}
                    local recent = {}
                    local oldCount = 0
                    for i = 1, #hist do
                        local pt = hist[i]
                        if type(pt) == "table" and (pt.t or 0) > 0 then
                            if pt.t < detailCutoff then
                                oldCount = oldCount + 1
                                local dk = date("%Y-%m-%d", pt.t)
                                local b = dayBuckets[dk]
                                if not b then
                                    b = { mins = {}, meds = {}, qtys = {}, lists = {}, lastT = pt.t }
                                    dayBuckets[dk] = b
                                    table.insert(dayOrder, dk)
                                end
                                if pt.t > b.lastT then b.lastT = pt.t end
                                if pt.min and pt.min > 0 then table.insert(b.mins, pt.min) end
                                if pt.med and pt.med > 0 then table.insert(b.meds, pt.med) end
                                if pt.qty and pt.qty > 0 then table.insert(b.qtys, pt.qty) end
                                if pt.listings and pt.listings > 0 then table.insert(b.lists, pt.listings) end
                            else
                                table.insert(recent, pt)
                            end
                        end
                    end
                    if oldCount > #dayOrder then
                        local function medOf(arr)
                            if #arr == 0 then return nil end
                            table.sort(arr)
                            return arr[math.floor((#arr + 1) / 2)]
                        end
                        local merged = {}
                        for _, dk in ipairs(dayOrder) do
                            local b = dayBuckets[dk]
                            local mMin = medOf(b.mins)
                            if mMin then
                                table.insert(merged, {
                                    t = b.lastT,
                                    min = mMin,
                                    med = medOf(b.meds) or mMin,
                                    qty = medOf(b.qtys) or 0,
                                    listings = medOf(b.lists) or 1,
                                    daily = true,
                                })
                            end
                        end
                        for _, pt in ipairs(recent) do table.insert(merged, pt) end
                        AM.region.history[itemID] = merged
                        report.historyRolled = report.historyRolled + (oldCount - #dayOrder)
                    end
                end
            end
        end
    end

    -- 2) Evict stale non-protected realmLatest / realmStats entries (> 45d unseen)
    if type(AM.region.realmLatest) == "table" then
        for itemID, rec in pairs(AM.region.realmLatest) do
            if type(itemID) == "number" and not protected[itemID] then
                local lastT = (type(rec) == "table" and tonumber(rec.t)) or 0
                if lastT > 0 and lastT < staleCutoff then
                    AM.region.realmLatest[itemID] = nil
                    if type(AM.region.realmStats) == "table" then
                        AM.region.realmStats[itemID] = nil
                    end
                    report.realmEvicted = report.realmEvicted + 1
                end
            end
        end
    end
    if type(AM.region.realmStats) == "table" then
        for itemID, st in pairs(AM.region.realmStats) do
            if type(itemID) == "number" and not protected[itemID] then
                local hasLatest = AM.region.realmLatest and AM.region.realmLatest[itemID]
                local lastT = (type(st) == "table" and tonumber(st.lastSampleT)) or 0
                if (not hasLatest) and lastT > 0 and lastT < staleCutoff then
                    AM.region.realmStats[itemID] = nil
                    report.realmEvicted = report.realmEvicted + 1
                end
            end
        end
    end

    -- 3) Prune unreferenced stale itemCache entries (> 60d old, preserving refs across ALL regions!)
    if type(AM.db.itemCache) == "table" then
        local ref = {}
        for id in pairs(protected) do ref[id] = true end
        local allRegions = (type(AM.db.regions) == "table") and AM.db.regions or { AM.region }
        for _, reg in pairs(allRegions) do
            if type(reg) == "table" then
                if type(reg.watchlist) == "table" then
                    for id in pairs(reg.watchlist) do if type(id) == "number" then ref[id] = true end end
                end
                if type(reg.realmLatest) == "table" then
                    for id in pairs(reg.realmLatest) do if type(id) == "number" then ref[id] = true end end
                end
                if type(reg.history) == "table" then
                    for id in pairs(reg.history) do if type(id) == "number" then ref[id] = true end end
                end
                if type(reg.mobLoot) == "table" then
                    for _, m in pairs(reg.mobLoot) do
                        if type(m) == "table" and type(m.drops) == "table" then
                            for id in pairs(m.drops) do ref[id] = true end
                        end
                    end
                end
                if type(reg.nodeLoot) == "table" then
                    for _, n in pairs(reg.nodeLoot) do
                        if type(n) == "table" and type(n.drops) == "table" then
                            for id in pairs(n.drops) do ref[id] = true end
                        end
                    end
                end
            end
        end
        for itemID, ci in pairs(AM.db.itemCache) do
            if type(itemID) == "number" and not ref[itemID] then
                local ct = (type(ci) == "table" and tonumber(ci.t)) or 0
                if ct == 0 or ct < cacheCutoff then
                    AM.db.itemCache[itemID] = nil
                    report.cachePruned = report.cachePruned + 1
                end
            end
        end
    end

    AM.db.lastCompactT = now
    return report
end

-- Epoch cache for BuildMacroIndexHistory (avoids re-bucketing on every UI refresh)
local macroIndexCache = nil
local macroIndexCacheRegion = nil

AM.Subscribe(function(event)
    if event == "DB_READY" or event == "HISTORY_UPDATED" or event == "WATCHLIST_CHANGED" or event == "FULL_SCAN_COMPLETE" then
        macroIndexCache = nil
        macroIndexCacheRegion = nil
    end
end)

-- Robust Equal-weighted Commodity Basket Index (Base = 100.0; winsorized + trimmed against single-item spikes)
function Core.BuildMacroIndexHistory()
    if not AM.region then return {} end
    if macroIndexCache and macroIndexCacheRegion == AM.region then
        return macroIndexCache
    end
    -- Bucket all tracked commodity scans into 15-minute slots
    local buckets = {}
    local basePrice = {}
    local itemIDs = {}
    for itemID in pairs(Core.GetWatchlist()) do
        local h = AM.region.history[itemID]
        if h and #h > 0 and h[1].min and h[1].min > 0 then
            -- Guard basket base against a single-listing bait/spike outlier on scan #1
            local first = h[1]
            local bp = first.min
            if #h >= 3 then
                local initVals = {}
                for i = 1, math.min(5, #h) do
                    local s = h[i]
                    if s and s.min and s.min > 0 then
                        local v = s.min
                        if s.p25 and s.p25 > 0 and v < (s.p25 * 0.72) then v = s.p25 end
                        table.insert(initVals, v)
                    end
                end
                if #initVals > 0 then
                    table.sort(initVals)
                    bp = initVals[math.ceil(#initVals / 2)]
                end
            elseif first.p25 and first.p25 > 0 and first.min < (first.p25 * 0.72) then
                bp = first.p25
            end
            basePrice[itemID] = bp
            table.insert(itemIDs, itemID)
            for i = 1, #h do
                local s = h[i]
                if s.t and s.min and s.min > 0 then
                    local b = math.floor(s.t / AM.COALESCE_WINDOW) * AM.COALESCE_WINDOW
                    if not buckets[b] then buckets[b] = { t = s.t, vals = {} } end
                    if s.t > buckets[b].t then buckets[b].t = s.t end
                    buckets[b].vals[itemID] = s.min
                end
            end
        end
    end
    local keys = {}
    for b in pairs(buckets) do table.insert(keys, b) end
    table.sort(keys)

    local lastKnown = {}
    local out = {}
    for _, b in ipairs(keys) do
        local bk = buckets[b]
        for id, v in pairs(bk.vals) do lastKnown[id] = v end
        local idxList = {}
        for _, id in ipairs(itemIDs) do
            if lastKnown[id] and basePrice[id] and basePrice[id] > 0 then
                local raw = (lastKnown[id] / basePrice[id]) * 100.0
                -- Clamp single-item buyout/troll spikes so one item cannot yank the macro basket
                if raw > 250.0 then raw = 250.0 elseif raw < 35.0 then raw = 35.0 end
                table.insert(idxList, raw)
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
            local idxVal = sumIdx / used
            table.insert(out, { t = bk.t, min = idxVal, med = idxVal, qty = n })
        end
    end
    macroIndexCache = out
    macroIndexCacheRegion = AM.region
    return out
end

function Core.GetHistory(key)
    if not AM.region then return {} end
    if key == AM.INDEX_KEY then
        return Core.BuildMacroIndexHistory()
    end
    return AM.region.history[key] or {}
end

-- Event bootstrap & slash commands
local bootFrame = CreateFrame("Frame")
bootFrame:RegisterEvent("ADDON_LOADED")
bootFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
bootFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        Core.InitDB()
        -- Backfill any watchlisted items that have deeper FULL AH history sitting in realmStats
        if AM.region then
            for itemID in pairs(Core.GetWatchlist()) do
                local hist = AM.region.history and AM.region.history[itemID]
                local st = AM.region.realmStats and AM.region.realmStats[itemID]
                if st and type(st.p) == "table" and (not hist or #hist < #st.p) then
                    Core.SeedHistoryFromRealmStats(itemID)
                end
            end
        end
        AM.Notify("DB_READY")
        -- Run automatic SavedVariables compaction at most once every 24h
        if AM.db and ((time() - (tonumber(AM.db.lastCompactT) or 0)) >= 86400) then
            pcall(Core.CompactStorage)
        end
        if AM.settings and AM.settings.loginBanner == true then
            print("|cff38bdf8[Azeroth Meteorology]|r v" .. AM.VERSION .. " loaded. Click |cff38bdf8AM|r on minimap or /am (/am breakers for settings).")
        end
    elseif event == "GET_ITEM_INFO_RECEIVED" and arg1 and AM.region then
        -- Persist static gear metadata + requested Mob EV drops in place (preserves extra fields)
        if AM.db and type(AM.db.itemCache) == "table" and tonumber(arg1) then
            local name, _, quality, ilvl, reqLevel, _, _, _, equipLoc, icon, sellPrice, classID, subClassID = Core.GetItemInfo(arg1)
            if name and (classID == 2 or classID == 4 or itemLoadRequested[arg1]) then
                local rec = AM.db.itemCache[arg1]
                if type(rec) ~= "table" then
                    rec = {}
                    AM.db.itemCache[arg1] = rec
                end
                rec.n = name
                rec.q = quality or 1
                rec.il = ilvl or 0
                rec.rl = reqLevel or 0
                rec.ic = icon or Core.GetItemIcon(arg1)
                rec.el = equipLoc
                rec.cl = classID
                rec.sc = subClassID
                if sellPrice ~= nil then rec.sp = sellPrice end
                rec.t = time()
            end
        end
        if Core.GetWatchlist()[arg1] then
            Core.RefreshItemMeta(arg1)
            AM.Notify("WATCHLIST_CHANGED", arg1)
        elseif not Core._cacheTimer then
            Core._cacheTimer = C_Timer.NewTimer(1.0, function()
                Core._cacheTimer = nil
                AM.Notify("ITEM_CACHE_UPDATED")
            end)
        end
    end
end)

-- Blizzard Keybindings UI labels (Options -> Keybindings -> AddOns -> Azeroth Meteorology)
BINDING_HEADER_AZEROTHMETEOROLOGY = "Azeroth Meteorology"
BINDING_NAME_AZEROTHMETEOROLOGY_TOGGLE = "Toggle Trading Terminal"
BINDING_NAME_AZEROTHMETEOROLOGY_GEAR = "Open Gear Upgrade Finder"
BINDING_NAME_AZEROTHMETEOROLOGY_FARM = "Start / Stop Farm Session"

function AzerothMeteorology_Toggle()
    if InCombatLockdown and InCombatLockdown() then
        local f = _G["AzerothMeteorologyFrame"]
        if f and f:IsShown() then
            f:Hide()
        else
            print("|cff38bdf8[Azeroth Meteorology]|r Cannot open Trading Terminal during combat.")
        end
        return
    end
    if AM.UI and AM.UI.Toggle then AM.UI.Toggle() end
end

function AzerothMeteorology_OpenGear()
    if InCombatLockdown and InCombatLockdown() then
        print("|cff38bdf8[Azeroth Meteorology]|r Cannot open Gear Upgrade Finder during combat.")
        return
    end
    if AM.UI and AM.UI.OpenTab then
        AM.UI.OpenTab("GEAR")
    elseif AM.UI and AM.UI.Toggle then
        AM.UI.Toggle()
    end
end

function AzerothMeteorology_ToggleFarm()
    if AM.MobLoot then
        if AM.MobLoot.IsSessionActive() then
            AM.MobLoot.StopSession()
        else
            AM.MobLoot.StartSession()
        end
    end
end

SLASH_AZEROTHMETEOROLOGY1 = "/am"
SLASH_AZEROTHMETEOROLOGY2 = "/meteo"
SlashCmdList["AZEROTHMETEOROLOGY"] = function(msg)
    local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()

    if cmd == "" or cmd == "show" or cmd == "toggle" then
        if AM.UI and AM.UI.Toggle then AM.UI.Toggle() end
    elseif cmd == "add" then
        local ok, info = Core.AddWatchItem(rest)
        print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(info))
    elseif cmd == "remove" or cmd == "del" then
        local id = Core.ParseItemID(rest)
        if id and Core.RemoveWatchItem(id) then
            print("|cff38bdf8[Azeroth Meteorology]|r Removed item " .. id)
        else
            print("|cff38bdf8[Azeroth Meteorology]|r Item not found in watchlist.")
        end
    elseif cmd == "scan" then
        if AM.Scanner and AM.Scanner.StartScan then
            AM.Scanner.StartScan(true)
        end
    elseif cmd == "suffixprobe" then
        if AM.SuffixProbe then AM.SuffixProbe.Command(rest) end
    elseif cmd == "compact" then
        local r = Core.CompactStorage()
        local txCompacted = (AM.Ledger and AM.Ledger.CompactOldTransactions) and AM.Ledger.CompactOldTransactions(90) or 0
        if r then
            print(string.format(
                "|cff38bdf8[Azeroth Meteorology]|r Storage compacted: %d daily history rollups, %d orphaned histories, %d stale AH items, %d cache rows, %d ledger buckets.",
                r.historyRolled, r.orphanHistRemoved, r.realmEvicted, r.cachePruned, txCompacted or 0
            ))
        end
    elseif cmd == "tooltips" or cmd == "tips" then
        AM.settings.showTooltips = not AM.settings.showTooltips
        print("|cff38bdf8[Azeroth Meteorology]|r Item tooltips " .. (AM.settings.showTooltips and "ENABLED" or "DISABLED"))
        AM.Notify("SELL_REFRESH")
        AM.Notify("BREAKERS_SYNC")
    elseif cmd == "breakers" or cmd == "breaker" or cmd == "settings" or cmd == "config" or cmd == "options" then
        if AM.UI and AM.UI.OpenBreakerPanel then AM.UI.OpenBreakerPanel() end
    elseif cmd == "modular" or cmd == "tabs" then
        if AM.UI and AM.UI.OpenBreakerPanel then AM.UI.OpenBreakerPanel("MODULAR") end
    elseif cmd == "welcome" then
        if AM.UI and AM.UI.ShowPresetWelcome then AM.UI.ShowPresetWelcome() end
    elseif cmd == "preset" then
        local pArg = (rest or ""):match("^%s*(%S+)")
        if pArg and AM.UI and AM.UI.ApplyExperiencePreset then
            local applied = AM.UI.ApplyExperiencePreset(pArg)
            if not applied then
                print("|cff38bdf8[Azeroth Meteorology]|r Usage: /am preset <lite|standard|advanced>")
            end
        else
            print("|cff38bdf8[Azeroth Meteorology]|r Usage: /am preset <lite|standard|advanced>")
        end
    elseif cmd == "gear" then
        if AM.UI and AM.UI.OpenTab then AM.UI.OpenTab("GEAR") elseif AM.UI and AM.UI.Toggle then AM.UI.Toggle() end
    elseif cmd == "bankalt" or cmd == "alt" then
        local name = (rest or ""):match("^%s*(.-)%s*$") or ""
        AM.settings.bankAlt = name
        if name ~= "" then
            print("|cff38bdf8[Azeroth Meteorology]|r Saved Bank Alt: " .. name)
        else
            print("|cff38bdf8[Azeroth Meteorology]|r Cleared saved Bank Alt.")
        end
    elseif cmd == "route" then
        local cat, altName = (rest or ""):match("^%s*(%S+)%s*(.-)%s*$")
        if cat and AM.Logistics and AM.Logistics.SetMailRouteRecipient then
            local rk, clean = AM.Logistics.SetMailRouteRecipient(cat, altName or "")
            local rDef = AM.Logistics.GetMailRouteDef(rk)
            if clean ~= "" then
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Mail Route %s -> %s", rDef.short, clean))
            else
                print(string.format("|cff38bdf8[Azeroth Meteorology]|r Cleared Mail Route %s (falls back to Bank Alt).", rDef.short))
            end
        else
            print("|cff38bdf8[Azeroth Meteorology]|r Usage: /am route <bank|ore|herb|cloth|leather|enchant> <AltName|clear>")
        end
    elseif cmd == "hud" or cmd == "minihud" then
        if AM.Hud and AM.Hud.Toggle then
            local on = AM.Hud.Toggle()
            print("|cff38bdf8[Azeroth Meteorology]|r Compact Ticker HUD " .. (on and "ENABLED (drag to reposition)" or "DISABLED"))
        else
            print("|cff38bdf8[Azeroth Meteorology]|r Compact Ticker HUD requires a full WoW client restart to load UI_Hud.lua.")
        end
    elseif cmd == "loop" or cmd == "routeopt" then
        if AM.NodeMap and AM.NodeMap.ToggleFarmLoop then
            local on = AM.NodeMap.ToggleFarmLoop()
            print("|cff38bdf8[Azeroth Meteorology]|r World Map Optimal Farm Loop " .. (on and "ON" or "OFF"))
        end
    elseif cmd == "farm" or cmd == "session" then
        if AM.MobLoot then
            if AM.MobLoot.IsSessionActive() then AM.MobLoot.StopSession() else AM.MobLoot.StartSession() end
        end
    elseif cmd == "lock" or cmd == "keep" then
        local id = Core.ParseItemID(rest)
        if id then
            Core.ToggleIgnoreSell(id)
            local nm = Core.GetItemInfo(id) or ("Item #" .. id)
            local locked = AM.settings.ignoredSell and AM.settings.ignoredSell[id]
            print("|cff38bdf8[Azeroth Meteorology]|r " .. (locked and "Locked Keeper: " or "Unlocked: ") .. nm)
        elseif AM.UI and AM.UI.OpenTab then
            AM.UI.OpenTab("KEEPERS")
        end
    elseif cmd == "target" or cmd == "alert" or cmd == "deal" then
        local id = Core.ParseItemID(rest)
        if not id then
            print("|cff38bdf8[Azeroth Meteorology]|r Usage: /am target [ItemLink or ID] <price e.g. 1s 20c, 8g, -10%, or clear>")
        else
            -- Strip item link (incl. 12.x |cnIQ... links) OR leading numeric ID without eating the price digits!
            local stripped, linkHits = rest:gsub("|c[^|]+|Hitem:[^|]+|h%[.-%]|h|r", "")
            local pricePart = (linkHits and linkHits > 0) and stripped or stripped:gsub("^%s*%d+%s*", "")
            local kind, val = Core.ParseDealTarget(pricePart)
            if not kind then
                print("|cff38bdf8[Azeroth Meteorology]|r Could not read target. Examples: 8g, 2.5g, 1s 20c, -10%, clear")
            else
                local _, info = Core.SetWatchTarget(id, val, kind)
                print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(info))
            end
        end
    elseif cmd == "minimap" then
        AM.settings.showMinimap = not AM.settings.showMinimap
        print("|cff38bdf8[Azeroth Meteorology]|r Minimap button " .. (AM.settings.showMinimap and "SHOWN" or "HIDDEN"))
        AM.Notify("MINIMAP_TOGGLE")
    elseif cmd == "bagvals" or cmd == "bagvalues" then
        if rest and rest:lower() == "debug" then
            if AM.Logistics and AM.Logistics.DebugBagValues then
                AM.Logistics.DebugBagValues()
            end
        else
            AM.settings.showBagValues = not AM.settings.showBagValues
            print("|cff38bdf8[Azeroth Meteorology]|r Bag icon stack values " .. (AM.settings.showBagValues and "ON" or "OFF"))
            AM.Notify("BAGVALS_TOGGLE")
        end
    elseif cmd == "nodetest" or cmd == "nodes" then
        if AM.NodeMap and AM.NodeMap.TogglePreview then
            AM.NodeMap.TogglePreview()
        end
    elseif cmd == "heat" or cmd == "heatmap" then
        local sub = (rest or ""):lower()
        if sub == "top" then
            local ok, list = false, nil
            if AM.MobLoot and AM.MobLoot.GetTopFarmHotspots then
                ok, list = pcall(AM.MobLoot.GetTopFarmHotspots, 5, false)
            end
            if not ok or type(list) ~= "table" or #list == 0 then
                print("|cff38bdf8[Azeroth Meteorology]|r No farm hotspots yet — kill & loot 3+ mobs in one open-world spot to light up the heatmap.")
            else
                print("|cff38bdf8[Azeroth Meteorology]|r Top " .. #list .. " live farm hotspots (current AH prices):")
                for i, h in ipairs(list) do
                    print(string.format("  %d. |cffffffff%s|r [%d,%d] ~(%.0f, %.0f) — |cffffd700%s/hr|r · %d kills · %d%% conf",
                        i, (h.zone ~= "" and h.zone) or ("Map #" .. tostring(h.mapID)), h.gx, h.gy, h.cx * 100, h.cy * 100,
                        Core.FormatGold(h.dampedCopperPerHr, true), h.kills, math.floor(h.confidence * 100 + 0.5)))
                end
            end
        elseif AM.NodeMap and AM.NodeMap.ToggleFarmHeat then
            local on = AM.NodeMap.ToggleFarmHeat()
            print("|cff38bdf8[Azeroth Meteorology]|r Farm Heatmap overlay " .. (on and "ON" or "OFF") .. " (World Map, M).")
        end
    elseif cmd == "de" or cmd == "disenchant" then
        local q = (rest or ""):lower():match("^%s*(.-)%s*$") or ""
        local matID = nil
        if q ~= "" and AM.Stats and type(AM.Stats.DE_MAT_NAMES) == "table" then
            local directID = Core.ParseItemID(rest)
            if directID and AM.Stats.DE_MAT_NAMES[directID] then
                matID = directID
            else
                -- Deterministic search order: DE_MAT_GROUPS (dusts -> essences -> shards, as listed),
                -- then any leftover DE_MAT_NAMES ids in ascending order
                local ordered, seen = {}, {}
                for _, grp in ipairs(AM.Stats.DE_MAT_GROUPS or {}) do
                    for _, it in ipairs(grp.items or {}) do
                        if it.id and not seen[it.id] then
                            seen[it.id] = true
                            table.insert(ordered, { id = it.id, name = AM.Stats.DE_MAT_NAMES[it.id] or it.name or "" })
                        end
                    end
                end
                local extra = {}
                for id in pairs(AM.Stats.DE_MAT_NAMES) do
                    if not seen[id] then table.insert(extra, id) end
                end
                table.sort(extra)
                for _, id in ipairs(extra) do
                    table.insert(ordered, { id = id, name = AM.Stats.DE_MAT_NAMES[id] })
                end
                for _, e in ipairs(ordered) do
                    if type(e.name) == "string" and e.name:lower() == q then matID = e.id; break end
                end
                if not matID then
                    for _, e in ipairs(ordered) do
                        if type(e.name) == "string" and e.name:lower():find(q, 1, true) then matID = e.id; break end
                    end
                end
            end
            if not matID then
                print("|cff38bdf8[Azeroth Meteorology]|r Unknown enchanting material '" .. tostring(rest) .. "'. Try: soul dust, vision dust, lesser mystic, small radiant.")
                return
            end
        end
        if AM.UI and AM.UI.OpenDeMat then
            AM.UI.OpenDeMat(matID)
        end
    elseif cmd == "forget" then
        if AM.Ledger and AM.Ledger.ForgetCharacter then
            local _, info = AM.Ledger.ForgetCharacter(rest)
            print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(info))
        end
    elseif cmd == "help" then
        print("|cff38bdf8[Azeroth Meteorology]|r Commands:")
        print("  /am — toggle market observatory window")
        print("  /am breakers (or /am settings) — open the Breaker Panel to flip any AM module ON/OFF")
        print("  /am modular  ·  /am preset <lite|standard|advanced>  ·  /am welcome — curate visible terminal tabs & presets")
        print("  /am de [mat name] — open DE Snipe (or source a specific mat like '/am de soul dust')")
        print("  /am gear — open Gear Upgrade Finder")
        print("  /am keep [itemLink] — open Keepers or lock/unlock an item")
        print("  /am farm — start or stop & save a Farm G/hr session")
        print("  /am nodetest — preview Mining/Herb pins on World Map (M)")
        print("  /am heat — toggle live Farm Heatmap (silver/hr) tiles on World Map (M)")
        print("  /am heat top — print top 5 live farm hotspots (zone, grid, s/hr, kills, confidence)")
        print("  /am bankalt <Name> — set bank alt for Mail Dumper")
        print("  /am forget <Name> — remove a deleted alt from Assets/Gear")
        print("  /am minimap — toggle minimap ring button")
        print("  /am bagvals — toggle compact stack values on bag/bank icons")
        print("  /am tooltips — toggle hover market tooltips")
        print("  /am add <itemID or Shift-Click link> — track item")
        print("  /am target <link/ID> <price|clear> — set shopping deal alert (e.g. 1s 20c, 8g)")
        print("  /am remove <itemID or link> — stop tracking")
        print("  /am scan — scan tracked items (at Auction House)")
        print("  /am suffixprobe on [itemID] | off | report | reset — temporary session diagnostics")
    else
        -- Convenience: if user typed /am [ItemLink] or /am 210796 directly
        local maybeID = Core.ParseItemID(msg)
        if maybeID then
            local ok, info = Core.AddWatchItem(maybeID)
            print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(info))
        elseif AM.UI and AM.UI.Toggle then
            AM.UI.Toggle()
        end
    end
end

-- Best known unit price for any itemID (prefers latest watchlist history, falls back to Full AH realmLatest)
function Core.GetBestKnownPrice(itemID)
    if not AM.region or not itemID then return nil, nil end
    local hist = AM.region.history[itemID]
    local hLast = hist and hist[#hist]
    local rLast = AM.region.realmLatest and AM.region.realmLatest[itemID]
    if hLast and rLast then
        if (rLast.t or 0) > (hLast.t or 0) then
            return rLast.min, rLast
        end
        return hLast.min, hLast
    elseif hLast then
        return hLast.min, hLast
    elseif rLast then
        return rLast.min, rLast
    end
    return nil, nil
end

-- Enumerate all tradeable (non-soulbound, non-gray) items in player's bags for the Sell tab
function Core.GetSellableBagItems()
    local grouped = {}
    local list = {}
    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)

    for bag = 0, maxBag do
        local slots = (C_Container and C_Container.GetContainerNumSlots(bag)) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID then
                local cinfo = C_Container.GetContainerItemInfo(bag, slot)
                local isBound = cinfo and cinfo.isBound
                if not isBound and ItemLocation and C_Item and C_Item.IsBound then
                    local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
                    if loc and loc:IsValid() then
                        local ok, b = pcall(C_Item.IsBound, loc)
                        if ok and b then isBound = true end
                    end
                end
                if not isBound then
                    local name, _, quality, _, _, _, subType, maxStack, _, icon, sellPrice = Core.GetItemInfo(itemID)
                    if (quality or 1) >= 1 then -- exclude poor/gray vendor trash
                        local isCommodity = (maxStack or 1) > 1
                        local qty = (cinfo and cinfo.stackCount) or 1
                        local rec = grouped[itemID]
                        if not rec then
                            rec = {
                                id = itemID,
                                name = name or ("Item #" .. itemID),
                                icon = icon or Core.GetItemIcon(itemID),
                                quality = quality or 1,
                                group = subType or "Item",
                                sellPrice = sellPrice or 0,
                                isCommodity = isCommodity,
                                maxStack = math.max(1, tonumber(maxStack) or 1),
                                totalQty = qty,
                                bag = bag,
                                slot = slot,
                                slotQty = qty,
                            }
                            grouped[itemID] = rec
                            table.insert(list, rec)
                        else
                            rec.totalQty = rec.totalQty + qty
                        end
                    end
                end
            end
        end
    end

    table.sort(list, function(a, b)
        if a.isCommodity ~= b.isCommodity then return a.isCommodity end
        return (a.name or ""):lower() < (b.name or ""):lower()
    end)
    return list
end

-- Hardware-event-safe one-click listing at target unitPrice (optional overrideQty posts a partial/single stack)
function Core.PostBagItem(item, unitPrice, duration, overrideQty)
    if not item or not unitPrice or unitPrice <= 0 then
        return false, "No valid market price yet — scan first."
    end
    if not AM.Scanner or not AM.Scanner.GetStatus().ahOpen then
        return false, "Open the Auction House first to list items."
    end
    if not ItemLocation or not C_AuctionHouse then
        return false, "Auction House API unavailable."
    end

    -- Guard against WoW: Forever's known sub-1s gear AH lockup bug
    if (not item.isCommodity) and unitPrice < 100 then
        unitPrice = 100
    end

    local loc = ItemLocation:CreateFromBagAndSlot(item.bag, item.slot)
    if not loc or not loc:IsValid() then
        return false, "Item moved in bags — refresh Sell tab."
    end

    duration = duration or (AM.settings and AM.settings.sellDuration) or 2
    local ok, res
    local postedQty = 1
    if item.isCommodity then
        local maxAvail = math.max(1, item.totalQty or item.slotQty or 1)
        postedQty = overrideQty and math.max(1, math.min(maxAvail, math.floor(overrideQty))) or maxAvail
        ok, res = pcall(C_AuctionHouse.PostCommodity, loc, duration, postedQty, unitPrice)
    else
        ok, res = pcall(C_AuctionHouse.PostItem, loc, duration, 1, nil, unitPrice)
    end
    if not ok then
        return false, "Post failed: " .. tostring(res)
    end
    C_Timer.After(0.5, function()
        if AM.Ledger then
            AM.Ledger.SnapshotBags()
            AM.Ledger.QueryOwnedOrders()
        end
        AM.Notify("SELL_REFRESH")
    end)
    return true, string.format("Listed %s x%d @ %s", item.name, postedQty, Core.FormatGold(unitPrice))
end

function Core.ToggleIgnoreSell(itemID)
    if not AM.settings or not itemID then return end
    if type(AM.settings.ignoredSell) ~= "table" then AM.settings.ignoredSell = {} end
    if AM.settings.ignoredSell[itemID] then
        AM.settings.ignoredSell[itemID] = nil
    else
        AM.settings.ignoredSell[itemID] = true
    end
    AM.Notify("SELL_REFRESH")
end

function Core.SearchAHItem(itemName)
    if not itemName or itemName == "" then return false, "No item name." end
    if not AM.Scanner or not AM.Scanner.GetStatus().ahOpen then
        return false, "Open the Auction House first to search."
    end
    if AuctionHouseFrame and AuctionHouseFrame:IsShown() then
        if AuctionHouseFrame.SetDisplayMode and AuctionHouseFrameDisplayMode and AuctionHouseFrameDisplayMode.Buy then
            pcall(AuctionHouseFrame.SetDisplayMode, AuctionHouseFrame, AuctionHouseFrameDisplayMode.Buy)
        end
        if AuctionHouseFrame.SearchBar and AuctionHouseFrame.SearchBar.SearchBox then
            pcall(function()
                AuctionHouseFrame.SearchBar.SearchBox:SetText(itemName)
                if AuctionHouseFrame.SearchBar.StartSearch then
                    AuctionHouseFrame.SearchBar:StartSearch()
                end
            end)
            return true, "Searching AH for " .. itemName
        end
    end
    if C_AuctionHouse and C_AuctionHouse.SendBrowseQuery then
        local ok = pcall(C_AuctionHouse.SendBrowseQuery, {
            searchString = itemName,
            sorts = {},
            filters = {},
            itemClassFilters = {},
        })
        if ok then return true, "Searching AH for " .. itemName end
    end
    return false, "Unable to trigger AH search."
end

-- Jump straight to an item's live Blizzard Auction House Buy screen (100% taint-free).
-- Resets out of CommoditiesBuy/ItemBuy first so Blizzard's OnHide/OnShow lifecycle resets
-- the buy list cleanly (preventing an endless "Searching..." spin on consecutive clicks),
-- and waits briefly if the AH throttle system isn't ready yet.
-- Falls back cleanly to SearchAHItem if SelectBrowseResult is unavailable on this client.
local openBuySeq = 0

function Core.OpenItemToBuy(itemID, itemName)
    if not AM.Scanner or not AM.Scanner.GetStatus().ahOpen then
        return false, "Open the Auction House first to buy."
    end
    local numID = tonumber(itemID)
    if numID and numID > 0 and AuctionHouseFrame and AuctionHouseFrame:IsShown()
        and C_AuctionHouse and C_AuctionHouse.MakeItemKey
        and AuctionHouseFrame.SelectBrowseResult then
        if AM.Scanner.GetStatus().scanning and AM.Scanner.StopScan then
            AM.Scanner.StopScan()
        end
        local itemKey = C_AuctionHouse.MakeItemKey(numID)
        if itemKey then
            if C_AuctionHouse.GetItemKeyInfo then
                pcall(C_AuctionHouse.GetItemKeyInfo, itemKey)
            end
            openBuySeq = openBuySeq + 1
            local mySeq = openBuySeq
            local dm = AuctionHouseFrameDisplayMode
            local curMode = AuctionHouseFrame.GetDisplayMode and AuctionHouseFrame:GetDisplayMode()
            local needsReset = dm and dm.Buy and (curMode ~= dm.Buy)
            if needsReset and AuctionHouseFrame.SetDisplayMode then
                pcall(AuctionHouseFrame.SetDisplayMode, AuctionHouseFrame, dm.Buy)
            end

            local function executeJump(attempt)
                if mySeq ~= openBuySeq then return false end
                if not (AM.Scanner and AM.Scanner.GetStatus().ahOpen) then return false end
                if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return false end
                if C_AuctionHouse.IsThrottledMessageSystemReady
                    and (not C_AuctionHouse.IsThrottledMessageSystemReady())
                    and attempt < 10 and C_Timer and C_Timer.After then
                    C_Timer.After(0.15, function() executeJump(attempt + 1) end)
                    return true
                end
                local jumped = false
                local ok = pcall(function()
                    AuctionHouseFrame:SelectBrowseResult({
                        itemKey = itemKey,
                        totalQuantity = 1,
                        minPrice = 0,
                    })
                    local mode = AuctionHouseFrame.GetDisplayMode and AuctionHouseFrame:GetDisplayMode()
                    if dm and (mode == dm.CommoditiesBuy or mode == dm.ItemBuy) then
                        jumped = true
                    end
                end)
                if ok and jumped then
                    return true
                end
                if itemName and itemName ~= "" then
                    Core.SearchAHItem(itemName)
                end
                return false
            end

            if needsReset and C_Timer and C_Timer.After then
                C_Timer.After(0.05, function() executeJump(0) end)
                return true, "Opening Buy screen for " .. tostring(itemName or ("Item #" .. numID))
            end
            if executeJump(0) then
                return true, "Opened Buy screen for " .. tostring(itemName or ("Item #" .. numID))
            end
        end
    end
    if itemName and itemName ~= "" then
        return Core.SearchAHItem(itemName)
    end
    return false, "Unable to open item in Auction House."
end

-- =========================================================================
-- PASSIVE DISENCHANT YIELD LOGGER (Zero CLEU; auto-calibrates Forever DE)
-- =========================================================================
local DISENCHANT_SPELL_ID = 13262
local pendingDE = nil

local function snapshotDisenchantableBags()
    local items = {}
    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or (NUM_BAG_SLOTS or 4)
    for bag = 0, maxBag do
        local slots = (C_Container and C_Container.GetContainerNumSlots(bag)) or 0
        for slot = 1, slots do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID then
                local link = C_Container.GetContainerItemLink and C_Container.GetContainerItemLink(bag, slot) or nil
                local fullName, _, quality, ilvl, _, _, _, _, equipLoc, _, sellPrice, classID = Core.GetItemInfo(link or itemID)
                if (quality == 2 or quality == 3 or quality == 4) and (classID == 2 or classID == 4) and equipLoc ~= "INVTYPE_BAG" then
                    local disp = (type(fullName) == "string" and fullName ~= "") and fullName or ("Item #" .. itemID)
                    local key = tostring(itemID) .. "|" .. disp
                    local rec = items[key]
                    if not rec then
                        items[key] = {
                            id = itemID,
                            name = disp,
                            quality = quality,
                            ilvl = ilvl,
                            classID = classID,
                            sellPrice = sellPrice or 0,
                            count = 1,
                        }
                    else
                        rec.count = rec.count + 1
                    end
                end
            end
        end
    end
    return items
end

local function flushPendingDE()
    local p = pendingDE
    if not p or p.flushed then return end
    p.flushed = true
    pendingDE = nil
    if not AM.db or type(AM.db.deLog) ~= "table" then return end
    if not p.looted or next(p.looted) == nil then return end

    local after = snapshotDisenchantableBags()
    local vanishedRec, vanishedCount = nil, 0
    for key, beforeRec in pairs(p.snap or {}) do
        local afterCnt = (after[key] and after[key].count) or 0
        local diff = (beforeRec.count or 0) - afterCnt
        if diff > 0 then
            vanishedRec = beforeRec
            vanishedCount = vanishedCount + diff
        end
    end
    if vanishedCount ~= 1 or not vanishedRec then return end

    local vanishedID = vanishedRec.id
    Core.CacheItemMeta(vanishedID)
    local baseName, _, quality, ilvl, _, _, _, _, _, _, sellPrice, classID = Core.GetItemInfo(vanishedID)
    local c = AM.db.itemCache and AM.db.itemCache[vanishedID]
    quality = vanishedRec.quality or quality or (c and c.q)
    ilvl = (vanishedRec.ilvl and vanishedRec.ilvl > 0) and vanishedRec.ilvl or ((ilvl and ilvl > 0) and ilvl or (c and c.il))
    classID = vanishedRec.classID or classID or (c and c.cl)
    sellPrice = (vanishedRec.sellPrice and vanishedRec.sellPrice > 0) and vanishedRec.sellPrice or (sellPrice or (c and c.sp) or 0)
    local fullName = (vanishedRec.name and vanishedRec.name ~= "") and vanishedRec.name or (baseName or (c and c.n) or ("Item #" .. vanishedID))

    if not AM.Stats or not AM.Stats.GetDisenchantBucket then return end
    local bucketKey, lo, hi, kind = AM.Stats.GetDisenchantBucket(quality, classID, ilvl)
    if not bucketKey then return end

    local rec = AM.db.deLog[bucketKey]
    if type(rec) ~= "table" then
        rec = { casts = 0, mats = {} }
        AM.db.deLog[bucketKey] = rec
    end
    rec.casts = (rec.casts or 0) + 1
    if type(rec.mats) ~= "table" then rec.mats = {} end

    local parts = {}
    local matNetVal = 0
    local matsSummary = {}
    for matID, qty in pairs(p.looted) do
        if type(matID) == "number" and qty and qty > 0 then
            Core.CacheItemMeta(matID)
            rec.mats[matID] = (rec.mats[matID] or 0) + qty
            local mn = Core.GetItemInfo(matID) or ("Item #" .. matID)
            local mp = Core.GetBestKnownPrice(matID) or 0
            if mp > 0 then
                matNetVal = matNetVal + math.floor((mp * qty * 0.95) + 0.5)
            end
            table.insert(parts, string.format("%s x%d", mn, qty))
            table.insert(matsSummary, { id = matID, name = mn, qty = qty, unitPrice = mp })
        end
    end

    -- Track DE Sniping P&L in AM.region.deLedger (matches AH open-lot buy cost via Ledger.ConsumePurchaseBasis)
    local pnlMsg = ""
    if AM.region and type(AM.region.deLedger) == "table" and matNetVal > 0 then
        local costBasis, snipeProfit = nil, nil
        if AM.Ledger and AM.Ledger.ConsumePurchaseBasis then
            costBasis, snipeProfit = AM.Ledger.ConsumePurchaseBasis(vanishedID, fullName, 1, matNetVal)
            if (not costBasis) and baseName and baseName ~= fullName then
                costBasis, snipeProfit = AM.Ledger.ConsumePurchaseBasis(nil, baseName, 1, matNetVal)
            end
            -- Prefix fallback if auction invoice had a random suffix ("Item of the ...") not on baseName
            if (not costBasis) and type(AM.region.purchaseBasis) == "table" and baseName and baseName ~= "" then
                local prefix = baseName:lower() .. " of "
                for pbKey, pbRec in pairs(AM.region.purchaseBasis) do
                    if type(pbKey) == "string" and type(pbRec) == "table" and (pbRec.openQty or 0) > 0 and pbKey:sub(1, #prefix) == prefix then
                        costBasis, snipeProfit = AM.Ledger.ConsumePurchaseBasis(nil, pbKey, 1, matNetVal)
                        if costBasis then break end
                    end
                end
            end
        end

        local charName = (AM.Ledger and AM.Ledger.GetCharKey) and AM.Ledger.GetCharKey() or (UnitName and UnitName("player") or "Player")
        if costBasis and costBasis > 0 then
            local profit = snipeProfit or (matNetVal - costBasis)
            table.insert(AM.region.deLedger, {
                t = time(),
                char = charName,
                kind = "SNIPE",
                itemID = vanishedID,
                name = fullName,
                cost = costBasis,
                matVal = matNetVal,
                profit = profit,
                mats = matsSummary,
            })
            local sign = profit >= 0 and "+" or ""
            local pHex = profit >= 0 and "|cff34d399" or "|cfff87171"
            pnlMsg = string.format(" · Snipe: %s%s%s|r |cff64748b(paid %s -> net %s)|r",
                pHex, sign, Core.FormatGold(profit, true), Core.FormatGold(costBasis, true), Core.FormatGold(matNetVal, true))
        else
            local dropProfit = matNetVal - (sellPrice or 0)
            table.insert(AM.region.deLedger, {
                t = time(),
                char = charName,
                kind = "DROP",
                itemID = vanishedID,
                name = fullName,
                cost = sellPrice or 0,
                matVal = matNetVal,
                profit = dropProfit,
                mats = matsSummary,
            })
        end
        while #AM.region.deLedger > 300 do
            table.remove(AM.region.deLedger, 1)
        end
    end

    if #parts > 0 then
        print(string.format("|cff38bdf8[AzMet DE]|r Logged %s (ilvl %d %s) -> %s%s |cff64748b(bucket %d-%d, n=%d)|r",
            fullName, ilvl or 0, kind or "Gear", table.concat(parts, ", "), pnlMsg, lo or 0, hi or 0, rec.casts))
        AM.Notify("SELL_REFRESH")
        AM.Notify("ASSETS_UPDATED")
    end
end

local function isSecretVal(v)
    return issecretvalue and issecretvalue(v) or false
end

local deEvFrame = CreateFrame("Frame")
if deEvFrame.RegisterUnitEvent then
    pcall(deEvFrame.RegisterUnitEvent, deEvFrame, "UNIT_SPELLCAST_START", "player")
    pcall(deEvFrame.RegisterUnitEvent, deEvFrame, "UNIT_SPELLCAST_SUCCEEDED", "player")
else
    pcall(deEvFrame.RegisterEvent, deEvFrame, "UNIT_SPELLCAST_START")
    pcall(deEvFrame.RegisterEvent, deEvFrame, "UNIT_SPELLCAST_SUCCEEDED")
end
pcall(deEvFrame.RegisterEvent, deEvFrame, "CHAT_MSG_LOOT")
pcall(deEvFrame.RegisterEvent, deEvFrame, "UI_ERROR_MESSAGE")
deEvFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
    if event == "UI_ERROR_MESSAGE" then
        local rawErr = (not isSecretVal(arg2) and type(arg2) == "string") and arg2
            or ((not isSecretVal(arg1) and type(arg1) == "string") and arg1 or "")
        local low = rawErr:lower()
        if low:find("cannot be disenchanted", 1, true) or low:find("can't be disenchanted", 1, true) then
            if AM.db and type(AM.db.nonDE) == "table" and GameTooltip and GameTooltip.GetItem then
                local ok, nm, link = pcall(GameTooltip.GetItem, GameTooltip)
                if ok and (not isSecretVal(link)) and type(link) == "string" then
                    local iid = tonumber(link:match("item:(%d+)"))
                    if iid and iid > 0 and not AM.db.nonDE[iid] then
                        AM.db.nonDE[iid] = true
                        local safeNm = (not isSecretVal(nm) and type(nm) == "string") and nm or ("Item #" .. iid)
                        print("|cff38bdf8[AzMet DE]|r Marked " .. safeNm .. " as non-disenchantable (hidden from DE Snipe).")
                        AM.Notify("SELL_REFRESH")
                    end
                end
            end
        end
    elseif event == "UNIT_SPELLCAST_START" then
        if (not isSecretVal(arg1)) and arg1 == "player" then
            local sid = (not isSecretVal(arg3)) and tonumber(arg3) or nil
            local isDE = (sid == DISENCHANT_SPELL_ID)
            if not isDE and UnitCastingInfo then
                local ok, sName = pcall(UnitCastingInfo, "player")
                if ok and (not isSecretVal(sName)) and sName == "Disenchant" then isDE = true end
            end
            if isDE then
                -- Flush previous chain-cast DE immediately before taking the next bag snapshot
                if pendingDE and (not pendingDE.flushed) and pendingDE.looted and next(pendingDE.looted) ~= nil then
                    flushPendingDE()
                end
                pendingDE = { t = GetTime(), snap = snapshotDisenchantableBags(), looted = {}, started = true, flushed = false, flushScheduled = false }
            end
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if (not isSecretVal(arg1)) and arg1 == "player" then
            local sid = (not isSecretVal(arg3)) and tonumber(arg3) or nil
            if sid == DISENCHANT_SPELL_ID or (pendingDE and pendingDE.started and (GetTime() - pendingDE.t) <= 4.0) then
                if not pendingDE or pendingDE.flushed then
                    pendingDE = { t = GetTime(), snap = snapshotDisenchantableBags(), looted = {}, started = false, flushed = false, flushScheduled = false }
                end
                pendingDE.t = GetTime()
                local targetP = pendingDE
                C_Timer.After(1.6, function()
                    if pendingDE == targetP and not targetP.flushed then
                        flushPendingDE()
                    end
                end)
            end
        end
    elseif event == "CHAT_MSG_LOOT" then
        if pendingDE and (not pendingDE.flushed) and (GetTime() - pendingDE.t) <= 3.0 and (not isSecretVal(arg1)) and type(arg1) == "string" then
            if arg1:find("^You receive loot:") or arg1:find("^You receive item:") then
                local matID = tonumber(arg1:match("Hitem:(%d+)"))
                local qty = tonumber(arg1:match("|h|r%s*x(%d+)")) or 1
                if matID and matID > 0 then
                    pendingDE.looted[matID] = (pendingDE.looted[matID] or 0) + qty
                    if not pendingDE.flushScheduled then
                        pendingDE.flushScheduled = true
                        local targetP = pendingDE
                        C_Timer.After(0.35, function()
                            if pendingDE == targetP and not targetP.flushed then
                                flushPendingDE()
                            end
                        end)
                    end
                end
            end
        end
    end
end)
