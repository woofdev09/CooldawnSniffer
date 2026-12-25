local api = require("api")
local UI = require("CooldawnSniffer/ui")
local Store = require("CooldawnSniffer/store")
local Tracker = require("CooldawnSniffer/tracker")
local Placer = require("CooldawnSniffer/placer")
local Spots = require("CooldawnSniffer/spots")
local Recorder = require("CooldawnSniffer/recorder")

-- Pick a mount, pick an ability, press "Place on screen", click a spot. Built on first open,
-- when UI scale is readable. Kept near 500 tall: at 170% UI scale a 1080p
-- screen is only 635 units high.

local Page = {}

Page.onChange = nil        -- set by main.lua: the list or a position changed
Page.onPlaced = nil        -- set by main.lua: this id was just placed

local ROWS = 10
local ROW_H = 25
local FADED = { 0.5, 0.5, 0.54, 0.8 }
local LEFT_W, RIGHT_W = 250, 600
local INFO_W, LIVE_W = 200, 100
local NAME_W = RIGHT_W - 40 - INFO_W - LIVE_W
local WIDTH = 12 + LEFT_W + 12 + RIGHT_W + 12
local LIST_H = 30 + ROWS * ROW_H + 32
local EDIT_H = 122
local HEIGHT = 44 + LIST_H + 8 + EDIT_H + 12
-- In reading order; the numbers are the corners in Spots.
local CORNERS = { { 4, "Top left" }, { 3, "Top right" }, { 2, "Bottom left" }, { 1, "Bottom right" } }

local wnd = nil
local mountRows, rows = {}, {}
local cornerLabel, cornerBtns = nil, {}
local nameEdit, cdEdit, selLabel, placeBtn, removeBtn, hideBtn, deleteBtn, saveBtn
local mountPager, pager, listTitle, emptyTip, preview, iconBtn
local groups = {}          -- from Store.Groups
local groupKey = nil       -- the chosen group
local items = {}           -- its abilities
local selected = nil       -- id of the chosen ability
local mountPage, page = 0, 0
local shownMount = nil
local deleting = nil       -- id whose Delete was pressed once
local clock = 0            -- time of the last scan

local function changed()
    if Page.onChange then Page.onChange() end
end

local function lastPage(list)
    return math.max(0, math.ceil(#list / ROWS) - 1)
end

local function clampPage(n, list)
    return math.max(0, math.min(lastPage(list), n))
end

local function makeRow(parent, id, width, y, infoW, onClick)
    local btn = parent:CreateChildWidget("button", id, 0, true)
    btn:SetExtent(width - 10, ROW_H - 3)
    btn:AddAnchor("TOPLEFT", parent, 5, y)
    btn:SetText("")
    btn.fill = UI.BorderedFill(btn, UI.COLOR.button)
    btn.name = UI.Text(btn, id .. "_name", "", width - 30 - infoW, ROW_H - 3, UI.COLOR.white)
    btn.name:AddAnchor("LEFT", btn, 8, 0)
    btn.info = UI.Text(btn, id .. "_info", "", infoW, ROW_H - 3)
    btn.info:AddAnchor("RIGHT", btn, -8, 0)
    btn.info.style:SetAlign(ALIGN.RIGHT)
    btn:SetHandler("OnClick", onClick)
    return btn
end

local function paint(row, on)
    local c = on and UI.COLOR.active or UI.COLOR.button
    row.fill:SetColor(c[1], c[2], c[3], c[4])
end

local function refreshMounts()
    groups = Store.Groups(shownMount)
    local chosen = nil
    for _, g in ipairs(groups) do
        if g.key == groupKey then chosen = g end
    end
    chosen = chosen or groups[1]
    groupKey = chosen and chosen.key or nil
    items = chosen and chosen.items or {}
    listTitle:SetText(chosen and chosen.label or "Abilities")

    mountPage = clampPage(mountPage, groups)
    mountPager:SetText(string.format("%d / %d", mountPage + 1, lastPage(groups) + 1))
    for i, row in ipairs(mountRows) do
        local g = groups[mountPage * ROWS + i]
        row:Show(g ~= nil)
        if g then
            row.name:SetText(g.label)
            UI.LabelColor(row.name, g.current and UI.COLOR.accent or UI.COLOR.white)
            row.info:SetText(g.todo > 0 and (g.todo .. " to set up") or tostring(#g.items))
            UI.LabelColor(row.info, g.todo > 0 and UI.COLOR.amber or UI.COLOR.muted)
            paint(row, g.key == groupKey)
        end
    end
end

-- Beside each name, in grey: time left, or for abilities without a cooldown how
-- long ago they were used, which tells them apart (and lets you time them).
local function refreshLive()
    for i, row in ipairs(rows) do
        local item = items[page * ROWS + i]
        local text = ""
        if item then
            local left, since = Tracker.Remaining(item, clock), Tracker.Since(item, clock)
            if left then
                text = Tracker.Format(left) .. (left < 60 and "s" or "")
            elseif since and not item.cooldown then
                since = math.max(0, math.floor(since))
                text = "used " .. Tracker.Format(since) .. (since < 60 and "s" or "") .. " ago"
            end
        end
        if text ~= row.liveText then
            row.liveText = text
            row.live:SetText(text)
        end
    end
end

local function refresh()
    if not wnd then return end
    refreshMounts()

    page = clampPage(page, items)
    pager:SetText(string.format("%d / %d", page + 1, lastPage(items) + 1))
    emptyTip:Show(#items == 0)
    local a = nil
    for _, item in ipairs(items) do
        if item.id == selected then a = item end
    end
    if not a then selected = nil end
    if deleting ~= selected then deleting = nil end
    deleteBtn:SetLabel(deleting and "Really delete?" or "Delete")
    for i, row in ipairs(rows) do
        local item = items[page * ROWS + i]
        row:Show(item ~= nil)
        if item then
            local missing = Store.Missing(item)
            row.name:SetText(item.name)
            local ok, width = pcall(function() return row.name.style:GetTextWidth(item.name) end)
            width = ok and tonumber(width) or NAME_W
            row.live:RemoveAllAnchors()
            row.live:AddAnchor("LEFT", row, 8 + math.min(width, NAME_W) + 10, 0)
            row.info:SetText((item.x and "placed  " or "") .. (missing or (item.cooldown .. "s")))
            UI.LabelColor(row.info, missing and UI.COLOR.amber or item.x and UI.COLOR.green or UI.COLOR.muted)
            paint(row, item == a)
        end
    end
    refreshLive()

    local info = "Select an ability above"
    if a then
        info = a.mana and "recognised by mana cost" or ("Buff ID " .. a.id)
        if a.mounts and #a.mounts > 0 then
            info = "Used on: " .. table.concat(a.mounts, ", ") .. "   " .. info
        end
        pcall(function() F_SLOT.SetIconBackGround(preview, a.path) end)
        hideBtn:SetLabel(a.hidden and "Restore" or "Hide ability")
    end
    selLabel:SetText(info)
    placeBtn:SetLabel(a and a.x and "Move" or "Place on screen")
    for _, w in ipairs({ nameEdit, cdEdit, saveBtn, hideBtn, deleteBtn, preview, iconBtn }) do
        w:Show(a ~= nil)
    end
    placeBtn:Show(a ~= nil and not a.hidden)
    removeBtn:Show(a ~= nil and a.x ~= nil)
    local corner = a and a.x and a.corner or nil
    cornerLabel:Show(corner ~= nil)
    for n, btn in pairs(cornerBtns) do
        btn:Show(corner ~= nil)
        btn:SetToggled(n == corner)
    end
end

-- Placeholder names stay out of the box, so it is ready to type in.
local function fillEdits(a)
    nameEdit:SetText(a.unnamed and "" or a.name)
    cdEdit:SetText(a.cooldown and tostring(a.cooldown) or "")
end

local function chooseGroup(key)
    if key ~= groupKey then
        groupKey, selected, page = key, nil, 0
        deleting = nil
    end
    refresh()
end

local function select(id)
    selected, deleting = id, nil
    local a = Store.Find(id)
    if a then fillEdits(a) end
    refresh()
end

-- Keep whatever is typed in the boxes. A cooldown that is not a positive
-- number is ignored and the box goes back to the old value.
local function applyEdits(a)
    Store.Edit(a, nameEdit:GetText(), cdEdit:GetText())
    fillEdits(a)
end

local function withSelected(fn)
    return function()
        local a = selected and Store.Find(selected)
        if not a then return end
        fn(a)
        refresh()
        changed()
    end
end

local function makeEdit(id, parent, x, y, width, maxLen)
    local edit = W_CTRL.CreateEdit(id, parent)
    edit:SetExtent(width, 24)
    edit:AddAnchor("TOPLEFT", parent, x, y)
    pcall(function() edit:SetMaxTextLength(maxLen) end)
    edit:SetText("")
    return edit
end

local function makePager(panel, id, turn)
    local function button(name, text, x, delta)
        local b = UI.FlatButton(panel, id .. name, text, 40, 22)
        b:AddAnchor("BOTTOMLEFT", panel, x, -5)
        b:SetHandler("OnClick", function() turn(delta) end)
    end
    button("prev", "<", 5, -1)
    button("next", ">", 110, 1)
    local label = UI.Text(panel, id .. "page", "", 60, 22)
    label.style:SetAlign(ALIGN.CENTER)
    label:AddAnchor("BOTTOMLEFT", panel, 47, -5)
    return label
end

local function build()
    wnd = UI.Shell("cdsniffer_settings", WIDTH, HEIGHT, "CooldawnSniffer")
    wnd:AddAnchor("CENTER", "UIParent", 0, 0)
    wnd:SetUILayer("dialog")
    wnd.closeButton:SetHandler("OnClick", function() Page.Show(false) end)

    local record = UI.FlatButton(wnd.header, "cdsniffer_record", "Record", 130, 24)
    record:AddAnchor("RIGHT", wnd.header, -40, 0)
    local function showRecording()
        record:SetLabel(Recorder.on and "Stop recording" or "Record")
        record:SetToggled(Recorder.on)
    end
    record:SetHandler("OnClick", function()
        if Recorder.on then Recorder.Stop() else Recorder.Start() end
        showRecording()
    end)
    showRecording()

    local mounts = UI.SectionPanel(wnd, "cdsniffer_mounts", "Mounts and gliders", LEFT_W, LIST_H)
    mounts:AddAnchor("TOPLEFT", wnd, 12, 44)
    for i = 1, ROWS do
        mountRows[i] = makeRow(mounts, "cdsniffer_mount" .. i, LEFT_W, 30 + (i - 1) * ROW_H, 80, function()
            local g = groups[mountPage * ROWS + i]
            if g then chooseGroup(g.key) end
        end)
    end
    mountPager = makePager(mounts, "cdsniffer_mounts_", function(delta)
        mountPage = clampPage(mountPage + delta, groups)
        refresh()
    end)

    local list = UI.SectionPanel(wnd, "cdsniffer_list", "", RIGHT_W, LIST_H)
    list:AddAnchor("TOPLEFT", wnd, 12 + LEFT_W + 12, 44)
    listTitle = UI.Text(list.header, "cdsniffer_list_title", "", RIGHT_W - 20, 24, UI.COLOR.white)
    listTitle:AddAnchor("LEFT", list.header, 10, 0)
    for i = 1, ROWS do
        rows[i] = makeRow(list, "cdsniffer_row" .. i, RIGHT_W, 30 + (i - 1) * ROW_H, INFO_W, function()
            local a = items[page * ROWS + i]
            if a then select(a.id) end
        end)
        rows[i].name:SetExtent(NAME_W, ROW_H - 3)
        rows[i].live = UI.Text(rows[i], "cdsniffer_row" .. i .. "_live", "", LIVE_W, ROW_H - 3, FADED)
    end
    pager = makePager(list, "cdsniffer_", function(delta)
        page = clampPage(page + delta, items)
        refresh()
    end)
    emptyTip = UI.Text(list, "cdsniffer_tip", "Use its skills and they show up here.", RIGHT_W - 16, 18)
    emptyTip:AddAnchor("TOPLEFT", list, 8, 34)

    local edit = UI.SectionPanel(wnd, "cdsniffer_edit", "Selected ability", WIDTH - 24, EDIT_H)
    edit:AddAnchor("TOPLEFT", wnd, 12, 44 + LIST_H + 8)
    selLabel = UI.Text(edit.header, "cdsniffer_sel", "", 560, 24)
    selLabel.style:SetAlign(ALIGN.RIGHT)
    selLabel:AddAnchor("RIGHT", edit.header, -10, 0)

    nameEdit = makeEdit("cdsniffer_name", edit, 10, 32, 300, 60)
    cdEdit = makeEdit("cdsniffer_cd", edit, 320, 32, 70, 7)
    local sec = UI.Text(edit, "cdsniffer_sec", "sec cooldown", 90, 24)
    sec:AddAnchor("TOPLEFT", edit, 396, 32)

    local function action(id, text, x, y, width, fn)
        local b = UI.FlatButton(edit, id, text, width, 24)
        b:AddAnchor("TOPLEFT", edit, x, y)
        b:SetHandler("OnClick", fn)
        return b
    end
    saveBtn = action("cdsniffer_save", "Save", 492, 32, 90, withSelected(applyEdits))
    placeBtn = action("cdsniffer_place", "Place on screen", 10, 62, 150, function()
        local a = selected and Store.Find(selected)
        if not a then return end
        applyEdits(a)
        Page.Show(false)
        local function slotAt(px, py)
            return Spots.SlotAt(Store.abilities, px, py, a.id)
        end
        Placer.Start(a.name, slotAt, function(x, y)
            if x then
                Store.Place(a, x, y)
                changed()
                if Page.onPlaced then Page.onPlaced(a.id) end
            end
            Page.Show(true)
        end)
    end)
    placeBtn:SetToggled(true)
    removeBtn = action("cdsniffer_remove", "Take off screen", 168, 62, 130, withSelected(function(a)
        a.x, a.y = nil, nil
        Store.Save()
    end))
    preview = CreateItemIconButton("cdsniffer_preview", edit)
    preview:SetExtent(24, 24)
    preview:AddAnchor("TOPLEFT", edit, 602, 32)
    UI.SetPickable(preview, false)
    iconBtn = action("cdsniffer_icon", "Change icon", 634, 32, 96, withSelected(function(a)
        Store.NextIcon(a)
        Store.Save()
    end))
    -- Only for abilities sharing a square. Taking a used corner swaps the two.
    cornerLabel = UI.Text(edit, "cdsniffer_corner", "Corner of the square:", 150, 24)
    cornerLabel:AddAnchor("TOPLEFT", edit, 12, 92)
    for i, c in ipairs(CORNERS) do
        cornerBtns[c[1]] = action("cdsniffer_corner" .. c[1], c[2], 168 + (i - 1) * 108, 92, 102,
            withSelected(function(a) Store.SetCorner(a, c[1]) end))
    end
    hideBtn = action("cdsniffer_hide", "Hide ability", 600, 62, 130, withSelected(function(a)
        Store.SetHidden(a, not a.hidden)
    end))
    -- Asks once more, as the cooldown and spot go with it. In the Hidden group
    -- there is no one mount to take it off, so there it goes altogether.
    deleteBtn = action("cdsniffer_delete", "Delete", 738, 62, 114, withSelected(function(a)
        if deleting ~= a.id then
            deleting = a.id
            return
        end
        deleting = nil
        local mount = not a.hidden and string.match(groupKey or "", "^mount:(.*)$") or nil
        Store.Delete(a, mount)
    end))
end

function Page.Show(show)
    if show and not wnd then
        local ok, err = pcall(build)
        if not ok then
            api.Log:Err("[CooldawnSniffer] settings window: " .. tostring(err))
            if wnd then wnd:Show(false) end
            wnd, rows, mountRows, cornerBtns = nil, {}, {}, {}
            return
        end
    end
    if not wnd then return end
    wnd:Show(show and true or false)
    deleting = nil
    if show then
        if shownMount ~= Tracker.Current() then
            shownMount = Tracker.Current()
            if shownMount then
                mountPage, page, selected = 0, 0, nil
                groupKey = "mount:" .. Store.Clean(shownMount)
            end
        end
        refresh()
    end
end

function Page.Toggle()
    if Placer.IsActive() then return end
    Page.Show(not (wnd and wnd:IsVisible()))
end

-- A new skill or mount turned up.
function Page.Refresh()
    if wnd and wnd:IsVisible() then refresh() end
end

-- Summoning a mount while the window is open jumps to that mount.
function Page.Tick(now)
    clock = now
    if not wnd or not wnd:IsVisible() then return end
    if shownMount == Tracker.Current() then
        refreshLive()
        return
    end
    shownMount = Tracker.Current()
    if shownMount then
        mountPage = 0
        chooseGroup("mount:" .. Store.Clean(shownMount))
    else
        refresh()
    end
end

function Page.Free()
    if wnd then
        wnd:Show(false)
        pcall(function() api.Interface:Free(wnd) end)
        wnd, rows, mountRows, cornerBtns, selected = nil, {}, {}, {}, nil
    end
end

return Page
