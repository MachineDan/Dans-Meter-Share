-- Dan's Meter Share: the share button in each damage meter window's header.
--
-- The button is our own frame, parented to Blizzard's window and placed left of its session
-- dropdown. Blizzard's frames get nothing written into them: we keep our buttons in a local table,
-- only move the meter-type label's right edge so it doesn't run under the button, and hook with
-- hooksecurefunc. That keeps the meter itself untainted, so it keeps working in combat.
local _, ns = ...

local buttons = {} -- [window] = button
local ICON = "Interface\\ChatFrame\\UI-ChatConversationIcon"

local function LinesLabel(n)
    return n == 0 and (ALL or "All") or ("Top " .. n)
end

local function OpenMenu(button)
    local window = button.window
    MenuUtil.CreateContextMenu(button, function(_, root)
        root:CreateTitle("Share in chat")
        for _, c in ipairs(ns.CHANNELS) do
            local label = c.label
            if c.key == "WHISPER" then
                local who = ns.WhisperTarget()
                label = who and (label .. " " .. who) or (label .. " (target a player)")
            end
            local item = root:CreateButton(label, function() ns.ShareWindow(window, c.key) end)
            item:SetEnabled(c.avail())
        end
        root:CreateDivider()
        root:CreateTitle("How many")
        for _, n in ipairs(ns.LINE_CHOICES) do
            root:CreateRadio(LinesLabel(n),
                function() return ns.DB().lines == n end,
                function() ns.DB().lines = n end, n)
        end
    end)
end

local function OnClick(button)
    if IsShiftKeyDown() then
        local last = ns.DB().lastChannel
        local c = last and ns.CHANNEL_BY_KEY[last]
        if c and c.avail() then
            ns.ShareWindow(button.window, last)
            return
        end
    end
    OpenMenu(button)
end

local function OnEnter(button)
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    GameTooltip:SetText("Share in chat")
    GameTooltip:AddLine("Click to pick a channel. " .. LinesLabel(ns.DB().lines) .. " players.", 1, 1, 1, true)
    local last = ns.DB().lastChannel
    if last and ns.CHANNEL_BY_KEY[last] then
        GameTooltip:AddLine("Shift-click: share in " .. ns.ChannelText(last, ns.WhisperTarget() or "your target")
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

function ns.AttachButton(window)
    if not window or buttons[window] or not window.SessionDropdown then return end

    local button = CreateFrame("Button", nil, window)
    button.window = window
    buttons[window] = button
    button:SetSize(18, 18)
    button:SetPoint("RIGHT", window.SessionDropdown, "LEFT", -3, 0)
    button:SetFrameLevel(window.SessionDropdown:GetFrameLevel())
    button:SetNormalTexture(ICON)
    button:SetPushedTexture(ICON)
    button:GetPushedTexture():SetVertexColor(0.7, 0.7, 0.7)
    button:SetHighlightTexture(ICON, "ADD")
    button:GetHighlightTexture():SetAlpha(0.4)
    button:SetScript("OnClick", OnClick)
    button:SetScript("OnEnter", OnEnter)
    button:SetScript("OnLeave", GameTooltip_Hide)

    -- The meter-type label stretches to the session dropdown; end it at our button instead.
    local typeName = window.DamageMeterTypeDropdown and window.DamageMeterTypeDropdown.TypeName
    if typeName then typeName:SetPoint("RIGHT", button, "LEFT", -3, 0) end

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
