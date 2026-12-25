local api = require("api")

-- ============================================================================
-- CooldawnSniffer UI primitives (copied from CCAlert, slider removed).
--
-- This is AddonUILib's CONSTRUCTION copied in, not a dependency on it: addons
-- here ship standalone, installable by copying one folder. The palette and the
-- two-drawable flat-control idiom are the shared house style; keeping them
-- byte-identical is what makes a dozen addons read as one UI family.
--
-- The rules that matter:
--   * flat control = full-bleed dark drawable with the tone inset by Px(1)
--   * shell window = dark body, 34-unit header, dragged BY THE TITLE
--   * section panel = 24-unit header plus a 4x24 accent stripe
--   * a button's own label is click-through, or it eats the button's OnClick
--   * NEVER ApplyButtonSkin: the skin carries the texture's own width/height
--     and OVERRIDES a SetExtent made before it, which is how you get
--     overlapping buttons.
-- ============================================================================

local UI = {}

UI.COLOR = {
    accent = {0.45, 0.72, 1, 1},
    white  = {1, 1, 1, 1},
    muted  = {0.64, 0.66, 0.70, 1},
    green  = {0.38, 0.95, 0.44, 1},
    amber  = {1, 0.78, 0.28, 1},

    dark   = {0.06, 0.06, 0.068, 0.96},
    panel  = {0.045, 0.045, 0.052, 0.84},
    header = {0.09, 0.09, 0.11, 0.98},
    border = {0, 0, 0, 0.92},

    button = {0.14, 0.14, 0.16, 0.95},
    active = {0.12, 0.28, 0.15, 0.95},
}

-- Device pixels. The overlay is a world HUD element, so a size of 30 means the
-- same 30 screen pixels at 80% and at 160% UI scale. Identity at 100%.
function UI.Px(n)
    local scale = 1
    local ok, s = pcall(function() return api.Interface:GetUIScale() end)
    if ok and type(s) == "number" and s > 0 then scale = s end
    return n / scale
end

-- Make a widget click-through (or pickable again).
--
-- EnablePick does NOT exist on every widget type: it is absent on labels, and
-- the client itself guards it rather than assuming (voice_hud.lua:234 does
-- `if nameLabel.EnablePick ~= nil then`). Clickable is the broader idiom - 65
-- client files use it, on windows, frames, icons and labels alike. Try the
-- specific one, fall back to the general one, and never blow up if a widget
-- type has neither.
function UI.SetPickable(widget, on)
    if not widget then return end
    if widget.EnablePick ~= nil then
        widget:EnablePick(on and true or false)
    elseif widget.Clickable ~= nil then
        widget:Clickable(on and true or false)
    end
end

local function tint(drawable, color)
    if not drawable or not color then return drawable end
    pcall(function()
        drawable:SetColor(color[1], color[2], color[3], color[4] or 1)
    end)
    return drawable
end

function UI.LabelColor(widget, color)
    if not widget or not widget.style or not color then return widget end
    pcall(function()
        widget.style:SetColor(color[1], color[2], color[3], color[4] or 1)
    end)
    return widget
end

-- Full-bleed colour behind a widget.
function UI.Fill(parent, color)
    if not parent or not parent.CreateColorDrawable then return nil end
    local c = color or UI.COLOR.panel
    local d = parent:CreateColorDrawable(c[1], c[2], c[3], c[4] or 1, "background")
    d:AddAnchor("TOPLEFT", parent, 0, 0)
    d:AddAnchor("BOTTOMRIGHT", parent, 0, 0)
    d:Show(true)
    return d
end

-- The flat-control construction: 1px dark outline with the tone drawn inside.
function UI.BorderedFill(parent, fillColor)
    if not parent or not parent.CreateColorDrawable then return nil, nil end
    local b = UI.COLOR.border
    local f = fillColor or UI.COLOR.button
    local border = parent:CreateColorDrawable(b[1], b[2], b[3], b[4], "background")
    border:AddAnchor("TOPLEFT", parent, 0, 0)
    border:AddAnchor("BOTTOMRIGHT", parent, 0, 0)
    border:Show(true)
    local inset = UI.Px(1)
    local fill = parent:CreateColorDrawable(f[1], f[2], f[3], f[4] or 1, "background")
    fill:AddAnchor("TOPLEFT", parent, inset, inset)
    fill:AddAnchor("BOTTOMRIGHT", parent, -inset, -inset)
    fill:Show(true)
    return fill, border
end

-- Dark shell window with a 34-unit header. The header is what drags, so the
-- body stays clickable.
function UI.Shell(id, width, height, title)
    local wnd = api.Interface:CreateEmptyWindow(id)
    wnd:SetExtent(width, height)
    UI.Fill(wnd, UI.COLOR.dark)

    local header = wnd:CreateChildWidget("emptywidget", id .. "_header", 0, true)
    header:AddAnchor("TOPLEFT", wnd, 0, 0)
    header:AddAnchor("TOPRIGHT", wnd, 0, 0)
    header:SetHeight(34)
    UI.Fill(header, UI.COLOR.header)

    local stripe = header:CreateColorDrawable(
        UI.COLOR.accent[1], UI.COLOR.accent[2], UI.COLOR.accent[3], 1, "overlay")
    stripe:AddAnchor("BOTTOMLEFT", header, 0, 0)
    stripe:AddAnchor("BOTTOMRIGHT", header, 0, 0)
    stripe:SetExtent(width, UI.Px(1))
    stripe:Show(true)

    local label = header:CreateChildWidget("label", id .. "_title", 0, true)
    label:AddAnchor("LEFT", header, 12, 0)
    label:SetHeight(34)
    label:SetText(title or "")
    label.style:SetAlign(ALIGN.LEFT)
    UI.LabelColor(label, UI.COLOR.accent)
    wnd.titleLabel = label

    local close = header:CreateChildWidget("button", id .. "_close", 0, true)
    close:SetExtent(24, 24)
    close:AddAnchor("RIGHT", header, -8, 0)
    UI.BorderedFill(close, UI.COLOR.button)
    close:SetText("X")
    UI.SetPickable(close, true)
    wnd.closeButton = close
    wnd.header = header

    -- Drag by the title bar. StartMoving updates the window's EXISTING anchor,
    -- so no RemoveAllAnchors here - stripping anchors first switches the widget
    -- to a different positioning mechanism and GetOffset starts returning
    -- scale-divided values.
    if header.EnableDrag then header:EnableDrag(true) end
    header:SetHandler("OnDragStart", function()
        wnd:StartMoving()
        api.Cursor:ClearCursor()
        api.Cursor:SetCursorImage(CURSOR_PATH.MOVE, 0, 0)
    end)
    header:SetHandler("OnDragStop", function()
        wnd:StopMovingOrSizing()
        api.Cursor:ClearCursor()
    end)

    return wnd
end

-- Grouped panel: 24-unit header with a 4x24 accent stripe on its left.
function UI.SectionPanel(parent, id, title, width, height)
    local panel = parent:CreateChildWidget("emptywidget", id, 0, true)
    panel:SetExtent(width, height)
    UI.Fill(panel, UI.COLOR.panel)

    local head = panel:CreateChildWidget("emptywidget", id .. "_head", 0, true)
    head:AddAnchor("TOPLEFT", panel, 0, 0)
    head:AddAnchor("TOPRIGHT", panel, 0, 0)
    head:SetHeight(24)
    UI.Fill(head, UI.COLOR.header)

    local stripe = head:CreateColorDrawable(
        UI.COLOR.accent[1], UI.COLOR.accent[2], UI.COLOR.accent[3], 1, "overlay")
    stripe:AddAnchor("LEFT", head, 0, 0)
    stripe:SetExtent(4, 24)
    stripe:Show(true)

    local label = head:CreateChildWidget("label", id .. "_label", 0, true)
    label:AddAnchor("LEFT", head, 10, 0)
    label:SetHeight(24)
    label:SetText(title or "")
    label.style:SetAlign(ALIGN.LEFT)
    UI.LabelColor(label, UI.COLOR.white)

    panel.header = head
    return panel
end

-- Flat button. The label is a plain child made click-through, because a picking
-- label swallows the button's own OnClick.
function UI.FlatButton(parent, id, text, width, height)
    local btn = parent:CreateChildWidget("button", id, 0, true)
    btn:SetExtent(width, height)
    local fill = UI.BorderedFill(btn, UI.COLOR.button)

    local label = btn:CreateChildWidget("label", id .. "_lbl", 0, true)
    label:AddAnchor("CENTER", btn, 0, 0)
    label:SetExtent(width, height)
    label:SetText(text or "")
    label.style:SetAlign(ALIGN.CENTER)
    UI.SetPickable(label, false)
    UI.LabelColor(label, UI.COLOR.white)

    btn.label = label
    btn.fillDrawable = fill

    function btn:SetLabel(t)
        self.label:SetText(t or "")
    end

    function btn:SetToggled(on)
        tint(self.fillDrawable, on and UI.COLOR.active or UI.COLOR.button)
        UI.LabelColor(self.label, on and UI.COLOR.green or UI.COLOR.muted)
    end

    return btn
end

-- Label with the house muted tone.
function UI.Text(parent, id, text, width, height, color)
    local lbl = parent:CreateChildWidget("label", id, 0, true)
    lbl:SetExtent(width, height)
    lbl:SetText(text or "")
    lbl.style:SetAlign(ALIGN.LEFT)
    UI.SetPickable(lbl, false)
    UI.LabelColor(lbl, color or UI.COLOR.muted)
    return lbl
end

return UI
