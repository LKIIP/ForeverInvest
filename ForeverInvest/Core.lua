local addonName, ns = ...

local ADDON_CALLER_ID = "ForeverInvest"

ns.VERSION = "1.0.0"
ns.callbacks = {}

--------------------------------------------------------------------------------
-- Formatting & Parsing Helpers
--------------------------------------------------------------------------------

function ns.FormatMoney(copper, showSign)
    if not copper then
        return "|cff888888N/A|r"
    end
    local negative = copper < 0
    local absCopper = math.floor(math.abs(copper) + 0.5)
    local gold = math.floor(absCopper / 10000)
    local silver = math.floor((absCopper % 10000) / 100)
    local cop = absCopper % 100

    local sign = ""
    if negative then
        sign = "-"
    elseif showSign and copper > 0 then
        sign = "+"
    end

    if gold > 0 then
        return string.format("%s%d|cffffd700g|r %02d|cffc7c7cfs|r", sign, gold, silver)
    elseif silver > 0 then
        return string.format("%s%d|cffc7c7cfs|r %02d|cffeda55fc|r", sign, silver, cop)
    else
        return string.format("%s%d|cffeda55fc|r", sign, cop)
    end
end

function ns.FormatMoneyShort(copper)
    if not copper then
        return "0g"
    end
    local negative = copper < 0
    local absCopper = math.abs(copper)
    local sign = negative and "-" or ""

    if absCopper >= 10000000 then -- >= 1000g
        return string.format("%s%.1fk g", sign, absCopper / 10000000)
    elseif absCopper >= 10000 then -- >= 1g
        return string.format("%s%.1fg", sign, absCopper / 10000)
    elseif absCopper >= 100 then
        return string.format("%s%ds", sign, math.floor(absCopper / 100))
    else
        return string.format("%s%dc", sign, math.floor(absCopper))
    end
end

--- Parses user input like "12g 50s 25c", "12.5g", "12.5", or "125000c" into copper.
function ns.ParseMoneyInput(text)
    if not text then
        return nil
    end
    text = text:lower():gsub(",", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then
        return nil
    end

    -- Pure number: treat as gold (e.g. "12.5" -> 12g 50s)
    local pureNum = tonumber(text)
    if pureNum then
        if pureNum < 0 then
            return nil
        end
        return math.floor(pureNum * 10000 + 0.5)
    end

    local totalCopper = 0
    local matched = false

    local g = text:match("(%d+%.?%d*)%s*g")
    if g then
        totalCopper = totalCopper + math.floor(tonumber(g) * 10000 + 0.5)
        matched = true
    end

    local s = text:match("(%d+%.?%d*)%s*s")
    if s then
        totalCopper = totalCopper + math.floor(tonumber(s) * 100 + 0.5)
        matched = true
    end

    local c = text:match("(%d+)%s*c")
    if c then
        totalCopper = totalCopper + tonumber(c)
        matched = true
    end

    if matched and totalCopper >= 0 then
        return totalCopper
    end
    return nil
end

function ns.FormatMoneyInput(copper)
    if not copper or copper <= 0 then
        return "0g"
    end
    local absCopper = math.floor(copper + 0.5)
    local gold = math.floor(absCopper / 10000)
    local silver = math.floor((absCopper % 10000) / 100)
    local cop = absCopper % 100

    local parts = {}
    if gold > 0 then
        table.insert(parts, gold .. "g")
    end
    if silver > 0 then
        table.insert(parts, silver .. "s")
    end
    if cop > 0 or #parts == 0 then
        table.insert(parts, cop .. "c")
    end
    return table.concat(parts, " ")
end

function ns.ExtractItemID(input)
    if type(input) == "number" then
        return input
    end
    if type(input) ~= "string" then
        return nil
    end
    local fromLink = input:match("item:(%d+)")
    if fromLink then
        return tonumber(fromLink)
    end
    local pure = tonumber(input:match("^%s*(%d+)%s*$"))
    if pure then
        return pure
    end
    return nil
end

function ns.GetItemInfoSafe(itemID)
    if C_Item and C_Item.GetItemInfo then
        local name, link, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(itemID)
        if name then
            return name, link, quality, icon
        end
    elseif GetItemInfo then
        local name, link, quality, _, _, _, _, _, _, icon = GetItemInfo(itemID)
        if name then
            return name, link, quality, icon
        end
    end

    local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID))
        or (GetItemIcon and GetItemIcon(itemID))
        or 134400 -- question mark icon

    if C_Item and C_Item.RequestLoadItemDataByID then
        C_Item.RequestLoadItemDataByID(itemID)
    end

    return "Item #" .. tostring(itemID), nil, 1, icon
end

--------------------------------------------------------------------------------
-- Item Name Search & Resolution (Bags + Tracked + Auctionator DB + Client Cache)
--------------------------------------------------------------------------------

local function GetRawItemInfo(itemOrName)
    if C_Item and C_Item.GetItemInfo then
        return C_Item.GetItemInfo(itemOrName)
    elseif GetItemInfo then
        return GetItemInfo(itemOrName)
    end
    return nil
end

local function CollectKnownItemIDs()
    local seen = {}

    -- 1. Already tracked investments
    if ForeverInvestDB and ForeverInvestDB.profiles then
        local profile = ns.GetProfile()
        for itemID in pairs(profile.investments) do
            seen[itemID] = true
        end
    end

    -- 2. Items currently in player's bags
    local getNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
    local getItemID = (C_Container and C_Container.GetContainerItemID) or GetContainerItemID
    if getNumSlots and getItemID then
        for bag = 0, 4 do
            local slots = getNumSlots(bag) or 0
            for slot = 1, slots do
                local id = getItemID(bag, slot)
                if id then
                    seen[id] = true
                end
            end
        end
    end

    -- 3. Auctionator's saved price database (realm scan keys)
    if type(AUCTIONATOR_PRICE_DATABASE) == "table" then
        local realm = GetRealmName()
        local faction = UnitFactionGroup("player")
        local candidateKeys = {}
        if realm then
            table.insert(candidateKeys, realm)
            if faction then
                table.insert(candidateKeys, realm .. " " .. faction)
                table.insert(candidateKeys, realm .. "-" .. faction)
            end
        end

        local scannedAny = false
        for _, dbKey in ipairs(candidateKeys) do
            local db = AUCTIONATOR_PRICE_DATABASE[dbKey]
            if type(db) == "table" then
                scannedAny = true
                for key in pairs(db) do
                    local id = tonumber(tostring(key):match("^(%d+)"))
                    if id then
                        seen[id] = true
                    end
                end
            end
        end

        -- Fallback: scan all realm tables if key naming differs on WoW Forever
        if not scannedAny then
            for dbKey, db in pairs(AUCTIONATOR_PRICE_DATABASE) do
                if dbKey ~= "__dbversion" and type(db) == "table" then
                    for key in pairs(db) do
                        local id = tonumber(tostring(key):match("^(%d+)"))
                        if id then
                            seen[id] = true
                        end
                    end
                end
            end
        end
    end

    return seen
end

--- Searches known/cached items by partial case-insensitive name.
--- Returns up to `maxResults` entries: { itemID, name, link, icon, price }.
function ns.SearchItemsByName(query, maxResults)
    maxResults = maxResults or 8
    if type(query) ~= "string" then
        return {}
    end
    local q = query:lower():gsub("^%s+", ""):gsub("%s+$", "")
    if #q < 2 then
        return {}
    end

    local results = {}
    local added = {}

    -- Direct client cache hit first (works for exact cached item names)
    local directName, directLink, _, _, _, _, _, _, _, directIcon = GetRawItemInfo(query)
    if directName and directLink then
        local id = ns.ExtractItemID(directLink)
        if id then
            added[id] = true
            table.insert(results, {
                itemID = id,
                name = directName,
                link = directLink,
                icon = directIcon or 134400,
                price = ns.GetAuctionatorPrice(id, directLink),
                exact = true,
            })
        end
    end

    local knownIDs = CollectKnownItemIDs()
    for itemID in pairs(knownIDs) do
        if not added[itemID] then
            local name, link, _, _, _, _, _, _, _, icon = GetRawItemInfo(itemID)
            if name then
                local lowerName = name:lower()
                local pos = lowerName:find(q, 1, true)
                if pos then
                    added[itemID] = true
                    table.insert(results, {
                        itemID = itemID,
                        name = name,
                        link = link,
                        icon = icon or 134400,
                        price = ns.GetAuctionatorPrice(itemID, link),
                        startsWith = (pos == 1),
                        exact = (lowerName == q),
                    })
                end
            end
        end
    end

    table.sort(results, function(a, b)
        if a.exact ~= b.exact then return a.exact end
        if a.startsWith ~= b.startsWith then return a.startsWith end
        return a.name < b.name
    end)

    if #results > maxResults then
        local trimmed = {}
        for i = 1, maxResults do
            trimmed[i] = results[i]
        end
        return trimmed
    end
    return results
end

--- Resolves an item link, numeric Item ID, or item name into (itemID, itemLink).
function ns.ResolveItemInput(input)
    local id = ns.ExtractItemID(input)
    if id then
        local link = type(input) == "string" and input:match("|Hitem:.-|h%[.-%]|h") or nil
        return id, link
    end

    if type(input) ~= "string" then
        return nil, nil
    end

    local trimmed = input:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" then
        return nil, nil
    end

    -- Try direct client cache lookup by name
    local _, link = GetRawItemInfo(trimmed)
    if link then
        return ns.ExtractItemID(link), link
    end

    -- Fallback to best match from name search
    local matches = ns.SearchItemsByName(trimmed, 1)
    if matches[1] then
        return matches[1].itemID, matches[1].link
    end

    return nil, nil
end

--------------------------------------------------------------------------------
-- Auctionator API v1 Bridge
--------------------------------------------------------------------------------

function ns.IsAuctionatorAvailable()
    return Auctionator
        and Auctionator.API
        and Auctionator.API.v1
        and type(Auctionator.API.v1.GetAuctionPriceByItemID) == "function"
end

function ns.GetAuctionatorPrice(itemID, itemLink)
    if not ns.IsAuctionatorAvailable() then
        return nil
    end

    if itemLink and type(Auctionator.API.v1.GetAuctionPriceByItemLink) == "function" then
        local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemLink, ADDON_CALLER_ID, itemLink)
        if ok and price and price > 0 then
            return price
        end
    end

    if itemID then
        local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, ADDON_CALLER_ID, itemID)
        if ok and price and price > 0 then
            return price
        end
    end

    return nil
end

function ns.IsAuctionHouseOpen()
    return (AuctionHouseFrame and AuctionHouseFrame:IsShown())
        or (AuctionFrame and AuctionFrame:IsShown())
        or false
end

--- Triggers a targeted Auctionator scan for ONLY the currently tracked investments.
function ns.ScanTrackedItems()
    if not (Auctionator and Auctionator.API and Auctionator.API.v1) then
        return false, "Auctionator is not loaded."
    end

    local multiSearch = Auctionator.API.v1.MultiSearchExact or Auctionator.API.v1.MultiSearch
    if type(multiSearch) ~= "function" then
        return false, "This version of Auctionator does not expose MultiSearchExact/MultiSearch."
    end

    if not ns.IsAuctionHouseOpen() then
        return false, "Open the Auction House first to scan your tracked investments."
    end

    local profile = ns.GetProfile()
    local searchStrings = {}
    local seen = {}

    for itemID, inv in pairs(profile.investments) do
        local name = inv.name
        if not name or name:match("^Item #") then
            local fetched = ns.GetItemInfoSafe(itemID)
            if fetched and not fetched:match("^Item #") then
                name = fetched
                inv.name = fetched
            end
        end
        if name and not name:match("^Item #") and not seen[name] then
            seen[name] = true
            table.insert(searchStrings, name)
        end
    end

    if #searchStrings == 0 then
        return false, "No tracked investments with resolved item names to scan."
    end

    local ok, err = pcall(multiSearch, ADDON_CALLER_ID, searchStrings)
    if not ok then
        return false, "Auctionator scan failed: " .. tostring(err)
    end

    return true, #searchStrings
end

--------------------------------------------------------------------------------
-- Database & Investment Management
--------------------------------------------------------------------------------

local function GetRealmKey()
    local realm = GetRealmName() or "UnknownRealm"
    local faction = UnitFactionGroup("player") or "Neutral"
    return realm .. "-" .. faction
end

function ns.GetProfile()
    local key = GetRealmKey()
    if not ForeverInvestDB.profiles[key] then
        ForeverInvestDB.profiles[key] = {
            investments = {},       -- [itemID] = { itemID, name, link, icon, quantity, purchasePrice, listingFee, pendingDeposits, realizedProfit, realizedProceeds, sales, ... }
            soldHistory = {},       -- archived completed trades (quantity reached 0)
            portfolioHistory = {},  -- { { t = timestamp, value = totalWealthCopper, cost = totalCostBasisCopper }, ... }
            realizedCash = 0,
            realizedCost = 0,
            realizedProfit = 0,
        }
    end
    local p = ForeverInvestDB.profiles[key]
    p.investments = p.investments or {}
    p.soldHistory = p.soldHistory or {}
    p.portfolioHistory = p.portfolioHistory or {}
    p.realizedCash = p.realizedCash or 0
    p.realizedCost = p.realizedCost or 0
    p.realizedProfit = p.realizedProfit or 0
    return p
end

function ns.NotifyDataChanged()
    for _, cb in ipairs(ns.callbacks) do
        pcall(cb)
    end
end

function ns.RegisterDataCallback(cb)
    table.insert(ns.callbacks, cb)
end

local function AppendHistoryPoint(history, price, now)
    if not price or price <= 0 then
        return
    end
    now = now or time()
    local count = #history
    if count > 0 then
        local last = history[count]
        -- Deduplicate updates within 10 minutes if price hasn't changed, or update same-bucket point
        if (now - last.t) < 600 then
            last.t = now
            last.price = price
            return
        end
    end
    table.insert(history, { t = now, price = price })
    -- Keep history bounded to 365 points per item
    if #history > 365 then
        table.remove(history, 1)
    end
end

function ns.GetCurrentCharacterInfo()
    local name = UnitName("player") or "Unknown"
    local _, classFile = UnitClass("player")
    return name, classFile
end

function ns.FormatCharacterName(name, classFile)
    if not name or name == "" then
        return "|cff888888Unknown|r"
    end
    local color = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if color and color.colorStr then
        return string.format("|c%s%s|r", color.colorStr, name)
    elseif color then
        return string.format("|cff%02x%02x%02x%s|r",
            math.floor((color.r or 1) * 255),
            math.floor((color.g or 1) * 255),
            math.floor((color.b or 1) * 255),
            name
        )
    end
    return "|cff9fb4cc" .. name .. "|r"
end

--- Adds a purchase (auto-tracked or manual) and updates weighted-average purchase price.
function ns.RecordPurchase(itemID, quantity, unitPriceCopper, itemLink, isManual)
    itemID = tonumber(itemID)
    quantity = math.max(1, math.floor(tonumber(quantity) or 1))
    if not itemID then
        return false, "Invalid item ID."
    end

    local profile = ns.GetProfile()
    local name, fetchedLink, _, icon = ns.GetItemInfoSafe(itemID)
    local resolvedLink = itemLink or fetchedLink
    local marketPrice = ns.GetAuctionatorPrice(itemID, resolvedLink)
    local charName, charClass = ns.GetCurrentCharacterInfo()

    local effectivePrice = tonumber(unitPriceCopper)
    if not effectivePrice or effectivePrice <= 0 then
        effectivePrice = marketPrice or 0
    end

    local now = time()
    local existing = profile.investments[itemID]

    if existing then
        local totalQty = existing.quantity + quantity
        if existing.manualOverride and not isManual then
            -- Respect manual price override on quantity additions unless user changes it
            existing.quantity = totalQty
        else
            local oldTotal = existing.purchasePrice * existing.quantity
            local newTotal = effectivePrice * quantity
            existing.purchasePrice = math.floor((oldTotal + newTotal) / totalQty + 0.5)
            existing.quantity = totalQty
            if isManual then
                existing.manualOverride = true
            end
        end
        if not existing.addedBy then
            existing.addedBy = charName
            existing.addedByClass = charClass
        end
        existing.lastUpdatedBy = charName
        existing.lastUpdatedByClass = charClass
        existing.characters = existing.characters or {}
        existing.characters[charName] = {
            qty = ((existing.characters[charName] and existing.characters[charName].qty) or 0) + quantity,
            class = charClass,
        }
        if name and not name:match("^Item #") then
            existing.name = name
        end
        if resolvedLink then
            existing.link = resolvedLink
        end
        if icon then
            existing.icon = icon
        end
        AppendHistoryPoint(existing.history, marketPrice or effectivePrice, now)
    else
        local entry = {
            itemID = itemID,
            name = name,
            link = resolvedLink,
            icon = icon,
            quantity = quantity,
            purchasePrice = math.floor(effectivePrice + 0.5),
            listingFee = 0,
            manualOverride = isManual and true or false,
            purchasedAt = now,
            addedBy = charName,
            addedByClass = charClass,
            lastUpdatedBy = charName,
            lastUpdatedByClass = charClass,
            characters = {
                [charName] = { qty = quantity, class = charClass },
            },
            history = {},
        }
        AppendHistoryPoint(entry.history, marketPrice or effectivePrice, now)
        profile.investments[itemID] = entry
    end

    ns.RecordPortfolioSnapshot(now)
    ns.NotifyDataChanged()
    return true
end

--- Manually overrides the purchase price, quantity, and/or total listing fee of a tracked investment.
function ns.UpdateInvestment(itemID, newPurchasePriceCopper, newQuantity, newListingFeeCopper)
    local profile = ns.GetProfile()
    local inv = profile.investments[itemID]
    if not inv then
        return false
    end

    if newPurchasePriceCopper and newPurchasePriceCopper >= 0 then
        inv.purchasePrice = math.floor(newPurchasePriceCopper + 0.5)
        inv.manualOverride = true
    end
    if newQuantity and newQuantity > 0 then
        inv.quantity = math.floor(newQuantity)
    end
    if newListingFeeCopper and newListingFeeCopper >= 0 then
        inv.listingFee = math.floor(newListingFeeCopper + 0.5)
    end

    ns.RecordPortfolioSnapshot(time())
    ns.NotifyDataChanged()
    return true
end

--- Accumulates a confirmed lost listing fee onto a tracked investment.
function ns.AddListingFee(itemID, feeCopper)
    itemID = tonumber(itemID)
    feeCopper = tonumber(feeCopper)
    if not itemID or not feeCopper or feeCopper <= 0 then
        return false
    end

    local profile = ns.GetProfile()
    local inv = profile.investments[itemID]
    if not inv then
        return false
    end

    local charName, charClass = ns.GetCurrentCharacterInfo()
    inv.listingFee = (inv.listingFee or 0) + math.floor(feeCopper + 0.5)
    inv.lastListedBy = charName
    inv.lastListedByClass = charClass
    ns.RecordPortfolioSnapshot(time())
    ns.NotifyDataChanged()
    return true
end

--- Records a pending AH listing deposit (refunded if sold, converted to lost listingFee if returned unsold).
function ns.RecordPendingListing(itemID, qty, depositCopper)
    itemID = tonumber(itemID)
    qty = math.max(1, math.floor(tonumber(qty) or 1))
    depositCopper = math.floor((tonumber(depositCopper) or 0) + 0.5)
    if not itemID or depositCopper <= 0 then
        return false
    end

    local profile = ns.GetProfile()
    local inv = profile.investments[itemID]
    if not inv then
        return false
    end

    local charName, charClass = ns.GetCurrentCharacterInfo()
    inv.lastListedBy = charName
    inv.lastListedByClass = charClass
    inv.pendingDeposits = inv.pendingDeposits or {}
    table.insert(inv.pendingDeposits, {
        qty = qty,
        deposit = depositCopper,
        t = time(),
    })
    -- Keep pending queue bounded
    if #inv.pendingDeposits > 60 then
        table.remove(inv.pendingDeposits, 1)
    end
    return true
end

--- Consumes matching pending deposit(s) for `qty` items (FIFO) and returns total deposit copper consumed.
local function ConsumePendingDeposit(inv, qty)
    if not inv or not inv.pendingDeposits or #inv.pendingDeposits == 0 then
        return 0
    end
    local remaining = math.max(1, math.floor(qty or 1))
    local consumed = 0
    local i = 1
    while i <= #inv.pendingDeposits and remaining > 0 do
        local p = inv.pendingDeposits[i]
        if p.qty <= remaining then
            consumed = consumed + (p.deposit or 0)
            remaining = remaining - p.qty
            table.remove(inv.pendingDeposits, i)
        else
            local frac = remaining / p.qty
            local partDeposit = math.floor((p.deposit or 0) * frac + 0.5)
            consumed = consumed + partDeposit
            p.deposit = math.max(0, (p.deposit or 0) - partDeposit)
            p.qty = p.qty - remaining
            remaining = 0
        end
    end
    return consumed
end

--- Called when an unsold (expired/canceled) auction is looted from the mailbox.
--- Converts the pending deposit (or fallback estimate) into a permanent lost listingFee.
function ns.RecordReturnedListing(itemID, returnedQty, fallbackDepositCopper)
    itemID = tonumber(itemID)
    returnedQty = math.max(1, math.floor(tonumber(returnedQty) or 1))
    if not itemID then
        return false, 0
    end

    local profile = ns.GetProfile()
    local inv = profile.investments[itemID]
    if not inv then
        return false, 0
    end

    local lostDeposit = ConsumePendingDeposit(inv, returnedQty)
    if lostDeposit <= 0 and fallbackDepositCopper and fallbackDepositCopper > 0 then
        lostDeposit = math.floor(fallbackDepositCopper + 0.5)
    end

    if lostDeposit > 0 then
        inv.listingFee = (inv.listingFee or 0) + lostDeposit
        ns.RecordPortfolioSnapshot(time())
        ns.NotifyDataChanged()
        return true, lostDeposit
    end
    return false, 0
end

--- Matches an item name (e.g. from mailbox invoice) to a currently tracked itemID.
function ns.FindTrackedItemByName(itemName)
    if type(itemName) ~= "string" or itemName == "" then
        return nil
    end
    local target = itemName:lower()
    local profile = ns.GetProfile()
    for itemID, inv in pairs(profile.investments) do
        if inv.name and inv.name:lower() == target then
            return itemID
        end
    end
    return nil
end

--- Records a partial or full sale with proportional cost & listing-fee allocation.
--- opts = { directTrade = bool, explicitAHCut = number|nil, refundedDeposit = number|nil, source = "manual"|"ah" }
function ns.RecordSale(itemID, soldQty, unitSalePriceCopper, opts)
    opts = opts or {}
    itemID = tonumber(itemID)
    soldQty = math.floor(tonumber(soldQty) or 0)
    unitSalePriceCopper = math.floor((tonumber(unitSalePriceCopper) or 0) + 0.5)

    if not itemID or soldQty <= 0 or unitSalePriceCopper < 0 then
        return false, "Invalid sale quantity or price."
    end

    local profile = ns.GetProfile()
    local inv = profile.investments[itemID]
    if not inv then
        return false, "Item is not in active investments."
    end

    local openQty = inv.quantity or 1
    if openQty <= 0 then
        return false, "No remaining quantity to sell."
    end

    local actualQty = math.min(soldQty, openQty)
    local fraction = actualQty / openQty

    -- If this was an AH sale, its deposit was refunded, so remove it from pendingDeposits (not lost)
    if opts.source == "ah" then
        ConsumePendingDeposit(inv, actualQty)
    end

    local allocatedBuyCost = math.floor(((inv.purchasePrice or 0) * actualQty) + 0.5)
    local allocatedListingFee = math.floor(((inv.listingFee or 0) * fraction) + 0.5)
    local grossSale = math.floor((unitSalePriceCopper * actualQty) + 0.5)

    local ahCut = 0
    if opts.explicitAHCut ~= nil then
        ahCut = math.max(0, math.floor(opts.explicitAHCut + 0.5))
    elseif not opts.directTrade and ns.IsAHCutEnabled() then
        ahCut = math.floor(grossSale * 0.05 + 0.5)
    end

    local netProceeds = grossSale - ahCut
    local allocatedTotalCost = allocatedBuyCost + allocatedListingFee
    local saleProfit = netProceeds - allocatedTotalCost

    local charName, charClass = ns.GetCurrentCharacterInfo()
    local now = time()

    -- Deduct proportional lost listing fees from the remaining open position
    inv.listingFee = math.max(0, (inv.listingFee or 0) - allocatedListingFee)
    inv.quantity = openQty - actualQty
    inv.realizedProfit = (inv.realizedProfit or 0) + saleProfit
    inv.realizedProceeds = (inv.realizedProceeds or 0) + netProceeds
    inv.realizedCost = (inv.realizedCost or 0) + allocatedTotalCost
    inv.totalSoldQty = (inv.totalSoldQty or 0) + actualQty

    inv.sales = inv.sales or {}
    table.insert(inv.sales, {
        t = now,
        qty = actualQty,
        unitPrice = unitSalePriceCopper,
        gross = grossSale,
        ahCut = ahCut,
        allocatedBuyCost = allocatedBuyCost,
        allocatedFee = allocatedListingFee,
        profit = saleProfit,
        source = opts.source or "manual",
        directTrade = opts.directTrade and true or false,
        soldBy = charName,
        soldByClass = charClass,
    })

    -- Update profile-level realized totals
    profile.realizedCash = (profile.realizedCash or 0) + netProceeds
    profile.realizedCost = (profile.realizedCost or 0) + allocatedTotalCost
    profile.realizedProfit = (profile.realizedProfit or 0) + saleProfit

    local archived = false
    if inv.quantity <= 0 then
        -- Archive completed trade into Sold / History; future buys start a fresh open position
        local totalCost = inv.realizedCost or allocatedTotalCost
        local roiPct = totalCost > 0 and ((inv.realizedProfit / totalCost) * 100) or 0
        table.insert(profile.soldHistory, 1, {
            itemID = inv.itemID,
            name = inv.name,
            link = inv.link,
            icon = inv.icon,
            totalSoldQty = inv.totalSoldQty,
            avgBuyPrice = inv.purchasePrice,
            realizedProceeds = inv.realizedProceeds,
            realizedCost = totalCost,
            realizedProfit = inv.realizedProfit,
            roiPct = roiPct,
            addedBy = inv.addedBy,
            addedByClass = inv.addedByClass,
            closedBy = charName,
            closedByClass = charClass,
            purchasedAt = inv.purchasedAt,
            closedAt = now,
            sales = inv.sales,
        })
        if #profile.soldHistory > 200 then
            table.remove(profile.soldHistory)
        end
        profile.investments[itemID] = nil
        archived = true
    end

    ns.RecordPortfolioSnapshot(now)
    ns.NotifyDataChanged()
    return true, {
        qty = actualQty,
        saleProfit = saleProfit,
        netProceeds = netProceeds,
        allocatedFee = allocatedListingFee,
        ahCut = ahCut,
        archived = archived,
    }
end

function ns.RemoveSoldHistory(index)
    local profile = ns.GetProfile()
    if profile.soldHistory and profile.soldHistory[index] then
        table.remove(profile.soldHistory, index)
        ns.NotifyDataChanged()
        return true
    end
    return false
end

function ns.IsAHCutEnabled()
    return not ForeverInvestDB
        or not ForeverInvestDB.settings
        or ForeverInvestDB.settings.includeAHCut ~= false
end

--- Computes true net profit metrics for a single investment (including listing fees and optional 5% AH cut).
function ns.GetInvestmentMetrics(inv)
    local qty = inv.quantity or 1
    local purchaseUnit = inv.purchasePrice or 0
    local purchaseTotal = purchaseUnit * qty
    local listingFee = inv.listingFee or 0

    local localScanTime = (ForeverInvestDB and ForeverInvestDB.lastScanTime) or 0
    local currentUnit = ns.GetAuctionatorPrice(inv.itemID, inv.link)
    if inv.guildPrice and inv.guildPrice > 0 and (inv.guildPriceTime or 0) > localScanTime then
        currentUnit = inv.guildPrice
    end
    if not currentUnit and inv.history and #inv.history > 0 then
        currentUnit = inv.history[#inv.history].price
    end
    currentUnit = currentUnit or purchaseUnit

    local marketTotal = currentUnit * qty
    local ahCut = ns.IsAHCutEnabled() and math.floor(marketTotal * 0.05 + 0.5) or 0
    local totalCost = purchaseTotal + listingFee
    local netProfit = marketTotal - totalCost - ahCut
    local roiPct = totalCost > 0 and ((netProfit / totalCost) * 100) or 0

    local breakEvenUnit = qty > 0 and (totalCost / qty) or purchaseUnit
    if ns.IsAHCutEnabled() then
        breakEvenUnit = math.floor((breakEvenUnit / 0.95) + 0.5)
    else
        breakEvenUnit = math.floor(breakEvenUnit + 0.5)
    end

    return currentUnit, marketTotal, purchaseTotal, listingFee, ahCut, netProfit, roiPct, breakEvenUnit
end

function ns.RemoveInvestment(itemID)
    local profile = ns.GetProfile()
    if profile.investments[itemID] then
        profile.investments[itemID] = nil
        ns.RecordPortfolioSnapshot(time())
        ns.NotifyDataChanged()
        return true
    end
    return false
end

function ns.GetPortfolioTotals()
    local profile = ns.GetProfile()
    local openCost = 0
    local openValue = 0
    local totalListingFees = 0
    local totalAHCut = 0
    local unrealizedProfit = 0
    local itemCount = 0

    for _, inv in pairs(profile.investments) do
        itemCount = itemCount + 1
        local _, marketTotal, purchaseTotal, listingFee, ahCut, netProfit = ns.GetInvestmentMetrics(inv)
        openValue = openValue + marketTotal
        openCost = openCost + purchaseTotal + listingFee
        totalListingFees = totalListingFees + listingFee
        totalAHCut = totalAHCut + ahCut
        unrealizedProfit = unrealizedProfit + netProfit
    end

    local realizedCash = profile.realizedCash or 0
    local realizedCost = profile.realizedCost or 0
    local realizedProfit = profile.realizedProfit or 0

    local totalWealth = openValue + realizedCash
    local totalCostBasis = openCost + realizedCost
    local totalProfit = unrealizedProfit + realizedProfit
    local roiPct = totalCostBasis > 0 and ((totalProfit / totalCostBasis) * 100) or 0

    return totalWealth, totalCostBasis, totalProfit, roiPct, itemCount, totalListingFees, totalAHCut, openValue, openCost, unrealizedProfit, realizedProfit, realizedCash
end

function ns.RecordPortfolioSnapshot(now)
    now = now or time()
    local profile = ns.GetProfile()
    local totalWealth, totalCostBasis, _, _, itemCount, _, _, _, _, _, _, realizedCash = ns.GetPortfolioTotals()
    if itemCount == 0 and realizedCash == 0 then
        return
    end

    local hist = profile.portfolioHistory
    local count = #hist
    if count > 0 and (now - hist[count].t) < 600 then
        hist[count].t = now
        hist[count].value = totalWealth
        hist[count].cost = totalCostBasis
        return
    end

    table.insert(hist, { t = now, value = totalWealth, cost = totalCostBasis })
    if #hist > 365 then
        table.remove(hist, 1)
    end
end

--- Applies a guild-synced price snapshot for a tracked item (debounced UI refresh handled by caller).
function ns.ApplyExternalPrice(itemID, priceCopper, scanTime)
    local profile = ns.GetProfile()
    local inv = profile.investments[itemID]
    if not inv or not priceCopper or priceCopper <= 0 then
        return false
    end

    scanTime = tonumber(scanTime) or time()
    local lastPoint = inv.history and inv.history[#inv.history]
    if lastPoint and scanTime < lastPoint.t then
        return false
    end

    inv.guildPrice = math.floor(priceCopper + 0.5)
    inv.guildPriceTime = scanTime
    AppendHistoryPoint(inv.history, inv.guildPrice, scanTime)
    return true
end

--- Refreshes all tracked items from Auctionator's latest scan data.
function ns.RefreshAllPrices()
    local profile = ns.GetProfile()
    local now = time()
    local updated = 0

    for itemID, inv in pairs(profile.investments) do
        local name, link, _, icon = ns.GetItemInfoSafe(itemID)
        if name and not name:match("^Item #") then
            inv.name = name
        end
        if link then
            inv.link = link
        end
        if icon then
            inv.icon = icon
        end

        local price = ns.GetAuctionatorPrice(itemID, inv.link)
        if price and price > 0 then
            AppendHistoryPoint(inv.history, price, now)
            updated = updated + 1
        end
    end

    ns.RecordPortfolioSnapshot(now)
    ns.NotifyDataChanged()
    return updated
end

--------------------------------------------------------------------------------
-- Initialization & Auctionator DB Update Hook
--------------------------------------------------------------------------------

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
initFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")

local auctionatorHooked = false

local function TryHookAuctionator()
    if auctionatorHooked then
        return
    end
    if Auctionator and Auctionator.API and Auctionator.API.v1
        and type(Auctionator.API.v1.RegisterForDBUpdate) == "function" then
        local ok = pcall(Auctionator.API.v1.RegisterForDBUpdate, ADDON_CALLER_ID, function()
            if ForeverInvestDB then
                ForeverInvestDB.lastScanTime = (GetServerTime and GetServerTime()) or time()
            end
            ns.RefreshAllPrices()
        end)
        if ok then
            auctionatorHooked = true
        end
    end
end

initFrame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == addonName then
            ForeverInvestDB = ForeverInvestDB or {}
            ForeverInvestDB.profiles = ForeverInvestDB.profiles or {}
            ForeverInvestDB.settings = ForeverInvestDB.settings or {
                autoTrackPurchases = true,
                showMinimapButton = true,
                minimapAngle = 215,
            }
            TryHookAuctionator()
            if ns.InitTracker then
                ns.InitTracker()
            end
            if ns.InitGuildSync then
                ns.InitGuildSync()
            end
            if ns.InitUI then
                ns.InitUI()
            end
        elseif arg1 == "Auctionator" then
            TryHookAuctionator()
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        TryHookAuctionator()
        C_Timer.After(2, function()
            ns.RefreshAllPrices()
        end)
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        local itemID = arg1
        local profile = ForeverInvestDB and ForeverInvestDB.profiles and ns.GetProfile()
        if profile and profile.investments[itemID] then
            local name, link, _, icon = ns.GetItemInfoSafe(itemID)
            local inv = profile.investments[itemID]
            if name and not name:match("^Item #") then
                inv.name = name
            end
            if link then
                inv.link = link
            end
            if icon then
                inv.icon = icon
            end
            ns.NotifyDataChanged()
        end
    end
end)
