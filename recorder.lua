local api = require("api")
local UI = require("CooldawnSniffer/ui")
local Tracker = require("CooldawnSniffer/tracker")

-- Diagnostic recorder. While on, it writes down everything the client tells an
-- addon that might give away a mount skill: mana and health changes, buffs
-- coming and going, cast and combat events. While gliding also the speed, the
-- rider's modifiers and what the glider item says. Saved to PATH.

local Recorder = {}

local PATH = "CooldawnSniffer/.data/record.txt"
local SAVE_MS = 3000
local MAX_LINES = 4000

local EVENTS = {
    "SPELLCAST_START", "SPELLCAST_STOP", "SPELLCAST_SUCCEEDED",
    "DYNAMIC_ACTION_EXECUTE", "DYNAMIC_ACTION_BAR_SHOW", "DYNAMIC_ACTION_BAR_HIDE",
    "COMBAT_MSG", "COMBAT_TEXT",
    "SKILL_CHANGED", "SET_UI_MESSAGE", "UPDATE_BINDINGS", "UNIT_EQUIPMENT_CHANGED", "BAG_UPDATE",
}
local UNITS = { "playerpet", "player" }

Recorder.on = false
Recorder.version = "?"     -- set by main.lua

local driver
local lines = {}
local startedAt, saveAcc, dirty = 0, 0, false
local last = {}
local mount, playerName, petId
local glider, spot, spotAt, modifiers, stateAt
local gliderSlot, skillId, seen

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
    local args, mine = {}, glider or (event ~= "COMBAT_MSG" and event ~= "COMBAT_TEXT")
    for i = 1, 16 do
        local v = ({ ... })[i]
        args[i] = type(v) == "table" and "{" .. flat(v) .. "}" or text(v)
        -- Combat is busy: keep only lines that name the player or the mount. In the
        -- air keep everything, as it is not known what a glider skill looks like.
        if v ~= nil and (v == playerName or v == mount or text(v) == petId) then mine = true end
    end
    while args[#args] == "nil" do args[#args] = nil end
    if mine then add("EVENT " .. event .. " | " .. table.concat(args, " | ")) end
end

-- Some glider skills leave no buff; a jump in speed may still show.
-- Logs a value the first time and whenever it changes.
local function changed(label, value)
    if type(value) == "table" then value = flat(value) end
    value = text(value)
    if seen[label] == value then return end
    seen[label] = value
    add(label .. ": " .. value)
end

-- What the glider's item and skill say, and what the target is suffering from.
local function pollGliderSkill()
    if gliderSlot then
        changed("glider item", ask(function() return api.Equipment:GetEquippedItemTooltipInfo(gliderSlot) end))
    end
    if skillId then
        changed("glider skill " .. text(skillId), ask(function() return api.Skill:GetSkillTooltip(skillId) end))
    end
    local ids = {}
    for i = 1, tonumber(ask(function() return api.Unit:UnitDeBuffCount("target") end)) or 0 do
        local debuff = ask(function() return api.Unit:UnitDeBuff("target", i) end)
        if type(debuff) == "table" and debuff.buff_id then
            ids[#ids + 1] = text(debuff.buff_id) .. " " .. buffName(debuff.buff_id)
        end
    end
    table.sort(ids)
    changed("target debuffs", table.concat(ids, ", "))
end

-- Finds the glider without the tracker, so that this still works if that fails.
local function pollGlide()
    local found = nil
    for id, buff in pairs(last.player and last.player.buffs or {}) do
        if string.find(tostring(buff.path), "icon_item_0343") then found = buffName(id) end
    end
    found = found or Tracker.glider
    if not stateAt or now() - stateAt >= 1000 then
        stateAt = now()
        add("tracker: " .. text(Tracker.State()))
    end
    if found ~= glider then
        glider, spot, spotAt, modifiers = found, nil, nil, nil
        gliderSlot, skillId, seen = nil, nil, {}
        add("GLIDER " .. text(glider))
        for slot = 1, glider and 30 or 0 do
            local info = ask(function() return api.Equipment:GetEquippedItemTooltipInfo(slot) end)
            local line = type(info) == "table" and flat(info) or ""
            if type(info) == "table" and info.category == "Glider" then
                gliderSlot, skillId = slot, info.skillType
            end
            if string.find(string.lower(line), "glid") or string.find(line, "[Ww]ing") then
                add("  slot " .. slot .. " " .. line)
                for k, v in pairs(info) do
                    if type(v) == "table" then add("    " .. text(k) .. ": " .. flat(v)) end
                end
            end
        end
    end
    if not glider then return end
    local t = now()
    if not spotAt or t - spotAt >= 200 then
        local at = ask(function() return { api.Unit:UnitWorldPosition("player") } end)
        if at and tonumber(at[1]) and tonumber(at[2]) and tonumber(at[3]) then
            if spot then
                local dx, dy, dz, s = at[1] - spot[1], at[2] - spot[2], at[3] - spot[3], (t - spotAt) / 1000
                add(string.format("glide speed %.1f up %.1f", math.sqrt(dx * dx + dy * dy) / s, dz / s))
            end
            spot = at
        end
        spotAt = t
        pollGliderSkill()
        local mods = ask(function() return api.Unit:UnitModifierInfo("player") end)
        mods = mods ~= nil and flat(mods) or nil
        if mods ~= modifiers then
            modifiers = mods
            add("glide modifiers " .. text(mods))
        end
    end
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
                if string.find(tostring(info.path), "icon_item_") then
                    add("  tracker check: " .. text(Tracker.Explain(b, info.path)))
                end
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
    lines, last, mount, petId, glider, stateAt = {}, {}, nil, nil, nil, nil
    startedAt, saveAcc = now(), 0
    playerName = ask(function() return api.Unit:UnitName("player") end)
    Recorder.on = true
    add("VERSION " .. Recorder.version)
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
    api.Log:Info("[CooldawnSniffer] recording - use your mount or glider skills one at a time.")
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
    for _, fn in ipairs({ poll, pollGlide }) do
        local ok, err = pcall(fn)
        if not ok then add("poll error " .. text(err)) end
    end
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
