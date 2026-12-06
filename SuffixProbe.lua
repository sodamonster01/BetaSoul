local _, AM = ...

-- Session-only, bounded observations; this module never initiates an AH query.
local Probe = {}
AM.SuffixProbe = Probe

local MAX_ROWS = 60
local MAX_EVENT_ROWS = 50
local MAX_LINK = 240
local enabled = false
local filterID = nil
local rows = {}
local stats = {}
local fullRuns = {}
local omittedRuns = 0
local reportFrame = nil

local function reset()
    rows = {}
    stats = { itemEvents = 0, browseEvents = 0, itemLoaded = 0, browseLoaded = 0,
        itemInspected = 0, browseInspected = 0, matched = 0, filtered = 0,
        unknownID = 0, dropped = 0, errors = 0 }
    fullRuns = {}
    omittedRuns = 0
    if reportFrame then
        reportFrame._box:SetText("")
        reportFrame:Hide()
    end
end
reset()

local function safe(value)
    if issecretvalue then
        local ok, secret = pcall(issecretvalue, value)
        if not ok or secret then return nil end
    end
    return value
end

local function field(value, key)
    value = safe(value)
    if type(value) ~= "table" then return nil end
    local ok, result = pcall(function() return value[key] end)
    if not ok then return nil end
    return safe(result)
end

local function number(value)
    value = safe(value)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
end

local function textNumber(value)
    value = number(value)
    return value and string.format("%.0f", value) or "?"
end

local function linkPayload(link)
    link = safe(link)
    if type(link) ~= "string" then return nil, "missing-or-secret" end
    if #link > 512 then return nil, "invalid-or-too-long" end
    local payload = link:match("|H(item:[^|]+)|h") or link:match("^(item:[^|]+)$")
    if not payload or #payload > MAX_LINK or not payload:match("^item:[%d:%-]+$") then
        return nil, "invalid-or-too-long"
    end
    return payload, "present"
end

local function matchID(id)
    id = number(id)
    if not id then stats.unknownID = stats.unknownID + 1 end
    if filterID and id ~= filterID then
        stats.filtered = stats.filtered + 1
        return false
    end
    return true
end

local function add(source, id, key, queryKey, link, buyout, bid, minBid, summaryMin)
    stats.matched = stats.matched + 1
    if #rows >= MAX_ROWS then
        stats.dropped = stats.dropped + 1
        return
    end
    local payload, linkState = linkPayload(link)
    local keyID = number(field(key, "itemID"))
    local suffix = number(field(key, "itemSuffix"))
    local level = number(field(key, "itemLevel"))
    rows[#rows + 1] = {
        source = source, id = number(id), keyID = keyID, suffix = suffix, level = level,
        queryID = number(field(queryKey, "itemID")),
        querySuffix = number(field(queryKey, "itemSuffix")),
        queryLevel = number(field(queryKey, "itemLevel")),
        link = payload, linkState = linkState,
        buyout = number(buyout), bid = number(bid), minBid = number(minBid), summaryMin = number(summaryMin),
    }
end

function Probe.IsEnabled()
    return enabled
end

function Probe.ObserveItem(key)
    if not enabled then return end
    stats.itemEvents = stats.itemEvents + 1
    if not C_AuctionHouse or not C_AuctionHouse.GetNumItemSearchResults
        or not C_AuctionHouse.GetItemSearchResultInfo or not safe(key) then
        stats.errors = stats.errors + 1
        return
    end
    local ok, count = pcall(C_AuctionHouse.GetNumItemSearchResults, key)
    count = ok and number(count) or nil
    if not count or count < 0 then stats.errors = stats.errors + 1; return end
    stats.itemLoaded = stats.itemLoaded + count
    for i = 1, math.min(count, MAX_EVENT_ROWS) do
        stats.itemInspected = stats.itemInspected + 1
        local got, info = pcall(C_AuctionHouse.GetItemSearchResultInfo, key, i)
        if not got then
            stats.errors = stats.errors + 1
        else
            local resultKey = field(info, "itemKey")
            local id = number(field(resultKey, "itemID")) or number(field(key, "itemID"))
            if matchID(id) then
                add("ITEM", id, resultKey, key, field(info, "itemLink"),
                    field(info, "buyoutAmount"), field(info, "bidAmount"), field(info, "minBid"), nil)
            end
        end
    end
end

function Probe.ObserveBrowse()
    if not enabled then return end
    stats.browseEvents = stats.browseEvents + 1
    if not C_AuctionHouse or not C_AuctionHouse.GetBrowseResults then
        stats.errors = stats.errors + 1
        return
    end
    local ok, result = pcall(C_AuctionHouse.GetBrowseResults)
    result = ok and safe(result) or nil
    if type(result) ~= "table" then stats.errors = stats.errors + 1; return end
    local count = #result
    stats.browseLoaded = stats.browseLoaded + count
    for i = 1, math.min(count, MAX_EVENT_ROWS) do
        stats.browseInspected = stats.browseInspected + 1
        local info = field(result, i)
        local key = field(info, "itemKey")
        local id = number(field(key, "itemID"))
        if matchID(id) then
            add("BROWSE", id, key, nil, nil, nil, nil, nil, field(info, "minPrice"))
        end
    end
end

function Probe.ObserveFull(index, total, id, buyout, bid)
    if not enabled then return end
    local full = fullRuns[#fullRuns]
    if not full or full.status ~= "in-progress" then
        if #fullRuns >= 10 then
            table.remove(fullRuns, 1)
            omittedRuns = omittedRuns + 1
        end
        full = { first = index, last = index, total = total, seen = 0, status = "in-progress" }
        fullRuns[#fullRuns + 1] = full
    end
    full.last = index
    full.total = total
    full.seen = full.seen + 1
    if not matchID(id) then return end
    local link
    if #rows < MAX_ROWS and C_AuctionHouse and C_AuctionHouse.GetReplicateItemLink then
        local ok, value = pcall(C_AuctionHouse.GetReplicateItemLink, index)
        if ok then link = value else stats.errors = stats.errors + 1 end
    end
    add("FULL", id, nil, nil, link, buyout, nil, bid, nil)
end

function Probe.FullFinished(status)
    local full = fullRuns[#fullRuns]
    if full and full.status == "in-progress" then full.status = status end
end

function Probe.Failed()
    stats.errors = stats.errors + 1
    if stats.errors == 1 then
        print("|cffff7777[Azeroth Meteorology]|r Suffix probe encountered an error; see report. Normal scanning continues.")
    end
end

local function report()
    local lines = {
        "AM suffix probe: session-only; enabled=" .. tostring(enabled) .. " filter=" .. (filterID and tostring(filterID) or "all"),
        "Rows are observations, not unique auctions. Item/browse events may repeat; loaded results may be incomplete.",
        string.format("ITEM events=%d loaded-sum=%d inspected=%d; BROWSE events=%d loaded-sum=%d inspected=%d (max %d/event)",
            stats.itemEvents, stats.itemLoaded, stats.itemInspected, stats.browseEvents, stats.browseLoaded, stats.browseInspected, MAX_EVENT_ROWS),
        string.format("Matched=%d filtered=%d unknown-ID=%d retained=%d dropped-at-cap=%d errors=%d; ? means missing, secret, unavailable or not applicable.",
            stats.matched, stats.filtered, stats.unknownID, #rows, stats.dropped, stats.errors),
        "BROWSE min is a summary, not a confirmed buyout. Links are exact item: payloads; display text omitted.",
    }
    if #fullRuns == 0 then
        lines[#lines + 1] = "FULL: no rows observed while enabled."
    else
        if omittedRuns > 0 then lines[#lines + 1] = "FULL earlier runs omitted=" .. omittedRuns end
        for i = 1, #fullRuns do
            local full = fullRuns[i]
            lines[#lines + 1] = string.format("FULL status=%s first-index=%d last-index=%d seen=%d total=%d; link availability is at read time only.",
                full.status, full.first, full.last, full.seen, full.total)
        end
    end
    for i = 1, #rows do
        local r = rows[i]
        lines[#lines + 1] = string.format("%d %s id=%s key=%s/%s/%s query=%s/%s/%s buyout=%s bid=%s minBid=%s browseMin=%s link=%s (%s)",
            i, r.source, textNumber(r.id), textNumber(r.keyID), textNumber(r.suffix), textNumber(r.level),
            textNumber(r.queryID), textNumber(r.querySuffix), textNumber(r.queryLevel),
            textNumber(r.buyout), textNumber(r.bid), textNumber(r.minBid), textNumber(r.summaryMin), r.link or "?", r.linkState)
    end
    return table.concat(lines, "\n")
end

function Probe.GetReport()
    return report()
end

local function showReport()
    if InCombatLockdown and InCombatLockdown() then
        print("|cffff7777[Azeroth Meteorology]|r Suffix probe report unavailable in combat.")
        return
    end
    if not reportFrame then
        local f = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
        f:SetSize(680, 480)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        f:SetBackdropColor(0.04, 0.06, 0.09, 0.98)
        f:SetBackdropBorderColor(0.22, 0.74, 0.97, 1)
        f:EnableMouse(true)
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOPLEFT", 12, -10)
        title:SetText("Suffix probe - Ctrl+C to copy, Escape to close")
        local close = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        close:SetSize(60, 22)
        close:SetPoint("TOPRIGHT", -8, -6)
        close:SetText("Close")
        close:SetScript("OnClick", function() f:Hide() end)
        local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 12, -38)
        scroll:SetPoint("BOTTOMRIGHT", -32, 12)
        local box = CreateFrame("EditBox", nil, scroll)
        box:SetMultiLine(true)
        box:SetAutoFocus(false)
        box:SetFontObject(ChatFontNormal)
        box:SetWidth(630)
        box:SetHeight(400)
        box:SetMaxLetters(0)
        box:SetScript("OnEscapePressed", function() f:Hide() end)
        scroll:SetScrollChild(box)
        f._box = box
        reportFrame = f
    end
    reportFrame._box:SetText(report())
    reportFrame:Show()
    reportFrame._box:SetFocus()
    reportFrame._box:HighlightText()
end

function Probe.Command(input)
    local action, arg = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    action = (action or ""):lower()
    if action == "on" then
        local id = arg ~= "" and tonumber(arg) or nil
        if arg ~= "" and (not id or id <= 0 or id == math.huge or id ~= math.floor(id)) then
            print("|cffff7777[Azeroth Meteorology]|r Use /am suffixprobe on [numeric item ID].")
            return
        end
        reset()
        filterID = id
        enabled = true
        print("|cff38bdf8[Azeroth Meteorology]|r Suffix probe ON; session-only, no extra scans. /am suffixprobe report")
    elseif action == "off" then
        Probe.FullFinished("interrupted-by-off")
        enabled = false
        print("|cff38bdf8[Azeroth Meteorology]|r Suffix probe OFF; report retained until reset or reload.")
    elseif action == "reset" then
        reset()
        print("|cff38bdf8[Azeroth Meteorology]|r Suffix probe observations cleared.")
    elseif action == "report" then
        showReport()
    else
        print("|cff38bdf8[Azeroth Meteorology]|r /am suffixprobe on [ID] | off | report | reset")
    end
end
