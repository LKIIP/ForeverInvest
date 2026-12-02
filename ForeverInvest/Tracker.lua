local _, ns = ...

--------------------------------------------------------------------------------
-- Automatic Auction House Purchase Capture
-- Supports both Classic AH API (PlaceAuctionBid) and Modern C_AuctionHouse API.
--------------------------------------------------------------------------------

local pendingCommodity = nil
local pendingItemPurchase = nil
local sessionPurchases = {} -- [itemID] = { itemID, itemLink, quantity, totalSpent, unitPrice }

local function IsAutoTrackEnabled()
    return ForeverInvestDB
        and ForeverInvestDB.settings
        and ForeverInvestDB.settings.autoTrackPurchases ~= false
end

local function BufferPurchase(itemID, qty, unitPrice, itemLink)
    itemID = tonumber(itemID)
    qty = math.max(1, math.floor(tonumber(qty) or 1))
    unitPrice = math.floor((tonumber(unitPrice) or 0) + 0.5)
    if not itemID or unitPrice <= 0 then
        return
    end

    local entry = sessionPurchases[itemID]
    if entry then
        entry.quantity = entry.quantity + qty
        entry.totalSpent = entry.totalSpent + (unitPrice * qty)
        entry.unitPrice = math.floor((entry.totalSpent / entry.quantity) + 0.5)
        if itemLink then
            entry.itemLink = itemLink
        end
    else
        sessionPurchases[itemID] = {
            itemID = itemID,
            itemLink = itemLink,
            quantity = qty,
            totalSpent = unitPrice * qty,
            unitPrice = unitPrice,
        }
    end
end

local function FlushSessionPurchases()
    local list = {}
    for _, entry in pairs(sessionPurchases) do
        local name, link, _, icon = ns.GetItemInfoSafe(entry.itemID)
        entry.name = name
        entry.itemLink = entry.itemLink or link
        entry.icon = icon
        table.insert(list, entry)
    end
    sessionPurchases = {}

    if #list == 0 or not IsAutoTrackEnabled() then
        return
    end

    table.sort(list, function(a, b)
        return (a.name or "") < (b.name or "")
    end)

    if ns.ShowPurchaseReviewPopup then
        ns.ShowPurchaseReviewPopup(list)
    end
end

local function PrintTrackedListingFee(itemID, feeCopper)
    local name, link = ns.GetItemInfoSafe(itemID)
    local display = link or name or ("Item #" .. tostring(itemID))
    print(string.format(
        "|cff4fd1c5[ForeverInvest]|r Added %s listing fee to %s",
        ns.FormatMoney(feeCopper),
        display
    ))
end

local function HookClassicAH()
    if type(PlaceAuctionBid) == "function" and type(GetAuctionItemInfo) == "function" then
        hooksecurefunc("PlaceAuctionBid", function(listType, index, bidAmount)
            if not IsAutoTrackEnabled() then
                return
            end
            if listType ~= "list" then
                return
            end

            local _, _, count, _, _, _, _, _, _, buyoutPrice, _, _, _, _, _, _, itemID = GetAuctionItemInfo(listType, index)
            local itemLink = GetAuctionItemLink and GetAuctionItemLink(listType, index) or nil

            if not itemID and itemLink then
                itemID = ns.ExtractItemID(itemLink)
            end
            if not itemID then
                return
            end

            -- Buffer immediate buyouts until the user closes the Auction House
            if buyoutPrice and buyoutPrice > 0 and bidAmount and bidAmount >= buyoutPrice then
                local qty = math.max(1, tonumber(count) or 1)
                local unitPrice = math.floor(bidAmount / qty + 0.5)
                BufferPurchase(itemID, qty, unitPrice, itemLink)
            end
        end)
    end

    -- Auto-capture listing deposit fee when posting a tracked item on Classic AH
    if type(PostAuction) == "function" and type(GetAuctionSellItemInfo) == "function" then
        hooksecurefunc("PostAuction", function(minBid, buyoutPrice, runTime, stackSize, numStacks)
            if not IsAutoTrackEnabled() then
                return
            end
            local name, _, count, _, _, _, _, _, _, itemID = GetAuctionSellItemInfo()
            if not itemID and name then
                itemID = ns.ResolveItemInput(name)
            end
            if not itemID then
                return
            end

            local deposit = nil
            if type(CalculateAuctionDeposit) == "function" then
                local ok, dep = pcall(CalculateAuctionDeposit, runTime, minBid, buyoutPrice, stackSize or count or 1, numStacks or 1)
                if ok and dep and dep > 0 then
                    deposit = dep
                end
            end
            if deposit and ns.RecordPendingListing(itemID, (stackSize or count or 1) * (numStacks or 1), deposit) then
                -- Deposit is held as pending until the auction sells (refunded) or returns unsold (lost fee)
            end
        end)
    end
end

local function HookModernAH()
    if not C_AuctionHouse then
        return
    end

    -- 1. Commodities (stackable items like herbs, ores, flasks, etc.)
    if type(C_AuctionHouse.StartCommoditiesPurchase) == "function" then
        hooksecurefunc(C_AuctionHouse, "StartCommoditiesPurchase", function(itemID, quantity)
            pendingCommodity = {
                itemID = itemID,
                quantity = quantity or 1,
                time = GetTime(),
            }
        end)
    end

    if type(C_AuctionHouse.ConfirmCommoditiesPurchase) == "function" then
        hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(itemID, quantity)
            if not IsAutoTrackEnabled() then
                return
            end
            local qty = math.max(1, tonumber(quantity) or (pendingCommodity and pendingCommodity.quantity) or 1)
            local unitPrice = nil

            -- Try to read exact confirmed unit price from pending commodity result if available
            if pendingCommodity and pendingCommodity.itemID == itemID and pendingCommodity.unitPrice then
                unitPrice = pendingCommodity.unitPrice
            else
                -- Fallback to Auctionator's current scan price at purchase time
                unitPrice = ns.GetAuctionatorPrice(itemID)
            end

            if itemID and unitPrice and unitPrice > 0 then
                BufferPurchase(itemID, qty, unitPrice, nil)
            end
            pendingCommodity = nil
        end)
    end

    -- 2. Non-commodity items (gear, pets, single auctions)
    if type(C_AuctionHouse.PlaceBid) == "function" then
        hooksecurefunc(C_AuctionHouse, "PlaceBid", function(auctionID, bidAmount)
            if not IsAutoTrackEnabled() then
                return
            end
            if not auctionID or not bidAmount or bidAmount <= 0 then
                return
            end

            local itemID, itemLink
            if C_AuctionHouse.GetItemSearchResultInfo then
                -- Attempt to match from currently selected/last inspected item if cached
                if pendingItemPurchase and pendingItemPurchase.auctionID == auctionID then
                    itemID = pendingItemPurchase.itemID
                    itemLink = pendingItemPurchase.itemLink
                end
            end

            if itemID then
                BufferPurchase(itemID, 1, bidAmount, itemLink)
            end
        end)
    end

    -- 3. Auto-capture listing deposit fee when posting tracked items on Modern AH
    if type(C_AuctionHouse.PostCommodity) == "function" then
        hooksecurefunc(C_AuctionHouse, "PostCommodity", function(itemLocation, duration, quantity)
            if not IsAutoTrackEnabled() or not itemLocation then
                return
            end
            local itemID = C_Item and C_Item.GetItemID and C_Item.GetItemID(itemLocation)
            if not itemID then
                return
            end
            if type(C_AuctionHouse.CalculateCommodityDeposit) == "function" then
                local ok, deposit = pcall(C_AuctionHouse.CalculateCommodityDeposit, itemID, duration, quantity or 1)
                if ok and deposit and deposit > 0 then
                    ns.RecordPendingListing(itemID, quantity or 1, deposit)
                end
            end
        end)
    end

    if type(C_AuctionHouse.PostItem) == "function" then
        hooksecurefunc(C_AuctionHouse, "PostItem", function(itemLocation, duration, quantity)
            if not IsAutoTrackEnabled() or not itemLocation then
                return
            end
            local itemID = C_Item and C_Item.GetItemID and C_Item.GetItemID(itemLocation)
            if not itemID then
                return
            end
            if type(C_AuctionHouse.CalculateItemDeposit) == "function" then
                local ok, deposit = pcall(C_AuctionHouse.CalculateItemDeposit, itemLocation, duration, quantity or 1)
                if ok and deposit and deposit > 0 then
                    ns.RecordPendingListing(itemID, quantity or 1, deposit)
                end
            end
        end)
    end

    -- Listen to commodity price quote event to capture exact total copper before confirmation
    local eventFrame = CreateFrame("Frame")
    pcall(function()
        eventFrame:RegisterEvent("COMMODITY_PRICE_UPDATED")
    end)
    eventFrame:SetScript("OnEvent", function(_, event, updatedUnitPrice, updatedTotalPrice)
        if event == "COMMODITY_PRICE_UPDATED" and pendingCommodity then
            if updatedUnitPrice and updatedUnitPrice > 0 then
                pendingCommodity.unitPrice = updatedUnitPrice
            elseif updatedTotalPrice and pendingCommodity.quantity and pendingCommodity.quantity > 0 then
                pendingCommodity.unitPrice = math.floor(updatedTotalPrice / pendingCommodity.quantity + 0.5)
            end
        end
    end)
end

--------------------------------------------------------------------------------
-- Mailbox Hooks: Auto-Record AH Sales & Lost Fees on Returned Unsold Auctions
--------------------------------------------------------------------------------

local processedMailKeys = {}

local function IsAuctionReturnSubject(subject)
    if type(subject) ~= "string" or subject == "" then
        return false
    end
    local patterns = {}
    if type(AUCTION_EXPIRED_MAIL_SUBJECT) == "string" then
        local pat = AUCTION_EXPIRED_MAIL_SUBJECT:gsub("%%s", ".*")
        table.insert(patterns, pat)
    end
    if type(AUCTION_REMOVED_MAIL_SUBJECT) == "string" then
        local pat = AUCTION_REMOVED_MAIL_SUBJECT:gsub("%%s", ".*")
        table.insert(patterns, pat)
    end
    for _, pat in ipairs(patterns) do
        if subject:match(pat) then
            return true
        end
    end
    local lower = subject:lower()
    return lower:find("auction expired", 1, true) ~= nil
        or lower:find("auction cancel", 1, true) ~= nil
end

local function EstimateFallbackDeposit(itemID, qty)
    local sellPrice = 0
    if C_Item and C_Item.GetItemInfo then
        sellPrice = select(11, C_Item.GetItemInfo(itemID)) or 0
    elseif GetItemInfo then
        sellPrice = select(11, GetItemInfo(itemID)) or 0
    end
    if sellPrice <= 0 then
        return 0
    end
    -- Standard 24h deposit fallback (30% of vendor sell price, min 1s)
    return math.max(100, math.floor(sellPrice * 0.30 * math.max(1, qty) + 0.5))
end

local function InspectMailboxTake(mailIndex, attachIndex)
    if not IsAutoTrackEnabled() or not mailIndex or not GetInboxHeaderInfo then
        return
    end

    local _, _, sender, subject, money, _, _, hasItem = GetInboxHeaderInfo(mailIndex)
    if not subject then
        return
    end

    -- 1. Successful AH Sale mail
    if type(GetInboxInvoiceInfo) == "function" then
        local invoiceType, itemName, _, bid, buyout, deposit, consignment, _, _, _, count = GetInboxInvoiceInfo(mailIndex)
        if invoiceType == "seller" and itemName then
            local itemID = ns.FindTrackedItemByName(itemName)
            if itemID then
                local sig = string.format("SALE:%d:%s:%d:%d", mailIndex, itemName, money or 0, count or 1)
                if processedMailKeys[sig] then
                    return
                end
                processedMailKeys[sig] = true

                local qty = math.max(1, tonumber(count) or 1)
                local gross = (buyout and buyout > 0 and buyout)
                    or (bid and bid > 0 and bid)
                    or math.max(0, (money or 0) + (consignment or 0) - (deposit or 0))
                local unitPrice = math.floor((gross / qty) + 0.5)

                local ok, info = ns.RecordSaleByItemID(itemID, qty, unitPrice, {
                    source = "ah",
                    explicitAHCut = consignment or 0,
                    refundedDeposit = deposit or 0,
                })
                if ok and info then
                    local name, link = ns.GetItemInfoSafe(itemID)
                    local pColor = info.saleProfit >= 0 and "|cff3ddc84" or "|cfff05c5c"
                    print(string.format(
                        "|cff4fd1c5[ForeverInvest]|r Sold %dx %s @ %s ea — Realized: %s%s|r%s",
                        info.qty,
                        link or name or ("Item #" .. itemID),
                        ns.FormatMoney(unitPrice),
                        pColor,
                        ns.FormatMoney(info.saleProfit, true),
                        info.archived and " |cff8b95a5(Moved to Sold)|r" or ""
                    ))
                end
                return
            end
        end
    end

    -- 2. Expired or Canceled AH return mail -> lock lost deposit into listingFee
    if hasItem and hasItem > 0 and IsAuctionReturnSubject(subject) and GetInboxItemLink then
        local startIdx = attachIndex or 1
        local endIdx = attachIndex or (ATTACHMENTS_MAX_RECEIVE or 12)
        for i = startIdx, endIdx do
            local link = GetInboxItemLink(mailIndex, i)
            if link then
                local itemID = ns.ExtractItemID(link)
                if itemID and ns.HasTrackedItem(itemID) then
                    local _, _, _, count = GetInboxItem(mailIndex, i)
                    local qty = math.max(1, tonumber(count) or 1)
                    local sig = string.format("RET:%d:%d:%d:%d:%s", mailIndex, i, itemID, qty, sender or "")
                    if not processedMailKeys[sig] then
                        processedMailKeys[sig] = true
                        local fallback = EstimateFallbackDeposit(itemID, qty)
                        local recorded, lostFee = ns.RecordReturnedListing(itemID, qty, fallback)
                        if recorded and lostFee > 0 then
                            print(string.format(
                                "|cff4fd1c5[ForeverInvest]|r Returned unsold %dx %s — added %s lost listing fee.",
                                qty,
                                link,
                                ns.FormatMoney(lostFee)
                            ))
                        end
                    end
                end
            end
        end
    end
end

local function HookMailbox()
    if type(TakeInboxMoney) == "function" then
        hooksecurefunc("TakeInboxMoney", function(mailIndex)
            InspectMailboxTake(mailIndex, nil)
        end)
    end
    if type(TakeInboxItem) == "function" then
        hooksecurefunc("TakeInboxItem", function(mailIndex, attachIndex)
            InspectMailboxTake(mailIndex, attachIndex)
        end)
    end
    if type(AutoLootMailItem) == "function" then
        hooksecurefunc("AutoLootMailItem", function(mailIndex)
            InspectMailboxTake(mailIndex, nil)
        end)
    end
end

function ns.InitTracker()
    HookClassicAH()
    HookModernAH()
    HookMailbox()

    local eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    eventFrame:RegisterEvent("MAIL_CLOSED")
    eventFrame:SetScript("OnEvent", function(_, event)
        if event == "AUCTION_HOUSE_CLOSED" then
            FlushSessionPurchases()
        elseif event == "MAIL_CLOSED" then
            processedMailKeys = {}
        end
    end)
end
