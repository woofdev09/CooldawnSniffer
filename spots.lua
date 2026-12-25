local api = require("api")
local UI = require("CooldawnSniffer/ui")
local Tracker = require("CooldawnSniffer/tracker")

-- The icons on screen, one small click-through window per placed ability.
--
-- SIZE and positions are SCREEN pixels: one action bar square measures 42x42
-- including its border. UI.Px converts them, so UI scale does not change them.
--
-- The client gives addons no way to find the real action bar squares, so a
-- slot is simply a square something was already placed on. Up to four
-- abilities share one: bottom right, bottom left, top right, top left.

local Spots = {}

Spots.SIZE = 42
Spots.MAX_PER_SLOT = 4

local PAD = 3              -- between the slot's edge and the icons
local GAP = 2              -- between icons sharing a slot
local CELL = (Spots.SIZE - 2 * PAD - GAP) / 2
local FAR = PAD + CELL + GAP
local CORNERS = { { FAR, FAR }, { PAD, FAR }, { FAR, PAD }, { PAD, PAD } }

local widgets = {}

local function build(ability)
    local id = "cdsniffer_spot_" .. ability.id
    local wnd = api.Interface:CreateEmptyWindow(id)
    UI.SetPickable(wnd, false)

    local icon = CreateItemIconButton(id .. "_icon", wnd)
    icon:AddAnchor("TOPLEFT", wnd, 0, 0)
    icon:Show(true)
    UI.SetPickable(icon, false)

    local shade = icon:CreateColorDrawable(0, 0, 0, 0.65, "overlay")
    shade:AddAnchor("TOPLEFT", icon, 0, 0)
    shade:AddAnchor("BOTTOMRIGHT", icon, 0, 0)
    shade:SetVisible(false)

    -- Child of the window, not the icon, so the shade cannot cover the number.
    local timer = wnd:CreateChildWidget("label", id .. "_timer", 0, true)
    timer:AddAnchor("CENTER", wnd, 0, 0)
    timer.style:SetAlign(ALIGN.CENTER)
    timer.style:SetOutline(true)
    timer.style:SetColor(1, 1, 1, 1)
    timer:SetText("")
    UI.SetPickable(timer, false)

    return { wnd = wnd, icon = icon, shade = shade, timer = timer, text = "" }
end

-- The slot under a screen point: x, y, how many abilities it holds. exceptId is
-- the ability being placed, which must not find its own old slot.
function Spots.SlotAt(abilities, px, py, exceptId)
    local x, y, count = nil, nil, 0
    for _, a in ipairs(abilities) do
        if a.x and a.y and a.id ~= exceptId then
            if not x and px >= a.x and px < a.x + Spots.SIZE
                and py >= a.y and py < a.y + Spots.SIZE then
                x, y = a.x, a.y
            end
        end
    end
    if not x then return nil end
    for _, a in ipairs(abilities) do
        if a.x == x and a.y == y and a.id ~= exceptId then count = count + 1 end
    end
    return x, y, count
end

-- This ability's place in its slot, and how many share it.
local function rank(abilities, index)
    local me = abilities[index]
    local place, total = 1, 0
    for i, a in ipairs(abilities) do
        if a.x == me.x and a.y == me.y then
            total = total + 1
            local s, mine = a.seq or 0, me.seq or 0
            if s < mine or (s == mine and i < index) then place = place + 1 end
        end
    end
    return place, total
end

local function layout(w, ability, place, total)
    local dx, dy, px = PAD, PAD, Spots.SIZE - 2 * PAD
    w.small = total > 1
    if w.small then
        local corner = CORNERS[place] or CORNERS[Spots.MAX_PER_SLOT]
        dx, dy, px = corner[1], corner[2], CELL
    end
    local size = UI.Px(px)
    w.wnd:SetExtent(size, size)
    w.wnd:RemoveAllAnchors()
    w.wnd:AddAnchor("TOPLEFT", "UIParent", UI.Px(ability.x + dx), UI.Px(ability.y + dy))
    w.icon:SetExtent(size, size)
    -- Wider than the icon so the number is never cut off.
    w.timer:SetExtent(size * 2, size)
    w.timer.style:SetFontSize(math.max(7, math.floor(UI.Px(w.small and 13 or 18) + 0.5)))
end

-- Make the screen match the list. Also called once a second, because UI scale
-- reads as 1 and anchors resolve wrong while the game is still loading.
function Spots.Sync(abilities)
    local wanted = {}
    for i, a in ipairs(abilities) do
        if a.x and a.y then
            wanted[a.id] = true
            local w = widgets[a.id]
            if not w then
                w = build(a)
                widgets[a.id] = w
            end
            layout(w, a, rank(abilities, i))
            if w.path ~= a.path then
                w.path = a.path
                pcall(function() F_SLOT.SetIconBackGround(w.icon, a.path) end)
            end
            if not w.shown then
                w.shown = true
                w.wnd:Show(true)
            end
        end
    end
    for id, w in pairs(widgets) do
        if not wanted[id] and w.shown then
            w.shown = false
            w.wnd:Show(false)
        end
    end
end

function Spots.Render(abilities, now)
    for _, a in ipairs(abilities) do
        local w = widgets[a.id]
        if w and w.shown then
            local left = Tracker.Remaining(a, now)
            local text = left and Tracker.Format(left, w.small) or ""
            if text ~= w.text then
                w.text = text
                w.timer:SetText(text)
                w.shade:SetVisible(left ~= nil)
            end
        end
    end
end

-- Bring a just-placed icon in front of whatever it was dropped on.
function Spots.Raise(id)
    local w = widgets[id]
    if w then pcall(function() w.wnd:Raise() end) end
end

function Spots.Free()
    for _, w in pairs(widgets) do
        w.wnd:Show(false)
        pcall(function() api.Interface:Free(w.wnd) end)
    end
    widgets = {}
end

return Spots
