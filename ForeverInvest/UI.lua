local _, ns = ...

--------------------------------------------------------------------------------
-- ForeverInvest Main Window & Minimap Button
--------------------------------------------------------------------------------

local mainFrame = nil
local selectedLotKey = nil       -- specific lot key ("lot_1"), or nil
local selectedGroupItemID = nil  -- itemID when viewing combined averaged graph across multiple lots
local selectedWatchItemID = nil  -- itemID when viewing a watchlist item
local expandedGroups = {}        -- [itemID] = true when multi-lot dropdown is expanded
local sidebarMode = "active"     -- "active" | "watch" | "sold"
local selectedSoldIndex = nil
local rowPool = {}
local ShowRecordSalePopup -- forward declaration
local ShowRecipeEditorPopup -- forward declaration
local recipePopup = nil

local function StyleWindowFrame(frame)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile = true,
        tileSize = 32,
        edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 },
    })
    frame:SetBackdropColor(0.08, 0.08, 0.10, 0.96)
    frame:SetBackdropBorderColor(0.92, 0.80, 0.48, 1)
end

local function StyleInsetFrame(frame)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true,
        tileSize = 32,
        edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    frame:SetBackdropColor(0.05, 0.06, 0.08, 0.88)
    frame:SetBackdropBorderColor(0.55, 0.46, 0.28, 0.85)
end

local function StyleMenuPopover(frame)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true,
        tileSize = 32,
        edgeSize = 14,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    frame:SetBackdropColor(0.07, 0.07, 0.09, 0.98)
    frame:SetBackdropBorderColor(0.80, 0.67, 0.35, 1)
end

local function StyleBackdrop(frame, bgR, bgG, bgB, bgA, borderR, borderG, borderB)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    frame:SetBackdropColor(bgR or 0.08, bgG or 0.09, bgB or 0.11, bgA or 0.90)
    frame:SetBackdropBorderColor(borderR or 0.35, borderG or 0.30, borderB or 0.20, 0.75)
end

local function CreateStyledButton(parent, width, height, text)
    local btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    btn:SetSize(width, height)
    btn:SetText(text or "")
    btn.label = btn:GetFontString() or btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    return btn
end

local function CreateStyledEditBox(parent, width, height, placeholder)
    local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    eb:SetSize(width, height)
    eb:SetAutoFocus(false)
    eb:SetFontObject("ChatFontNormal")

    eb.placeholder = eb:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    eb.placeholder:SetPoint("LEFT", eb, "LEFT", 4, 0)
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

local function RunScanAndReport(scope)
    local scopeLabel = (scope == "active") and "active" or ((scope == "watchlist") and "watchlist" or "tracked")
    local ok, result, mode = ns.ScanTrackedItems(scope)
    if ok then
        if mode == "full" then
            print(string.format("|cff4fd1c5[ForeverInvest]|r Running Auctionator Full Scan (faster than scanning %d %s item(s) individually)...", result, scopeLabel))
        elseif mode == "partial_cd" then
            print(string.format("|cff4fd1c5[ForeverInvest]|r Scanning %d %s item(s) via Auctionator (Full Scan on cooldown)...", result, scopeLabel))
        else
            print(string.format("|cff4fd1c5[ForeverInvest]|r Scanning %d %s item(s) via Auctionator...", result, scopeLabel))
        end
    else
        print("|cfff05c5c[ForeverInvest]|r " .. tostring(result))
    end
end

local function AttachTooltip(frame, title, desc, anchor)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, anchor or "ANCHOR_BOTTOMLEFT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine(title, 1.0, 0.82, 0.0)
        if desc and desc ~= "" then
            GameTooltip:AddLine(desc, 0.88, 0.88, 0.88, true)
        end
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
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
    local totalWealth, totalCostBasis, totalProfit, roiPct, _, totalListingFees, _, openValue, openCost, unrealizedProfit, realizedProfit, realizedCash = ns.GetPortfolioTotals()
    local unColor = unrealizedProfit >= 0 and "|cff3ddc84" or "|cfff05c5c"
    local reColor = realizedProfit >= 0 and "|cff3ddc84" or "|cfff05c5c"
    mainFrame.summaryText:SetText(string.format(
        "Active Holdings: %s   |cff667085|||r   Unrealized: %s%s|r   |cff667085|||r   Realized: %s%s|r   |cff667085|||r   Total ROI: %+.1f%%",
        ns.FormatMoney(openValue),
        unColor,
        ns.FormatMoney(unrealizedProfit, true),
        reColor,
        ns.FormatMoney(realizedProfit, true),
        roiPct
    ))
    mainFrame.summaryMetrics = {
        openValue = openValue,
        openCost = openCost,
        realizedCash = realizedCash,
        totalWealth = totalWealth,
        totalCostBasis = totalCostBasis,
    }

    if ns.IsAuctionatorAvailable() then
        mainFrame.statusDot:SetTexture("Interface\\COMMON\\Indicator-Green")
        mainFrame.statusBtn.statusTitle = "Auctionator Connected"
        mainFrame.statusBtn.statusDesc = "Reading live market prices from Auctionator."
    else
        mainFrame.statusDot:SetTexture("Interface\\COMMON\\Indicator-Red")
        mainFrame.statusBtn.statusTitle = "Auctionator Not Found"
        mainFrame.statusBtn.statusDesc = "Enable Auctionator to load market prices and run scans."
    end

    -- 2. Sidebar 2x2 tabs: Row 1 = [Active] [Watch (N)], Row 2 = [Sold (N)] [Sort v]
    local soldCount = #(profile.soldHistory or {})
    local watchCount = 0
    for _ in pairs(profile.watchlist or {}) do watchCount = watchCount + 1 end
    mainFrame.watchTabBtn:SetText(watchCount > 0 and string.format("Watch (%d)", watchCount) or "Watch")
    mainFrame.soldTabBtn:SetText(string.format("Sold (%d)", soldCount))

    mainFrame.activeTabBtn:SetAlpha(sidebarMode == "active" and 1.0 or 0.65)
    mainFrame.watchTabBtn:SetAlpha(sidebarMode == "watch" and 1.0 or 0.65)
    mainFrame.soldTabBtn:SetAlpha(sidebarMode == "sold" and 1.0 or 0.65)

    -- Reset stale selections
    if selectedLotKey and not profile.investments[selectedLotKey] then
        selectedLotKey = nil
    end
    if selectedGroupItemID and not ns.HasTrackedItem(selectedGroupItemID) then
        selectedGroupItemID = nil
    end
    if selectedWatchItemID and not (profile.watchlist and profile.watchlist[selectedWatchItemID]) then
        selectedWatchItemID = nil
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
        -- Sort active groups according to ForeverInvestDB.settings.sortBy ("name"|"profit"|"roi"|"value")
        local sortBy = (ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.sortBy) or "name"
        for _, g in ipairs(groupList) do
            local m = ns.GetCombinedItemMetrics(g.itemID)
            g._profit = m and m.totalNetProfit or 0
            g._roi = m and m.roiPct or 0
            g._value = m and m.totalMarket or 0
        end
        table.sort(groupList, function(a, b)
            if sortBy == "profit" and a._profit ~= b._profit then
                return a._profit > b._profit
            elseif sortBy == "roi" and a._roi ~= b._roi then
                return a._roi > b._roi
            elseif sortBy == "value" and a._value ~= b._value then
                return a._value > b._value
            end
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
                    row:SetBackdropBorderColor(0.82, 0.67, 0.28, 0.95)
                    row:SetBackdropColor(0.18, 0.15, 0.09, 0.92)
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
                    parentRow:SetBackdropBorderColor(0.82, 0.67, 0.28, 0.95)
                    parentRow:SetBackdropColor(0.18, 0.15, 0.09, 0.92)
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
                            childRow:SetBackdropBorderColor(0.82, 0.67, 0.28, 0.95)
                            childRow:SetBackdropColor(0.18, 0.15, 0.09, 0.92)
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
    elseif sidebarMode == "watch" then
        local watchList = {}
        for _, w in pairs(profile.watchlist or {}) do
            table.insert(watchList, w)
        end
        local sortBy = (ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.sortBy) or "name"
        table.sort(watchList, function(a, b)
            if sortBy == "value" or sortBy == "profit" then
                local pa = ns.GetWatchlistPrice(a) or 0
                local pb = ns.GetWatchlistPrice(b) or 0
                if pa ~= pb then return pa > pb end
            end
            return (a.name or "") < (b.name or "")
        end)

        for idx, w in ipairs(watchList) do
            local row = AcquireSidebarRow(idx)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((idx - 1) * rowHeight))
            row:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -4, -((idx - 1) * rowHeight))
            row.icon:SetSize(26, 26)
            row.icon:SetPoint("LEFT", row, "LEFT", 6, 0)
            row.icon:SetTexture(w.icon or 134400)

            row.nameText:SetText(w.name or ("Item #" .. tostring(w.itemID)))
            local curPrice = ns.GetWatchlistPrice(w)
            local scanCount = w.history and #w.history or 0
            local craftUnit, _, missingMats = nil, 0, 0
            if w.trackMats and w.mats and #w.mats > 0 then
                craftUnit, _, missingMats = ns.GetWatchlistCraftCost(w)
            end
            if w.trackMats and craftUnit and craftUnit > 0 and curPrice and curPrice > 0 then
                local ahCut = ns.IsAHCutEnabled() and math.floor(curPrice * 0.05 + 0.5) or 0
                local margin = curPrice - craftUnit - ahCut
                local mPct = (margin / craftUnit) * 100
                local mc = margin >= 0 and "|cff3ddc84" or "|cfff05c5c"
                row.subText:SetText(string.format(
                    "|cff6ec6ff%s|r  %s%+.1f%% craft|r",
                    ns.FormatMoneyShort(curPrice),
                    mc,
                    mPct
                ))
            elseif w.trackMats and craftUnit and craftUnit > 0 then
                row.subText:SetText(string.format(
                    "|cff6ec6ff%s|r  |cffffb84dCraft %s|r",
                    curPrice and ns.FormatMoneyShort(curPrice) or "No scan",
                    ns.FormatMoneyShort(craftUnit)
                ))
            else
                row.subText:SetText(string.format(
                    "|cff6ec6ff%s|r  |cff8b95a5(%d scans)|r",
                    curPrice and ns.FormatMoneyShort(curPrice) or "No scan",
                    scanCount
                ))
            end

            if selectedWatchItemID == w.itemID then
                row:SetBackdropBorderColor(0.82, 0.67, 0.28, 0.95)
                row:SetBackdropColor(0.18, 0.15, 0.09, 0.92)
            else
                row:SetBackdropBorderColor(0.24, 0.34, 0.48, 0.85)
                row:SetBackdropColor(0.08, 0.11, 0.17, 0.92)
            end

            row:SetScript("OnClick", function()
                selectedWatchItemID = w.itemID
                RefreshUI()
            end)
            row:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine((w.link or w.name or "Watchlist Item") .. " |cff6ec6ff(Watchlist)|r", 1, 1, 1)
                GameTooltip:AddDoubleLine("Market Price:", curPrice and ns.FormatMoney(curPrice) or "No scan yet", 0.75, 0.8, 0.88, 1, 1, 1)
                if w.trackMats then
                    if craftUnit and craftUnit > 0 then
                        GameTooltip:AddDoubleLine("Craft Cost (unit):", ns.FormatMoney(craftUnit), 1.0, 0.78, 0.35, 1, 1, 1)
                        if curPrice and curPrice > 0 then
                            local ahCut = ns.IsAHCutEnabled() and math.floor(curPrice * 0.05 + 0.5) or 0
                            local margin = curPrice - craftUnit - ahCut
                            local mPct = (margin / craftUnit) * 100
                            local mc = margin >= 0 and { 0.25, 0.90, 0.55 } or { 0.95, 0.35, 0.35 }
                            GameTooltip:AddDoubleLine("Craft Margin:", string.format("%s (%+.1f%%)", ns.FormatMoney(margin, true), mPct), 0.75, 0.8, 0.88, mc[1], mc[2], mc[3])
                        end
                        if missingMats > 0 then
                            GameTooltip:AddLine(string.format("%d mat(s) missing scan data.", missingMats), 1.0, 0.65, 0.30)
                        end
                    else
                        GameTooltip:AddLine("Track Mats enabled — click Recipe to import or add mats.", 1.0, 0.82, 0.35)
                    end
                end
                GameTooltip:AddDoubleLine("Recorded Scans:", tostring(scanCount), 0.75, 0.8, 0.88, 0.85, 0.88, 0.92)
                GameTooltip:AddLine("Does not affect Portfolio Wealth or P&L.", 0.55, 0.62, 0.72)
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function() GameTooltip:Hide() end)
            row:Show()
        end

        scrollChild:SetHeight(math.max(1, #watchList * rowHeight))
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
            local tag = rec.isPartial and "|cffffd100[P]|r " or ""
            row.nameText:SetText(string.format("%s%s |cff8b95a5x%d|r", tag, rec.name or ("Item #" .. (rec.itemID or 0)), rec.totalSoldQty or 0))

            local p = rec.realizedProfit or 0
            local c = p >= 0 and "|cff3ddc84" or "|cfff05c5c"
            row.subText:SetText(string.format("%s%s (%+.1f%%)|r  |cff8b95a5%s|r", c, ns.FormatMoneyShort(p), rec.roiPct or 0, date("%m/%d", rec.closedAt or time())))

            if selectedSoldIndex == idx then
                row:SetBackdropBorderColor(0.82, 0.67, 0.28, 0.95)
                row:SetBackdropColor(0.18, 0.15, 0.09, 0.92)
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
    local activeTF = (ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.timeframe) or "all"
    local tfLabels = { ["24h"] = "24h v", ["7d"] = "7d v", ["30d"] = "1M v", ["1y"] = "1Y v", ["all"] = "All v" }
    if mainFrame.tfBtn then
        mainFrame.tfBtn:SetText(tfLabels[activeTF] or "All v")
    end
    local activeSort = (ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.sortBy) or "name"
    local sortLabels = { name = "Name v", profit = "Profit v", roi = "ROI % v", value = "Value v" }
    if mainFrame.sortBtn then
        mainFrame.sortBtn:SetText(sortLabels[activeSort] or "Name v")
        mainFrame.sortBtn:SetAlpha(sidebarMode == "sold" and 0.45 or 1.0)
    end

    mainFrame.watchConvertBtn:Hide()
    mainFrame.watchRemoveBtn:Hide()
    mainFrame.watchTrackMatsCheck:Hide()
    mainFrame.watchTrackMatsLabel:Hide()
    mainFrame.watchRecipeBtn:Hide()

    if sidebarMode == "watch" then
        mainFrame.editorPanel:Hide()
        mainFrame.undoSoldBtn:Hide()
        mainFrame.deleteSoldBtn:Hide()
        if selectedWatchItemID and profile.watchlist[selectedWatchItemID] then
            local w = profile.watchlist[selectedWatchItemID]
            local points = {}
            for _, snap in ipairs(w.history or {}) do
                table.insert(points, { t = snap.t, value = snap.price })
            end
            points = ns.FilterPointsByTimeframe(points, activeTF)

            local cur = ns.GetWatchlistPrice(w)
            local matCount = w.mats and #w.mats or 0
            local craftUnit, _, missingMats = nil, 0, 0
            local graphRef = nil
            local graphMeta = {}
            local graphTitle = string.format("%s — Watchlist Market Price", w.name or ("Item #" .. w.itemID))

            if w.trackMats then
                craftUnit, _, missingMats = ns.GetWatchlistCraftCost(w)
                local craftPts = {}
                for _, snap in ipairs(w.craftHistory or {}) do
                    table.insert(craftPts, { t = snap.t, value = snap.price })
                end
                craftPts = ns.FilterPointsByTimeframe(craftPts, activeTF)
                if craftUnit and craftUnit > 0 then
                    graphTitle = string.format("%s — Market Price vs. Craft Cost", w.name or ("Item #" .. w.itemID))
                    graphRef = craftUnit
                    graphMeta = {
                        refLabel = "Craft Cost (unit):",
                        secondaryLabel = "Craft Cost",
                        secondaryPoints = (#craftPts >= 2) and craftPts or nil,
                        includeAHCut = ns.IsAHCutEnabled(),
                    }
                end
            end

            mainFrame.graph:SetData(graphTitle, points, graphRef, graphMeta)

            if w.trackMats and craftUnit and craftUnit > 0 then
                local marginStr = ""
                if cur and cur > 0 then
                    local ahCut = ns.IsAHCutEnabled() and math.floor(cur * 0.05 + 0.5) or 0
                    local margin = cur - craftUnit - ahCut
                    local mPct = (margin / craftUnit) * 100
                    local mc = margin >= 0 and "|cff3ddc84" or "|cfff05c5c"
                    marginStr = string.format("  |  Margin: %s%s (%+.1f%%)|r", mc, ns.FormatMoney(margin, true), mPct)
                end
                local missNote = (missingMats > 0) and string.format("  |cffffa54d(%d mat missing)|r", missingMats) or ""
                mainFrame.portfolioHint:SetText(string.format(
                    "Market: %s  |  Craft Cost: |cffffb84d%s|r%s%s",
                    cur and ns.FormatMoney(cur) or "|cff888888No scan|r",
                    ns.FormatMoney(craftUnit),
                    marginStr,
                    missNote
                ))
            else
                mainFrame.portfolioHint:SetText(string.format(
                    "Watchlist: %s  |  Current Scan: %s  |  %d scan point(s)",
                    w.name or ("Item #" .. w.itemID),
                    cur and ns.FormatMoney(cur) or "|cff888888No scan yet|r",
                    #(w.history or {})
                ))
            end

            local isCraftable = (ns.HasRecipeForItem and ns.HasRecipeForItem(w.itemID))
                or (w.trackMats == true)
                or (w.mats and #w.mats > 0)

            mainFrame.watchConvertBtn:ClearAllPoints()
            if isCraftable then
                mainFrame.watchTrackMatsCheck:SetChecked(w.trackMats == true)
                mainFrame.watchTrackMatsCheck:ClearAllPoints()
                if w.trackMats then
                    mainFrame.watchTrackMatsCheck:SetPoint("TOP", mainFrame.portfolioHint, "BOTTOM", -186, -6)
                    mainFrame.watchRecipeBtn:SetText(matCount > 0 and string.format("Recipe (%d)", matCount) or "Set Recipe")
                    mainFrame.watchRecipeBtn:Show()
                    mainFrame.watchConvertBtn:SetPoint("LEFT", mainFrame.watchRecipeBtn, "RIGHT", 8, 0)
                else
                    mainFrame.watchTrackMatsCheck:SetPoint("TOP", mainFrame.portfolioHint, "BOTTOM", -142, -6)
                    mainFrame.watchConvertBtn:SetPoint("LEFT", mainFrame.watchTrackMatsLabel, "RIGHT", 10, 0)
                end
                mainFrame.watchTrackMatsCheck:Show()
                mainFrame.watchTrackMatsLabel:Show()
            else
                mainFrame.watchConvertBtn:SetPoint("TOP", mainFrame.portfolioHint, "BOTTOM", -44, -6)
            end
            mainFrame.watchConvertBtn:Show()
            mainFrame.watchRemoveBtn:Show()
        else
            local points = {}
            for _, snap in ipairs(profile.portfolioHistory) do
                table.insert(points, { t = snap.t, value = snap.value })
            end
            points = ns.FilterPointsByTimeframe(points, activeTF)
            mainFrame.graph:SetData("Total Wealth (Open + Realized Cash) vs. Cost Basis", points, totalCostBasis, {
                refLabel = "Total Cost Basis:",
                purchaseBase = totalCostBasis - (totalListingFees or 0),
                listingFee = totalListingFees or 0,
                includeAHCut = false,
            })
            mainFrame.portfolioHint:SetText("Select a Watchlist item on the left to view its scan graph, or add one below with + Watch.")
        end
        mainFrame.portfolioHint:Show()
    elseif sidebarMode == "sold" then
        local roiPoints = ns.BuildRealizedROISeries(activeTF)
        local windowNames = { ["24h"] = "24h", ["7d"] = "7d", ["30d"] = "1M", ["1y"] = "1Y", ["all"] = "All Time" }
        mainFrame.graph:SetData(
            string.format("Cumulative Realized ROI %% (%s) vs. 0%%", windowNames[activeTF] or "All Time"),
            roiPoints,
            0,
            { mode = "percent", allowZeroRef = true }
        )
        mainFrame.editorPanel:Hide()
        if selectedSoldIndex and profile.soldHistory[selectedSoldIndex] then
            local rec = profile.soldHistory[selectedSoldIndex]
            local p = rec.realizedProfit or 0
            local c = p >= 0 and "|cff3ddc84" or "|cfff05c5c"
            local kind = rec.isPartial and "Partial Sale" or "Closed Trade"
            local unitNote = (rec.unitSalePrice and rec.unitSalePrice > 0)
                and (" @ " .. ns.FormatMoneyShort(rec.unitSalePrice) .. " ea")
                or ""
            mainFrame.portfolioHint:SetText(string.format(
                "%s: %s (x%d%s)  |  Realized: %s%s (%+.1f%%)|r  |  %s",
                kind,
                rec.name or "Item",
                rec.totalSoldQty or 0,
                unitNote,
                c,
                ns.FormatMoney(p, true),
                rec.roiPct or 0,
                date("%Y-%m-%d", rec.closedAt or time())
            ))
            mainFrame.undoSoldBtn:Show()
            mainFrame.deleteSoldBtn:Show()
        else
            mainFrame.portfolioHint:SetText("Select a sale on the left to inspect, undo, or remove it.")
            mainFrame.undoSoldBtn:Hide()
            mainFrame.deleteSoldBtn:Hide()
        end
        mainFrame.portfolioHint:Show()
    elseif selectedGroupItemID ~= nil and selectedLotKey == nil then
        -- Combined averaged graph across ALL lots of this item
        local combined = ns.GetCombinedItemMetrics(selectedGroupItemID)
        if combined then
            local pts = ns.FilterPointsByTimeframe(combined.historyPoints, activeTF)
            mainFrame.graph:SetData(
                string.format("%s (%d Lots, x%d) — Averaged Price vs. Break-Even", combined.name or ("Item #" .. selectedGroupItemID), combined.lotCount, combined.totalQty),
                pts,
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
        mainFrame.undoSoldBtn:Hide()
        mainFrame.deleteSoldBtn:Hide()
        mainFrame.portfolioHint:Show()
    elseif selectedLotKey == nil then
        -- Portfolio graph: Total Wealth (Open Holdings + Realized Cash)
        local points = {}
        for _, snap in ipairs(profile.portfolioHistory) do
            table.insert(points, { t = snap.t, value = snap.value })
        end
        points = ns.FilterPointsByTimeframe(points, activeTF)
        mainFrame.graph:SetData("Total Wealth (Open + Realized Cash) vs. Cost Basis", points, totalCostBasis, {
            refLabel = "Total Cost Basis:",
            purchaseBase = totalCostBasis - (totalListingFees or 0),
            listingFee = totalListingFees or 0,
            includeAHCut = false,
        })
        mainFrame.editorPanel:Hide()
        mainFrame.undoSoldBtn:Hide()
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
        points = ns.FilterPointsByTimeframe(points, activeTF)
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
        mainFrame.undoSoldBtn:Hide()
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

    if recipePopup and recipePopup:IsShown() and recipePopup.RefreshRows then
        recipePopup.RefreshRows()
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
    local savedW = (ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.windowWidth) or 800
    local savedH = (ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.windowHeight) or 515
    f:SetSize(math.max(740, math.min(1300, savedW)), math.max(460, math.min(860, savedH)))
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(740, 460, 1300, 860)
    elseif f.SetMinResize then
        f:SetMinResize(740, 460)
        if f.SetMaxResize then f:SetMaxResize(1300, 860) end
    end
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetFrameStrata("HIGH")
    StyleWindowFrame(f)

    -- Blizzard bottom-right resize grip
    local resizeGrip = CreateFrame("Button", nil, f)
    resizeGrip:SetSize(16, 16)
    resizeGrip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 6)
    if resizeGrip.SetNormalTexture then
        resizeGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
        resizeGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
        resizeGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    end
    resizeGrip:SetScript("OnMouseDown", function()
        f:StartSizing("BOTTOMRIGHT")
    end)
    resizeGrip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        if ForeverInvestDB and ForeverInvestDB.settings then
            ForeverInvestDB.settings.windowWidth = math.floor(f:GetWidth() + 0.5)
            ForeverInvestDB.settings.windowHeight = math.floor(f:GetHeight() + 0.5)
        end
        RefreshUI()
    end)

    f:SetScript("OnSizeChanged", function(self)
        if self:IsShown() then
            RefreshUI()
        end
    end)

    tinsert(UISpecialFrames, "ForeverInvestMainFrame")

    -- Native Blizzard Close Button
    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
    closeBtn:SetScript("OnClick", function() f:Hide() end)

    -- Header Left: Emblem + Gold Title + Minimal Status Dot (hover for status)
    local titleIcon = f:CreateTexture(nil, "ARTWORK")
    titleIcon:SetSize(20, 20)
    titleIcon:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
    titleIcon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("LEFT", titleIcon, "RIGHT", 7, 0)
    title:SetText("|cffffd100ForeverInvest|r")

    local statusBtn = CreateFrame("Button", nil, f)
    statusBtn:SetSize(16, 16)
    statusBtn:SetPoint("LEFT", title, "RIGHT", 6, 0)
    f.statusDot = statusBtn:CreateTexture(nil, "OVERLAY")
    f.statusDot:SetSize(14, 14)
    f.statusDot:SetPoint("CENTER")
    f.statusDot:SetTexture("Interface\\COMMON\\Indicator-Green")
    statusBtn.statusTitle = "Auctionator Status"
    statusBtn.statusDesc = ""
    statusBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine(self.statusTitle, 1.0, 0.82, 0.0)
        GameTooltip:AddLine(self.statusDesc, 0.88, 0.88, 0.88, true)
        GameTooltip:Show()
    end)
    statusBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.statusBtn = statusBtn

    -- Header Right: [Sync v] [Options Cogwheel] [X]
    local optionsBtn = CreateFrame("Button", nil, f)
    optionsBtn:SetSize(24, 24)
    optionsBtn:SetPoint("RIGHT", closeBtn, "LEFT", -6, 0)
    local optTex = optionsBtn:CreateTexture(nil, "ARTWORK")
    optTex:SetAllPoints()
    optTex:SetTexture("Interface\\Buttons\\UI-OptionsButton")
    optionsBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    AttachTooltip(optionsBtn, "Options", "Configure AH purchase prompts and 5% Auction House fee calculations.")

    local syncDropBtn = CreateStyledButton(f, 84, 22, "Sync v")
    syncDropBtn:SetPoint("RIGHT", optionsBtn, "LEFT", -6, 0)
    AttachTooltip(syncDropBtn, "Sync & Scans", "Open sync actions: local Auctionator refresh, targeted AH scan, or Guild Sync.")

    -- Popover 1: Options Cogwheel Menu
    local optionsMenu = CreateFrame("Frame", nil, f, "BackdropTemplate")
    optionsMenu:SetFrameStrata("DIALOG")
    optionsMenu:SetSize(222, 156)
    optionsMenu:SetPoint("TOPRIGHT", optionsBtn, "BOTTOMRIGHT", 4, -4)
    StyleMenuPopover(optionsMenu)
    optionsMenu:Hide()

    local optHeader = optionsMenu:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optHeader:SetPoint("TOPLEFT", optionsMenu, "TOPLEFT", 12, -10)
    optHeader:SetText("|cffffd100Options|r")

    local autoCheck = CreateFrame("CheckButton", nil, optionsMenu, "UICheckButtonTemplate")
    autoCheck:SetSize(22, 22)
    autoCheck:SetPoint("TOPLEFT", optHeader, "BOTTOMLEFT", -2, -6)
    autoCheck:SetChecked(ForeverInvestDB.settings.autoTrackPurchases ~= false)
    autoCheck:SetScript("OnClick", function(self)
        ForeverInvestDB.settings.autoTrackPurchases = self:GetChecked() and true or false
    end)
    local autoLabel = optionsMenu:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    autoLabel:SetPoint("LEFT", autoCheck, "RIGHT", 4, 0)
    autoLabel:SetText("AH Buy Prompt & Mail Sync")
    AttachTooltip(autoCheck, "AH Buy Prompt & Mail Sync", "Prompts you to pick investments when closing the AH, and auto-tracks mailbox sales and lost deposits on returned auctions.", "ANCHOR_LEFT")

    local cutCheck = CreateFrame("CheckButton", nil, optionsMenu, "UICheckButtonTemplate")
    cutCheck:SetSize(22, 22)
    cutCheck:SetPoint("TOPLEFT", autoCheck, "BOTTOMLEFT", 0, -2)
    cutCheck:SetChecked(ns.IsAHCutEnabled())
    cutCheck:SetScript("OnClick", function(self)
        ForeverInvestDB.settings.includeAHCut = self:GetChecked() and true or false
        RefreshUI()
    end)
    local cutLabel = optionsMenu:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cutLabel:SetPoint("LEFT", cutCheck, "RIGHT", 4, 0)
    cutLabel:SetText("Include 5% AH Cut")
    AttachTooltip(cutCheck, "Include 5% AH Cut", "Subtracts WoW's standard 5% Auction House cut from break-even baselines and unrealized net profit.", "ANCHOR_LEFT")

    local tipCheck = CreateFrame("CheckButton", nil, optionsMenu, "UICheckButtonTemplate")
    tipCheck:SetSize(22, 22)
    tipCheck:SetPoint("TOPLEFT", cutCheck, "BOTTOMLEFT", 0, -2)
    tipCheck:SetChecked(ForeverInvestDB.settings.showTooltips ~= false)
    tipCheck:SetScript("OnClick", function(self)
        ForeverInvestDB.settings.showTooltips = self:GetChecked() and true or false
    end)
    local tipLabel = optionsMenu:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    tipLabel:SetPoint("LEFT", tipCheck, "RIGHT", 4, 0)
    tipLabel:SetText("Show Item Tooltips")
    AttachTooltip(tipCheck, "Show Item Tooltips", "Shows held quantity, average buy price, and 5% AH break-even when hovering tracked items in your bags or the Auction House.", "ANCHOR_LEFT")

    local miniCheck = CreateFrame("CheckButton", nil, optionsMenu, "UICheckButtonTemplate")
    miniCheck:SetSize(22, 22)
    miniCheck:SetPoint("TOPLEFT", tipCheck, "BOTTOMLEFT", 0, -2)
    miniCheck:SetChecked(ForeverInvestDB.settings.showMinimapButton ~= false)
    miniCheck:SetScript("OnClick", function(self)
        local show = self:GetChecked() and true or false
        ForeverInvestDB.settings.showMinimapButton = show
        if ForeverInvestMinimapButton then
            if show then ForeverInvestMinimapButton:Show() else ForeverInvestMinimapButton:Hide() end
        end
    end)
    local miniLabel = optionsMenu:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    miniLabel:SetPoint("LEFT", miniCheck, "RIGHT", 4, 0)
    miniLabel:SetText("Show Minimap Button")
    AttachTooltip(miniCheck, "Show Minimap Button", "Shows or hides the draggable minimap button (supports round and square minimaps).", "ANCHOR_LEFT")

    local undercutCheck = CreateFrame("CheckButton", nil, optionsMenu, "UICheckButtonTemplate")
    undercutCheck:SetSize(22, 22)
    undercutCheck:SetPoint("TOPLEFT", miniCheck, "BOTTOMLEFT", 0, -2)
    undercutCheck:SetChecked(ns.IsUndercutFilterEnabled())
    undercutCheck:SetScript("OnClick", function(self)
        ForeverInvestDB.settings.filterUndercuts = self:GetChecked() and true or false
        RefreshUI()
    end)
    local undercutLabel = optionsMenu:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    undercutLabel:SetPoint("LEFT", undercutCheck, "RIGHT", 4, 0)
    undercutLabel:SetText("Filter Undercut Baits")
    AttachTooltip(undercutCheck, "Dynamic Undercut Filter", "Listens to your live AH scans and dynamically skips tiny undercut/bait walls (5% volume floor on high-volume commodities like Silk Cloth, or >15% single-unit baits on rare items).", "ANCHOR_LEFT")

    -- Popover 2: Sync Dropdown Menu (to the left of the cogwheel)
    local syncMenu = CreateFrame("Frame", nil, f, "BackdropTemplate")
    syncMenu:SetFrameStrata("DIALOG")
    syncMenu:SetSize(182, 158)
    syncMenu:SetPoint("TOPRIGHT", syncDropBtn, "BOTTOMRIGHT", 0, -4)
    StyleMenuPopover(syncMenu)
    syncMenu:Hide()

    local syncActions = {
        {
            text = "Sync Local Scans",
            title = "Sync Local Scans",
            desc = "Refreshes all tracked items from your local Auctionator scan database.",
            onClick = function()
                local count = ns.RefreshAllPrices()
                print(string.format("|cff4fd1c5[ForeverInvest]|r Synced %d item(s) from Auctionator.", count))
            end,
        },
        {
            text = "Scan All (AH)",
            title = "Scan All Tracked (AH)  [/fi scan]",
            desc = "Scans Active + Watchlist items. Automatically switches to Auctionator Full Scan when 18+ items are queued and Full Scan is ready.",
            onClick = function()
                RunScanAndReport("all")
            end,
        },
        {
            text = "Scan Active (AH)",
            title = "Scan Active Only (AH)  [/fi scan a]",
            desc = "Scans only your Active portfolio items. Automatically uses Full Scan if 18+ items and ready.",
            onClick = function()
                RunScanAndReport("active")
            end,
        },
        {
            text = "Scan Watchlist (AH)",
            title = "Scan Watchlist Only (AH)  [/fi scan w]",
            desc = "Scans only your Watchlist items. Automatically uses Full Scan if 18+ items and ready.",
            onClick = function()
                RunScanAndReport("watchlist")
            end,
        },
        {
            text = "Guild Sync",
            title = "Guild Scan Sync",
            desc = "Silently requests newer Auctionator prices for your tracked items from online guildmates running ForeverInvest or ForeverInvestSync.",
            onClick = function()
                local ok, result = ns.RequestGuildSync()
                if ok then
                    print(string.format("|cff4fd1c5[ForeverInvest]|r Checking guild for newer prices (%d item(s))...", result))
                else
                    print("|cfff05c5c[ForeverInvest]|r " .. tostring(result))
                end
            end,
        },
    }

    for i, action in ipairs(syncActions) do
        local itemBtn = CreateFrame("Button", nil, syncMenu)
        itemBtn:SetSize(166, 26)
        itemBtn:SetPoint("TOPLEFT", syncMenu, "TOPLEFT", 8, -10 - (i - 1) * 28)

        local hl = itemBtn:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(0.85, 0.70, 0.30, 0.22)

        local lbl = itemBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", itemBtn, "LEFT", 8, 0)
        lbl:SetText(action.text)

        AttachTooltip(itemBtn, action.title, action.desc, "ANCHOR_LEFT")
        itemBtn:SetScript("OnClick", function()
            syncMenu:Hide()
            action.onClick()
        end)
    end

    optionsBtn:SetScript("OnClick", function()
        syncMenu:Hide()
        if optionsMenu:IsShown() then
            optionsMenu:Hide()
        else
            optionsMenu:Show()
        end
    end)

    syncDropBtn:SetScript("OnClick", function()
        optionsMenu:Hide()
        if syncMenu:IsShown() then
            syncMenu:Hide()
        else
            syncMenu:Show()
        end
    end)

    f.optionsMenu = optionsMenu
    f.syncMenu = syncMenu

    -- Summary bar (clean Blizzard inset)
    local summaryBar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    summaryBar:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -44)
    summaryBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -44)
    summaryBar:SetHeight(30)
    summaryBar:EnableMouse(true)
    StyleInsetFrame(summaryBar)
    summaryBar:SetScript("OnEnter", function(self)
        local m = f.summaryMetrics
        if not m then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Portfolio Summary", 1.0, 0.82, 0.0)
        GameTooltip:AddDoubleLine("Active Holdings (Market):", ns.FormatMoney(m.openValue or 0), 0.75, 0.8, 0.88, 1, 1, 1)
        GameTooltip:AddDoubleLine("Active Cost Basis:", ns.FormatMoney(m.openCost or 0), 0.75, 0.8, 0.88, 0.85, 0.88, 0.92)
        GameTooltip:AddDoubleLine("Realized Cash (Sold):", ns.FormatMoney(m.realizedCash or 0), 0.75, 0.8, 0.88, 1, 1, 1)
        GameTooltip:AddDoubleLine("Total Wealth (Active + Cash):", ns.FormatMoney(m.totalWealth or 0), 0.75, 0.8, 0.88, 0.25, 0.90, 0.55)
        GameTooltip:Show()
    end)
    summaryBar:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f.summaryText = summaryBar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.summaryText:SetPoint("LEFT", summaryBar, "LEFT", 12, 0)

    -- Left Sidebar (Tracked Investments)
    local sidebar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    sidebar:SetPoint("TOPLEFT", summaryBar, "BOTTOMLEFT", 0, -8)
    sidebar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 54)
    sidebar:SetWidth(226)
    StyleInsetFrame(sidebar)

    -- Sidebar 2x2 Grid: Row 1 = [Active] [Watch], Row 2 = [Sold (N)] [Sort v]
    f.activeTabBtn = CreateStyledButton(sidebar, 102, 22, "Active")
    f.activeTabBtn:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 8, -8)
    AttachTooltip(f.activeTabBtn, "Active Portfolio", "Show active investments and jump back to the Total Wealth portfolio graph.")
    f.activeTabBtn:SetScript("OnClick", function()
        sidebarMode = "active"
        selectedLotKey = nil
        selectedGroupItemID = nil
        RefreshUI()
    end)

    f.watchTabBtn = CreateStyledButton(sidebar, 102, 22, "Watch")
    f.watchTabBtn:SetPoint("LEFT", f.activeTabBtn, "RIGHT", 6, 0)
    AttachTooltip(f.watchTabBtn, "Watchlist", "Track market scan graphs for items you haven't bought yet (does not affect Portfolio P&L).")
    f.watchTabBtn:SetScript("OnClick", function()
        sidebarMode = "watch"
        RefreshUI()
    end)

    f.soldTabBtn = CreateStyledButton(sidebar, 102, 22, "Sold (0)")
    f.soldTabBtn:SetPoint("TOPLEFT", f.activeTabBtn, "BOTTOMLEFT", 0, -6)
    f.soldTabBtn:SetScript("OnClick", function()
        sidebarMode = "sold"
        RefreshUI()
    end)

    -- Sidebar Sort Dropdown (Row 2 right)
    f.sortBtn = CreateStyledButton(sidebar, 102, 22, "Name v")
    f.sortBtn:SetPoint("LEFT", f.soldTabBtn, "RIGHT", 6, 0)
    AttachTooltip(f.sortBtn, "Sort List", "Sort items by Name, Net Profit, ROI %, or Total Market Value.")

    local sortMenu = CreateFrame("Frame", nil, f, "BackdropTemplate")
    sortMenu:SetFrameStrata("DIALOG")
    sortMenu:SetSize(128, 126)
    sortMenu:SetPoint("TOPLEFT", f.sortBtn, "BOTTOMLEFT", 0, -4)
    StyleMenuPopover(sortMenu)
    sortMenu:Hide()

    local sortChoices = {
        { key = "name",   label = "Name (A-Z)" },
        { key = "profit", label = "Net Profit" },
        { key = "roi",    label = "ROI %" },
        { key = "value",  label = "Total Value" },
    }
    for i, opt in ipairs(sortChoices) do
        local b = CreateFrame("Button", nil, sortMenu)
        b:SetSize(112, 24)
        b:SetPoint("TOPLEFT", sortMenu, "TOPLEFT", 8, -10 - (i - 1) * 26)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(0.85, 0.70, 0.30, 0.22)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", b, "LEFT", 6, 0)
        lbl:SetText(opt.label)
        b:SetScript("OnClick", function()
            ForeverInvestDB.settings.sortBy = opt.key
            sortMenu:Hide()
            RefreshUI()
        end)
    end
    f.sortBtn:SetScript("OnClick", function()
        if sidebarMode == "sold" then return end
        if f.tfMenu then f.tfMenu:Hide() end
        optionsMenu:Hide()
        syncMenu:Hide()
        if sortMenu:IsShown() then sortMenu:Hide() else sortMenu:Show() end
    end)
    f.sortMenu = sortMenu

    local scrollFrame = CreateFrame("ScrollFrame", nil, sidebar, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", f.soldTabBtn, "BOTTOMLEFT", 0, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -26, 8)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetWidth(188)
    scrollChild:SetHeight(1)
    scrollFrame:SetScrollChild(scrollChild)
    f.listScrollChild = scrollChild

    -- Right Panel: Bottom Editor anchored at fixed height so Graph scales dynamically on window resize!
    local editor = CreateFrame("Frame", nil, f, "BackdropTemplate")
    editor:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMRIGHT", 8, 0)
    editor:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 54)
    editor:SetHeight(86)
    StyleInsetFrame(editor)
    f.editorPanel = editor

    -- Right Panel: Reactive Stock Graph (stretches in both width & height!)
    f.graph = ns.CreateGraphWidget(f)
    f.graph:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 8, 0)
    f.graph:SetPoint("BOTTOMRIGHT", editor, "TOPRIGHT", 0, 8)

    f.tfBtn = CreateStyledButton(f.graph, 62, 18, "All v")
    f.tfBtn:SetPoint("TOPRIGHT", f.graph, "TOPRIGHT", -8, -5)
    AttachTooltip(f.tfBtn, "Graph Timeframe", "Filter the graph to the last 24 hours, 7 days, 30 days, or all scan history.")

    local tfMenu = CreateFrame("Frame", nil, f, "BackdropTemplate")
    tfMenu:SetFrameStrata("DIALOG")
    tfMenu:SetSize(108, 152)
    tfMenu:SetPoint("TOPRIGHT", f.tfBtn, "BOTTOMRIGHT", 0, -4)
    StyleMenuPopover(tfMenu)
    tfMenu:Hide()

    local tfChoices = {
        { key = "24h", label = "Last 24h" },
        { key = "7d",  label = "Last 7 Days" },
        { key = "30d", label = "Last 1 Month" },
        { key = "1y",  label = "Last 1 Year" },
        { key = "all", label = "All Time" },
    }
    for i, opt in ipairs(tfChoices) do
        local b = CreateFrame("Button", nil, tfMenu)
        b:SetSize(92, 24)
        b:SetPoint("TOPLEFT", tfMenu, "TOPLEFT", 8, -10 - (i - 1) * 26)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(0.85, 0.70, 0.30, 0.22)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", b, "LEFT", 6, 0)
        lbl:SetText(opt.label)
        b:SetScript("OnClick", function()
            ForeverInvestDB.settings.timeframe = opt.key
            tfMenu:Hide()
            RefreshUI()
        end)
    end
    f.tfBtn:SetScript("OnClick", function()
        sortMenu:Hide()
        optionsMenu:Hide()
        syncMenu:Hide()
        if tfMenu:IsShown() then tfMenu:Hide() else tfMenu:Show() end
    end)
    f.tfMenu = tfMenu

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

    f.undoSoldBtn = CreateStyledButton(f, 92, 22, "Undo Sale")
    f.undoSoldBtn:SetPoint("TOP", f.portfolioHint, "BOTTOM", -54, -6)
    f.undoSoldBtn.label:SetTextColor(1.0, 0.82, 0.0)
    AttachTooltip(f.undoSoldBtn, "Undo Sale", "Reverses this sale's Realized P&L AND restores the sold quantity and fees back into the active lot.")
    f.undoSoldBtn:SetScript("OnClick", function()
        if selectedSoldIndex then
            ns.RemoveSoldHistory(selectedSoldIndex, true)
            selectedSoldIndex = nil
            RefreshUI()
        end
    end)
    f.undoSoldBtn:Hide()

    f.deleteSoldBtn = CreateStyledButton(f, 102, 22, "Remove Entry")
    f.deleteSoldBtn:SetPoint("LEFT", f.undoSoldBtn, "RIGHT", 8, 0)
    f.deleteSoldBtn.label:SetTextColor(1.0, 0.45, 0.45)
    AttachTooltip(f.deleteSoldBtn, "Remove Entry", "Removes this sale from history and reverses its Realized P&L without changing your current open quantity.")
    f.deleteSoldBtn:SetScript("OnClick", function()
        if selectedSoldIndex then
            ns.RemoveSoldHistory(selectedSoldIndex, false)
            selectedSoldIndex = nil
            RefreshUI()
        end
    end)
    f.deleteSoldBtn:Hide()

    f.watchTrackMatsCheck = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    f.watchTrackMatsCheck:SetSize(22, 22)
    f.watchTrackMatsCheck:SetPoint("TOP", f.portfolioHint, "BOTTOM", -186, -6)
    AttachTooltip(f.watchTrackMatsCheck, "Track Crafting Mats", "Enable to track required crafting materials alongside this Watchlist item and compare Craft Cost vs. Market Price on the graph.")
    f.watchTrackMatsCheck:SetScript("OnClick", function(self)
        if not selectedWatchItemID then return end
        local enabled = self:GetChecked() and true or false
        ns.SetWatchlistTrackMats(selectedWatchItemID, enabled)
        local profile = ns.GetProfile()
        local w = profile.watchlist[selectedWatchItemID]
        if enabled and w and (not w.mats or #w.mats == 0) then
            ShowRecipeEditorPopup(selectedWatchItemID)
        end
    end)
    f.watchTrackMatsCheck:Hide()

    f.watchTrackMatsLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.watchTrackMatsLabel:SetPoint("LEFT", f.watchTrackMatsCheck, "RIGHT", 2, 0)
    f.watchTrackMatsLabel:SetText("Track Mats")
    f.watchTrackMatsLabel:Hide()

    f.watchRecipeBtn = CreateStyledButton(f, 82, 22, "Set Recipe")
    f.watchRecipeBtn:SetPoint("LEFT", f.watchTrackMatsLabel, "RIGHT", 8, 0)
    f.watchRecipeBtn.label:SetTextColor(1.0, 0.82, 0.30)
    AttachTooltip(f.watchRecipeBtn, "Edit Crafting Recipe", "Import materials from your open Profession window or add/remove mats manually.")
    f.watchRecipeBtn:SetScript("OnClick", function()
        if selectedWatchItemID then
            ShowRecipeEditorPopup(selectedWatchItemID)
        end
    end)
    f.watchRecipeBtn:Hide()

    f.watchConvertBtn = CreateStyledButton(f, 114, 22, "+ Move to Active")
    f.watchConvertBtn:SetPoint("LEFT", f.watchRecipeBtn, "RIGHT", 8, 0)
    f.watchConvertBtn.label:SetTextColor(0.24, 0.90, 0.56)
    AttachTooltip(f.watchConvertBtn, "Move to Active", "Creates a tracked investment lot at the current scan price and removes it from your Watchlist.")
    f.watchConvertBtn:SetScript("OnClick", function()
        if not selectedWatchItemID then return end
        local profile = ns.GetProfile()
        local w = profile.watchlist[selectedWatchItemID]
        if w then
            local ok, newLotKey = ns.RecordPurchase(w.itemID, 1, ns.GetWatchlistPrice(w), w.link, false)
            if ok then
                ns.RemoveWatchlistItem(w.itemID)
                selectedWatchItemID = nil
                sidebarMode = "active"
                selectedLotKey = newLotKey
                RefreshUI()
            end
        end
    end)
    f.watchConvertBtn:Hide()

    f.watchRemoveBtn = CreateStyledButton(f, 76, 22, "Remove")
    f.watchRemoveBtn:SetPoint("LEFT", f.watchConvertBtn, "RIGHT", 8, 0)
    f.watchRemoveBtn.label:SetTextColor(1.0, 0.45, 0.45)
    f.watchRemoveBtn:SetScript("OnClick", function()
        if selectedWatchItemID then
            ns.RemoveWatchlistItem(selectedWatchItemID)
            selectedWatchItemID = nil
            RefreshUI()
        end
    end)
    f.watchRemoveBtn:Hide()

    -- Bottom Bar: Quick Add Investment (supports Alt-click item, Item Name search, or Item ID)
    local addBar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    addBar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
    addBar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 12)
    addBar:SetHeight(34)
    StyleInsetFrame(addBar)

    local addLbl = addBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    addLbl:SetPoint("LEFT", addBar, "LEFT", 10, 0)
    addLbl:SetText("Add Item:")

    local addItemBox = CreateStyledEditBox(addBar, 240, 22, "Alt-click item, name, or ID")
    addItemBox:SetPoint("LEFT", addLbl, "RIGHT", 10, 0)

    local addQtyBox = CreateStyledEditBox(addBar, 48, 22, "Qty")
    addQtyBox:SetPoint("LEFT", addItemBox, "RIGHT", 12, 0)
    addQtyBox:SetText("1")

    local addPriceBox = CreateStyledEditBox(addBar, 136, 22, "Price (blank = scan)")
    addPriceBox:SetPoint("LEFT", addQtyBox, "RIGHT", 12, 0)

    -- Autocomplete dropdown above the Add Item box for searching by name
    local suggestFrame = CreateFrame("Frame", nil, f, "BackdropTemplate")
    suggestFrame:SetFrameStrata("DIALOG")
    suggestFrame:SetPoint("BOTTOMLEFT", addItemBox, "TOPLEFT", -4, 4)
    suggestFrame:SetWidth(290)
    suggestFrame:SetHeight(10)
    StyleMenuPopover(suggestFrame)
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

    local searchDebounceSeq = 0
    addItemBox:HookScript("OnEditFocusGained", function()
        if ns.WarmItemSearchIndex then
            ns.WarmItemSearchIndex()
        end
    end)

    addItemBox:HookScript("OnTextChanged", function(self)
        if not suppressSuggest then
            selectedSuggestID = nil
            selectedSuggestLink = nil
        end
        local text = self:GetText()
        if suppressSuggest or not text or #text < 2 or text:find("|Hitem:") or text:match("^%s*%d+%s*$") then
            searchDebounceSeq = searchDebounceSeq + 1
            HideSuggestions()
            return
        end
        searchDebounceSeq = searchDebounceSeq + 1
        local mySeq = searchDebounceSeq
        if C_Timer and C_Timer.After then
            C_Timer.After(0.15, function()
                if mySeq == searchDebounceSeq and addItemBox:IsShown() then
                    UpdateSuggestions(addItemBox:GetText())
                end
            end)
        else
            UpdateSuggestions(text)
        end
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

    local addBtn = CreateStyledButton(addBar, 74, 22, "+ Track")
    addBtn:SetPoint("LEFT", addPriceBox, "RIGHT", 8, 0)
    AttachTooltip(addBtn, "Track Investment", "Adds this item as an active investment lot using the entered Qty and Price (or current scan price if blank).")
    addBtn:SetScript("OnClick", SubmitAddItem)

    local watchBtn = CreateStyledButton(addBar, 74, 22, "+ Watch")
    watchBtn:SetPoint("LEFT", addBtn, "RIGHT", 6, 0)
    watchBtn.label:SetTextColor(0.55, 0.84, 1.0)
    AttachTooltip(watchBtn, "Add to Watchlist", "Adds this item to your Watchlist to graph scan prices without setting a buy price or affecting Portfolio P&L.")
    watchBtn:SetScript("OnClick", function()
        local raw = addItemBox:GetText()
        local itemID, itemLink = selectedSuggestID, selectedSuggestLink
        if not itemID then
            itemID, itemLink = ns.ResolveItemInput(raw)
        end
        if not itemID then
            print("|cfff05c5c[ForeverInvest]|r Item not found. Alt-click an item, enter an Item ID, or pick a name from the list.")
            return
        end
        local ok, idOrErr = ns.AddWatchlistItem(itemID, itemLink)
        if ok then
            suppressSuggest = true
            addItemBox:SetText("")
            selectedSuggestID = nil
            selectedSuggestLink = nil
            suppressSuggest = false
            HideSuggestions()
            addItemBox:ClearFocus()
            sidebarMode = "watch"
            selectedWatchItemID = idOrErr
            RefreshUI()
        else
            print("|cfff05c5c[ForeverInvest]|r " .. tostring(idOrErr))
        end
    end)

    -- Allow Alt-clicking items from bags/chat to populate the Recipe popup (if open) or the Add Item box
    local function PopulateFromAltClick(link)
        if not link or not IsAltKeyDown() or not link:find("|Hitem:") then
            return
        end
        if recipePopup and recipePopup:IsShown() and recipePopup.matInput then
            recipePopup.matInput:SetText(link)
            return
        end
        if not f:IsShown() then
            return
        end
        suppressSuggest = true
        selectedSuggestID = ns.ExtractItemID(link)
        selectedSuggestLink = link
        addItemBox:SetText(link)
        suppressSuggest = false
        HideSuggestions()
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
    f:SetScript("OnHide", function()
        HideSuggestions()
        if f.optionsMenu then f.optionsMenu:Hide() end
        if f.syncMenu then f.syncMenu:Hide() end
        if f.sortMenu then f.sortMenu:Hide() end
        if f.tfMenu then f.tfMenu:Hide() end
        if recipePopup then recipePopup:Hide() end
    end)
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
    p:SetSize(440, 326)
    p:SetPoint("CENTER")
    p:SetMovable(true)
    p:EnableMouse(true)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", p.StartMoving)
    p:SetScript("OnDragStop", p.StopMovingOrSizing)
    p:SetFrameStrata("DIALOG")
    StyleWindowFrame(p)

    tinsert(UISpecialFrames, "ForeverInvestPurchasePopup")

    local title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -14)
    title:SetText("|cffffd100ForeverInvest|r — Add to Portfolio?")

    local subtitle = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    subtitle:SetText("Select the items you bought as investments:")

    local closeBtn = CreateFrame("Button", nil, p, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -6, -6)
    closeBtn:SetScript("OnClick", function() p:Hide() end)

    local listBg = CreateFrame("Frame", nil, p, "BackdropTemplate")
    listBg:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -54)
    listBg:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -14, 48)
    StyleInsetFrame(listBg)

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
    p:SetSize(366, 214)
    p:SetPoint("CENTER")
    p:SetMovable(true)
    p:EnableMouse(true)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", p.StartMoving)
    p:SetScript("OnDragStop", p.StopMovingOrSizing)
    p:SetFrameStrata("DIALOG")
    StyleWindowFrame(p)

    tinsert(UISpecialFrames, "ForeverInvestSellPopup")

    p.title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    p.title:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -14)

    p.sub = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    p.sub:SetPoint("TOPLEFT", p.title, "BOTTOMLEFT", 0, -4)

    local closeBtn = CreateFrame("Button", nil, p, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -6, -6)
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
-- Watchlist Crafting Recipe / Mats Editor Popup
--------------------------------------------------------------------------------

local recipeTargetItemID = nil
local recipeRowPool = {}

local function BuildRecipePopup()
    if recipePopup then
        return recipePopup
    end

    local p = CreateFrame("Frame", "ForeverInvestRecipePopup", UIParent, "BackdropTemplate")
    p:SetSize(446, 368)
    p:SetPoint("CENTER")
    p:SetMovable(true)
    p:EnableMouse(true)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", p.StartMoving)
    p:SetScript("OnDragStop", p.StopMovingOrSizing)
    p:SetFrameStrata("DIALOG")
    StyleWindowFrame(p)

    tinsert(UISpecialFrames, "ForeverInvestRecipePopup")

    p.title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    p.title:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -14)
    p.title:SetPoint("RIGHT", p, "RIGHT", -36, 0)
    p.title:SetJustifyH("LEFT")
    p.title:SetWordWrap(false)

    local closeBtn = CreateFrame("Button", nil, p, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -4, -4)

    -- Top toolbar: Import Profession + Export Shopping List + Craft Yield
    local exportPopup = nil
    local function ShowExportShoppingListPopup(exportStr, listName, rawNames)
        if not exportPopup then
            local ep = CreateFrame("Frame", "ForeverInvestExportPopup", UIParent, "BackdropTemplate")
            ep:SetSize(430, 168)
            ep:SetPoint("CENTER")
            ep:SetMovable(true)
            ep:EnableMouse(true)
            ep:RegisterForDrag("LeftButton")
            ep:SetScript("OnDragStart", ep.StartMoving)
            ep:SetScript("OnDragStop", ep.StopMovingOrSizing)
            ep:SetFrameStrata("FULLSCREEN_DIALOG")
            StyleWindowFrame(ep)
            tinsert(UISpecialFrames, "ForeverInvestExportPopup")

            ep.title = ep:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
            ep.title:SetPoint("TOPLEFT", ep, "TOPLEFT", 16, -14)
            ep.title:SetText("|cffffd100Export Auctionator Shopping List|r")

            local epClose = CreateFrame("Button", nil, ep, "UIPanelCloseButton")
            epClose:SetPoint("TOPRIGHT", ep, "TOPRIGHT", -4, -4)

            ep.sub = ep:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            ep.sub:SetPoint("TOPLEFT", ep.title, "BOTTOMLEFT", 0, -4)
            ep.sub:SetText("Press Ctrl+C to copy, then paste into Auctionator > Shopping > Import:")

            ep.box = CreateStyledEditBox(ep, 396, 26, "")
            ep.box:SetPoint("TOPLEFT", ep.sub, "BOTTOMLEFT", 0, -10)
            ep.box:SetScript("OnEscapePressed", function() ep:Hide() end)

            ep.scanNowBtn = CreateStyledButton(ep, 126, 24, "Scan Mats (AH)")
            ep.scanNowBtn:SetPoint("BOTTOMLEFT", ep, "BOTTOMLEFT", 16, 14)
            ep.scanNowBtn.label:SetTextColor(0.24, 0.90, 0.56)
            AttachTooltip(ep.scanNowBtn, "Scan Mats Now", "Immediately searches just these crafting mats via Auctionator (requires AH open).")
            ep.scanNowBtn:SetScript("OnClick", function()
                if not ep.rawNames or #ep.rawNames == 0 then return end
                if not ns.IsAuctionHouseOpen() then
                    print("|cfff05c5c[ForeverInvest]|r Open the Auction House first to scan mats.")
                    return
                end
                local ms = Auctionator and Auctionator.API and Auctionator.API.v1
                    and (Auctionator.API.v1.MultiSearchExact or Auctionator.API.v1.MultiSearch)
                if type(ms) == "function" then
                    pcall(ms, "ForeverInvest", ep.rawNames)
                    print(string.format("|cff4fd1c5[ForeverInvest]|r Scanning %d crafting mat(s) via Auctionator...", #ep.rawNames))
                end
            end)

            local epDone = CreateStyledButton(ep, 74, 24, "Close")
            epDone:SetPoint("BOTTOMRIGHT", ep, "BOTTOMRIGHT", -16, 14)
            epDone:SetScript("OnClick", function() ep:Hide() end)

            exportPopup = ep
        end

        exportPopup.rawNames = rawNames
        exportPopup.box:SetText(exportStr or "")
        exportPopup:Show()
        exportPopup.box:SetFocus()
        if exportPopup.box.HighlightText then
            exportPopup.box:HighlightText()
        end
    end

    local importBtn = CreateStyledButton(p, 122, 22, "Import Profession")
    importBtn:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -40)
    importBtn.label:SetTextColor(1.0, 0.82, 0.30)
    AttachTooltip(importBtn, "Import from Profession", "Auto-fills reagents and craft yield from your currently open Profession / TradeSkill window.")
    importBtn:SetScript("OnClick", function()
        if not recipeTargetItemID then return end
        local ok, countOrErr, yieldQty = ns.ImportRecipeFromTradeSkill(recipeTargetItemID)
        if ok then
            print(string.format("|cff4fd1c5[ForeverInvest]|r Imported %d reagent(s) (yield x%d) from Profession window.", countOrErr, yieldQty or 1))
            p.RefreshRows()
        else
            print("|cfff05c5c[ForeverInvest]|r " .. tostring(countOrErr))
        end
    end)

    local exportBtn = CreateStyledButton(p, 134, 22, "Export Shopping List")
    exportBtn:SetPoint("LEFT", importBtn, "RIGHT", 6, 0)
    exportBtn.label:SetTextColor(0.43, 0.80, 1.0)
    AttachTooltip(exportBtn, "Export Auctionator Shopping List", "Generates a ready-to-paste Auctionator Shopping List import string for all crafting mats of this item.")
    exportBtn:SetScript("OnClick", function()
        if not recipeTargetItemID then return end
        local exportStr, listNameOrErr, rawNames = ns.ExportWatchlistShoppingList(recipeTargetItemID)
        if exportStr then
            ShowExportShoppingListPopup(exportStr, listNameOrErr, rawNames)
        else
            print("|cfff05c5c[ForeverInvest]|r " .. tostring(listNameOrErr))
        end
    end)

    local yieldLbl = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    yieldLbl:SetPoint("LEFT", exportBtn, "RIGHT", 10, 0)
    yieldLbl:SetText("Yield:")

    p.yieldBox = CreateStyledEditBox(p, 38, 22, "1")
    p.yieldBox:SetPoint("LEFT", yieldLbl, "RIGHT", 6, 0)
    p.yieldBox:SetScript("OnEnterPressed", function(self)
        if recipeTargetItemID then
            ns.SetWatchlistCraftYield(recipeTargetItemID, tonumber(self:GetText()) or 1)
            p.RefreshRows()
        end
        self:ClearFocus()
    end)
    p.yieldBox:SetScript("OnEditFocusLost", function(self)
        if recipeTargetItemID then
            ns.SetWatchlistCraftYield(recipeTargetItemID, tonumber(self:GetText()) or 1)
            p.RefreshRows()
        end
    end)

    -- Scrollable mats list
    local listFrame = CreateFrame("Frame", nil, p, "BackdropTemplate")
    listFrame:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -70)
    listFrame:SetPoint("TOPRIGHT", p, "TOPRIGHT", -14, -70)
    listFrame:SetHeight(196)
    StyleInsetFrame(listFrame)

    local scroll = CreateFrame("ScrollFrame", nil, listFrame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", listFrame, "TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", listFrame, "BOTTOMRIGHT", -26, 6)

    p.scrollChild = CreateFrame("Frame", nil, scroll)
    p.scrollChild:SetSize(386, 1)
    scroll:SetScrollChild(p.scrollChild)

    p.emptyLbl = listFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    p.emptyLbl:SetPoint("CENTER", listFrame, "CENTER", 0, 0)
    p.emptyLbl:SetText("No mats yet. Click 'Import from Profession' or add mats below.")

    -- Summary line
    p.summaryText = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.summaryText:SetPoint("TOPLEFT", listFrame, "BOTTOMLEFT", 4, -8)
    p.summaryText:SetPoint("TOPRIGHT", listFrame, "BOTTOMRIGHT", -4, -8)
    p.summaryText:SetJustifyH("LEFT")

    -- Bottom manual Add Mat bar
    local addMatLbl = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    addMatLbl:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 16, 46)
    addMatLbl:SetText("Add Mat (Alt-click, name, or ID):")

    p.matInput = CreateStyledEditBox(p, 224, 22, "Alt-click mat, name, or ID")
    p.matInput:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 16, 16)

    p.matQty = CreateStyledEditBox(p, 46, 22, "Qty")
    p.matQty:SetPoint("LEFT", p.matInput, "RIGHT", 8, 0)
    p.matQty:SetText("1")

    local function SubmitAddMat()
        if not recipeTargetItemID then return end
        local raw = p.matInput:GetText()
        local matID, matLink = ns.ResolveItemInput(raw)
        if not matID then
            print("|cfff05c5c[ForeverInvest]|r Material not found. Alt-click a mat, enter its name, or enter its Item ID.")
            return
        end
        local qty = math.max(1, math.floor(tonumber(p.matQty:GetText()) or 1))
        local ok, err = ns.AddWatchlistMat(recipeTargetItemID, matID, qty, matLink)
        if ok then
            p.matInput:SetText("")
            p.matQty:SetText("1")
            p.RefreshRows()
        else
            print("|cfff05c5c[ForeverInvest]|r " .. tostring(err))
        end
    end

    p.matInput:SetScript("OnEnterPressed", SubmitAddMat)
    p.matQty:SetScript("OnEnterPressed", SubmitAddMat)

    local addMatBtn = CreateStyledButton(p, 74, 22, "+ Add Mat")
    addMatBtn:SetPoint("LEFT", p.matQty, "RIGHT", 8, 0)
    addMatBtn.label:SetTextColor(0.24, 0.90, 0.56)
    addMatBtn:SetScript("OnClick", SubmitAddMat)

    local doneBtn = CreateStyledButton(p, 54, 22, "Done")
    doneBtn:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -14, 16)
    doneBtn:SetScript("OnClick", function() p:Hide() end)

    function p.RefreshRows()
        if not recipeTargetItemID then return end
        local profile = ns.GetProfile()
        local w = profile.watchlist[recipeTargetItemID]
        if not w then
            p:Hide()
            return
        end

        p.title:SetText("|cffffd100Crafting Mats|r — " .. (w.name or ("Item #" .. w.itemID)))
        p.yieldBox:SetText(tostring(w.craftYield or 1))

        for _, row in ipairs(recipeRowPool) do
            row:Hide()
        end

        local craftUnit, totalMatCost, missingMats, breakdown = ns.GetWatchlistCraftCost(w)
        if #breakdown == 0 then
            p.emptyLbl:Show()
        else
            p.emptyLbl:Hide()
        end

        local rowH = 30
        for idx, b in ipairs(breakdown) do
            local row = recipeRowPool[idx]
            if not row then
                row = CreateFrame("Frame", nil, p.scrollChild, "BackdropTemplate")
                row:SetHeight(rowH - 4)
                StyleBackdrop(row, 0.10, 0.12, 0.17, 1, 0.20, 0.24, 0.32)

                row.icon = row:CreateTexture(nil, "ARTWORK")
                row.icon:SetSize(20, 20)
                row.icon:SetPoint("LEFT", row, "LEFT", 5, 0)

                row.delBtn = CreateStyledButton(row, 22, 18, "X")
                row.delBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
                row.delBtn.label:SetTextColor(1.0, 0.45, 0.45)

                row.costText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.costText:SetPoint("RIGHT", row.delBtn, "LEFT", -8, 0)
                row.costText:SetJustifyH("RIGHT")

                row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                row.nameText:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
                row.nameText:SetPoint("RIGHT", row.costText, "LEFT", -8, 0)
                row.nameText:SetJustifyH("LEFT")
                row.nameText:SetWordWrap(false)

                recipeRowPool[idx] = row
            end

            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", p.scrollChild, "TOPLEFT", 0, -((idx - 1) * rowH))
            row:SetPoint("TOPRIGHT", p.scrollChild, "TOPRIGHT", -2, -((idx - 1) * rowH))

            row.icon:SetTexture(b.icon or 134400)
            row.nameText:SetText(string.format("%s |cff8b95a5x%d|r", b.link or b.name, b.qty))
            if b.lineCost then
                row.costText:SetText(string.format("%s |cff8b95a5(%s ea)|r", ns.FormatMoneyShort(b.lineCost), ns.FormatMoneyShort(b.unitPrice)))
            else
                row.costText:SetText("|cffffa54dNo scan|r")
            end

            local matID = b.itemID
            row.delBtn:SetScript("OnClick", function()
                ns.RemoveWatchlistMat(recipeTargetItemID, matID)
                p.RefreshRows()
            end)
            row:Show()
        end

        p.scrollChild:SetHeight(math.max(1, #breakdown * rowH))

        local cur = ns.GetWatchlistPrice(w)
        if craftUnit and craftUnit > 0 then
            local marginPart = ""
            if cur and cur > 0 then
                local ahCut = ns.IsAHCutEnabled() and math.floor(cur * 0.05 + 0.5) or 0
                local margin = cur - craftUnit - ahCut
                local mPct = (margin / craftUnit) * 100
                local mc = margin >= 0 and "|cff3ddc84" or "|cfff05c5c"
                marginPart = string.format("   |   Margin: %s%s (%+.1f%%)|r", mc, ns.FormatMoney(margin, true), mPct)
            end
            local missPart = (missingMats > 0) and string.format("  |cffffa54d(%d missing)|r", missingMats) or ""
            p.summaryText:SetText(string.format(
                "Craft Cost/Unit: |cffffb84d%s|r%s%s",
                ns.FormatMoney(craftUnit),
                marginPart,
                missPart
            ))
        else
            p.summaryText:SetText("|cff8b95a5Add mats and run /fi scan w to calculate crafting cost.|r")
        end
    end

    p:Hide()
    recipePopup = p
    return p
end

ShowRecipeEditorPopup = function(watchItemID)
    local profile = ns.GetProfile()
    if not (watchItemID and profile.watchlist[watchItemID]) then return end
    local p = BuildRecipePopup()
    recipeTargetItemID = watchItemID
    p.matInput:SetText("")
    p.matQty:SetText("1")
    p.RefreshRows()
    p:Show()
end

--------------------------------------------------------------------------------
-- Item Tooltip Integration (Bag / AH Hover: Held Qty, Avg Buy, 5% Break-Even)
--------------------------------------------------------------------------------

local function AddInvestmentTooltipLines(tooltip, itemID)
    if not tooltip or not itemID then return end
    if ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.showTooltips == false then
        return
    end
    local summary = ns.GetTooltipSummary(itemID)
    if not summary then
        return
    end

    local roiColor = summary.roiPct >= 0 and "|cff3ddc84" or "|cfff05c5c"
    tooltip:AddLine(" ")
    tooltip:AddDoubleLine(
        string.format("|cffffd100ForeverInvest|r |cffaaaaaa(x%d)|r", summary.totalQty),
        string.format("%s%+.1f%%|r", roiColor, summary.roiPct)
    )
    tooltip:AddDoubleLine(
        "  Avg Buy: " .. ns.FormatMoney(summary.avgBuyUnit),
        "Break-Even (5%): " .. ns.FormatMoney(summary.breakEven5Pct),
        0.82, 0.85, 0.90, 1.0, 0.82, 0.35
    )
end

local function InitItemTooltips()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
        and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            if data and data.id then
                AddInvestmentTooltipLines(tooltip, data.id)
            end
        end)
    elseif GameTooltip and GameTooltip.HookScript then
        GameTooltip:HookScript("OnTooltipSetItem", function(self)
            if self.GetItem then
                local _, link = self:GetItem()
                local itemID = ns.ExtractItemID(link)
                if itemID then
                    AddInvestmentTooltipLines(self, itemID)
                end
            end
        end)
    end
end

--------------------------------------------------------------------------------
-- Draggable Minimap Button (Round & Square Minimap Aware: Leatrix, ElvUI, etc.)
--------------------------------------------------------------------------------

local function IsSquareMinimap()
    if type(GetMinimapShape) == "function" then
        local shape = GetMinimapShape()
        if shape and shape ~= "ROUND" then
            return true
        end
    end
    return false
end

local function CreateMinimapButton()
    if not Minimap then
        return
    end

    local btn = CreateFrame("Button", "ForeverInvestMinimapButton", Minimap)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    btn:RegisterForDrag("LeftButton")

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
        local cosA, sinA = math.cos(angle), math.sin(angle)
        local halfW = (Minimap:GetWidth() or 140) / 2 + 8
        local halfH = (Minimap:GetHeight() or 140) / 2 + 8
        local x, y
        if IsSquareMinimap() then
            -- Project unit vector onto the square perimeter cleanly (matches Leatrix Plus / ElvUI / LibDBIcon)
            local scale = math.max(math.abs(cosA), math.abs(sinA))
            if scale < 0.001 then scale = 1 end
            x = (cosA / scale) * halfW
            y = (sinA / scale) * halfH
        else
            x = cosA * halfW
            y = sinA * halfH
        end
        btn:ClearAllPoints()
        btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
    end

    UpdatePosition()

    btn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            if not GetCursorPosition or not Minimap.GetCenter then return end
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale() or 1
            local mx, my = Minimap:GetCenter()
            if mx and my then
                local deg = math.deg(math.atan2((cy / scale) - my, (cx / scale) - mx))
                ForeverInvestDB.settings.minimapAngle = deg
                UpdatePosition()
            end
        end)
    end)

    btn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)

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
        GameTooltip:AddLine("ForeverInvest", 1.0, 0.82, 0.0)
        GameTooltip:AddLine("Left-click to toggle window", 0.88, 0.88, 0.88)
        GameTooltip:AddLine("Drag to move around minimap", 0.65, 0.68, 0.74)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    if ForeverInvestDB.settings.showMinimapButton == false then
        btn:Hide()
    end
end

--------------------------------------------------------------------------------
-- TradeSkill / Professions Window "+ Watch (FI)" Button
-- Supports both Modern ProfessionsFrame (WoW Forever 1.60.1) and legacy TradeSkillFrame.
--------------------------------------------------------------------------------

local tsWatchBtn = nil
local tsHookedUpdate = false

local function GetSelectedTradeSkillOutput()
    -- 1. Modern ProfessionsFrame (WoW Forever 1.60.1 / Retail)
    if ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm then
        local form = ProfessionsFrame.CraftingPage.SchematicForm
        local recipeInfo = (form.GetRecipeInfo and form:GetRecipeInfo()) or form.currentRecipeInfo
        local recipeID = recipeInfo and recipeInfo.recipeID
        if recipeID and C_TradeSkillUI then
            local link = C_TradeSkillUI.GetRecipeItemLink and C_TradeSkillUI.GetRecipeItemLink(recipeID) or nil
            local itemID = link and ns.ExtractItemID(link) or nil
            if not itemID and C_TradeSkillUI.GetRecipeSchematic then
                local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
                itemID = schematic and schematic.outputItemID or nil
            end
            if itemID then
                return itemID, link
            end
        end
    end

    -- 2. Legacy Classic TradeSkillFrame fallback
    if type(GetTradeSkillSelectionIndex) == "function" and type(GetTradeSkillItemLink) == "function" then
        local idx = GetTradeSkillSelectionIndex()
        if idx and idx > 0 then
            local link = GetTradeSkillItemLink(idx)
            local itemID = link and ns.ExtractItemID(link) or nil
            return itemID, link
        end
    end

    return nil, nil
end

local function UpdateTradeSkillWatchButton()
    if not tsWatchBtn then return end
    local itemID = GetSelectedTradeSkillOutput()
    if not itemID then
        tsWatchBtn:Hide()
        return
    end

    local profile = ForeverInvestDB and ForeverInvestDB.profiles and ns.GetProfile()
    local existing = profile and profile.watchlist and profile.watchlist[itemID]
    if existing and existing.trackMats then
        tsWatchBtn:SetText("Watched (FI)")
        tsWatchBtn.label:SetTextColor(0.24, 0.90, 0.56)
    else
        tsWatchBtn:SetText("+ Watch (FI)")
        tsWatchBtn.label:SetTextColor(1.0, 0.82, 0.30)
    end
    tsWatchBtn:Show()
end

local function OnTradeSkillWatchClick()
    local itemID, link = GetSelectedTradeSkillOutput()
    if not itemID then return end

    local profile = ns.GetProfile()
    local existing = profile.watchlist[itemID]
    if existing and existing.trackMats then
        local f = BuildMainFrame()
        sidebarMode = "watch"
        selectedWatchItemID = itemID
        f:Show()
        RefreshUI()
        return
    end

    local ok = ns.AddWatchlistItem(itemID, link)
    if ok then
        local impOk, impCount = ns.ImportRecipeFromTradeSkill(itemID)
        if not impOk then
            ns.SetWatchlistTrackMats(itemID, true)
        end
        local name = (profile.watchlist[itemID] and profile.watchlist[itemID].name) or ("Item #" .. itemID)
        print(string.format(
            "|cff4fd1c5[ForeverInvest]|r Watching %s%s.",
            link or name,
            impOk and string.format(" (+ %d crafting mat(s))", impCount or 0) or " (Track Mats enabled)"
        ))
        UpdateTradeSkillWatchButton()
    end
end

local function EnsureTradeSkillWatchButton()
    -- 1. Modern ProfessionsFrame (WoW Forever 1.60.1)
    if ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm then
        local form = ProfessionsFrame.CraftingPage.SchematicForm
        if not tsWatchBtn then
            tsWatchBtn = CreateStyledButton(form, 102, 22, "+ Watch (FI)")
            tsWatchBtn:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 18, 10)
            tsWatchBtn:SetFrameLevel(((form.GetFrameLevel and form:GetFrameLevel()) or 1) + 10)
            AttachTooltip(
                tsWatchBtn,
                "Watch Recipe in ForeverInvest",
                "Adds this crafted item to your ForeverInvest Watchlist with Track Mats enabled (auto-importing its reagents), or opens it in ForeverInvest if already watched."
            )
            tsWatchBtn:SetScript("OnClick", OnTradeSkillWatchClick)
        end

        if not tsHookedUpdate then
            tsHookedUpdate = true
            if type(form.Init) == "function" then
                hooksecurefunc(form, "Init", function()
                    C_Timer.After(0, UpdateTradeSkillWatchButton)
                end)
            end
            if ProfessionsFrame.HookScript then
                ProfessionsFrame:HookScript("OnShow", function()
                    C_Timer.After(0.05, UpdateTradeSkillWatchButton)
                end)
            end
        end

        UpdateTradeSkillWatchButton()
        return
    end

    -- 2. Legacy Classic TradeSkillFrame fallback
    if not TradeSkillFrame then
        return
    end
    if not tsWatchBtn then
        tsWatchBtn = CreateStyledButton(TradeSkillFrame, 92, 20, "+ Watch (FI)")
        tsWatchBtn:SetPoint("TOPRIGHT", TradeSkillFrame, "TOPRIGHT", -38, -14)
        tsWatchBtn:SetFrameLevel(((TradeSkillFrame.GetFrameLevel and TradeSkillFrame:GetFrameLevel()) or 1) + 5)
        AttachTooltip(
            tsWatchBtn,
            "Watch Recipe in ForeverInvest",
            "Adds this crafted item to your ForeverInvest Watchlist with Track Mats enabled (auto-importing its reagents), or opens it in ForeverInvest if already watched."
        )
        tsWatchBtn:SetScript("OnClick", OnTradeSkillWatchClick)
    end

    if not tsHookedUpdate and type(TradeSkillFrame_Update) == "function" then
        tsHookedUpdate = true
        hooksecurefunc("TradeSkillFrame_Update", UpdateTradeSkillWatchButton)
    end

    UpdateTradeSkillWatchButton()
end

local function InitTradeSkillWatchButton()
    local tsFrame = CreateFrame("Frame")
    pcall(tsFrame.RegisterEvent, tsFrame, "TRADE_SKILL_SHOW")
    pcall(tsFrame.RegisterEvent, tsFrame, "TRADE_SKILL_UPDATE")
    tsFrame:RegisterEvent("ADDON_LOADED")
    tsFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_UPDATE" then
            C_Timer.After(0.05, EnsureTradeSkillWatchButton)
        elseif event == "ADDON_LOADED" and (arg1 == "Blizzard_Professions" or arg1 == "Blizzard_TradeSkillUI") then
            C_Timer.After(0.05, EnsureTradeSkillWatchButton)
        end
    end)
    if ProfessionsFrame or TradeSkillFrame then
        EnsureTradeSkillWatchButton()
    end
end

--------------------------------------------------------------------------------
-- Slash Commands & UI Init
--------------------------------------------------------------------------------

function ns.InitUI()
    ns.RegisterDataCallback(RefreshUI)
    CreateMinimapButton()
    InitItemTooltips()
    InitTradeSkillWatchButton()

    SLASH_FOREVERINVEST1 = "/fi"
    SLASH_FOREVERINVEST2 = "/invest"
    SlashCmdList["FOREVERINVEST"] = function(msg)
        local cmd = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
        if cmd == "scan" or cmd == "scan all" then
            RunScanAndReport("all")
            return
        elseif cmd == "scan a" or cmd == "scan active" then
            RunScanAndReport("active")
            return
        elseif cmd == "scan w" or cmd == "scan watch" or cmd == "scan watchlist" then
            RunScanAndReport("watchlist")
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
