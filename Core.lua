-- Dan's Meter Share: core
-- Settings, chat output, the "send when combat ends" queue and the slash command.
local _, ns = ...

ns.TITLE = "Dan's Meter Share"
ns.LINE_CHOICES = { 3, 5, 10, 0 } -- 0 = everyone
ns.MAX_LINES = 40                 -- "everyone" still stops here so a 40-man raid can't flood chat
ns.DEFAULTS = { lines = 5, lastChannel = nil, lastWhisper = nil }
ns.MAX_RECENT_WHISPERS = 5

function ns.Print(msg)
    print("|cff00ccffDan's Meter Share:|r " .. msg)
end

function ns.LoadSettings()
    local db = type(DansMeterShareDB) == "table" and DansMeterShareDB or {}
    DansMeterShareDB = db
    for k, v in pairs(ns.DEFAULTS) do
        if db[k] == nil then db[k] = v end
    end
    if type(db.lines) ~= "number" or db.lines < 0 then db.lines = ns.DEFAULTS.lines end
    if type(db.recentWhispers) ~= "table" then db.recentWhispers = {} end
    ns.db = db
end

-- Settings are read before PLAYER_LOGIN when the slash command or a button is used very early.
function ns.DB()
    if not ns.db then ns.LoadSettings() end
    return ns.db
end

-- Chat ---------------------------------------------------------------------------------------------

-- Channels in menu order. avail() says whether you can talk there right now. needsClick marks
-- channels the game only lets an addon use straight from a click (say outside instances), so
-- those are never queued for after combat.
ns.CHANNELS = {
    { key = "PARTY", label = PARTY or "Party",
      avail = function() return IsInGroup(LE_PARTY_CATEGORY_HOME) end },
    { key = "RAID", label = RAID or "Raid",
      avail = function() return IsInRaid(LE_PARTY_CATEGORY_HOME) end },
    { key = "INSTANCE_CHAT", label = INSTANCE_CHAT or "Instance",
      avail = function() return IsInGroup(LE_PARTY_CATEGORY_INSTANCE) end },
    { key = "GUILD", label = GUILD or "Guild",
      avail = function() return IsInGuild() end },
    { key = "SAY", label = SAY or "Say", needsClick = true,
      avail = function() return true end },
    -- Whisper needs a name: the menu offers people you whispered lately, or typing one.
    { key = "WHISPER", label = WHISPER or "Whisper",
      avail = function() return true end },
}
ns.CHANNEL_BY_KEY = {}
for _, c in ipairs(ns.CHANNELS) do ns.CHANNEL_BY_KEY[c.key] = c end

-- People you whispered (or who whispered you) lately, newest first, listed in the Whisper submenu.
local function CleanName(name)
    if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) then return nil end
    name = strtrim(name)
    if name == "" then return nil end
    if Ambiguate then name = Ambiguate(name, "none") end -- drop "-Realm" for people on your realm
    return name
end
ns.CleanName = CleanName

function ns.RememberWhisper(name)
    name = CleanName(name)
    if not name then return end
    local list = ns.DB().recentWhispers
    for i = #list, 1, -1 do
        if list[i]:lower() == name:lower() then table.remove(list, i) end
    end
    table.insert(list, 1, name)
    while #list > ns.MAX_RECENT_WHISPERS do table.remove(list) end
end

-- "Type a name" box, with the game's own name auto-complete (online players, like /w).
StaticPopupDialogs["DANSMETERSHARE_WHISPER"] = {
    text = "Whisper the meter to:",
    button1 = ACCEPT or "Accept",
    button2 = CANCEL or "Cancel",
    hasEditBox = 1,
    maxLetters = 12 + 1 + 64,
    autoCompleteSource = C_AutoComplete and C_AutoComplete.GetAutoCompleteResults or nil,
    autoCompleteArgs = AUTOCOMPLETE_LIST and AUTOCOMPLETE_LIST.WHISPER
        and { AUTOCOMPLETE_LIST.WHISPER.include, AUTOCOMPLETE_LIST.WHISPER.exclude } or nil,
    OnAccept = function(dialog, data)
        local name = CleanName(dialog:GetEditBox():GetText())
        if name and data then ns.ShareWindow(data.window, "WHISPER", nil, name) end
    end,
    OnShow = function(dialog) dialog:GetEditBox():SetFocus() end,
    OnHide = function(dialog) dialog:GetEditBox():SetText("") end,
    EditBoxOnEnterPressed = function(editBox, data)
        local name = CleanName(editBox:GetText())
        editBox:GetParent():Hide()
        if name and data then ns.ShareWindow(data.window, "WHISPER", nil, name) end
    end,
    EditBoxOnEscapePressed = function(editBox) editBox:GetParent():Hide() end,
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
}

function ns.AskWhisperName(window)
    StaticPopup_Show("DANSMETERSHARE_WHISPER", nil, nil, { window = window })
end

local function RawSend(msg, chatType, target)
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    send(msg, chatType, nil, target)
end

-- True while the game keeps the meter's numbers hidden from addons or blocks addon chat.
function ns.IsLockedDown()
    if InCombatLockdown() then return true end
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
        return true
    end
    return false
end

-- Pending share, sent as soon as combat (or the chat lockdown) ends --------------------------------
ns.pending = nil
local PENDING_GIVE_UP = 15 -- seconds after combat ends; numbers that are still hidden by then won't clear

local ticker
local function StopTicker()
    if ticker then ticker:Cancel() ticker = nil end
end

function ns.TryPending()
    local p = ns.pending
    if not p then StopTicker() return end
    if ns.IsLockedDown() then p.clearSince = nil return end
    p.clearSince = p.clearSince or GetTime()
    local ok, reason = ns.ShareSnapshot(p.snapshot, p.channel, p.target)
    if ok then
        ns.pending = nil
        StopTicker()
    elseif reason ~= "secret" or GetTime() - p.clearSince > PENDING_GIVE_UP then
        ns.pending = nil
        StopTicker()
        ns.Print(ns.ReasonText(reason))
    end
end

function ns.QueueShare(snapshot, channel, target)
    local replaced = ns.pending ~= nil
    ns.pending = { snapshot = snapshot, channel = channel, target = target }
    ns.Print((replaced and "Changed: " or "") .. "will share in " .. ns.ChannelText(channel, target)
        .. " when combat ends.")
    if not ticker then ticker = C_Timer.NewTicker(1, ns.TryPending) end
end

function ns.ChannelText(channel, target)
    if channel == "WHISPER" then return "a whisper to " .. tostring(target) end
    local c = ns.CHANNEL_BY_KEY[channel]
    return (c and c.label or channel):lower()
end

function ns.ReasonText(reason)
    if reason == "empty" then return "nothing to share yet." end
    if reason == "secret" then return "the game is hiding the meter's numbers right now; try again in a moment." end
    if reason == "channel" then return "you can't talk in that channel right now." end
    if reason == "nometer" then return "the damage meter isn't loaded. Turn it on in Options > Gameplay." end
    return "couldn't share (" .. tostring(reason) .. ")."
end

-- Whispers sent in one go can reach the chat out of order (seen in-game: the first line, the
-- title, came after the players). So whispers go one line at a time: the next line is sent when
-- the game confirms the previous one (CHAT_MSG_WHISPER_INFORM). If "no player named ..." comes
-- back we stop; if no confirmation arrives in time we send the rest anyway rather than lose it.
local WHISPER_STEP_TIMEOUT = 3
ns.whisperChain = nil

local function SendNextWhisper()
    local chain = ns.whisperChain
    if not chain then return end
    chain.index = chain.index + 1
    local line = chain.lines[chain.index]
    if not line then ns.whisperChain = nil return end
    chain.waitingSince = GetTime()
    local ok, err = pcall(RawSend, line, "WHISPER", chain.target)
    if not ok then
        ns.whisperChain = nil
        ns.Print(ns.ReasonText(err))
        return
    end
    local myIndex = chain.index
    C_Timer.After(WHISPER_STEP_TIMEOUT, function()
        local c = ns.whisperChain
        if c == chain and c.index == myIndex then
            -- No confirmation: send everything that's left.
            ns.whisperChain = nil
            for i = myIndex + 1, #c.lines do pcall(RawSend, c.lines[i], "WHISPER", c.target) end
        end
    end)
end

function ns.OnWhisperConfirmed()
    if ns.whisperChain then SendNextWhisper() end
end

function ns.OnSystemMessage(msg)
    local chain = ns.whisperChain
    if not (chain and type(msg) == "string") or (issecretvalue and issecretvalue(msg)) then return end
    local notFound = ERR_CHAT_PLAYER_NOT_FOUND_S and ERR_CHAT_PLAYER_NOT_FOUND_S:format(chain.target)
    if notFound and msg == notFound then
        ns.whisperChain = nil -- the game already said why; don't repeat it for every line
        local list = ns.DB().recentWhispers -- a typo'd name shouldn't stay in the menu
        for i = #list, 1, -1 do
            if list[i] == chain.target then table.remove(list, i) end
        end
    end
end

local function StartWhisperChain(lines, target)
    ns.whisperChain = { lines = lines, target = target, index = 0 }
    SendNextWhisper()
end

-- Send lines to chat. Returns ok, reason.
function ns.SendLines(lines, channel, target)
    local c = ns.CHANNEL_BY_KEY[channel]
    if not c then return false, "channel" end
    if channel == "WHISPER" then
        if not target or target == "" then return false, "channel" end
        StartWhisperChain(lines, target)
        return true
    elseif not c.avail() then
        return false, "channel"
    end
    -- Other channels: all at once, in the same click (Say only works straight from a click).
    for _, line in ipairs(lines) do
        local ok, err = pcall(RawSend, line, channel, target)
        if not ok then return false, err end
    end
    return true
end

-- Slash command -------------------------------------------------------------------------------------
local ALIASES = {
    p = "PARTY", party = "PARTY", r = "RAID", raid = "RAID", i = "INSTANCE_CHAT", instance = "INSTANCE_CHAT",
    g = "GUILD", guild = "GUILD", s = "SAY", say = "SAY", w = "WHISPER", whisper = "WHISPER",
}

local function Help()
    ns.Print("click the speech bubble on the damage meter to share it. Shift-click shares again in the last channel.")
    print("  /dms party|raid|instance|guild|say [lines]  - share the main meter window")
    print("  /dms whisper name [lines]  - whisper it to someone")
    print("  /dms lines 3|5|10|all  - how many players to share (now: "
        .. (ns.DB().lines == 0 and "all" or ns.DB().lines) .. ")")
end

SLASH_DANSMETERSHARE1 = "/dms"
SLASH_DANSMETERSHARE2 = "/metershare"
SlashCmdList.DANSMETERSHARE = function(input)
    local cmd, rest = strtrim(input or ""):match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()
    local arg = rest:lower()
    if cmd == "lines" then
        local n = (arg == "all") and 0 or tonumber(arg)
        if not n or n < 0 then return Help() end
        ns.DB().lines = math.floor(n)
        ns.Print("sharing " .. (n == 0 and "everyone" or ("the top " .. ns.DB().lines)) .. ".")
    elseif ALIASES[cmd] == "WHISPER" then
        -- /dms w name [lines]: a trailing number or "all" is the line count, the rest is the name.
        local name, count = rest:match("^(.-)%s*(%S*)$")
        local n = (count:lower() == "all") and 0 or tonumber(count)
        if not n then name = rest end
        ns.ShareWindow(ns.PrimaryWindow(), "WHISPER", n, name ~= "" and name or nil)
    elseif ALIASES[cmd] then
        local n = (arg == "all") and 0 or tonumber(arg)
        ns.ShareWindow(ns.PrimaryWindow(), ALIASES[cmd], n)
    else
        Help()
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("CHAT_MSG_WHISPER")
events:RegisterEvent("CHAT_MSG_WHISPER_INFORM")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:SetScript("OnEvent", function(_, event, msgArg, sender)
    if event == "PLAYER_LOGIN" then
        ns.LoadSettings()
    elseif event == "CHAT_MSG_WHISPER" or event == "CHAT_MSG_WHISPER_INFORM" then
        ns.RememberWhisper(sender)
        if event == "CHAT_MSG_WHISPER_INFORM" then ns.OnWhisperConfirmed() end
    elseif event == "CHAT_MSG_SYSTEM" then
        ns.OnSystemMessage(msgArg)
    elseif event == "PLAYER_REGEN_ENABLED" and ns.pending then
        ns.TryPending()
    end
end)
