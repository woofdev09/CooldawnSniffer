local api = require("api")
local Store = require("CooldawnSniffer/store")

-- The client does not tell addons when a mount skill is used or what its real
-- cooldown is, so use is inferred, and the countdown runs for the seconds
-- entered in the settings. Two signals give a skill away:
--
--   * its buff APPEARING, on the mount or on the rider (Dash, for one);
--   * the mount's MANA dropping, for skills that leave no buff. Mana otherwise
--     only creeps up a few points a tick, and each skill costs its own amount.
--
-- Recorded in game: the drop lands 0.1s after the buff as a rule, but a buff
-- can also trail its drop by 0.7s, hence the window below.
--
-- A buff that comes promptly outranks the cost: three skills of one mount cost about
-- 351, so cost only decides when no buff does. Two oddities seen in recordings:
--
--   * a buff trailing by 0.7s is a side effect that does not always come (a
--     leap), so that skill is recognised by either;
--   * one mount has a skill that charges 411 and then 66 more 0.9s later. Pressing
--     a skill costs the RIDER mana as well and the second charge does not, which
--     marks it as a follow-up. The follow-up also tells that skill from its other
--     411 one.
--
-- Gliders: while gliding the rider carries a buff named after the glider, which
-- stands in for the mount. Its skills cost no mana, so they are only recognised by
-- the buff some of them put on the rider. Songs and the like would look the same;
-- buffs that have turned up outside of gliding are therefore not taken for skills.

local Tracker = {}

-- A buff missing for less than this is a hiccup, not a second use.
local GAP_MS = 1500
-- Buffs a mount arrives with are passives. They come in the same instant as the
-- mount, so one extra scan is all the slack this needs.
local SUMMON_GRACE_MS = 150

local MIN_COST = 15        -- smaller dips are not skills
local COST_SLACK = 8       -- the same skill has read 7 points apart between uses
local BUFF_BEFORE_MS = 500 -- a buff this long before a drop,
local BUFF_AFTER_MS = 1000 -- or this long after it, belongs to the same skill
local LATE_MS = 300        -- a buff trailing by more than this is a side effect
local GLIDE_CONFIRM_MS = 300 -- landing sets off buffs too: still gliding by then?
local FOLLOW_MS = 1200     -- a follow-up charge comes within this
local SETTLE_MS = 1250     -- by now everything about a drop is known
local RIDER_DIP = 20       -- rider mana lost at once when a skill is pressed
local PRESS_MS = 300       -- the mount's mana follows the rider's within this
local RIDER_MS = 500       -- a rider buff has to be this close: the rider gets many

Tracker.mount = nil        -- name of the mount that is out, if the client gives one

Tracker.glider = nil       -- name of the glider in use

local gliderNames = {}     -- buff id -> glider name, or false for other buffs
local glideSince = nil
local pending = {}         -- buffs that appeared while gliding: { at, id, path, glider }
local seenOnFoot = {}      -- buff ids that have appeared while not gliding
local uses = {}            -- id -> { start, last }
local petLast = {}         -- id -> last time it was on the mount
local riderLast = {}       -- the same for the player
local petUnit = nil
local graceUntil = nil

local mana, maxMana = nil, nil
local USUAL_GAIN = 3       -- until a regeneration step has been seen: they run 1 to 5
local gain = USUAL_GAIN    -- last regeneration step
local drops = {}           -- mana drops: { at, cost, mount, pressed, follow, done, guess, before }
local riderMana, riderDipAt = nil, nil
local marks = {}           -- buffs that just appeared: { at, ability, rider, id, path }

local function idText(id)
    if type(id) == "number" then return string.format("%.0f", id) end
    return tostring(id)
end

local function readBuffs(unit)
    local found = {}
    pcall(function()
        for i = 1, (api.Unit:UnitBuffCount(unit) or 0) do
            local buff = api.Unit:UnitBuff(unit, i)
            if buff and buff.buff_id then found[idText(buff.buff_id)] = buff.path or false end
        end
    end)
    return found
end

local function buffName(id)
    local ok, info = pcall(function() return api.Ability:GetBuffTooltip(tonumber(id), 1) end)
    if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
        return info.name
    end
    return "Buff " .. id
end

-- The glider this buff stands for, or false. They all wear an item's icon, most of
-- them the same one. Upgraded gliders have a buff per flight mode ("Enhanced Ezi's
-- Glider: Speed"), which is all one glider.
local function gliderName(id, path)
    if gliderNames[id] ~= nil then return gliderNames[id] end
    -- The game writes these paths with backslashes.
    path = string.gsub(string.lower(path or ""), "\\", "/")
    local name = false
    if string.find(path, "/icon_item_", 1, true) and not string.find(path, "/quest/", 1, true) then
        local full = buffName(id)
        if full == "Buff " .. id then return false end
        if string.find(path, "/icon_item_0343.", 1, true)
            or ((string.find(full, "Glider") or string.find(full, "Wings")) and not string.find(full, "^Preparing")) then
            name = string.find(full, "^Enhanced ") and string.gsub(full, ":.*$", "") or full
        end
    end
    gliderNames[id] = name
    return name
end

-- For the recorder: what each step of the glider check makes of a buff, and what
-- the last scan saw.
local scans, scanBuffs = 0, 0
function Tracker.Explain(id, path)
    local parts = {}
    local function try(label, fn)
        local ok, v = pcall(fn)
        parts[#parts + 1] = label .. "=" .. (ok and tostring(v) or "ERROR " .. tostring(v))
    end
    local low = string.gsub(string.lower(tostring(path)), "\\", "/")
    try("cached", function() return gliderNames[id] end)
    try("name", function() return buffName(id) end)
    try("item", function() return string.find(low, "/icon_item_", 1, true) end)
    try("quest", function() return string.find(low, "/quest/", 1, true) end)
    try("0343", function() return string.find(low, "/icon_item_0343.", 1, true) end)
    try("result", function() return gliderName(id, path) end)
    return table.concat(parts, " ")
end

function Tracker.State()
    return "scans " .. scans .. " player buffs " .. scanBuffs .. " glider " .. tostring(Tracker.glider)
        .. " pending " .. #pending
end

-- What the player is on: the glider in use, or else the mount that is out.
function Tracker.Current()
    return Tracker.glider or Tracker.mount
end

local function petName()
    local ok, name = pcall(function() return api.Unit:UnitName("playerpet") end)
    if ok and type(name) == "string" and name ~= "" then return name end
    return nil
end

local function number(method, unit)
    local ok, n = pcall(function() return api.Unit[method](api.Unit, unit) end)
    return ok and tonumber(n) or nil
end

-- What a skill just cost, or nil. The tick that shows the drop also carries one
-- step of regeneration, unless the mount was full.
local function readDrop()
    local was, wasMax = mana, maxMana
    mana, maxMana = number("UnitMana", "playerpet"), number("UnitMaxMana", "playerpet")
    if not mana or not was or maxMana ~= wasMax then
        gain = USUAL_GAIN
        return nil
    end
    local change = mana - was
    if change > 0 then gain = change end
    if -change < MIN_COST then return nil end
    return -change + ((was == wasMax) and 0 or math.min(gain, 6))
end

local function near(a, b)
    if not a or not b then return a == b end
    return math.abs(a - b) <= COST_SLACK
end

-- Which listed ability this drop could be, going by cost: the closest one that can
-- be told by mana, and whether there are others in range that make it uncertain.
-- final: any follow-up charge is known by now and has to agree.
local function matchCost(abilities, drop, final)
    local best, bestOff, unsure = nil, nil, false
    local mount = Store.Clean(drop.mount)
    for _, a in ipairs(abilities) do
        for _, c in ipairs(a.costs or {}) do
            if c.mount == mount and near(c.cost, drop.cost) then
                local off = math.abs(c.cost - drop.cost)
                if not a.mana then
                    unsure = true
                elseif not final or near(c.follow, drop.follow) then
                    if best then unsure = true end
                    if not best or off < bestOff then best, bestOff = a, off end
                end
            end
        end
    end
    return best, unsure
end

-- The buff that belongs to this drop, leaving alone buffs closer to another drop.
-- listed: only buffs of abilities already in the list.
local function buffFor(drop, rider, before, after, listed)
    local best, bestOff
    for _, m in ipairs(marks) do
        local off = math.abs(m.at - drop.at)
        if m.rider == rider and (m.ability or not listed) and m.at >= drop.at - before and m.at <= drop.at + after
            and (not best or off < bestOff) then
            local mine = true
            for _, other in ipairs(drops) do
                if other ~= drop and math.abs(m.at - other.at) < off then mine = false end
            end
            if mine then best, bestOff = m, off end
        end
    end
    return best
end

-- A skill that is not in the list. mark: its buff, if any. byCost: the buff alone
-- is not enough to recognise it.
local function addSkill(drop, mark, byCost, hooks, now)
    local skill = { mount = drop.mount, cost = drop.cost, follow = drop.follow, mana = byCost or nil }
    if mark then
        skill.id, skill.name, skill.path = mark.id, buffName(mark.id), mark.path
    else
        local cost = drop.cost .. (drop.follow and ("+" .. drop.follow) or "")
        skill.id = "mana" .. string.gsub(cost .. "_" .. drop.mount, "[^%w]", "_")
        skill.unnamed = true
        skill.name = "Skill (" .. cost .. " mana)"
    end
    -- Its cooldown is not known yet, but it is already running.
    uses[hooks.onNew(skill).id] = { start = drop.at, last = now }
end

-- Decide what a drop was, now that its buff and follow-up would have shown.
local function decide(drop, abilities, hooks, now)
    -- One skill can buff the mount and the rider both (Rampage), so a listed one
    -- explains the drop before an unknown one does.
    local mark = buffFor(drop, false, BUFF_BEFORE_MS, BUFF_AFTER_MS, true)
        or buffFor(drop, false, BUFF_BEFORE_MS, BUFF_AFTER_MS)
        or buffFor(drop, true, RIDER_MS, RIDER_MS)
    local late = mark and mark.at - drop.at > LATE_MS
    local byCost = matchCost(abilities, drop, true)

    -- The countdown started on a guess: take it back unless the guess holds.
    if drop.guess and (drop.guess ~= byCost or (mark and not late)) then
        uses[drop.guess.id] = drop.before
    end

    if mark and not late then
        if mark.ability then
            hooks.onCost(mark.ability, drop, false)
        elseif byCost and byCost.name == buffName(mark.id) then
            hooks.onBuff(byCost, { id = mark.id, name = byCost.name, path = mark.path }, false)
            uses[mark.id] = { start = drop.at, last = now }
        else
            addSkill(drop, mark, false, hooks, now)
        end
        return "buff " .. (mark.id or mark.ability.id)
    end

    if late and mark.ability then
        hooks.onCost(mark.ability, drop, true)
        uses[mark.ability.id] = { start = drop.at, last = now }
        return "late buff " .. mark.ability.id
    elseif late and byCost and byCost.unnamed then
        hooks.onBuff(byCost, { id = mark.id, name = buffName(mark.id), path = mark.path }, true)
        uses[mark.id] = { start = drop.at, last = now }
        return "late buff names it " .. mark.id
    elseif byCost then
        if byCost ~= drop.guess then uses[byCost.id] = { start = drop.at, last = drop.at } end
        return "cost matches " .. byCost.name
    end
    addSkill(drop, late and mark or nil, true, hooks, now)
    return "new skill"
end

local function settle(now, abilities, hooks)
    for _, drop in ipairs(drops) do
        if not drop.done and now - drop.at >= SETTLE_MS then
            drop.done = true
            local verdict = decide(drop, abilities, hooks, now)
            hooks.onNote(string.format("DECIDED %d+%d mana, %.1fs ago: ", drop.cost, drop.follow or 0,
                (now - drop.at) / 1000) .. verdict)
        end
    end
    -- Settled drops stay a while: they still claim the buffs nearest to them.
    while drops[1] and now - drops[1].at > 4000 do table.remove(drops, 1) end
    while marks[1] and now - marks[1].at > 4000 do table.remove(marks, 1) end
end

-- The rider pays mana too when pressing a skill, just before the mount does.
local function riderPressed(now)
    local was = riderMana
    riderMana = number("UnitMana", "player")
    if was and riderMana and was - riderMana >= RIDER_DIP then riderDipAt = now end
    return riderDipAt ~= nil and now - riderDipAt <= PRESS_MS
end

local function onDrop(cost, pressed, now, abilities)
    local last = drops[#drops]
    if last and last.pressed and not pressed and not last.done and last.mount == Tracker.mount
        and now - last.at <= FOLLOW_MS then
        last.follow = (last.follow or 0) + cost
        return
    end
    local drop = { at = now, cost = cost, mount = Tracker.mount, pressed = pressed }
    drops[#drops + 1] = drop
    -- Start at once if only one ability fits; otherwise wait and see.
    local a, unsure = matchCost(abilities, drop, false)
    if a and not unsure then
        drop.guess, drop.before = a, uses[a.id]
        uses[a.id] = { start = now, last = now }
    end
end

-- New glider skills, once it is clear that landing did not set the buff off.
local function settleGlide(now, hooks)
    while pending[1] and now - pending[1].at >= GLIDE_CONFIRM_MS do
        local p = table.remove(pending, 1)
        if Tracker.glider == p.glider then
            local a = hooks.onNew({ id = p.id, name = buffName(p.id), path = p.path, mount = p.glider })
            uses[a.id] = { start = p.at, last = now }
            hooks.onNote("DECIDED glider skill, buff " .. p.id)
        end
    end
end

-- hooks.onUse(ability, mount): a listed ability was used with a mount out or on a glider.
-- hooks.onCost(ability, drop, byCost): what a buff ability turned out to cost;
-- byCost if it should be recognised by that as well.
-- hooks.onBuff(ability, buff, byCost): an ability known by cost turned out to have
-- this buff.
-- hooks.onNote(text): what was decided, for the recorder.
-- hooks.onNew(skill) -> ability: a skill not in the list was used. Buffs that
-- come without a mana cost (songs, heals, potions) are not taken for skills.
function Tracker.Scan(now, abilities, hooks)
    Tracker.mount = petName()
    local pet = readBuffs("playerpet")
    local player = readBuffs("player")

    local glider = nil
    scans, scanBuffs = scans + 1, 0
    for id, path in pairs(player) do
        scanBuffs = scanBuffs + 1
        glider = glider or gliderName(id, path) or nil
    end
    if glider ~= Tracker.glider then
        Tracker.glider = glider
        glideSince = now
    end

    local okId, unit = pcall(function() return api.Unit:GetUnitId("playerpet") end)
    if not okId then unit = nil end
    if unit ~= petUnit then
        petUnit = unit
        petLast = {}
        mana, maxMana = nil, nil
        graceUntil = unit and (now + SUMMON_GRACE_MS) or nil
    end

    local known = {}
    for _, a in ipairs(abilities) do
        known[a.id] = true
        local path = pet[a.id]
        if path == nil then path = player[a.id] end
        if path ~= nil then
            local use = uses[a.id]
            if not use or now - use.last > GAP_MS then
                use = { start = now }
                uses[a.id] = use
                marks[#marks + 1] = { at = now, ability = a, rider = false }
                if Tracker.Current() then hooks.onUse(a, Tracker.Current()) end
            end
            use.last = now
        end
    end

    local settled = not (graceUntil and now < graceUntil)
    local function watch(buffs, lastSeen, rider)
        for id, path in pairs(buffs) do
            local last = lastSeen[id]
            lastSeen[id] = now
            local appeared = not last or now - last > GAP_MS
            if settled and not known[id] and appeared then
                marks[#marks + 1] = { at = now, id = id, path = path or nil, rider = rider }
            end
            if rider and appeared and not gliderName(id, path) then
                if not glider then
                    seenOnFoot[id] = true
                elseif not known[id] and not seenOnFoot[id] and now - glideSince >= SUMMON_GRACE_MS then
                    pending[#pending + 1] = { at = now, id = id, path = path or nil, glider = glider }
                end
            end
        end
    end
    watch(pet, petLast, false)
    watch(player, riderLast, true)

    settleGlide(now, hooks)

    local pressed = riderPressed(now)
    local cost = readDrop()
    if cost and Tracker.mount then onDrop(cost, pressed, now, abilities) end
    settle(now, abilities, hooks)
end

-- Seconds left, or nil when ready.
function Tracker.Remaining(ability, now)
    local use = uses[ability.id]
    if not use or not ability.cooldown then return nil end
    local left = ability.cooldown - (now - use.start) / 1000
    if left <= 0 then return nil end
    return left
end

-- Seconds since it was last used, or nil.
function Tracker.Since(ability, now)
    local use = uses[ability.id]
    return use and (now - use.start) / 1000 or nil
end

-- small: two or three characters at most, for icons sharing a slot.
function Tracker.Format(seconds, small)
    local s = math.ceil(seconds)
    if small and s >= 100 and s < 3600 then return string.format("%dm", math.ceil(s / 60)) end
    if small and s < 100 then return string.format("%d", s) end
    if s >= 3600 then return string.format("%dh", math.ceil(s / 3600)) end
    if s >= 60 then return string.format("%d:%02d", math.floor(s / 60), s % 60) end
    return string.format("%d", s)
end

return Tracker
