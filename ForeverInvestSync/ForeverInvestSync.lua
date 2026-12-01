local addonName = ...

--------------------------------------------------------------------------------
-- ForeverInvestSync — Ultra-Lightweight Zero-UI Guild Sync Responder
-- Answers on-request price syncs from guildmates running ForeverInvest using
-- your local Auctionator scan data. Automatically pauses during combat and
-- yields if the full ForeverInvest add-on is already loaded.
--------------------------------------------------------------------------------

local PREFIX = "FInvSync"
local CALLER_ID = "ForeverInvestSync"
local MAX_PAYLOAD = 215
local CHUNK_DELAY = 0.15

local auctionatorHooked = false

local function NowServerTime()
    return (GetServerTime and GetServerTime()) or time()
end

local function IsFullAddonLoaded()
    if C_AddOns and C_AddOns.IsAddOnLoaded then
        return C_AddOns.IsAddOnLoaded("ForeverInvest")
    elseif IsAddOnLoaded then
        return IsAddOnLoaded("ForeverInvest")
    end
    return false
end

local function IsAuctionatorAvailable()
    return Auctionator
        and Auctionator.API
        and Auctionator.API.v1
        and type(Auctionator.API.v1.GetAuctionPriceByItemID) == "function"
end

local function GetAuctionatorPrice(itemID)
    if not IsAuctionatorAvailable() then
        return nil
    end
    local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, CALLER_ID, itemID)
    if ok and price and price > 0 then
        return price
    end
    return nil
end

local function GetLocalScanTime()
    local tracked = (ForeverInvestSyncDB and ForeverInvestSyncDB.lastScanTime) or 0
    local aucLast = (type(AUCTIONATOR_LAST_SCAN_TIME) == "number" and AUCTIONATOR_LAST_SCAN_TIME) or 0
    return math.max(tracked, aucLast)
end

local function SendAddonMsg(channel, msg, target)
    if C_ChatInfo and C_ChatInfo.SendAddonMessage then
        return C_ChatInfo.SendAddonMessage(PREFIX, msg, channel, target)
    elseif SendAddonMessage then
        return SendAddonMessage(PREFIX, msg, channel, target)
    end
end

local function IsSamePlayer(sender)
    local myName = UnitName("player")
    if not myName or not sender then return false end
    local short = sender:match("^([^%-]+)") or sender
    return short:lower() == myName:lower()
end

local function SendChunked(target, header, items)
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
            SendAddonMsg("WHISPER", chunk, target)
        else
            C_Timer.After((idx - 1) * CHUNK_DELAY, function()
                SendAddonMsg("WHISPER", chunk, target)
            end)
        end
    end
end

local function CanRespond()
    if IsFullAddonLoaded() then
        return false
    end
    if ForeverInvestSyncDB and ForeverInvestSyncDB.enabled == false then
        return false
    end
    if InCombatLockdown and InCombatLockdown() then
        return false
    end
    return IsAuctionatorAvailable()
end

local function TryHookAuctionator()
    if auctionatorHooked then
        return
    end
    if Auctionator and Auctionator.API and Auctionator.API.v1
        and type(Auctionator.API.v1.RegisterForDBUpdate) == "function" then
        local ok = pcall(Auctionator.API.v1.RegisterForDBUpdate, CALLER_ID, function()
            if ForeverInvestSyncDB then
                ForeverInvestSyncDB.lastScanTime = NowServerTime()
            end
        end)
        if ok then
            auctionatorHooked = true
        end
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("CHAT_MSG_ADDON")

frame:SetScript("OnEvent", function(_, event, arg1, arg2, _, arg4)
    if event == "ADDON_LOADED" then
        if arg1 == addonName then
            ForeverInvestSyncDB = ForeverInvestSyncDB or {
                enabled = true,
                lastScanTime = 0,
            }
            if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
                C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
            elseif RegisterAddonMessagePrefix then
                RegisterAddonMessagePrefix(PREFIX)
            end
            TryHookAuctionator()
        elseif arg1 == "Auctionator" then
            TryHookAuctionator()
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        TryHookAuctionator()
    elseif event == "CHAT_MSG_ADDON" then
        local prefix, message, sender = arg1, arg2, arg4
        if prefix ~= PREFIX or not message or IsSamePlayer(sender) or not CanRespond() then
            return
        end

        local msgType = message:sub(1, 2)
        if msgType == "P:" then
            local reqID = message:match("^P:([^:]+):")
            if reqID then
                local localScan = GetLocalScanTime()
                SendAddonMsg("WHISPER", string.format("O:%s:%d", reqID, localScan), sender)
            end
        elseif msgType == "Q:" then
            local reqID, idList = message:match("^Q:([^:]+):(.+)$")
            if not reqID then return end

            local pairsOut = {}
            for idStr in string.gmatch(idList or "", "(%d+)") do
                local itemID = tonumber(idStr)
                if itemID then
                    local price = GetAuctionatorPrice(itemID)
                    if price then
                        table.insert(pairsOut, string.format("%d=%d", itemID, math.floor(price + 0.5)))
                    end
                end
            end

            if #pairsOut > 0 then
                local scanTs = GetLocalScanTime()
                if scanTs <= 0 then
                    scanTs = NowServerTime()
                end
                local header = string.format("R:%s:%d:", reqID, scanTs)
                SendChunked(sender, header, pairsOut)
            end
        end
    end
end)

SLASH_FOREVERINVESTSYNC1 = "/fisync"
SlashCmdList["FOREVERINVESTSYNC"] = function(msg)
    local cmd = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if cmd == "on" then
        ForeverInvestSyncDB.enabled = true
        print("|cff4fd1c5[ForeverInvestSync]|r Guild sync responder |cff3ddc84enabled|r.")
    elseif cmd == "off" then
        ForeverInvestSyncDB.enabled = false
        print("|cff4fd1c5[ForeverInvestSync]|r Guild sync responder |cfff05c5cdisabled|r.")
    else
        local state = (ForeverInvestSyncDB and ForeverInvestSyncDB.enabled ~= false) and "|cff3ddc84ON|r" or "|cfff05c5cOFF|r"
        local aucState = IsAuctionatorAvailable() and "|cff3ddc84Connected|r" or "|cfff05c5cNot Found|r"
        local localScan = GetLocalScanTime()
        local scanStr = localScan > 0 and date("%Y-%m-%d %H:%M", localScan) or "Using existing Auctionator DB"
        print(string.format(
            "|cff4fd1c5[ForeverInvestSync]|r Status: %s | Auctionator: %s | Last scan: %s (use '/fisync on' or '/fisync off')",
            state,
            aucState,
            scanStr
        ))
    end
end
