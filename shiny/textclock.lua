local shiny     = require("shiny")
local wibox     = require("wibox")
local naughty   = require("naughty")
local awful     = require("awful")
local gears     = require("gears")
local beautiful = require("beautiful")

local calendar   = nil
local cal_offset = 0
local hovered    = false

local function add_calendar(inc_offset)
    cal_offset = cal_offset + inc_offset

    local now = os.date("*t")
    local total_months = now.year * 12 + now.month - 1 + cal_offset
    local month = tostring(total_months % 12 + 1)
    local year  = tostring(math.floor(total_months / 12))

    awful.spawn.easy_async({ "cal", "-mw", month, year }, function(cal)
        if not hovered then return end

        if cal_offset == 0 then -- this month, highlight day and month
            cal = cal:gsub("(%d +)(" .. now.day .. ")(%s)", "%1" .. shiny.fg(beautiful.highlight, "%2") .. "%3", 1)
            cal = cal:gsub("^(%s+)(%w+%s+%d+)", "%1" .. shiny.fg(beautiful.highlight, "%2"), 1)
        end

        cal = cal:gsub("\n$", "")
        local ctext = string.format('<span font_desc="monospace">%s</span>', cal)

        if calendar then
            calendar.message = ctext
        else
            calendar = naughty.notification {
                message = ctext,
                timeout = 0,
                hover_timeout = 0.5,
                screen = awful.screen.focused(),
            }
        end
    end)
end

local function remove_calendar()
    hovered = false
    cal_offset = 0
    if calendar then
        shiny.remove_notify(calendar)
        calendar = nil
    end
end

local function new(args)
    local mytextclock = wibox.widget.textclock(
        "%a %d.%m.%Y " .. shiny.fg(beautiful.highlight, "|") .. " %H:%M:%S",
        1
    )
    mytextclock:connect_signal("mouse::enter", function()
        hovered = true
        add_calendar(0)
    end)
    mytextclock:connect_signal("mouse::leave", remove_calendar)

    mytextclock:buttons(
        gears.table.join(
            awful.button({ }, 1, function() add_calendar(-1) end),
            awful.button({ }, 3, function() add_calendar( 1) end),
            awful.button({ }, 4, function() add_calendar(-1) end),
            awful.button({ }, 5, function() add_calendar( 1) end)
        )
    )

    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup(shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, " ]"))

    return { layout = wibox.layout.fixed.horizontal, openbox, mytextclock, closebox }
end

return setmetatable({}, { __call = function(_, ...) return new(...) end })
