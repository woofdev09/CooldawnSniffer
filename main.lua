local api = require("api")
local Store = require("CooldawnSniffer/store")
local Tracker = require("CooldawnSniffer/tracker")
local Spots = require("CooldawnSniffer/spots")
local Placer = require("CooldawnSniffer/placer")
local Recorder = require("CooldawnSniffer/recorder")
local SettingsPage = require("CooldawnSniffer/settings_page")
local MichaelClient = require("CooldawnSniffer/michael_client")

local CooldawnSniffer = {
    name = "CooldawnSniffer",
    author = "Woof",
    desc = "Put mount and glider cooldown icons anywhere on screen",
    version = "1.8.1",
}

local SCAN_MS = 100
local SYNC_MS = 1000

local running = false
local scanAcc, syncAcc = 0, 0

local function sync()
    Spots.Sync(Store.abilities)
end

local hooks = {}

function hooks.onUse(ability, mount)
    if Store.AddMount(ability, mount) then
        Store.Save()
        SettingsPage.Refresh()
    end
end

function hooks.onCost(ability, drop, byCost)
    local changed = Store.SetCost(ability, drop.mount, drop.cost, drop.follow)
    if byCost and not ability.mana then
        ability.mana = true
        changed = true
    end
    if changed then Store.Save() end
end

function hooks.onBuff(ability, buff, byCost)
    Store.SetBuff(ability, buff, byCost)
    sync()
    SettingsPage.Refresh()
end

hooks.onNote = Recorder.Note
Recorder.version = CooldawnSniffer.version

function hooks.onNew(skill)
    local ability = Store.Add(skill)
    SettingsPage.Refresh()
    return ability
end

local function onUpdate(dt)
    dt = tonumber(dt) or 0
    Placer.Tick(dt)
    Recorder.Tick(dt)

    syncAcc = syncAcc + dt
    if syncAcc >= SYNC_MS then
        syncAcc = 0
        sync()
    end

    scanAcc = scanAcc + dt
    if scanAcc >= SCAN_MS then
        scanAcc = 0
        local now = tonumber(api.Time:GetUiMsec()) or 0
        Tracker.Scan(now, Store.abilities, hooks)
        Spots.Render(Store.abilities, now)
        SettingsPage.Tick(now)
    end
end

local function OnLoad()
    Store.Load()
    SettingsPage.onChange = sync
    SettingsPage.onPlaced = Spots.Raise
    running = true

    -- There is no api.Off, so the handler goes quiet instead of unbinding.
    api.On("UPDATE", function(dt)
        if not running then return end
        local ok, err = pcall(onUpdate, dt)
        if not ok then
            running = false
            pcall(Placer.Free)
            api.Log:Err("[CooldawnSniffer] stopped: " .. tostring(err))
        end
    end)

    MichaelClient:Register(function() SettingsPage.Toggle() end)

    -- Picked up by the ESCMenu addon when installed; harmless otherwise.
    pcall(function()
        ESCMenu = ESCMenu or {}
        ESCMenu.queue = ESCMenu.queue or {}
        table.insert(ESCMenu.queue, {
            name = "CooldawnSniffer",
            callback = function() SettingsPage.Toggle() end,
            category = "Combat",
        })
    end)

    api.Log:Info("[CooldawnSniffer] loaded - open it from the ESC menu or the addon manager gear.")
end

local function OnUnload()
    running = false
    Recorder.Free()
    Placer.Free()
    SettingsPage.Free()
    Spots.Free()
    MichaelClient.OnUnload()
end

CooldawnSniffer.OnLoad = OnLoad
CooldawnSniffer.OnUnload = OnUnload
CooldawnSniffer.OnSettingToggle = function() SettingsPage.Toggle() end

return CooldawnSniffer
