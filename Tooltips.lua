local _, AM = ...

AM.Tooltips = {}
local Tooltips = AM.Tooltips

local function isSecret(v)
    return issecretvalue and issecretvalue(v)
end

local function extractItemID(tooltip, data)
    if data and (not isSecret(data.id)) and type(data.id) == "number" and data.id > 0 then
        return data.id
    end
    if tooltip and tooltip.GetItem then
        local ok, _, link = pcall(tooltip.GetItem, tooltip)
        if ok and (not isSecret(link)) and type(link) == "string" then
            local id = tonumber(link:match("item:(%d+)"))
            if id and id > 0 then return id end
        end
    end
    return nil
end

local function appendMarketLines(tooltip, itemID)
    if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
    if not AM.settings or not AM.settings.showTooltips then return end
    if AM.settings.shiftOnlyTooltips == true and not (IsShiftKeyDown and IsShiftKeyDown()) then return end
    if not AM.region or not AM.Stats or not AM.Stats.GetItemMarketSummary then return end
    if not itemID or itemID <= 0 then return end

    local sum = AM.Stats.GetItemMarketSummary(itemID)
    local itemName = AM.Core.GetItemInfo(itemID)
    local basis = (AM.Ledger and AM.Ledger.GetPurchaseBasis) and AM.Ledger.GetPurchaseBasis(itemID, itemName) or nil
    local sale = (AM.Ledger and AM.Ledger.GetSaleStats) and AM.Ledger.GetSaleStats(itemID, itemName) or nil
    local smeltBasis = (not basis) and (AM.Ledger and AM.Ledger.GetSmeltCostBasis) and AM.Ledger.GetSmeltCostBasis(itemID, itemName) or nil
    local de = (AM.Stats and AM.Stats.GetDisenchantValue) and AM.Stats.GetDisenchantValue(itemID) or nil
    local owned = (AM.Ledger and AM.Ledger.GetOwnedSummary) and AM.Ledger.GetOwnedSummary(itemID) or nil
    local hasData = (sum and (sum.min or sum.median)) or basis or sale or smeltBasis or de or owned
    if not hasData then
        tooltip:AddLine(" ")
        tooltip:AddDoubleLine(
            "Azeroth Meteorology",
            "Item ID: " .. tostring(itemID),
            0.22, 0.74, 0.97,
            0.58, 0.64, 0.72
        )
        return
    end
    sum = sum or {}

    tooltip:AddLine(" ")

    local rightBadge = ""
    local rR, rG, rB = 0.58, 0.64, 0.72
    if sum.vendorFlipProfit and sum.vendorFlipProfit > 0 then
        rightBadge = "VENDOR FLIP +" .. AM.Core.FormatGold(sum.vendorFlipProfit, true)
        rR, rG, rB = 0.20, 0.83, 0.60
    elseif de and de.deVsAh and de.deVsAh >= 100 then
        rightBadge = "DE SNIPE +" .. AM.Core.FormatGold(de.deVsAh, true)
        rR, rG, rB = 0.85, 0.27, 0.94
    elseif sum.isVendorFloor and de and de.bestAction == "DE" then
        rightBadge = "DISENCHANT"
        rR, rG, rB = 0.85, 0.27, 0.94
    elseif sum.isVendorFloor then
        rightBadge = "VENDOR FLOOR"
        rR, rG, rB = 0.96, 0.36, 0.36
    elseif sum.deltaPct and sum.samples >= 2 then
        if sum.deltaPct <= -20 then
            rightBadge = string.format("DISLOC %.0f%%", sum.deltaPct)
            rR, rG, rB = 0.22, 0.74, 0.97
        elseif sum.deltaPct >= 20 then
            rightBadge = string.format("HOT +%.0f%%", sum.deltaPct)
            rR, rG, rB = 0.20, 0.83, 0.60
        end
    end

    local headerLeft = "Azeroth Meteorology  |cff94a3b8ID " .. tostring(itemID) .. "|r"
    if rightBadge ~= "" then
        tooltip:AddDoubleLine(headerLeft, rightBadge, 0.22, 0.74, 0.97, rR, rG, rB)
    else
        tooltip:AddLine(headerLeft, 0.22, 0.74, 0.97)
    end

    if sum.min then
        local supply = ""
        if sum.qty and sum.qty > 0 then
            supply = string.format("x%s (%dL)", AM.Core.FormatQty(sum.qty), sum.listings or 1)
        end
        tooltip:AddDoubleLine(
            "  Cheapest AH: " .. AM.Core.FormatGoldColored(sum.min),
            supply,
            0.89, 0.91, 0.94,
            0.58, 0.64, 0.72
        )
    end

    if sum.median and sum.samples >= 2 then
        local dStr = ""
        local dR, dG, dB = 0.58, 0.64, 0.72
        if sum.deltaPct then
            dStr = string.format("%+.0f%% (%d scans)", sum.deltaPct, sum.samples)
            if sum.deltaPct >= 8 then
                dR, dG, dB = 0.20, 0.83, 0.60
            elseif sum.deltaPct <= -8 then
                dR, dG, dB = 0.96, 0.36, 0.36
            else
                dR, dG, dB = 0.96, 0.62, 0.04
            end
        else
            dStr = string.format("(%d scans)", sum.samples)
        end
        tooltip:AddDoubleLine(
            "  Typical Price: " .. AM.Core.FormatGoldColored(sum.median),
            dStr,
            0.75, 0.82, 0.90,
            dR, dG, dB
        )
        if sum.histLow and sum.histHigh and sum.histHigh > sum.histLow then
            tooltip:AddDoubleLine(
                "  Seen Range: " .. AM.Core.FormatGoldColored(sum.histLow, true) .. " - " .. AM.Core.FormatGoldColored(sum.histHigh, true),
                "Low - High",
                0.75, 0.82, 0.90,
                0.50, 0.58, 0.68
            )
        end
    end

    local wlEntry = AM.Core and AM.Core.GetWatchlist and AM.Core.GetWatchlist()[itemID]
    local effTarget, tgtLabel, isPct = AM.Core.GetEffectiveWatchTarget(wlEntry, sum.median)
    if tgtLabel then
        local isHit = (effTarget and effTarget > 0 and sum.min and sum.min > 0 and sum.min <= effTarget)
        local leftStr = isPct
            and ("  Deal Alert: <= " .. tgtLabel .. (effTarget and (" (~" .. AM.Core.FormatGoldColored(effTarget) .. ")") or " vs typical"))
            or ("  Deal Alert: <= " .. AM.Core.FormatGoldColored(effTarget))
        tooltip:AddDoubleLine(
            leftStr,
            isHit and "DEAL HIT!" or "Watching",
            0.75, 0.82, 0.90,
            isHit and 0.20 or 0.58, isHit and 0.83 or 0.64, isHit and 0.60 or 0.72
        )
    end

    if sum.frontTag and sum.frontTag ~= "STEADY" then
        local fR, fG, fB = 0.58, 0.64, 0.72
        local desc = ""
        if sum.frontTag == "SURGE" then
            fR, fG, fB = 0.20, 0.83, 0.60
            desc = "Price rising + supply draining"
        elseif sum.frontTag == "DRAIN" then
            fR, fG, fB = 0.22, 0.74, 0.97
            desc = "Supply draining fast"
        elseif sum.frontTag == "FLOOD" then
            fR, fG, fB = 0.96, 0.36, 0.36
            desc = "Supply flooding + price falling"
        end
        tooltip:AddDoubleLine("  Front: " .. sum.frontTag, desc, fR, fG, fB, 0.58, 0.64, 0.72)
    end

    if AM.Stats and AM.Stats.GetSupplyVelocity then
        local vel = AM.Stats.GetSupplyVelocity(itemID)
        if vel and vel.tier then
            local vR, vG, vB = 0.58, 0.64, 0.72
            if vel.tier == "FAST" then
                vR, vG, vB = 0.20, 0.83, 0.60
            elseif vel.tier == "MED" then
                vR, vG, vB = 0.22, 0.74, 0.97
            else
                vR, vG, vB = 0.96, 0.62, 0.04
            end
            tooltip:AddDoubleLine(
                "  Supply Burn: " .. vel.tier,
                string.format("%.0f%%/scan · ~%su", vel.burnPct or 0, AM.Core.FormatQty(math.floor((vel.avgDropUnits or 0) + 0.5))),
                vR, vG, vB,
                0.58, 0.64, 0.72
            )
        end
    end

    -- Personal Buy Avg (with open flip-lot holding) & Sell Avg (net after 5% cut + flip spread)
    local myAvgBuy = nil
    if basis then
        local avgBuy = (basis.avgUnit and basis.avgUnit > 0) and basis.avgUnit or basis.lastUnit
        if avgBuy and avgBuy > 0 then
            myAvgBuy = avgBuy
            local totQ = tonumber(basis.totalQty) or 1
            local openQ = tonumber(basis.openQty) or 0
            local openC = tonumber(basis.openCost) or 0
            local refBuy = avgBuy
            local leftLbl
            if totQ > 1 then
                if openQ > 0 and openC > 0 and openQ ~= totQ then
                    local openAvg = math.floor((openC / openQ) + 0.5)
                    refBuy = openAvg
                    leftLbl = string.format("  Your Buy Avg: %s (x%d · hold %d @ %s)",
                        AM.Core.FormatGoldColored(avgBuy), totQ, openQ, AM.Core.FormatGold(openAvg, true))
                else
                    leftLbl = string.format("  Your Buy Avg: %s (x%d)", AM.Core.FormatGoldColored(avgBuy), totQ)
                end
            else
                leftLbl = "  You Paid: " .. AM.Core.FormatGoldColored(avgBuy)
            end
            if sum.min and sum.min > 0 then
                local diff = sum.min - refBuy
                local pct = (diff / refBuy) * 100
                local sign = diff >= 0 and "+" or ""
                local pR, pG, pB = (diff >= 0) and 0.20 or 0.96, (diff >= 0) and 0.83 or 0.36, (diff >= 0) and 0.60 or 0.36
                tooltip:AddDoubleLine(
                    leftLbl,
                    string.format("%s%s (%+.0f%% vs AH)", sign, AM.Core.FormatGold(diff, true), pct),
                    0.75, 0.82, 0.90,
                    pR, pG, pB
                )
            else
                tooltip:AddLine(leftLbl, 0.75, 0.82, 0.90)
            end

            -- Last Recorded Buy (shows marginal flip cost vs all-time average & live AH)
            local lastUnit = tonumber(basis.lastUnit) or 0
            if totQ > 1 and lastUnit > 0 then
                local lastQty = tonumber(basis.lastQty) or 0
                local lastT = tonumber(basis.lastT) or 0
                local metaParts = {}
                if lastQty > 0 then
                    table.insert(metaParts, "x" .. AM.Core.FormatQty(lastQty))
                end
                if lastT > 0 then
                    local age = math.max(0, time() - lastT)
                    if age < 3600 then
                        table.insert(metaParts, string.format("%dm ago", math.max(1, math.floor(age / 60))))
                    elseif age < 172800 then
                        table.insert(metaParts, string.format("%dh ago", math.floor(age / 3600)))
                    else
                        table.insert(metaParts, string.format("%dd ago", math.floor(age / 86400)))
                    end
                end
                local metaStr = (#metaParts > 0) and (" (" .. table.concat(metaParts, " · ") .. ")") or ""
                local leftLast = "  Last Buy: " .. AM.Core.FormatGoldColored(lastUnit) .. metaStr

                if sum.min and sum.min > 0 then
                    local lDiff = sum.min - lastUnit
                    local lPct = (lDiff / lastUnit) * 100
                    local lSign = lDiff >= 0 and "+" or ""
                    local lR, lG, lB = (lDiff >= 0) and 0.20 or 0.96, (lDiff >= 0) and 0.83 or 0.36, (lDiff >= 0) and 0.60 or 0.36
                    tooltip:AddDoubleLine(
                        leftLast,
                        string.format("%s%s (%+.0f%% vs AH)", lSign, AM.Core.FormatGold(lDiff, true), lPct),
                        0.68, 0.76, 0.86,
                        lR, lG, lB
                    )
                elseif avgBuy > 0 and lastUnit ~= avgBuy then
                    local aPct = ((lastUnit - avgBuy) / avgBuy) * 100
                    local aR, aG, aB = (aPct <= 0) and 0.20 or 0.96, (aPct <= 0) and 0.83 or 0.62, (aPct <= 0) and 0.60 or 0.04
                    tooltip:AddDoubleLine(
                        leftLast,
                        string.format("%+.0f%% vs avg", aPct),
                        0.68, 0.76, 0.86,
                        aR, aG, aB
                    )
                else
                    tooltip:AddLine(leftLast, 0.68, 0.76, 0.86)
                end
            end
        end
    end

    if (not myAvgBuy) and smeltBasis and smeltBasis.unitCost and smeltBasis.unitCost > 0 then
        local leftSmelt = string.format("  Your Smelt Cost: %s (%s)", AM.Core.FormatGoldColored(smeltBasis.unitCost), smeltBasis.label)
        if sum.min and sum.min > 0 then
            local netAh = math.floor(sum.min * 0.95)
            local diff = netAh - smeltBasis.unitCost
            local pct = (diff / smeltBasis.unitCost) * 100
            local sign = diff >= 0 and "+" or ""
            local pR, pG, pB = (diff >= 0) and 0.20 or 0.96, (diff >= 0) and 0.83 or 0.36, (diff >= 0) and 0.60 or 0.36
            tooltip:AddDoubleLine(
                leftSmelt,
                string.format("%s%s (%+.0f%% net AH)", sign, AM.Core.FormatGold(diff, true), pct),
                0.96, 0.72, 0.25,
                pR, pG, pB
            )
        else
            tooltip:AddLine(leftSmelt, 0.96, 0.72, 0.25)
        end
    end

    if sale and sale.avgNet and sale.avgNet > 0 then
        local sQty = tonumber(sale.totalQty) or 1
        local leftSale = string.format("  Your Sell Avg: %s (x%d net)", AM.Core.FormatGoldColored(sale.avgNet), sQty)
        local fQty = tonumber(sale.flipQty) or 0
        local fCost = tonumber(sale.flipCost) or 0
        local fProfit = tonumber(sale.flipProfit) or 0
        if fQty > 0 and fCost > 0 then
            -- Honest realized open-lot flip P&L (only counts units you actually bought, never inflated by farmed stock)
            local perUnit = math.floor((fProfit / fQty) + 0.5)
            local fPct = (fProfit / fCost) * 100
            local sign = perUnit >= 0 and "+" or ""
            local sR, sG, sB = (fProfit >= 0) and 0.20 or 0.96, (fProfit >= 0) and 0.83 or 0.36, (fProfit >= 0) and 0.60 or 0.36
            tooltip:AddDoubleLine(
                leftSale,
                string.format("Flip %s%s/ea (%+.0f%% · x%d)", sign, AM.Core.FormatGold(perUnit, true), fPct, fQty),
                0.75, 0.82, 0.90,
                sR, sG, sB
            )
        elseif myAvgBuy and myAvgBuy > 0 then
            -- Proxy spread when no matched flip lot exists yet (e.g. sold farmed stock before buying)
            local spread = sale.avgNet - myAvgBuy
            local spPct = (spread / myAvgBuy) * 100
            local sign = spread >= 0 and "+" or ""
            local sR, sG, sB = (spread >= 0) and 0.20 or 0.96, (spread >= 0) and 0.83 or 0.36, (spread >= 0) and 0.60 or 0.36
            tooltip:AddDoubleLine(
                leftSale,
                string.format("~%s%s/ea (%+.0f%% avg)", sign, AM.Core.FormatGold(spread, true), spPct),
                0.75, 0.82, 0.90,
                sR, sG, sB
            )
        elseif smeltBasis and smeltBasis.unitCost and smeltBasis.unitCost > 0 then
            -- Smelted bar sold against personal ore buy average
            local spread = sale.avgNet - smeltBasis.unitCost
            local spPct = (spread / smeltBasis.unitCost) * 100
            local sign = spread >= 0 and "+" or ""
            local sR, sG, sB = (spread >= 0) and 0.20 or 0.96, (spread >= 0) and 0.83 or 0.36, (spread >= 0) and 0.60 or 0.36
            tooltip:AddDoubleLine(
                leftSale,
                string.format("Smelt %s%s/ea (%+.0f%%)", sign, AM.Core.FormatGold(spread, true), spPct),
                0.75, 0.82, 0.90,
                sR, sG, sB
            )
        else
            tooltip:AddDoubleLine(
                leftSale,
                "+" .. AM.Core.FormatGold(sale.totalNet or sale.avgNet, true) .. " total",
                0.75, 0.82, 0.90,
                0.22, 0.74, 0.97
            )
        end
    end

    -- Disenchant Expected Value vs Vendor / AH (BoE Greens & Blues)
    if de and de.netEV and de.netEV > 0 then
        local calStr = de.calibrated and string.format(" (n=%d)", de.empCasts or 0) or ""
        local leftTxt = "  Disenchant EV: " .. AM.Core.FormatGoldColored(de.netEV, true) .. calStr
        local rightTxt, dr, dg, db
        if de.bestAction == "DE" then
            if de.deVsVendor and de.deVsVendor > 0 then
                rightTxt = "DE (+" .. AM.Core.FormatGold(de.deVsVendor, true) .. " vs NPC)"
            else
                rightTxt = "DE (" .. tostring(de.topMatName or "Mats") .. ")"
            end
            dr, dg, db = 0.85, 0.27, 0.94
        elseif de.bestAction == "VENDOR" then
            local loss = (de.vendor or 0) - de.netEV
            rightTxt = (loss > 0) and ("VENDOR (+" .. AM.Core.FormatGold(loss, true) .. " over DE)") or "VENDOR"
            dr, dg, db = 0.96, 0.62, 0.04
        else
            rightTxt = "POST AH (beats DE)"
            dr, dg, db = 0.22, 0.74, 0.97
        end
        tooltip:AddDoubleLine(leftTxt, rightTxt, 0.75, 0.82, 0.90, dr, dg, db)
    end

    -- Raw Ore vs Smelted Bar & Alloy (Bronze / Steel) comparisons
    if AM.CraftProfit and AM.CraftProfit.GetSmeltComparison then
        local sm = AM.CraftProfit.GetSmeltComparison(itemID)
        if sm then
            local sign = sm.diff >= 0 and "+" or ""
            local lbl = (sm.mode == "ORE") and ("  Smelt -> " .. sm.targetName .. ":") or "  Vs. Raw Ore:"
            local tag = sm.shouldSmelt and "SMELT" or "SELL RAW"
            local sR, sG, sB = sm.shouldSmelt and 0.20 or 0.96, sm.shouldSmelt and 0.83 or 0.62, sm.shouldSmelt and 0.60 or 0.04
            tooltip:AddDoubleLine(
                lbl,
                string.format("%s%s (%+.0f%% · %s)", sign, AM.Core.FormatGold(sm.diff, true), sm.pct or 0, tag),
                0.75, 0.82, 0.90,
                sR, sG, sB
            )
        end
    end
    if AM.CraftProfit and AM.CraftProfit.GetAlloyComparison then
        local al = AM.CraftProfit.GetAlloyComparison(itemID)
        if al then
            local sign = al.diff >= 0 and "+" or ""
            local aR, aG, aB = al.shouldAlloy and 0.20 or 0.96, al.shouldAlloy and 0.83 or 0.62, al.shouldAlloy and 0.60 or 0.04
            tooltip:AddDoubleLine(
                al.label,
                string.format("%s%s (%+.0f%% · %s)", sign, AM.Core.FormatGold(al.diff, true), al.pct or 0, al.tag),
                0.75, 0.82, 0.90,
                aR, aG, aB
            )
        end
    end

    -- Known Profession Craft Profit (when any character knows a recipe producing this item)
    if AM.CraftProfit and AM.CraftProfit.GetKnownCraftSummary then
        local cr = AM.CraftProfit.GetKnownCraftSummary(itemID)
        if cr and cr.profit ~= nil then
            local sign = cr.profit >= 0 and "+" or ""
            local cR, cG, cB = (cr.profit >= 0) and 0.20 or 0.96, (cr.profit >= 0) and 0.83 or 0.36, (cr.profit >= 0) and 0.60 or 0.36
            local who = (cr.crafter and cr.crafter ~= "") and (" (" .. cr.crafter .. ")") or ""
            tooltip:AddDoubleLine(
                "  Craft Cost" .. who .. ": " .. AM.Core.FormatGoldColored(cr.matCost, true),
                string.format("%s%s (%+.0f%% · %s)", sign, AM.Core.FormatGold(cr.profit, true), cr.roiPct or 0, cr.profit >= 0 and "CRAFT" or "BUY"),
                0.75, 0.82, 0.90,
                cR, cG, cB
            )
        end
    end

    -- Cross-alt ownership rollup (bags + bank + active AH orders across all characters)
    if owned and owned.total and owned.total > 0 then
        local rightStr = owned.text or ""
        if #rightStr > 44 then
            rightStr = rightStr:sub(1, 41) .. "..."
        end
        tooltip:AddDoubleLine(
            "  Owned (" .. AM.Core.FormatQty(owned.total) .. "):",
            rightStr,
            0.75, 0.82, 0.90,
            0.22, 0.74, 0.97
        )
    end
end

local function appendMobLines(tooltip, unit, data)
    if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
    if InCombatLockdown and InCombatLockdown() then return end
    if not AM.settings or not AM.settings.showTooltips then return end
    if AM.settings.shiftOnlyTooltips == true and not (IsShiftKeyDown and IsShiftKeyDown()) then return end
    if not AM.MobLoot or not AM.MobLoot.EvaluateMob then return end

    local guid = nil
    if data and (not isSecret(data.guid)) and type(data.guid) == "string" then
        guid = data.guid
    elseif unit and (not isSecret(unit)) and UnitGUID then
        local ok, g = pcall(UnitGUID, unit)
        if ok and (not isSecret(g)) and type(g) == "string" then guid = g end
    elseif UnitGUID then
        local ok, g = pcall(UnitGUID, "mouseover")
        if ok and (not isSecret(g)) and type(g) == "string" then guid = g end
    end
    if not guid then return end
    local npcID = AM.MobLoot.ParseNpcID(guid)
    if not npcID then return end

    local ev = AM.MobLoot.EvaluateMob(npcID)
    if not ev then return end

    tooltip:AddLine(" ")
    if not ev.calibrated then
        tooltip:AddDoubleLine(
            "Azeroth Meteorology",
            string.format("Calibrating (%d/%d)", ev.kills, ev.calibrationTarget or 10),
            0.22, 0.74, 0.97,
            0.58, 0.64, 0.72
        )
        tooltip:AddDoubleLine(
            "  Est. Value / Kill:",
            "~" .. AM.Core.FormatGoldColored(ev.evPerKill, true),
            0.75, 0.82, 0.90,
            0.96, 0.62, 0.04
        )
        if ev.skinDrops and ev.skinDrops[1] then
            local sp = {}
            for _, sd in ipairs(ev.skinDrops) do
                table.insert(sp, string.format("%s (%.0f%%)", sd.name, sd.ratePct))
            end
            tooltip:AddLine("  Skins: " .. table.concat(sp, ", "), 0.96, 0.62, 0.04)
        end
    else
        tooltip:AddDoubleLine(
            "Azeroth Meteorology",
            string.format("~%s / kill (n=%d)", AM.Core.FormatGoldColored(ev.evPerKill, true), ev.kills),
            0.22, 0.74, 0.97,
            0.20, 0.83, 0.60
        )
        if AM.MobLoot.GetCalibratedRank then
            local rank, totalCal, tier = AM.MobLoot.GetCalibratedRank(npcID)
            if rank and totalCal and totalCal >= 3 then
                if tier == "MOST_WANTED" then
                    tooltip:AddDoubleLine(
                        "  * AZEROTH'S MOST WANTED",
                        string.format("#1 / %d calibrated", totalCal),
                        1.00, 0.84, 0.00,
                        1.00, 0.84, 0.00
                    )
                elseif tier == "HIGH_BOUNTY" then
                    tooltip:AddDoubleLine(
                        "  HIGH BOUNTY",
                        string.format("#%d / %d calibrated", rank, totalCal),
                        0.20, 0.83, 0.60,
                        0.20, 0.83, 0.60
                    )
                elseif tier == "LOW_BOUNTY" then
                    tooltip:AddDoubleLine(
                        "  Low Bounty",
                        string.format("#%d / %d calibrated", rank, totalCal),
                        0.58, 0.64, 0.72,
                        0.58, 0.64, 0.72
                    )
                else
                    tooltip:AddDoubleLine(
                        "  Bounty Rank",
                        string.format("#%d / %d calibrated", rank, totalCal),
                        0.22, 0.74, 0.97,
                        0.75, 0.82, 0.90
                    )
                end
            end
        end
        if ev.minCoin and ev.maxCoin then
            local coinRange = (ev.minCoin == ev.maxCoin) and AM.Core.FormatGoldColored(ev.minCoin, true)
                or (AM.Core.FormatGoldColored(ev.minCoin, true) .. " - " .. AM.Core.FormatGoldColored(ev.maxCoin, true))
            tooltip:AddDoubleLine(
                "  Coin: " .. coinRange,
                "Avg " .. AM.Core.FormatGoldColored(ev.avgCoin, true),
                0.85, 0.90, 0.95,
                0.58, 0.64, 0.72
            )
        end
        if ev.topDrops and ev.topDrops[1] then
            local d1 = ev.topDrops[1]
            local topTxt = string.format("%s (%.0f%%)", d1.name, d1.ratePct)
            if ev.topDrops[2] then
                topTxt = topTxt .. string.format(", %s (%.0f%%)", ev.topDrops[2].name, ev.topDrops[2].ratePct)
            end
            tooltip:AddLine("  Top: " .. topTxt, 0.75, 0.82, 0.90)
        end
        if ev.skinDrops and ev.skinDrops[1] then
            local sp = {}
            for _, sd in ipairs(ev.skinDrops) do
                table.insert(sp, string.format("%s (%.0f%%)", sd.name, sd.ratePct))
            end
            tooltip:AddLine("  Skins: " .. table.concat(sp, ", "), 0.96, 0.62, 0.04)
        end
    end
end

-- Local weak-keyed state (never mutate Blizzard's global GameTooltip table -> zero 1.60.1 taint risk!)
local nodeShownTooltips = setmetatable({}, { __mode = "k" })
local lastShiftRefreshT = 0

local function appendNodeLines(tooltip)
    if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
    if InCombatLockdown and InCombatLockdown() then return end
    if not AM.settings or not AM.settings.showTooltips then return end
    if AM.settings.shiftOnlyTooltips == true and not (IsShiftKeyDown and IsShiftKeyDown()) then return end
    if not AM.MobLoot or not AM.MobLoot.EvaluateNodeByName then return end
    if nodeShownTooltips[tooltip] then return end

    -- Only run on world objects (skip item & unit tooltips; secret-safe!)
    if tooltip.GetItem then
        local okI, itemName = pcall(tooltip.GetItem, tooltip)
        if okI and (isSecret(itemName) or itemName) then return end
    end
    if tooltip.GetUnit then
        local okU, unitName = pcall(tooltip.GetUnit, tooltip)
        if okU and (isSecret(unitName) or unitName) then return end
    end

    local tName = tooltip.GetName and tooltip:GetName()
    local left1 = (type(tName) == "string" and _G[tName .. "TextLeft1"])
        or ((tooltip == GameTooltip) and GameTooltipTextLeft1 or nil)
    if not left1 or not left1.GetText then return end
    local okT, title = pcall(left1.GetText, left1)
    if not okT or isSecret(title) or type(title) ~= "string" or title == "" then return end

    local ev = AM.MobLoot.EvaluateNodeByName(title)
    if not ev then return end

    nodeShownTooltips[tooltip] = true
    tooltip:AddLine(" ")
    tooltip:AddDoubleLine(
        "Azeroth Meteorology",
        string.format("~%s / vein (n=%d)", AM.Core.FormatGoldColored(ev.evPerVein, true), ev.veins),
        0.22, 0.74, 0.97,
        0.20, 0.83, 0.60
    )
    if ev.topDrops and ev.topDrops[1] then
        local d1 = ev.topDrops[1]
        local topTxt = string.format("%s (%.0f%%)", d1.name, d1.ratePct)
        if ev.topDrops[2] then
            topTxt = topTxt .. string.format(", %s (%.0f%%)", ev.topDrops[2].name, ev.topDrops[2].ratePct)
        end
        tooltip:AddLine("  Top: " .. topTxt, 0.75, 0.82, 0.90)
    end
    tooltip:Show()
end

function Tooltips.Init()
    if Tooltips._hooked then return end
    Tooltips._hooked = true

    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
        and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            local itemID = extractItemID(tooltip, data)
            if itemID then
                appendMarketLines(tooltip, itemID)
            end
        end)
        if Enum.TooltipDataType.Unit then
            TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
                if InCombatLockdown and InCombatLockdown() then return end
                local unit = nil
                if tooltip and tooltip.GetUnit then
                    local ok, _, u = pcall(tooltip.GetUnit, tooltip)
                    if ok and (not isSecret(u)) then unit = u end
                end
                appendMobLines(tooltip, unit, data)
            end)
        end
        if Enum.TooltipDataType.Object then
            TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, function(tooltip)
                appendNodeLines(tooltip)
            end)
        end
    else
        local function onSetItem(tooltip)
            local itemID = extractItemID(tooltip, nil)
            if itemID then
                appendMarketLines(tooltip, itemID)
            end
        end
        if GameTooltip and GameTooltip.HookScript then
            GameTooltip:HookScript("OnTooltipSetItem", onSetItem)
            GameTooltip:HookScript("OnTooltipSetUnit", function(tooltip)
                if InCombatLockdown and InCombatLockdown() then return end
                local unit = nil
                if tooltip and tooltip.GetUnit then
                    local ok, _, u = pcall(tooltip.GetUnit, tooltip)
                    if ok and (not isSecret(u)) then unit = u end
                end
                appendMobLines(tooltip, unit, nil)
            end)
        end
        if ItemRefTooltip and ItemRefTooltip.HookScript then
            ItemRefTooltip:HookScript("OnTooltipSetItem", onSetItem)
        end
    end

    -- World-object (ore vein / herb) hover hook (out-of-combat safe)
    if GameTooltip and GameTooltip.HookScript then
        GameTooltip:HookScript("OnShow", function(tooltip)
            appendNodeLines(tooltip)
        end)
        GameTooltip:HookScript("OnHide", function(tooltip)
            nodeShownTooltips[tooltip] = nil
        end)
        GameTooltip:HookScript("OnTooltipCleared", function(tooltip)
            nodeShownTooltips[tooltip] = nil
        end)
    end

    -- Live Shift-refresh for unit & world-object tooltips (WoW only auto-refreshes item tooltips on Shift)
    local modFrame = CreateFrame("Frame")
    pcall(modFrame.RegisterEvent, modFrame, "MODIFIER_STATE_CHANGED")
    modFrame:SetScript("OnEvent", function(_, _, key)
        if key ~= "LSHIFT" and key ~= "RSHIFT" then return end
        if not AM.settings or not AM.settings.showTooltips or AM.settings.shiftOnlyTooltips ~= true then return end
        if InCombatLockdown and InCombatLockdown() then return end
        if not GameTooltip or not GameTooltip:IsShown() then return end
        if GameTooltip.IsForbidden and GameTooltip:IsForbidden() then return end

        local now = GetTime and GetTime() or 0
        if lastShiftRefreshT == now then return end

        local unit = nil
        if GameTooltip.GetUnit then
            local okU, _, u = pcall(GameTooltip.GetUnit, GameTooltip)
            if okU and (not isSecret(u)) and type(u) == "string" and u ~= "" then unit = u end
        end
        if unit then
            local exists = (not UnitExists) or select(2, pcall(UnitExists, unit))
            if exists then
                lastShiftRefreshT = now
                if GameTooltip.SetUnit then
                    pcall(GameTooltip.SetUnit, GameTooltip, unit)
                elseif GameTooltip.RefreshData then
                    pcall(GameTooltip.RefreshData, GameTooltip)
                end
            end
            return
        end

        -- World object (ore/herb/fishing pool): skip item tooltips since WoW refreshes those natively
        if GameTooltip.GetItem then
            local okI, itemName = pcall(GameTooltip.GetItem, GameTooltip)
            if okI and (isSecret(itemName) or itemName) then return end
        end
        lastShiftRefreshT = now
        if IsShiftKeyDown and IsShiftKeyDown() then
            nodeShownTooltips[GameTooltip] = nil
            appendNodeLines(GameTooltip)
        elseif nodeShownTooltips[GameTooltip] then
            nodeShownTooltips[GameTooltip] = nil
            if GameTooltip.RefreshData then
                pcall(GameTooltip.RefreshData, GameTooltip)
            end
        end
    end)
end

AM.Subscribe(function(event)
    if event == "DB_READY" then
        Tooltips.Init()
    end
end)
