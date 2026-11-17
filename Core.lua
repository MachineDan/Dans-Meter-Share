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

-- Some places only let an addon post to chat straight from a click: say outside instances, and
-- (seen in-game) any channel while an addon restriction is active, e.g. on a restricted map. The
-- game then blocks the send with ADDON_ACTION_BLOCKED (fired during the call) instead of an error.
-- In those places every line has to go out in the click itself, like say.
ns.clickOnly = false -- set when the game blocked one of our sends; cleared on zone change

local function RestrictionActive(name)
    local RA, types = C_RestrictedActions, Enum and Enum.AddOnRestrictionType
    if not (RA and RA.IsAddOnRestrictionActive and types and types[name] ~= nil) then return false end
    local ok, active = pcall(RA.IsAddOnRestrictionActive, types[name])
    return ok and active == true
end

function ns.ClickOnlyNow()
    return ns.clickOnly or RestrictionActive("Map") or RestrictionActive("Chat")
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
    return table.concat(parts, " ")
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
    if ns.ClickOnlyNow() then
        -- Sending from here (a timer) would be blocked; only a click can post now.
        ns.pending = nil
        StopTicker()
        ns.Print("combat is over: click the share button again to post it (here the game only allows it from a click).")
        return
    end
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
    if reason == "blocked" then
        return "the game only lets addons post here straight from a click, so the rest didn't go out."
            .. " Click the button again: here the whole report now goes out at once."
    end
    if reason == "nometer" then return "the damage meter isn't loaded. Turn it on in Options > Gameplay." end
    return "couldn't share (" .. tostring(reason) .. ")."
end

-- Lines sent in one go can reach the chat out of order (seen in-game: the title came after the
-- players). So lines go one at a time: the next one is sent when the game echoes the previous
-- one back to us (CHAT_MSG_PARTY, CHAT_MSG_WHISPER_INFORM, ...). If "no player named ..." comes
-- back we stop; if no echo arrives in time we send the rest anyway rather than lose it.
-- Say is the exception: outside instances the game only allows it straight from a click, so it
-- has to go out all at once.
local STEP_TIMEOUT = 3
ns.sendChain = nil

-- Which chat events echo our own message for each channel.
local ECHO_EVENTS = {
    CHAT_MSG_PARTY = "PARTY", CHAT_MSG_PARTY_LEADER = "PARTY",
    CHAT_MSG_RAID = "RAID", CHAT_MSG_RAID_LEADER = "RAID",
    CHAT_MSG_INSTANCE_CHAT = "INSTANCE_CHAT", CHAT_MSG_INSTANCE_CHAT_LEADER = "INSTANCE_CHAT",
    CHAT_MSG_GUILD = "GUILD", CHAT_MSG_SAY = "SAY", CHAT_MSG_WHISPER_INFORM = "WHISPER",
}
ns.ECHO_EVENTS = ECHO_EVENTS

-- Small log of what we sent and what came back, kept in SavedVariables for /dms debug.
local LOG_SIZE = 40
function ns.Log(kind, channel, msg)
    local log = ns.DB().log
    log[#log + 1] = string.format("%.2f %s %s %s", GetTime(), kind, channel, tostring(msg))
    while #log > LOG_SIZE do table.remove(log, 1) end
end

-- Returns ok, err; err is "blocked" when the game refused the send (needs a click here).
local sending, blocked = false, false
local function Send(line, channel, target)
    ns.Log("sent", channel, line)
    sending, blocked = true, false
    local ok, err = pcall(RawSend, line, channel, target)
    sending = false
    if ok and blocked then return false, "blocked" end
    return ok, err
end

-- ADDON_ACTION_BLOCKED for one of our own sends: from now on (until the zone changes) whole reports
-- go out in the click, and whatever was still waiting is dropped with one explanation.
local loggedOther = 0
function ns.OnActionBlocked(addonName, func)
    if addonName ~= ADDON_NAME then return end
    if not sending then
        -- Not one of our sends; log a few so they can be traced.
        if loggedOther < 3 then
            loggedOther = loggedOther + 1
            ns.Log("blocked-other", tostring(func), ns.RestrictionSnapshot())
        end
        return
    end
    blocked = true
    if not ns.clickOnly then ns.Log("blocked", tostring(func), ns.RestrictionSnapshot()) end
    ns.clickOnly = true
end

-- Own frame: the game doesn't seem to hand this event to a frame that's still inside the chat
-- event that made us send (seen in-game: the block went unnoticed on the main event frame).
local blockWatcher = CreateFrame("Frame")
blockWatcher:RegisterEvent("ADDON_ACTION_BLOCKED")
blockWatcher:RegisterEvent("ADDON_ACTION_FORBIDDEN")
blockWatcher:SetScript("OnEvent", function(_, _, addonName, func) ns.OnActionBlocked(addonName, func) end)

local function SendNext()
    local chain = ns.sendChain
    if not chain then return end
    chain.index = chain.index + 1
    local line = chain.lines[chain.index]
    if not line then ns.sendChain = nil return end
    local ok, err = Send(line, chain.channel, chain.target)
    if not ok then
        ns.sendChain = nil
        ns.Print(ns.ReasonText(err))
        return
    end
    if ns.sendChain ~= chain then return end
    local myIndex = chain.index
    C_Timer.After(STEP_TIMEOUT, function()
        local c = ns.sendChain
        if c == chain and c.index == myIndex then
            -- No echo: send everything that's left.
            ns.sendChain = nil
            ns.Log("timeout", c.channel, myIndex)
            for i = myIndex + 1, #c.lines do
                local ok, err = Send(c.lines[i], c.channel, c.target)
                if not ok then ns.Print(ns.ReasonText(err)) break end
            end
        end
    end)
end

function ns.OnChatEcho(event, msg)
    local channel = ECHO_EVENTS[event]
    if not channel or type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return end
    local chain = ns.sendChain
    if not chain or chain.channel ~= channel then return end
    if msg == chain.lines[chain.index] then
        ns.Log("echo", channel, msg)
        SendNext()
    end
end

function ns.OnSystemMessage(msg)
    local chain = ns.sendChain
    if not (chain and chain.channel == "WHISPER" and type(msg) == "string") then return end
    if issecretvalue and issecretvalue(msg) then return end
    local notFound = ERR_CHAT_PLAYER_NOT_FOUND_S and ERR_CHAT_PLAYER_NOT_FOUND_S:format(chain.target)
    if notFound and msg == notFound then
        ns.sendChain = nil -- the game already said why; don't repeat it for every line
        local list = ns.DB().recentWhispers -- a typo'd name shouldn't stay in the menu
        for i = #list, 1, -1 do
            if list[i] == chain.target then table.remove(list, i) end
        end
    end
end

-- Send lines to chat. Returns ok, reason.
function ns.SendLines(lines, channel, target)
    local c = ns.CHANNEL_BY_KEY[channel]
    if not c then return false, "channel" end
    if channel == "WHISPER" then
        if not target or target == "" then return false, "channel" end
    elseif not c.avail() then
        return false, "channel"
    end
    if c.needsClick or ns.ClickOnlyNow() then
        for _, line in ipairs(lines) do
            local ok, err = Send(line, channel, target)
            if not ok then return false, err end
        end
        return true
    end
    ns.sendChain = { lines = lines, channel = channel, target = target, index = 0 }
    SendNext()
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
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
for event in pairs(ns.ECHO_EVENTS) do events:RegisterEvent(event) end
events:SetScript("OnEvent", function(_, event, msgArg, sender)
    if event == "PLAYER_LOGIN" then
        ns.LoadSettings()
    elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        ns.clickOnly = false -- try pacing again in the new place
    elseif event == "CHAT_MSG_WHISPER" or event == "CHAT_MSG_WHISPER_INFORM" then
        ns.RememberWhisper(sender)
        if event == "CHAT_MSG_WHISPER_INFORM" then ns.OnChatEcho(event, msgArg) end
    elseif ns.ECHO_EVENTS[event] then
        ns.OnChatEcho(event, msgArg)
    elseif event == "CHAT_MSG_SYSTEM" then
        ns.OnSystemMessage(msgArg)
    elseif event == "PLAYER_REGEN_ENABLED" and ns.pending then
        ns.TryPending()
    end
end)
