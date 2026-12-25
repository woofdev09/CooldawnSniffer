local api = require("api")
local UI = require("CooldawnSniffer/ui")

-- Diagnostic recorder. While on, it writes down everything the client tells an
-- addon that might give away a mount skill: mana and health changes, buffs
-- coming and going, cast and combat events. Saved to PATH in the Addon folder.

local Recorder = {}

local PATH = "CooldawnSniffer_record.lua"
local SAVE_MS = 3000
local MAX_LINES = 4000

local EVENTS = {
    "SPELLCAST_START", "SPELLCAST_STOP", "SPELLCAST_SUCCEEDED",
    "DYNAMIC_ACTION_EXECUTE", "DYNAMIC_ACTION_BAR_SHOW", "DYNAMIC_ACTION_BAR_HIDE",
    "COMBAT_MSG", "COMBAT_TEXT",
}
local UNITS = { "playerpet", "player" }

Recorder.on = false

local driver
local lines = {}
local startedAt, saveAcc, dirty = 0, 0, false
local last = {}
local mount, playerName, petId

local function now()
    return tonumber(api.Time:GetUiMsec()) or 0
end

local function text(v)
    if type(v) == "number" and v == math.floor(v) and v > -1e15 and v < 1e15 then
        return string.format("%.0f", v)
    end
    v = string.gsub(tostring(v), "\\", "/")
    return (string.gsub(v, "[\"%c]", ""))
end

local function flat(t)
    if type(t) ~= "table" then return text(t) end
    local parts = {}
    for k, v in pairs(t) do
        parts[#parts + 1] = text(k) .. "=" .. (type(v) == "table" and "{..}" or text(v))
    end
    table.sort(parts)
    return table.concat(parts, " ")
end

local function add(line)
    if #lines >= MAX_LINES then return end
    lines[#lines + 1] = string.format("%.2f ", (now() - startedAt) / 1000) .. line
    dirty = true
end

local function save()
    saveAcc = 0
    if not dirty then return end
    dirty = false
    local ok, err = pcall(function() api.File:Write(PATH, { version = 1, lines = lines }) end)
    if not ok then api.Log:Err("[CooldawnSniffer] record save: " .. tostring(err)) end
end

local function ask(fn)
    local ok, v = pcall(fn)
    if ok then return v end
    return nil
end

local function readBuffs(unit)
    local found = {}
    ask(function()
        for i = 1, (api.Unit:UnitBuffCount(unit) or 0) do
            local b = api.Unit:UnitBuff(unit, i)
            if b and b.buff_id then found[text(b.buff_id)] = b end
        end
    end)
    return found
end

local function buffName(id)
    local info = ask(function() return api.Ability:GetBuffTooltip(tonumber(id), 1) end)
    return type(info) == "table" and text(info.name) or "?"
end

local function onEvent(event, ...)
    if not Recorder.on then return end
    local args, mine = {}, event ~= "COMBAT_MSG" and event ~= "COMBAT_TEXT"
    for i = 1, 16 do
        local v = ({ ... })[i]
        args[i] = type(v) == "table" and "{" .. flat(v) .. "}" or text(v)
        -- Combat is busy: keep only lines that name the player or the mount.
        if v ~= nil and (v == playerName or v == mount or text(v) == petId) then mine = true end
    end
    while args[#args] == "nil" do args[#args] = nil end
    if mine then add("EVENT " .. event .. " | " .. table.concat(args, " | ")) end
end

local function poll()
    local name = ask(function() return api.Unit:UnitName("playerpet") end)
    local id = ask(function() return api.Unit:GetUnitId("playerpet") end)
    id = id ~= nil and text(id) or nil
    if name ~= mount or id ~= petId then
        mount, petId = name, id
        add("MOUNT " .. text(name) .. " id " .. text(id))
        if id then
            add("  UnitInfo " .. flat(ask(function() return api.Unit:UnitInfo("playerpet") end)))
            add("  InfoById " .. flat(ask(function() return api.Unit:GetUnitInfoById(
                api.Unit:GetUnitId("playerpet")) end)))
        end
    end
    for _, unit in ipairs(UNITS) do
        local was = last[unit] or {}
        local cur = {
            mana = ask(function() return api.Unit:UnitMana(unit) end),
            maxmana = ask(function() return api.Unit:UnitMaxMana(unit) end),
            hp = ask(function() return api.Unit:UnitHealth(unit) end),
            buffs = readBuffs(unit),
        }
        for _, key in ipairs({ "mana", "maxmana", "hp" }) do
            if cur[key] ~= was[key] then
                add(unit .. " " .. key .. " " .. text(was[key]) .. " > " .. text(cur[key]))
            end
        end
        for b, info in pairs(cur.buffs) do
            if not (was.buffs and was.buffs[b]) then
                add(unit .. " +buff " .. b .. " " .. buffName(b) .. " | " .. flat(info))
            end
        end
        for b in pairs(was.buffs or {}) do
            if not cur.buffs[b] then add(unit .. " -buff " .. b) end
        end
        last[unit] = cur
    end
end

function Recorder.Start()
    if Recorder.on then return end
    lines, last, mount, petId = {}, {}, nil, nil
    startedAt, saveAcc = now(), 0
    playerName = ask(function() return api.Unit:UnitName("player") end)
    Recorder.on = true
    if not driver then
        driver = api.Interface:CreateEmptyWindow("cdsniffer_recorder")
        driver:SetExtent(1, 1)
        driver:AddAnchor("TOPLEFT", "UIParent", 0, 0)
        UI.SetPickable(driver, false)
        driver:SetHandler("OnEvent", function(_, event, ...)
            pcall(onEvent, event, ...)
        end)
        for _, event in ipairs(EVENTS) do
            if not pcall(function() driver:RegisterEvent(event) end) then
                add("cannot listen to " .. event)
            end
        end
        driver:Show(true)
    end
    api.Log:Info("[CooldawnSniffer] recording - use your mount skills one at a time.")
end

function Recorder.Stop()
    if not Recorder.on then return end
    add("STOP")
    Recorder.on = false
    save()
    api.Log:Info("[CooldawnSniffer] recorded " .. #lines .. " lines to " .. PATH)
end

-- What the tracker made of it, next to the raw signals.
function Recorder.Note(line)
    if Recorder.on then add(text(line)) end
end

-- Every frame, so a quick dip in mana is not missed.
function Recorder.Tick(dt)
    if not Recorder.on then return end
    local ok, err = pcall(poll)
    if not ok then add("poll error " .. text(err)) end
    saveAcc = saveAcc + dt
    if saveAcc >= SAVE_MS then save() end
end

function Recorder.Free()
    Recorder.Stop()
    if driver then
        driver:Show(false)
        pcall(function() api.Interface:Free(driver) end)
        driver = nil
    end
end

return Recorder
