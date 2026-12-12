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
-- Mailbox Hooks: Pre-Loot Inbox Cache + Auto-Record AH Sales & Lost Deposits
--------------------------------------------------------------------------------

local processedMailKeys = {}
local inboxCache = {} -- Snapshot captured on MAIL_SHOW / MAIL_INBOX_UPDATE before TakeInboxMoney mutates slot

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

local function ReadMailSlot(mailIndex)
    if not mailIndex or not GetInboxHeaderInfo then
        return nil
    end
    local _, _, sender, subject, money, _, _, hasItem = GetInboxHeaderInfo(mailIndex)
    if not subject then
        return nil
    end

    local entry = {
        sender = sender,
        subject = subject,
        money = money or 0,
        hasItem = hasItem or 0,
        attachments = {},
    }

    if type(GetInboxInvoiceInfo) == "function" then
        local invoiceType, itemName, playerName, bid, buyout, deposit, consignment, _, _, _, count, commerceAuction = GetInboxInvoiceInfo(mailIndex)
        if invoiceType then
            entry.invoice = {
                invoiceType = invoiceType,
                itemName = itemName,
                playerName = playerName,
                bid = tonumber(bid) or 0,
                buyout = tonumber(buyout) or 0,
                deposit = tonumber(deposit) or 0,
                consignment = tonumber(consignment) or 0,
                count = math.max(1, tonumber(count) or 1),
                commerceAuction = commerceAuction and true or false,
            }
        end
    end

    if entry.hasItem > 0 and GetInboxItemLink then
        local maxAttach = ATTACHMENTS_MAX_RECEIVE or 12
        for i = 1, maxAttach do
            local link = GetInboxItemLink(mailIndex, i)
            if link then
                local _, _, _, count = GetInboxItem(mailIndex, i)
                entry.attachments[i] = {
                    link = link,
                    itemID = ns.ExtractItemID(link),
                    count = math.max(1, tonumber(count) or 1),
                }
            end
        end
    end

    return entry
end

local function RefreshInboxCache()
    inboxCache = {}
    if type(GetInboxNumItems) ~= "function" then
        return
    end
    local numItems = GetInboxNumItems() or 0
    for i = 1, numItems do
        local slot = ReadMailSlot(i)
        if slot then
            inboxCache[i] = slot
        end
    end
end

local function ComputeGrossSaleCopper(mailMoney, inv)
    local bid = inv.bid or 0
    local buyout = inv.buyout or 0
    local deposit = inv.deposit or 0
    local consignment = inv.consignment or 0

    -- Prefer explicit buyout / bid when populated by the client
    local gross = 0
    if buyout > 0 then
        gross = buyout
    elseif bid > 0 then
        gross = bid
    end

    -- Fallback: reconstruct from pre-loot attached money (money = gross - consignment + deposit)
    if gross <= 0 and mailMoney and mailMoney > 0 then
        local fromMoney = mailMoney + consignment - deposit
        if fromMoney > 0 then
            gross = fromMoney
        end
    end

    -- Sanity guard against WoW's 5% AH consignment cut:
    -- If money/bid/buyout were cleared before our post-hook ran (or commodity invoice omitted them),
    -- consignment is always 5% of gross -> gross = consignment * 20.
    if consignment > 0 and gross < (consignment * 10) then
        gross = consignment * 20
    end

    return math.max(0, math.floor(gross + 0.5))
end

local function InspectMailboxTake(mailIndex, attachIndex)
    if not IsAutoTrackEnabled() or not mailIndex then
        return
    end

    -- Use pre-loot snapshot when available (hooksecurefunc runs AFTER TakeInboxMoney mutates the slot)
    local cached = inboxCache[mailIndex]
    local mail = cached or ReadMailSlot(mailIndex)
    if not mail or not mail.subject then
        return
    end

    -- 1. Successful AH Sale mail
    if mail.invoice and mail.invoice.invoiceType == "seller" and mail.invoice.itemName then
        -- If we have a pre-loot snapshot and it had 0 copper attached, it's an already-looted receipt -> ignore
        if cached and (cached.money or 0) <= 0 then
            return
        end
        local inv = mail.invoice
        local itemID = ns.FindTrackedItemByName(inv.itemName)
        if itemID then
            local gross = ComputeGrossSaleCopper(mail.money, inv)
            local qty = math.max(1, inv.count or 1)
            local sig = string.format("SALE:%d:%s:%d:%d:%d", mailIndex, inv.itemName, gross, inv.consignment or 0, qty)
            if processedMailKeys[sig] then
                return
            end
            processedMailKeys[sig] = true
            if cached then
                cached.money = 0
            end

            if gross <= 0 then
                return
            end

            local unitPrice = math.floor((gross / qty) + 0.5)
            local ok, info = ns.RecordSaleByItemID(itemID, qty, unitPrice, {
                source = "ah",
                explicitAHCut = inv.consignment or 0,
                refundedDeposit = inv.deposit or 0,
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
                    info.archived and " |cff8b95a5(Closed)|r" or ""
                ))
            end
            return
        end
    end

    -- 2. Expired or Canceled AH return mail -> lock lost deposit into listingFee
    if (mail.hasItem or 0) > 0 and IsAuctionReturnSubject(mail.subject) then
        local startIdx = attachIndex or 1
        local endIdx = attachIndex or (ATTACHMENTS_MAX_RECEIVE or 12)
        for i = startIdx, endIdx do
            local att = mail.attachments and mail.attachments[i]
            if att and att.itemID and ns.HasTrackedItem(att.itemID) then
                local qty = att.count or 1
                local sig = string.format("RET:%d:%d:%d:%d:%s", mailIndex, i, att.itemID, qty, mail.sender or "")
                if not processedMailKeys[sig] then
                    processedMailKeys[sig] = true
                    local fallback = EstimateFallbackDeposit(att.itemID, qty)
                    local recorded, lostFee = ns.RecordReturnedListing(att.itemID, qty, fallback)
                    if recorded and lostFee > 0 then
                        print(string.format(
                            "|cff4fd1c5[ForeverInvest]|r Returned unsold %dx %s — added %s lost listing fee.",
                            qty,
                            att.link or ("Item #" .. att.itemID),
                            ns.FormatMoney(lostFee)
                        ))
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

--------------------------------------------------------------------------------
-- Live AH Listing Listener (Dynamic Undercut / Bait Filter)
-- Listens passively to AH search results for tracked items only (zero extra queries).
--------------------------------------------------------------------------------

local function InspectClassicAHListings()
    if not ns.IsUndercutFilterEnabled or not ns.IsUndercutFilterEnabled() then
        return
    end
    if type(GetNumAuctionItems) ~= "function" or type(GetAuctionItemInfo) ~= "function" then
        return
    end
    local batch = GetNumAuctionItems("list") or 0
    -- Skip giant getAll dumps (>2500 rows in one frame) to guarantee zero stutter
    if batch <= 0 or batch > 2500 then
        return
    end

    local byItem = nil
    for i = 1, batch do
        local _, _, count, _, _, _, _, _, _, buyoutPrice, _, _, _, _, _, _, itemID = GetAuctionItemInfo("list", i)
        if not itemID and type(GetAuctionItemLink) == "function" then
            local link = GetAuctionItemLink("list", i)
            itemID = link and ns.ExtractItemID(link) or nil
        end
        if itemID and buyoutPrice and buyoutPrice > 0 and ns.IsAnyTrackedItem(itemID) then
            local qty = math.max(1, tonumber(count) or 1)
            local unitPrice = math.floor((buyoutPrice / qty) + 0.5)
            byItem = byItem or {}
            byItem[itemID] = byItem[itemID] or {}
            table.insert(byItem[itemID], { unitPrice = unitPrice, qty = qty })
        end
    end

    if byItem then
        for itemID, listings in pairs(byItem) do
            ns.RecordFilteredAHPrice(itemID, listings)
        end
    end
end

local function InspectModernCommodityListings(itemID)
    if not itemID or not ns.IsUndercutFilterEnabled or not ns.IsUndercutFilterEnabled() then
        return
    end
    if not ns.IsAnyTrackedItem(itemID) then
        return
    end
    if not (C_AuctionHouse and type(C_AuctionHouse.GetNumCommoditySearchResults) == "function"
        and type(C_AuctionHouse.GetCommoditySearchResultInfo) == "function") then
        return
    end

    local num = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
    if num <= 0 then return end

    local listings = {}
    local cap = math.min(num, 200)
    for i = 1, cap do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and info.unitPrice > 0 then
            table.insert(listings, { unitPrice = info.unitPrice, qty = info.quantity or 1 })
        end
    end
    if #listings > 0 then
        ns.RecordFilteredAHPrice(itemID, listings)
    end
end

local function InspectModernItemListings(itemKey)
    local itemID = itemKey and itemKey.itemID
    if not itemID or not ns.IsUndercutFilterEnabled or not ns.IsUndercutFilterEnabled() then
        return
    end
    if not ns.IsAnyTrackedItem(itemID) then
        return
    end
    if not (C_AuctionHouse and type(C_AuctionHouse.GetNumItemSearchResults) == "function"
        and type(C_AuctionHouse.GetItemSearchResultInfo) == "function") then
        return
    end

    local num = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
    if num <= 0 then return end

    local listings = {}
    local cap = math.min(num, 200)
    for i = 1, cap do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info and info.buyoutAmount and info.buyoutAmount > 0 then
            local qty = math.max(1, tonumber(info.quantity) or 1)
            table.insert(listings, { unitPrice = math.floor(info.buyoutAmount / qty + 0.5), qty = qty })
        end
    end
    if #listings > 0 then
        ns.RecordFilteredAHPrice(itemID, listings)
    end
end

function ns.InitTracker()
    HookClassicAH()
    HookModernAH()
    HookMailbox()

    local eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    eventFrame:RegisterEvent("MAIL_SHOW")
    eventFrame:RegisterEvent("MAIL_INBOX_UPDATE")
    eventFrame:RegisterEvent("MAIL_CLOSED")
    pcall(eventFrame.RegisterEvent, eventFrame, "AUCTION_ITEM_LIST_UPDATE")
    pcall(eventFrame.RegisterEvent, eventFrame, "COMMODITY_SEARCH_RESULTS_UPDATED")
    pcall(eventFrame.RegisterEvent, eventFrame, "ITEM_SEARCH_RESULTS_UPDATED")
    eventFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "AUCTION_HOUSE_CLOSED" then
            FlushSessionPurchases()
        elseif event == "MAIL_SHOW" or event == "MAIL_INBOX_UPDATE" then
            RefreshInboxCache()
        elseif event == "MAIL_CLOSED" then
            processedMailKeys = {}
            inboxCache = {}
        elseif event == "AUCTION_ITEM_LIST_UPDATE" then
            InspectClassicAHListings()
        elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
            InspectModernCommodityListings(arg1)
        elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
            InspectModernItemListings(arg1)
        end
    end)
end
