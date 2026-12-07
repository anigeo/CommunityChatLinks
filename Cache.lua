local _, ns = ...
local Cache = {}
ns.Cache = Cache

local week, limit = 7 * 86400, 256
local rows, wanted, limits, activeClub
local clock = function() return GetServerTime and GetServerTime() or time() end

local function keyFor(stream, id)
    return ("%.0f:%.0f:%.0f"):format(stream, id.epoch, id.position)
end

local function parse(key)
    local stream, epoch, position = key:match("^(%d+):(%d+):(%d+)$")
    if not stream or #stream > 10 or #epoch > 16 or #position > 16 then return end
    local seconds = tonumber(epoch) / 1000000
    local now = clock()
    if seconds <= now - week or seconds > now + 60 then return end
    return tonumber(stream), {epoch = tonumber(epoch), position = tonumber(position)}
end

local function member(message)
    if not message or not canaccessvalue(message) or not canaccessvalue(message.edited) or message.edited
        or not canaccessvalue(message.destroyed) or message.destroyed then return end
    local author = message.author
    if not canaccessvalue(author) or not author or not canaccessvalue(author.memberId) then return end
    return author.memberId
end

local function messageFor(club, key)
    local stream, id = parse(key)
    if stream then return ns.SafeCall(C_Club.GetMessageInfo, club, stream, id) end
end

local function prune(entries)
    local keys = {}
    for key in pairs(entries) do
        local stream, id = parse(key)
        if stream then
            keys[#keys + 1] = {key=key, epoch=id.epoch, position=id.position}
        else
            entries[key] = nil
        end
    end
    if #keys <= limit then return end
    table.sort(keys, function(a,b)
        if a.epoch ~= b.epoch then return a.epoch < b.epoch end
        if a.position ~= b.position then return a.position < b.position end
        return a.key < b.key
    end)
    for i=1,#keys-limit do entries[keys[i].key] = nil end
end

function Cache.Start(db)
    if not db.peerCache then
        db.peerCache = {}
        -- Old local drafts lack a member ID. Confirm self against Blizzard
        -- when serving one, and count it toward the same per-community cap.
        for _, draft in ipairs(db.linkHistory or {}) do
            local club, key = draft.key:match("^(%d+):(.+)$")
            club = tonumber(club)
            if club and parse(key) and ns.Codec.ValidNativeDraft(draft.text) then
                local entries = db.peerCache[club] or {}
                entries[key] = {own=true, text=draft.text}
                db.peerCache[club] = entries
            end
        end
    end
    rows = db.peerCache
    for club, entries in pairs(rows) do
        prune(entries)
        if not next(entries) then rows[club] = nil end
    end
end

function Cache.Select(club)
    if wanted and activeClub == club then return end
    activeClub, wanted, limits = club, {}, {}
end

function Cache.Save(club, stream, id, message, text)
    if not rows or club ~= activeClub or not ns.Codec.ValidNativeDraft(text) then return end
    local author = member(message)
    local key = keyFor(stream, id)
    if not author or not parse(key) then return end
    rows[club] = rows[club] or {}
    rows[club][key] = {author=author, text=text}
    prune(rows[club])
    wanted[key] = nil
end

-- Called only for a row History has obtained from Blizzard.
function Cache.RestoredBody(club, stream, message)
    if club ~= activeClub or not rows then return end
    local author = member(message)
    if not author then return end
    local key = keyFor(stream, message.messageId)
    if not parse(key) then return end
    local row = rows[club] and rows[club][key]
    if row and row.author == author then return row.text end
    if not wanted[key] then
        wanted[key] = {author=author, tried={}}
        prune(wanted)
    end
end

-- One outstanding request per message. Timeouts allow another ready peer to
-- answer. A peer that missed a row can be tried later after learning it.
function Cache.Pump(club, peers, send)
    if not club or club ~= activeClub then return end
    local now = GetTime()
    local candidates = {}
    for key, request in pairs(wanted) do
        if not parse(key) then
            wanted[key] = nil
        elseif not request.untilTime or now >= request.untilTime then
            request.peer, request.parts = nil, nil
            candidates[#candidates+1] = {key=key, last=request.last or 0, epoch=tonumber(key:match("^%d+:(%d+):"))}
        end
    end
    table.sort(candidates, function(a,b)
        if a.last ~= b.last then return a.last < b.last end
        return a.epoch > b.epoch
    end)
    for _, candidate in ipairs(candidates) do
        local key = candidate.key
        local request = wanted[key]
        for peer, state in pairs(peers) do
            if state.cache and (request.tried[peer] or 0) <= now then
                request.last = now
                request.peer, request.account = peer, state.account
                request.untilTime, request.tried[peer] = now+5, now+300
                send(peer, "CQ1:"..club..":"..key, true)
                return
            end
        end
    end
end

local function cachedReply(club, key)
    local row = rows[club] and rows[club][key]
    if not row then return end
    local message = messageFor(club, key)
    local author = member(message)
    if row.own then
        if author and canaccessvalue(message.author.isSelf) and message.author.isSelf then
            return row.text, author
        end
    elseif not message or author == row.author then
        -- A relay may have closed the stream. Honor edits and deletions when
        -- a native record is available; the recipient checks its own copy too.
        return row.text, row.author
    end
end

function Cache.Receive(club, peer, account, msg, send)
    local kind, group, rest = msg:match("^(C[QD]1):(%d+):(.+)$")
    if not kind or tonumber(group) ~= club or club ~= activeClub or #msg > 250 then return end
    if kind == "CQ1" then
        if not parse(rest) then return end
        local now = GetTime()
        if now < (limits[peer] or 0) then return end
        limits[peer] = now + 1
        local text, author = cachedReply(club, rest)
        if not text then return end
        local count = math.ceil(#text/160)
        for part=1,count do
            send(peer, ("CD1:%s:%s:%s:%d:%d:"):format(club,rest,author,part,count)
                ..text:sub((part-1)*160+1,part*160), true)
        end
        return
    end
    local key, author, part, count, data = rest:match("^(%d+:%d+:%d+):(%d+):([1-5]):([1-5]):(.+)$")
    local request = wanted[key]
    if not request or request.peer ~= peer or request.account ~= account or GetTime() > request.untilTime
        or tonumber(author) ~= request.author or #data > 160 then return end
    part, count = tonumber(part), tonumber(count)
    if part > count or (request.parts and request.count ~= count) then return end
    request.parts, request.count = request.parts or {}, count
    request.parts[part] = data
    for i=1,count do if not request.parts[i] then return end end
    local text = table.concat(request.parts)
    local stream, id = parse(key)
    local message = messageFor(club,key)
    if not stream or member(message) ~= request.author or not ns.Codec.ValidNativeDraft(text) then return end
    Cache.Save(club, stream, id, message, text)
    if CommunityChatHistory_UpdateLinkedRow then CommunityChatHistory_UpdateLinkedRow(club,stream,message) end
end
