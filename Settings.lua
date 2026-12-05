local _, ns = ...
local title = "Community Chat Links"
local panel = CreateFrame("Frame")
panel.name = title
panel:Hide()

local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", 16, - 12)
scroll:SetPoint("BOTTOMRIGHT", - 32, 12)
local page = CreateFrame("Frame", nil, scroll)
page:SetSize(500, 430)
scroll:SetScrollChild(page)
scroll:HookScript("OnSizeChanged", function(_, width)
    page:SetWidth(math.max(1, width))
end)

local function label(text, y, font)
    local line = page:CreateFontString(nil, "ARTWORK", font or "GameFontNormal")
    line:SetPoint("TOPLEFT", 4, - y)
    line:SetPoint("RIGHT", page, "RIGHT", - 12, 0)
    line:SetJustifyH("LEFT")
    line:SetText(text)
    return line
end

local function button(text, x, y, width, action)
    local b = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    b:SetPoint("TOPLEFT", x, - y)
    b:SetSize(width, 24)
    b:SetText(text)
    b:SetScript("OnClick", action)
    return b
end

local function field(x, y, width)
    local box = CreateFrame("EditBox", nil, page, "InputBoxTemplate")
    box:SetPoint("TOPLEFT", x, - y)
    box:SetSize(width, 24)
    box:SetAutoFocus(false)
    box:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    return box
end

local function copyDiagnostics(y)
    local box = field(8, y + 30, 330)
    box:Hide()
    button("Copy diagnostics", 4, y, 144, function()
        box:Show()
        box:SetText(ns.Diagnostics())
        box:SetFocus()
        box:HighlightText()
    end)
    label("Select Copy diagnostics, then press Ctrl+C or Command+C.", y + 62, "GameFontHighlightSmall")
end

label(title, 2, "GameFontNormalLarge")

local function dropdown(y, setup)
    local menu = CreateFrame("DropdownButton", nil, page, "WowStyle1DropdownTemplate")
    menu:SetPoint("TOPLEFT", 4, - y)
    menu:SetWidth(270)
    menu:SetupMenu(setup)
    return menu
end

label("Community", 38)
local community = dropdown(58, function(_, root)
    root:CreateRadio("None", function()
        return not ns.Selection()
    end, function()
        ns.SelectCommunity(nil)
    end)
    for _, club in ipairs(ns.Clubs()) do
        root:CreateRadio(ns.Label(club.name), function()
            return ns.Selection() == club.clubId
        end,
            function()
                ns.SelectCommunity(club)
            end)
    end
end)
label("Linked messages, including surrounding words, are shared automatically with ready addon users in this community. Select None to stop.", 100, "GameFontHighlightSmall")
label("Share an item", 156)
local item = field(8, 178, 218)
button("Send", 240, 178, 78, function()
    ns.ShareItem(item:GetText())
end)
item:SetScript("OnEnterPressed", function(self)
    ns.ShareItem(self:GetText())
    self:ClearFocus()
end)
if ChatFrameUtil and ChatFrameUtil.InsertLink then
    hooksecurefunc(ChatFrameUtil, "InsertLink", function(link)
        if item:HasFocus() and canaccessvalue(link) and type(link) == "string" and link:find("|Hitem:", 1, true) then
            item:SetText(link)
        end
    end)
end
label("Focus the field and Shift-click an item, or enter an item ID.", 208, "GameFontHighlightSmall")
button("Send test item", 4, 242, 144, function()
    ns.ShareItem("19019")
end)
label("A ready peer should see the test item in General.", 272, "GameFontHighlightSmall")
copyDiagnostics(302)
label("Connected players", 402)
button("Refresh", 190, 396, 94, ns.RefreshPeers)
local players = label("", 432, "GameFontHighlight")
local function update()
    local selected = ns.Selection()
    local name = selected and "Loading community…" or "None"
    for _, club in ipairs(ns.Clubs()) do
        if club.clubId == selected then
            name = ns.Label(club.name)
            break
        end
    end
    community:SetText(name)
    players:SetText(ns.Players())
    page:SetHeight(462 + players:GetStringHeight())
end

local elapsed = 0
panel:SetScript("OnShow", function()
    elapsed = 0
    update()
end)
panel:SetScript("OnUpdate", function(_, delta)
    elapsed = elapsed + delta
    if elapsed >= 1 then
        elapsed = 0
        update()
    end
end)

local category = Settings.RegisterCanvasLayoutCategory(panel, title)
Settings.RegisterAddOnCategory(category)
