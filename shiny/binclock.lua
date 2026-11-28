--[[
     Licensed under GNU General Public License v2
      * (c) 2017, Luca CPZ
      * (c) 2013, romockee
      * (c) 2019, shdb
--]]

local gears     = require("gears")
local wibox     = require("wibox")
local dpi       = require("beautiful.xresources").apply_dpi
local beautiful = require("beautiful")
local date      = os.date
local ipairs    = ipairs
local math      = math
local select    = select
local string    = string

local binclock = {}

function binclock.dec2bin(num, bits)
    local bits, t = bits or select(2, math.frexp(num)), {}
    for b = bits, 1, -1 do
        t[b] = math.fmod(num, 2)
        num = (num - t[b]) / 2
    end
    return t
end

function binclock.update_col(dots, val, count)
    local i = 4
    for idx, bit in ipairs(binclock.dec2bin(val, 4)) do
        if bit >= 1 then
            dots[idx].bg = binclock.color_active
        elseif i > count then
            dots[idx].bg = binclock.color_off
        else
            dots[idx].bg = binclock.color_inactive
        end
        i = i - 1
    end
end

local function make_col(dotsize, step, default_bg)
    local dots = {}
    local col = wibox.layout.fixed.vertical()
    col.spacing = step
    for i = 1, 4 do
        local dot = wibox.widget {
            bg            = default_bg,
            forced_width  = dotsize,
            forced_height = dotsize,
            widget        = wibox.container.background,
        }
        dots[i] = dot
        col:add(dot)
    end
    return col, dots
end

local function factory(args)
    local args = args or {}

    binclock.width          = args.width or dpi(34)
    binclock.height         = args.height or dpi(16)
    binclock.show_seconds   = args.show_seconds ~= false
    binclock.color_active   = args.color_active or beautiful.highlight
    binclock.color_inactive = args.color_inactive or beautiful.fg_normal
    binclock.color_off      = beautiful.bg_urgent
    binclock.dotsize        = math.floor(binclock.height / 5)
    binclock.step           = math.floor(binclock.dotsize / 3)

    local col_count = binclock.show_seconds and 6 or 4
    local hstep = math.max(1, math.floor((binclock.width - col_count * binclock.dotsize + 3) / 8))

    local h1_col, h1_dots = make_col(binclock.dotsize, binclock.step, binclock.color_off)
    local h2_col, h2_dots = make_col(binclock.dotsize, binclock.step, binclock.color_off)
    local m1_col, m1_dots = make_col(binclock.dotsize, binclock.step, binclock.color_off)
    local m2_col, m2_dots = make_col(binclock.dotsize, binclock.step, binclock.color_off)

    local groups = {
        layout  = wibox.layout.fixed.horizontal,
        spacing = hstep * 2,
        {
            layout  = wibox.layout.fixed.horizontal,
            spacing = 1,
            h1_col,
            h2_col,
        },
        {
            layout  = wibox.layout.fixed.horizontal,
            spacing = 1,
            m1_col,
            m2_col,
        },
    }

    local s1_dots, s2_dots
    if binclock.show_seconds then
        local s1_col, s2_col
        s1_col, s1_dots = make_col(binclock.dotsize, binclock.step, binclock.color_off)
        s2_col, s2_dots = make_col(binclock.dotsize, binclock.step, binclock.color_off)
        table.insert(groups, {
            layout  = wibox.layout.fixed.horizontal,
            spacing = 1,
            s1_col,
            s2_col,
        })
    end

    binclock.widget = wibox.widget {
        {
            groups,
            left   = hstep,
            right  = hstep,
            widget = wibox.container.margin,
        },
        valign = "center",
        halign = "center",
        widget = wibox.container.place,
    }

    local function update()
        local t = date("*t")
        local hour = string.format("%02d", t.hour)
        local min  = string.format("%02d", t.min)

        binclock.update_col(h1_dots, tonumber(string.sub(hour, 1, 1)), 2)
        binclock.update_col(h2_dots, tonumber(string.sub(hour, 2, 2)), 4)

        binclock.update_col(m1_dots, tonumber(string.sub(min, 1, 1)), 3)
        binclock.update_col(m2_dots, tonumber(string.sub(min, 2, 2)), 4)

        if binclock.show_seconds then
            local sec = string.format("%02d", t.sec)
            binclock.update_col(s1_dots, tonumber(string.sub(sec, 1, 1)), 3)
            binclock.update_col(s2_dots, tonumber(string.sub(sec, 2, 2)), 4)
        end
    end

    update()

    gears.timer {
        autostart = true,
        timeout   = binclock.show_seconds and 1 or 60,
        callback  = update,
    }

    return binclock.widget
end

--return factory
return setmetatable({}, { __call = function(_, ...) return factory(...) end })
