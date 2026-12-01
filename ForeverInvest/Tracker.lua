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
            if deposit and ns.AddListingFee(itemID, deposit) then
                PrintTrackedListingFee(itemID, deposit)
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
                if ok and deposit and deposit > 0 and ns.AddListingFee(itemID, deposit) then
                    PrintTrackedListingFee(itemID, deposit)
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
                if ok and deposit and deposit > 0 and ns.AddListingFee(itemID, deposit) then
                    PrintTrackedListingFee(itemID, deposit)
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

function ns.InitTracker()
    HookClassicAH()
    HookModernAH()

    local closeFrame = CreateFrame("Frame")
    closeFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    closeFrame:SetScript("OnEvent", function(_, event)
        if event == "AUCTION_HOUSE_CLOSED" then
            FlushSessionPurchases()
        end
    end)
end
