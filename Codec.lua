local _, ns = ...
local Codec = {}
ns.Codec = Codec
local PREFIX = "[CCL1:"
-- Accept either initial when reading tokens saved before the addon rename.
local READ_PREFIX = "%[[CF]CL1:"
local MAX_PAYLOAD = 180

function Codec.Valid(payload)
    if type(payload) ~= "string" or #payload > MAX_PAYLOAD then
        return false
    end
    local id, rest = payload:match("^(%d+)(.*)$")
    if not id or #id > 10 or tonumber(id) < 1 or tonumber(id) > 2147483647 then
        return false
    end
    if rest ~= "" and rest:sub(1, 1) ~= ":" then
        return false
    end
    for field in (rest .. ":"):gmatch("([^:]*):") do
        if field ~= "" then
            local numeric = #field <= 12 and field:match("^%-?%d+$")
            local crafter = #field <= 32 and field:match("^Player%-%d+%-%x+$")
            if not numeric and not crafter then
                return false
            end
        end
    end
    return true
end

function Codec.HasToken(text)
    return text:find(READ_PREFIX)
end

function Codec.Token(payload)
    if Codec.Valid(payload) then
        return PREFIX .. payload .. "]"
    end
end

-- Supports both legacy hex and modern named item-quality color markup.
function Codec.Encode(text)
    local count = 0
    local function replace(original, payload)
        if Codec.Valid(payload) then
            count = count + 1
            return PREFIX .. payload .. "]"
        end
        return original
    end
    text = text:gsub("(|c%x%x%x%x%x%x%x%x|Hitem:([^|]+)|h.-|h|r)", replace)
    text = text:gsub("(|cn[%w_]+:?|Hitem:([^|]+)|h.-|h|r)", replace)
    text = text:gsub("(|Hitem:([^|]+)|h.-|h)", replace)
    return text, count
end

function Codec.Decode(text, resolve)
    local count = 0
    text = text:gsub(READ_PREFIX .. "([^%]]+)%]", function(payload)
        if not Codec.Valid(payload) or count >= 8 then
            return nil
        end
        local link = resolve(payload)
        if link then
            count = count + 1
            return link
        end
        return nil
    end)
    return text, count
end
-- Native game links keep their original target, label and color. Validate the
-- assembled message on both clients before allowing it into a chat row.
local nativeTypes = {}
for kind in ("item trade enchant profession recipe spell quest achievement currency battlepet battlePetAbil talent talentbuild pvptal honor keystone transmogappearance transmogillusion transmogset mount journal instancelock outfit unit garrfollower garrmission garrtalent conduit mawpower"):gmatch("%S+") do
    nativeTypes[kind:lower()] = true
end

function Codec.ValidNativeDraft(text)
    if type(text) ~= "string" or #text > 704 or text:find("%c") then
        return false
    end
    local count, valid = 0, true
    local rest = text:gsub("|H([%a%d_]+):([^|]+)|h(.-)|h", function(kind, _, label)
        -- Quality icons can occur inside item or recipe labels.
        local plainLabel = label:gsub("|A[^|]+|a", ""):gsub("|T[^|]+|t", "")
        if not nativeTypes[kind:lower()] or plainLabel:find("|", 1, true) then
            valid = false
        end
        count = count + 1
        return ""
    end)
    rest = rest:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[%w_]+:?", ""):gsub("|r", ""):gsub("||", "")
    return valid and count > 0 and not rest:find("|", 1, true)
end
return Codec
