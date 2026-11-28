local shiny     = require("shiny")
local gears     = require("gears")
local naughty   = require("naughty")
local awful     = require("awful")
local gio       = require("lgi").Gio
local wibox     = require("wibox")
local beautiful = require("beautiful")

local infotext   = nil
local mem_total  = nil
local mem_avail  = nil
local swap_total = nil
local swap_free  = nil

local function color_pct(pct, text)
    if pct >= 80 then
        return shiny.fg(beautiful.fg_urgent, text)
    elseif pct >= 50 then
        return shiny.fg(beautiful.highlight, text)
    end
    return text
end

local function format_title()
    if not mem_total or not mem_avail or mem_total <= 0 then
        return shiny.bold("RAM")
    end
    local pct = math.max(0, math.min(100, (1 - (mem_avail / mem_total)) * 100))
    return shiny.bold("RAM: " .. color_pct(pct, string.format("%5.1f%%", pct)))
end

local function format_meminfo()
    if not mem_total or not mem_avail or mem_total <= 0 then
        return "Loading..."
    end

    local mem_used_gb  = (mem_total - mem_avail) / (1024 * 1024)
    local mem_total_gb = mem_total / (1024 * 1024)
    local lines = {
        string.format("RAM:  %5.2f / %5.2f GB", mem_used_gb, mem_total_gb),
    }

    if swap_total and swap_total > 0 and swap_free then
        local swap_used_gb  = (swap_total - swap_free) / (1024 * 1024)
        local swap_total_gb = swap_total / (1024 * 1024)
        local swap_pct = math.max(0, math.min(100, (swap_used_gb / swap_total_gb) * 100))
        table.insert(lines, string.format("Swap: %5.2f / %5.2f GB (%s)",
            swap_used_gb, swap_total_gb, color_pct(swap_pct, string.format("%4.1f%%", swap_pct))))
    end

    return table.concat(lines, "\n")
end

local function refresh_popup()
    if infotext and not (infotext._private and infotext._private.is_destroyed) then
        infotext.title = format_title()
        infotext.message = format_meminfo()
    end
end

local function update(wdg)
    gio.File.new_for_path("/proc/meminfo"):load_contents_async(nil, function(file, task)
        local content = file:load_contents_finish(task)
        if not content then return end

        local parsed = {}
        for line in content:gmatch("[^\n]+") do
            local key, val = line:match("^(%w+):%s+(%d+)")
            if key then
                parsed[key] = tonumber(val)
            end
        end

        mem_total  = parsed.MemTotal
        mem_avail  = parsed.MemAvailable
        swap_total = parsed.SwapTotal
        swap_free  = parsed.SwapFree

        if mem_total and mem_total > 0 and mem_avail then
            local percentage = math.max(0, math.min(100, (1 - (mem_avail / mem_total)) * 100))
            wdg:set_value(percentage)
        end

        refresh_popup()
    end)
end

local function add_info()
    if not mem_total or not mem_avail then return end
    if infotext and not (infotext._private and infotext._private.is_destroyed) then
        refresh_popup()
        return
    end

    local n = naughty.notification {
        title   = format_title(),
        message = format_meminfo(),
        timeout = 0,
        screen  = awful.screen.focused(),
        icon    = beautiful.mem,
    }
    infotext = n
    n:connect_signal("destroyed", function()
        if infotext == n then
            infotext = nil
        end
    end)
end

local function remove_info()
    if infotext then
        local n = infotext
        infotext = nil
        shiny.remove_notify(n)
    end
end

local function new()
    local vbar = wibox.widget.progressbar()
    local bar = wibox.widget {
        {
            color = {
                type = "linear",
                from = { 0, 0 },
                to   = { 10, 0 },
                stops = {
                    { 0,   beautiful.fg_normal },
                    { 0.5, beautiful.graph_center },
                    { 1.0, beautiful.graph_end }
                }
            },
            border_color     = beautiful.bg_normal,
            background_color = beautiful.graph_bg,
            max_value        = 100,
            widget           = vbar,
        },
        forced_width = 4,
        direction    = "east",
        layout       = wibox.container.rotate,
    }
    local bar_unrotated = wibox.widget {
        {
            vbar,
            strategy = "exact",
            width    = beautiful.menu_height,
            height   = 4,
            widget   = wibox.container.constraint,
        },
        valign = "center",
        widget = wibox.container.place,
    }

    local memicon = wibox.widget.imagebox()
    memicon:set_image(beautiful.mem)

    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup( shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, " ]"))

    gears.timer {
        autostart = true,
        timeout   = 1,
        callback  = function()
            update(vbar)
        end
    }

    local widget_normal = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, memicon, bar, closebox,
    }
    local widget_rotated = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, memicon, bar_unrotated, closebox,
    }

    for _, w in ipairs({ widget_normal, widget_rotated }) do
        w:connect_signal("mouse::enter", add_info)
        w:connect_signal("mouse::leave", remove_info)
    end

    update(vbar)

    return {
        widget = widget_normal,
        get_widget = function(rotated)
            return rotated and widget_rotated or widget_normal
        end,
    }
end

return setmetatable({}, { __call = function(_, ...) return new(...) end })
