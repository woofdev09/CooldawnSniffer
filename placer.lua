local api = require("api")
local UI = require("CooldawnSniffer/ui")
local Spots = require("CooldawnSniffer/spots")

-- "Click a spot": a full-screen catcher with a 42x42 outline on the cursor.
-- Everything here is in screen pixels, like GetMousePos; UI.Px converts at the
-- anchor. The outline is always the full slot, and snaps onto a slot that is
-- already in use when the cursor is inside it: green to share it, red if full.

local Placer = {}

-- The click on "Place on screen" must not also count as the placement.
local ARM_MS = 200
-- Never leave the screen blocked if the player walks away.
local TIMEOUT_MS = 60000
local FULL = { 1, 0.35, 0.32 }

local overlay, tint, hint
local edges = {}
local active = nil

local function screenLimit(getter)
    local ok, n = pcall(getter)
    n = ok and tonumber(n) or nil
    if not n or n <= 0 then return nil end
    return n / UI.Px(1)
end

local function clamp(v, limit)
    if limit and v > limit - Spots.SIZE then v = limit - Spots.SIZE end
    if v < 0 then v = 0 end
    return math.floor(v + 0.5)
end

-- x, y of the slot to use, and how many abilities are already in it.
local function cursorSpot()
    local ok, mx, my = pcall(function() return api.Input:GetMousePos() end)
    mx, my = ok and tonumber(mx) or nil, ok and tonumber(my) or nil
    if not mx or not my then return nil end
    local sx, sy, count = active.slotAt(mx, my)
    if sx then return sx, sy, count end
    local half = Spots.SIZE / 2
    return clamp(mx - half, screenLimit(function() return api.Interface:GetScreenWidth() end)),
        clamp(my - half, screenLimit(function() return api.Interface:GetScreenHeight() end)), 0
end

local function finish(x, y)
    local done = active
    active = nil
    if overlay then overlay:Show(false) end
    if done then done.callback(x, y) end
end

local function isRight(...)
    for _, v in pairs({ ... }) do
        if v == "RightButton" then return true end
    end
    return false
end

local function onClick(...)
    if not active or active.age < ARM_MS then return end
    if isRight(...) then
        finish(nil, nil)
        return
    end
    local x, y, count = cursorSpot()
    if x and count < Spots.MAX_PER_SLOT then finish(x, y) end
end

local function put(drawable, x, y, w, h)
    drawable:RemoveAllAnchors()
    drawable:AddAnchor("TOPLEFT", overlay, UI.Px(x), UI.Px(y))
    drawable:SetExtent(UI.Px(w), UI.Px(h))
end

local function draw()
    local x, y, count = cursorSpot()
    if not x or (x == active.x and y == active.y and count == active.count) then return end
    if count ~= active.count then
        local c, text = UI.COLOR.accent, "Click a spot for " .. active.name
        if count >= Spots.MAX_PER_SLOT then
            c, text = FULL, "This slot is full (" .. Spots.MAX_PER_SLOT .. " abilities)"
        elseif count > 0 then
            c = UI.COLOR.green
            text = string.format("Share this slot (%d of %d)", count + 1, Spots.MAX_PER_SLOT)
        end
        hint:SetText(text .. " - right-click cancels")
        tint:SetColor(c[1], c[2], c[3], 0.25)
        for i = 1, 4 do edges[i]:SetColor(c[1], c[2], c[3], 1) end
    end
    active.x, active.y, active.count = x, y, count
    local s, t = Spots.SIZE, 2
    put(tint, x, y, s, s)
    put(edges[1], x, y, s, t)
    put(edges[2], x, y + s - t, s, t)
    put(edges[3], x, y, t, s)
    put(edges[4], x + s - t, y, t, s)
end

local function build()
    overlay = api.Interface:CreateEmptyWindow("cdsniffer_placer")
    overlay:AddAnchor("TOPLEFT", "UIParent", 0, 0)
    overlay:AddAnchor("BOTTOMRIGHT", "UIParent", 0, 0)
    overlay:SetUILayer("dialog")
    UI.Fill(overlay, { 0, 0, 0, 0.12 })
    UI.SetPickable(overlay, true)
    overlay:SetHandler("OnMouseUp", onClick)

    -- Drawables, not widgets: they can never swallow the click.
    local c = UI.COLOR.accent
    tint = overlay:CreateColorDrawable(c[1], c[2], c[3], 0.25, "artwork")
    for i = 1, 4 do edges[i] = overlay:CreateColorDrawable(c[1], c[2], c[3], 1, "overlay") end

    local bar = overlay:CreateChildWidget("emptywidget", "cdsniffer_placer_bar", 0, true)
    bar:SetExtent(440, 34)
    bar:AddAnchor("TOP", overlay, 0, 60)
    UI.Fill(bar, UI.COLOR.dark)
    UI.SetPickable(bar, false)
    hint = UI.Text(bar, "cdsniffer_placer_hint", "", 330, 34, UI.COLOR.white)
    hint:AddAnchor("LEFT", bar, 12, 0)
    local cancel = UI.FlatButton(bar, "cdsniffer_placer_cancel", "Cancel", 76, 24)
    cancel:AddAnchor("RIGHT", bar, -6, 0)
    cancel:SetHandler("OnClick", function() finish(nil, nil) end)
end

-- slotAt(px, py) -> x, y, count of the slot in use there, or nil.
-- callback(x, y) with the slot's top-left corner, or callback(nil) on cancel.
function Placer.Start(name, slotAt, callback)
    if active then return end
    if not overlay then build() end
    active = { name = name, slotAt = slotAt, callback = callback, age = 0 }
    overlay:Show(true)
    pcall(function() overlay:Raise() end)
    draw()
end

function Placer.IsActive()
    return active ~= nil
end

function Placer.Tick(dt)
    if not active then return end
    active.age = active.age + (tonumber(dt) or 0)
    if active.age > TIMEOUT_MS then
        finish(nil, nil)
        return
    end
    draw()
end

function Placer.Free()
    active = nil
    if overlay then
        overlay:Show(false)
        pcall(function() api.Interface:Free(overlay) end)
        overlay = nil
        edges = {}
    end
end

return Placer
