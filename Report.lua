-- Dan's Meter Share: turning what a meter window shows into chat lines.
local _, ns = ...

local T = Enum and Enum.DamageMeterType or {}
local S = Enum and Enum.DamageMeterSessionType or {}

-- Same names Blizzard's window shows (its own table is local to Blizzard_DamageMeter).
local function TypeName(t)
    local names = {
        [T.DamageDone] = DAMAGE_METER_TYPE_DAMAGE_DONE, [T.Dps] = DAMAGE_METER_TYPE_DPS,
        [T.HealingDone] = DAMAGE_METER_TYPE_HEALING_DONE, [T.Hps] = DAMAGE_METER_TYPE_HPS,
        [T.Absorbs] = DAMAGE_METER_TYPE_ABSORBS, [T.Interrupts] = DAMAGE_METER_TYPE_INTERRUPTS,
        [T.Dispels] = DAMAGE_METER_TYPE_DISPELS, [T.DamageTaken] = DAMAGE_METER_TYPE_DAMAGE_TAKEN,
        [T.AvoidableDamageTaken] = DAMAGE_METER_TYPE_AVOIDABLE_DAMAGE_TAKEN,
        [T.Deaths] = DAMAGE_METER_TYPE_DEATHS, [T.EnemyDamageTaken] = DAMAGE_METER_TYPE_ENEMY_DAMAGE_TAKEN,
    }
    return (t ~= nil and names[t]) or "Meter"
end

local function IsPerSecondType(t) return t ~= nil and (t == T.Dps or t == T.Hps) end
local function IsCountType(t) return t ~= nil and (t == T.Interrupts or t == T.Dispels or t == T.Deaths) end

local function Secret(v)
    return v ~= nil and issecretvalue ~= nil and issecretvalue(v)
end

-- 1234567 -> "1.23M", 12345 -> "12.3k", 9600 -> "9.6k", 999 -> "999"
function ns.FormatNumber(n)
    n = tonumber(n) or 0
    local a = math.abs(n)
    if a >= 1e9 then return string.format("%.2fB", n / 1e9) end
    if a >= 1e6 then return string.format("%.2fM", n / 1e6) end
    if a >= 1e3 then return string.format("%.1fk", n / 1e3) end
    return string.format("%d", math.floor(n + 0.5))
end

function ns.FormatTime(seconds)
    seconds = math.floor((tonumber(seconds) or 0) + 0.5)
    if seconds >= 3600 then
        return string.format("%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
    end
    return string.format("%d:%02d", seconds / 60, seconds % 60)
end

local function SessionName(sessionType, sessionID)
    if sessionType ~= nil then
        if sessionType == S.Overall then return DAMAGE_METER_OVERALL_SESSION or "Overall" end
        if sessionType == S.Current then return DAMAGE_METER_CURRENT_SESSION or "Current Fight" end
        return "Fight"
    end
    for _, s in ipairs(C_DamageMeter.GetAvailableCombatSessions() or {}) do
        if s.sessionID == sessionID and s.name and s.name ~= "" and not Secret(s.name) then
            return s.name
        end
    end
    return DAMAGE_METER_COMBAT_NUMBER and DAMAGE_METER_COMBAT_NUMBER:format(sessionID) or ("Fight " .. tostring(sessionID))
end

-- Read everything we need from a meter window right now: { meterType, sessionType, sessionID }.
-- Only the window's own getters are used, nothing on it is changed.
function ns.WindowState(window)
    return {
        meterType = window:GetDamageMeterType(),
        sessionType = window:GetSessionType(),
        sessionID = window:GetSessionID(),
    }
end

local function FetchSession(state)
    if state.sessionType ~= nil then
        return C_DamageMeter.GetCombatSessionFromType(state.sessionType, state.meterType)
    elseif state.sessionID ~= nil then
        return C_DamageMeter.GetCombatSessionFromID(state.sessionID, state.meterType)
    end
end

-- Build chat lines for a window state. Returns lines or nil, reason ("empty", "secret", "nometer").
-- limit: number of players, 0 = everyone (capped at ns.MAX_LINES).
function ns.BuildLines(state, limit)
    if not (C_DamageMeter and state) then return nil, "nometer" end
    local ok, session = pcall(FetchSession, state)
    if not ok then return nil, "secret" end
    if not session then return nil, "empty" end
    local sources = session.combatSources
    if Secret(sources) or Secret(session.totalAmount) then return nil, "secret" end
    if type(sources) ~= "table" or #sources == 0 then return nil, "empty" end

    limit = tonumber(limit) or 5
    if limit <= 0 or limit > ns.MAX_LINES then limit = ns.MAX_LINES end
    local t = state.meterType
    local total = tonumber(session.totalAmount) or 0

    local duration = session.durationSeconds
    if (duration == nil or Secret(duration)) and state.sessionType ~= nil then
        duration = C_DamageMeter.GetSessionDurationSeconds(state.sessionType)
    end
    local header = TypeName(t) .. " - " .. SessionName(state.sessionType, state.sessionID)
    if duration and not Secret(duration) and duration > 0 then
        header = header .. " (" .. ns.FormatTime(duration) .. ")"
    end
    local lines = { header .. ":" }

    for i = 1, math.min(limit, #sources) do
        local src = sources[i]
        local name, amount, perSec = src.name, src.totalAmount, src.amountPerSecond
        if Secret(name) or Secret(amount) or Secret(perSec) then return nil, "secret" end
        name = (name and name ~= "") and name or UNKNOWN or "Unknown"
        name = name:gsub("|", "") -- a stray pipe would make the server reject the message
        amount = tonumber(amount) or 0
        perSec = tonumber(perSec) or 0
        local pct = total > 0 and string.format("%.0f%%", amount / total * 100) or nil
        local text
        if t == T.Deaths then
            text = name .. (amount > 1 and (" x" .. ns.FormatNumber(amount)) or "")
        elseif IsCountType(t) then
            text = name .. " " .. ns.FormatNumber(amount) .. (pct and (" (" .. pct .. ")") or "")
        elseif IsPerSecondType(t) then
            text = name .. " " .. ns.FormatNumber(perSec) .. "/s (" .. ns.FormatNumber(amount)
                .. (pct and (", " .. pct) or "") .. ")"
        else
            text = name .. " " .. ns.FormatNumber(amount) .. " (" .. ns.FormatNumber(perSec) .. "/s"
                .. (pct and (", " .. pct) or "") .. ")"
        end
        lines[#lines + 1] = i .. ". " .. text
    end
    return lines
end

-- Share a remembered window state; used both straight from a click and from the after-combat queue.
function ns.ShareSnapshot(snapshot, channel, target)
    local lines, reason = ns.BuildLines(snapshot.state, snapshot.limit)
    if not lines then return false, reason end
    return ns.SendLines(lines, channel, target)
end

function ns.PrimaryWindow()
    return _G.DamageMeterSessionWindow1
end

-- Share what a window shows. limit nil = the saved "how many" choice. For whispers, target is the
-- name to whisper.
function ns.ShareWindow(window, channel, limit, target)
    if not window then ns.Print(ns.ReasonText("nometer")) return end
    local c = ns.CHANNEL_BY_KEY[channel]
    if not c then return end
    if channel == "WHISPER" then
        target = ns.CleanName(target)
        if not target then
            ns.Print("who should I whisper? Pick a name under Whisper, or use /dms w Name.")
            return
        end
        ns.RememberWhisper(target)
        ns.DB().lastWhisper = target
    else
        target = nil
        if not c.avail() then
            ns.Print(ns.ReasonText("channel"))
            return
        end
    end
    ns.DB().lastChannel = channel

    local snapshot = { state = ns.WindowState(window), limit = limit or ns.DB().lines }
    if ns.IsLockedDown() then
        if c.needsClick or ns.ClickOnlyNow() then
            ns.Print("can't post in " .. ns.ChannelText(channel, target) .. " during combat here; click again once combat ends.")
        else
            ns.QueueShare(snapshot, channel, target)
        end
        return
    end
    local ok, reason = ns.ShareSnapshot(snapshot, channel, target)
    if not ok then
        if reason == "secret" and not (c.needsClick or ns.ClickOnlyNow()) then
            ns.QueueShare(snapshot, channel, target)
        else
            ns.Print(ns.ReasonText(reason))
        end
    end
end
