-- Offline checks for Dan's Meter Share with a fake WoW API.
-- Run from the repo root: luajit tests/test_share.lua
local failures, checks = 0, 0
local function Expect(cond, msg)
    checks = checks + 1
    if not cond then
        failures = failures + 1
        io.write("FAIL " .. msg .. "\n")
    end
end
local function Eq(a, b, msg) Expect(a == b, msg .. ": expected [" .. tostring(b) .. "] got [" .. tostring(a) .. "]") end

-- Fake frames ----------------------------------------------------------------------------------
local frames = {}
local FrameMethods = {}
function FrameMethods:SetScript(name, fn) self.scripts[name] = fn end
function FrameMethods:GetScript(name) return self.scripts[name] end
function FrameMethods:RegisterEvent(e) self.events[e] = true end
function FrameMethods:SetPoint(p, rel, rp, x, y) self.points[p] = { rel, rp, x, y } end
function FrameMethods:EnableMouse(on) self.mouse = on end
function FrameMethods:GetFrameLevel() return self.level or 1 end
function FrameMethods:SetFrameLevel(l) self.level = l end
function FrameMethods:GetHeight() return self.height or 18 end
function FrameMethods:GetWidth() return self.width or 18 end
function FrameMethods:SetSize(w, h) self.width, self.height = w, h end
function FrameMethods:SetupMenu(gen) self.menuGen = gen end
function FrameMethods:HookScript(name, fn)
    local old = self.scripts[name]
    self.scripts[name] = function(...) if old then old(...) end fn(...) end
end
function FrameMethods:Hide() self.hidden = true end
function FrameMethods:SetAtlas(a) self.atlas = a end
function FrameMethods:SetTexture(t) self.texture = t end
function FrameMethods:CreateTexture() return NewFrame() end
local function NoOp() end
local Texture = setmetatable({}, { __index = function() return NoOp end })
function FrameMethods:GetPushedTexture() return Texture end
function FrameMethods:GetHighlightTexture() return Texture end
local FrameMeta = { __index = function(_, k)
    if FrameMethods[k] then return FrameMethods[k] end
    if k:match("^%u") then return NoOp end
end }
function NewFrame(name)
    local f = setmetatable({ scripts = {}, events = {}, points = {}, name = name }, FrameMeta)
    frames[#frames + 1] = f
    if name then _G[name] = f end
    return f
end
CreateFrame = function(kind, name, parent, template)
    local f = NewFrame(name)
    f.parent, f.kind, f.template = parent, kind, template
    if template then f.Text = NewFrame() end
    return f
end
-- Like the client seems to: a frame still inside its own OnEvent doesn't get a nested
-- ADDON_ACTION_BLOCKED (echoes are fine here: the real ones arrive later from the server).
function Fire(event, ...)
    for _, f in ipairs(frames) do
        if f.events[event] and f.scripts.OnEvent and not (f.dispatching and event == "ADDON_ACTION_BLOCKED") then
            f.dispatching = true
            f.scripts.OnEvent(f, event, ...)
            f.dispatching = false
        end
    end
end

-- Secure hooks: run the original, then the hook ---------------------------------------------------
hooksecurefunc = function(tbl, method, hook)
    local orig = tbl[method]
    tbl[method] = function(...)
        local r = { orig(...) }
        hook(...)
        return unpack(r)
    end
end

-- Fake game state ---------------------------------------------------------------------------------
local state = {
    combat = false, lockdown = false, secret = false, raid = false, party = true, instance = false,
    guild = true, shift = false, target = nil, time = 100,
}
Enum = {
    DamageMeterType = { DamageDone = 0, Dps = 1, HealingDone = 2, Hps = 3, Absorbs = 4, Interrupts = 5,
        Dispels = 6, DamageTaken = 7, AvoidableDamageTaken = 8, Deaths = 9, EnemyDamageTaken = 10 },
    DamageMeterSessionType = { Overall = 0, Current = 1, Expired = 2 },
}
DAMAGE_METER_TYPE_DAMAGE_DONE = "Damage Done"
DAMAGE_METER_TYPE_DPS = "DPS"
DAMAGE_METER_TYPE_DEATHS = "Deaths"
DAMAGE_METER_TYPE_INTERRUPTS = "Interrupts"
DAMAGE_METER_CURRENT_SESSION = "Current Fight"
DAMAGE_METER_OVERALL_SESSION = "Overall"
DAMAGE_METER_COMBAT_NUMBER = "Combat %d"
PARTY, RAID, GUILD, SAY, WHISPER, INSTANCE_CHAT = "Party", "Raid", "Guild", "Say", "Whisper", "Instance"
LE_PARTY_CATEGORY_HOME, LE_PARTY_CATEGORY_INSTANCE = 1, 2
WOW_PROJECT_CAMELOT, WOW_PROJECT_ID = 99, 99
Constants = { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = " " } }

local SECRET = setmetatable({}, { __tostring = function() return "<secret>" end })
issecretvalue = function(v) return v == SECRET end
local function S(v) if state.secret then return SECRET end return v end

local sources = {
    { name = "Healy Dan", totalAmount = 1234567, amountPerSecond = 12100, isLocalPlayer = true },
    { name = "Tanky Bob", totalAmount = 980400, amountPerSecond = 9600 },
    { name = "Zap|Mage", totalAmount = 600000, amountPerSecond = 5900 },
    { name = "Fourth", totalAmount = 400000, amountPerSecond = 3900 },
    { name = "Fifth", totalAmount = 300000, amountPerSecond = 2900 },
    { name = "Sixth", totalAmount = 120000, amountPerSecond = 1200 },
}
local function SessionData()
    local out, total = {}, 0
    for i, s in ipairs(sources) do
        total = total + s.totalAmount
        out[i] = { name = S(s.name), totalAmount = S(s.totalAmount), amountPerSecond = S(s.amountPerSecond) }
    end
    return { combatSources = out, totalAmount = S(total), maxAmount = S(sources[1] and sources[1].totalAmount or 0),
        durationSeconds = 102 }
end
local fetched = {}
C_DamageMeter = {
    GetCombatSessionFromType = function(st, t) fetched[#fetched + 1] = { "type", st, t } return SessionData() end,
    GetCombatSessionFromID = function(id, t) fetched[#fetched + 1] = { "id", id, t } return SessionData() end,
    GetSessionDurationSeconds = function() return 102 end,
    GetAvailableCombatSessions = function() return { { sessionID = 7, name = "Hogger", durationSeconds = 30 } } end,
}

-- The fake server echoes each message back (CHAT_MSG_<type>) right away, unless state.holdEcho
-- is set; then echoes wait until ConfirmAll()/EchoNext() deliver them.
local sent = {}
local ECHO = { PARTY = "CHAT_MSG_PARTY", RAID = "CHAT_MSG_RAID", GUILD = "CHAT_MSG_GUILD", SAY = "CHAT_MSG_SAY",
    INSTANCE_CHAT = "CHAT_MSG_INSTANCE_CHAT", WHISPER = "CHAT_MSG_WHISPER_INFORM" }
local unechoed = {}
local function Echo(s) Fire(ECHO[s.chat], s.msg, s.chat == "WHISPER" and s.to or "Healy Dan") end
-- state.needsHW: the game only allows sends during a click (state.hw); others fire
-- ADDON_ACTION_BLOCKED during the call and nothing goes out, like the real client.
C_ChatInfo = {
    SendChatMessage = function(msg, chatType, _, target)
        if state.needsHW and not state.hw then
            Fire("ADDON_ACTION_BLOCKED", "DansMeterShare", "UNKNOWN()")
            return
        end
        local s = { msg = msg, chat = chatType, to = target }
        sent[#sent + 1] = s
        if state.holdEcho then unechoed[#unechoed + 1] = s else Echo(s) end
    end,
    InChatMessagingLockdown = function() return state.lockdown end,
}
InCombatLockdown = function() return state.combat end
Enum.AddOnRestrictionType = { Combat = 0, Encounter = 1, ChallengeMode = 2, PvPMatch = 3, Map = 4, Chat = 5 }
C_RestrictedActions = { IsAddOnRestrictionActive = function(t) return t == 4 and state.mapRestricted == true end }
IsInInstance = function() return state.mapRestricted == true, state.mapRestricted and "party" or "none" end
IsInGroup = function(cat) if cat == LE_PARTY_CATEGORY_INSTANCE then return state.instance end return state.party end
IsInRaid = function() return state.raid end
IsInGuild = function() return state.guild end
IsShiftKeyDown = function() return state.shift end
UnitExists = function(u) return u == "target" and state.target ~= nil end
UnitIsPlayer = function() return true end
UnitIsUnit = function() return false end
UnitIsFriend = function() return true end
UnitName = function(u)
    if u == "target" and state.target then return state.target[1], state.target[2] end
    return "Healy", "Dan"
end
GetTime = function() return state.time end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local printed = {}
print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
SlashCmdList = {}
CreateFromMixins = function(...)
    local t = {}
    for _, m in ipairs({ ... }) do for k, v in pairs(m) do t[k] = v end end
    return t
end
MenuStyle2Mixin = { Generate = function() end, GetInset = function() return { left = 3, top = 6, right = 3, bottom = 7 } end }
StaticPopupDialogs = {}
local popup = { shown = nil }
StaticPopup_Show = function(which, _, _, data) popup.shown, popup.data = which, data end
GameTooltip_SetTitle = function(tooltip, text) tooltip.title = text end
Ambiguate = function(name) return (name:gsub("%-Camelot$", "")) end
GameTooltip = NewFrame("GameTooltip")
GameTooltip_Hide = NoOp
C_AddOns = { IsAddOnLoaded = function(n) return n == "Blizzard_DamageMeter" and _G.DamageMeter ~= nil end }

local tickers = {}
local timers = {}
C_Timer = { After = function(sec, fn) timers[#timers + 1] = { at = state.time + sec, fn = fn } end,
NewTicker = function(_, fn)
    local t = { fn = fn, cancelled = false }
    function t:Cancel() self.cancelled = true end
    tickers[#tickers + 1] = t
    return t
end }
-- Advance fake time and run due C_Timer.After callbacks.
local function Advance(sec)
    state.time = state.time + sec
    local due = {}
    for i = #timers, 1, -1 do
        if timers[i].at <= state.time then table.insert(due, 1, table.remove(timers, i)) end
    end
    for _, t in ipairs(due) do t.fn() end
end
-- Deliver held echoes one by one, until nothing new goes out.
local function EchoNext()
    local s = table.remove(unechoed, 1)
    if s then Echo(s) end
end
local function ConfirmWhispers()
    while #unechoed > 0 do EchoNext() end
end
local function Tick()
    for _, t in ipairs(tickers) do if not t.cancelled then t.fn() end end
end

-- Fake menu: record what the generator builds ------------------------------------------------------
local lastMenu
function NewDesc()
    local d = { items = {} }
    function d:CreateTitle(text) local i = { kind = "title", text = text } self.items[#self.items + 1] = i return i end
    function d:CreateDivider() self.items[#self.items + 1] = { kind = "divider" } end
    function d:CreateButton(text, fn)
        local i = NewDesc()
        i.kind, i.text, i.fn, i.enabled = "button", text, fn, true
        function i:SetEnabled(on) self.enabled = on end
        function i:SetTooltip(f) self.tooltip = f end
        self.items[#self.items + 1] = i
        return i
    end
    function d:CreateRadio(text, isSel, setSel, data)
        local i = { kind = "radio", text = text, isSel = isSel, setSel = setSel, data = data }
        self.items[#self.items + 1] = i
        return i
    end
    return d
end
local atlases = { ["chatframe-button-icon-TTS"] = true }
C_Texture = { GetAtlasInfo = function(a) return atlases[a] and {} or nil end }
local function MenuItem(text, menu)
    for _, i in ipairs((menu or lastMenu).items) do if i.text == text then return i end end
end

-- Fake Blizzard damage meter windows -----------------------------------------------------------------
local function NewWindow(index, meterType, sessionType, sessionID)
    local w = NewFrame("DamageMeterSessionWindow" .. index)
    w.SessionDropdown = NewFrame()
    w.DamageMeterTypeDropdown = NewFrame()
    w.DamageMeterTypeDropdown.TypeName = NewFrame()
    w.meterType, w.sessionType, w.sessionID, w.nonInteractive = meterType, sessionType, sessionID, false
    function w:GetDamageMeterType() return self.meterType end
    function w:GetSessionType() return self.sessionType end
    function w:GetSessionID() return self.sessionID end
    function w:IsNonInteractive() return self.nonInteractive end
    function w:SetNonInteractive(on) self.nonInteractive = on end
    return w
end
DamageMeter = NewFrame("DamageMeter")
local win1 = NewWindow(1, Enum.DamageMeterType.DamageDone, Enum.DamageMeterSessionType.Current, nil)
function DamageMeter:SetupSessionWindow(index, data)
    data.sessionWindow = data.sessionWindow or NewWindow(index, Enum.DamageMeterType.Dps, nil, 7)
end

-- Load the addon -----------------------------------------------------------------------------------
local ns = {}
for _, file in ipairs({ "Core.lua", "Report.lua", "Button.lua" }) do
    local chunk = assert(loadfile(file))
    chunk("DansMeterShare", ns)
end
Fire("PLAYER_LOGIN")

local function ButtonFor(window)
    for _, f in ipairs(frames) do if f.window == window then return f end end
end
-- A click on a DropdownButton: shift-clicks go to OnMouseDown only (Blizzard's dropdown ignores
-- them); plain clicks build the menu from the generator given to SetupMenu.
local function Click(button)
    if button.scripts.OnMouseDown then button.scripts.OnMouseDown(button, "LeftButton") end
    if not state.shift then
        lastMenu = NewDesc()
        button.menuGen(button, lastMenu)
    end
end
local function Reset() sent = {} printed = {} end

-- Number formatting -------------------------------------------------------------------------------
Eq(ns.FormatNumber(1234567), "1.23M", "millions")
Eq(ns.FormatNumber(980400), "980.4k", "hundreds of thousands")
Eq(ns.FormatNumber(1234), "1.2k", "thousands")
Eq(ns.FormatNumber(999), "999", "small numbers")
Eq(ns.FormatNumber(3.2e9), "3.20B", "billions")
Eq(ns.FormatTime(102), "1:42", "fight time")
Eq(ns.FormatTime(3725), "1:02:05", "long fight time")

-- Button is attached left of the session dropdown, label re-anchored --------------------------------
local b1 = ButtonFor(win1)
Expect(b1 ~= nil, "main window gets a share button")
Expect(b1 and b1.points.RIGHT and b1.points.RIGHT[1] == win1.SessionDropdown, "button sits left of the session dropdown")
Expect(win1.DamageMeterTypeDropdown.TypeName.points.RIGHT[1] == b1, "type label ends at the button")
Eq(b1 and b1.kind, "DropdownButton", "button is a dropdown like its neighbours")
Eq(b1 and b1.template, "WowStyle2DropdownTemplate", "same template as the session dropdown")
Eq(b1 and b1.height, 18, "same height as the session dropdown")
Eq(b1 and b1.width, 18, "same width as the session dropdown")
Eq(b1 and b1.points.RIGHT[3], -6, "6px gap to the session dropdown, same as session box to gear")
Expect(b1 and b1.Text.hidden, "template text hidden; the icon replaces it")
Eq(b1 and b1.Icon.atlas, "chatframe-button-icon-TTS", "icon uses the chat atlas when it exists")
Eq(b1 and b1.menuMixin, ns.MenuMixin, "menu uses our padded style")
Eq(ns.MenuMixin.Generate, MenuStyle2Mixin.Generate, "same background art as the session menu")
Expect(ns.MenuMixin:GetInset().left > MenuStyle2Mixin.GetInset().left, "more side padding than Blizzard's style 2")
for k in pairs(win1) do
    Expect(type(k) ~= "string" or not k:match("^Dans"), "nothing of ours written into Blizzard's window: " .. tostring(k))
end

-- A new secondary window also gets one
DamageMeter:SetupSessionWindow(2, {})
local win2 = _G.DamageMeterSessionWindow2
Expect(ButtonFor(win2) ~= nil, "a window created later gets a share button")
DamageMeter:SetupSessionWindow(2, { sessionWindow = win2 })
local count = 0
for _, f in ipairs(frames) do if f.window == win2 then count = count + 1 end end
Eq(count, 1, "setting up the same window again doesn't add a second button")

-- Non-interactive windows don't take clicks on our button either
win1:SetNonInteractive(true)
Eq(b1.mouse, false, "button follows non-interactive mode")
win1:SetNonInteractive(false)
Eq(b1.mouse, true, "button follows interactive mode")

-- Menu contents ----------------------------------------------------------------------------------
Click(b1)
Expect(lastMenu ~= nil, "click opens a menu")
Eq(MenuItem("Party").enabled, true, "party enabled in a party")
Eq(MenuItem("Raid").enabled, false, "raid disabled outside a raid")
Eq(MenuItem("Instance").enabled, false, "instance disabled outside an instance group")
Eq(MenuItem("Guild").enabled, true, "guild enabled in a guild")
Eq(MenuItem("Whisper target"), nil, "no whisper target entry")
Expect(MenuItem("Whisper") ~= nil, "whisper submenu always there")
Expect(MenuItem("Top 5").isSel(), "top 5 is the default")
MenuItem("Top 3").setSel()
Eq(ns.db.lines, 3, "choosing top 3 saves it")
Eq(DansMeterShareDB.lines, 3, "saved in SavedVariables")
Expect(not MenuItem("Top 5").isSel() and MenuItem("Top 3").isSel(), "radio follows the choice")

-- Sharing: current fight, damage done, top 3 -----------------------------------------------------------
Reset()
MenuItem("Party").fn()
Eq(#sent, 4, "header + 3 lines")
Eq(sent[1].msg, "Damage Done - Current Fight (1:42):", "header line")
Eq(sent[2].msg, "1. Healy Dan 1.23M (12.1k/s, 34%)", "first line")
Eq(sent[3].msg, "2. Tanky Bob 980.4k (9.6k/s, 27%)", "second line")
Eq(sent[4].msg, "3. ZapMage 600.0k (5.9k/s, 17%)", "pipe stripped from names")
Eq(sent[1].chat, "PARTY", "sent to party")
Eq(ns.db.lastChannel, "PARTY", "last channel remembered")
Eq(fetched[#fetched][1], "type", "current session read by type")
Eq(fetched[#fetched][2], Enum.DamageMeterSessionType.Current, "current session type passed")

-- Everyone, but capped
ns.db.lines = 0
Reset()
MenuItem("Guild").fn()
Eq(#sent, 7, "all = header + 6 players")
Eq(sent[1].chat, "GUILD", "sent to guild")
local many = {}
for i = 1, 60 do many[i] = { name = "P" .. i, totalAmount = 1000 - i, amountPerSecond = 1 } end
local saved = sources
sources = many
Reset()
MenuItem("Guild").fn()
Eq(#sent, 1 + ns.MAX_LINES, "all is capped at MAX_LINES")
sources = saved

-- Shift-click repeats the last channel without the menu
ns.db.lines = 2
lastMenu = nil
state.shift = true
Reset()
Click(b1)
Eq(lastMenu, nil, "shift-click doesn't open the menu")
Eq(#sent, 3, "shift-click shares header + 2")
Eq(sent[1].chat, "GUILD", "shift-click uses the last channel")
state.shift = false

-- Secondary window: DPS of a past fight by ID ------------------------------------------------------------
local b2 = ButtonFor(win2)
Click(b2)
Reset()
MenuItem("Party").fn()
Eq(sent[1].msg, "DPS - Hogger (1:42):", "past fight named from the session list")
Eq(sent[2].msg, "1. Healy Dan 12.1k/s (1.23M, 34%)", "dps shows per second first")
Eq(fetched[#fetched][1], "id", "past fight read by ID")
Eq(fetched[#fetched][2], 7, "session ID passed")

-- Deaths and interrupts formats
win2.meterType = Enum.DamageMeterType.Deaths
sources = { { name = "Healy Dan", totalAmount = 2, amountPerSecond = 0 }, { name = "Tanky Bob", totalAmount = 1, amountPerSecond = 0 } }
Reset()
MenuItem("Party").fn()
Eq(sent[2].msg, "1. Healy Dan x2", "deaths shows count when more than one")
Eq(sent[3].msg, "2. Tanky Bob", "single death just the name")
win2.meterType = Enum.DamageMeterType.Interrupts
Reset()
MenuItem("Party").fn()
Eq(sent[2].msg, "1. Healy Dan 2 (67%)", "interrupts count and share")
sources = saved
win2.meterType = Enum.DamageMeterType.Dps

-- Whisper by name
state.target = { "Healy", "Ann" }
Click(b1)
Eq(MenuItem("Whisper target"), nil, "targeting someone doesn't bring back a whisper target entry")
state.target = nil
Reset()
ns.ShareWindow(win1, "WHISPER", nil, "Tanky Bob")
Eq(sent[1].chat, "WHISPER", "whisper chat type")
Eq(sent[1].to, "Tanky Bob", "whisper goes to the given name")

-- Lines go one at a time, title first, each after the game echoes the previous one
ns.db.lines = 3
state.holdEcho = true
Reset()
ns.ShareWindow(win1, "WHISPER", nil, "Tanky Bob")
Eq(#sent, 1, "only the title goes out before the game confirms it")
Eq(sent[1].msg, "Damage Done - Current Fight (1:42):", "title is the first whisper")
Fire("CHAT_MSG_WHISPER_INFORM", "unrelated whisper", "Tanky Bob")
Eq(#sent, 1, "an unrelated whisper doesn't count as the echo")
EchoNext()
Eq(#sent, 2, "next line after the echo")
Eq(sent[2].msg:sub(1, 3), "1. ", "then the first player")
ConfirmWhispers()
Eq(#sent, 4, "all lines sent once confirmed")
Eq(sent[4].msg:sub(1, 3), "3. ", "in order")
Eq(ns.sendChain, nil, "chain done")

-- No echo: the rest is sent anyway after the timeout
unechoed = {}
Reset()
ns.ShareWindow(win1, "WHISPER", nil, "Tanky Bob")
Advance(1)
Eq(#sent, 1, "waits for the confirmation")
Advance(3)
Eq(#sent, 4, "sends the rest after the timeout instead of losing it")
Eq(ns.sendChain, nil, "chain cleared after the timeout")

unechoed = {}
-- Player not found: stop instead of erroring once per line
ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
Reset()
ns.ShareWindow(win1, "WHISPER", nil, "Nobody Here")
Fire("CHAT_MSG_SYSTEM", "No player named 'Nobody Here' is currently playing.")
Eq(ns.sendChain, nil, "stops when the player isn't online")
Advance(5)
Eq(#sent, 1, "nothing more sent to a player who isn't online")
Expect(ns.db.recentWhispers[1] ~= "Nobody Here", "a name that isn't online is dropped from recent")

-- Party/guild are paced the same way
unechoed = {}
Reset()
ns.ShareWindow(win1, "GUILD")
Eq(#sent, 1, "guild: title first, then waits")
Eq(sent[1].msg, "Damage Done - Current Fight (1:42):", "guild title first")
Fire("CHAT_MSG_GUILD", "1. someone else talking", "Other Guy")
Eq(#sent, 1, "someone else's guild message doesn't advance it")
ConfirmWhispers()
Eq(#sent, 4, "guild: all lines after echoes")
Eq(sent[2].msg:sub(1, 3), "1. ", "guild in order")
unechoed = {}
Reset()
ns.ShareWindow(win1, "PARTY")
Fire("CHAT_MSG_PARTY_LEADER", sent[1].msg, "Healy Dan")
Eq(#sent, 2, "party leader echo counts too")
unechoed = {}
ns.sendChain = nil

-- Say still goes out all at once (it needs the click)
Reset()
ns.ShareWindow(win1, "SAY")
Eq(#sent, 4, "say sends everything in the same click")
Eq(sent[1].msg, "Damage Done - Current Fight (1:42):", "title first in say")
unechoed = {}
state.holdEcho = false

-- Sends and echoes are logged for /dms debug
local log = ns.db.log
Expect(#log > 0 and #log <= 40, "log kept and capped")
Expect(log[#log]:find("sent SAY 3%. "), "log records sends: " .. tostring(log[#log]))
local foundEcho = false
for _, e in ipairs(log) do if e:find(" echo GUILD ") then foundEcho = true end end
Expect(foundEcho, "log records echoes")
Reset()
SlashCmdList.DANSMETERSHARE("debug")
Expect(#printed > 1, "/dms debug prints the log")
ns.db.lines = 2

-- Recent whispers: newest first, deduped, capped, filled from chat events too
Eq(ns.db.recentWhispers[1], "Tanky Bob", "whispered name remembered")
Fire("CHAT_MSG_WHISPER", "hi", "Healy Ann-Camelot")
Fire("CHAT_MSG_WHISPER_INFORM", "yo", "Tanky Bob")
Eq(ns.db.recentWhispers[1], "Tanky Bob", "re-whispered name moves to the top")
Eq(ns.db.recentWhispers[2], "Healy Ann", "incoming whisper remembered, own realm dropped")
Eq(#ns.db.recentWhispers, 2, "no duplicates")
Fire("CHAT_MSG_WHISPER", "secret", SECRET)
Eq(#ns.db.recentWhispers, 2, "hidden sender names are ignored")
for i = 1, 8 do Fire("CHAT_MSG_WHISPER", "x", "Person" .. i) end
Eq(#ns.db.recentWhispers, ns.MAX_RECENT_WHISPERS, "recent list capped")
Eq(ns.db.recentWhispers[1], "Person8", "newest first")

-- Submenu lists recent names (shortened if very long) and a type-a-name entry
Fire("CHAT_MSG_WHISPER", "x", "Averyveryverylongname Withanevenlongersurname")
Click(b1)
local sub = MenuItem("Whisper")
Expect(MenuItem("Person8", sub) ~= nil, "recent name in the whisper submenu")
local long = sub.items[1]
Expect(#long.text <= 22 and long.text:sub(-3) == "...", "long name shortened in the menu: " .. long.text)
Reset()
long.fn()
Eq(sent[1].to, "Averyveryverylongname Withanevenlongersurname", "shortened entry still whispers the full name")
Reset()
MenuItem("Person8", sub).fn()
Eq(sent[1].to, "Person8", "recent entry whispers that person")
MenuItem("Type a name...", sub).fn()
Eq(popup.shown, "DANSMETERSHARE_WHISPER", "type a name opens the name box")
local dlg = StaticPopupDialogs.DANSMETERSHARE_WHISPER
local box = { text = "  Healy Ann  " }
function box:GetText() return self.text end
local dialog = { GetEditBox = function() return box end }
Reset()
dlg.OnAccept(dialog, popup.data)
Eq(sent[1] and sent[1].to, "Healy Ann", "typed name whispered (trimmed)")
Eq(ns.db.recentWhispers[1], "Healy Ann", "typed name goes to the top of recent")
box.text = "   "
Reset()
dlg.OnAccept(dialog, popup.data)
Eq(#sent, 0, "empty name sends nothing")

-- Shift-click repeats the whisper to the same person, even without a target
ns.db.lines = 2
state.shift = true
Reset()
Click(b1)
Eq(sent[1] and sent[1].to, "Healy Ann", "shift-click whispers the last person again")
state.shift = false

-- Empty meter
local before = sources
sources = {}
Reset()
ns.ShareWindow(win1, "PARTY")
Eq(#sent, 0, "nothing sent when the meter is empty")
Expect(printed[1] and printed[1]:find("nothing to share"), "empty meter explained")
sources = before

-- Channel not available
Reset()
ns.ShareWindow(win1, "RAID")
Eq(#sent, 0, "nothing sent to raid when not in one")
Expect(printed[1] and printed[1]:find("can't talk"), "unavailable channel explained")

-- Combat: queued, sent when combat ends --------------------------------------------------------------
state.combat, state.secret = true, true
Reset()
ns.ShareWindow(win1, "PARTY")
Eq(#sent, 0, "nothing sent during combat")
Expect(ns.pending ~= nil, "share queued during combat")
Expect(printed[1] and printed[1]:find("when combat ends"), "queue explained")
Tick()
Eq(#sent, 0, "ticker waits while in combat")
state.combat = false
-- numbers stay hidden for a moment after combat
Fire("PLAYER_REGEN_ENABLED")
Eq(#sent, 0, "still hidden right after combat: waits")
Expect(ns.pending ~= nil, "still queued while numbers are hidden")
state.secret = false
state.time = state.time + 1
Tick()
Eq(#sent, 3, "sent once numbers are readable")
Eq(sent[1].chat, "PARTY", "queued share goes to the chosen channel")
Eq(ns.pending, nil, "queue cleared after sending")

-- Gives up if numbers never become readable
state.combat, state.secret = true, true
Reset()
ns.ShareWindow(win1, "PARTY")
state.combat = false
Fire("PLAYER_REGEN_ENABLED")
state.time = state.time + 20
Tick()
Eq(ns.pending, nil, "queue gives up after the timeout")
Expect(printed[#printed]:find("hiding"), "giving up explained")
state.secret = false

-- Say can't be queued (needs a click)
state.combat = true
Reset()
ns.ShareWindow(win1, "SAY")
Eq(ns.pending, nil, "say isn't queued")
Expect(printed[1]:find("click again"), "say in combat explained")
state.combat = false

-- Chat lockdown (encounters) queues too
state.lockdown = true
Reset()
ns.ShareWindow(win1, "PARTY")
Expect(ns.pending ~= nil, "chat lockdown queues")
state.lockdown = false
Tick()
Eq(#sent, 3, "sent after chat lockdown ends")

-- Slash command --------------------------------------------------------------------------------------
Reset()
SlashCmdList.DANSMETERSHARE("lines 10")
Eq(ns.db.lines, 10, "/dms lines 10")
SlashCmdList.DANSMETERSHARE("lines all")
Eq(ns.db.lines, 0, "/dms lines all")
ns.db.lines = 5
Reset()
SlashCmdList.DANSMETERSHARE("p 2")
Eq(#sent, 3, "/dms p 2 shares top 2 of the main window")
Eq(sent[1].chat, "PARTY", "/dms p goes to party")
Reset()
SlashCmdList.DANSMETERSHARE("g")
Eq(#sent, 6, "/dms g uses the saved line count")
Reset()
SlashCmdList.DANSMETERSHARE("w Healy Ann 3")
ConfirmWhispers()
Eq(sent[1] and sent[1].to, "Healy Ann", "/dms w name keeps the name's case and spaces")
Eq(#sent, 4, "/dms w name 3 shares top 3")
Reset()
SlashCmdList.DANSMETERSHARE("whisper Tanky Bob")
ConfirmWhispers()
Eq(sent[1] and sent[1].to, "Tanky Bob", "/dms whisper name without a count")
Eq(#sent, 6, "/dms whisper name uses the saved count")
Reset()
state.target = { "Tanky", "Bob" }
SlashCmdList.DANSMETERSHARE("w")
Eq(#sent, 0, "/dms w with no name sends nothing, even with a target")
Expect(printed[#printed]:find("who should I whisper"), "/dms w without a name explained")
state.target = nil
Reset()
SlashCmdList.DANSMETERSHARE("")
Expect(#printed > 0 and #sent == 0, "/dms alone prints help")

-- Blocked sends: the game only lets us post from a click here -----------------------------------------
local function ClickShare(...) state.hw = true ns.ShareWindow(...) state.hw = false end
ns.db.lines = 3
state.needsHW, state.holdEcho = true, true
unechoed = {}
Reset()
ClickShare(win1, "GUILD")
Eq(#sent, 1, "blocked: the title goes out from the click")
EchoNext()
Eq(#sent, 1, "blocked: the echo-driven line is refused by the game")
Eq(ns.sendChain, nil, "blocked: chain stops instead of retrying")
Expect(ns.clickOnly, "blocked: remembers that only clicks work here")
Expect(printed[#printed]:find("straight from a click"), "blocked: explained once")
Expect(ns.db.log[#ns.db.log]:find("blocked UNKNOWN%(%) Combat=false .*Map=false"), "blocked: logged with the restriction state: " .. ns.db.log[#ns.db.log])
local nPrinted = #printed
Advance(5)
Eq(#printed, nPrinted, "blocked: no timeout spam afterwards")
Reset()
ClickShare(win1, "GUILD")
Eq(#sent, 4, "after a block, the next click sends the whole report at once")
Eq(sent[1].msg:sub(-1), ":", "  title first")
Eq(sent[4].msg:sub(1, 3), "3. ", "  in order")
-- combat queue can't send from a timer here
state.combat = true
Reset()
ClickShare(win1, "GUILD")
Eq(ns.pending, nil, "click-only place: not queued for after combat")
Expect(printed[1]:find("click again"), "click-only place: asked to click after combat")
state.combat = false
-- a new zone tries pacing again
Fire("ZONE_CHANGED_NEW_AREA")
Expect(not ns.clickOnly, "zone change forgets the block")
-- restricted map known up front: no block at all
state.mapRestricted = true
Reset()
ClickShare(win1, "GUILD")
Eq(#sent, 4, "restricted map: whole report in the click")
Expect(not ns.clickOnly, "restricted map: nothing was blocked")
-- a queued share whose place became click-only is dropped with a hint
state.mapRestricted = false
state.combat = true
Reset()
ClickShare(win1, "GUILD")
Expect(ns.pending ~= nil, "normal place: queued during combat")
state.combat, state.mapRestricted = false, true
Tick()
Eq(ns.pending, nil, "queued share dropped when only clicks work")
Eq(#sent, 0, "  nothing sent from the timer")
Expect(printed[#printed]:find("click the share button again"), "  asked to click")
state.needsHW, state.holdEcho, state.mapRestricted = false, false, false
unechoed = {}
ns.sendChain = nil
ns.clickOnly = false

-- Settings survive a reload
DansMeterShareDB = { lines = 10, lastChannel = "RAID" }
ns.db = nil
ns.LoadSettings()
Eq(ns.db.lines, 10, "saved line count loads")
DansMeterShareDB = { lines = "bad" }
ns.LoadSettings()
Eq(ns.db.lines, 5, "bad saved value falls back to 5")

io.write(string.format("%d checks, %d failures\n", checks, failures))
os.exit(failures == 0 and 0 or 1)
