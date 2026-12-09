local _, AM = ...

AM.NodeMap = {}
local NodeMap = AM.NodeMap

-- =========================================================================
-- GATHERING NODE WORLD MAP PINS (Taint-Free Canvas Overlay + Ore Color Codes)
-- =========================================================================
local NODE_MERGE_RADIUS_SQ = 0.0085 * 0.0085
local MAX_PINS_PER_ZONE = 200

local nodeMapOverlay = nil
local nodeMapToolbar = nil
local nodeMapPins = {}
local nodeMapBubbles = {}
local nodeMapHooked = false
local nodePreviewPins = nil
local nodeHeatOverlay = nil
local nodeHeatTiles = {}
local nodeLoopOverlay = nil
local nodeLoopLines = {}

local HEAT_GRID = 20
local HEAT_TILE_LEVEL = 2480        -- below node pins (2505) so gathering pins stay clickable
local LOOP_LINE_LEVEL = 2495        -- above heat tiles, below node pins
local HEAT_SCALE_FLOOR = 50000      -- 5g/hr floor so low-level starter patches never glow red

local function isFarmHeatOn()
    return not (AM.db and AM.db.showFarmHeat == false)
end

local function isFarmLoopOn()
    return AM.db and AM.db.showFarmLoop == true
end

-- Breaker: World Map Node Pins master switch (pins + continent badges + AM NODES toolbar).
-- nodeMapMode (ALL/ORE/HERB/FISH/OFF) stays the in-map sub-filter and is preserved while OFF.
local function isNodeMapOn()
    return not (AM.settings and AM.settings.showNodeMap == false)
end

local function isSecret(v)
    return issecretvalue and issecretvalue(v)
end

local function classifyNodeStyle(nodeName)
    local low = tostring(nodeName or ""):lower()
    if low:find("chest", 1, true) or low:find("footlocker", 1, true) or low:find("crate", 1, true) or low:find("trunk", 1, true) or low:find("lockbox", 1, true) then
        return nil
    elseif low:find("wreckage", 1, true) or low:find("debris", 1, true) or low:find("flotsam", 1, true) then
        return "FISH", "Wr", { 0.14, 0.72, 0.88, 0.96 }, { 0.04, 0.22, 0.28, 1 }, 2
    elseif low:find("elemental water", 1, true) or low:find("oil spill", 1, true) then
        return "FISH", "Ew", { 0.28, 0.84, 0.98, 0.96 }, { 0.06, 0.24, 0.34, 1 }, 2
    elseif low:find("school", 1, true) or low:find("swarm", 1, true) or low:find("shoal", 1, true) or low:find("fishing", 1, true) or low:find("pool", 1, true) then
        return "FISH", "Fi", { 0.12, 0.68, 0.95, 0.96 }, { 0.03, 0.18, 0.30, 1 }, 1
    elseif low:find("pyrite", 1, true) then
        return "ORE", "Py", { 0.98, 0.72, 0.15, 0.96 }, { 0.30, 0.18, 0.02, 1 }, 9
    elseif low:find("dark iron", 1, true) then
        return "ORE", "Di", { 0.78, 0.35, 0.95, 0.96 }, { 0.22, 0.08, 0.30, 1 }, 8
    elseif low:find("thorium", 1, true) then
        return "ORE", "Th", { 0.75, 0.52, 0.98, 0.96 }, { 0.22, 0.10, 0.34, 1 }, 7
    elseif low:find("truesilver", 1, true) then
        return "ORE", "Ts", { 0.22, 0.78, 0.98, 0.96 }, { 0.05, 0.22, 0.32, 1 }, 6
    elseif low:find("mithril", 1, true) then
        return "ORE", "Mi", { 0.18, 0.83, 0.75, 0.96 }, { 0.04, 0.24, 0.22, 1 }, 5
    elseif low:find("gold", 1, true) then
        return "ORE", "Au", { 1.00, 0.84, 0.08, 0.96 }, { 0.32, 0.24, 0.02, 1 }, 4
    elseif low:find("iron", 1, true) then
        return "ORE", "Fe", { 0.42, 0.65, 0.96, 0.96 }, { 0.10, 0.18, 0.32, 1 }, 3
    elseif low:find("silver", 1, true) then
        return "ORE", "Ag", { 0.78, 0.92, 1.00, 0.96 }, { 0.18, 0.26, 0.34, 1 }, 2
    elseif low:find("tin", 1, true) then
        return "ORE", "Sn", { 0.76, 0.80, 0.86, 0.96 }, { 0.20, 0.23, 0.28, 1 }, 1
    elseif low:find("copper", 1, true) then
        return "ORE", "Cu", { 0.86, 0.48, 0.22, 0.96 }, { 0.28, 0.14, 0.04, 1 }, 0
    elseif low:find("vein", 1, true) or low:find("deposit", 1, true) or low:find("ooze", 1, true) then
        return "ORE", "Or", { 0.68, 0.76, 0.86, 0.96 }, { 0.18, 0.22, 0.28, 1 }, 1
    else
        return "HERB", "H", { 0.20, 0.83, 0.50, 0.96 }, { 0.04, 0.24, 0.14, 1 }, 0
    end
end

local function getPlayerOpenWorldCoords()
    if IsInInstance then
        local okI, inInst = pcall(IsInInstance)
        if okI and inInst then return nil, nil, nil end
    end
    if not C_Map or not C_Map.GetBestMapForUnit or not C_Map.GetPlayerMapPosition then
        return nil, nil, nil
    end
    local okM, mapID = pcall(C_Map.GetBestMapForUnit, "player")
    if not okM or isSecret(mapID) or type(mapID) ~= "number" or mapID <= 0 then
        return nil, nil, nil
    end
    local okP, pos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
    if not okP or type(pos) ~= "table" then return mapID, nil, nil end
    if isSecret(pos.x) or isSecret(pos.y) then return mapID, nil, nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if not x or not y or (x == 0 and y == 0) then return mapID, nil, nil end
    x = math.floor(x * 10000 + 0.5) / 10000
    y = math.floor(y * 10000 + 0.5) / 10000
    return mapID, x, y
end

-- Shared with MobLoot (farm heatmap recorder); returns nil inside instances
NodeMap.GetPlayerOpenWorldCoords = getPlayerOpenWorldCoords

local function styleNodeBox(frame, bg, border)
    if not frame or not frame.SetBackdrop then return end
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.95)
    frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or 1)
end

local function formatNodeAgo(ts)
    if type(ts) ~= "number" or ts <= 0 then return "" end
    local d = math.max(0, time() - ts)
    if d < 60 then return "just now"
    elseif d < 3600 then return math.floor(d / 60) .. "m ago"
    elseif d < 86400 then return math.floor(d / 3600) .. "h ago"
    else return math.floor(d / 86400) .. "d ago" end
end

local function hideNodeTooltip()
    GameTooltip:Hide()
end

-- Shared (module-level) Farm Heatmap & Loop handlers: zero per-refresh closures
local function onHeatToggleClick()
    NodeMap.ToggleFarmHeat()
end

local function onLoopToggleClick()
    NodeMap.ToggleFarmLoop()
end

local function onLoopToggleEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Optimal Gathering Loop (3.0 Route Optimizer)", 0.22, 0.74, 0.97)
    GameTooltip:AddLine("Connects your recorded Ore/Herb/Fish spots into the shortest non-crossing circular loop.", 0.85, 0.90, 0.95, true)
    local viewedMapID = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
    local mode = (AM.settings and AM.settings.nodeMapMode) or "ALL"
    if viewedMapID and AM.RouteOptimizer and AM.RouteOptimizer.ComputeZoneLoop then
        local lp = AM.RouteOptimizer.ComputeZoneLoop(viewedMapID, mode == "OFF" and "ALL" or mode)
        if lp then
            GameTooltip:AddDoubleLine("This Zone Loop:", string.format("%d spots · ~%s / lap", lp.nodeCount, AM.Core.FormatGold(lp.estLapValue, true)),
                0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
            if lp.pvpDanger and lp.pvpDanger.recentSightings > 0 then
                GameTooltip:AddDoubleLine("Vigilance PvP Alert:", string.format("%d hostile sighting(s) in last 2h", lp.pvpDanger.recentSightings),
                    0.75, 0.82, 0.90, 0.96, 0.36, 0.36)
            end
        else
            GameTooltip:AddLine("Mine/pick at least 3 spots in this zone to build a loop.", 0.58, 0.64, 0.72, true)
        end
    end
    GameTooltip:AddLine(isFarmLoopOn() and "Click to hide route lines (/am loop)." or "Click to draw route lines (/am loop).", 0.22, 0.74, 0.97)
    GameTooltip:Show()
end

local function onHeatToggleEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Farm Heatmap (Live Silver/hr)", 0.96, 0.62, 0.04)
    GameTooltip:AddLine("Shades a 20x20 grid of every spot you have killed & looted mobs.", 0.85, 0.90, 0.95, true)
    GameTooltip:AddLine("Silver/hr is recomputed live from current AH prices; damped until 10 kills.", 0.58, 0.64, 0.72, true)
    GameTooltip:AddLine(isFarmHeatOn() and "Click to hide heat tiles (/am heat)." or "Click to show heat tiles (/am heat).", 0.22, 0.74, 0.97)
    GameTooltip:Show()
end

local function heatTileColor(ratio)
    if ratio >= 0.80 then
        return 0.98, 0.38, 0.16     -- hot gold-crimson
    elseif ratio >= 0.55 then
        return 0.96, 0.62, 0.04     -- amber
    elseif ratio >= 0.25 then
        return 0.20, 0.85, 0.52     -- emerald
    end
    return 0.14, 0.62, 0.66         -- cool teal
end

local function onHeatTileEnter(self)
    local h = self._heat
    if not h then return end
    -- Re-evaluate on hover so the tooltip always reflects the latest AH prices
    local heatDB = AM.region and AM.region.farmHeat
    local zoneMap = (type(heatDB) == "table") and heatDB[h.mapID] or nil
    local raw = (type(zoneMap) == "table") and zoneMap[h.gx .. ":" .. h.gy] or nil
    if raw and AM.MobLoot and AM.MobLoot.EvaluateHeatCell then
        local okE, live = pcall(AM.MobLoot.EvaluateHeatCell, h.mapID, raw)
        if okE and live then h = live end
    end

    local zName = (h.zone and h.zone ~= "") and h.zone or (self._viewedName or "Zone")
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(zName .. " — Farm Heat", 0.96, 0.62, 0.04)
    GameTooltip:AddDoubleLine("Grid Cell:", string.format("[%d, %d] · ~(%.0f, %.0f)", h.gx, h.gy, h.cx * 100, h.cy * 100),
        0.75, 0.82, 0.90, 0.85, 0.90, 0.95)
    GameTooltip:AddDoubleLine("Live Silver/hr:", AM.Core.FormatGoldColored(h.dampedCopperPerHr, true) .. " / hr",
        0.75, 0.82, 0.90, 1.00, 0.84, 0.00)
    if h.confidence < 1 then
        GameTooltip:AddDoubleLine("Raw (unconfirmed):", AM.Core.FormatGoldColored(h.rawCopperPerHr, true) .. " / hr",
            0.75, 0.82, 0.90, 0.58, 0.64, 0.72)
    end
    GameTooltip:AddDoubleLine("Kills / hr:", string.format("%.0f", h.killsPerHr), 0.75, 0.82, 0.90, 0.22, 0.74, 0.97)
    GameTooltip:AddDoubleLine("Logged:", string.format("%d kills · %dm", h.kills, math.floor((h.activeSec or 0) / 60 + 0.5)),
        0.75, 0.82, 0.90, 0.85, 0.90, 0.95)
    local cr = (h.confidence >= 1) and 0.20 or 0.96
    local cg = (h.confidence >= 1) and 0.85 or 0.62
    local cb = (h.confidence >= 1) and 0.56 or 0.04
    GameTooltip:AddDoubleLine("Confidence:", string.format("%d%%", math.floor(h.confidence * 100 + 0.5)), 0.75, 0.82, 0.90, cr, cg, cb)
    if type(h.topMobs) == "table" and #h.topMobs > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Top Mobs Here (live EV / kill):", 0.58, 0.64, 0.72)
        for i = 1, #h.topMobs do
            local m = h.topMobs[i]
            GameTooltip:AddDoubleLine(string.format("  %s (%dx)", tostring(m.name), m.kills or 0),
                AM.Core.FormatGoldColored(m.ev or 0, true), 0.85, 0.90, 0.95, 0.20, 0.83, 0.60)
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Recomputed live from current AH prices.", 0.50, 0.58, 0.68, true)
    GameTooltip:Show()
end

local function ensureNodeMapFrames()
    if not WorldMapFrame or not WorldMapFrame.GetCanvas then return false end
    local canvas = WorldMapFrame:GetCanvas()
    if not canvas then return false end

    if not nodeMapOverlay then
        local ov = CreateFrame("Frame", "AzMetNodeMapOverlay", canvas)
        ov:SetAllPoints(canvas)
        ov:SetFrameLevel(2500)
        ov:EnableMouse(false)
        nodeMapOverlay = ov
    end

    if not nodeHeatOverlay then
        local hov = CreateFrame("Frame", "AzMetFarmHeatOverlay", canvas)
        hov:SetAllPoints(canvas)
        hov:SetFrameLevel(HEAT_TILE_LEVEL)
        hov:EnableMouse(false)
        nodeHeatOverlay = hov
    end

    if not nodeLoopOverlay then
        local lov = CreateFrame("Frame", "AzMetFarmLoopOverlay", canvas)
        lov:SetAllPoints(canvas)
        lov:SetFrameLevel(LOOP_LINE_LEVEL)
        lov:EnableMouse(false)
        nodeLoopOverlay = lov
    end

    if not nodeMapToolbar then
        local host = WorldMapFrame.ScrollContainer or WorldMapFrame
        local bar = CreateFrame("Frame", "AzMetNodeMapToolbar", host, "BackdropTemplate")
        bar:SetSize(468, 24)
        bar:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -10, 10)
        bar:SetFrameStrata("HIGH")
        bar:SetFrameLevel(200)
        bar:EnableMouse(true)
        styleNodeBox(bar, { 0.043, 0.063, 0.090, 0.95 }, { 0.220, 0.741, 0.973, 1 })

        local lbl = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lbl:SetPoint("LEFT", 7, 0)
        lbl:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
        lbl:SetTextColor(0.220, 0.741, 0.973, 1)
        lbl:SetText("AM NODES:")

        local modes = {
            { key = "ALL",  label = "ALL",  w = 30 },
            { key = "ORE",  label = "ORE",  w = 30 },
            { key = "HERB", label = "HERB", w = 36 },
            { key = "FISH", label = "FISH", w = 34 },
            { key = "OFF",  label = "OFF",  w = 28 },
        }
        bar._btns = {}
        local prev = lbl
        for idx, m in ipairs(modes) do
            local b = CreateFrame("Button", nil, bar, "BackdropTemplate")
            b:SetSize(m.w, 16)
            b:SetPoint("LEFT", prev, "RIGHT", (idx == 1) and 6 or 3, 0)
            styleNodeBox(b, { 0.075, 0.106, 0.149, 0.95 }, { 0.130, 0.195, 0.275, 1 })
            local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetPoint("CENTER")
            fs:SetFont(STANDARD_TEXT_FONT, 8, "")
            fs:SetText(m.label)
            b._label = fs
            b:SetScript("OnClick", function()
                if AM.settings then AM.settings.nodeMapMode = m.key end
                NodeMap.Refresh()
            end)
            bar._btns[m.key] = b
            prev = b
        end

        -- Independent Farm Heatmap toggle (does not change the node mode above)
        local hb = CreateFrame("Button", nil, bar, "BackdropTemplate")
        hb:SetSize(38, 16)
        hb:SetPoint("LEFT", prev, "RIGHT", 7, 0)
        styleNodeBox(hb, { 0.075, 0.106, 0.149, 0.95 }, { 0.130, 0.195, 0.275, 1 })
        local hfs = hb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hfs:SetPoint("CENTER")
        hfs:SetFont(STANDARD_TEXT_FONT, 8, "")
        hfs:SetText("HEAT")
        hb._label = hfs
        hb:SetScript("OnClick", onHeatToggleClick)
        hb:SetScript("OnEnter", onHeatToggleEnter)
        hb:SetScript("OnLeave", hideNodeTooltip)
        bar._heatBtn = hb
        prev = hb

        -- Independent Optimal Farm Loop toggle
        local lb = CreateFrame("Button", nil, bar, "BackdropTemplate")
        lb:SetSize(38, 16)
        lb:SetPoint("LEFT", prev, "RIGHT", 4, 0)
        styleNodeBox(lb, { 0.075, 0.106, 0.149, 0.95 }, { 0.130, 0.195, 0.275, 1 })
        local lfs = lb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lfs:SetPoint("CENTER")
        lfs:SetFont(STANDARD_TEXT_FONT, 8, "")
        lfs:SetText("LOOP")
        lb._label = lfs
        lb:SetScript("OnClick", onLoopToggleClick)
        lb:SetScript("OnEnter", onLoopToggleEnter)
        lb:SetScript("OnLeave", hideNodeTooltip)
        bar._loopBtn = lb
        prev = lb

        local stat = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        stat:SetPoint("LEFT", prev, "RIGHT", 6, 0)
        stat:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
        stat:SetJustifyH("RIGHT")
        stat:SetWordWrap(false)
        stat:SetFont(STANDARD_TEXT_FONT, 9, "")
        stat:SetTextColor(0.54, 0.62, 0.72, 1)
        bar._stat = stat

        nodeMapToolbar = bar
    end
    return true
end

local function onNodePinEnter(self)
    local pinData = self._pinData
    if not pinData then return end
    local fillCol = self._fillCol or { 0.42, 0.65, 0.96, 0.96 }
    local viewedName = self._viewedName or ""
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(tostring(pinData.name or "Node") .. (pinData.isPreview and " (Preview)" or ""), fillCol[1], fillCol[2], fillCol[3])
    GameTooltip:AddDoubleLine("Location:", string.format("%s (%.1f, %.1f)", tostring(pinData.zone ~= "" and pinData.zone or viewedName), (pinData.x or 0) * 100, (pinData.y or 0) * 100),
        0.75, 0.82, 0.90, 0.85, 0.90, 0.95)
    GameTooltip:AddDoubleLine("Harvested Here:", string.format("%dx · %s", pinData.veins or 1, formatNodeAgo(pinData.lastT)),
        0.75, 0.82, 0.90, 0.58, 0.64, 0.72)

    if type(pinData.nodes) == "table" then
        local nParts = {}
        for nName, cnt in pairs(pinData.nodes) do
            table.insert(nParts, string.format("%s (%dx)", nName, cnt))
        end
        if #nParts > 1 then
            table.sort(nParts)
            GameTooltip:AddLine("Spawn Types Here: " .. table.concat(nParts, ", "), 0.96, 0.80, 0.25, true)
        end
    end

    local ev = AM.MobLoot and AM.MobLoot.EvaluateNodeByName and AM.MobLoot.EvaluateNodeByName(pinData.name)
    if ev and ev.evPerVein and ev.evPerVein > 0 then
        local catNow = classifyNodeStyle(pinData.name) or pinData.cat
        local unitLbl = (catNow == "FISH") and "pool" or ((catNow == "HERB") and "herb" or "vein")
        local titleLbl = (catNow == "FISH") and "Avg Pool Value:" or ((catNow == "HERB") and "Avg Herb Value:" or "Avg Vein Value:")
        GameTooltip:AddDoubleLine(titleLbl, "~" .. AM.Core.FormatGoldColored(ev.evPerVein, true) .. " / " .. unitLbl,
            0.75, 0.82, 0.90, 0.20, 0.83, 0.60)
    end

    if type(pinData.drops) == "table" and next(pinData.drops) ~= nil then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Loot Pulled at This Spot:", 0.58, 0.64, 0.72)
        local dRows = {}
        for itemID, qty in pairs(pinData.drops) do
            local nm = (AM.Core.GetCachedItemBasic and AM.Core.GetCachedItemBasic(itemID)) or AM.Core.GetItemInfo(itemID) or ("Item #" .. itemID)
            table.insert(dRows, { name = nm, qty = qty })
        end
        table.sort(dRows, function(a, b) return a.qty > b.qty end)
        for i = 1, math.min(6, #dRows) do
            GameTooltip:AddDoubleLine("  " .. dRows[i].name, "x" .. tostring(dRows[i].qty),
                0.85, 0.90, 0.95, 0.22, 0.74, 0.97)
        end
    end
    GameTooltip:Show()
end

local function onNodeBubbleEnter(self)
    local list = self._bubList
    if not list then return end
    local zName = self._bubZone or "Zone"
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(zName .. " — Mapped Nodes (" .. tostring(#list) .. ")", 0.22, 0.74, 0.97)
    local tally = {}
    for _, pd in ipairs(list) do
        local nm = pd.name or "Node"
        tally[nm] = (tally[nm] or 0) + 1
    end
    local rows = {}
    for nm, cnt in pairs(tally) do table.insert(rows, { name = nm, count = cnt }) end
    table.sort(rows, function(a, b) return a.count > b.count end)
    for _, row in ipairs(rows) do
        local _, _, col = classifyNodeStyle(row.name)
        col = col or { 0.68, 0.76, 0.86, 1 }
        GameTooltip:AddDoubleLine("  " .. row.name, tostring(row.count) .. " spots",
            col[1], col[2], col[3], 0.85, 0.90, 0.95)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Click to zoom in and view exact ore/herb/fishing locations.", 0.50, 0.58, 0.68, true)
    GameTooltip:Show()
end

local function onNodeBubbleClick(self)
    if self._zMapID and WorldMapFrame and WorldMapFrame.SetMapID then
        pcall(WorldMapFrame.SetMapID, WorldMapFrame, self._zMapID)
    end
end

-- Pooled translucent 20x20 Farm Heatmap tiles (independent of the node mode; hidden when unused)
local function renderFarmHeat()
    for _, t in ipairs(nodeHeatTiles) do t:Hide() end
    if not nodeHeatOverlay then return 0 end
    if not isFarmHeatOn() or not (AM.MobLoot and AM.MobLoot.GetZoneHeatMap) then
        nodeHeatOverlay:Hide()
        return 0
    end

    local canvas = WorldMapFrame:GetCanvas()
    local cw = canvas and canvas:GetWidth() or 0
    local ch = canvas and canvas:GetHeight() or 0
    local viewedMapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
    if cw <= 10 or ch <= 10 or not viewedMapID then
        nodeHeatOverlay:Hide()
        return 0
    end

    local okH, cells, zoneMax = pcall(AM.MobLoot.GetZoneHeatMap, viewedMapID)
    if not okH or type(cells) ~= "table" or #cells == 0 then
        nodeHeatOverlay:Hide()
        return 0
    end

    local viewedName = ""
    if C_Map and C_Map.GetMapInfo then
        local okI, mapInfo = pcall(C_Map.GetMapInfo, viewedMapID)
        if okI and type(mapInfo) == "table" and type(mapInfo.name) == "string" then viewedName = mapInfo.name end
    end

    nodeHeatOverlay:SetFrameLevel(HEAT_TILE_LEVEL)
    nodeHeatOverlay:Show()

    local scaleMax = math.max(tonumber(zoneMax) or 0, HEAT_SCALE_FLOOR)
    local tw, th = cw / HEAT_GRID, ch / HEAT_GRID
    for idx, h in ipairs(cells) do
        local t = nodeHeatTiles[idx]
        if not t then
            t = CreateFrame("Frame", nil, nodeHeatOverlay)
            t:SetFrameLevel(HEAT_TILE_LEVEL)
            -- Hover-only: clicks pass through so Ctrl+Click map pins & map zoom keep working
            if t.SetMouseMotionEnabled and t.SetMouseClickEnabled then
                t:SetMouseMotionEnabled(true)
                t:SetMouseClickEnabled(false)
            else
                t:EnableMouse(true)
            end
            local fill = t:CreateTexture(nil, "BACKGROUND")
            fill:SetPoint("TOPLEFT", 1, -1)
            fill:SetPoint("BOTTOMRIGHT", -1, 1)
            fill:SetTexture("Interface\\Buttons\\WHITE8x8")
            t._fill = fill
            t:SetScript("OnEnter", onHeatTileEnter)
            t:SetScript("OnLeave", hideNodeTooltip)
            nodeHeatTiles[idx] = t
        end

        local ratio = (h.dampedCopperPerHr or 0) / scaleMax
        local fr, fg, fb = heatTileColor(ratio)
        local alpha = 0.20 + math.min(1, ratio) * 0.28
        t:ClearAllPoints()
        t:SetSize(tw, th)
        t:SetPoint("CENTER", nodeHeatOverlay, "TOPLEFT", h.cx * cw, -(h.cy * ch))
        t:SetFrameLevel(HEAT_TILE_LEVEL)
        t._fill:SetVertexColor(fr, fg, fb, alpha)
        t._heat = h
        t._viewedName = viewedName
        t:Show()
    end
    return #cells
end

function NodeMap.ToggleFarmHeat()
    if not AM.db then return false end
    AM.db.showFarmHeat = not isFarmHeatOn()
    NodeMap.Refresh()
    AM.Notify("BREAKERS_SYNC")
    return AM.db.showFarmHeat
end

function NodeMap.ToggleFarmLoop()
    if not AM.db then return false end
    AM.db.showFarmLoop = not isFarmLoopOn()
    NodeMap.Refresh()
    return AM.db.showFarmLoop
end

local function renderFarmLoop(mode)
    for _, ln in ipairs(nodeLoopLines) do ln:Hide() end
    if not nodeLoopOverlay then return end
    if not isFarmLoopOn() or mode == "OFF" or not (AM.RouteOptimizer and AM.RouteOptimizer.ComputeZoneLoop) then
        nodeLoopOverlay:Hide()
        return
    end
    local canvas = WorldMapFrame:GetCanvas()
    local cw = canvas and canvas:GetWidth() or 0
    local ch = canvas and canvas:GetHeight() or 0
    local viewedMapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
    if cw <= 10 or ch <= 10 or not viewedMapID then
        nodeLoopOverlay:Hide()
        return
    end
    local lp = AM.RouteOptimizer.ComputeZoneLoop(viewedMapID, mode or "ALL")
    if not lp or type(lp.orderedPins) ~= "table" or #lp.orderedPins < 3 then
        nodeLoopOverlay:Hide()
        return
    end
    nodeLoopOverlay:SetFrameLevel(LOOP_LINE_LEVEL)
    nodeLoopOverlay:Show()
    local pins = lp.orderedPins
    local n = #pins
    for i = 1, n do
        local a = pins[i]
        local b = pins[(i % n) + 1]
        local ln = nodeLoopLines[i]
        if not ln then
            ln = nodeLoopOverlay:CreateLine(nil, "ARTWORK")
            ln:SetThickness(2)
            nodeLoopLines[i] = ln
        end
        ln:SetColorTexture(0.22, 0.78, 0.98, 0.72)
        ln:SetStartPoint("TOPLEFT", nodeLoopOverlay, (a.x or 0.5) * cw, -((a.y or 0.5) * ch))
        ln:SetEndPoint("TOPLEFT", nodeLoopOverlay, (b.x or 0.5) * cw, -((b.y or 0.5) * ch))
        ln:Show()
    end
end

function NodeMap.Refresh()
    if not AM.region or not WorldMapFrame or not WorldMapFrame:IsShown() then return end
    if not ensureNodeMapFrames() then return end

    if nodeMapToolbar and nodeMapToolbar._heatBtn then
        local hOn = isFarmHeatOn()
        styleNodeBox(nodeMapToolbar._heatBtn, hOn and { 0.24, 0.15, 0.03, 1 } or { 0.075, 0.106, 0.149, 0.95 },
            hOn and { 0.961, 0.620, 0.043, 1 } or { 0.130, 0.195, 0.275, 1 })
        nodeMapToolbar._heatBtn._label:SetTextColor(hOn and 0.96 or 0.88, hOn and 0.62 or 0.92, hOn and 0.04 or 0.96, 1)
    end
    if nodeMapToolbar and nodeMapToolbar._loopBtn then
        local lOn = isFarmLoopOn()
        styleNodeBox(nodeMapToolbar._loopBtn, lOn and { 0.06, 0.22, 0.28, 1 } or { 0.075, 0.106, 0.149, 0.95 },
            lOn and { 0.220, 0.741, 0.973, 1 } or { 0.130, 0.195, 0.275, 1 })
        nodeMapToolbar._loopBtn._label:SetTextColor(lOn and 0.22 or 0.88, lOn and 0.74 or 0.92, lOn and 0.97 or 0.96, 1)
    end
    renderFarmHeat()

    if not isNodeMapOn() then
        for _, p in ipairs(nodeMapPins) do p:Hide() end
        for _, b in ipairs(nodeMapBubbles) do b:Hide() end
        for _, ln in ipairs(nodeLoopLines) do ln:Hide() end
        if nodeLoopOverlay then nodeLoopOverlay:Hide() end
        if nodeMapOverlay then nodeMapOverlay:Hide() end
        if nodeMapToolbar then nodeMapToolbar:Hide() end
        return
    end

    local mode = (AM.settings and AM.settings.nodeMapMode) or "ALL"
    renderFarmLoop(mode)
    if nodeMapToolbar and nodeMapToolbar._btns then
        for k, b in pairs(nodeMapToolbar._btns) do
            local act = (k == mode)
            styleNodeBox(b, act and { 0.09, 0.19, 0.28, 1 } or { 0.075, 0.106, 0.149, 0.95 },
                act and { 0.220, 0.741, 0.973, 1 } or { 0.130, 0.195, 0.275, 1 })
            b._label:SetTextColor(act and 0.22 or 0.88, act and 0.74 or 0.92, act and 0.97 or 0.96, 1)
        end
        nodeMapToolbar:Show()
    end

    for _, p in ipairs(nodeMapPins) do p:Hide() end
    for _, b in ipairs(nodeMapBubbles) do b:Hide() end

    if mode == "OFF" then
        nodeMapOverlay:Hide()
        if nodeMapToolbar and nodeMapToolbar._stat then nodeMapToolbar._stat:SetText("Hidden") end
        return
    end

    local canvas = WorldMapFrame:GetCanvas()
    local cw = canvas and canvas:GetWidth() or 0
    local ch = canvas and canvas:GetHeight() or 0
    if cw <= 10 or ch <= 10 then return end

    local viewedMapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
    if not viewedMapID then return end
    local okI, mapInfo = pcall(C_Map.GetMapInfo, viewedMapID)
    local mapType = (okI and type(mapInfo) == "table" and mapInfo.mapType) or 3
    local viewedName = (okI and type(mapInfo) == "table" and mapInfo.name) or ""

    local function matchesMode(pin)
        if mode == "ALL" then return true end
        local dynCat = classifyNodeStyle(pin.name) or pin.cat
        return dynCat == mode
    end

    local allByMap = {}
    local function collectFrom(src)
        if type(src) ~= "table" then return end
        for mID, list in pairs(src) do
            if type(list) == "table" then
                for _, pin in ipairs(list) do
                    if type(pin) == "table" and matchesMode(pin) then
                        if not allByMap[mID] then allByMap[mID] = {} end
                        table.insert(allByMap[mID], pin)
                    end
                end
            end
        end
    end
    collectFrom(AM.region.nodePins)
    collectFrom(nodePreviewPins)

    nodeMapOverlay:SetFrameLevel(2500)
    nodeMapOverlay:Show()

    local directList = allByMap[viewedMapID]
    if mapType == 3 or (directList and #directList > 0) then
        directList = directList or {}
        for idx, pinData in ipairs(directList) do
            local p = nodeMapPins[idx]
            if not p then
                p = CreateFrame("Button", nil, nodeMapOverlay, "BackdropTemplate")
                p:SetSize(16, 16)
                p:SetFrameLevel(2505)
                p:EnableMouse(true)
                local sym = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                sym:SetPoint("CENTER", 0, 0)
                sym:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
                p._sym = sym
                p:SetScript("OnEnter", onNodePinEnter)
                p:SetScript("OnLeave", hideNodeTooltip)
                nodeMapPins[idx] = p
            end

            local _, symTxt, fillCol = classifyNodeStyle(pinData.name)
            fillCol = fillCol or { 0.42, 0.65, 0.96, 0.96 }
            symTxt = symTxt or "Or"
            p:ClearAllPoints()
            p:SetPoint("CENTER", nodeMapOverlay, "TOPLEFT", (pinData.x or 0.5) * cw, -((pinData.y or 0.5) * ch))
            p:SetFrameLevel(2505)
            styleNodeBox(p, fillCol, { 0.04, 0.06, 0.09, 1 })
            p._sym:SetTextColor(1, 1, 1, 1)
            p._sym:SetText(symTxt)
            p._pinData = pinData
            p._fillCol = fillCol
            p._viewedName = viewedName
            p:Show()
        end

        if nodeMapToolbar and nodeMapToolbar._stat then
            local pTag = nodePreviewPins and " [TEST]" or ""
            nodeMapToolbar._stat:SetText(string.format("%d node%s%s", #directList, (#directList == 1) and "" or "s", pTag))
        end
        return
    end

    if (mapType == 1 or mapType == 2) and C_Map and C_Map.GetMapRectOnMap then
        local bIdx, totalNodes = 0, 0
        for zMapID, list in pairs(allByMap) do
            if #list > 0 then
                local okR, minX, maxX, minY, maxY = pcall(C_Map.GetMapRectOnMap, zMapID, viewedMapID)
                if okR and type(minX) == "number" and type(maxX) == "number" and type(minY) == "number" and type(maxY) == "number" and maxX > minX and maxY > minY then
                    bIdx = bIdx + 1
                    totalNodes = totalNodes + #list
                    local cx = (minX + maxX) * 0.5 + 0.016
                    local cy = (minY + maxY) * 0.5 + 0.018
                    local bub = nodeMapBubbles[bIdx]
                    if not bub then
                        bub = CreateFrame("Button", nil, nodeMapOverlay, "BackdropTemplate")
                        bub:SetSize(28, 17)
                        bub:SetFrameLevel(2505)
                        bub:EnableMouse(true)
                        local txt = bub:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                        txt:SetPoint("CENTER")
                        txt:SetFont(STANDARD_TEXT_FONT, 8, "OUTLINE")
                        bub._txt = txt
                        bub:SetScript("OnEnter", onNodeBubbleEnter)
                        bub:SetScript("OnLeave", hideNodeTooltip)
                        bub:SetScript("OnClick", onNodeBubbleClick)
                        nodeMapBubbles[bIdx] = bub
                    end
                    bub:ClearAllPoints()
                    bub:SetPoint("CENTER", nodeMapOverlay, "TOPLEFT", cx * cw, -(cy * ch))
                    bub:SetFrameLevel(2505)
                    styleNodeBox(bub, { 0.05, 0.14, 0.22, 0.88 }, { 0.22, 0.74, 0.97, 1 })
                    bub._txt:SetTextColor(0.22, 0.74, 0.97, 1)
                    bub._txt:SetText(tostring(#list) .. "N")

                    local zName = (list[1] and list[1].zone ~= "") and list[1].zone or ("Map #" .. zMapID)
                    bub._bubList = list
                    bub._bubZone = zName
                    bub._zMapID = zMapID
                    bub:Show()
                end
            end
        end
        if nodeMapToolbar and nodeMapToolbar._stat then
            local pTag = nodePreviewPins and " [TEST]" or ""
            nodeMapToolbar._stat:SetText(string.format("%d zones · %dN%s", bIdx, totalNodes, pTag))
        end
    end
end

function NodeMap.RecordPin(nodeName, isNewVein, lootedItemID, lootedQty)
    if not AM.region then return end
    if type(AM.region.nodePins) ~= "table" then AM.region.nodePins = {} end
    if type(nodeName) ~= "string" or nodeName == "" or nodeName:find("^Node #") then return end
    local mapID, x, y = getPlayerOpenWorldCoords()
    if not mapID or not x or not y then return end

    local cat, _, _, _, rank = classifyNodeStyle(nodeName)
    if not cat then return end
    local zoneList = AM.region.nodePins[mapID]
    if type(zoneList) ~= "table" then
        zoneList = {}
        AM.region.nodePins[mapID] = zoneList
    end

    local pin = nil
    for i = 1, #zoneList do
        local p = zoneList[i]
        if type(p) == "table" and p.cat == cat and p.x and p.y then
            local dx = p.x - x
            local dy = p.y - y
            if (dx * dx + dy * dy) <= NODE_MERGE_RADIUS_SQ then
                pin = p
                break
            end
        end
    end

    local now = time()
    if not pin then
        if #zoneList >= MAX_PINS_PER_ZONE then return end
        pin = {
            x = x,
            y = y,
            cat = cat,
            name = nodeName,
            zone = (GetRealZoneText and GetRealZoneText()) or "",
            veins = 1,
            nodes = { [nodeName] = 1 },
            drops = {},
            lastT = now,
        }
        table.insert(zoneList, pin)
    else
        pin.lastT = now
        if type(pin.nodes) ~= "table" then pin.nodes = {} end
        if isNewVein then
            pin.veins = (pin.veins or 0) + 1
            pin.nodes[nodeName] = (pin.nodes[nodeName] or 0) + 1
        elseif not pin.nodes[nodeName] then
            pin.nodes[nodeName] = 1
        end
        local _, _, _, _, curRank = classifyNodeStyle(pin.name)
        if rank and curRank and rank > curRank then
            pin.name = nodeName
        end
    end

    if lootedItemID and lootedItemID > 0 and lootedQty and lootedQty > 0 then
        if type(pin.drops) ~= "table" then pin.drops = {} end
        pin.drops[lootedItemID] = (pin.drops[lootedItemID] or 0) + lootedQty
    end

    if WorldMapFrame and WorldMapFrame:IsShown() then
        NodeMap.Refresh()
    end
end

function NodeMap.TogglePreview()
    if nodePreviewPins then
        nodePreviewPins = nil
        print("|cff38bdf8[Azeroth Meteorology]|r Node map preview cleared.")
        NodeMap.Refresh()
        return
    end
    local mapID, px, py = getPlayerOpenWorldCoords()
    mapID = mapID or 1434
    px = px or 0.35
    py = py or 0.28
    local z = (GetRealZoneText and GetRealZoneText()) or "Stranglethorn Vale"
    local now = time()
    local clamp = function(v) return math.max(0.08, math.min(0.92, v)) end
    nodePreviewPins = {
        [mapID] = {
            { x = clamp(px + 0.03), y = clamp(py + 0.02), cat = "ORE",  name = "Iron Deposit",           zone = z, veins = 3, nodes = { ["Iron Deposit"] = 3 }, drops = { [2772] = 7, [2838] = 4 }, lastT = now - 180, isPreview = true },
            { x = clamp(px - 0.04), y = clamp(py - 0.02), cat = "ORE",  name = "Gold Vein",              zone = z, veins = 2, nodes = { ["Iron Deposit"] = 1, ["Gold Vein"] = 1 }, drops = { [2776] = 3, [2772] = 2 }, lastT = now - 600, isPreview = true },
            { x = clamp(px + 0.06), y = clamp(py - 0.04), cat = "HERB", name = "Fadeleaf",               zone = z, veins = 2, nodes = { ["Fadeleaf"] = 2 }, drops = { [3818] = 4 }, lastT = now - 900, isPreview = true },
            { x = clamp(px - 0.02), y = clamp(py + 0.05), cat = "FISH", name = "Oily Blackmouth School", zone = z, veins = 2, nodes = { ["Oily Blackmouth School"] = 2 }, drops = { [6358] = 6 }, lastT = now - 1200, isPreview = true },
            { x = clamp(px + 0.05), y = clamp(py + 0.06), cat = "FISH", name = "Floating Wreckage",      zone = z, veins = 1, nodes = { ["Floating Wreckage"] = 1 }, drops = { [21113] = 2 }, lastT = now - 1500, isPreview = true },
        },
    }
    print("|cff38bdf8[Azeroth Meteorology]|r Node map preview ON — press M to inspect Ore (Fe/Au), Herb (H) & Fishing Pool (Fi/Wr) pins! Run /am nodetest again to clear.")
    NodeMap.Refresh()
end

local function hookNodeWorldMap()
    if nodeMapHooked or not WorldMapFrame then return end
    nodeMapHooked = true
    WorldMapFrame:HookScript("OnShow", function()
        C_Timer.After(0.05, NodeMap.Refresh)
    end)
    if hooksecurefunc and WorldMapFrame.OnMapChanged then
        hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
            C_Timer.After(0.05, NodeMap.Refresh)
        end)
    end
end

AM.Subscribe(function(event)
    if event == "DB_READY" then
        hookNodeWorldMap()
    end
end)
