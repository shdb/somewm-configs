local capi       = { screen = screen }
local beautiful  = require("beautiful")
local dpi        = require("beautiful.xresources").apply_dpi
local gears      = require("gears")
local wibox      = require("wibox")
local awful      = require("awful")
local awcommon   = require("awful.widget.common")
local attachment = require("awful._attachment")
local cst        = require("naughty.constants")

local default_widget = require("naughty.widget._default")

local positions = {
    top_left      = { corner = "top_left",     x =  1, y =  1, pref = "bottom", anchor = "front"  },
    top_middle    = { corner = "top",          x =  0, y =  1, pref = "bottom", anchor = "middle" },
    top_right     = { corner = "top_right",    x = -1, y =  1, pref = "bottom", anchor = "back"   },
    bottom_left   = { corner = "bottom_left",  x =  1, y = -1, pref = "top",    anchor = "front"  },
    bottom_middle = { corner = "bottom",       x =  0, y = -1, pref = "top",    anchor = "middle" },
    bottom_right  = { corner = "bottom_right", x = -1, y = -1, pref = "top",    anchor = "back"   },
}

local by_position = setmetatable({}, { __mode = "k" })

local function init_screen(s)
    if not s or not s.valid then return nil end
    if by_position[s] then return by_position[s] end

    by_position[s] = {}
    for pos in pairs(positions) do
        by_position[s][pos] = {}
    end
    return by_position[s]
end

awful.screen.connect_for_each_screen(init_screen)

capi.screen.connect_signal("removed", function(scr)
    gears.timer.delayed_call(function()
        by_position[scr] = nil
    end)
end)

local function update_position(s, position, preset)
    local stacks = init_screen(s)
    if not stacks then return end

    local list = stacks[position]
    local spec = positions[position]
    if not list or not spec then return end

    preset = preset or {}
    local padding = preset.padding or beautiful.notification_padding or dpi(16)
    local spacing = beautiful.notification_spacing or dpi(8)

    for k, wdg in ipairs(list) do
        if k == 1 then
            attachment.corner(wdg, spec.corner, {
                x = spec.x * padding,
                y = spec.y * padding,
            }, 1, nil, true)
        else
            awful.placement.next_to(wdg, {
                geometry            = list[k - 1],
                preferred_positions = spec.pref,
                preferred_anchors   = spec.anchor,
                offset              = { y = spec.y * spacing },
            })
        end
    end
end

local function generate_widget(args, n)
    local w = gears.protected_call(
        wibox.widget.base.make_widget_from_value,
        args.widget_template or (n and n.widget_template) or default_widget
    )

    if not w then
        w = gears.protected_call(wibox.widget.base.make_widget_from_value, default_widget)
        if not w then
            if n and n._private then
                n._private.widget_template_failed = true
            end
            return nil
        end
    end

    if w.set_width then
        w:set_width(n.max_width or beautiful.notification_max_width or dpi(500))
    end

    awcommon._set_common_property(w, "notification", n)

    return w
end

local function new(args)
    args = args or {}
    local n = args.notification
    if not n then return nil end

    local preset = n.preset or {}
    local position = args.position or n.position or preset.position
        or beautiful.notification_position or "top_right"
    if not positions[position] then
        position = "top_right"
    end

    local s = n.screen or awful.screen.focused() or capi.screen.primary
    if not s or not s.valid then return nil end

    local widget = generate_widget(args, n)
    if not widget then return nil end

    local popup_args = {
        ontop        = true,
        visible      = false,
        placement    = false,
        screen       = s,
        widget       = widget,
        bg           = args.bg or beautiful.notification_bg,
        fg           = args.fg or beautiful.notification_fg,
        shape        = args.shape or beautiful.notification_shape,
        border_width = args.border_width or beautiful.notification_border_width or 1,
        border_color = args.border_color or beautiful.notification_border_color,
    }

    local box = awful.popup(popup_args)

    local bg = box.widget:get_children_by_id("background_role")[1]
    if bg then
        if bg.set_notification then
            bg:set_notification(n)
            box.border_width = 0
        else
            bg:set_bg(n.bg)
            box.border_width = n.border_width
        end
    end

    local finished = false
    local function on_margin()
        update_position(s, position, preset)
    end

    local function finish()
        if finished then return end
        finished = true

        box.visible = false

        local stacks = by_position[s]
        if stacks and stacks[position] then
            for k, v in ipairs(stacks[position]) do
                if v == box then
                    table.remove(stacks[position], k)
                    break
                end
            end
        end

        n:disconnect_signal("destroyed", finish)
        n:disconnect_signal("property::margin", on_margin)
        n:disconnect_signal("property::suspended", box._private.on_suspended)

        update_position(s, position, preset)
    end

    box._private.on_suspended = function(_, value)
        if value then
            finish()
        end
    end

    local function dismiss(reason)
        return function()
            if not finished then
                n:destroy(reason)
            end
        end
    end

    box:buttons(gears.table.join(
        awful.button({}, 1, dismiss(cst.notification_closed_reason.dismissed_by_user)),
        awful.button({}, 3, dismiss(cst.notification_closed_reason.silent))
    ))

    n:connect_signal("property::margin", on_margin)
    n:connect_signal("property::suspended", box._private.on_suspended)
    n:connect_signal("destroyed", finish)

    box:_apply_size_now()

    local stacks = init_screen(s)
    table.insert(stacks[position], box)
    update_position(s, position, preset)

    box.visible = true

    return box
end

return setmetatable({ display = new }, {
    __call = function(_, args)
        return new(args)
    end,
})
