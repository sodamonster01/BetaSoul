local _, AM = ...

local UI = AM.UI
local COLORS = UI.COLORS
local QUAL_COLORS = UI.QUAL_COLORS
local styleBox = UI.StyleBox
local makeButton = UI.MakeButton
local state = UI.State

local showIgnoredSell = false
local sellSubMode = "BAGS"          -- BAGS | CASHOUT
local cashOutMinPct = 8             -- 5 | 8 | 15 | 25
local analyticsLens = "COMMODITIES" -- COMMODITIES | WEAPONS | ARMOR_TYPE | ARMOR_SLOT
local analyticsSub = "ALL"
local analyticsSort = "PRICE"       -- PRICE | CAP | QTY
local analyticsMinListings = 2
local ordersSort = "DEFAULT"

local function orderValue(order)
    local value = order.totalPrice
    if type(value) == "number" and value > 0 and value < math.huge then return value end
end

local function orderPriceKind(order)
    if order.priceKind == "buyout" then return "Buyout" end
    if order.priceKind == "bid" then return "Bid" end
    return "Buyout/bid?"
end

local function buildSellTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(32)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local bagsModeBtn = makeButton(bar, "MY BAGS", 64, 22, function()
        sellSubMode = "BAGS"
        if p._scroll and p._scroll.SetVerticalScroll then p._scroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    bagsModeBtn:SetPoint("LEFT", 6, 0)
    bagsModeBtn._label:SetFont(STANDARD_TEXT_FONT, 9, "")
    UI.AttachTooltip(bagsModeBtn, {
        title = "Current Character Sell Terminal",
        lines = { "One-click safe listing for sellable items currently in this character's bags." },
    }, "ANCHOR_BOTTOMRIGHT")
    p._bagsModeBtn = bagsModeBtn

    local cashModeBtn = makeButton(bar, "CASH OUT", 92, 22, function()
        sellSubMode = "CASHOUT"
        if p._scroll and p._scroll.SetVerticalScroll then p._scroll:SetVerticalScroll(0) end
        UI.Refresh()
    end)
    cashModeBtn:SetPoint("LEFT", bagsModeBtn, "RIGHT", 4, 0)
    cashModeBtn._label:SetFont(STANDARD_TEXT_FONT, 9, "")
    UI.AttachTooltip(cashModeBtn, {
        title = "Stash Cash-Out Radar (All Alts)",
        lines = {
            "Scans every character's bags & banks for items currently spiked ABOVE their normal price.",
            "Answers: 'What do I own right now that I should go fetch and sell?'",
        },
    }, "ANCHOR_BOTTOMRIGHT")
    p._cashModeBtn = cashModeBtn

    local scanBagsBtn = makeButton(bar, "SCAN BAGS", 82, 22, function()
        local items = AM.Core.GetSellableBagItems()
        local ids = {}
        for _, it in ipairs(items) do table.insert(ids, it.id) end
        AM.Scanner.ScanItemList(ids)
    end)
    scanBagsBtn:SetPoint("RIGHT", -6, 0)
    UI.AttachTooltip(scanBagsBtn, {
        title = "Scan Sellable Bag Items",
        lines = { "Queries live AH prices for every tradeable item currently in your bags." },
    })
    p._scanBagsBtn = scanBagsBtn

    local baitBtn = makeButton(bar, "SKIP BAIT: ON", 88, 22, function()
        AM.settings.skipBait = not AM.settings.skipBait
        UI.Refresh()
    end)
    baitBtn:SetPoint("RIGHT", scanBagsBtn, "LEFT", -4, 0)
    UI.AttachTooltip(baitBtn, function()
        local on = AM.settings and AM.settings.skipBait
        GameTooltip:AddLine("Bait-Auction Guard: " .. (on and "ON" or "OFF"), on and 0.20 or 0.96, on and 0.83 or 0.36, on and 0.60 or 0.36)
        GameTooltip:AddLine("Ignores tiny trap listings posted way below market price to trick auto-undercutters.", 0.85, 0.90, 0.95, true)
        GameTooltip:AddLine("When ON, lists safely against the real market wall instead of matching the bait.", 0.58, 0.68, 0.78, true)
    end)
    p._baitBtn = baitBtn

    local floorBtn = makeButton(bar, "FLOOR: 60%", 78, 22, function()
        local cur = AM.settings.minFloorPct or 0
        if cur == 60 then AM.settings.minFloorPct = 75
        elseif cur == 75 then AM.settings.minFloorPct = 50
        elseif cur == 50 then AM.settings.minFloorPct = 0
        else AM.settings.minFloorPct = 60 end
        UI.Refresh()
    end)
    floorBtn:SetPoint("RIGHT", baitBtn, "LEFT", -4, 0)
    floorBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Minimum Price Floor Guard", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("Refuses to undercut below X% of an item's normal price (cycles 60% -> 75% -> 50% -> OFF).", 0.85, 0.90, 0.95, true)
        GameTooltip:AddLine("Protects you from accidentally dumping valuable mats during a temporary market crash.", 0.58, 0.68, 0.78, true)
        GameTooltip:Show()
    end)
    floorBtn:SetScript("OnLeave", function(self)
        local c = self._active and COLORS.cyan or COLORS.border
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        GameTooltip:Hide()
    end)
    p._floorBtn = floorBtn

    local hidBtn = makeButton(bar, "HIDDEN: 0", 72, 22, function()
        showIgnoredSell = not showIgnoredSell
        UI.Refresh()
    end)
    hidBtn:SetPoint("RIGHT", floorBtn, "LEFT", -4, 0)
    UI.AttachTooltip(hidBtn, {
        title = "Hidden & Locked Items",
        lines = {
            "Shows or hides items you muted with the [x] button or locked in the KEEPERS tab.",
            "Click to temporarily peek at hidden bag items and unhide them.",
        },
    })
    p._hidBtn = hidBtn

    local durBtns = {}
    local durs = { { "48h", 3 }, { "24h", 2 }, { "12h", 1 } }
    local prevD = hidBtn
    for _, d in ipairs(durs) do
        local db = makeButton(bar, d[1], 34, 22, function()
            AM.settings.sellDuration = d[2]
            UI.Refresh()
        end)
        db:SetPoint("RIGHT", prevD, "LEFT", -4, 0)
        UI.AttachTooltip(db, {
            title = "Auction Duration: " .. d[1],
            lines = { "How long your listings stay up on the AH. Shorter duration = cheaper deposit fee if unsold." },
        })
        durBtns[d[2]] = db
        prevD = db
    end
    p._durBtns = durBtns

    -- Cash-Out mode controls (shown only when sellSubMode == "CASHOUT")
    local cashScanBtn = makeButton(bar, "SCAN STASH", 84, 22, function()
        if not AM.Ledger or not AM.Ledger.GetAggregatedAssets then return end
        local list = AM.Ledger.GetAggregatedAssets()
        local ids = {}
        for i = 1, math.min(#list, 30) do
            table.insert(ids, list[i].id)
        end
        if #ids > 0 and AM.Scanner and AM.Scanner.ScanItemList then
            AM.Scanner.ScanItemList(ids)
        end
    end)
    cashScanBtn:SetPoint("RIGHT", -6, 0)
    UI.AttachTooltip(cashScanBtn, {
        title = "Scan Top Owned Stash Items",
        lines = { "Refreshes live AH prices for your top 30 most valuable items across all characters' bags & banks." },
    })
    cashScanBtn:Hide()
    p._cashScanBtn = cashScanBtn

    local cashMinBtn = makeButton(bar, "MIN: +8%", 72, 22, function()
        if cashOutMinPct == 8 then cashOutMinPct = 15
        elseif cashOutMinPct == 15 then cashOutMinPct = 25
        elseif cashOutMinPct == 25 then cashOutMinPct = 5
        else cashOutMinPct = 8 end
        UI.Refresh()
    end)
    cashMinBtn:SetPoint("RIGHT", cashScanBtn, "LEFT", -4, 0)
    UI.AttachTooltip(cashMinBtn, {
        title = "Minimum Price Spike Filter",
        lines = { "Only shows owned items priced at least this % ABOVE their typical median (cycles +5% / +8% / +15% / +25%)." },
    })
    cashMinBtn:Hide()
    p._cashMinBtn = cashMinBtn

    local infoHit = CreateFrame("Frame", nil, bar)
    infoHit:SetPoint("LEFT", cashModeBtn, "RIGHT", 8, 0)
    infoHit:SetPoint("RIGHT", prevD, "LEFT", -6, 0)
    infoHit:SetHeight(28)
    infoHit:EnableMouse(true)
    local info = infoHit:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    info:SetPoint("LEFT", 0, 0)
    info:SetPoint("RIGHT", 0, 0)
    info:SetJustifyH("LEFT")
    info:SetWordWrap(false)
    info:SetFont(STANDARD_TEXT_FONT, 10, "")
    info:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    info:SetText("SELL TERMINAL")
    UI.AttachTooltip(infoHit, function()
        if sellSubMode == "CASHOUT" then
            GameTooltip:AddLine("Stash Cash-Out (All Alts)", 0.20, 0.83, 0.60)
            GameTooltip:AddLine("Total estimated gold (after 5% AH cut) sitting in your characters' bags & banks on items currently spiked above normal price.", 0.85, 0.90, 0.95, true)
            GameTooltip:AddLine("Click any row's Chart button to inspect its price history before fetching it.", 0.58, 0.68, 0.78, true)
        else
            GameTooltip:AddLine("Future Gains (AH vs NPC Vendor)", 0.22, 0.74, 0.97)
            GameTooltip:AddLine("Extra gold you will earn by auctioning your sellable bag items instead of vendoring them (after the 5% AH cut).", 0.85, 0.90, 0.95, true)
            GameTooltip:AddLine("Tags: [EXP xN] = expired unsold N times · FLOOR = safe min · VENDOR = NPC pays more · DE = disenchant pays more!", 0.58, 0.68, 0.78, true)
        end
    end, "ANCHOR_BOTTOMRIGHT")
    p._infoHit = infoHit
    p._info = info
    p._durLeftAnchor = prevD

    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(780, 1)
    sf:SetScrollChild(content)
    p._scroll = sf
    p._content = content
    p._rows = {}
    p._cashRows = {}

    local emptyLbl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    emptyLbl:SetPoint("CENTER", sf, "CENTER", 0, 0)
    emptyLbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    emptyLbl:Hide()
    p._empty = emptyLbl

    return p
end


local function buildOrdersTab(parent)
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
    summary:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    summary:SetJustifyH("LEFT")
    p._summary = summary
    bar:EnableMouse(true)
    UI.AttachTooltip(bar, {
        title = "Saved auction values",
        lines = { "Total of known saved row values, before fees; values may be bids and snapshots may be stale.",
            "Unknown prices are excluded. QUERY ORDERS refreshes the current character only." },
    })

    local qBtn = makeButton(bar, "QUERY ORDERS", 102, 22, function()
        AM.Ledger.QueryOwnedOrders()
    end)
    qBtn:SetPoint("RIGHT", -6, 0)
    summary:SetPoint("RIGHT", qBtn, "LEFT", -8, 0)
    UI.AttachTooltip(qBtn, {
        title = "Refresh Your Active Auctions",
        lines = { "Queries owned listings for the current character while the Auction House is open.",
            "Other characters' snapshots and market prices may be stale." },
    })

    local sortBar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    sortBar:SetHeight(30)
    sortBar:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -4)
    sortBar:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -4)
    styleBox(sortBar, COLORS.bg, COLORS.border)
    local sortLabel = sortBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sortLabel:SetPoint("LEFT", 8, 0)
    sortLabel:SetText("SORT:")
    p._orderSortBtns = {}
    local sorts = {
        { "DEFAULT", "CHAR / NAME", 90 },
        { "LOW", "TOTAL LOW", 86 },
        { "HIGH", "TOTAL HIGH", 90 },
    }
    local previous = sortLabel
    for _, entry in ipairs(sorts) do
        local key = entry[1]
        local button = makeButton(sortBar, entry[2], entry[3], 22, function()
            ordersSort = key
            if p._scroll and p._scroll.SetVerticalScroll then p._scroll:SetVerticalScroll(0) end
            UI.Refresh()
        end)
        button:SetPoint("LEFT", previous, "RIGHT", 6, 0)
        UI.AttachTooltip(button, {
            title = entry[2],
            lines = { "Sorts by saved total per order row, not unit price.",
                "Unknown totals last; saved values may be stale and can be bids." },
        })
        p._orderSortBtns[key] = button
        previous = button
    end
    local staleLabel = sortBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    staleLabel:SetPoint("LEFT", previous, "RIGHT", 12, 0)
    staleLabel:SetText("SAVED / MAY BE STALE")
    staleLabel:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)

    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", sortBar, "BOTTOMLEFT", 0, -8)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(780, 1)
    sf:SetScrollChild(content)
    p._scroll = sf
    p._content = content
    p._rows = {}

    local emptyLbl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    emptyLbl:SetPoint("TOPLEFT", sf, "TOPLEFT", 12, -16)
    emptyLbl:SetPoint("RIGHT", sf, "RIGHT", -12, 0)
    emptyLbl:SetJustifyH("LEFT")
    emptyLbl:SetWordWrap(true)
    emptyLbl:SetFont(STANDARD_TEXT_FONT, 10, "")
    emptyLbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    emptyLbl:SetText("No saved active orders.\nAt an auctioneer, click QUERY ORDERS to refresh this character's listings.")
    emptyLbl:Hide()
    p._ordersEmpty = emptyLbl

    return p
end


local function buildAnalyticsTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    -- Row 1: Lens buttons + Sort + Noise filter
    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(32)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local lenses = {
        { "COMMODITIES", "COMMODITIES", 94, "Trade Goods, Recipes & Consumables", "Ores, herbs, cloth, leather, enchanting mats, potions, food, and recipes." },
        { "WEAPONS",     "WEAPONS",     72, "Weapons Market", "Swords, axes, maces, bows, staves, wands, and guns listed on the AH." },
        { "ARMOR_TYPE",  "ARMOR TYPE",  84, "Armor by Material", "Grouped by Cloth, Leather, Mail, Plate, and Shields." },
        { "ARMOR_SLOT",  "ARMOR SLOT",  84, "Armor by Equipment Slot", "Grouped by Head, Chest, Legs, Rings, Trinkets, Cloaks, etc." },
    }
    p._lensBtns = {}
    local prevL = nil
    for _, ld in ipairs(lenses) do
        local key, label, bw, tipT, tipD = ld[1], ld[2], ld[3], ld[4], ld[5]
        local lb = makeButton(bar, label, bw, 22, function()
            analyticsLens = key
            analyticsSub = "ALL"
            UI.Refresh()
        end)
        UI.AttachTooltip(lb, { title = tipT, lines = { tipD } }, "ANCHOR_BOTTOMRIGHT")
        if not prevL then
            lb:SetPoint("LEFT", bar, "LEFT", 6, 0)
        else
            lb:SetPoint("LEFT", prevL, "RIGHT", 4, 0)
        end
        p._lensBtns[key] = lb
        prevL = lb
    end

    local filterBtn = makeButton(bar, "2+ LISTINGS", 78, 22, function()
        analyticsMinListings = (analyticsMinListings == 2) and 1 or 2
        UI.Refresh()
    end)
    filterBtn:SetPoint("RIGHT", -6, 0)
    filterBtn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Troll-Listing Filter", 0.22, 0.74, 0.97)
        GameTooltip:AddLine("2+ LISTINGS hides single-seller meme/overpriced buyouts.", 0.85, 0.90, 0.95, true)
        GameTooltip:AddLine("Click to toggle ALL LISTINGS (includes rare 1-of-1 items).", 0.55, 0.65, 0.75, true)
        GameTooltip:Show()
    end)
    filterBtn:SetScript("OnLeave", function(self)
        local c = self._active and COLORS.cyan or COLORS.border
        self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
        GameTooltip:Hide()
    end)
    p._filterBtn = filterBtn

    local sorts = {
        { "MOVERS", "MOVERS", 56, "Sort by Biggest Price Movers", "Items whose current price jumped or crashed the most vs their normal price (SURGE / DRAIN / CRASH)." },
        { "QTY",    "VOL",    36, "Sort by Supply Volume (VOL)", "Total number of units currently listed on the Auction House." },
        { "CAP",    "CAP",    40, "Sort by Market Cap (CAP)", "Total gold value of all listed auctions for that item (Cheapest Price x Total Quantity)." },
        { "PRICE",  "PRICE",  48, "Sort by Highest Price", "Highest current buyout price on the realm first." },
    }
    p._sortBtns = {}
    local prevS = filterBtn
    for _, sd in ipairs(sorts) do
        local key, label, bw, tipT, tipD = sd[1], sd[2], sd[3], sd[4], sd[5]
        local sb = makeButton(bar, label, bw, 22, function()
            analyticsSort = key
            UI.Refresh()
        end)
        sb:SetPoint("RIGHT", prevS, "LEFT", -4, 0)
        UI.AttachTooltip(sb, { title = tipT, lines = { tipD } })
        p._sortBtns[key] = sb
        prevS = sb
    end

    -- Row 2: Dynamic Subcategory chips strip
    local subBar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    subBar:SetHeight(28)
    subBar:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -6)
    subBar:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -6)
    styleBox(subBar, COLORS.bg, COLORS.border)
    p._subBar = subBar
    p._subBtns = {}

    -- Row 3: Summary / Top-4 Subcategory Breakdown Cards
    local sumStrip = CreateFrame("Frame", nil, p)
    sumStrip:SetHeight(50)
    sumStrip:SetPoint("TOPLEFT", subBar, "BOTTOMLEFT", 0, -6)
    sumStrip:SetPoint("TOPRIGHT", subBar, "BOTTOMRIGHT", 0, -6)
    p._cards = {}
    for i = 1, 4 do
        local c = CreateFrame("Frame", nil, sumStrip, "BackdropTemplate")
        c:EnableMouse(true)
        styleBox(c, COLORS.bg, COLORS.border)
        local ct = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ct:SetPoint("TOPLEFT", 7, -5)
        ct:SetFont(STANDARD_TEXT_FONT, 9, "")
        ct:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
        local cv = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cv:SetPoint("TOPLEFT", 7, -19)
        cv:SetPoint("BOTTOMRIGHT", -5, 4)
        cv:SetJustifyH("LEFT")
        cv:SetJustifyV("TOP")
        cv:SetFont(STANDARD_TEXT_FONT, 10, "")
        cv:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        c._title = ct
        c._val = cv
        UI.AttachTooltip(c, function(self)
            local sm = self._subMeta
            if not sm then return end
            GameTooltip:AddLine(tostring(sm.name) .. " — Category Summary", 0.22, 0.74, 0.97)
            GameTooltip:AddDoubleLine("Top Listing:", AM.Core.FormatGold(sm.maxPrice, true), 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
            GameTooltip:AddDoubleLine("Category Market Cap:", AM.Core.FormatGold(sm.totalCap, true), 0.75, 0.82, 0.90, 0.96, 0.62, 0.04)
            GameTooltip:AddDoubleLine("Distinct Items Listed:", tostring(sm.count or 0), 0.75, 0.82, 0.90, 0.89, 0.92, 0.96)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Cap = total gold value of all active AH listings in this category.", 0.55, 0.65, 0.75, true)
        end, "ANCHOR_BOTTOMRIGHT")
        p._cards[i] = c
    end
    local function layoutSum()
        local sw = sumStrip:GetWidth()
        if not sw or sw < 100 then return end
        local cw = (sw - 18) / 4
        for i = 1, 4 do
            p._cards[i]:ClearAllPoints()
            p._cards[i]:SetSize(cw, 50)
            p._cards[i]:SetPoint("TOPLEFT", sumStrip, "TOPLEFT", (i - 1) * (cw + 6), 0)
        end
    end
    sumStrip:SetScript("OnSizeChanged", layoutSum)
    layoutSum()

    -- Row 4: Ranked Items Table
    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", sumStrip, "BOTTOMLEFT", 0, -6)
    sf:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -28, 8)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(780, 1)
    sf:SetScrollChild(content)
    p._scroll = sf
    p._content = content
    p._rows = {}

    local emptyLbl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    emptyLbl:SetPoint("CENTER", sf, "CENTER", 0, 0)
    emptyLbl:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    emptyLbl:Hide()
    p._empty = emptyLbl

    return p
end


local function buildKeepersTab(parent)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetAllPoints(parent)
    styleBox(p, COLORS.panel, COLORS.border)

    -- Top info & Shift-Click / ItemID Lock bar
    local bar = CreateFrame("Frame", nil, p, "BackdropTemplate")
    bar:SetHeight(34)
    bar:SetPoint("TOPLEFT", 8, -8)
    bar:SetPoint("TOPRIGHT", -8, -8)
    styleBox(bar, COLORS.bg, COLORS.border)

    local infoHit = CreateFrame("Frame", nil, bar)
    infoHit:SetPoint("LEFT", 4, 0)
    infoHit:SetSize(490, 28)
    infoHit:EnableMouse(true)
    local info = infoHit:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    info:SetPoint("LEFT", 6, 0)
    info:SetFont(STANDARD_TEXT_FONT, 10, "")
    info:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
    info:SetText("KEEPERS  |cff64748b(Locked from Sell, Mail Dumper, Bank Flood/Worth, Floor & Drop)|r")
    UI.AttachTooltip(infoHit, {
        title = "Keeper Vault Protection",
        lines = {
            "Any item locked here is completely safe across all Azeroth Meteorology tools:",
            "- Hidden from the SELL tab so you never list it by accident.",
            "- Ignored by the Bank Alt Mail Dumper and Bank Flood/Worth alerts.",
            "- Protected from bag floor/drop-cleanup suggestions.",
        },
    }, "ANCHOR_BOTTOMRIGHT")

    local lockBtn = makeButton(bar, "+ Lock", 60, 22, nil)
    lockBtn:SetPoint("RIGHT", -6, 0)
    UI.AttachTooltip(lockBtn, {
        title = "Lock Item as Keeper",
        lines = { "Shift-Click an item into the box (or type its ItemID) and click + Lock to protect it." },
    })

    local eb = CreateFrame("EditBox", nil, bar, "BackdropTemplate")
    eb:SetSize(170, 22)
    eb:SetPoint("RIGHT", lockBtn, "LEFT", -6, 0)
    eb:SetAutoFocus(false)
    eb:SetFont(STANDARD_TEXT_FONT, 10, "")
    eb:SetTextInsets(6, 6, 0, 0)
    eb:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    styleBox(eb, COLORS.panel, COLORS.border)
    local ph = eb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ph:SetPoint("LEFT", 6, 0)
    ph:SetFont(STANDARD_TEXT_FONT, 9, "")
    ph:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 0.7)
    ph:SetText("ItemID or Shift-Click...")
    eb:SetScript("OnTextChanged", function(self) ph:SetShown((self:GetText() or "") == "") end)
    local function doAddLock()
        local id = AM.Core.ParseItemID(eb:GetText())
        if id then
            if type(AM.settings.ignoredSell) ~= "table" then AM.settings.ignoredSell = {} end
            AM.settings.ignoredSell[id] = true
            eb:SetText("")
            eb:ClearFocus()
            AM.Notify("SELL_REFRESH")
        else
            print("|cff38bdf8[Azeroth Meteorology]|r Enter an ItemID or Shift-Click an item link to lock it.")
        end
    end
    eb:SetScript("OnEnterPressed", doAddLock)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    lockBtn:SetScript("OnClick", doAddLock)
    p._editBox = eb

    -- Two-column split: Left = Locked Keepers, Right = Quick-Lock from Bags & Bank
    local left = CreateFrame("Frame", nil, p, "BackdropTemplate")
    styleBox(left, COLORS.bg, COLORS.border)
    local lHdr = left:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    lHdr:SetPoint("TOPLEFT", 8, -7)
    lHdr:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    lHdr:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
    lHdr:SetText("LOCKED KEEPERS (PROTECTED)")
    local lsf = CreateFrame("ScrollFrame", nil, left, "UIPanelScrollFrameTemplate")
    lsf:SetPoint("TOPLEFT", 4, -26)
    lsf:SetPoint("BOTTOMRIGHT", -24, 6)
    local lContent = CreateFrame("Frame", nil, lsf)
    lContent:SetSize(340, 1)
    lsf:SetScrollChild(lContent)
    p._left = left
    p._lHdr = lHdr
    p._lScroll = lsf
    p._lContent = lContent
    p._lRows = {}

    local right = CreateFrame("Frame", nil, p, "BackdropTemplate")
    styleBox(right, COLORS.bg, COLORS.border)
    local rHdr = right:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    rHdr:SetPoint("TOPLEFT", 8, -7)
    rHdr:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    rHdr:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
    rHdr:SetText("YOUR BAGS & BANK (CLICK TO LOCK)")
    local rsf = CreateFrame("ScrollFrame", nil, right, "UIPanelScrollFrameTemplate")
    rsf:SetPoint("TOPLEFT", 4, -26)
    rsf:SetPoint("BOTTOMRIGHT", -24, 6)
    local rContent = CreateFrame("Frame", nil, rsf)
    rContent:SetSize(340, 1)
    rsf:SetScrollChild(rContent)
    p._right = right
    p._rScroll = rsf
    p._rContent = rContent
    p._rRows = {}

    local function layoutCols()
        local pw = p:GetWidth()
        if not pw or pw < 200 then return end
        local cw = math.floor((pw - 24) / 2)
        left:ClearAllPoints()
        left:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
        left:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 8, 8)
        left:SetWidth(cw)
        right:ClearAllPoints()
        right:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -8)
        right:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -8, 8)
        right:SetWidth(cw)
    end
    p:SetScript("OnSizeChanged", layoutCols)
    layoutCols()

    return p
end


local function onSellIgnClick(self)
    local item = self._item
    if item then AM.Core.ToggleIgnoreSell(item.id) end
end

local function onSellListClick(self)
    local item = self._item
    local ev = self._ev
    if not item or not ev then return end
    if not ev.listPrice then
        AM.Scanner.ScanSingle(item.id)
        return
    end
    local _, msg = AM.Core.PostBagItem(item, ev.listPrice, self._dur or 2)
    print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
end

local function onSellListStackClick(self)
    local item = self._item
    local ev = self._ev
    if not item or not ev then return end
    if not ev.listPrice then
        AM.Scanner.ScanSingle(item.id)
        return
    end
    local stackQty = math.max(1, math.min(item.totalQty or 1, item.maxStack or 1))
    local _, msg = AM.Core.PostBagItem(item, ev.listPrice, self._dur or 2, stackQty)
    print("|cff38bdf8[Azeroth Meteorology]|r " .. tostring(msg))
end

local function onOrderCancelClick(self)
    if self._auctionID then
        AM.Ledger.CancelOrder(self._auctionID)
    end
end

local function onAnalyticsSubClick(self)
    if self._subName then
        analyticsSub = self._subName
        UI.Refresh()
    end
end

local function onAnalyticsTrackClick(self)
    local id = self._itemID
    if not id then return end
    if AM.Core.GetWatchlist()[id] then
        state.selectedKey = id
        state.activeTab = "MARKET"
        UI.Refresh()
    else
        AM.Core.AddWatchItem(id)
        UI.Refresh()
    end
end

local function onKeeperToggleClick(self)
    if self._itemID then
        AM.Core.ToggleIgnoreSell(self._itemID)
    end
end

local function onCashOutChartClick(self)
    local id = self._itemID
    if not id then return end
    if AM.Core and AM.Core.SeedHistoryFromRealmStats then
        AM.Core.SeedHistoryFromRealmStats(id)
    end
    state.selectedKey = id
    state.marketLens = "SELL"
    state.activeTab = "MARKET"
    UI.Refresh()
end

local function refreshSell(p)
    local cashOps, cashTotal = {}, 0
    if AM.Ledger and AM.Ledger.GetCashOutOpportunities then
        cashOps, cashTotal = AM.Ledger.GetCashOutOpportunities(cashOutMinPct)
    end

    local isCash = (sellSubMode == "CASHOUT")
    if p._bagsModeBtn then p._bagsModeBtn:SetActive(not isCash) end
    if p._cashModeBtn then
        p._cashModeBtn:SetActive(isCash)
        p._cashModeBtn._label:SetText(#cashOps > 0 and ("CASH OUT (" .. #cashOps .. ")") or "CASH OUT")
        if #cashOps > 0 and not isCash then
            p._cashModeBtn:SetBackdropBorderColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 0.9)
            p._cashModeBtn._label:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
        end
    end

    if p._scanBagsBtn then p._scanBagsBtn:SetShown(not isCash) end
    if p._baitBtn then p._baitBtn:SetShown(not isCash) end
    if p._floorBtn then p._floorBtn:SetShown(not isCash) end
    if p._hidBtn then p._hidBtn:SetShown(not isCash) end
    if p._durBtns then
        for _, b in pairs(p._durBtns) do b:SetShown(not isCash) end
    end
    if p._cashScanBtn then p._cashScanBtn:SetShown(isCash) end
    if p._cashMinBtn then
        p._cashMinBtn:SetShown(isCash)
        p._cashMinBtn._label:SetText("MIN: +" .. tostring(cashOutMinPct) .. "%")
    end

    if p._infoHit then
        p._infoHit:ClearAllPoints()
        p._infoHit:SetPoint("LEFT", p._cashModeBtn, "RIGHT", 8, 0)
        if isCash and p._cashMinBtn then
            p._infoHit:SetPoint("RIGHT", p._cashMinBtn, "LEFT", -8, 0)
        elseif p._durLeftAnchor then
            p._infoHit:SetPoint("RIGHT", p._durLeftAnchor, "LEFT", -6, 0)
        end
    end

    local rowW = math.max(660, (p._scroll:GetWidth() or 760) - 6)
    p._content:SetWidth(rowW)

    if isCash then
        for _, r in ipairs(p._rows) do r:Hide() end
        if p._cashRows then
            for _, r in ipairs(p._cashRows) do r:Hide() end
        end

        if #cashOps == 0 then
            if p._info then
                p._info:SetText("STASH CASH-OUT: |cff64748bNo items spiked >= +" .. tostring(cashOutMinPct) .. "% across your alts right now|r")
            end
            if p._empty then
                p._empty:SetText("Nothing across your characters' bags & banks is spiked >= +" .. tostring(cashOutMinPct) .. "% above typical right now.\nRun FULL AH / SCAN STASH after market moves, or click MIN to lower the threshold.")
                p._empty:Show()
            end
            p._content:SetHeight(1)
            return
        end

        if p._empty then p._empty:Hide() end
        if p._info then
            p._info:SetText(string.format("STASH CASH-OUT: |cff34d399+%s|r net across all alts  |cff64748b(%d spiked item%s >= +%d%%)|r",
                AM.Core.FormatGold(cashTotal, true), #cashOps, #cashOps == 1 and "" or "s", cashOutMinPct))
        end

        for i, co in ipairs(cashOps) do
            local r = p._cashRows[i]
            if not r then
                r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
                r:SetHeight(40)
                r._ico = r:CreateTexture(nil, "ARTWORK")
                r._ico:SetSize(24, 24)
                r._ico:SetPoint("LEFT", 6, 0)
                r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._name:SetPoint("TOPLEFT", r._ico, "TOPRIGHT", 8, -2)
                r._name:SetPoint("RIGHT", r, "RIGHT", -310, 0)
                r._name:SetJustifyH("LEFT")
                r._name:SetWordWrap(false)
                r._name:SetFont(STANDARD_TEXT_FONT, 11, "")
                r._where = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._where:SetPoint("BOTTOMLEFT", r._ico, "BOTTOMRIGHT", 8, 2)
                r._where:SetPoint("RIGHT", r, "RIGHT", -310, 0)
                r._where:SetJustifyH("LEFT")
                r._where:SetWordWrap(false)
                r._where:SetFont(STANDARD_TEXT_FONT, 9, "")
                r._where:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
                r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._price:SetPoint("RIGHT", r, "RIGHT", -204, 0)
                r._price:SetFont(STANDARD_TEXT_FONT, 10, "")
                r._spike = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._spike:SetPoint("RIGHT", r, "RIGHT", -142, 0)
                r._spike:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
                r._net = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r._net:SetPoint("RIGHT", r, "RIGHT", -68, 0)
                r._net:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
                r._chartBtn = makeButton(r, "Chart", 54, 22, onCashOutChartClick)
                r._chartBtn:SetPoint("RIGHT", -6, 0)
                UI.AttachTooltip(r._chartBtn, {
                    title = "Inspect Price Chart",
                    lines = { "Opens this item in the MARKET tab (Sell Lens) so you can inspect the spike before fetching it." },
                })
                r:EnableMouse(true)
                r:SetScript("OnEnter", function(self)
                    local d = self._cashData
                    if not d then return end
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    if d.id and GameTooltip.SetItemByID then
                        GameTooltip:SetItemByID(d.id)
                        GameTooltip:AddLine(" ")
                    else
                        GameTooltip:AddLine(tostring(d.name), 0.20, 0.83, 0.60)
                    end
                    GameTooltip:AddLine("Stash Cash-Out Breakdown:", 0.20, 0.83, 0.60)
                    GameTooltip:AddDoubleLine("Where to Fetch:", d.whereText or "", 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
                    GameTooltip:AddDoubleLine("Live AH vs Typical:", string.format("%s vs %s (+%.0f%%)",
                        AM.Core.FormatGold(d.curMin, true), AM.Core.FormatGold(d.median, true), d.deltaPct or 0),
                        0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
                    GameTooltip:AddDoubleLine("Est. Net Cash-Out (after 5%):", "+" .. AM.Core.FormatGold(d.netTotal, true),
                        0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
                    if d.bonusTotal and d.bonusTotal > 0 then
                        GameTooltip:AddDoubleLine("Extra Profit vs Selling at Typical:", "+" .. AM.Core.FormatGold(d.bonusTotal, true),
                            0.75, 0.82, 0.90, 1.00, 0.84, 0.00)
                    end
                    GameTooltip:Show()
                end)
                r:SetScript("OnLeave", UI.HideTooltip)
                p._cashRows[i] = r
            end

            r:SetWidth(rowW)
            local borderCol = (co.deltaPct and co.deltaPct >= 25) and COLORS.emerald or COLORS.cyan
            styleBox(r, COLORS.bg, borderCol)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 43)
            r._cashData = co
            r._ico:SetTexture(co.icon)
            local inBagsTag = (co.onCurrentBags and co.onCurrentBags > 0) and "  |cff34d399[IN BAGS]|r" or ""
            local frontStr = (co.frontTag == "SURGE" or co.frontTag == "DRAIN") and ("  |cfff59e0b[" .. co.frontTag .. "]|r") or ""
            r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
            r._name:SetText(string.format("%s  |cff64748bx%s|r%s%s", co.name, AM.Core.FormatQty(co.totalQty), inBagsTag, frontStr))
            r._where:SetText("Fetch: " .. (co.whereText or ""))
            r._price:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._price:SetText(AM.Core.FormatGold(co.curMin, true) .. " vs " .. AM.Core.FormatGold(co.median, true))
            r._spike:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            r._spike:SetText(string.format("^ +%.0f%%", co.deltaPct or 0))
            r._net:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            r._net:SetText("+" .. AM.Core.FormatGold(co.netTotal, true))
            r._chartBtn._itemID = co.id
            r:Show()
        end
        p._content:SetHeight(math.max(1, #cashOps * 43))
        return
    end

    if p._cashRows then
        for _, r in ipairs(p._cashRows) do r:Hide() end
    end
    if p._empty then p._empty:Hide() end

    local dur = AM.settings.sellDuration or 2
    local skipBait = AM.settings.skipBait and true or false
    local minFloorPct = AM.settings.minFloorPct or 0
    local ignored = AM.settings.ignoredSell or {}
    p._baitBtn._label:SetText(skipBait and "SKIP BAIT: ON" or "SKIP BAIT: OFF")
    p._baitBtn:SetActive(skipBait)
    p._floorBtn._label:SetText(minFloorPct > 0 and ("FLOOR: " .. minFloorPct .. "%") or "FLOOR: OFF")
    p._floorBtn:SetActive(minFloorPct > 0)
    for d, b in pairs(p._durBtns) do b:SetActive(d == dur) end

    local allItems = AM.Core.GetSellableBagItems()
    local items = {}
    local hiddenCount = 0
    for _, it in ipairs(allItems) do
        if ignored[it.id] then
            hiddenCount = hiddenCount + 1
            if showIgnoredSell then table.insert(items, it) end
        else
            table.insert(items, it)
        end
    end
    p._hidBtn._label:SetText("HIDDEN: " .. hiddenCount)
    p._hidBtn:SetActive(showIgnoredSell)
    if AM.Logistics and AM.Logistics.GetBagFutureGains and p._info then
        local g = AM.Logistics.GetBagFutureGains()
        p._info:SetText("GAINS: |cff34d399+" .. AM.Core.FormatGold(g.total, true) .. "|r |cff64748b(AH " .. AM.Core.FormatGold(g.ahTotal, true) .. " · NPC " .. AM.Core.FormatGold(g.vendorTotal, true) .. ")|r")
    end

    -- Pre-evaluate and sort: highest % above median at top -> CAL -> depressed -> VENDOR FLOOR -> hidden
    local evalRows = {}
    for _, item in ipairs(items) do
        local isIgn = ignored[item.id] and true or false
        local hist = AM.Core.GetHistory(item.id)
        local an = AM.Stats.Analyze(hist, AM.settings.horizonDays or 14, AM.settings.minSamples or 5)
        local ev = AM.Stats.EvaluateSell(item, an, skipBait, minFloorPct)
        local tier, score = 2, (ev.listPrice or 0)
        if isIgn then
            tier, score = 5, (ev.deltaPct or -9999)
        elseif ev.vendorFloor then
            tier, score = 4, (ev.deltaPct or -9999)
        elseif ev.deltaPct ~= nil then
            if ev.deltaPct >= 0 then
                tier, score = 1, ev.deltaPct
            else
                tier, score = 3, ev.deltaPct
            end
        end
        table.insert(evalRows, { item = item, ev = ev, isIgn = isIgn, tier = tier, score = score })
    end
    table.sort(evalRows, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.score ~= b.score then return a.score > b.score end
        return (a.item.name or ""):lower() < (b.item.name or ""):lower()
    end)

    for _, r in ipairs(p._rows) do r:Hide() end
    for i, rowData in ipairs(evalRows) do
        local item, ev, isIgn = rowData.item, rowData.ev, rowData.isIgn
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetHeight(34)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(22, 22)
            r._ico:SetPoint("LEFT", 6, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetJustifyH("LEFT")
            r._name:SetWordWrap(false)
            r._name:SetFont(STANDARD_TEXT_FONT, 11, "")
            r._qty = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._qty:SetPoint("RIGHT", r, "RIGHT", -398, 0)
            r._qty:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._qty:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._name:SetPoint("RIGHT", r._qty, "LEFT", -8, 0)
            r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._price:SetPoint("RIGHT", r, "RIGHT", -312, 0)
            r._price:SetFont(STANDARD_TEXT_FONT, 11, "")
            r._trend = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._trend:SetPoint("RIGHT", r, "RIGHT", -232, 0)
            r._trend:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
            r._guard = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._guard:SetPoint("RIGHT", r, "RIGHT", -180, 0)
            r._guard:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
            r._ignBtn = makeButton(r, "×", 20, 22, onSellIgnClick)
            r._ignBtn:SetPoint("RIGHT", -6, 0)
            UI.AttachTooltip(r._ignBtn, function(self)
                local isHidden = self._isIgnored
                GameTooltip:AddLine(isHidden and "Unhide & Unlock Item" or "Hide from Sell (Lock as Keeper)", 0.22, 0.74, 0.97)
                GameTooltip:AddLine(isHidden
                    and "Restores this item to your Sell tab and removes it from Keepers."
                    or "Hides this item from Sell and locks it in KEEPERS so you never list it by mistake.", 0.85, 0.90, 0.95, true)
            end)
            r._listBtn = makeButton(r, "List All", 56, 22, onSellListClick)
            r._listBtn:SetPoint("RIGHT", r._ignBtn, "LEFT", -4, 0)
            r._listBtn._label:SetFont(STANDARD_TEXT_FONT, 9, "")
            UI.AttachTooltip(r._listBtn, function(self)
                local ev = self._ev
                local item = self._item
                if not ev or not item then return end
                if not ev.listPrice then
                    GameTooltip:AddLine("Scan Item Price", 0.22, 0.74, 0.97)
                    GameTooltip:AddLine("No AH price cached yet. Click at the AH to scan it before listing.", 0.85, 0.90, 0.95, true)
                elseif ev.shouldDE then
                    GameTooltip:AddLine("Disenchant Pays More! (DE)", 0.85, 0.27, 0.94)
                    GameTooltip:AddLine("Disenchanting this item is worth more than listing it on the AH. Click only if you still want to list it.", 0.85, 0.90, 0.95, true)
                elseif ev.vendorFloor then
                    GameTooltip:AddLine("NPC Vendor Pays More! (VENDOR)", 0.96, 0.36, 0.36)
                    GameTooltip:AddLine("After the 5% AH cut and deposit fee, selling to an NPC vendor nets more gold than listing on the AH.", 0.85, 0.90, 0.95, true)
                elseif ev.belowFloor then
                    GameTooltip:AddLine("Protected by Floor Guard (FLOOR)", 0.96, 0.62, 0.04)
                    GameTooltip:AddLine("Current AH is crashed below your Floor %. Listing all x" .. tostring(item.totalQty or 1) .. " at your safe floor price instead of dumping.", 0.85, 0.90, 0.95, true)
                elseif ev.isBait then
                    GameTooltip:AddLine("Bait Listing Skipped (BAIT)", 0.96, 0.62, 0.04)
                    GameTooltip:AddLine("Ignored a cheap trap auction and priced safely against the real market wall.", 0.85, 0.90, 0.95, true)
                else
                    GameTooltip:AddLine("List All on AH (x" .. tostring(item.totalQty or 1) .. ")", 0.20, 0.83, 0.60)
                    GameTooltip:AddLine("Posts all x" .. tostring(item.totalQty or 1) .. " in your bags at " .. AM.Core.FormatGold(ev.listPrice) .. " each for your chosen duration.", 0.85, 0.90, 0.95, true)
                end
            end)
            r._stackBtn = makeButton(r, "List Stack", 84, 22, onSellListStackClick)
            r._stackBtn:SetPoint("RIGHT", r._listBtn, "LEFT", -4, 0)
            r._stackBtn._label:SetFont(STANDARD_TEXT_FONT, 9, "")
            UI.AttachTooltip(r._stackBtn, function(self)
                local ev = self._ev
                local item = self._item
                if not ev or not item or not ev.listPrice then return end
                local ms = item.maxStack or 1
                local qty = math.max(1, math.min(item.totalQty or 1, ms))
                GameTooltip:AddLine("List 1 Stack on AH (x" .. tostring(qty) .. ")", 0.22, 0.74, 0.97)
                GameTooltip:AddLine(string.format("Posts %d %s (stack size x%d) at %s each — keeping the rest in your bags.",
                    qty, item.name or "item", ms, AM.Core.FormatGold(ev.listPrice)), 0.85, 0.90, 0.95, true)
            end)
            r:EnableMouse(true)
            r:SetScript("OnEnter", UI.ShowItemTooltip)
            r:SetScript("OnLeave", UI.HideTooltip)
            p._rows[i] = r
        end

        r:SetWidth(rowW)
        styleBox(r, COLORS.bg, isIgn and COLORS.amber or COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 37)
        r._tooltipItemID = item.id
        r._ico:SetTexture(item.icon)
        local expCount = (AM.Ledger and AM.Ledger.GetExpiredCount) and AM.Ledger.GetExpiredCount(item.name) or 0
        local expTag = ""
        if expCount > 0 then
            local ec = (expCount >= 3) and "|cfff87171" or "|cfff59e0b"
            expTag = "  " .. ec .. "[EXP x" .. expCount .. "]|r"
        end
        local deTag = ""
        if ev.shouldDE and ev.deInfo and ev.deInfo.netEV then
            deTag = "  |cffd946ef[DE ~" .. AM.Core.FormatGold(ev.deInfo.netEV, true) .. "]|r"
        end
        r._name:SetTextColor(isIgn and COLORS.muted[1] or COLORS.text[1], isIgn and COLORS.muted[2] or COLORS.text[2], isIgn and COLORS.muted[3] or COLORS.text[3], 1)
        r._name:SetText((isIgn and (item.name .. " |cff64748b(hidden)|r") or item.name) .. deTag .. expTag)
        r._qty:SetText("x" .. item.totalQty)
        r._price:SetTextColor(ev.belowFloor and COLORS.amber[1] or COLORS.cyan[1], ev.belowFloor and COLORS.amber[2] or COLORS.cyan[2], ev.belowFloor and COLORS.amber[3] or COLORS.cyan[3], 1)
        r._price:SetText(ev.listPrice and AM.Core.FormatGold(ev.listPrice) or "-- (scan)")
        r._trend:SetTextColor(ev.trendColor[1], ev.trendColor[2], ev.trendColor[3], 1)
        r._trend:SetText(ev.trendIcon .. " " .. ev.trendText)

        local canList = ev.listPrice ~= nil
        local listActive = false
        if ev.shouldDE then
            r._guard:SetTextColor(0.85, 0.27, 0.94, 1)
            r._guard:SetText("DE")
            r._listBtn._label:SetText(canList and "List All" or "Scan")
            r._listBtn:SetActive(false)
        elseif ev.vendorFloor then
            r._guard:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            r._guard:SetText("VENDOR")
            r._listBtn._label:SetText("Vendor?")
            r._listBtn:SetActive(false)
        elseif ev.belowFloor then
            r._guard:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            r._guard:SetText("FLOOR")
            r._listBtn._label:SetText("List All")
            r._listBtn:SetActive(true)
            listActive = true
        elseif ev.isBait then
            r._guard:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            r._guard:SetText("BAIT")
            r._listBtn._label:SetText("List All")
            r._listBtn:SetActive(true)
            listActive = true
        else
            r._guard:SetText("")
            r._listBtn._label:SetText(canList and "List All" or "Scan")
            r._listBtn:SetActive(canList)
            listActive = canList
        end

        local ms = item.maxStack or 1
        if item.isCommodity and ms > 1 and canList then
            r._stackBtn._label:SetText("List Stack x" .. ms)
            r._stackBtn:SetActive(listActive and (item.totalQty or 0) > ms)
            r._stackBtn._item = item
            r._stackBtn._ev = ev
            r._stackBtn._dur = dur
            r._stackBtn:Show()
        else
            r._stackBtn:Hide()
        end

        r._ignBtn._label:SetText(isIgn and "+" or "×")
        r._ignBtn._item = item
        r._ignBtn._isIgnored = isIgn
        r._listBtn._item = item
        r._listBtn._ev = ev
        r._listBtn._dur = dur
        r:Show()
    end
    p._content:SetHeight(math.max(1, #evalRows * 37))
end


local function refreshOrders(p)
    local source = AM.Ledger.GetAllOwnedOrders()
    local ranked = {}
    for i, order in ipairs(source) do ranked[i] = { order = order, index = i, value = orderValue(order) } end
    if ordersSort ~= "DEFAULT" then
        table.sort(ranked, function(a, b)
            if a.value == nil then
                if b.value ~= nil then return false end
                return a.index < b.index
            end
            if b.value == nil then return true end
            if a.value == b.value then return a.index < b.index end
            if ordersSort == "LOW" then return a.value < b.value end
            return a.value > b.value
        end)
    end
    for key, button in pairs(p._orderSortBtns) do button:SetActive(key == ordersSort) end
    p._ordersEmpty:SetShown(#ranked == 0)
    local curChar = AM.Ledger.GetCharKey()
    local ahOpen = AM.Scanner.GetStatus().ahOpen
    local totalVal, unknown = 0, 0
    for _, row in ipairs(ranked) do
        if row.value then totalVal = totalVal + row.value else unknown = unknown + 1 end
    end
    p._summary:SetText(string.format("SAVED ORDERS: %d   ·   VALUES*: %s%s", #ranked, AM.Core.FormatGold(totalVal),
        unknown > 0 and (" + " .. unknown .. " unknown") or ""))

    local rowW = math.max(660, (p._scroll and p._scroll:GetWidth() or 780) - 6)
    p._content:SetWidth(rowW)

    for _, r in ipairs(p._rows) do r:Hide() end
    for i, rankedOrder in ipairs(ranked) do
        local o = rankedOrder.order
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
            r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._price:SetPoint("RIGHT", -200, 0)
            r._price:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._name:SetPoint("RIGHT", r._price, "LEFT", -8, 0)
            r._name:SetJustifyH("LEFT")
            r._status = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._status:SetPoint("RIGHT", -84, 0)
            r._status:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
            r._cancel = makeButton(r, "Cancel", 64, 20, onOrderCancelClick)
            r._cancel:SetPoint("RIGHT", -6, 0)
            r:EnableMouse(true)
            r:SetScript("OnEnter", function(self)
                local ord = self._orderData
                if not ord then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(tostring(ord.name or "Order") .. " x" .. tostring(ord.qty or 1), 0.22, 0.74, 0.97)
                GameTooltip:AddDoubleLine("Posted By:", tostring(ord.char or "?"), 0.75, 0.82, 0.90, 0.89, 0.92, 0.96)
                local unit = type(ord.unitPrice) == "number" and ord.unitPrice > 0 and ord.unitPrice < math.huge and ord.unitPrice or nil
                local total = orderValue(ord)
                GameTooltip:AddDoubleLine("Saved " .. orderPriceKind(ord) .. " / unit:", unit and AM.Core.FormatGold(unit) or "Unknown", 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
                GameTooltip:AddDoubleLine("Saved total for row:", total and AM.Core.FormatGold(total) or "Unknown", 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
                GameTooltip:AddLine("Saved snapshot; may be stale. Not guaranteed proceeds.", 0.58, 0.64, 0.72, true)
                if type(ord.t) == "number" and ord.t > 0 then
                    GameTooltip:AddDoubleLine("Captured:", date("%Y-%m-%d %H:%M", ord.t), 0.75, 0.82, 0.90, 0.89, 0.92, 0.96)
                else
                    GameTooltip:AddLine("Capture time unknown.", 0.58, 0.64, 0.72)
                end
                if ord.priceKind ~= "buyout" or not unit then
                    GameTooltip:AddLine("Buyout comparison unavailable for this saved price.", 0.58, 0.64, 0.72, true)
                elseif self._mktMin and self._mktMin < unit then
                    GameTooltip:AddDoubleLine("Known Market Minimum:", AM.Core.FormatGold(self._mktMin), 0.75, 0.82, 0.90, 0.96, 0.36, 0.36)
                    GameTooltip:AddLine("UNDERCUT: A lower price was recorded; it may be stale.", 0.96, 0.36, 0.36, true)
                elseif self._mktMin then
                    GameTooltip:AddLine("TOP: No lower known price; market data may be stale.", 0.20, 0.83, 0.60, true)
                else
                    GameTooltip:AddLine("UNSCANNED: Run SCAN AH or FULL AH to check if you are still cheapest.", 0.58, 0.64, 0.72, true)
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", UI.HideTooltip)
            p._rows[i] = r
        end
        r:SetSize(rowW, 30)
        styleBox(r, COLORS.bg, COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 32)
        r._ico:SetTexture(o.icon)
        r._name:SetText(string.format("[%s]  %s  |cff64748bx%d|r", o.char or "?", o.name or "?", o.qty or 1))
        local totalLabel = o.priceKind == "buyout" and "Buyout total: "
            or (o.priceKind == "bid" and "Bid total: " or "Saved total?: ")
        r._price:SetText(totalLabel .. (rankedOrder.value and AM.Core.FormatGold(rankedOrder.value) or "?"))

        local mktMin = AM.Core.GetBestKnownPrice(o.itemID)
        local unit = type(o.unitPrice) == "number" and o.unitPrice > 0 and o.unitPrice < math.huge and o.unitPrice or nil
        if not unit or o.priceKind ~= "buyout" then mktMin = nil end
        r._orderData = o
        r._mktMin = mktMin
        if not unit or o.priceKind ~= "buyout" then
            r._status:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._status:SetText("PRICE ?")
        elseif mktMin and mktMin < unit then
            r._status:SetTextColor(COLORS.crimson[1], COLORS.crimson[2], COLORS.crimson[3], 1)
            r._status:SetText("UNDERCUT (" .. AM.Core.FormatGold(mktMin, true) .. ")")
        elseif mktMin then
            r._status:SetTextColor(COLORS.emerald[1], COLORS.emerald[2], COLORS.emerald[3], 1)
            r._status:SetText("TOP")
        else
            r._status:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._status:SetText("UNSCANNED")
        end

        local canCancel = ahOpen and (o.char == curChar) and o.auctionID
        r._cancel._auctionID = o.auctionID
        r._cancel:SetShown(canCancel and true or false)
        r:Show()
    end
    p._content:SetHeight(math.max(1, #ranked * 32))
end


local function refreshAnalytics(p)
    for k, b in pairs(p._lensBtns) do b:SetActive(k == analyticsLens) end
    for k, b in pairs(p._sortBtns) do b:SetActive(k == analyticsSort) end
    p._filterBtn._label:SetText(analyticsMinListings == 2 and "2+ LISTINGS" or "ALL LISTINGS")
    p._filterBtn:SetActive(analyticsMinListings == 2)

    local data = AM.Stats.BuildAnalytics(AM.region.realmLatest, analyticsLens, analyticsSub, analyticsSort, analyticsMinListings, AM.region.realmStats)

    -- Rebuild subcategory filter chips (ALL + top 7 subcategories that fit cleanly)
    for _, b in ipairs(p._subBtns) do b:Hide() end
    local chipNames = { "ALL" }
    for i = 1, math.min(#data.subcats, 7) do
        table.insert(chipNames, data.subcats[i].name)
    end
    local xOff = 6
    local maxW = (p._subBar:GetWidth() or 820) - 8
    for i, cname in ipairs(chipNames) do
        local b = p._subBtns[i]
        if not b then
            b = makeButton(p._subBar, cname, 70, 20, onAnalyticsSubClick)
            p._subBtns[i] = b
        end
        local short = (#cname > 14) and (cname:sub(1, 13) .. ".") or cname
        b._label:SetText(short)
        local bw = math.max(38, math.min(108, (b._label:GetStringWidth() or 40) + 14))
        if xOff + bw > maxW then break end
        b:SetSize(bw, 20)
        b:ClearAllPoints()
        b:SetPoint("LEFT", p._subBar, "LEFT", xOff, 0)
        b:SetActive(analyticsSub == cname)
        b._subName = cname
        b:Show()
        xOff = xOff + bw + 4
    end

    -- Top 4 subcategory summary cards
    for i = 1, 4 do
        local c = p._cards[i]
        local sm = data.subcats[i]
        c._subMeta = sm
        if sm then
            c._title:SetText(string.upper(sm.name))
            c._val:SetText(string.format("Top: %s\nCap: %s (%d)",
                AM.Core.FormatGold(sm.maxPrice, true),
                AM.Core.FormatGold(sm.totalCap, true),
                sm.count))
        else
            c._title:SetText("--")
            c._val:SetText("")
        end
    end

    -- Ranked rows
    for _, r in ipairs(p._rows) do r:Hide() end
    if #data.items == 0 then
        if data.totalScanned == 0 then
            p._empty:SetText("NO FULL-AH DATA YET\nClick 'FULL AH' at the Auction House to index the realm economy.")
        else
            p._empty:SetText("No matching items in this category.\nTry switching to ALL LISTINGS or another subcategory.")
        end
        p._empty:Show()
        p._content:SetHeight(1)
        return
    end
    p._empty:Hide()

    local rowW = math.max(660, (p._scroll:GetWidth() or 760) - 6)
    p._content:SetWidth(rowW)

    for i, item in ipairs(data.items) do
        local r = p._rows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._content, "BackdropTemplate")
            r:SetHeight(30)
            r._rank = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._rank:SetPoint("LEFT", 6, 0)
            r._rank:SetWidth(24)
            r._rank:SetJustifyH("RIGHT")
            r._rank:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._rank:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(20, 20)
            r._ico:SetPoint("LEFT", r._rank, "RIGHT", 6, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 8, 0)
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._sub = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._sub:SetPoint("RIGHT", r, "RIGHT", -330, 0)
            r._sub:SetFont(STANDARD_TEXT_FONT, 9, "")
            r._sub:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
            r._price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._price:SetPoint("RIGHT", r, "RIGHT", -220, 0)
            r._price:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
            r._price:SetTextColor(COLORS.cyan[1], COLORS.cyan[2], COLORS.cyan[3], 1)
            r._cap = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._cap:SetPoint("RIGHT", r, "RIGHT", -84, 0)
            r._cap:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._cap:SetTextColor(COLORS.amber[1], COLORS.amber[2], COLORS.amber[3], 1)
            r._track = makeButton(r, "+ Track", 64, 20, onAnalyticsTrackClick)
            r._track:SetPoint("RIGHT", -6, 0)
            UI.AttachTooltip(r._track, {
                title = "Watchlist Tracker",
                lines = { "Adds this item to your Market Watchlist (or jumps straight to its price chart if already tracked)." },
            })
            r:EnableMouse(true)
            r:SetScript("OnEnter", UI.ShowItemTooltip)
            r:SetScript("OnLeave", UI.HideTooltip)
            p._rows[i] = r
        end

        local tracked = AM.Core.GetWatchlist()[item.id] ~= nil
        r:SetWidth(rowW)
        styleBox(r, COLORS.bg, COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 32)
        r._rank:SetText("#" .. i)
        r._tooltipItemID = item.id
        r._ico:SetTexture(item.icon)
        r._name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
        r._name:SetText(item.name)
        local frontStr = ""
        if item.frontTag and item.frontTag ~= "STEADY" then
            local fc = (item.frontTag == "SURGE") and "|cff34d399" or ((item.frontTag == "DRAIN") and "|cff38bdf8" or "|cfff87171")
            frontStr = " · " .. fc .. item.frontTag .. "|r"
        elseif item.priceDeltaPct and math.abs(item.priceDeltaPct) >= 5 then
            local fc = item.priceDeltaPct > 0 and "|cff34d399" or "|cfff87171"
            frontStr = string.format(" · %s%+.0f%%|r", fc, item.priceDeltaPct)
        end
        r._sub:SetText(item.sub .. " · x" .. AM.Core.FormatQty(item.qty) .. frontStr)
        r._price:SetText(AM.Core.FormatGold(item.min))
        r._cap:SetText("Cap " .. AM.Core.FormatGold(item.cap, true))
        r._track._label:SetText(tracked and "Tracked" or "+ Track")
        r._track:SetActive(tracked)
        r._track._itemID = item.id
        r:Show()
    end
    p._content:SetHeight(math.max(1, #data.items * 32))
end


local function refreshKeepers(p)
    local ignored = (AM.settings and AM.settings.ignoredSell) or {}
    local isUtil = AM.Logistics and AM.Logistics.IsProtectedUtilityItem

    -- 1. Build Locked Keepers list
    local lockedList = {}
    for itemID in pairs(ignored) do
        if tonumber(itemID) then
            local name, _, quality, _, _, _, _, _, _, icon = AM.Core.GetItemInfo(itemID)
            table.insert(lockedList, {
                id = tonumber(itemID),
                name = name or ("Item #" .. tostring(itemID)),
                quality = quality or 1,
                icon = icon or AM.Core.GetItemIcon(itemID),
            })
        end
    end
    table.sort(lockedList, function(a, b) return a.name:lower() < b.name:lower() end)
    p._lHdr:SetText(string.format("LOCKED KEEPERS (%d PROTECTED)", #lockedList))

    local lw = math.max(240, (p._lScroll:GetWidth() or 320) - 4)
    p._lContent:SetWidth(lw)
    for _, r in ipairs(p._lRows) do r:Hide() end
    for i, it in ipairs(lockedList) do
        local r = p._lRows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._lContent, "BackdropTemplate")
            r:SetHeight(28)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(18, 18)
            r._ico:SetPoint("LEFT", 5, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 6, 0)
            r._name:SetPoint("RIGHT", r, "RIGHT", -64, 0)
            r._name:SetJustifyH("LEFT")
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._btn = makeButton(r, "Unlock", 54, 18, onKeeperToggleClick)
            r._btn:SetPoint("RIGHT", -5, 0)
            r:EnableMouse(true)
            r:SetScript("OnEnter", UI.ShowItemTooltip)
            r:SetScript("OnLeave", UI.HideTooltip)
            p._lRows[i] = r
        end
        r:SetWidth(lw)
        styleBox(r, COLORS.panel, COLORS.emerald)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 30)
        r._ico:SetTexture(it.icon)
        local qc = QUAL_COLORS[it.quality] or COLORS.text
        r._name:SetTextColor(qc[1], qc[2], qc[3], 1)
        r._name:SetText(it.name)
        r._tooltipItemID = it.id
        r._btn._itemID = it.id
        r:Show()
    end
    p._lContent:SetHeight(math.max(1, #lockedList * 30))

    -- 2. Build Quick-Lock list from current character bags + saved bank/bag snapshots (gear first!)
    local seenCand = {}
    local cands = {}
    local function addCand(itemID, whereTag)
        if not itemID or ignored[itemID] or seenCand[itemID] then return end
        if isUtil and isUtil(itemID) then return end
        seenCand[itemID] = true
        local name, _, quality, _, _, _, _, _, equipLoc, icon = AM.Core.GetItemInfo(itemID)
        if (quality or 1) < 1 then return end
        local isGear = (equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG") and true or false
        table.insert(cands, {
            id = itemID,
            name = name or ("Item #" .. tostring(itemID)),
            quality = quality or 1,
            icon = icon or AM.Core.GetItemIcon(itemID),
            isGear = isGear,
            where = whereTag,
        })
    end
    for _, it in ipairs(AM.Core.GetSellableBagItems()) do
        addCand(it.id, "Bag")
    end
    if AM.region and type(AM.region.assets) == "table" then
        for charName, data in pairs(AM.region.assets) do
            if type(data.bank) == "table" then
                for itemID, qty in pairs(data.bank) do
                    if qty and qty > 0 then addCand(itemID, charName .. " Bank") end
                end
            end
            if type(data.bags) == "table" then
                for itemID, qty in pairs(data.bags) do
                    if qty and qty > 0 then addCand(itemID, charName .. " Bag") end
                end
            end
        end
    end
    table.sort(cands, function(a, b)
        if a.isGear ~= b.isGear then return a.isGear end
        if a.quality ~= b.quality then return a.quality > b.quality end
        return a.name:lower() < b.name:lower()
    end)

    local rw = math.max(240, (p._rScroll:GetWidth() or 320) - 4)
    p._rContent:SetWidth(rw)
    for _, r in ipairs(p._rRows) do r:Hide() end
    local shown = math.min(#cands, 80)
    for i = 1, shown do
        local it = cands[i]
        local r = p._rRows[i]
        if not r then
            r = CreateFrame("Frame", nil, p._rContent, "BackdropTemplate")
            r:SetHeight(28)
            r._ico = r:CreateTexture(nil, "ARTWORK")
            r._ico:SetSize(18, 18)
            r._ico:SetPoint("LEFT", 5, 0)
            r._name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r._name:SetPoint("LEFT", r._ico, "RIGHT", 6, 0)
            r._name:SetPoint("RIGHT", r, "RIGHT", -60, 0)
            r._name:SetJustifyH("LEFT")
            r._name:SetFont(STANDARD_TEXT_FONT, 10, "")
            r._btn = makeButton(r, "+ Lock", 50, 18, onKeeperToggleClick)
            r._btn:SetPoint("RIGHT", -5, 0)
            r:EnableMouse(true)
            r:SetScript("OnEnter", UI.ShowItemTooltip)
            r:SetScript("OnLeave", UI.HideTooltip)
            p._rRows[i] = r
        end
        r:SetWidth(rw)
        styleBox(r, COLORS.panel, it.isGear and COLORS.cyan or COLORS.border)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 30)
        r._ico:SetTexture(it.icon)
        local qc = QUAL_COLORS[it.quality] or COLORS.text
        r._name:SetTextColor(qc[1], qc[2], qc[3], 1)
        r._name:SetText(it.name .. " |cff64748b(" .. it.where .. ")|r")
        r._tooltipItemID = it.id
        r._btn._itemID = it.id
        r:Show()
    end
    p._rContent:SetHeight(math.max(1, shown * 30))
end


UI.RegisterTab("SELL", buildSellTab, refreshSell)
UI.RegisterTab("ORDERS", buildOrdersTab, refreshOrders)
UI.RegisterTab("ANALYTICS", buildAnalyticsTab, refreshAnalytics)
UI.RegisterTab("KEEPERS", buildKeepersTab, refreshKeepers)
