local _, ns = ...
local transport, Codec = ns.Transport, ns.Codec
local secret, safeCall, clean = ns.IsSecret, ns.SafeCall, ns.Label
local say, payload = ns.Say, ns.ItemPayload
local itemLink, display = ns.ItemLink, ns.DisplayItem
local PREFIX, WIRE = "CCL4", "I4:"
local db, clubID, prefixResult, lastSend
local roster, peers, pending, buckets = {}, {}, {}, {}
local sent, received, ignored, failed = 0, 0, 0, 0
local probed, selfID = {}, nil
local scan
local function locked()
    return (InCombatLockdown and InCombatLockdown()) or (C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown())
end

local function clubs()
    local list = {}
    for _, c in ipairs(safeCall(C_Club.GetSubscribedClubs) or {}) do
        if not secret(c.clubType) and c.clubType == Enum.ClubType.BattleNet then
            list[#list + 1] = c
        end
    end
    return list
end

local function refresh()
    local currentRoster = {}
    if clubID then
        local own = safeCall(C_Club.GetMemberInfoForSelf, clubID)
        for _, memberID in ipairs(safeCall(C_Club.GetClubMembers, clubID) or {}) do
            local member = safeCall(C_Club.GetMemberInfo, clubID, memberID)
            local account = member and member.bnetAccountId
            if not secret(account) and type(account) == "number" and account > 0 then
                local accountInfo = safeCall(C_BattleNet.GetAccountInfoByID, account)
                local game = accountInfo and accountInfo.gameAccountInfo
                if game
                    and not secret(game.gameAccountID) and not secret(game.isOnline)
                    and not secret(game.clientProgram) and not secret(game.wowProjectID)
                    and type(game.gameAccountID) == "number" and game.gameAccountID > 0
                    and game.isOnline and game.clientProgram == "WoW" and game.wowProjectID == WOW_PROJECT_ID
                then
                    local isSelf = member.isSelf == true or (own and own.memberId == memberID)
                    if isSelf then
                        selfID = game.gameAccountID
                    end
                    currentRoster[game.gameAccountID] = {name = clean(game.characterName), account = account, self = isSelf or game.gameAccountID == selfID}
                end
            end
        end
    end
    for id, p in pairs(peers) do
        if not currentRoster[id] or currentRoster[id].account ~= p.account or GetTime() - p.time > 600 then
            peers[id] = nil
        end
    end
    for id, p in pairs(pending) do
        if not currentRoster[id] or currentRoster[id].account ~= p.account or GetTime() - p.time > 30 then
            pending[id] = nil
        end
    end
    for id, p in pairs(probed) do
        if not currentRoster[id] or currentRoster[id].account ~= p.account then
            probed[id] = nil
        end
    end
    roster = currentRoster
    return currentRoster
end

local function ready()
    if not db or not db.enabled or locked() then
        say("Disabled or messaging locked.")
        return false
    end
    if prefixResult ~= 0 and prefixResult ~= 1 and prefixResult ~= true then
        say("Prefix registration unavailable.")
        return false
    end
    return true
end

local function send(id, data, quiet)
    local r = safeCall(C_BattleNet.SendGameData, id, PREFIX, data)
    if r == 0 then
        sent = sent + 1
        return true
    end
    failed = failed + 1
    if not quiet then
        say("Send to " .. id .. " returned " .. tostring(r))
    end
    return false
end

local function rate()
    local t = GetTime()
    if lastSend and t - lastSend < 3 then
        say("Wait 3 seconds between sends.")
        return false
    end
    lastSend = t
    return true
end

local function scope()
    return clubID and tostring(clubID) .. ":" or ""
end

local function connect(id, quiet)
    local m = roster[id]
    if not m or m.self then
        return false
    end
    local now = GetTime()
    probed[id] = {time = now, account = m.account}
    pending[id] = {time = now, account = m.account}
    if not send(id, "H4:" .. scope(), quiet) then
        pending[id] = nil
        return false
    end
    return true
end
scan = function()
    if not db or not db.enabled or not clubID or locked() or not db.discovery then
        return
    end
    if prefixResult ~= 0 and prefixResult ~= 1 and prefixResult ~= true then
        return
    end
    refresh()
    local candidates = {}
    local now = GetTime()
    for id, m in pairs(roster) do
        if not m.self and not pending[id] and (not probed[id] or now - probed[id].time >= 180) then
            candidates[#candidates + 1] = id
        end
    end
    -- Probe new sessions first, then the sessions that have waited longest.
    table.sort(candidates, function(a, b)
        local first = probed[a] and probed[a].time or - 1
        local second = probed[b] and probed[b].time or - 1
        if first == second then
            return a < b
        end
        return first < second
    end)
    for i = 1, math.min(5, #candidates) do
        connect(candidates[i], true)
    end
end
local inlineState, receiveState = "idle", "idle"
local inlineSent, inlineSeen, inlineMatched = 0, 0, 0
local function share(p, inline)
    if (not inline and not Codec.Valid(p)) or not ready() then
        return
    end
    if not clubID then
        say("Select a community in Community Chat Links settings.")
        return
    end
    refresh()
    local targets = {}
    for id in pairs(peers) do
        if roster[id] and not roster[id].self then
            targets[#targets + 1] = id
        end
    end
    table.sort(targets)
    if #targets > 5 then
        say("More than five peers ready; sharing paused in this prototype.")
        return
    end
    if inline then
        if #targets == 0 or not rate() then
            return
        end
        local selected = {}
        for _, id in ipairs(targets) do
            selected[id] = roster[id].account
        end
        return selected
    end
    if #targets == 0 then
        display("Local preview", p)
        say("No ready peers. Check Connected players on both clients. Nothing sent.")
        return
    end
    if not rate() then
        return
    end
    display("You shared", p)
    local queued = 0
    for _, id in ipairs(targets) do
        if send(id, WIRE .. scope() .. p) then
            queued = queued + 1
        end
    end
    say("Queued " .. queued .. "/" .. #targets .. " (not delivery confirmation).")
end

local function selectClub(c)
    clubID = c and c.clubId or nil
    db.clubID = clubID
    ns.Cache.Select(clubID)
    roster = {}
    peers = {}
    pending = {}
    buckets = {}
    probed = {}
    selfID = nil
    if clubID then
        refresh()
    end
end

function transport.PrepareDraft(club, text, draft)
    if not db or not db.enabled or club ~= clubID or locked() or text:find("|K", 1, true) then
        return
    end
    local p = payload(text:match("|Hitem:[^|]+|h.-|h") or "")
    local native = text:match("|H([^:|]+):") and Codec.ValidNativeDraft(text)
    if not p and not native then
        return
    end
    -- Preserve Blizzard's original send path. No text rewriting or protected API calls.
    local targets = share(p, true)
    inlineState = targets and "no unambiguous draft" or "no eligible peers or cooldown"
    if targets and draft and draft.text then
        inlineState = "waiting for own message ID"
        draft.targets = targets
        local encoded = Codec.Encode(text)
        if not Codec.HasToken(text) and not encoded:find("[|%c]") and #encoded <= 704 then
            draft.template = encoded
        elseif native then
            draft.template, draft.native = text, true
        else
            draft.targets = nil
            inlineState = "draft exceeds exact-format limits or contains unsupported markup"
        end
    end
end

function transport.SendConfirmed(club, stream, id, pending)
    if pending.targets and pending.template and club == clubID and not locked() then
        -- The server assigns the row ID after Enter. Each fragment carries that
        -- ID so the receiver can reassemble concurrent sends in the right row.
        local head = ("%s:%s:%.0f:%.0f:"):format(club, stream, id.epoch, id.position)
        local packets = {}
        local count = math.ceil(#pending.template / 176)
        for i = 1, count do
            local part = pending.template:sub((i - 1) * 176 + 1, i * 176)
            packets[i] = ("%s:%s%d:%d:"):format(pending.native and "G5" or "T5", head, i, count) .. part
        end
        for peer, account in pairs(pending.targets) do
            if peers[peer] and peers[peer].account == account then
                local queued = true
                for _, packet in ipairs(packets) do
                    if #packet > 250 or not send(peer, packet, true) then
                        queued = false
                        break
                    end
                end
                if queued then
                    inlineSent = inlineSent + 1
                end
                inlineState = queued and "queued" or "send failed"
            end
        end
    end
end

local assemblies = {}
function transport.Receive(prefix, msg, channel, id)
    if not db or not db.enabled or locked() or secret(prefix) or secret(msg) or secret(channel) or secret(id) then
        return
    end
    if prefix ~= PREFIX or channel ~= "WHISPER" or type(id) ~= "number" or type(msg) ~= "string" then
        return
    end
    local native = msg:sub(1, 3) == "G5:"
    local template = native or msg:sub(1, 3) == "T5:"
    local inline = template or msg:sub(1, 3) == "R4:"
    if inline then
        inlineSeen = inlineSeen + 1
        receiveState = "no selected club"
    end
    if not clubID then
        return
    end
    refresh()
    local member = roster[id]
    if not member or member.self then
        if inline then
            receiveState = "sender missing from peer roster"
        end
        ignored = ignored + 1
        return
    end
    -- Capability advertisements use the existing handshake. Only upgraded
    -- ready peers exchange requests; the old live formats are unchanged.
    if msg == "CC1:" .. scope() then
        if peers[id] then peers[id].cache = true end
        return
    end
    if msg:match("^C[QD]1:") then
        if peers[id] and peers[id].cache then
            ns.Cache.Receive(clubID, id, member.account, msg, send)
        end
        return
    end
    local now = GetTime()
    local b = buckets[id]
    if not b or now - b.t >= 10 then
        b = {t = now, n = 0}
        buckets[id] = b
    end
    if b.n >= (template and 18 or 5) then
        if inline then
            receiveState = "rate limited"
        end
        ignored = ignored + 1
        return
    end
    b.n = b.n + 1
    if inline and not peers[id] then
        receiveState = "peer handshake missing"
    end
    if msg == "H4:" .. scope() then
        -- Selecting a club opts into handshakes from its online roster only.
        peers[id] = {time = now, account = member.account, cache = peers[id] and peers[id].cache}
        send(id, "A4:" .. scope(), true)
        send(id, "CC1:" .. scope(), true)
    elseif msg == "A4:" .. scope() and pending[id] then
        pending[id] = nil
        peers[id] = {time = now, account = member.account, cache = peers[id] and peers[id].cache}
        send(id, "CC1:" .. scope(), true)
    elseif peers[id] and template then
        local c, s, e, pos, index, count, part = msg:match("^[TG]5:(%d+):(%d+):(%d+):(%d+):([1-4]):([1-4]):(.+)$")
        if not c
            or tonumber(c) ~= clubID
            or #s > 10
            or #e > 16
            or #pos > 16
            or #part > 176
            or part:find("%c")
            or (not native and part:find("|", 1, true))
        then
            receiveState = "invalid template packet"
            return
        end
        index, count = tonumber(index), tonumber(count)
        if index > count then
            return
        end
        local key = table.concat({msg:sub(1, 2), id, member.account, c, s, e, pos}, ":")
        for k, assembly in pairs(assemblies) do
            if now >= assembly.untilTime then
                assemblies[k] = nil
            end
        end
        local a = assemblies[key] or {parts = {}, count = count, untilTime = now + 10}
        assemblies[key] = a
        if a.count ~= count then
            return
        end
        a.parts[index] = part
        for i = 1, count do
            if not a.parts[i] then
                receiveState = "waiting for template parts"
                return
            end
        end
        assemblies[key] = nil
        local encoded = table.concat(a.parts)
        if native and not Codec.ValidNativeDraft(encoded) then
            receiveState = "unsupported native link"
            return
        end
        local selected = clubID
        local function render()
            if native then
                return encoded, true
            end
            local ready = true
            local body, links = Codec.Decode(encoded, function(payload)
                local link, resolved = itemLink(payload)
                if not resolved then
                    ready = false
                end
                return link
            end)
            return body, ready and links > 0 and not Codec.HasToken(body)
        end
        receiveState = "waiting for visible row"
        ns.ShowPeerItem(selected, tonumber(s), {epoch = tonumber(e), position = tonumber(pos)}, member.account,
            true, render, function()
                return db.enabled and clubID == selected
            end, function(result)
                receiveState = result
                if result == "inline row matched" then
                    inlineMatched = inlineMatched + 1
                    local mid = {epoch=tonumber(e), position=tonumber(pos)}
                    local message = safeCall(C_Club.GetMessageInfo, selected, tonumber(s), mid)
                    ns.Cache.Save(selected, tonumber(s), mid, message, (render()))
                end
            end)
    -- Older peers can still send a single item with the R4 row format.
    elseif peers[id] and msg:sub(1, 3) == "R4:" then
        local c, s, e, pos, only, p = msg:match("^R4:(%d+):(%d+):(%d+):(%d+):([01]):(.+)$")
        if not c
            or tonumber(c) ~= clubID
            or #s > 10
            or #e > 16
            or #pos > 16
            or tonumber(pos) > 9007199254740991
            or not Codec.Valid(p)
        then
            receiveState = "invalid packet or wrong club"
            ignored = ignored + 1
            return
        end
        local selected = clubID
        receiveState = "waiting for visible row"
        ns.ShowPeerItem(selected, tonumber(s), {epoch = tonumber(e), position = tonumber(pos)}, member.account,
            only == "1", function()
                return itemLink(p)
            end, function()
                return db.enabled and clubID == selected
            end, function(result)
                receiveState = result
                if result == "inline row matched" then
                    inlineMatched = inlineMatched + 1
                    if only == "1" then
                        local mid = {epoch=tonumber(e), position=tonumber(pos)}
                        local message = safeCall(C_Club.GetMessageInfo, selected, tonumber(s), mid)
                        ns.Cache.Save(selected, tonumber(s), mid, message, (itemLink(p)))
                    end
                end
            end)
    elseif msg:sub(1, #WIRE + #scope()) == WIRE .. scope() and peers[id] then
        local p = msg:sub(#WIRE + #scope() + 1)
        if Codec.Valid(p) then
            received = received + 1
            display(member.name, p)
        else
            ignored = ignored + 1
        end
    else
        ignored = ignored + 1
    end
end

function transport.Start(settings)
    db = settings
    prefixResult = safeCall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
    local function restore()
        if not db.enabled or not db.clubID or clubID then
            return
        end
        for _, c in ipairs(clubs()) do
            if c.clubId == db.clubID then
                selectClub(c)
                return
            end
        end
    end
    restore()
    if C_Timer and C_Timer.NewTicker then
        C_Timer.NewTicker(2, function()
            if db.enabled and clubID and not locked() then
                ns.Cache.Pump(clubID, peers, send)
            end
        end)
        C_Timer.NewTicker(60, function()
            restore()
            scan()
        end)
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(5, function()
            restore()
            scan()
        end)
    end
end

ns.Clubs = clubs

function ns.Selection()
    return db and db.clubID
end

function ns.SelectCommunity(c)
    if c then
        db.enabled, db.discovery = true, true
    end
    selectClub(c)
    scan()
end

function ns.Players()
    local names = {}
    for id, member in pairs(roster) do
        if not member.self then
            local status = peers[id] and "Ready" or pending[id] and "Connecting" or "Online"
            names[#names + 1] = member.name .. " — " .. status
        end
    end
    table.sort(names)
    return #names > 0 and table.concat(names, "\n") or "No online peers found."
end

function ns.RefreshPeers()
    refresh()
    scan()
end

function ns.ShareItem(text)
    local item = payload(text)
    if item then
        share(item)
    else
        say("Shift-click an item or enter its item ID.")
    end
end

function transport.Diagnostics()
    return ("prefix=%s | queued=%d received=%d ignored=%d failed=%d | inline sent=%d (%s), received=%d (%s), matched=%d"):format(
        tostring(prefixResult), sent, received, ignored, failed, inlineSent, inlineState,
        inlineSeen, receiveState, inlineMatched)
end
