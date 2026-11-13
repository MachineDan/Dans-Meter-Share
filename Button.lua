-- Dan's Meter Share: the share button in each damage meter window's header.
--
-- The button is our own frame (Blizzard's own dropdown template), parented to Blizzard's window
-- and placed left of its session dropdown. Blizzard's frames get nothing written into them: we keep our buttons in a local table,
-- only move the meter-type label's right edge so it doesn't run under the button, and hook with
-- hooksecurefunc. That keeps the meter itself untainted, so it keeps working in combat.
local _, ns = ...

local buttons = {} -- [window] = button

-- Speech-bubble icon inside the button. Atlases are checked at runtime; the file texture is the
-- fallback because it's been in the game forever.
local ICON_ATLASES = { "chatframe-button-icon-TTS", "chatframe-button-icon-voicechat" }
local ICON_FILE = "Interface\\ChatFrame\\UI-ChatConversationIcon"

local function SetIcon(texture)
    if C_Texture and C_Texture.GetAtlasInfo then
        for _, atlas in ipairs(ICON_ATLASES) do
            if C_Texture.GetAtlasInfo(atlas) then
                texture:SetAtlas(atlas)
                return atlas
            end
        end
    end
    texture:SetTexture(ICON_FILE)
    return ICON_FILE
end

local function LinesLabel(n)
    return n == 0 and (ALL or "All") or ("Top " .. n)
end

-- Menu look: Blizzard's style 2 (same art as the session menu) but with more room inside.
-- Style 2 keeps its items only 3px from the sides; this gives them some breathing space.
local MenuMixin = CreateFromMixins(MenuStyle2Mixin)
local MENU_INSET = { left = 10, top = 9, right = 10, bottom = 10 }
local MENU_CHILD_PADDING = { width = 12, height = 0 }
function MenuMixin:GetInset() return MENU_INSET end
function MenuMixin:GetChildExtentPadding() return MENU_CHILD_PADDING end
ns.MenuMixin = MenuMixin

-- Keep very long names from stretching the submenu.
local MAX_NAME = 22
local function ShortName(name)
    if #name <= MAX_NAME then return name end
    return name:sub(1, MAX_NAME - 3) .. "..."
end

local function BuildMenu(button, root)
    local window = button.window
    root:CreateTitle("Share in chat")
    for _, c in ipairs(ns.CHANNELS) do
        if c.key == "WHISPER" then
            -- Fixed labels so long names never stretch the menu; the name is in the tooltip/submenu.
            local who = ns.WhisperTarget()
            local item = root:CreateButton("Whisper target", function() ns.ShareWindow(window, "WHISPER", nil, who) end)
            item:SetEnabled(who ~= nil)
            if item.SetTooltip then
                item:SetTooltip(function(tooltip)
                    GameTooltip_SetTitle(tooltip, who or "Target a friendly player first")
                end)
            end
            local sub = root:CreateButton(c.label)
            for _, name in ipairs(ns.DB().recentWhispers) do
                sub:CreateButton(ShortName(name), function() ns.ShareWindow(window, "WHISPER", nil, name) end)
            end
            if #ns.DB().recentWhispers > 0 then sub:CreateDivider() end
            sub:CreateButton("Type a name...", function() ns.AskWhisperName(window) end)
        else
            local item = root:CreateButton(c.label, function() ns.ShareWindow(window, c.key) end)
            item:SetEnabled(c.avail())
        end
    end
    root:CreateDivider()
    root:CreateTitle("How many")
    for _, n in ipairs(ns.LINE_CHOICES) do
        root:CreateRadio(LinesLabel(n),
            function() return ns.DB().lines == n end,
            function() ns.DB().lines = n end, n)
    end
end

-- Blizzard's dropdown ignores shift-clicks, so shift-click is free for "share again".
local function OnMouseDown(button)
    if not IsShiftKeyDown() then return end
    local last = ns.DB().lastChannel
    local c = last and ns.CHANNEL_BY_KEY[last]
    if c and c.avail() then
        ns.ShareWindow(button.window, last, nil, last == "WHISPER" and ns.DB().lastWhisper or nil)
    else
        ns.Print("pick a channel first: click the button.")
    end
end

local function OnEnter(button)
    if button.IsMenuOpen and button:IsMenuOpen() then return end
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    GameTooltip:SetText("Share in chat")
    GameTooltip:AddLine("Click to pick a channel. " .. LinesLabel(ns.DB().lines) .. " players.", 1, 1, 1, true)
    local last = ns.DB().lastChannel
    if last and ns.CHANNEL_BY_KEY[last] then
        GameTooltip:AddLine("Shift-click: share in " .. ns.ChannelText(last, ns.DB().lastWhisper or "your target")
            .. " again.", 1, 1, 1, true)
    end
    GameTooltip:Show()
end

local function SyncInteractive(window)
    local button = buttons[window]
    if button and window.IsNonInteractive then
        button:EnableMouse(not window:IsNonInteractive())
    end
end

-- Same template, height and spacing as the session dropdown ("C"/"O") right next to it, so it
-- gets the same box, hover, pressed and open looks; our icon replaces the text.
function ns.AttachButton(window)
    local session = window and window.SessionDropdown
    if not session or buttons[window] then return end

    local button = CreateFrame("DropdownButton", nil, window, "WowStyle2DropdownTemplate")
    button.window = window
    buttons[window] = button
    -- Same box as the session dropdown ("C"/"O"). Blizzard anchors the session box 2px from the gear,
    -- but the gear's art has transparent padding, so the visible gap there is 6px (measured on a
    -- screenshot). Our box has no padding, so a 6px offset gives the same visible gap.
    local width = session:GetWidth()
    local height = session:GetHeight()
    button:SetSize(width and width >= 18 and width or 18, height and height > 0 and height or 18)
    button:SetPoint("RIGHT", session, "LEFT", -6, 0)
    if button.Text then button.Text:Hide() end

    local icon = button:CreateTexture(nil, "OVERLAY")
    icon:SetSize(11, 11) -- about the size of the session box's letter
    icon:SetPoint("CENTER", 0, 0)
    SetIcon(icon)
    button.Icon = icon
    -- Nudge the icon when pressed, like Blizzard does with the dropdown's text.
    if button.SetDisplacedRegions then button:SetDisplacedRegions(2, -1, icon) end

    button.menuMixin = MenuMixin -- read by DropdownButtonMixin when it builds the menu
    button:SetupMenu(BuildMenu)
    button:HookScript("OnMouseDown", OnMouseDown)
    button:HookScript("OnEnter", OnEnter)
    button:HookScript("OnLeave", GameTooltip_Hide)

    -- The meter-type label stretches to the session dropdown; end it at our button instead.
    local typeName = window.DamageMeterTypeDropdown and window.DamageMeterTypeDropdown.TypeName
    if typeName then typeName:SetPoint("RIGHT", button, "LEFT", -5, 0) end

    if window.SetNonInteractive then hooksecurefunc(window, "SetNonInteractive", SyncInteractive) end
    SyncInteractive(window)
end

local function AttachAll()
    local meter = _G.DamageMeter
    if not meter then return end
    for i = 1, 20 do
        local window = _G["DamageMeterSessionWindow" .. i]
        if window then ns.AttachButton(window) end
    end
    if not ns.hookedSetup and meter.SetupSessionWindow then
        ns.hookedSetup = true
        -- Extra windows are created later, when you pick "Show new window".
        hooksecurefunc(meter, "SetupSessionWindow", function(_, _, windowData)
            ns.AttachButton(windowData and windowData.sessionWindow)
        end)
    end
end
ns.AttachAll = AttachAll

local function IsLoaded(name)
    if C_AddOns and C_AddOns.IsAddOnLoaded then return C_AddOns.IsAddOnLoaded(name) end
    return IsAddOnLoaded and IsAddOnLoaded(name)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, name)
    if event == "PLAYER_LOGIN" or name == "Blizzard_DamageMeter" then
        if IsLoaded("Blizzard_DamageMeter") then AttachAll() end
    end
end)
