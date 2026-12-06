local addonName, ns = ...
local Codec = ns.Codec
local frame = CreateFrame("Frame")
local db
local autoHook = false
local transport = {}
ns.Transport = transport

local function say(s)
    print("|cff66ccffCCL:|r " .. s)
end

local function secret(v)
    return type(issecretvalue) == "function" and issecretvalue(v)
end

local function clean(v)
    return not secret(v) and type(v) == "string" and not v:find("|K", 1, true) and (v:gsub("[|%c%[%]]", "")) or "Unknown"
end

local function safeCall(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, r = pcall(fn, ...)
    if ok and not secret(r) then
        return r
    end
end

ns.IsSecret = secret
ns.SafeCall = safeCall
ns.Label = clean
ns.Say = say

local function payload(text)
    if secret(text) or type(text) ~= "string" then
        return
    end
    local p = text:match("|Hitem:([^|]+)|h") or text:match("^item:(.+)$") or text
    if Codec.Valid(p) then
        return p
    end
end

local function itemLink(p)
    if not Codec.Valid(p) then
        return
    end
    local getter = C_Item and C_Item.GetItemInfo or GetItemInfo
    local name, link
    if getter then
        local ok, n, l = pcall(getter, "item:" .. p)
        if ok and not secret(n) and not secret(l) then
            name, link = n, l
        end
    end
    local id = tonumber(p:match("^%d+"))
    if type(name) ~= "string" or name == "" then
        name = safeCall(getter, id)
    end
    local resolved = type(name) == "string" and name ~= ""
    if not resolved then
        name = "Item #" .. id
        if C_Item then
            safeCall(C_Item.RequestLoadItemDataByID, id)
        end
    end
    local color = type(link) == "string" and (link:match("^(|c%x%x%x%x%x%x%x%x)") or link:match("^(|cn[%w_]+:?)|H")) or "|cffffffff"
    return color .. "|Hitem:" .. p .. "|h[" .. clean(name) .. "]|h|r", resolved
end

function CommunityChatLinks_DecodeMessage(text)
    if not db or not db.enabled or secret(text) or type(text) ~= "string" then
        return text
    end
    if not Codec.HasToken(text) then
        return text
    end
    return (Codec.Decode(text, itemLink))
end

local function display(label, p, attempt)
    local link, resolved = itemLink(p)
    if not link then
        return
    end
    attempt = attempt or 0
    if not resolved and attempt < 4 and C_Timer and C_Timer.After then
        C_Timer.After(0.25 * 2 ^ attempt, function()
            display(label, p, attempt + 1)
        end)
        return
    end
    local text = "|cff66ccffCCL " .. label .. ":|r " .. link
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(text)
    else
        print(text)
    end
end

ns.ItemLink = itemLink
ns.ItemPayload = payload
ns.DisplayItem = display

-- Bind an outgoing linked draft to the server ID of our confirmed send.
local recentDrafts = {}
local replayedKeys = {}
local liveKeys = {}
local lastLiveResult = "waiting"
local function streamKey(club, stream)
    return tostring(club) .. ":" .. tostring(stream)
end

local function historyKey(stream, id)
    return ("%s:%.0f:%.0f"):format(stream, id.epoch, id.position)
end

local function recordOwnMessage(club, stream, id)
    if not db or not db.enabled then
        return
    end
    local key = streamKey(club, stream)
    local pending = recentDrafts[key]
    if not pending or GetTime() > pending.expires then
        return
    end
    local message = safeCall(C_Club.GetMessageInfo, club, stream, id)
    local author = message and not secret(message.author) and message.author
    if not author or secret(author.isSelf) or not author.isSelf then
        return
    end
    recentDrafts[key] = nil
    if not pending.text or secret(id) or secret(id.epoch) or secret(id.position) then
        return
    end
    if not db.linkHistory then
        db.linkHistory = {}
    end
    local rows = db.linkHistory
    rows[#rows + 1] = {key = historyKey(key, id), text = pending.text}
    if #rows > 256 then
        table.remove(rows, 1)
    end
    if C_Timer then
        ns.ShowPeerItem(club, stream, id, nil, true, function()
            return pending.text, true
        end,
            function()
                return db.enabled
            end)
    end
    ns.Cache.Save(club, stream, id, message, pending.text)
    transport.SendConfirmed(club, stream, id, pending)
    if Everchat_RefreshCommunityLink then
        local savedKey = rows[#rows].key
        C_Timer.After(0, function()
            if not liveKeys[savedKey] then
                lastLiveResult = "saved, no matching visible sender ID"
            end
            Everchat_RefreshCommunityLink(savedKey)
        end)
    end
end

function CommunityChatLinks_HistoryBody(club, stream, message)
    if not db or not db.enabled or not db.linkHistory then
        return
    end
    local author = message.author
    if secret(author) or not author or secret(author.isSelf) or not author.isSelf then
        return
    end
    if secret(message.edited) or message.edited then
        return
    end
    local key = historyKey(streamKey(club, stream), message.messageId)
    for i = #db.linkHistory, 1, - 1 do
        local row = db.linkHistory[i]
        if row.key == key then
            replayedKeys[key] = true
            return row.text
        end
    end
end

function CommunityChatLinks_LiveBody(text, expectedKey)
    if not db or not db.enabled or secret(text) then
        return text
    end
    local first = text:find("|HBNplayerCommunity:", 1, true) or text:find("|HplayerCommunity:", 1, true)
    if not first then
        return text
    end
    local headerEnd = text:find("|h", first, true)
    if not headerEnd then
        return text
    end
    local club, stream, epoch, position = text:sub(first, headerEnd - 1):match(":(%d+):(%d+):(%d+):(%d+)$")
    if not club then
        return text
    end
    local key = table.concat({club, stream, epoch, position}, ":")
    if expectedKey and expectedKey ~= key then
        return text
    end
    local id = {epoch = tonumber(epoch), position = tonumber(position)}
    for _, row in ipairs(db.linkHistory or {}) do
        if row.key == key then
            local info = safeCall(C_Club.GetMessageInfo, tonumber(club), tonumber(stream), id)
            if not info or secret(info.edited) or info.edited then
                return text
            end
            local body = info.content
            local prefix
            if not secret(body) and type(body) == "string" and body ~= "" and text:sub(- #body) == body then
                prefix = text:sub(1, #text - #body)
            else
                -- The visible row and history API may use different K-strings.
                -- The sender hyperlink already identifies this exact message.
                local labelEnd = text:find("|h", headerEnd + 2, true)
                if labelEnd then
                    local separator = text:sub(labelEnd + 2):match("^(|r:%s*)") or text:sub(labelEnd + 2):match("^(:%s*)")
                    if separator then
                        prefix = text:sub(1, labelEnd + 1) .. separator
                    end
                end
            end
            if not prefix then
                lastLiveResult = "sender matched, body boundary unknown"
                return text
            end
            liveKeys[key] = true
            lastLiveResult = "matched"
            return prefix .. row.text
        end
    end
    return text
end

local function captureOwnDraft(box)
    if not db or not db.enabled or not box or not box.GetText then
        return
    end
    local kind = box.GetChatType and box:GetChatType() or box:GetAttribute("chatType")
    if secret(kind) or kind ~= "CHANNEL" then
        return
    end
    local target = box.GetChannelTarget and box:GetChannelTarget() or box:GetAttribute("channelTarget")
    if secret(target) or not target then
        return
    end
    local _, name = GetChannelName(target)
    if secret(name) or type(name) ~= "string" then
        return
    end
    local club, stream = name:lower():match("^community:(%d+):(%d+)")
    if not club and ChatFrameUtil and ChatFrameUtil.GetCommunityAndStreamFromChannel then
        club, stream = ChatFrameUtil.GetCommunityAndStreamFromChannel(name)
    end
    if secret(club) or secret(stream) or not club or not stream then
        return
    end
    local draft = box:GetText()
    if secret(draft) or type(draft) ~= "string" then
        return
    end
    local text = CommunityChatLinks_DecodeMessage(draft)
    local linked = text:find("|H[^|]+|h.-|h")
    local key = streamKey(club, stream)
    local now = GetTime()
    local previous = recentDrafts[key]
    local ambiguous = previous and previous.expires >= now
    recentDrafts[key] = {expires = now + 5,
        text = linked and not ambiguous and not text:find("|K", 1, true) and text or nil}
    transport.PrepareDraft(tonumber(club), draft, recentDrafts[key])
end

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" and (...) == addonName then
        if type(CommunityChatLinksDB) ~= "table" then
            CommunityChatLinksDB = type(ForeverCommunityLinksDB) == "table" and ForeverCommunityLinksDB or {}
        end
        ForeverCommunityLinksDB = nil
        db = CommunityChatLinksDB
        if db.enabled == nil then
            db.enabled = true
        end
        if db.discovery == nil then
            db.discovery = true
        end
        -- Require a new selection before broadening an older sharing preference.
        if db.auto == false or db.exact == false then
            db.clubID = nil
        end
        db.auto, db.exact, db.autoPreferenceSet = nil, nil, nil
        ns.Cache.Start(db)
        ns.Cache.Select(db.enabled and db.clubID or nil)
    elseif event == "PLAYER_LOGIN" then
        transport.Start(db)
        frame:RegisterEvent("BN_CHAT_MSG_ADDON")
        frame:RegisterEvent("CLUB_MESSAGE_ADDED")
        if EventRegistry and type(EventRegistry.RegisterCallback) == "function" then
            autoHook = pcall(EventRegistry.RegisterCallback, EventRegistry, "ChatFrame.OnEditBoxPreSendText", function(_, box)
                pcall(captureOwnDraft, box)
            end, frame)
        end
    elseif event == "CLUB_MESSAGE_ADDED" then
        recordOwnMessage(...)
    elseif event == "BN_CHAT_MSG_ADDON" then
        transport.Receive(...)
    end
end)

function ns.Diagnostics()
    local function count(keys)
        local n = 0
        for _ in pairs(keys) do
            n = n + 1
        end
        return n
    end
    return ("Community Chat Links %s | club=%s hook=%s %s | saved=%d replayed=%d live=%d (%s)"):format(
        C_AddOns.GetAddOnMetadata(addonName, "Version"), tostring(db.clubID), tostring(autoHook),
        transport.Diagnostics(), #(db.linkHistory or {}), count(replayedKeys), count(liveKeys), lastLiveResult)
end

-- Older installations of Everchat and Community Chat History call these names.
ForeverCommunityLinks_LiveBody = CommunityChatLinks_LiveBody
ForeverCommunityLinks_DecodeMessage = CommunityChatLinks_DecodeMessage
ForeverCommunityLinks_HistoryBody = CommunityChatLinks_HistoryBody


-- History calls this only for a Blizzard history row it is about to restore.
function CommunityChatLinks_RestoredBody(club, stream, message)
    local own = CommunityChatLinks_HistoryBody(club, stream, message)
    if own then return own end
    return ns.Cache.RestoredBody(club, stream, message)
end
