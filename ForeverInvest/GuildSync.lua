local _, ns = ...

--------------------------------------------------------------------------------
-- Stutter-Free On-Request Guild AH Scan Sync
-- Protocol prefix: "FInvSync" (shared with ForeverInvestSync companion addon)
--   1. Requester -> GUILD:   "P:<reqID>:<minScanTime>"
--   2. Responders -> GUILD/WHISPER: "O:<reqID>:<localScanTime>" (skipped if in combat)
--   3. Requester -> WHISPER (best responder only): "Q:<reqID>:<id1,id2,...>"
--   4. Responder -> WHISPER: "R:<reqID>:<scanTime>:<id1=price1,id2=price2,...>"
--------------------------------------------------------------------------------

local PREFIX = "FInvSync"
local MAX_PAYLOAD = 215
local CHUNK_DELAY = 0.15
local PING_WINDOW = 1.5
local SYNC_COOLDOWN = 10

local lastRequestAt = 0
local reqCounter = 0
local activeReq = nil

local function NowServerTime()
    return (GetServerTime and GetServerTime()) or time()
end

local function SendAddonMsg(channel, msg, target)
    if C_ChatInfo and C_ChatInfo.SendAddonMessage then
        return C_ChatInfo.SendAddonMessage(PREFIX, msg, channel, target)
    elseif SendAddonMessage then
        return SendAddonMessage(PREFIX, msg, channel, target)
    end
end

local function NormalizeShortName(fullName)
    if not fullName then return "Unknown" end
    return fullName:match("^([^%-]+)") or fullName
end

local function IsSamePlayer(sender)
    local myName = UnitName("player")
    if not myName or not sender then return false end
    return NormalizeShortName(sender):lower() == myName:lower()
end

local function GetLocalScanTime()
    local tracked = (ForeverInvestDB and ForeverInvestDB.lastScanTime) or 0
    local aucLast = (type(AUCTIONATOR_LAST_SCAN_TIME) == "number" and AUCTIONATOR_LAST_SCAN_TIME) or 0
    return math.max(tracked, aucLast)
end

local function SendChunked(channel, target, header, items)
    local chunks = {}
    local current = header
    local hasItems = false

    for _, token in ipairs(items) do
        local sep = hasItems and "," or ""
        if (#current + #sep + #token) > MAX_PAYLOAD and hasItems then
            table.insert(chunks, current)
            current = header .. token
            hasItems = true
        else
            current = current .. sep .. token
            hasItems = true
        end
    end
    if hasItems then
        table.insert(chunks, current)
    end

    for idx, chunk in ipairs(chunks) do
        if idx == 1 then
            SendAddonMsg(channel, chunk, target)
        else
            C_Timer.After((idx - 1) * CHUNK_DELAY, function()
                SendAddonMsg(channel, chunk, target)
            end)
        end
    end
end

--------------------------------------------------------------------------------
-- Responder Side (answering guildmates' requests)
--------------------------------------------------------------------------------

local function HandlePing(sender, reqID)
    if InCombatLockdown and InCombatLockdown() then
        return
    end
    if ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.allowGuildSyncReply == false then
        return
    end
    if not ns.IsAuctionatorAvailable() then
        return
    end

    -- Always answer with our best known scan time (even 0 if Auctionator has data from before install)
    -- so the requester can pick the freshest responder without clock-skew or missing-timestamp failures.
    local localScan = GetLocalScanTime()
    SendAddonMsg("WHISPER", string.format("O:%s:%d", reqID, localScan), sender)
end

local function HandleQuery(sender, reqID, idListStr)
    if InCombatLockdown and InCombatLockdown() then
        return
    end
    if ForeverInvestDB and ForeverInvestDB.settings and ForeverInvestDB.settings.allowGuildSyncReply == false then
        return
    end
    if not ns.IsAuctionatorAvailable() then
        return
    end

    local pairsOut = {}
    for idStr in string.gmatch(idListStr or "", "(%d+)") do
        local itemID = tonumber(idStr)
        if itemID then
            local price = ns.GetAuctionatorPrice(itemID)
            if price and price > 0 then
                table.insert(pairsOut, string.format("%d=%d", itemID, math.floor(price + 0.5)))
            end
        end
    end

    if #pairsOut == 0 then
        return
    end

    local scanTs = GetLocalScanTime()
    if scanTs <= 0 then
        scanTs = NowServerTime()
    end
    local header = string.format("R:%s:%d:", reqID, scanTs)
    SendChunked("WHISPER", sender, header, pairsOut)
end

--------------------------------------------------------------------------------
-- Requester Side (asking guild & debounced merge)
--------------------------------------------------------------------------------

local function ScheduleDebouncedFinish(req)
    if req.debounceTimer and req.debounceTimer.Cancel then
        req.debounceTimer:Cancel()
    end
    req.debounceTimer = C_Timer.NewTimer(0.6, function()
        if activeReq ~= req then return end
        ns.RecordPortfolioSnapshot(NowServerTime())
        ns.NotifyDataChanged()
        print(string.format(
            "|cff4fd1c5[ForeverInvest]|r Guild sync complete: updated %d item(s) from %s.",
            req.receivedCount,
            NormalizeShortName(req.senderName)
        ))
        activeReq = nil
    end)
end

local function HandlePong(sender, reqID, responderScanTime)
    if not activeReq or activeReq.id ~= reqID or activeReq.dispatched then
        return
    end
    local ts = tonumber(responderScanTime) or 0
    activeReq.responderCount = activeReq.responderCount + 1
    if not activeReq.bestSender or ts > (activeReq.bestTime or -1) then
        activeReq.bestTime = ts
        activeReq.bestSender = sender
    end
end

local function HandleReply(sender, reqID, scanTimeStr, payload)
    if not activeReq or activeReq.id ~= reqID then
        return
    end
    local scanTime = tonumber(scanTimeStr) or NowServerTime()
    if scanTime <= 0 then
        scanTime = NowServerTime()
    end
    local updated = 0

    for idStr, priceStr in string.gmatch(payload or "", "(%d+)=(%d+)") do
        local itemID = tonumber(idStr)
        local price = tonumber(priceStr)
        if itemID and price and price > 0 then
            if ns.ApplyExternalPrice and ns.ApplyExternalPrice(itemID, price, scanTime) then
                updated = updated + 1
            end
        end
    end

    if updated > 0 then
        activeReq.receivedCount = activeReq.receivedCount + updated
        activeReq.senderName = sender
        ScheduleDebouncedFinish(activeReq)
    end
end

--- Starts an on-request guild sync for the player's tracked investments.
function ns.RequestGuildSync()
    if not IsInGuild or not IsInGuild() then
        return false, "You are not in a guild."
    end

    local now = GetTime()
    if (now - lastRequestAt) < SYNC_COOLDOWN then
        local remaining = math.ceil(SYNC_COOLDOWN - (now - lastRequestAt))
        return false, string.format("Please wait %ds before requesting another guild sync.", remaining)
    end

    local profile = ns.GetProfile()
    local itemIDs = {}
    local seenIDs = {}
    for _, inv in pairs(profile.investments) do
        local id = inv.itemID
        if id and not seenIDs[id] then
            seenIDs[id] = true
            table.insert(itemIDs, tostring(id))
        end
    end
    for itemID, w in pairs(profile.watchlist) do
        if itemID and not seenIDs[itemID] then
            seenIDs[itemID] = true
            table.insert(itemIDs, tostring(itemID))
        end
        if w and w.trackMats and w.mats then
            for _, mat in ipairs(w.mats) do
                if mat.itemID and not seenIDs[mat.itemID] then
                    seenIDs[mat.itemID] = true
                    table.insert(itemIDs, tostring(mat.itemID))
                end
            end
        end
    end
    if #itemIDs == 0 then
        return false, "No tracked investments to sync."
    end

    lastRequestAt = now
    reqCounter = reqCounter + 1
    local reqID = tostring(reqCounter)
    local localScan = GetLocalScanTime()

    local req = {
        id = reqID,
        dispatched = false,
        bestSender = nil,
        bestTime = -1,
        responderCount = 0,
        receivedCount = 0,
        senderName = nil,
        debounceTimer = nil,
    }
    activeReq = req

    -- Step 1: Broadcast lightweight ping to guild
    SendAddonMsg("GUILD", string.format("P:%s:%d", reqID, localScan))

    -- Step 2: After short handshake window, query ONLY the single guildmate with the newest scan
    C_Timer.After(PING_WINDOW, function()
        if activeReq ~= req then return end
        req.dispatched = true

        if not req.bestSender then
            print("|cff4fd1c5[ForeverInvest]|r No online guildmates with ForeverInvest / ForeverInvestSync responded.")
            activeReq = nil
            return
        end

        print(string.format(
            "|cff4fd1c5[ForeverInvest]|r Found %d guild responder(s); pulling prices from %s...",
            req.responderCount,
            NormalizeShortName(req.bestSender)
        ))

        local header = string.format("Q:%s:", reqID)
        SendChunked("WHISPER", req.bestSender, header, itemIDs)

        -- Safety timeout if responder has none of your tracked items or goes offline
        C_Timer.After(10, function()
            if activeReq == req then
                if req.receivedCount == 0 then
                    print(string.format(
                        "|cff4fd1c5[ForeverInvest]|r %s had no newer prices for your tracked items.",
                        NormalizeShortName(req.bestSender)
                    ))
                end
                activeReq = nil
            end
        end)
    end)

    return true, #itemIDs
end

--------------------------------------------------------------------------------
-- Init & Event Listener
--------------------------------------------------------------------------------

function ns.InitGuildSync()
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
        C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
    elseif RegisterAddonMessagePrefix then
        RegisterAddonMessagePrefix(PREFIX)
    end

    local frame = CreateFrame("Frame")
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:SetScript("OnEvent", function(_, _, prefix, message, _, sender)
        if prefix ~= PREFIX or not message or IsSamePlayer(sender) then
            return
        end

        local msgType = message:sub(1, 2)
        if msgType == "P:" then
            local reqID = message:match("^P:([^:]+):")
            if reqID then
                HandlePing(sender, reqID)
            end
        elseif msgType == "O:" then
            local reqID, scanTime = message:match("^O:([^:]+):(%d+)$")
            if reqID then
                HandlePong(sender, reqID, scanTime)
            end
        elseif msgType == "Q:" then
            local reqID, idList = message:match("^Q:([^:]+):(.+)$")
            if reqID then
                HandleQuery(sender, reqID, idList)
            end
        elseif msgType == "R:" then
            local reqID, scanTime, payload = message:match("^R:([^:]+):(%d+):(.+)$")
            if reqID then
                HandleReply(sender, reqID, scanTime, payload)
            end
        end
    end)
end
