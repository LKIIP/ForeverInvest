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

local searchIndex = {}       -- [itemID] = entry table, or `false` if filtered out (trash/quest)
local searchIndexList = {}   -- flat array of searchable entries for sub-ms scans
local searchPendingIDs = {}  -- queue of itemIDs awaiting background indexing
local searchPendingSet = {}  -- dedupe set for searchPendingIDs
local searchPendingCursor = 1
local searchWarmupRunning = false
local searchUncachedSet = {} -- itemIDs waiting on GET_ITEM_INFO_RECEIVED from server
local searchIndexWarmed = false

local SEARCH_BATCH_SIZE = 150
local SEARCH_UNCACHED_CAP = 25 -- max server GetItemInfo requests per tick so we never flood WoW

local function IsTrashOrNonInvestable(quality, classID, subClassID)
    if quality ~= nil and quality == 0 then
        return true -- Poor (gray vendor trash)
    end
    if classID == 12 then
        return true -- Quest items
    end
    if classID == 15 and subClassID == 0 then
        return true -- Miscellaneous -> Junk
    end
    return false
end

local function TryIndexItem(itemID, forceInclude)
    itemID = tonumber(itemID)
    if not itemID then
        return true
    end
    local existing = searchIndex[itemID]
    if existing ~= nil then
        -- If previously filtered out but now explicitly tracked, re-evaluate when forceInclude is true
        if existing ~= false or not forceInclude then
            return true
        end
    end

    local name, link, quality, _, _, _, _, _, _, icon, _, classID, subClassID = GetRawItemInfo(itemID)
    if not name then
        searchUncachedSet[itemID] = true
        return false
    end

    searchUncachedSet[itemID] = nil
    if not forceInclude and IsTrashOrNonInvestable(quality, classID, subClassID) then
        searchIndex[itemID] = false
        return true
    end

    local entry = {
        itemID = itemID,
        name = name,
        lowerName = name:lower(),
        link = link,
        icon = icon or 134400,
        quality = quality or 1,
    }
    searchIndex[itemID] = entry
    table.insert(searchIndexList, entry)
    return true
end

local function EnqueueSearchID(itemID)
    itemID = tonumber(itemID)
    if itemID and searchIndex[itemID] == nil and not searchPendingSet[itemID] then
        searchPendingSet[itemID] = true
        table.insert(searchPendingIDs, itemID)
    end
end

local function StepSearchWarmup()
    local processed = 0
    local uncachedRequested = 0
    local total = #searchPendingIDs

    while searchPendingCursor <= total and processed < SEARCH_BATCH_SIZE do
        local itemID = searchPendingIDs[searchPendingCursor]
        searchPendingCursor = searchPendingCursor + 1
        processed = processed + 1

        if searchIndex[itemID] == nil then
            local indexed = TryIndexItem(itemID, false)
            if not indexed then
                uncachedRequested = uncachedRequested + 1
                if uncachedRequested >= SEARCH_UNCACHED_CAP then
                    break
                end
            end
        end
    end

    if searchPendingCursor <= total and C_Timer and C_Timer.After then
        C_Timer.After(0.05, StepSearchWarmup)
    else
        searchWarmupRunning = false
        searchIndexWarmed = true
        wipe(searchPendingIDs)
        wipe(searchPendingSet)
        searchPendingCursor = 1
    end
end

--- Incrementally warms the in-memory item search index in small non-blocking chunks.
--- Safe to call multiple times (e.g. on login, after Auctionator scans, or when focusing the Add box).
function ns.WarmItemSearchIndex(forceRebuildQueue)
    if searchWarmupRunning and not forceRebuildQueue then
        return
    end

    -- 1. Immediately index tracked investments, watchlist, and current bag items (always tiny & fast)
    if ForeverInvestDB and ForeverInvestDB.profiles then
        local profile = ns.GetProfile()
        for _, inv in pairs(profile.investments) do
            if inv.itemID then
                TryIndexItem(inv.itemID, true)
            end
        end
        for itemID in pairs(profile.watchlist) do
            TryIndexItem(itemID, true)
        end
    end

    local getNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
    local getItemID = (C_Container and C_Container.GetContainerItemID) or GetContainerItemID
    if getNumSlots and getItemID then
        for bag = 0, 4 do
            local slots = getNumSlots(bag) or 0
            for slot = 1, slots do
                local id = getItemID(bag, slot)
                if id then
                    TryIndexItem(id, false)
                end
            end
        end
    end

    -- 2. Queue Auctionator's saved price database for background chunked indexing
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
                        EnqueueSearchID(id)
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
                            EnqueueSearchID(id)
                        end
                    end
                end
            end
        end
    end

    if searchPendingCursor <= #searchPendingIDs and not searchWarmupRunning then
        searchWarmupRunning = true
        if C_Timer and C_Timer.After then
            C_Timer.After(0.05, StepSearchWarmup)
        else
            StepSearchWarmup()
        end
    else
        searchIndexWarmed = true
    end
end

--- Called from GET_ITEM_INFO_RECEIVED to fold newly cached items into the search index.
function ns.OnSearchItemInfoReceived(itemID, success)
    if not itemID or not searchUncachedSet[itemID] then
        return
    end
    searchUncachedSet[itemID] = nil
    if success ~= false then
        TryIndexItem(itemID, false)
    end
end

--- Searches the prefiltered in-memory item index by partial case-insensitive name.
--- Zero GetItemInfo loops during typing; only fetches Auctionator prices for the top `maxResults`.
function ns.SearchItemsByName(query, maxResults)
    maxResults = maxResults or 8
    if type(query) ~= "string" then
        return {}
    end
    local q = query:lower():gsub("^%s+", ""):gsub("%s+$", "")
    if #q < 2 then
        return {}
    end

    if not searchIndexWarmed and not searchWarmupRunning then
        ns.WarmItemSearchIndex()
    end

    local results = {}
    local added = {}

    -- Direct client cache hit first (works for exact cached item names)
    local directName, directLink, directQuality, _, _, _, _, _, _, directIcon, _, directClass, directSub = GetRawItemInfo(query)
    if directName and directLink and not IsTrashOrNonInvestable(directQuality, directClass, directSub) then
        local id = ns.ExtractItemID(directLink)
        if id then
            added[id] = true
            table.insert(results, {
                itemID = id,
                name = directName,
                link = directLink,
                icon = directIcon or 134400,
                exact = true,
            })
        end
    end

    -- Pure-Lua scan over prefiltered, pre-lowercased index (sub-millisecond)
    for i = 1, #searchIndexList do
        local entry = searchIndexList[i]
        if not added[entry.itemID] then
            local pos = entry.lowerName:find(q, 1, true)
            if pos then
                added[entry.itemID] = true
                table.insert(results, {
                    itemID = entry.itemID,
                    name = entry.name,
                    link = entry.link,
                    icon = entry.icon,
                    startsWith = (pos == 1),
                    exact = (entry.lowerName == q),
                })
            end
        end
    end

    table.sort(results, function(a, b)
        if a.exact ~= b.exact then return a.exact end
        if a.startsWith ~= b.startsWith then return a.startsWith end
        return a.name < b.name
    end)

    local finalCount = math.min(#results, maxResults)
    local trimmed = {}
    for i = 1, finalCount do
        local m = results[i]
        m.price = ns.GetAuctionatorPrice(m.itemID, m.link)
        trimmed[i] = m
    end
    return trimmed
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

local AppendHistoryPoint -- forward declaration

function ns.IsUndercutFilterEnabled()
    return ForeverInvestDB
        and ForeverInvestDB.settings
        and ForeverInvestDB.settings.filterUndercuts ~= false
end

--- Dynamic, volume-proportional undercut/bait filter for live AH listings.
--- `listings`: array of { unitPrice = copper, qty = count } (need not be pre-sorted).
--- High-volume items (totalQty >= 20): skips the cheapest 5% of listed volume (up to 200 units)
---   so tiny undercut walls on Silk Cloth / commodities don't distort market price.
--- Low-volume items (totalQty < 20): skips a single tiny bait listing only if it is >15% below
---   the 2nd-cheapest listing (normal competitive undercuts stay intact).
--- Returns: filteredPrice, rawMinPrice, totalQty, skippedQty
function ns.ComputeFilteredMarketPrice(listings)
    if type(listings) ~= "table" or #listings == 0 then
        return nil, nil, 0, 0
    end

    local valid = {}
    local totalQty = 0
    for _, l in ipairs(listings) do
        local p = tonumber(l.unitPrice)
        local q = math.max(1, math.floor(tonumber(l.qty) or 1))
        if p and p > 0 then
            table.insert(valid, { unitPrice = math.floor(p + 0.5), qty = q })
            totalQty = totalQty + q
        end
    end

    if #valid == 0 then
        return nil, nil, 0, 0
    end

    table.sort(valid, function(a, b)
        return a.unitPrice < b.unitPrice
    end)

    local rawMin = valid[1].unitPrice
    if #valid == 1 then
        return rawMin, rawMin, totalQty, 0
    end

    -- High-volume dynamic path: skip cheapest 5% of total listed volume (capped at 200 units)
    if totalQty >= 20 then
        local skipFloor = math.min(200, math.max(1, math.floor(totalQty * 0.05)))
        local cumQty = 0
        for _, l in ipairs(valid) do
            cumQty = cumQty + l.qty
            if cumQty > skipFloor then
                return l.unitPrice, rawMin, totalQty, math.max(0, cumQty - l.qty)
            end
        end
        return valid[#valid].unitPrice, rawMin, totalQty, totalQty
    end

    -- Low-volume dynamic path: only skip a tiny bait listing if >15% below the 2nd listing
    local maxBaitQty = math.max(1, math.floor(totalQty * 0.15))
    if valid[1].qty <= maxBaitQty and valid[1].unitPrice < (valid[2].unitPrice * 0.85) then
        return valid[2].unitPrice, rawMin, totalQty, valid[1].qty
    end

    return rawMin, rawMin, totalQty, 0
end

--- Returns true if `itemID` is currently tracked as an active investment, watchlist item, or enabled watchlist mat.
function ns.IsAnyTrackedItem(itemID)
    itemID = tonumber(itemID)
    if not itemID or not ForeverInvestDB or not ForeverInvestDB.profiles then
        return false
    end
    local profile = ns.GetProfile()
    if profile.watchlist[itemID] then
        return true
    end
    for _, inv in pairs(profile.investments) do
        if inv.itemID == itemID then
            return true
        end
    end
    for _, w in pairs(profile.watchlist) do
        if w.trackMats and w.mats then
            for _, mat in ipairs(w.mats) do
                if mat.itemID == itemID then
                    return true
                end
            end
        end
    end
    return false
end

--- Returns the cached undercut-filtered AH price for `itemID` if enabled and still fresh vs last Auctionator scan.
function ns.GetFilteredAHPrice(itemID)
    itemID = tonumber(itemID)
    if not itemID or not ns.IsUndercutFilterEnabled() or not ForeverInvestDB or not ForeverInvestDB.profiles then
        return nil
    end
    local profile = ns.GetProfile()
    local entry = profile.filteredPrices and profile.filteredPrices[itemID]
    if not entry or not entry.price or entry.price <= 0 then
        return nil
    end
    local lastScan = (ForeverInvestDB and ForeverInvestDB.lastScanTime) or 0
    -- Consider valid if captured during or after the latest scan (within 5-min tolerance for async DB update)
    if (entry.t or 0) >= (lastScan - 300) then
        return entry.price, entry
    end
    return nil
end

--- Records a live undercut-filtered AH price from raw AH listings for a tracked item and updates its history.
function ns.RecordFilteredAHPrice(itemID, listings, now)
    itemID = tonumber(itemID)
    if not itemID or not ns.IsAnyTrackedItem(itemID) then
        return false
    end
    local filtered, rawMin, totalQty, skippedQty = ns.ComputeFilteredMarketPrice(listings)
    if not filtered or filtered <= 0 then
        return false
    end

    now = now or ((GetServerTime and GetServerTime()) or time())
    local profile = ns.GetProfile()
    profile.filteredPrices = profile.filteredPrices or {}
    profile.filteredPrices[itemID] = {
        price = filtered,
        rawMin = rawMin,
        totalQty = totalQty,
        skippedQty = skippedQty,
        t = now,
    }

    if not ns.IsUndercutFilterEnabled() then
        return true, filtered, rawMin
    end

    local localNow = time()
    local changed = false
    for _, inv in pairs(profile.investments) do
        if inv.itemID == itemID then
            AppendHistoryPoint(inv.history, filtered, localNow)
            changed = true
        end
    end
    local w = profile.watchlist[itemID]
    if w then
        AppendHistoryPoint(w.history, filtered, localNow)
        changed = true
    end
    for _, watch in pairs(profile.watchlist) do
        if watch.trackMats and watch.mats then
            for _, mat in ipairs(watch.mats) do
                if mat.itemID == itemID then
                    if ns.RecordWatchlistCraftSnapshot then
                        ns.RecordWatchlistCraftSnapshot(watch, localNow)
                    end
                    changed = true
                    break
                end
            end
        end
    end
    if changed then
        ns.RecordPortfolioSnapshot(localNow)
        ns.NotifyDataChanged()
    end
    return true, filtered, rawMin
end

function ns.GetAuctionatorPrice(itemID, itemLink)
    local filtered = itemID and ns.GetFilteredAHPrice(itemID) or nil
    if filtered and filtered > 0 then
        return filtered
    end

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

local FULL_SCAN_THRESHOLD = 18 -- 18+ unique items: Full Scan is typically faster than sequential targeted queries

local function GetAuctionatorFullScanFrame()
    if Auctionator and Auctionator.State and Auctionator.State.FullScanFrameRef
        and type(Auctionator.State.FullScanFrameRef.InitiateScan) == "function" then
        return Auctionator.State.FullScanFrameRef
    end
    if _G.AuctionatorFullScanFrame and type(_G.AuctionatorFullScanFrame.InitiateScan) == "function" then
        return _G.AuctionatorFullScanFrame
    end
    return nil
end

--- Returns true if Auctionator's Full Scan can currently run (frame available & off 15-min cooldown).
function ns.CanRunFullScan()
    if not GetAuctionatorFullScanFrame() then
        return false
    end
    if type(CanSendAuctionQuery) == "function" then
        local _, canQueryAll = CanSendAuctionQuery()
        return canQueryAll == true
    end
    local lastScan = (type(AUCTIONATOR_LAST_SCAN_TIME) == "number") and AUCTIONATOR_LAST_SCAN_TIME or 0
    return (time() - lastScan) >= 900
end

--- Triggers Auctionator's built-in Full Scan if available.
function ns.TriggerAuctionatorFullScan()
    local frame = GetAuctionatorFullScanFrame()
    if not frame then
        return false
    end
    local ok = pcall(frame.InitiateScan, frame)
    return ok == true
end

--- Triggers an Auctionator scan for tracked items.
--- `scope`: "all" (default), "active" / "a", or "watchlist" / "w" / "watch".
--- Automatically switches to Auctionator's Full Scan when `>= FULL_SCAN_THRESHOLD` items
--- are queued and Full Scan is off cooldown.
function ns.ScanTrackedItems(scope)
    if not (Auctionator and Auctionator.API and Auctionator.API.v1) then
        return false, "Auctionator is not loaded."
    end

    if not ns.IsAuctionHouseOpen() then
        return false, "Open the Auction House first to scan your tracked investments."
    end

    local normScope = "all"
    if type(scope) == "string" then
        local s = scope:lower()
        if s == "active" or s == "a" then
            normScope = "active"
        elseif s == "watchlist" or s == "watch" or s == "w" then
            normScope = "watchlist"
        end
    end

    local profile = ns.GetProfile()
    local searchStrings = {}
    local seen = {}

    local function CollectScanName(itemID, entry)
        local name = entry.name
        if (not name or name:match("^Item #")) and itemID then
            local fetched = ns.GetItemInfoSafe(itemID)
            if fetched and not fetched:match("^Item #") then
                name = fetched
                entry.name = fetched
            end
        end
        if name and not name:match("^Item #") and not seen[name] then
            seen[name] = true
            table.insert(searchStrings, name)
        end
    end

    if normScope == "all" or normScope == "active" then
        for _, inv in pairs(profile.investments) do
            CollectScanName(inv.itemID, inv)
        end
    end
    if normScope == "all" or normScope == "watchlist" then
        for itemID, w in pairs(profile.watchlist) do
            CollectScanName(itemID, w)
            if w.trackMats and w.mats then
                for _, mat in ipairs(w.mats) do
                    if mat.itemID then
                        CollectScanName(mat.itemID, mat)
                    end
                end
            end
        end
    end

    if #searchStrings == 0 then
        if normScope == "active" then
            return false, "No active investments with resolved item names to scan."
        elseif normScope == "watchlist" then
            return false, "No watchlist items with resolved item names to scan."
        end
        return false, "No tracked items with resolved item names to scan."
    end

    -- Auto-switch to Full Scan when it will be faster than querying every item individually
    if #searchStrings >= FULL_SCAN_THRESHOLD and ns.CanRunFullScan() then
        if ns.TriggerAuctionatorFullScan() then
            return true, #searchStrings, "full"
        end
    end

    local multiSearch = Auctionator.API.v1.MultiSearchExact or Auctionator.API.v1.MultiSearch
    if type(multiSearch) ~= "function" then
        return false, "This version of Auctionator does not expose MultiSearchExact/MultiSearch."
    end

    local ok, err = pcall(multiSearch, ADDON_CALLER_ID, searchStrings)
    if not ok then
        return false, "Auctionator scan failed: " .. tostring(err)
    end

    local mode = (#searchStrings >= FULL_SCAN_THRESHOLD) and "partial_cd" or "partial"
    return true, #searchStrings, mode
end

--------------------------------------------------------------------------------
-- Database & Investment Management
--------------------------------------------------------------------------------

local function GetRealmKey()
    local realm = GetRealmName() or "UnknownRealm"
    local faction = UnitFactionGroup("player") or "Neutral"
    return realm .. "-" .. faction
end

local function NextLotKey(profile)
    profile.nextLotID = (profile.nextLotID or 0) + 1
    return "lot_" .. tostring(profile.nextLotID)
end

local function MigrateLegacyInvestments(profile)
    local legacyKeys = {}
    for k, inv in pairs(profile.investments) do
        if type(k) == "number" or not inv.lotKey then
            table.insert(legacyKeys, k)
        end
    end
    if #legacyKeys == 0 then
        return
    end
    table.sort(legacyKeys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    for _, oldKey in ipairs(legacyKeys) do
        local inv = profile.investments[oldKey]
        if inv then
            local lotKey = inv.lotKey or NextLotKey(profile)
            inv.lotKey = lotKey
            inv.itemID = tonumber(inv.itemID) or tonumber(oldKey)
            profile.investments[oldKey] = nil
            profile.investments[lotKey] = inv
        end
    end

    -- Backfill any pre-existing partial sales on open lots into soldHistory so they are visible & removable
    for lotKey, inv in pairs(profile.investments) do
        if inv.sales and #inv.sales > 0 then
            for _, s in ipairs(inv.sales) do
                if not s._inHistory then
                    s._inHistory = true
                    local sCost = (s.allocatedBuyCost or 0) + (s.allocatedFee or 0)
                    local sProfit = s.profit or 0
                    local sProceeds = (s.gross or 0) - (s.ahCut or 0)
                    local roi = sCost > 0 and ((sProfit / sCost) * 100) or 0
                    table.insert(profile.soldHistory, 1, {
                        itemID = inv.itemID,
                        lotKey = lotKey,
                        name = inv.name,
                        link = inv.link,
                        icon = inv.icon,
                        isPartial = true,
                        totalSoldQty = s.qty or 0,
                        unitSalePrice = s.unitPrice or 0,
                        avgBuyPrice = inv.purchasePrice or 0,
                        realizedProceeds = sProceeds,
                        realizedCost = sCost,
                        realizedProfit = sProfit,
                        roiPct = roi,
                        source = s.source or "manual",
                        closedBy = s.soldBy,
                        closedByClass = s.soldByClass,
                        closedAt = s.t or time(),
                    })
                end
            end
        end
    end
end

function ns.GetProfile()
    local key = GetRealmKey()
    if not ForeverInvestDB.profiles[key] then
        ForeverInvestDB.profiles[key] = {
            nextLotID = 0,
            investments = {},       -- [lotKey] = { lotKey, itemID, name, link, icon, quantity, purchasePrice, listingFee, pendingDeposits, realizedProfit, sales, ... }
            watchlist = {},         -- [itemID] = { itemID, name, link, icon, addedAt, addedBy, addedByClass, guildPrice, guildPriceTime, history }
            soldHistory = {},       -- archived completed & partial sales
            portfolioHistory = {},  -- { { t = timestamp, value = totalWealthCopper, cost = totalCostBasisCopper }, ... }
            realizedCash = 0,
            realizedCost = 0,
            realizedProfit = 0,
        }
    end
    local p = ForeverInvestDB.profiles[key]
    p.nextLotID = p.nextLotID or 0
    p.investments = p.investments or {}
    p.watchlist = p.watchlist or {}
    p.soldHistory = p.soldHistory or {}
    p.dailyRealized = p.dailyRealized or {}
    p.filteredPrices = p.filteredPrices or {}
    p.portfolioHistory = p.portfolioHistory or {}
    p.realizedCash = p.realizedCash or 0
    p.realizedCost = p.realizedCost or 0
    p.realizedProfit = p.realizedProfit or 0
    MigrateLegacyInvestments(p)
    if not p._dailyBackfilled then
        p._dailyBackfilled = true
        for _, rec in ipairs(p.soldHistory) do
            local dayStart = math.floor((rec.closedAt or time()) / 86400) * 86400
            local b = p.dailyRealized[dayStart]
            if not b then
                b = { t = dayStart, profit = 0, cost = 0, proceeds = 0, count = 0, byItem = {} }
                p.dailyRealized[dayStart] = b
            end
            b.profit = b.profit + (rec.realizedProfit or 0)
            b.cost = b.cost + (rec.realizedCost or 0)
            b.proceeds = b.proceeds + (rec.realizedProceeds or 0)
            b.count = b.count + 1
            b.byItem = b.byItem or {}
            local iName = rec.name or ("Item #" .. tostring(rec.itemID or 0))
            local it = b.byItem[iName]
            if not it then
                it = { name = iName, qty = 0, profit = 0 }
                b.byItem[iName] = it
            end
            it.qty = it.qty + (rec.totalSoldQty or 0)
            it.profit = it.profit + (rec.realizedProfit or 0)
        end
    end
    return p
end

--- Returns all open lots matching `itemID`, sorted oldest-first (FIFO).
function ns.GetLotsByItemID(itemID)
    itemID = tonumber(itemID)
    if not itemID then return {} end
    local profile = ns.GetProfile()
    local lots = {}
    for _, inv in pairs(profile.investments) do
        if inv.itemID == itemID then
            table.insert(lots, inv)
        end
    end
    table.sort(lots, function(a, b)
        local ta, tb = a.purchasedAt or 0, b.purchasedAt or 0
        if ta ~= tb then return ta < tb end
        return (a.lotKey or "") < (b.lotKey or "")
    end)
    return lots
end

function ns.HasTrackedItem(itemID)
    return #ns.GetLotsByItemID(itemID) > 0
end

function ns.NotifyDataChanged()
    for _, cb in ipairs(ns.callbacks) do
        pcall(cb)
    end
end

function ns.RegisterDataCallback(cb)
    table.insert(ns.callbacks, cb)
end

AppendHistoryPoint = function(history, price, now)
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

--- Adds a purchase as its own separate investment lot.
--- Manual purchase prices apply ONLY to that specific lot, never as a blanket price for other lots.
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
    local lotKey = NextLotKey(profile)
    local entry = {
        lotKey = lotKey,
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
    profile.investments[lotKey] = entry

    ns.RecordPortfolioSnapshot(now)
    ns.NotifyDataChanged()
    return true, lotKey
end

--- Manually overrides the purchase price, quantity, and/or total listing fee of a SPECIFIC lot.
function ns.UpdateInvestment(lotKey, newPurchasePriceCopper, newQuantity, newListingFeeCopper)
    local profile = ns.GetProfile()
    local inv = profile.investments[lotKey]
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

--- Accumulates a confirmed lost listing fee onto a specific lot (or oldest lot if itemID is passed).
function ns.AddListingFee(lotKeyOrItemID, feeCopper)
    feeCopper = tonumber(feeCopper)
    if not lotKeyOrItemID or not feeCopper or feeCopper <= 0 then
        return false
    end

    local profile = ns.GetProfile()
    local inv = profile.investments[lotKeyOrItemID]
    if not inv and tonumber(lotKeyOrItemID) then
        local lots = ns.GetLotsByItemID(tonumber(lotKeyOrItemID))
        inv = lots[1]
    end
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

--- Records a pending AH listing deposit on the oldest open lot of `itemID` (FIFO).
function ns.RecordPendingListing(itemID, qty, depositCopper)
    itemID = tonumber(itemID)
    qty = math.max(1, math.floor(tonumber(qty) or 1))
    depositCopper = math.floor((tonumber(depositCopper) or 0) + 0.5)
    if not itemID or depositCopper <= 0 then
        return false
    end

    local lots = ns.GetLotsByItemID(itemID)
    local inv = lots[1]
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
--- Finds the oldest open lot of `itemID` with a pending deposit (or oldest lot) and locks in the lost fee.
function ns.RecordReturnedListing(itemID, returnedQty, fallbackDepositCopper)
    itemID = tonumber(itemID)
    returnedQty = math.max(1, math.floor(tonumber(returnedQty) or 1))
    if not itemID then
        return false, 0
    end

    local lots = ns.GetLotsByItemID(itemID)
    if #lots == 0 then
        return false, 0
    end

    local targetLot = lots[1]
    local lostDeposit = 0
    for _, lot in ipairs(lots) do
        if lot.pendingDeposits and #lot.pendingDeposits > 0 then
            lostDeposit = ConsumePendingDeposit(lot, returnedQty)
            if lostDeposit > 0 then
                targetLot = lot
                break
            end
        end
    end

    if lostDeposit <= 0 and fallbackDepositCopper and fallbackDepositCopper > 0 then
        lostDeposit = math.floor(fallbackDepositCopper + 0.5)
    end

    if lostDeposit > 0 then
        targetLot.listingFee = (targetLot.listingFee or 0) + lostDeposit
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
    for _, inv in pairs(profile.investments) do
        if inv.name and inv.name:lower() == target and inv.itemID then
            return inv.itemID
        end
    end
    return nil
end

--- Records a partial or full sale on a SPECIFIC lot (`lotKey`) with proportional cost & listing-fee allocation.
function ns.RecordSale(lotKey, soldQty, unitSalePriceCopper, opts)
    opts = opts or {}
    soldQty = math.floor(tonumber(soldQty) or 0)
    unitSalePriceCopper = math.floor((tonumber(unitSalePriceCopper) or 0) + 0.5)

    if not lotKey or soldQty <= 0 or unitSalePriceCopper < 0 then
        return false, "Invalid sale quantity or price."
    end

    local profile = ns.GetProfile()
    local inv = profile.investments[lotKey]
    if not inv then
        return false, "Lot is not in active investments."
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

    -- Deduct proportional lost listing fees from the remaining open lot
    inv.listingFee = math.max(0, (inv.listingFee or 0) - allocatedListingFee)
    inv.quantity = openQty - actualQty
    inv.realizedProfit = (inv.realizedProfit or 0) + saleProfit
    inv.realizedProceeds = (inv.realizedProceeds or 0) + netProceeds
    inv.realizedCost = (inv.realizedCost or 0) + allocatedTotalCost
    inv.totalSoldQty = (inv.totalSoldQty or 0) + actualQty

    inv.sales = inv.sales or {}
    local saleRecord = {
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
        _inHistory = true,
    }
    table.insert(inv.sales, saleRecord)

    -- Update profile-level realized totals & daily rollup bucket (O(1) scale for 1M/1Y/All graphs)
    profile.realizedCash = (profile.realizedCash or 0) + netProceeds
    profile.realizedCost = (profile.realizedCost or 0) + allocatedTotalCost
    profile.realizedProfit = (profile.realizedProfit or 0) + saleProfit

    local dayStart = math.floor(now / 86400) * 86400
    profile.dailyRealized = profile.dailyRealized or {}
    local dayBucket = profile.dailyRealized[dayStart]
    if not dayBucket then
        dayBucket = { t = dayStart, profit = 0, cost = 0, proceeds = 0, count = 0, byItem = {} }
        profile.dailyRealized[dayStart] = dayBucket
    end
    dayBucket.profit = dayBucket.profit + saleProfit
    dayBucket.cost = dayBucket.cost + allocatedTotalCost
    dayBucket.proceeds = dayBucket.proceeds + netProceeds
    dayBucket.count = dayBucket.count + 1
    dayBucket.byItem = dayBucket.byItem or {}
    local iName = inv.name or ("Item #" .. tostring(inv.itemID or 0))
    local it = dayBucket.byItem[iName]
    if not it then
        it = { name = iName, qty = 0, profit = 0 }
        dayBucket.byItem[iName] = it
    end
    it.qty = it.qty + actualQty
    it.profit = it.profit + saleProfit

    local archived = (inv.quantity <= 0)
    local saleRoiPct = allocatedTotalCost > 0 and ((saleProfit / allocatedTotalCost) * 100) or 0
    table.insert(profile.soldHistory, 1, {
        itemID = inv.itemID,
        lotKey = lotKey,
        name = inv.name,
        link = inv.link,
        icon = inv.icon,
        isPartial = not archived,
        totalSoldQty = actualQty,
        unitSalePrice = unitSalePriceCopper,
        avgBuyPrice = inv.purchasePrice,
        allocatedFee = allocatedListingFee,
        realizedProceeds = netProceeds,
        realizedCost = allocatedTotalCost,
        realizedProfit = saleProfit,
        roiPct = saleRoiPct,
        source = opts.source or "manual",
        addedBy = inv.addedBy,
        addedByClass = inv.addedByClass,
        closedBy = charName,
        closedByClass = charClass,
        purchasedAt = inv.purchasedAt,
        closedAt = now,
    })
    if #profile.soldHistory > 200 then
        table.remove(profile.soldHistory)
    end

    if archived then
        profile.investments[lotKey] = nil
    end

    if not opts.skipRefresh then
        ns.RecordPortfolioSnapshot(now)
        ns.NotifyDataChanged()
    end
    return true, {
        qty = actualQty,
        saleProfit = saleProfit,
        netProceeds = netProceeds,
        allocatedFee = allocatedListingFee,
        ahCut = ahCut,
        archived = archived,
    }
end

--- FIFO-sells `soldQty` across open lots of `itemID` (used by automatic AH mailbox sales).
function ns.RecordSaleByItemID(itemID, soldQty, unitSalePriceCopper, opts)
    opts = opts or {}
    local lots = ns.GetLotsByItemID(itemID)
    if #lots == 0 then
        return false, "Item is not in active investments."
    end

    local remaining = math.floor(tonumber(soldQty) or 0)
    if remaining <= 0 then
        return false, "Invalid sale quantity."
    end

    local totalSold = 0
    local totalProfit = 0
    local archivedCount = 0
    local explicitCutLeft = opts.explicitAHCut

    for _, lot in ipairs(lots) do
        if remaining <= 0 then break end
        local take = math.min(remaining, lot.quantity or 1)
        local cutShare = nil
        if explicitCutLeft ~= nil then
            if take >= remaining then
                cutShare = explicitCutLeft
                explicitCutLeft = 0
            else
                cutShare = math.floor(explicitCutLeft * (take / remaining) + 0.5)
                explicitCutLeft = math.max(0, explicitCutLeft - cutShare)
            end
        end

        local ok, info = ns.RecordSale(lot.lotKey, take, unitSalePriceCopper, {
            source = opts.source or "ah",
            directTrade = opts.directTrade,
            explicitAHCut = cutShare,
            skipRefresh = true,
        })
        if ok and info then
            totalSold = totalSold + info.qty
            totalProfit = totalProfit + info.saleProfit
            if info.archived then
                archivedCount = archivedCount + 1
            end
            remaining = remaining - info.qty
        end
    end

    if totalSold > 0 then
        ns.RecordPortfolioSnapshot(time())
        ns.NotifyDataChanged()
        return true, {
            qty = totalSold,
            saleProfit = totalProfit,
            archived = archivedCount > 0,
            archivedCount = archivedCount,
        }
    end
    return false, "No remaining quantity to sell."
end

function ns.RemoveSoldHistory(index, restoreQty)
    local profile = ns.GetProfile()
    local rec = profile.soldHistory and profile.soldHistory[index]
    if not rec then
        return false
    end

    -- Subtract removed sale's realized amounts so deleting/undoing a sale fixes Realized P&L & daily buckets cleanly
    profile.realizedCash = (profile.realizedCash or 0) - (rec.realizedProceeds or 0)
    profile.realizedCost = (profile.realizedCost or 0) - (rec.realizedCost or 0)
    profile.realizedProfit = (profile.realizedProfit or 0) - (rec.realizedProfit or 0)

    if profile.dailyRealized and rec.closedAt then
        local dayStart = math.floor(rec.closedAt / 86400) * 86400
        local b = profile.dailyRealized[dayStart]
        if b then
            b.profit = b.profit - (rec.realizedProfit or 0)
            b.cost = b.cost - (rec.realizedCost or 0)
            b.proceeds = b.proceeds - (rec.realizedProceeds or 0)
            b.count = (b.count or 1) - 1
            if b.byItem then
                local iName = rec.name or ("Item #" .. tostring(rec.itemID or 0))
                local it = b.byItem[iName]
                if it then
                    it.qty = math.max(0, (it.qty or 0) - (rec.totalSoldQty or 0))
                    it.profit = (it.profit or 0) - (rec.realizedProfit or 0)
                    if it.qty <= 0 then b.byItem[iName] = nil end
                end
            end
            if b.count <= 0 then
                profile.dailyRealized[dayStart] = nil
            end
        end
    end

    local existingLot = rec.lotKey and profile.investments[rec.lotKey]
    if existingLot then
        existingLot.realizedProfit = (existingLot.realizedProfit or 0) - (rec.realizedProfit or 0)
        existingLot.realizedProceeds = (existingLot.realizedProceeds or 0) - (rec.realizedProceeds or 0)
        existingLot.realizedCost = (existingLot.realizedCost or 0) - (rec.realizedCost or 0)
        existingLot.totalSoldQty = math.max(0, (existingLot.totalSoldQty or 0) - (rec.totalSoldQty or 0))
        if restoreQty then
            existingLot.quantity = (existingLot.quantity or 0) + (rec.totalSoldQty or 0)
            existingLot.listingFee = (existingLot.listingFee or 0) + (rec.allocatedFee or 0)
        end
    elseif restoreQty and rec.itemID and (rec.totalSoldQty or 0) > 0 then
        -- Lot had closed to 0; reopen it with the restored quantity, buy price, and allocated fee
        local lotKey = rec.lotKey or NextLotKey(profile)
        local now = time()
        local marketPrice = ns.GetAuctionatorPrice(rec.itemID, rec.link)
        local reopened = {
            lotKey = lotKey,
            itemID = rec.itemID,
            name = rec.name or ("Item #" .. tostring(rec.itemID)),
            link = rec.link,
            icon = rec.icon or 134400,
            quantity = rec.totalSoldQty,
            purchasePrice = rec.avgBuyPrice or 0,
            listingFee = rec.allocatedFee or 0,
            manualOverride = false,
            purchasedAt = rec.purchasedAt or now,
            addedBy = rec.addedBy,
            addedByClass = rec.addedByClass,
            history = {},
        }
        AppendHistoryPoint(reopened.history, marketPrice or reopened.purchasePrice, now)
        profile.investments[lotKey] = reopened
    end

    table.remove(profile.soldHistory, index)
    ns.RecordPortfolioSnapshot(time())
    ns.NotifyDataChanged()
    return true
end

--- Returns tooltip data for a tracked item, always computing Break-Even including the 5% AH cut.
function ns.GetTooltipSummary(itemID)
    local combined = ns.GetCombinedItemMetrics(itemID)
    if not combined or combined.totalQty <= 0 then
        return nil
    end
    local totalCost = combined.totalPurchase + combined.totalListingFee
    local unitCost = totalCost / combined.totalQty
    local breakEven5Pct = math.ceil(unitCost / 0.95)
    return {
        totalQty = combined.totalQty,
        lotCount = combined.lotCount,
        avgBuyUnit = combined.avgBuyUnit,
        breakEven5Pct = breakEven5Pct,
        totalNetProfit = combined.totalNetProfit,
        roiPct = combined.roiPct,
    }
end

--- Filters graph history points by timeframe ("24h", "7d", "30d", "1y", "all").
function ns.FilterPointsByTimeframe(points, timeframe)
    if not points or #points <= 1 or not timeframe or timeframe == "all" then
        return points
    end
    local seconds = nil
    if timeframe == "24h" then
        seconds = 86400
    elseif timeframe == "7d" then
        seconds = 7 * 86400
    elseif timeframe == "30d" then
        seconds = 30 * 86400
    elseif timeframe == "1y" then
        seconds = 365 * 86400
    end
    if not seconds then
        return points
    end

    local cutoff = time() - seconds
    local filtered = {}
    local lastBefore = nil
    for _, pt in ipairs(points) do
        if pt.t >= cutoff then
            table.insert(filtered, pt)
        else
            lastBefore = pt
        end
    end
    if #filtered == 0 then
        return { points[#points] }
    end
    if #filtered == 1 and lastBefore then
        table.insert(filtered, 1, lastBefore)
    end
    return filtered
end

local function ExtractTopSellers(byItemMap, limit)
    if not byItemMap then return nil end
    local list = {}
    for _, it in pairs(byItemMap) do
        if (it.qty or 0) > 0 then
            table.insert(list, { name = it.name, qty = it.qty, profit = it.profit or 0 })
        end
    end
    if #list == 0 then return nil end
    table.sort(list, function(a, b)
        local aa, ab = math.abs(a.profit), math.abs(b.profit)
        if aa ~= ab then return aa > ab end
        return a.qty > b.qty
    end)
    local out = {}
    for i = 1, math.min(limit or 3, #list) do
        out[i] = list[i]
    end
    return out
end

--- Builds a cost-weighted Cumulative Realized ROI % curve for the given timeframe.
--- Uses detailed per-trade points for 24h/7d, and lightweight daily rollup buckets for 1M/1Y/All
--- so even tens of thousands of historical sales render in <1 ms with <=365 points.
function ns.BuildRealizedROISeries(timeframe)
    local profile = ns.GetProfile()

    local seconds = nil
    if timeframe == "24h" then
        seconds = 86400
    elseif timeframe == "7d" then
        seconds = 7 * 86400
    elseif timeframe == "30d" then
        seconds = 30 * 86400
    elseif timeframe == "1y" then
        seconds = 365 * 86400
    end
    local cutoff = seconds and (time() - seconds) or 0

    local useDailyRollup = (timeframe == "30d" or timeframe == "1y" or timeframe == "all" or not timeframe)
    if useDailyRollup and profile.dailyRealized then
        local buckets = {}
        local cutoffDay = seconds and (math.floor(cutoff / 86400) * 86400) or 0
        for _, b in pairs(profile.dailyRealized) do
            if (b.count or 0) > 0 and (b.t or 0) >= cutoffDay then
                table.insert(buckets, b)
            end
        end
        if #buckets > 0 then
            table.sort(buckets, function(a, b) return a.t < b.t end)
            local points = {}
            local firstTs = buckets[1].t
            local anchorTs = (seconds and cutoffDay < firstTs) and cutoffDay or (firstTs - 86400)
            table.insert(points, {
                t = anchorTs,
                value = 0,
                cumProfit = 0,
                cumCost = 0,
                isBaseline = true,
            })

            local cumProfit, cumCost = 0, 0
            for _, b in ipairs(buckets) do
                cumProfit = cumProfit + (b.profit or 0)
                cumCost = cumCost + (b.cost or 0)
                local roiPct = cumCost > 0 and ((cumProfit / cumCost) * 100) or 0
                table.insert(points, {
                    t = b.t,
                    value = roiPct,
                    cumProfit = cumProfit,
                    cumCost = cumCost,
                    dayCount = b.count or 1,
                    tradeProfit = b.profit or 0,
                    topSellers = ExtractTopSellers(b.byItem, 3),
                    isDailyBucket = true,
                })
            end
            return points
        end
    end

    local sold = profile.soldHistory or {}
    if #sold == 0 then
        return {}
    end

    local inWindow = {}
    for _, rec in ipairs(sold) do
        local ts = rec.closedAt or 0
        if ts >= cutoff then
            table.insert(inWindow, rec)
        end
    end
    if #inWindow == 0 then
        return {}
    end

    table.sort(inWindow, function(a, b)
        return (a.closedAt or 0) < (b.closedAt or 0)
    end)

    -- Merge clustered sales (e.g. looting multiple AH mails at once) into clean time buckets
    -- 24h -> 1-hour buckets; 7d -> 6-hour buckets (eliminates vertical zigzags on same X pixel)
    local bucketSize = (timeframe == "24h") and 3600 or 21600
    local bucketMap = {}
    local bucketList = {}
    for _, rec in ipairs(inWindow) do
        local ts = rec.closedAt or time()
        local bKey = math.floor(ts / bucketSize) * bucketSize
        local b = bucketMap[bKey]
        if not b then
            b = {
                t = ts,
                bucketStart = bKey,
                profit = 0,
                cost = 0,
                count = 0,
                byItem = {},
                lastName = rec.name,
                lastQty = rec.totalSoldQty,
            }
            bucketMap[bKey] = b
            table.insert(bucketList, b)
        end
        b.t = math.max(b.t, ts)
        b.profit = b.profit + (rec.realizedProfit or 0)
        b.cost = b.cost + (rec.realizedCost or 0)
        b.count = b.count + 1
        b.lastName = rec.name
        b.lastQty = rec.totalSoldQty
        local iName = rec.name or ("Item #" .. tostring(rec.itemID or 0))
        local it = b.byItem[iName]
        if not it then
            it = { name = iName, qty = 0, profit = 0 }
            b.byItem[iName] = it
        end
        it.qty = it.qty + (rec.totalSoldQty or 0)
        it.profit = it.profit + (rec.realizedProfit or 0)
    end
    table.sort(bucketList, function(a, b) return a.bucketStart < b.bucketStart end)

    local points = {}
    local firstTs = bucketList[1].t
    local anchorTs = (seconds and cutoff < firstTs) and cutoff or (firstTs - bucketSize)
    table.insert(points, {
        t = anchorTs,
        value = 0,
        cumProfit = 0,
        cumCost = 0,
        isBaseline = true,
    })

    local cumProfit = 0
    local cumCost = 0
    for _, b in ipairs(bucketList) do
        cumProfit = cumProfit + b.profit
        cumCost = cumCost + b.cost
        local roiPct = cumCost > 0 and ((cumProfit / cumCost) * 100) or 0
        table.insert(points, {
            t = b.t,
            value = roiPct,
            cumProfit = cumProfit,
            cumCost = cumCost,
            tradeName = (b.count == 1) and b.lastName or nil,
            tradeQty = (b.count == 1) and b.lastQty or nil,
            dayCount = b.count,
            tradeProfit = b.profit,
            topSellers = (b.count > 1) and ExtractTopSellers(b.byItem, 3) or nil,
            isMergedBucket = (b.count > 1),
        })
    end

    return points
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

--- Computes combined weighted-average metrics across ALL open lots of `itemID` (for folded dropdown view).
function ns.GetCombinedItemMetrics(itemID)
    local lots = ns.GetLotsByItemID(itemID)
    if #lots == 0 then
        return nil
    end

    local totalQty = 0
    local totalPurchase = 0
    local totalListingFee = 0
    local totalMarket = 0
    local totalAHCut = 0
    local totalNetProfit = 0
    local totalRealized = 0
    local totalSoldQty = 0
    local currentUnit = 0
    local mergedHistoryMap = {}

    for _, inv in ipairs(lots) do
        local qty = inv.quantity or 1
        local uPrice, mTotal, pTotal, lFee, cut, nProfit = ns.GetInvestmentMetrics(inv)
        currentUnit = uPrice
        totalQty = totalQty + qty
        totalPurchase = totalPurchase + pTotal
        totalListingFee = totalListingFee + lFee
        totalMarket = totalMarket + mTotal
        totalAHCut = totalAHCut + cut
        totalNetProfit = totalNetProfit + nProfit
        totalRealized = totalRealized + (inv.realizedProfit or 0)
        totalSoldQty = totalSoldQty + (inv.totalSoldQty or 0)

        for _, pt in ipairs(inv.history or {}) do
            local bucket = math.floor(pt.t / 600) * 600
            if not mergedHistoryMap[bucket] or pt.t > mergedHistoryMap[bucket].t then
                mergedHistoryMap[bucket] = { t = pt.t, value = pt.price }
            end
        end
    end

    local historyPoints = {}
    for _, pt in pairs(mergedHistoryMap) do
        table.insert(historyPoints, pt)
    end
    table.sort(historyPoints, function(a, b) return a.t < b.t end)

    local avgBuyUnit = totalQty > 0 and math.floor((totalPurchase / totalQty) + 0.5) or 0
    local feePerUnit = totalQty > 0 and math.floor((totalListingFee / totalQty) + 0.5) or 0
    local totalCost = totalPurchase + totalListingFee
    local roiPct = totalCost > 0 and ((totalNetProfit / totalCost) * 100) or 0
    local breakEvenUnit = totalQty > 0 and (totalCost / totalQty) or avgBuyUnit
    if ns.IsAHCutEnabled() then
        breakEvenUnit = math.floor((breakEvenUnit / 0.95) + 0.5)
    else
        breakEvenUnit = math.floor(breakEvenUnit + 0.5)
    end

    return {
        itemID = itemID,
        name = lots[1].name,
        link = lots[1].link,
        icon = lots[1].icon,
        lotCount = #lots,
        lots = lots,
        totalQty = totalQty,
        currentUnit = currentUnit,
        avgBuyUnit = avgBuyUnit,
        totalPurchase = totalPurchase,
        totalListingFee = totalListingFee,
        feePerUnit = feePerUnit,
        totalMarket = totalMarket,
        totalAHCut = totalAHCut,
        totalNetProfit = totalNetProfit,
        roiPct = roiPct,
        breakEvenUnit = breakEvenUnit,
        totalRealized = totalRealized,
        totalSoldQty = totalSoldQty,
        historyPoints = historyPoints,
    }
end

function ns.RemoveInvestment(lotKey)
    local profile = ns.GetProfile()
    if profile.investments[lotKey] then
        profile.investments[lotKey] = nil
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

--- Adds an item to the Watchlist (price scan tracking only; no buy price/qty, does not affect Portfolio P&L).
function ns.AddWatchlistItem(itemID, itemLink)
    itemID = tonumber(itemID)
    if not itemID then
        return false, "Invalid item ID."
    end

    local profile = ns.GetProfile()
    local name, fetchedLink, _, icon = ns.GetItemInfoSafe(itemID)
    local resolvedLink = itemLink or fetchedLink
    local marketPrice = ns.GetAuctionatorPrice(itemID, resolvedLink)
    local charName, charClass = ns.GetCurrentCharacterInfo()
    local now = time()

    local existing = profile.watchlist[itemID]
    if existing then
        if name and not name:match("^Item #") then existing.name = name end
        if resolvedLink then existing.link = resolvedLink end
        if icon then existing.icon = icon end
        if marketPrice and marketPrice > 0 then
            AppendHistoryPoint(existing.history, marketPrice, now)
        end
    else
        local entry = {
            itemID = itemID,
            name = name,
            link = resolvedLink,
            icon = icon,
            addedAt = now,
            addedBy = charName,
            addedByClass = charClass,
            history = {},
        }
        if marketPrice and marketPrice > 0 then
            AppendHistoryPoint(entry.history, marketPrice, now)
        end
        profile.watchlist[itemID] = entry
    end

    ns.NotifyDataChanged()
    return true, itemID
end

function ns.RemoveWatchlistItem(itemID)
    itemID = tonumber(itemID)
    local profile = ns.GetProfile()
    if itemID and profile.watchlist[itemID] then
        profile.watchlist[itemID] = nil
        ns.NotifyDataChanged()
        return true
    end
    return false
end

function ns.GetWatchlistPrice(w)
    if not w then return nil end
    local localScanTime = (ForeverInvestDB and ForeverInvestDB.lastScanTime) or 0
    local currentUnit = ns.GetAuctionatorPrice(w.itemID, w.link)
    if w.guildPrice and w.guildPrice > 0 and (w.guildPriceTime or 0) > localScanTime then
        currentUnit = w.guildPrice
    end
    if not currentUnit and w.history and #w.history > 0 then
        currentUnit = w.history[#w.history].price
    end
    return currentUnit
end

--- Resolves the freshest unit price for a crafting material entry.
local function GetMatUnitPrice(mat)
    if not mat or not mat.itemID then return nil end
    local localScanTime = (ForeverInvestDB and ForeverInvestDB.lastScanTime) or 0
    local price = ns.GetAuctionatorPrice(mat.itemID, mat.link)
    if mat.guildPrice and mat.guildPrice > 0 and (mat.guildPriceTime or 0) > localScanTime then
        price = mat.guildPrice
    end
    return price
end

--- Computes current crafting cost for a Watchlist item with `trackMats` enabled.
--- Returns: craftUnitCost (copper or nil), totalMatCost, missingCount, breakdown[]
function ns.GetWatchlistCraftCost(w)
    if not w or not w.mats or #w.mats == 0 then
        return nil, 0, 0, {}
    end
    local total = 0
    local missing = 0
    local breakdown = {}
    for _, mat in ipairs(w.mats) do
        local qty = math.max(1, math.floor(tonumber(mat.qty) or 1))
        local unit = GetMatUnitPrice(mat)
        local lineCost = (unit and unit > 0) and math.floor(unit * qty + 0.5) or nil
        if lineCost then
            total = total + lineCost
        else
            missing = missing + 1
        end
        table.insert(breakdown, {
            itemID = mat.itemID,
            name = mat.name or ("Item #" .. tostring(mat.itemID)),
            link = mat.link,
            icon = mat.icon or 134400,
            qty = qty,
            unitPrice = unit,
            lineCost = lineCost,
        })
    end
    if total <= 0 then
        return nil, 0, missing, breakdown
    end
    local yieldQty = math.max(1, math.floor(tonumber(w.craftYield) or 1))
    local craftUnitCost = math.floor((total / yieldQty) + 0.5)
    return craftUnitCost, total, missing, breakdown
end

--- Records a craft-cost history point on a Watchlist item if it has valid mat prices.
function ns.RecordWatchlistCraftSnapshot(w, now)
    if not w or not w.trackMats or not w.mats or #w.mats == 0 then
        return false
    end
    local craftUnit = ns.GetWatchlistCraftCost(w)
    if craftUnit and craftUnit > 0 then
        w.craftHistory = w.craftHistory or {}
        AppendHistoryPoint(w.craftHistory, craftUnit, now or time())
        return true
    end
    return false
end

--- Looks up a crafting recipe for `itemID`.
--- Priority 1: Account-wide learned `ForeverInvestDB.recipeCache` (captures WoW Forever custom/patched recipes).
--- Priority 2: Built-in WoW Forever 1.60.1 table (`ns.BuiltinRecipes`).
function ns.GetRecipeForItem(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end

    local cached = ForeverInvestDB and ForeverInvestDB.recipeCache and ForeverInvestDB.recipeCache[itemID]
    if cached and cached.r and #cached.r > 0 then
        local mats = {}
        for _, pair in ipairs(cached.r) do
            table.insert(mats, { itemID = pair[1], qty = pair[2] or 1 })
        end
        return { yield = math.max(1, tonumber(cached.y) or 1), mats = mats, source = "cache" }
    end

    local builtin = ns.BuiltinRecipes and ns.BuiltinRecipes[itemID]
    if builtin and builtin[2] and #builtin[2] > 0 then
        local mats = {}
        for _, pair in ipairs(builtin[2]) do
            table.insert(mats, { itemID = pair[1], qty = pair[2] or 1 })
        end
        return { yield = math.max(1, tonumber(builtin[1]) or 1), mats = mats, source = "builtin" }
    end

    return nil
end

--- Returns true if `itemID` is a known craftable item (in account cache or built-in Forever 1.60.1 table).
function ns.HasRecipeForItem(itemID)
    return ns.GetRecipeForItem(itemID) ~= nil
end

--- Passively caches all recipes from the currently open Profession window into account-wide `ForeverInvestDB.recipeCache`.
function ns.CacheOpenTradeSkillRecipes()
    if not ForeverInvestDB then return 0 end
    ForeverInvestDB.recipeCache = ForeverInvestDB.recipeCache or {}
    local learned = 0

    if type(GetNumTradeSkills) == "function" and type(GetTradeSkillItemLink) == "function" then
        local numSkills = GetNumTradeSkills() or 0
        for i = 1, numSkills do
            local itemLink = GetTradeSkillItemLink(i)
            local outID = itemLink and ns.ExtractItemID(itemLink) or nil
            if outID then
                local numReagents = (type(GetTradeSkillNumReagents) == "function" and GetTradeSkillNumReagents(i)) or 0
                if numReagents > 0 then
                    local reagents = {}
                    for r = 1, numReagents do
                        local rLink = type(GetTradeSkillReagentItemLink) == "function" and GetTradeSkillReagentItemLink(i, r) or nil
                        local rID = rLink and ns.ExtractItemID(rLink) or nil
                        local _, _, rCount = nil, nil, 1
                        if type(GetTradeSkillReagentInfo) == "function" then
                            _, _, rCount = GetTradeSkillReagentInfo(i, r)
                        end
                        if rID then
                            table.insert(reagents, { rID, math.max(1, math.floor(tonumber(rCount) or 1)) })
                        end
                    end
                    if #reagents > 0 then
                        local yieldQty = 1
                        if type(GetTradeSkillNumMade) == "function" then
                            local minM, maxM = GetTradeSkillNumMade(i)
                            if minM and minM > 0 then
                                yieldQty = math.max(1, math.floor(((minM + (maxM or minM)) / 2) + 0.5))
                            end
                        end
                        ForeverInvestDB.recipeCache[outID] = { y = yieldQty, r = reagents }
                        learned = learned + 1
                    end
                end
            end
        end
    elseif C_TradeSkillUI and type(C_TradeSkillUI.GetAllRecipeIDs) == "function"
        and type(C_TradeSkillUI.GetRecipeSchematic) == "function" then
        local recipeIDs = C_TradeSkillUI.GetAllRecipeIDs() or {}
        for _, recipeID in ipairs(recipeIDs) do
            local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
            if schematic and schematic.outputItemID and schematic.reagentSlotSchematics then
                local reagents = {}
                for _, slot in ipairs(schematic.reagentSlotSchematics) do
                    if slot.required ~= false and slot.reagents and slot.reagents[1] and slot.reagents[1].itemID then
                        table.insert(reagents, { slot.reagents[1].itemID, math.max(1, math.floor(tonumber(slot.quantityRequired) or 1)) })
                    end
                end
                if #reagents > 0 then
                    local yieldQty = 1
                    if schematic.quantityMin and schematic.quantityMin > 0 then
                        yieldQty = math.max(1, math.floor(((schematic.quantityMin + (schematic.quantityMax or schematic.quantityMin)) / 2) + 0.5))
                    end
                    ForeverInvestDB.recipeCache[schematic.outputItemID] = { y = yieldQty, r = reagents }
                    learned = learned + 1
                end
            end
        end
    end

    return learned
end

--- Builds an Auctionator Shopping List import string for a Watchlist item's crafting mats.
--- Format: `ListName^"Mat 1"^"Mat 2"^...`
function ns.ExportWatchlistShoppingList(watchItemID)
    watchItemID = tonumber(watchItemID)
    local profile = ns.GetProfile()
    local w = watchItemID and profile.watchlist[watchItemID]
    if not w or not w.mats or #w.mats == 0 then
        return nil, "No crafting mats configured for this item."
    end

    local listName = (w.name or ("Item #" .. tostring(w.itemID))) .. " Mats"
    local terms = {}
    local rawNames = {}
    local seen = {}
    for _, mat in ipairs(w.mats) do
        local name = mat.name
        if (not name or name:match("^Item #")) and mat.itemID then
            local fetched = ns.GetItemInfoSafe(mat.itemID)
            if fetched and not fetched:match("^Item #") then
                name = fetched
                mat.name = fetched
            end
        end
        if name and not name:match("^Item #") and not seen[name] then
            seen[name] = true
            table.insert(rawNames, name)
            table.insert(terms, '"' .. name .. '"')
        end
    end

    if #terms == 0 then
        return nil, "No resolved material names available yet."
    end

    local exportStr = listName .. "^" .. table.concat(terms, "^")
    return exportStr, listName, rawNames
end

--- Opt-in toggle for tracking crafting materials on a Watchlist item.
--- Automatically populates reagents from the account cache or built-in Forever 1.60.1 table if empty.
function ns.SetWatchlistTrackMats(itemID, enabled)
    itemID = tonumber(itemID)
    local profile = ns.GetProfile()
    local w = itemID and profile.watchlist[itemID]
    if not w then
        return false
    end
    w.trackMats = (enabled == true)
    w.mats = w.mats or {}
    w.craftHistory = w.craftHistory or {}
    w.craftYield = math.max(1, math.floor(tonumber(w.craftYield) or 1))
    if w.trackMats then
        if #w.mats == 0 then
            local rec = ns.GetRecipeForItem(itemID)
            if rec and rec.mats and #rec.mats > 0 then
                w.craftYield = rec.yield or 1
                for _, m in ipairs(rec.mats) do
                    local mName, mLink, _, mIcon = ns.GetItemInfoSafe(m.itemID)
                    table.insert(w.mats, {
                        itemID = m.itemID,
                        name = mName,
                        link = mLink,
                        icon = mIcon,
                        qty = m.qty or 1,
                    })
                end
            end
        end
        ns.RecordWatchlistCraftSnapshot(w, time())
    end
    ns.NotifyDataChanged()
    return true
end

--- Sets the crafted output yield per recipe craft (default 1).
function ns.SetWatchlistCraftYield(watchItemID, yieldQty)
    watchItemID = tonumber(watchItemID)
    local profile = ns.GetProfile()
    local w = watchItemID and profile.watchlist[watchItemID]
    if not w then
        return false
    end
    w.craftYield = math.max(1, math.floor(tonumber(yieldQty) or 1))
    if w.trackMats then
        ns.RecordWatchlistCraftSnapshot(w, time())
    end
    ns.NotifyDataChanged()
    return true
end

--- Adds or updates a crafting material on a Watchlist item.
function ns.AddWatchlistMat(watchItemID, matItemID, qty, matLink)
    watchItemID = tonumber(watchItemID)
    matItemID = tonumber(matItemID)
    qty = math.max(1, math.floor(tonumber(qty) or 1))
    if not watchItemID or not matItemID then
        return false, "Invalid item ID."
    end

    local profile = ns.GetProfile()
    local w = profile.watchlist[watchItemID]
    if not w then
        return false, "Watchlist item not found."
    end

    local name, fetchedLink, _, icon = ns.GetItemInfoSafe(matItemID)
    local resolvedLink = matLink or fetchedLink
    w.mats = w.mats or {}
    w.craftHistory = w.craftHistory or {}

    local updated = false
    for _, mat in ipairs(w.mats) do
        if mat.itemID == matItemID then
            mat.qty = qty
            if name and not name:match("^Item #") then mat.name = name end
            if resolvedLink then mat.link = resolvedLink end
            if icon then mat.icon = icon end
            updated = true
            break
        end
    end
    if not updated then
        table.insert(w.mats, {
            itemID = matItemID,
            name = name,
            link = resolvedLink,
            icon = icon,
            qty = qty,
        })
    end

    w.trackMats = true
    ns.RecordWatchlistCraftSnapshot(w, time())
    ns.NotifyDataChanged()
    return true
end

--- Removes a crafting material from a Watchlist item.
function ns.RemoveWatchlistMat(watchItemID, matItemID)
    watchItemID = tonumber(watchItemID)
    matItemID = tonumber(matItemID)
    local profile = ns.GetProfile()
    local w = watchItemID and profile.watchlist[watchItemID]
    if not w or not w.mats then
        return false
    end
    for i = #w.mats, 1, -1 do
        if w.mats[i].itemID == matItemID then
            table.remove(w.mats, i)
            if w.trackMats then
                ns.RecordWatchlistCraftSnapshot(w, time())
            end
            ns.NotifyDataChanged()
            return true
        end
    end
    return false
end

--- Auto-imports recipe reagents & craft yield from the currently open Profession / TradeSkill window.
--- Supports both Classic/Forever TradeSkill API and Modern C_TradeSkillUI.
function ns.ImportRecipeFromTradeSkill(watchItemID)
    watchItemID = tonumber(watchItemID)
    local profile = ns.GetProfile()
    local w = watchItemID and profile.watchlist[watchItemID]
    if not w then
        return false, "Watchlist item not found."
    end

    local importedMats = nil
    local importedYield = 1

    -- 1. Classic / Forever TradeSkill API
    if type(GetNumTradeSkills) == "function" and type(GetTradeSkillItemLink) == "function" then
        local numSkills = GetNumTradeSkills() or 0
        for i = 1, numSkills do
            local itemLink = GetTradeSkillItemLink(i)
            local outID = itemLink and ns.ExtractItemID(itemLink) or nil
            if outID == watchItemID then
                local numReagents = (type(GetTradeSkillNumReagents) == "function" and GetTradeSkillNumReagents(i)) or 0
                if numReagents > 0 then
                    importedMats = {}
                    for r = 1, numReagents do
                        local rLink = type(GetTradeSkillReagentItemLink) == "function" and GetTradeSkillReagentItemLink(i, r) or nil
                        local rID = rLink and ns.ExtractItemID(rLink) or nil
                        local rName, rTex, rCount = nil, nil, 1
                        if type(GetTradeSkillReagentInfo) == "function" then
                            rName, rTex, rCount = GetTradeSkillReagentInfo(i, r)
                        end
                        if rID then
                            local fetchedName, fetchedLink, _, fetchedIcon = ns.GetItemInfoSafe(rID)
                            table.insert(importedMats, {
                                itemID = rID,
                                name = (fetchedName and not fetchedName:match("^Item #")) and fetchedName or (rName or ("Item #" .. rID)),
                                link = rLink or fetchedLink,
                                icon = fetchedIcon or rTex or 134400,
                                qty = math.max(1, math.floor(tonumber(rCount) or 1)),
                            })
                        end
                    end
                    if type(GetTradeSkillNumMade) == "function" then
                        local minMade, maxMade = GetTradeSkillNumMade(i)
                        if minMade and minMade > 0 then
                            importedYield = math.max(1, math.floor(((minMade + (maxMade or minMade)) / 2) + 0.5))
                        end
                    end
                    break
                end
            end
        end
    end

    -- 2. Modern C_TradeSkillUI fallback
    if not importedMats and C_TradeSkillUI and type(C_TradeSkillUI.GetAllRecipeIDs) == "function"
        and type(C_TradeSkillUI.GetRecipeSchematic) == "function" then
        local recipeIDs = C_TradeSkillUI.GetAllRecipeIDs() or {}
        for _, recipeID in ipairs(recipeIDs) do
            local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
            if schematic and schematic.outputItemID == watchItemID and schematic.reagentSlotSchematics then
                importedMats = {}
                for _, slot in ipairs(schematic.reagentSlotSchematics) do
                    if slot.required ~= false and slot.reagents and slot.reagents[1] and slot.reagents[1].itemID then
                        local rID = slot.reagents[1].itemID
                        local fetchedName, fetchedLink, _, fetchedIcon = ns.GetItemInfoSafe(rID)
                        table.insert(importedMats, {
                            itemID = rID,
                            name = fetchedName,
                            link = fetchedLink,
                            icon = fetchedIcon or 134400,
                            qty = math.max(1, math.floor(tonumber(slot.quantityRequired) or 1)),
                        })
                    end
                end
                if schematic.quantityMin and schematic.quantityMin > 0 then
                    importedYield = math.max(1, math.floor(((schematic.quantityMin + (schematic.quantityMax or schematic.quantityMin)) / 2) + 0.5))
                end
                break
            end
        end
    end

    if not importedMats or #importedMats == 0 then
        return false, "Recipe not found in open Profession window. Open the matching profession (or add mats manually)."
    end

    w.mats = importedMats
    w.craftYield = importedYield
    w.trackMats = true
    w.craftHistory = w.craftHistory or {}
    ns.RecordWatchlistCraftSnapshot(w, time())
    ns.NotifyDataChanged()
    return true, #importedMats, importedYield
end

--- Applies a guild-synced price snapshot across ALL open lots, watchlist items, AND tracked watchlist mats of `itemID`.
function ns.ApplyExternalPrice(itemID, priceCopper, scanTime)
    if not priceCopper or priceCopper <= 0 then
        return false
    end

    local profile = ns.GetProfile()
    local lots = ns.GetLotsByItemID(itemID)
    local watch = profile.watchlist[itemID]

    scanTime = tonumber(scanTime) or time()
    local updatedAny = false
    for _, inv in ipairs(lots) do
        local lastPoint = inv.history and inv.history[#inv.history]
        if not lastPoint or scanTime >= lastPoint.t then
            inv.guildPrice = math.floor(priceCopper + 0.5)
            inv.guildPriceTime = scanTime
            AppendHistoryPoint(inv.history, inv.guildPrice, scanTime)
            updatedAny = true
        end
    end
    if watch then
        local lastPoint = watch.history and watch.history[#watch.history]
        if not lastPoint or scanTime >= lastPoint.t then
            watch.guildPrice = math.floor(priceCopper + 0.5)
            watch.guildPriceTime = scanTime
            AppendHistoryPoint(watch.history, watch.guildPrice, scanTime)
            updatedAny = true
        end
    end
    for _, w in pairs(profile.watchlist) do
        if w.trackMats and w.mats then
            local matUpdated = false
            for _, mat in ipairs(w.mats) do
                if mat.itemID == itemID and (not mat.guildPriceTime or scanTime >= mat.guildPriceTime) then
                    mat.guildPrice = math.floor(priceCopper + 0.5)
                    mat.guildPriceTime = scanTime
                    matUpdated = true
                    updatedAny = true
                end
            end
            if matUpdated then
                ns.RecordWatchlistCraftSnapshot(w, scanTime)
            end
        end
    end
    return updatedAny
end

--- Refreshes all tracked lots, watchlist items, and watchlist crafting mats from Auctionator's latest scan data.
function ns.RefreshAllPrices()
    local profile = ns.GetProfile()
    local now = time()
    local updated = 0

    local function RefreshEntry(itemID, entry)
        local name, link, _, icon = ns.GetItemInfoSafe(itemID)
        if name and not name:match("^Item #") then entry.name = name end
        if link then entry.link = link end
        if icon then entry.icon = icon end

        local price = ns.GetAuctionatorPrice(itemID, entry.link)
        if price and price > 0 then
            AppendHistoryPoint(entry.history, price, now)
            updated = updated + 1
        end
    end

    for _, inv in pairs(profile.investments) do
        RefreshEntry(inv.itemID, inv)
    end
    for itemID, w in pairs(profile.watchlist) do
        RefreshEntry(itemID, w)
        if w.trackMats and w.mats and #w.mats > 0 then
            for _, mat in ipairs(w.mats) do
                if mat.itemID then
                    local mName, mLink, _, mIcon = ns.GetItemInfoSafe(mat.itemID)
                    if mName and not mName:match("^Item #") then mat.name = mName end
                    if mLink then mat.link = mLink end
                    if mIcon then mat.icon = mIcon end
                end
            end
            ns.RecordWatchlistCraftSnapshot(w, now)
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
pcall(initFrame.RegisterEvent, initFrame, "TRADE_SKILL_SHOW")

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
            ns.WarmItemSearchIndex()
        end)
        if ok then
            auctionatorHooked = true
        end
    end
end

initFrame:SetScript("OnEvent", function(self, event, arg1, arg2)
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
        C_Timer.After(3, function()
            ns.WarmItemSearchIndex()
        end)
    elseif event == "TRADE_SKILL_SHOW" then
        C_Timer.After(0.2, function()
            ns.CacheOpenTradeSkillRecipes()
        end)
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        local itemID = arg1
        ns.OnSearchItemInfoReceived(itemID, arg2)
        local profile = ForeverInvestDB and ForeverInvestDB.profiles and ns.GetProfile()
        local lots = profile and ns.GetLotsByItemID(itemID) or {}
        local watch = profile and profile.watchlist[itemID]
        if #lots > 0 or watch then
            local name, link, _, icon = ns.GetItemInfoSafe(itemID)
            for _, inv in ipairs(lots) do
                if name and not name:match("^Item #") then inv.name = name end
                if link then inv.link = link end
                if icon then inv.icon = icon end
            end
            if watch then
                if name and not name:match("^Item #") then watch.name = name end
                if link then watch.link = link end
                if icon then watch.icon = icon end
            end
            ns.NotifyDataChanged()
        end
    end
end)
