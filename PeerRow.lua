local _, ns = ...

-- A peer supplies one item, never a replacement chat body. Verify the native
-- message's author and match its sender hyperlink before changing a visible row.
function ns.ShowPeerItem(club, stream, id, account, itemOnly, makeLink, active, report)
    local suffix = (":%d:%d:%.0f:%.0f|h"):format(club, stream, id.epoch, id.position)
    local reason = "waiting for community message"
    local function update()
        if not active() then
            return
        end
        local info = C_Club.GetMessageInfo(club, stream, id)
        if not canaccessvalue(info) or not info or not canaccessvalue(info.author) or not info.author

            or not canaccessvalue(info.edited) or info.edited or not canaccessvalue(info.destroyed) or info.destroyed then
                return
            end
        local author = info.author
        if account then
            local peerAccount = author.bnetAccountId
            if not canaccessvalue(peerAccount) or peerAccount ~= account then
                reason = "community author did not match peer"
                return
            end
        elseif not canaccessvalue(author.isSelf) or not author.isSelf then
            return
        end
        reason = "message verified, visible row ID not found"
        local link, resolved = makeLink()
        local matched = false
        for n = 1, NUM_CHAT_WINDOWS or 10 do
            local frame = _G["ChatFrame" .. n]
            if frame and frame.historyBuffer and frame.MarkDisplayDirty then
                for _, entry in frame.historyBuffer:EnumerateIndexedEntries() do
                    local text = entry.message
                    if canaccessvalue(text) and type(text) == "string" then
                        local start = text:find("|HBNplayerCommunity:", 1, true) or text:find("|HplayerCommunity:", 1, true)
                        local header = start and text:find("|h", start, true)
                        if header and text:sub(header + 2 - #suffix, header + 1) == suffix then
                            local labelEnd = text:find("|h", header + 2, true)
                            local body = labelEnd and text:sub(labelEnd + 2)
                            reason = resolved and "row found, sender separator unrecognized" or "waiting for item name"
                            local sep = body and (body:match("^(|r:%s*)") or body:match("^(:%s*)") or body:match("^(：%s*)"))
                            local native = info.content
                            if labelEnd
                                and itemOnly
                                and canaccessvalue(native)
                                and type(native) == "string"
                                and native ~= ""
                                and text:sub(- #native) == native
                            then
                                sep = text:sub(labelEnd + 2, #text - #native)
                            end
                            if sep and resolved then
                                local replacement = itemOnly and (text:sub(1, labelEnd + 1) .. sep .. link)
                                    or (text:find(link, 1, true) and text or text .. " " .. link)
                                if replacement ~= text then
                                    entry.message = replacement
                                    frame:MarkDisplayDirty()
                                end
                                matched = true
                            end
                        end
                    end
                end
            end
        end
        return matched
    end
    local delays = {0, 0.3, 1, 3}
    local function retry(i)
        C_Timer.After(delays[i], function()
            if update() then
                if report then
                    report("inline row matched")
                end
            elseif i < #delays then
                retry(i + 1)
            elseif report then
                report(reason)
            end
        end)
    end
    retry(1)
end
