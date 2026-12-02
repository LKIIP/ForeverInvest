local _, ns = ...

--------------------------------------------------------------------------------
-- ForeverInvest Main Window & Minimap Button
--------------------------------------------------------------------------------

local mainFrame = nil
local selectedLotKey = nil       -- specific lot key ("lot_1"), or nil
local selectedGroupItemID = nil  -- itemID when viewing combined averaged graph across multiple lots
local expandedGroups = {}        -- [itemID] = true when multi-lot dropdown is expanded
local sidebarMode = "active"     -- "active" | "sold"
local selectedSoldIndex = nil
local rowPool = {}
local ShowRecordSalePopup -- forward declaration

local function StyleBackdrop(frame, bgR, bgG, bgB, bgA, borderR, borderG, borderB)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    frame:SetBackdropColor(bgR or 0.09, bgG or 0.10, bgB or 0.14, bgA or 0.96)
    frame:SetBackdropBorderColor(borderR or 0.25, borderG or 0.28, borderB or 0.36, 1)
end

local function CreateStyledButton(parent, width, height, text)
    local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
    btn:SetSize(width, height)
    StyleBackdrop(btn, 0.16, 0.19, 0.26, 1, 0.32, 0.37, 0.48)

    btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.label:SetPoint("CENTER")
    btn.label:SetText(text)
    btn.label:SetTextColor(0.92, 0.95, 1.0)

    btn:SetScript("OnEnter", function(self)
        self:SetBackdropColor(0.22, 0.27, 0.36, 1)
    end)
    btn:SetScript("OnLeave", function(self)
        self:SetBackdropColor(0.16, 0.19, 0.26, 1)
    end)

    return btn
end

local function CreateStyledEditBox(parent, width, height, placeholder)
    local eb = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    eb:SetSize(width, height)
    eb:SetAutoFocus(false)
    eb:SetFontObject("ChatFontNormal")
    eb:SetTextInsets(6, 6, 0, 0)
    StyleBackdrop(eb, 0.06, 0.07, 0.10, 1, 0.28, 0.32, 0.42)

    eb.placeholder = eb:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    eb.placeholder:SetPoint("LEFT", eb, "LEFT", 7, 0)
    eb.placeholder:SetText(placeholder or "")

    eb:SetScript("OnTextChanged", function(self)
        if self:GetText() == "" then
            self.placeholder:Show()
        else
            self.placeholder:Hide()
        end
    end)
    eb:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    return eb
end

--------------------------------------------------------------------------------
-- Refresh / Render Logic
--------------------------------------------------------------------------------

local function RefreshUI()
    if not mainFrame or not mainFrame:IsShown() then
        return
    end

    local profile = ns.GetProfile()

    -- 1. Header summary
    local totalWealth, totalCostBasis, totalProfit, roiPct, _, totalListingFees, _, _, _, unrealizedProfit, realizedProfit = ns.GetPortfolioTotals()
    local unColor = unrealizedProfit >= 0 and "|cff3ddc84" or "|cfff05c5c"
    local reColor = realizedProfit >= 0 and "|cff3ddc84" or "|cfff05c5c"
    mainFrame.summaryText:SetText(string.format(
        "Wealth: %s   |cff667085|||r   Unrealized: %s%s|r   |cff667085|||r   Realized: %s%s|r   |cff667085|||r   Total ROI: %+.1f%%",
        ns.FormatMoney(totalWealth),
        unColor,
        ns.FormatMoney(unrealizedProfit, true),
        reColor,
        ns.FormatMoney(realizedProfit, true),
        roiPct
    ))

    if ns.IsAuctionatorAvailable() then
        mainFrame.statusText:SetText("|cff3ddc84Auctionator Connected|r")
    else
        mainFrame.statusText:SetText("|cfff05c5cAuctionator Not Found|r")
    end

    -- 2. Sidebar mode tabs (Active vs Sold History)
    local soldCount = #(profile.soldHistory or {})
    mainFrame.soldTabBtn.label:SetText(string.format("Sold (%d)", soldCount))
    if sidebarMode == "active" then
        mainFrame.activeTabBtn:SetBackdropBorderColor(0.31, 0.82, 0.77, 1)
        mainFrame.activeTabBtn:SetBackdropColor(0.14, 0.22, 0.28, 1)
        mainFrame.soldTabBtn:SetBackdropBorderColor(0.25, 0.28, 0.36, 1)
        mainFrame.soldTabBtn:SetBackdropColor(0.11, 0.13, 0.18, 1)
        mainFrame.portfolioBtn:Show()
    else
        mainFrame.soldTabBtn:SetBackdropBorderColor(0.31, 0.82, 0.77, 1)
        mainFrame.soldTabBtn:SetBackdropColor(0.14, 0.22, 0.28, 1)
        mainFrame.activeTabBtn:SetBackdropBorderColor(0.25, 0.28, 0.36, 1)
        mainFrame.activeTabBtn:SetBackdropColor(0.11, 0.13, 0.18, 1)
        mainFrame.portfolioBtn:Hide()
    end

    -- Highlight Portfolio Overview button if neither a lot nor a multi-lot group is selected
    if sidebarMode == "active" and selectedLotKey == nil and selectedGroupItemID == nil then
        mainFrame.portfolioBtn:SetBackdropBorderColor(0.31, 0.82, 0.77, 1)
        mainFrame.portfolioBtn:SetBackdropColor(0.14, 0.22, 0.28, 1)
    else
        mainFrame.portfolioBtn:SetBackdropBorderColor(0.25, 0.28, 0.36, 1)
        mainFrame.portfolioBtn:SetBackdropColor(0.12, 0.14, 0.19, 1)
    end

    -- Reset stale selections
    if selectedLotKey and not profile.investments[selectedLotKey] then
        selectedLotKey = nil
    end
    if selectedGroupItemID and not ns.HasTrackedItem(selectedGroupItemID) then
        selectedGroupItemID = nil
    end
    if selectedSoldIndex and not (profile.soldHistory and profile.soldHistory[selectedSoldIndex]) then
        selectedSoldIndex = nil
    end

    for _, row in ipairs(rowPool) do
        row:Hide()
    end

    local scrollChild = mainFrame.listScrollChild
    local rowHeight = 42

    local function AcquireSidebarRow(idx)
        local row = rowPool[idx]
        if not row then
            row = CreateFrame("Button", nil, scrollChild, "BackdropTemplate")
            row:SetHeight(rowHeight - 4)
            StyleBackdrop(row, 0.11, 0.13, 0.18, 1, 0.22, 0.25, 0.33)

            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.icon:SetSize(26, 26)
            row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)

            row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            row.nameText:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, -1)
            row.nameText:SetPoint("RIGHT", row, "RIGHT", -6, 0)
            row.nameText:SetJustifyH("LEFT")
            row.nameText:SetWordWrap(false)

            row.subText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            row.subText:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6, 1)
            row.subText:SetPoint("RIGHT", row, "RIGHT", -6, 0)
            row.subText:SetJustifyH("LEFT")
            row.subText:SetWordWrap(false)

            rowPool[idx] = row
        end
        return row
    end

    if sidebarMode == "active" then
        -- Group open lots by itemID so multi-lot items fold neatly under an expandable parent row
        local groupsByID = {}
        local groupList = {}
        for _, inv in pairs(profile.investments) do
            local id = inv.itemID
            if id then
                if not groupsByID[id] then
                    groupsByID[id] = { itemID = id, name = inv.name or ("Item #" .. id), lots = {} }
                    table.insert(groupList, groupsByID[id])
                end
                table.insert(groupsByID[id].lots, inv)
            end
        end
        table.sort(groupList, function(a, b)
            return (a.name or "") < (b.name or "")
        end)

        local visualIdx = 0
        for _, group in ipairs(groupList) do
            table.sort(group.lots, function(a, b)
                local ta, tb = a.purchasedAt or 0, b.purchasedAt or 0
                if ta ~= tb then return ta < tb end
                return (a.lotKey or "") < (b.lotKey or "")
            end)

            if #group.lots == 1 then
                -- Single-lot item: render directly
                local inv = group.lots[1]
                visualIdx = visualIdx + 1
                local row = AcquireSidebarRow(visualIdx)
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((visualIdx - 1) * rowHeight))
                row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -((visualIdx - 1) * rowHeight))
                row.icon:SetSize(26, 26)
                row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)
                row.icon:SetTexture(inv.icon or 134400)
                row.nameText:SetText(string.format("%s |cff8b95a5x%d|r", inv.name or ("Item #" .. inv.itemID), inv.quantity or 1))

                local currentUnit, _, purchaseTotal, listingFee, _, netProfit, itemRoiPct = ns.GetInvestmentMetrics(inv)
                local pctStr = "|cff888888--|r"
                if (purchaseTotal + listingFee) > 0 then
                    local c = itemRoiPct >= 0 and "|cff3ddc84" or "|cfff05c5c"
                    pctStr = string.format("%s%+.1f%%|r", c, itemRoiPct)
                end
                local charTag = inv.addedBy and ("  |cff667085-|r " .. ns.FormatCharacterName(inv.addedBy, inv.addedByClass)) or ""
                row.subText:SetText(string.format("%s  %s%s", ns.FormatMoneyShort(currentUnit), pctStr, charTag))

                if selectedLotKey == inv.lotKey then
                    row:SetBackdropBorderColor(0.31, 0.82, 0.77, 1)
                    row:SetBackdropColor(0.15, 0.22, 0.28, 1)
                else
                    row:SetBackdropBorderColor(0.22, 0.25, 0.33, 1)
                    row:SetBackdropColor(0.11, 0.13, 0.18, 1)
                end

                row:SetScript("OnClick", function()
                    selectedGroupItemID = nil
                    selectedLotKey = inv.lotKey
                    RefreshUI()
                end)

                row:SetScript("OnEnter", function(self)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:ClearLines()
                    GameTooltip:AddLine(inv.link or inv.name or ("Item #" .. inv.itemID), 1, 1, 1)
                    GameTooltip:AddDoubleLine("Added by:", ns.FormatCharacterName(inv.addedBy, inv.addedByClass), 0.75, 0.8, 0.88, 1, 1, 1)
                    if inv.lastListedBy then
                        GameTooltip:AddDoubleLine("Last listed by:", ns.FormatCharacterName(inv.lastListedBy, inv.lastListedByClass), 0.75, 0.8, 0.88, 1, 1, 1)
                    end
                    GameTooltip:AddDoubleLine("Buy (unit):", ns.FormatMoney(inv.purchasePrice), 0.75, 0.8, 0.88, 1, 1, 1)
                    if listingFee > 0 then
                        GameTooltip:AddDoubleLine("Lost List Fees:", ns.FormatMoney(listingFee), 0.75, 0.8, 0.88, 1, 0.78, 0.45)
                    end
                    local nc = netProfit >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                    GameTooltip:AddDoubleLine("Unrealized P&L:", string.format("%s (%+.1f%%)", ns.FormatMoney(netProfit, true), itemRoiPct), 0.75, 0.8, 0.88, nc[1], nc[2], nc[3])
                    if inv.totalSoldQty and inv.totalSoldQty > 0 then
                        local rc = (inv.realizedProfit or 0) >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                        GameTooltip:AddDoubleLine(
                            string.format("Realized (%d sold):", inv.totalSoldQty),
                            ns.FormatMoney(inv.realizedProfit or 0, true),
                            0.75, 0.8, 0.88, rc[1], rc[2], rc[3]
                        )
                    end
                    GameTooltip:Show()
                end)
                row:SetScript("OnLeave", function() GameTooltip:Hide() end)
                row:Show()
            else
                -- Multi-lot item: render expandable parent row (averaged combined view) + optional indented child lots
                local combined = ns.GetCombinedItemMetrics(group.itemID)
                local isExpanded = expandedGroups[group.itemID] and true or false
                visualIdx = visualIdx + 1
                local parentRow = AcquireSidebarRow(visualIdx)
                parentRow:ClearAllPoints()
                parentRow:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((visualIdx - 1) * rowHeight))
                parentRow:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -((visualIdx - 1) * rowHeight))
                parentRow.icon:SetSize(26, 26)
                parentRow.icon:SetPoint("LEFT", parentRow, "LEFT", 6, 0)
                parentRow.icon:SetTexture(combined.icon or 134400)

                local arrow = isExpanded and "|cff4fd1c5[-]|r " or "|cff4fd1c5[+]|r "
                parentRow.nameText:SetText(string.format(
                    "%s%s |cff8b95a5x%d (%d)|r",
                    arrow,
                    combined.name or ("Item #" .. group.itemID),
                    combined.totalQty,
                    combined.lotCount
                ))

                local pctStr = "|cff888888--|r"
                if (combined.totalPurchase + combined.totalListingFee) > 0 then
                    local c = combined.roiPct >= 0 and "|cff3ddc84" or "|cfff05c5c"
                    pctStr = string.format("%s%+.1f%%|r", c, combined.roiPct)
                end
                parentRow.subText:SetText(string.format("%s  %s  |cff8b95a5Avg %s|r", ns.FormatMoneyShort(combined.currentUnit), pctStr, ns.FormatMoneyShort(combined.avgBuyUnit)))

                if selectedGroupItemID == group.itemID and selectedLotKey == nil then
                    parentRow:SetBackdropBorderColor(0.31, 0.82, 0.77, 1)
                    parentRow:SetBackdropColor(0.15, 0.22, 0.28, 1)
                else
                    parentRow:SetBackdropBorderColor(0.24, 0.30, 0.40, 1)
                    parentRow:SetBackdropColor(0.12, 0.14, 0.20, 1)
                end

                parentRow:SetScript("OnClick", function()
                    expandedGroups[group.itemID] = not expandedGroups[group.itemID]
                    selectedLotKey = nil
                    selectedGroupItemID = group.itemID
                    RefreshUI()
                end)

                parentRow:SetScript("OnEnter", function(self)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:ClearLines()
                    GameTooltip:AddLine(string.format("%s (%d Lots — Averaged)", combined.link or combined.name, combined.lotCount), 1, 1, 1)
                    GameTooltip:AddDoubleLine("Total Qty:", "x" .. tostring(combined.totalQty), 0.75, 0.8, 0.88, 1, 1, 1)
                    GameTooltip:AddDoubleLine("Avg Buy (unit):", ns.FormatMoney(combined.avgBuyUnit), 0.75, 0.8, 0.88, 1, 1, 1)
                    if combined.totalListingFee > 0 then
                        GameTooltip:AddDoubleLine("Combined Lost Fees:", ns.FormatMoney(combined.totalListingFee), 0.75, 0.8, 0.88, 1, 0.78, 0.45)
                    end
                    local nc = combined.totalNetProfit >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                    GameTooltip:AddDoubleLine("Combined P&L:", string.format("%s (%+.1f%%)", ns.FormatMoney(combined.totalNetProfit, true), combined.roiPct), 0.75, 0.8, 0.88, nc[1], nc[2], nc[3])
                    GameTooltip:AddLine("Click to expand/collapse lots & view averaged graph", 0.55, 0.62, 0.72)
                    GameTooltip:Show()
                end)
                parentRow:SetScript("OnLeave", function() GameTooltip:Hide() end)
                parentRow:Show()

                if isExpanded then
                    for lotIdx, inv in ipairs(group.lots) do
                        visualIdx = visualIdx + 1
                        local childRow = AcquireSidebarRow(visualIdx)
                        childRow:ClearAllPoints()
                        childRow:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 12, -((visualIdx - 1) * rowHeight))
                        childRow:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -((visualIdx - 1) * rowHeight))
                        childRow.icon:SetSize(20, 20)
                        childRow.icon:SetPoint("LEFT", childRow, "LEFT", 6, 0)
                        childRow.icon:SetTexture(inv.icon or 134400)

                        local _, _, purchaseTotal, listingFee, _, netProfit, itemRoiPct = ns.GetInvestmentMetrics(inv)
                        local pctStrLot = "|cff888888--|r"
                        if (purchaseTotal + listingFee) > 0 then
                            local c = itemRoiPct >= 0 and "|cff3ddc84" or "|cfff05c5c"
                            pctStrLot = string.format("%s%+.1f%%|r", c, itemRoiPct)
                        end

                        childRow.nameText:SetText(string.format(
                            "|cff4fd1c5#%d|r  x%d @ %s%s",
                            lotIdx,
                            inv.quantity or 1,
                            ns.FormatMoneyShort(inv.purchasePrice),
                            inv.manualOverride and " |cffffb84d*|r" or ""
                        ))
                        local charTag = inv.addedBy and ("  " .. ns.FormatCharacterName(inv.addedBy, inv.addedByClass)) or ""
                        childRow.subText:SetText(string.format("%s%s  |cff8b95a5%s|r", pctStrLot, charTag, date("%m/%d", inv.purchasedAt or time())))

                        if selectedLotKey == inv.lotKey then
                            childRow:SetBackdropBorderColor(0.31, 0.82, 0.77, 1)
                            childRow:SetBackdropColor(0.15, 0.22, 0.28, 1)
                        else
                            childRow:SetBackdropBorderColor(0.20, 0.23, 0.30, 1)
                            childRow:SetBackdropColor(0.09, 0.10, 0.15, 1)
                        end

                        childRow:SetScript("OnClick", function()
                            selectedGroupItemID = nil
                            selectedLotKey = inv.lotKey
                            RefreshUI()
                        end)

                        childRow:SetScript("OnEnter", function(self)
                            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                            GameTooltip:ClearLines()
                            GameTooltip:AddLine(string.format("%s — Lot #%d", inv.link or inv.name, lotIdx), 1, 1, 1)
                            GameTooltip:AddDoubleLine("Added by:", ns.FormatCharacterName(inv.addedBy, inv.addedByClass), 0.75, 0.8, 0.88, 1, 1, 1)
                            GameTooltip:AddDoubleLine("Buy (unit):", ns.FormatMoney(inv.purchasePrice), 0.75, 0.8, 0.88, 1, 1, 1)
                            if listingFee > 0 then
                                GameTooltip:AddDoubleLine("Lost List Fees:", ns.FormatMoney(listingFee), 0.75, 0.8, 0.88, 1, 0.78, 0.45)
                            end
                            local nc = netProfit >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                            GameTooltip:AddDoubleLine("Lot P&L:", string.format("%s (%+.1f%%)", ns.FormatMoney(netProfit, true), itemRoiPct), 0.75, 0.8, 0.88, nc[1], nc[2], nc[3])
                            GameTooltip:Show()
                        end)
                        childRow:SetScript("OnLeave", function() GameTooltip:Hide() end)
                        childRow:Show()
                    end
                end
            end
        end

        scrollChild:SetHeight(math.max(1, visualIdx * rowHeight))
    else
        local soldList = profile.soldHistory or {}
        for idx, rec in ipairs(soldList) do
            local row = rowPool[idx]
            if not row then
                row = CreateFrame("Button", nil, scrollChild, "BackdropTemplate")
                row:SetHeight(rowHeight - 4)
                StyleBackdrop(row, 0.11, 0.13, 0.18, 1, 0.22, 0.25, 0.33)

                row.icon = row:CreateTexture(nil, "ARTWORK")
                row.icon:SetSize(26, 26)
                row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)

                row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                row.nameText:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, -1)
                row.nameText:SetPoint("RIGHT", row, "RIGHT", -6, 0)
                row.nameText:SetJustifyH("LEFT")
                row.nameText:SetWordWrap(false)

                row.subText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.subText:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6, 1)
                row.subText:SetPoint("RIGHT", row, "RIGHT", -6, 0)
                row.subText:SetJustifyH("LEFT")
                row.subText:SetWordWrap(false)

                rowPool[idx] = row
            end

            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((idx - 1) * rowHeight))
            row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -((idx - 1) * rowHeight))

            row.icon:SetTexture(rec.icon or 134400)
            row.nameText:SetText(string.format("%s |cff8b95a5x%d|r", rec.name or ("Item #" .. (rec.itemID or 0)), rec.totalSoldQty or 0))

            local p = rec.realizedProfit or 0
            local c = p >= 0 and "|cff3ddc84" or "|cfff05c5c"
            row.subText:SetText(string.format("%s%s (%+.1f%%)|r  |cff8b95a5%s|r", c, ns.FormatMoneyShort(p), rec.roiPct or 0, date("%m/%d", rec.closedAt or time())))

            if selectedSoldIndex == idx then
                row:SetBackdropBorderColor(0.31, 0.82, 0.77, 1)
                row:SetBackdropColor(0.15, 0.22, 0.28, 1)
            else
                row:SetBackdropBorderColor(0.22, 0.25, 0.33, 1)
                row:SetBackdropColor(0.11, 0.13, 0.18, 1)
            end

            row:SetScript("OnClick", function()
                selectedSoldIndex = idx
                RefreshUI()
            end)

            row:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine((rec.link or rec.name or "Sold Item") .. " (Closed)", 1, 1, 1)
                GameTooltip:AddDoubleLine("Sold Qty:", tostring(rec.totalSoldQty or 0), 0.75, 0.8, 0.88, 1, 1, 1)
                GameTooltip:AddDoubleLine("Total Proceeds:", ns.FormatMoney(rec.realizedProceeds), 0.75, 0.8, 0.88, 1, 1, 1)
                GameTooltip:AddDoubleLine("Total Cost+Fees:", ns.FormatMoney(rec.realizedCost), 0.75, 0.8, 0.88, 1, 1, 1)
                local nc = p >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                GameTooltip:AddDoubleLine("Realized Profit:", string.format("%s (%+.1f%%)", ns.FormatMoney(p, true), rec.roiPct or 0), 0.75, 0.8, 0.88, nc[1], nc[2], nc[3])
                GameTooltip:AddDoubleLine("Closed:", date("%Y-%m-%d %H:%M", rec.closedAt or time()), 0.75, 0.8, 0.88, 0.8, 0.85, 0.9)
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)

            row:Show()
        end

        scrollChild:SetHeight(math.max(1, #soldList * rowHeight))
    end

    -- 3. Graph & Editor panel
    if sidebarMode == "sold" then
        local points = {}
        for _, snap in ipairs(profile.portfolioHistory) do
            table.insert(points, { t = snap.t, value = snap.value })
        end
        mainFrame.graph:SetData("Total Wealth (Open + Realized Cash) vs. Cost Basis", points, totalCostBasis, {
            refLabel = "Total Cost Basis:",
            purchaseBase = totalCostBasis - (totalListingFees or 0),
            listingFee = totalListingFees or 0,
            includeAHCut = false,
        })
        mainFrame.editorPanel:Hide()
        if selectedSoldIndex and profile.soldHistory[selectedSoldIndex] then
            local rec = profile.soldHistory[selectedSoldIndex]
            local p = rec.realizedProfit or 0
            local c = p >= 0 and "|cff3ddc84" or "|cfff05c5c"
            mainFrame.portfolioHint:SetText(string.format(
                "Closed Trade: %s (x%d)  |  Realized: %s%s (%+.1f%%)|r  |  Closed %s",
                rec.name or "Item",
                rec.totalSoldQty or 0,
                c,
                ns.FormatMoney(p, true),
                rec.roiPct or 0,
                date("%Y-%m-%d", rec.closedAt or time())
            ))
            mainFrame.deleteSoldBtn:Show()
        else
            mainFrame.portfolioHint:SetText("Select a completed trade on the left to inspect its realized profit.")
            mainFrame.deleteSoldBtn:Hide()
        end
        mainFrame.portfolioHint:Show()
    elseif selectedGroupItemID ~= nil and selectedLotKey == nil then
        -- Combined averaged graph across ALL lots of this item
        local combined = ns.GetCombinedItemMetrics(selectedGroupItemID)
        if combined then
            mainFrame.graph:SetData(
                string.format("%s (%d Lots, x%d) — Averaged Price vs. Break-Even", combined.name or ("Item #" .. selectedGroupItemID), combined.lotCount, combined.totalQty),
                combined.historyPoints,
                combined.breakEvenUnit,
                {
                    refLabel = "Avg Break-Even (unit):",
                    purchaseBase = combined.avgBuyUnit,
                    listingFee = combined.feePerUnit,
                    includeAHCut = ns.IsAHCutEnabled(),
                }
            )
            local nc = combined.totalNetProfit >= 0 and "|cff3ddc84" or "|cfff05c5c"
            mainFrame.portfolioHint:SetText(string.format(
                "Combined (%d lots, x%d)  |  Avg Buy: %s  |  Net P&L: %s%s (%+.1f%%)|r  —  Select a lot to edit or sell.",
                combined.lotCount,
                combined.totalQty,
                ns.FormatMoneyShort(combined.avgBuyUnit),
                nc,
                ns.FormatMoney(combined.totalNetProfit, true),
                combined.roiPct
            ))
        end
        mainFrame.editorPanel:Hide()
        mainFrame.deleteSoldBtn:Hide()
        mainFrame.portfolioHint:Show()
    elseif selectedLotKey == nil then
        -- Portfolio graph: Total Wealth (Open Holdings + Realized Cash)
        local points = {}
        for _, snap in ipairs(profile.portfolioHistory) do
            table.insert(points, { t = snap.t, value = snap.value })
        end
        mainFrame.graph:SetData("Total Wealth (Open + Realized Cash) vs. Cost Basis", points, totalCostBasis, {
            refLabel = "Total Cost Basis:",
            purchaseBase = totalCostBasis - (totalListingFees or 0),
            listingFee = totalListingFees or 0,
            includeAHCut = false,
        })
        mainFrame.editorPanel:Hide()
        mainFrame.deleteSoldBtn:Hide()
        mainFrame.portfolioHint:SetText("Select an investment on the left to view its graph, edit prices, or record a sale.")
        mainFrame.portfolioHint:Show()
    else
        local inv = profile.investments[selectedLotKey]
        local qty = inv.quantity or 1
        local _, _, _, listingFee, _, netProfit, itemRoiPct, breakEvenUnit = ns.GetInvestmentMetrics(inv)
        local feePerUnit = qty > 0 and math.floor((listingFee / qty) + 0.5) or 0
        local points = {}
        for _, snap in ipairs(inv.history or {}) do
            table.insert(points, { t = snap.t, value = snap.price })
        end
        mainFrame.graph:SetData(
            string.format("%s (x%d) — Unit Price vs. Break-Even", inv.name or ("Item #" .. inv.itemID), qty),
            points,
            breakEvenUnit,
            {
                refLabel = "Break-Even (unit):",
                purchaseBase = inv.purchasePrice or 0,
                listingFee = feePerUnit,
                includeAHCut = ns.IsAHCutEnabled(),
            }
        )
        mainFrame.portfolioHint:Hide()
        mainFrame.deleteSoldBtn:Hide()
        mainFrame.editorPanel:Show()

        local byStr = inv.addedBy and ("  |cff8b95a5by|r " .. ns.FormatCharacterName(inv.addedBy, inv.addedByClass)) or ""
        mainFrame.editTitle:SetText(string.format(
            "Edit: %s%s%s",
            inv.name or ("Item #" .. inv.itemID),
            inv.manualOverride and " |cffffb84d(Manual)|r" or " |cff4fd1c5(Auto)|r",
            byStr
        ))
        local netColor = netProfit >= 0 and "|cff3ddc84" or "|cfff05c5c"
        local realNote = (inv.totalSoldQty and inv.totalSoldQty > 0)
            and string.format("  |cff8b95a5(Realized: %s)|r", ns.FormatMoney(inv.realizedProfit or 0, true))
            or ""
        mainFrame.editNetText:SetText(string.format(
            "Net: %s%s (%+.1f%%)|r%s",
            netColor,
            ns.FormatMoney(netProfit, true),
            itemRoiPct,
            realNote
        ))
        if not mainFrame.editPriceBox:HasFocus() then
            mainFrame.editPriceBox:SetText(ns.FormatMoneyInput(inv.purchasePrice))
        end
        if not mainFrame.editQtyBox:HasFocus() then
            mainFrame.editQtyBox:SetText(tostring(qty))
        end
        if not mainFrame.editFeeBox:HasFocus() then
            mainFrame.editFeeBox:SetText(ns.FormatMoneyInput(listingFee))
        end
    end
end

--------------------------------------------------------------------------------
-- Build Main Window
--------------------------------------------------------------------------------

local function BuildMainFrame()
    if mainFrame then
        return mainFrame
    end

    local f = CreateFrame("Frame", "ForeverInvestMainFrame", UIParent, "BackdropTemplate")
    f:SetSize(780, 500)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetFrameStrata("HIGH")
    StyleBackdrop(f, 0.08, 0.09, 0.13, 0.97, 0.26, 0.30, 0.40)

    tinsert(UISpecialFrames, "ForeverInvestMainFrame")

    -- Title bar
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -12)
    title:SetText("|cff4fd1c5ForeverInvest|r")

    f.statusText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.statusText:SetPoint("LEFT", title, "RIGHT", 12, 0)

    local closeBtn = CreateStyledButton(f, 24, 22, "X")
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -10)
    closeBtn:SetScript("OnClick", function() f:Hide() end)

    local refreshBtn = CreateStyledButton(f, 52, 22, "Sync")
    refreshBtn:SetPoint("RIGHT", closeBtn, "LEFT", -6, 0)
    refreshBtn:SetScript("OnClick", function()
        local count = ns.RefreshAllPrices()
        print(string.format("|cff4fd1c5[ForeverInvest]|r Synced %d item(s) from Auctionator.", count))
    end)

    local scanBtn = CreateStyledButton(f, 88, 22, "Scan Tracked")
    scanBtn:SetPoint("RIGHT", refreshBtn, "LEFT", -6, 0)
    scanBtn.label:SetTextColor(0.31, 0.90, 0.80)
    scanBtn:SetScript("OnClick", function()
        local ok, result = ns.ScanTrackedItems()
        if ok then
            print(string.format("|cff4fd1c5[ForeverInvest]|r Scanning %d tracked item(s) via Auctionator...", result))
        else
            print("|cfff05c5c[ForeverInvest]|r " .. tostring(result))
        end
    end)

    local guildSyncBtn = CreateStyledButton(f, 76, 22, "Guild Sync")
    guildSyncBtn:SetPoint("RIGHT", scanBtn, "LEFT", -6, 0)
    guildSyncBtn.label:SetTextColor(0.55, 0.82, 1.0)
    guildSyncBtn:SetScript("OnClick", function()
        local ok, result = ns.RequestGuildSync()
        if ok then
            print(string.format("|cff4fd1c5[ForeverInvest]|r Checking guild for newer prices (%d item(s))...", result))
        else
            print("|cfff05c5c[ForeverInvest]|r " .. tostring(result))
        end
    end)

    -- Auto-track checkbox
    local autoCheck = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    autoCheck:SetSize(22, 22)
    autoCheck:SetPoint("RIGHT", guildSyncBtn, "LEFT", -96, 0)
    autoCheck:SetChecked(ForeverInvestDB.settings.autoTrackPurchases ~= false)
    autoCheck:SetScript("OnClick", function(self)
        ForeverInvestDB.settings.autoTrackPurchases = self:GetChecked() and true or false
    end)
    local autoLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    autoLabel:SetPoint("LEFT", autoCheck, "RIGHT", 2, 0)
    autoLabel:SetText("AH Buy Prompt")
    autoLabel:SetTextColor(0.82, 0.86, 0.92)

    -- 5% AH Cut checkbox
    local cutCheck = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    cutCheck:SetSize(22, 22)
    cutCheck:SetPoint("RIGHT", autoCheck, "LEFT", -84, 0)
    cutCheck:SetChecked(ns.IsAHCutEnabled())
    cutCheck:SetScript("OnClick", function(self)
        ForeverInvestDB.settings.includeAHCut = self:GetChecked() and true or false
        RefreshUI()
    end)
    local cutLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    cutLabel:SetPoint("LEFT", cutCheck, "RIGHT", 2, 0)
    cutLabel:SetText("5% AH Cut")
    cutLabel:SetTextColor(0.82, 0.86, 0.92)

    -- Summary bar
    local summaryBar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    summaryBar:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -40)
    summaryBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -40)
    summaryBar:SetHeight(30)
    StyleBackdrop(summaryBar, 0.11, 0.13, 0.18, 1, 0.22, 0.26, 0.34)

    f.summaryText = summaryBar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.summaryText:SetPoint("LEFT", summaryBar, "LEFT", 12, 0)

    -- Left Sidebar (Tracked Investments)
    local sidebar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    sidebar:SetPoint("TOPLEFT", summaryBar, "BOTTOMLEFT", 0, -10)
    sidebar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 52)
    sidebar:SetWidth(220)
    StyleBackdrop(sidebar, 0.09, 0.10, 0.14, 1, 0.22, 0.25, 0.33)

    -- Sidebar Tabs: Active | Sold
    f.activeTabBtn = CreateStyledButton(sidebar, 101, 24, "Active")
    f.activeTabBtn:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 6, -6)
    f.activeTabBtn:SetScript("OnClick", function()
        sidebarMode = "active"
        RefreshUI()
    end)

    f.soldTabBtn = CreateStyledButton(sidebar, 101, 24, "Sold (0)")
    f.soldTabBtn:SetPoint("LEFT", f.activeTabBtn, "RIGHT", 6, 0)
    f.soldTabBtn:SetScript("OnClick", function()
        sidebarMode = "sold"
        RefreshUI()
    end)

    f.portfolioBtn = CreateStyledButton(sidebar, 208, 26, "All Investments (Portfolio)")
    f.portfolioBtn:SetPoint("TOPLEFT", f.activeTabBtn, "BOTTOMLEFT", 0, -6)
    f.portfolioBtn:SetScript("OnClick", function()
        selectedLotKey = nil
        selectedGroupItemID = nil
        RefreshUI()
    end)

    local scrollFrame = CreateFrame("ScrollFrame", nil, sidebar, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", f.portfolioBtn, "BOTTOMLEFT", 0, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -24, 6)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetWidth(188)
    scrollChild:SetHeight(1)
    scrollFrame:SetScrollChild(scrollChild)
    f.listScrollChild = scrollChild

    -- Right Panel: Graph
    f.graph = ns.CreateGraphWidget(f)
    f.graph:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 10, 0)
    f.graph:SetPoint("TOPRIGHT", summaryBar, "BOTTOMRIGHT", 0, -10)
    f.graph:SetHeight(290)

    -- Right Panel: Selected Item Editor (manual purchase price override)
    local editor = CreateFrame("Frame", nil, f, "BackdropTemplate")
    editor:SetPoint("TOPLEFT", f.graph, "BOTTOMLEFT", 0, -10)
    editor:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 52)
    StyleBackdrop(editor, 0.10, 0.12, 0.17, 1, 0.22, 0.26, 0.34)
    f.editorPanel = editor

    f.editTitle = editor:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.editTitle:SetPoint("TOPLEFT", editor, "TOPLEFT", 10, -8)

    f.editNetText = editor:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.editNetText:SetPoint("TOPRIGHT", editor, "TOPRIGHT", -10, -8)

    local priceLbl = editor:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    priceLbl:SetPoint("BOTTOMLEFT", editor, "BOTTOMLEFT", 10, 14)
    priceLbl:SetText("Buy:")

    f.editPriceBox = CreateStyledEditBox(editor, 74, 24, "12g 50s")
    f.editPriceBox:SetPoint("LEFT", priceLbl, "RIGHT", 4, 0)

    local qtyLbl = editor:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    qtyLbl:SetPoint("LEFT", f.editPriceBox, "RIGHT", 6, 0)
    qtyLbl:SetText("Qty:")

    f.editQtyBox = CreateStyledEditBox(editor, 36, 24, "1")
    f.editQtyBox:SetPoint("LEFT", qtyLbl, "RIGHT", 4, 0)

    local feeLbl = editor:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    feeLbl:SetPoint("LEFT", f.editQtyBox, "RIGHT", 6, 0)
    feeLbl:SetText("Fee:")

    f.editFeeBox = CreateStyledEditBox(editor, 68, 24, "0g")
    f.editFeeBox:SetPoint("LEFT", feeLbl, "RIGHT", 4, 0)

    local saveBtn = CreateStyledButton(editor, 46, 24, "Save")
    saveBtn:SetPoint("LEFT", f.editFeeBox, "RIGHT", 6, 0)
    saveBtn:SetScript("OnClick", function()
        if not selectedLotKey then return end
        local copper = ns.ParseMoneyInput(f.editPriceBox:GetText())
        local qty = tonumber(f.editQtyBox:GetText())
        local feeText = f.editFeeBox:GetText()
        local feeCopper = (feeText == "" and 0) or ns.ParseMoneyInput(feeText)
        if not copper then
            print("|cfff05c5c[ForeverInvest]|r Invalid buy price format. Use e.g. '12g 50s' or '12.5'.")
            return
        end
        if not feeCopper then
            print("|cfff05c5c[ForeverInvest]|r Invalid listing fee format. Use e.g. '1g 20s' or '0'.")
            return
        end
        ns.UpdateInvestment(selectedLotKey, copper, qty, feeCopper)
        f.editPriceBox:ClearFocus()
        f.editQtyBox:ClearFocus()
        f.editFeeBox:ClearFocus()
    end)

    local sellBtn = CreateStyledButton(editor, 46, 24, "Sell")
    sellBtn:SetPoint("LEFT", saveBtn, "RIGHT", 6, 0)
    sellBtn.label:SetTextColor(0.24, 0.90, 0.56)
    sellBtn:SetScript("OnClick", function()
        if not selectedLotKey then return end
        ShowRecordSalePopup(selectedLotKey)
    end)

    local delBtn = CreateStyledButton(editor, 54, 24, "Remove")
    delBtn:SetPoint("BOTTOMRIGHT", editor, "BOTTOMRIGHT", -8, 10)
    delBtn.label:SetTextColor(1.0, 0.45, 0.45)
    delBtn:SetScript("OnClick", function()
        if not selectedLotKey then return end
        ns.RemoveInvestment(selectedLotKey)
        selectedLotKey = nil
        RefreshUI()
    end)

    f.portfolioHint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.portfolioHint:SetPoint("CENTER", editor, "CENTER", 0, 6)
    f.portfolioHint:SetText("Select an investment on the left to view its graph, edit prices, or record a sale.")

    f.deleteSoldBtn = CreateStyledButton(f, 110, 22, "Remove Entry")
    f.deleteSoldBtn:SetPoint("TOP", f.portfolioHint, "BOTTOM", 0, -6)
    f.deleteSoldBtn.label:SetTextColor(1.0, 0.45, 0.45)
    f.deleteSoldBtn:SetScript("OnClick", function()
        if selectedSoldIndex then
            ns.RemoveSoldHistory(selectedSoldIndex)
            selectedSoldIndex = nil
            RefreshUI()
        end
    end)
    f.deleteSoldBtn:Hide()

    -- Bottom Bar: Quick Add Investment (supports Alt-click item, Item Name search, or Item ID)
    local addBar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    addBar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
    addBar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 10)
    addBar:SetHeight(34)
    StyleBackdrop(addBar, 0.10, 0.12, 0.17, 1, 0.24, 0.28, 0.38)

    local addLbl = addBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    addLbl:SetPoint("LEFT", addBar, "LEFT", 10, 0)
    addLbl:SetText("Add Item:")

    local addItemBox = CreateStyledEditBox(addBar, 240, 24, "Alt-click item, name, or ID")
    addItemBox:SetPoint("LEFT", addLbl, "RIGHT", 6, 0)

    local addQtyBox = CreateStyledEditBox(addBar, 52, 24, "Qty")
    addQtyBox:SetPoint("LEFT", addItemBox, "RIGHT", 8, 0)
    addQtyBox:SetText("1")

    local addPriceBox = CreateStyledEditBox(addBar, 140, 24, "Price (blank = scan)")
    addPriceBox:SetPoint("LEFT", addQtyBox, "RIGHT", 8, 0)

    -- Autocomplete dropdown above the Add Item box for searching by name
    local suggestFrame = CreateFrame("Frame", nil, f, "BackdropTemplate")
    suggestFrame:SetFrameStrata("DIALOG")
    suggestFrame:SetPoint("BOTTOMLEFT", addItemBox, "TOPLEFT", 0, 4)
    suggestFrame:SetWidth(290)
    suggestFrame:SetHeight(10)
    StyleBackdrop(suggestFrame, 0.08, 0.09, 0.13, 0.98, 0.31, 0.82, 0.77)
    suggestFrame:Hide()

    local suggestRows = {}
    local selectedSuggestID = nil
    local selectedSuggestLink = nil
    local suppressSuggest = false

    local function HideSuggestions()
        suggestFrame:Hide()
    end

    local function UpdateSuggestions(text)
        if suppressSuggest then
            return
        end
        -- Don't open name dropdown for item links or pure numeric IDs
        if not text or text == "" or text:find("|Hitem:") or text:match("^%s*%d+%s*$") then
            HideSuggestions()
            return
        end

        local matches = ns.SearchItemsByName(text, 7)
        if #matches == 0 then
            HideSuggestions()
            return
        end

        local rowH = 24
        for _, r in ipairs(suggestRows) do
            r:Hide()
        end

        for i, m in ipairs(matches) do
            local r = suggestRows[i]
            if not r then
                r = CreateFrame("Button", nil, suggestFrame)
                r:SetHeight(rowH)

                local hl = r:CreateTexture(nil, "HIGHLIGHT")
                hl:SetAllPoints()
                hl:SetColorTexture(0.24, 0.34, 0.44, 0.65)

                r.icon = r:CreateTexture(nil, "ARTWORK")
                r.icon:SetSize(18, 18)
                r.icon:SetPoint("LEFT", r, "LEFT", 6, 0)

                r.priceText = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                r.priceText:SetPoint("RIGHT", r, "RIGHT", -6, 0)
                r.priceText:SetJustifyH("RIGHT")

                r.nameText = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                r.nameText:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
                r.nameText:SetPoint("RIGHT", r.priceText, "LEFT", -6, 0)
                r.nameText:SetJustifyH("LEFT")
                r.nameText:SetWordWrap(false)

                suggestRows[i] = r
            end

            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", suggestFrame, "TOPLEFT", 2, -2 - (i - 1) * rowH)
            r:SetPoint("TOPRIGHT", suggestFrame, "TOPRIGHT", -2, -2 - (i - 1) * rowH)
            r.icon:SetTexture(m.icon or 134400)
            r.nameText:SetText(m.link or m.name)
            r.priceText:SetText(m.price and ns.FormatMoneyShort(m.price) or "|cff888888--|r")

            r:SetScript("OnClick", function()
                suppressSuggest = true
                selectedSuggestID = m.itemID
                selectedSuggestLink = m.link
                addItemBox:SetText(m.link or m.name)
                suppressSuggest = false
                HideSuggestions()
            end)

            r:Show()
        end

        suggestFrame:SetHeight(#matches * rowH + 4)
        suggestFrame:Show()
    end

    addItemBox:HookScript("OnTextChanged", function(self)
        if not suppressSuggest then
            selectedSuggestID = nil
            selectedSuggestLink = nil
        end
        UpdateSuggestions(self:GetText())
    end)

    addItemBox:HookScript("OnEscapePressed", function()
        HideSuggestions()
    end)

    local function SubmitAddItem()
        local raw = addItemBox:GetText()
        local itemID, itemLink = selectedSuggestID, selectedSuggestLink
        if not itemID then
            itemID, itemLink = ns.ResolveItemInput(raw)
        end
        if not itemID then
            print("|cfff05c5c[ForeverInvest]|r Item not found. Alt-click an item, enter an Item ID, or pick a name from the list.")
            return
        end
        local qty = tonumber(addQtyBox:GetText()) or 1
        local priceText = addPriceBox:GetText()
        local copper = priceText ~= "" and ns.ParseMoneyInput(priceText) or nil
        local isManual = copper ~= nil

        local ok, resultOrErr = ns.RecordPurchase(itemID, qty, copper, itemLink, isManual)
        if ok then
            suppressSuggest = true
            addItemBox:SetText("")
            addQtyBox:SetText("1")
            addPriceBox:SetText("")
            selectedSuggestID = nil
            selectedSuggestLink = nil
            suppressSuggest = false
            HideSuggestions()
            addItemBox:ClearFocus()
            expandedGroups[itemID] = true
            selectedGroupItemID = nil
            selectedLotKey = resultOrErr
            RefreshUI()
        else
            print("|cfff05c5c[ForeverInvest]|r " .. tostring(resultOrErr))
        end
    end

    addItemBox:SetScript("OnEnterPressed", SubmitAddItem)

    local addBtn = CreateStyledButton(addBar, 82, 24, "+ Track")
    addBtn:SetPoint("LEFT", addPriceBox, "RIGHT", 8, 0)
    addBtn:SetScript("OnClick", SubmitAddItem)

    -- Allow Alt-clicking items from bags/chat to populate the Add Item box (avoids Shift-click stack split)
    local function PopulateFromAltClick(link)
        if not link or not f:IsShown() or not IsAltKeyDown() then
            return
        end
        if link:find("|Hitem:") then
            suppressSuggest = true
            selectedSuggestID = ns.ExtractItemID(link)
            selectedSuggestLink = link
            addItemBox:SetText(link)
            suppressSuggest = false
            HideSuggestions()
        end
    end

    if type(HandleModifiedItemClick) == "function" then
        hooksecurefunc("HandleModifiedItemClick", function(link)
            PopulateFromAltClick(link)
        end)
    end

    if type(ContainerFrameItemButton_OnModifiedClick) == "function" then
        hooksecurefunc("ContainerFrameItemButton_OnModifiedClick", function(self)
            if not f:IsShown() or not IsAltKeyDown() then
                return
            end
            local bag = self.GetBagID and self:GetBagID() or (self:GetParent() and self:GetParent():GetID())
            local slot = self:GetID()
            if bag and slot then
                local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
                if getLink then
                    PopulateFromAltClick(getLink(bag, slot))
                end
            end
        end)
    end

    f:SetScript("OnShow", RefreshUI)
    f:SetScript("OnHide", HideSuggestions)
    f:Hide()

    mainFrame = f
    return f
end

--------------------------------------------------------------------------------
-- AH-Close Purchase Review Popup (All Unchecked by Default)
--------------------------------------------------------------------------------

local reviewPopup = nil
local reviewRowPool = {}
local reviewItems = {}

local function BuildReviewPopup()
    if reviewPopup then
        return reviewPopup
    end

    local p = CreateFrame("Frame", "ForeverInvestPurchasePopup", UIParent, "BackdropTemplate")
    p:SetSize(430, 320)
    p:SetPoint("CENTER")
    p:SetMovable(true)
    p:EnableMouse(true)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", p.StartMoving)
    p:SetScript("OnDragStop", p.StopMovingOrSizing)
    p:SetFrameStrata("DIALOG")
    StyleBackdrop(p, 0.08, 0.09, 0.13, 0.98, 0.31, 0.82, 0.77)

    tinsert(UISpecialFrames, "ForeverInvestPurchasePopup")

    local title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -12)
    title:SetText("|cff4fd1c5ForeverInvest|r — Add to Portfolio?")

    local subtitle = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    subtitle:SetText("Select the items you bought as investments:")

    local closeBtn = CreateStyledButton(p, 24, 22, "X")
    closeBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -10)
    closeBtn:SetScript("OnClick", function() p:Hide() end)

    local listBg = CreateFrame("Frame", nil, p, "BackdropTemplate")
    listBg:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -52)
    listBg:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -12, 46)
    StyleBackdrop(listBg, 0.06, 0.07, 0.10, 1, 0.22, 0.25, 0.33)

    local scrollFrame = CreateFrame("ScrollFrame", nil, listBg, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", listBg, "TOPLEFT", 6, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", listBg, "BOTTOMRIGHT", -24, 6)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetWidth(370)
    scrollChild:SetHeight(1)
    scrollFrame:SetScrollChild(scrollChild)
    p.scrollChild = scrollChild

    local selectAllBtn = CreateStyledButton(p, 76, 24, "Select All")
    selectAllBtn:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 12, 12)
    selectAllBtn:SetScript("OnClick", function()
        local anyUnchecked = false
        for i = 1, #reviewItems do
            if not reviewItems[i].selected then
                anyUnchecked = true
                break
            end
        end
        for i = 1, #reviewItems do
            reviewItems[i].selected = anyUnchecked
            if reviewRowPool[i] and reviewRowPool[i].check then
                reviewRowPool[i].check:SetChecked(anyUnchecked)
            end
        end
    end)

    local skipBtn = CreateStyledButton(p, 78, 24, "Skip All")
    skipBtn:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -12, 12)
    skipBtn:SetScript("OnClick", function()
        p:Hide()
    end)

    local addBtn = CreateStyledButton(p, 108, 24, "Add Selected")
    addBtn:SetPoint("RIGHT", skipBtn, "LEFT", -8, 0)
    addBtn.label:SetTextColor(0.24, 0.90, 0.56)
    addBtn:SetScript("OnClick", function()
        local addedCount = 0
        for _, item in ipairs(reviewItems) do
            if item.selected then
                local ok = ns.RecordPurchase(item.itemID, item.quantity, item.unitPrice, item.itemLink, false)
                if ok then
                    addedCount = addedCount + 1
                end
            end
        end
        if addedCount > 0 then
            print(string.format("|cff4fd1c5[ForeverInvest]|r Added %d item(s) to your investment portfolio.", addedCount))
        end
        p:Hide()
    end)

    p:Hide()
    reviewPopup = p
    return p
end

function ns.ShowPurchaseReviewPopup(purchases)
    if not purchases or #purchases == 0 then
        return
    end

    local p = BuildReviewPopup()
    reviewItems = {}
    for i, item in ipairs(purchases) do
        reviewItems[i] = {
            itemID = item.itemID,
            name = item.name,
            itemLink = item.itemLink,
            icon = item.icon,
            quantity = item.quantity,
            unitPrice = item.unitPrice,
            totalSpent = item.totalSpent,
            selected = false, -- Always unchecked by default
        }
    end

    for _, row in ipairs(reviewRowPool) do
        row:Hide()
    end

    local rowH = 38
    for idx, item in ipairs(reviewItems) do
        local row = reviewRowPool[idx]
        if not row then
            row = CreateFrame("Frame", nil, p.scrollChild, "BackdropTemplate")
            row:SetHeight(rowH - 4)
            StyleBackdrop(row, 0.10, 0.12, 0.17, 1, 0.20, 0.24, 0.32)

            row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
            row.check:SetSize(22, 22)
            row.check:SetPoint("LEFT", row, "LEFT", 4, 0)

            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.icon:SetSize(24, 24)
            row.icon:SetPoint("LEFT", row.check, "RIGHT", 4, 0)

            row.priceText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            row.priceText:SetPoint("RIGHT", row, "RIGHT", -8, 0)
            row.priceText:SetJustifyH("RIGHT")

            row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            row.nameText:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
            row.nameText:SetPoint("RIGHT", row.priceText, "LEFT", -8, 0)
            row.nameText:SetJustifyH("LEFT")
            row.nameText:SetWordWrap(false)

            reviewRowPool[idx] = row
        end

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", p.scrollChild, "TOPLEFT", 0, -((idx - 1) * rowH))
        row:SetPoint("TOPRIGHT", p.scrollChild, "TOPRIGHT", -2, -((idx - 1) * rowH))

        row.check:SetChecked(false)
        row.check:SetScript("OnClick", function(self)
            item.selected = self:GetChecked() and true or false
        end)

        row.icon:SetTexture(item.icon or 134400)
        row.nameText:SetText(string.format("%s |cff8b95a5x%d|r", item.itemLink or item.name or ("Item #" .. item.itemID), item.quantity))
        row.priceText:SetText(string.format("%s ea", ns.FormatMoneyShort(item.unitPrice)))

        row:Show()
    end

    p.scrollChild:SetHeight(math.max(1, #reviewItems * rowH))
    local desiredHeight = math.min(400, math.max(185, 118 + #reviewItems * rowH))
    p:SetHeight(desiredHeight)
    p:Show()
end

--------------------------------------------------------------------------------
-- Manual Record Sale Popup (Unit Price + Direct Trade No-5%-Cut Option)
--------------------------------------------------------------------------------

local sellPopup = nil
local sellTargetItemID = nil

local function BuildSellPopup()
    if sellPopup then
        return sellPopup
    end

    local p = CreateFrame("Frame", "ForeverInvestSellPopup", UIParent, "BackdropTemplate")
    p:SetSize(350, 210)
    p:SetPoint("CENTER")
    p:SetMovable(true)
    p:EnableMouse(true)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", p.StartMoving)
    p:SetScript("OnDragStop", p.StopMovingOrSizing)
    p:SetFrameStrata("DIALOG")
    StyleBackdrop(p, 0.08, 0.09, 0.13, 0.98, 0.31, 0.82, 0.77)

    tinsert(UISpecialFrames, "ForeverInvestSellPopup")

    p.title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    p.title:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -12)

    p.sub = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    p.sub:SetPoint("TOPLEFT", p.title, "BOTTOMLEFT", 0, -4)

    local closeBtn = CreateStyledButton(p, 24, 22, "X")
    closeBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -10)
    closeBtn:SetScript("OnClick", function() p:Hide() end)

    local qtyLbl = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    qtyLbl:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -64)
    qtyLbl:SetText("Qty Sold:")

    p.qtyBox = CreateStyledEditBox(p, 64, 24, "1")
    p.qtyBox:SetPoint("LEFT", qtyLbl, "RIGHT", 8, 0)

    local priceLbl = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    priceLbl:SetPoint("LEFT", p.qtyBox, "RIGHT", 12, 0)
    priceLbl:SetText("Unit Price:")

    p.priceBox = CreateStyledEditBox(p, 108, 24, "12g 50s")
    p.priceBox:SetPoint("LEFT", priceLbl, "RIGHT", 6, 0)

    p.directCheck = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    p.directCheck:SetSize(22, 22)
    p.directCheck:SetPoint("TOPLEFT", qtyLbl, "BOTTOMLEFT", -2, -16)
    local directLbl = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    directLbl:SetPoint("LEFT", p.directCheck, "RIGHT", 4, 0)
    directLbl:SetText("Direct Trade (no 5% AH cut)")
    directLbl:SetTextColor(0.84, 0.88, 0.94)

    p.previewText = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.previewText:SetPoint("TOPLEFT", p.directCheck, "BOTTOMLEFT", 2, -10)
    p.previewText:SetPoint("RIGHT", p, "RIGHT", -14, 0)
    p.previewText:SetJustifyH("LEFT")

    local function UpdatePreview()
        local profile = ns.GetProfile()
        local inv = sellTargetItemID and profile.investments[sellTargetItemID]
        if not inv then
            p.previewText:SetText("")
            return
        end
        local qty = math.floor(tonumber(p.qtyBox:GetText()) or 0)
        local unitCopper = ns.ParseMoneyInput(p.priceBox:GetText())
        if qty <= 0 or not unitCopper then
            p.previewText:SetText("|cff888888Enter a valid quantity and unit price.|r")
            return
        end
        local openQty = inv.quantity or 1
        local actualQty = math.min(qty, openQty)
        local frac = actualQty / openQty
        local allocBuy = math.floor(((inv.purchasePrice or 0) * actualQty) + 0.5)
        local allocFee = math.floor(((inv.listingFee or 0) * frac) + 0.5)
        local gross = math.floor((unitCopper * actualQty) + 0.5)
        local isDirect = p.directCheck:GetChecked() and true or false
        local cut = (not isDirect and ns.IsAHCutEnabled()) and math.floor(gross * 0.05 + 0.5) or 0
        local profit = (gross - cut) - allocBuy - allocFee
        local col = profit >= 0 and "|cff3ddc84" or "|cfff05c5c"
        p.previewText:SetText(string.format(
            "Est. Realized: %s%s|r  |cff8b95a5(Fee split: %s)|r",
            col,
            ns.FormatMoney(profit, true),
            ns.FormatMoneyShort(allocFee)
        ))
    end

    p.qtyBox:HookScript("OnTextChanged", UpdatePreview)
    p.priceBox:HookScript("OnTextChanged", UpdatePreview)
    p.directCheck:SetScript("OnClick", UpdatePreview)
    p.UpdatePreview = UpdatePreview

    local cancelBtn = CreateStyledButton(p, 74, 24, "Cancel")
    cancelBtn:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -12, 12)
    cancelBtn:SetScript("OnClick", function() p:Hide() end)

    local confirmBtn = CreateStyledButton(p, 104, 24, "Record Sale")
    confirmBtn:SetPoint("RIGHT", cancelBtn, "LEFT", -8, 0)
    confirmBtn.label:SetTextColor(0.24, 0.90, 0.56)
    confirmBtn:SetScript("OnClick", function()
        if not sellTargetItemID then return end
        local qty = math.floor(tonumber(p.qtyBox:GetText()) or 0)
        local unitCopper = ns.ParseMoneyInput(p.priceBox:GetText())
        if qty <= 0 then
            print("|cfff05c5c[ForeverInvest]|r Enter a valid quantity sold.")
            return
        end
        if not unitCopper then
            print("|cfff05c5c[ForeverInvest]|r Invalid unit sale price. Use e.g. '12g 50s' or '12.5'.")
            return
        end
        local isDirect = p.directCheck:GetChecked() and true or false
        local ok, info = ns.RecordSale(sellTargetItemID, qty, unitCopper, {
            source = "manual",
            directTrade = isDirect,
        })
        if ok and info then
            local pColor = info.saleProfit >= 0 and "|cff3ddc84" or "|cfff05c5c"
            print(string.format(
                "|cff4fd1c5[ForeverInvest]|r Recorded sale of x%d — Realized: %s%s|r%s",
                info.qty,
                pColor,
                ns.FormatMoney(info.saleProfit, true),
                info.archived and " |cff8b95a5(Moved to Sold)|r" or ""
            ))
            if info.archived then
                selectedLotKey = nil
            end
            p:Hide()
            RefreshUI()
        else
            print("|cfff05c5c[ForeverInvest]|r " .. tostring(info))
        end
    end)

    p:Hide()
    sellPopup = p
    return p
end

ShowRecordSalePopup = function(lotKey)
    local profile = ns.GetProfile()
    local inv = profile.investments[lotKey]
    if not inv then return end

    local p = BuildSellPopup()
    sellTargetItemID = lotKey
    local currentUnit = ns.GetInvestmentMetrics(inv)
    p.title:SetText("|cff4fd1c5Record Sale|r — " .. (inv.name or ("Item #" .. (inv.itemID or 0))))
    p.sub:SetText(string.format("Open quantity: x%d  |  Buy: %s ea", inv.quantity or 1, ns.FormatMoneyShort(inv.purchasePrice)))
    p.qtyBox:SetText("1")
    p.priceBox:SetText(ns.FormatMoneyInput(currentUnit))
    p.directCheck:SetChecked(false)
    p.UpdatePreview()
    p:Show()
end

--------------------------------------------------------------------------------
-- Minimap Button
--------------------------------------------------------------------------------

local function CreateMinimapButton()
    if not Minimap then
        return
    end

    local btn = CreateFrame("Button", "ForeverInvestMinimapButton", Minimap)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetPoint("CENTER")
    bg:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")

    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    local function UpdatePosition()
        local angle = math.rad(ForeverInvestDB.settings.minimapAngle or 215)
        local radius = 80
        btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
    end

    UpdatePosition()

    btn:SetScript("OnClick", function()
        local f = BuildMainFrame()
        if f:IsShown() then
            f:Hide()
        else
            f:Show()
        end
    end)

    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("ForeverInvest", 0.31, 0.82, 0.77)
        GameTooltip:AddLine("Click to toggle investment graph", 0.85, 0.88, 0.92)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

--------------------------------------------------------------------------------
-- Slash Commands & UI Init
--------------------------------------------------------------------------------

function ns.InitUI()
    ns.RegisterDataCallback(RefreshUI)
    CreateMinimapButton()

    SLASH_FOREVERINVEST1 = "/fi"
    SLASH_FOREVERINVEST2 = "/invest"
    SlashCmdList["FOREVERINVEST"] = function(msg)
        local cmd = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
        if cmd == "scan" then
            local ok, result = ns.ScanTrackedItems()
            if ok then
                print(string.format("|cff4fd1c5[ForeverInvest]|r Scanning %d tracked item(s) via Auctionator...", result))
            else
                print("|cfff05c5c[ForeverInvest]|r " .. tostring(result))
            end
            return
        elseif cmd == "guildsync" or cmd == "gsync" then
            local ok, result = ns.RequestGuildSync()
            if ok then
                print(string.format("|cff4fd1c5[ForeverInvest]|r Checking guild for newer prices (%d item(s))...", result))
            else
                print("|cfff05c5c[ForeverInvest]|r " .. tostring(result))
            end
            return
        end

        local f = BuildMainFrame()
        if f:IsShown() then
            f:Hide()
        else
            f:Show()
        end
    end
end
