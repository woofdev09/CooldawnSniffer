local api = require("api")

-- The ability list and where each icon sits. Kept in our own file pair rather than
-- the client's shared addon_settings, which is one blob for every addon and can be
-- lost whole if the game dies mid-write. File:Write can't create folders, so .data
-- ships with the addon; the addon manager keeps it when it updates.

local Store = {}

local PATH = "CooldawnSniffer/.data/settings.txt"
local BACKUP = "CooldawnSniffer/.data/settings_backup.txt"
-- Where versions up to 1.6.1 kept them (Addon root). Copied over once, never changed.
local OLD_PATHS = { "CooldawnSniffer_settings.lua", "CooldawnSniffer_settings_backup.lua" }
local saveWarned = false

Store.MAX_COOLDOWN = 86400
Store.MAX_PER_SLOT = 4
Store.DEFAULT_ICON = "game/ui/icon/icon_skill_buff274.dds"

-- Lists saved by older versions are not read: those guessed names and cooldowns.
local OLDEST, VERSION = 2, 3

-- Icons to choose from for skills the client gives none for.
local ICONS = {
    "icon_skill_horseback03.dds",
    "icon_skill_horseback06.dds",
    "icon_skill_horseback13.dds",
    "icon_skill_horseback14.dds",
    "icon_skill_wild03.dds",
    "icon_skill_wild08.dds",
    "icon_skill_wild10.dds",
    "icon_skill_wild21.dds",
    "icon_skill_wild23.dds",
    "icon_skill_snowlion05.dds",
    "icon_skill_machine_bull02.dds",
    "icon_skill_machine_bull04.dds",
    "icon_skill_streak07.dds",
    "icon_skill_streak12.dds",
    "icon_skill_streak16.dds",
    "icon_skill_vocation11.dds",
    "icon_skill_vocation13.dds",
    "icon_skill_ride06.dds",
    "icon_skill_ride20.dds",
    "icon_skill_wildboar02.dds",
    "icon_skill_bear_baby_fire01.dds",
}

-- Ids are strings: the client's serializer rounds 7-digit numbers.
-- Each entry: { id, name, cooldown (seconds), path, x, y, seq, mounts }. x/y are the
-- SLOT's top-left corner in SCREEN pixels; nil means it has not been placed.
-- Abilities with the same x/y share that slot, each in its own corner (1 to 4, see
-- Spots); corner is nil while alone there. New ones take the first free corner, in
-- the order they were placed (seq). mounts lists the names of the mounts and gliders it was used from.
-- costs lists { mount, cost, follow } in mount mana, follow being a second charge
-- shortly after. An ability with mana = true is recognised by that cost, because it
-- leaves no buff or not always. New skills are added by
-- themselves: cooldown is nil until the player enters one, and unnamed is set
-- while the name is only a placeholder. hidden ones stay in the list so that the
-- skill is recognised and not added again.
Store.abilities = {}

-- The client writes strings without escaping them.
local function clean(text)
    text = string.gsub(tostring(text or ""), "\\", "/")
    return (string.gsub(text, "[\"%c]", ""))
end

Store.Clean = clean

local function read(path)
    local ok, data = pcall(function() return api.File:Read(path) end)
    if ok and type(data) == "table" and type(data.abilities) == "table"
        and (tonumber(data.version) or 0) >= OLDEST then
        return data
    end
    return nil
end

function Store.ClampCooldown(value)
    local n = tonumber(value)
    if not n or n ~= n or n <= 0 then return nil end
    if n > Store.MAX_COOLDOWN then n = Store.MAX_COOLDOWN end
    return n
end

function Store.Load()
    Store.abilities = {}
    local data = read(PATH) or read(BACKUP)
    local moved = false
    if not data then
        data = read(OLD_PATHS[1]) or read(OLD_PATHS[2])
        moved = data ~= nil
    end
    if not data then return end
    for _, a in ipairs(data.abilities) do
        -- Version 2 could not tell some skills apart. Its placeholders that were never
        -- set up are dropped; the skills are found again on their next use.
        local old = data.version == 2 and type(a) == "table"
        local stale = old and a.unnamed and not (a.cooldown or a.x or a.hidden)
        -- A leap skill, which version 2 only knew by its unreliable buff.
        if old and tostring(a.id) == "21817" then a.mana = true end
        if type(a) == "table" and a.id ~= nil and not stale then
            local x, y = tonumber(a.x), tonumber(a.y)
            if not (x and y) then x, y = nil, nil end
            local mounts = {}
            if type(a.mounts) == "table" then
                for _, m in ipairs(a.mounts) do mounts[#mounts + 1] = clean(m) end
            end
            local costs = {}
            if type(a.costs) == "table" then
                for _, c in ipairs(a.costs) do
                    if type(c) == "table" and tonumber(c.cost) then
                        costs[#costs + 1] = { mount = clean(c.mount), cost = tonumber(c.cost), follow = tonumber(c.follow) }
                    end
                end
            end
            Store.abilities[#Store.abilities + 1] = {
                costs = costs,
                mana = a.mana == true or nil,
                mounts = mounts,
                id = tostring(a.id),
                name = clean(a.name),
                cooldown = Store.ClampCooldown(a.cooldown),
                unnamed = a.unnamed == true or nil,
                hidden = a.hidden == true or nil,
                path = clean(a.path or Store.DEFAULT_ICON),
                x = x, y = y, seq = tonumber(a.seq) or 0,
                corner = tonumber(a.corner),
            }
        end
    end
    Store.Arrange()
    if moved then Store.Save() end
end

-- The abilities on the same slot as this one, itself included, first placed first.
function Store.Sharing(ability)
    local list = {}
    if not ability.x then return list end
    for i, a in ipairs(Store.abilities) do
        if a.x == ability.x and a.y == ability.y then list[#list + 1] = { a = a, i = i } end
    end
    table.sort(list, function(l, r)
        local ls, rs = l.a.seq or 0, r.a.seq or 0
        if ls ~= rs then return ls < rs end
        return l.i < r.i
    end)
    for i, entry in ipairs(list) do list[i] = entry.a end
    return list
end

-- Give every ability sharing a slot a corner of its own, keeping those it has.
function Store.Arrange()
    for _, ability in ipairs(Store.abilities) do
        local list = Store.Sharing(ability)
        if #list < 2 then
            ability.corner = nil
        else
            local taken = {}
            for _, a in ipairs(list) do
                local c = a.corner
                if c and (c < 1 or c > Store.MAX_PER_SLOT or c ~= math.floor(c) or taken[c]) then
                    c, a.corner = nil, nil
                end
                if c then taken[c] = true end
            end
            for _, a in ipairs(list) do
                local c = 1
                while not a.corner and c <= Store.MAX_PER_SLOT do
                    if not taken[c] then a.corner, taken[c] = c, true end
                    c = c + 1
                end
            end
        end
    end
end

-- Move an ability to another corner of its slot, swapping with the one there.
function Store.SetCorner(ability, corner)
    for _, a in ipairs(Store.Sharing(ability)) do
        if a ~= ability and a.corner == corner then a.corner = ability.corner end
    end
    ability.corner = corner
    Store.Save()
end

-- Backup first, so dying during either write leaves one good copy.
function Store.Save()
    Store.Arrange()
    for _, path in ipairs({ BACKUP, PATH }) do
        local ok, err = pcall(function()
            api.File:Write(path, { version = VERSION, abilities = Store.abilities })
        end)
        if not ok and not saveWarned then
            saveWarned = true
            api.Log:Err("[CooldawnSniffer] could not save to " .. path
                .. " - is the CooldawnSniffer/.data folder missing? (" .. tostring(err) .. ")")
        end
    end
end

function Store.Find(id)
    for i, a in ipairs(Store.abilities) do
        if a.id == id then return a, i end
    end
    return nil
end

-- Remember that this ability was used from this mount. True if that was news.
function Store.AddMount(ability, mount)
    mount = clean(mount)
    if mount == "" then return false end
    ability.mounts = ability.mounts or {}
    for _, m in ipairs(ability.mounts) do
        if m == mount then return false end
    end
    ability.mounts[#ability.mounts + 1] = mount
    return true
end

-- Remember what this ability costs on this mount. True if that changed anything.
function Store.SetCost(ability, mount, cost, follow)
    mount = clean(mount)
    ability.costs = ability.costs or {}
    for _, c in ipairs(ability.costs) do
        if c.mount == mount then
            if math.abs(c.cost - cost) <= 8 and (c.follow == nil) == (follow == nil) then return false end
            c.cost, c.follow = cost, follow
            return true
        end
    end
    ability.costs[#ability.costs + 1] = { mount = mount, cost = cost, follow = follow }
    return true
end

-- What the player still has to fill in, or nil.
function Store.Missing(ability)
    if ability.unnamed and not ability.cooldown then return "needs name + cooldown" end
    if ability.unnamed then return "needs name" end
    if not ability.cooldown then return "needs cooldown" end
    return nil
end

-- The groups to choose from: every mount by name with the current one on top,
-- then hidden abilities. Each is
-- { key, label, current, items, todo }.
function Store.Groups(current)
    current = current and Store.Clean(current) or nil
    local byName, groups = {}, {}
    local function mountGroup(name)
        if not byName[name] then
            byName[name] = { key = "mount:" .. name, label = name, current = name == current, items = {}, todo = 0 }
            groups[#groups + 1] = byName[name]
        end
        return byName[name]
    end
    local hidden = { key = "hidden", label = "Hidden", items = {}, todo = 0 }
    local function put(group, a)
        group.items[#group.items + 1] = a
        if Store.Missing(a) then group.todo = group.todo + 1 end
    end
    if current and current ~= "" then mountGroup(current) end
    for _, a in ipairs(Store.abilities) do
        if a.hidden then
            put(hidden, a)
        else
            for _, m in ipairs(a.mounts) do put(mountGroup(m), a) end
        end
    end
    table.sort(groups, function(l, r)
        if l.current ~= r.current then return l.current end
        return l.label < r.label
    end)
    if #hidden.items > 0 then groups[#groups + 1] = hidden end
    return groups
end

-- A skill was used for the first time: { id, name, path, mount, cost, mana, unnamed }.
function Store.Add(new)
    local a = Store.Find(new.id)
    if not a then
        a = {
            id = new.id, name = clean(new.name), path = clean(new.path or Store.DEFAULT_ICON),
            mana = new.mana, unnamed = new.unnamed,
        }
        if not new.path then Store.NextIcon(a) end
        Store.abilities[#Store.abilities + 1] = a
    end
    Store.AddMount(a, new.mount)
    if new.cost then Store.SetCost(a, new.mount, new.cost, new.follow) end
    Store.Save()
    return a
end

-- The client gives no icon for a skill without a buff, so the player picks one.
-- Icons already in the list are skipped while there are unused ones.
function Store.NextIcon(ability)
    local used, at = {}, 0
    for _, a in ipairs(Store.abilities) do
        if a ~= ability then used[string.lower(a.path)] = true end
    end
    for i, file in ipairs(ICONS) do
        if string.lower(ability.path) == "game/ui/icon/" .. file then at = i end
    end
    for step = 1, #ICONS do
        local path = "game/ui/icon/" .. ICONS[(at + step - 1) % #ICONS + 1]
        if not used[path] or step == #ICONS then
            ability.path = path
            return
        end
    end
end

function Store.Place(ability, x, y)
    if ability.x ~= x or ability.y ~= y then
        local top = 0
        for _, a in ipairs(Store.abilities) do
            if (a.seq or 0) > top then top = a.seq end
        end
        ability.x, ability.y, ability.seq = x, y, top + 1
        ability.corner = nil
    end
    Store.Save()
end

-- An ability known by its cost turned out to have a buff. It keeps its cooldown and
-- spot; byCost: go on recognising it by cost as well.
function Store.SetBuff(ability, buff, byCost)
    if not Store.Find(buff.id) then
        ability.id = buff.id
        if ability.unnamed then
            ability.name, ability.path = clean(buff.name), clean(buff.path or ability.path)
        end
        ability.unnamed = nil
        ability.mana = byCost or nil
    end
    Store.Save()
end

-- Take an ability off one mount's list, or off every list when no mount is given.
-- Once it is on none it is gone, icon and cooldown included, until used again.
function Store.Delete(ability, mount)
    local function keep(list, nameOf)
        local kept = {}
        for _, v in ipairs(list or {}) do
            if mount and nameOf(v) ~= mount then kept[#kept + 1] = v end
        end
        return kept
    end
    ability.mounts = keep(ability.mounts, function(m) return m end)
    ability.costs = keep(ability.costs, function(c) return c.mount end)
    if #ability.mounts == 0 then
        local _, i = Store.Find(ability.id)
        if i then table.remove(Store.abilities, i) end
    end
    Store.Save()
end

function Store.SetHidden(ability, hidden)
    ability.hidden = hidden or nil
    if hidden then ability.x, ability.y = nil, nil end
    Store.Save()
end

-- Empty boxes and nonsense cooldowns leave things as they were.
function Store.Edit(ability, name, cooldown)
    name = clean(name)
    if string.find(name, "%S") then
        ability.name = name
        ability.unnamed = nil
    end
    ability.cooldown = Store.ClampCooldown(cooldown) or ability.cooldown
    Store.Save()
end

return Store
