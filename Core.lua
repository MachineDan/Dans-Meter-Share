-- Dan's Meter Share: core
-- Settings, chat output, the "send when combat ends" queue and the slash command.
local ADDON_NAME, ns = ...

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
    if type(db.log) ~= "table" then db.log = {} end
    ns.db = db
end

-- Settings are read before PLAYER_LOGIN when the slash command or a button is used very early.
function ns.DB()
    if not ns.db then ns.LoadSettings() end
    return ns.db
end

-- Chat ---------------------------------------------------------------------------------------------

-- Channels in menu order. avail() says whether you can talk there right now. needsClick: the game
-- only lets an addon use it straight from a click (say outside instances).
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

-- Sending from inside a chat event is refused with ADDON_ACTION_BLOCKED (seen in-game for guild chat
-- outdoors, no addon restriction active); sends from a click or a timer are fine (Details reports
-- from timers).

local function RestrictionActive(name)
    local RA, types = C_RestrictedActions, Enum and Enum.AddOnRestrictionType
    if not (RA and RA.IsAddOnRestrictionActive and types and types[name] ~= nil) then return false end
    local ok, active = pcall(RA.IsAddOnRestrictionActive, types[name])
    return ok and active == true
end

-- One-line summary of the game's restriction state, logged when a send is blocked.
function ns.RestrictionSnapshot()
    local parts = {}
    for _, name in ipairs({ "Combat", "Encounter", "ChallengeMode", "PvPMatch", "Map", "Chat" }) do
        parts[#parts + 1] = name .. "=" .. tostring(RestrictionActive(name))
    end
    local inInstance, instanceType = IsInInstance and IsInInstance()
    parts[#parts + 1] = "instance=" .. tostring(instanceType or inInstance)
    parts[#parts + 1] = "combat=" .. tostring(InCombatLockdown())
    local CI = C_ChatInfo
    parts[#parts + 1] = "chatLockdown=" .. tostring(CI and CI.InChatMessagingLockdown and CI.InChatMessagingLockdown())
    return table.concat(parts, " ")
end

-- Clicked during combat (the meter's numbers are hidden then): nothing can be posted later without
-- a click, so remind the player when combat ends (shift-click repeats the channel they picked).
-- C_ChatInfo.InChatMessagingLockdown() is NOT a reason to wait: it seems to just mean "chat only
-- from a click", which a click satisfies; a real refusal is caught as ADDON_ACTION_BLOCKED.
ns.remind = nil
function ns.RemindAfterCombat(channel, target)
    ns.remind = { channel = channel, target = target }
    ns.Print("can't share during combat. I'll tell you when it ends; then shift-click the button.")
end

function ns.OnCombatEnded()
    local r = ns.remind
    if not r then return end
    ns.remind = nil
    ns.Print("combat is over: shift-click the share button to post it in "
        .. ns.ChannelText(r.channel, r.target) .. ".")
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
    if reason == "blocked" then return "the game blocked the post, so the rest wasn't sent. /dms debug shows details." end
    if reason == "nometer" then return "the damage meter isn't loaded. Turn it on in Options > Gameplay." end
    return "couldn't share (" .. tostring(reason) .. ")."
end

-- Small log of what we sent, kept in SavedVariables for /dms debug.
local LOG_SIZE = 40
function ns.Log(kind, channel, msg)
    local log = ns.DB().log
    log[#log + 1] = string.format("%.2f %s %s %s", GetTime(), kind, channel, tostring(msg))
    while #log > LOG_SIZE do table.remove(log, 1) end
end

-- Returns ok, err; err is "blocked" when the game refused the send. ADDON_ACTION_BLOCKED fires
-- during the call, so a flag around it tells our sends apart.
local sending, blocked = false, false
local function Send(line, channel, target)
    ns.Log("sent", channel, line)
    sending, blocked = true, false
    local ok, err = pcall(RawSend, line, channel, target)
    sending = false
    if ok and blocked then return false, "blocked" end
    return ok, err
end

function ns.OnActionBlocked(addonName, func)
    if addonName ~= ADDON_NAME then return end
    if sending then blocked = true end
    ns.Log(sending and "blocked" or "blocked-other", tostring(func), ns.RestrictionSnapshot())
end

-- Own frame, so the event reaches us whatever our main frame is busy with.
local blockWatcher = CreateFrame("Frame")
blockWatcher:RegisterEvent("ADDON_ACTION_BLOCKED")
blockWatcher:RegisterEvent("ADDON_ACTION_FORBIDDEN")
blockWatcher:SetScript("OnEvent", function(_, _, addonName, func) ns.OnActionBlocked(addonName, func) end)

-- "No player named ..." shortly after a whisper: that name was a typo, drop it from the menu.
local lastWhisper -- { name, time }
function ns.OnSystemMessage(msg)
    if not (lastWhisper and type(msg) == "string") then return end
    if issecretvalue and issecretvalue(msg) then return end
    if GetTime() - lastWhisper.time > 5 then lastWhisper = nil return end
    local notFound = ERR_CHAT_PLAYER_NOT_FOUND_S and ERR_CHAT_PLAYER_NOT_FOUND_S:format(lastWhisper.name)
    if notFound and msg == notFound then
        local list = ns.DB().recentWhispers
        for i = #list, 1, -1 do
            if list[i] == lastWhisper.name then table.remove(list, i) end
        end
        lastWhisper = nil
    end
end

-- Send lines to chat. Returns ok, reason. The first line goes out now; the rest follow on a timer,
-- LINE_GAP apart, which keeps them in order (lines sent in one go once arrived shuffled). Same as
-- Details does. Never send from inside a chat event: the game blocks that (ADDON_ACTION_BLOCKED,
-- seen in-game when we sent each line on the echo of the previous one). Say outside instances
-- needs the click itself, so it all goes out at once.
local LINE_GAP = 0.2
local sendGeneration = 0
function ns.SendLines(lines, channel, target)
    local c = ns.CHANNEL_BY_KEY[channel]
    if not c then return false, "channel" end
    if channel == "WHISPER" then
        if not target or target == "" then return false, "channel" end
        lastWhisper = { name = target, time = GetTime() }
    elseif not c.avail() then
        return false, "channel"
    end
    sendGeneration = sendGeneration + 1 -- a new share replaces lines still waiting from an old one
    if c.needsClick then
        for _, line in ipairs(lines) do
            local ok, err = Send(line, channel, target)
            if not ok then return false, err end
        end
        return true
    end
    local ok, err = Send(lines[1], channel, target)
    if not ok then return false, err end
    local gen = sendGeneration
    for i = 2, #lines do
        C_Timer.After((i - 1) * LINE_GAP, function()
            if gen ~= sendGeneration then return end
            local sent, why = Send(lines[i], channel, target)
            if not sent then
                sendGeneration = sendGeneration + 1 -- drop the rest
                ns.Print(ns.ReasonText(why))
            end
        end)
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
    if cmd == "debug" then
        ns.Print("last sends (time, what, channel, text); also saved for the author on /reload:")
        for _, entry in ipairs(ns.DB().log) do print("  " .. entry) end
        return
    end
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
    elseif event == "CHAT_MSG_SYSTEM" then
        ns.OnSystemMessage(msgArg)
    elseif event == "PLAYER_REGEN_ENABLED" then
        ns.OnCombatEnded()
    end
end)
