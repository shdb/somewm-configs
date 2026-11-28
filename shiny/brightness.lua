local gears     = require('gears')
local awful     = require('awful')
local gio       = require('lgi').Gio
local wibox     = require('wibox')
local naughty   = require('naughty')
local beautiful = require('beautiful')
local math      = require('math')

local maxsysfsbrightness = 0
local percentage = 0
local sysfspath = ''
local status = ''
local infotext = nil
local vbar = wibox.widget.progressbar()
local brightnessicon = wibox.widget.imagebox()
--local xrandr = nil

brightness = {}
brightness.mt = {}

function brightness.check_backlight()
    local blbasepath = '/sys/class/backlight/'
    local bllist = gio.File.new_for_path(blbasepath):enumerate_children("standard::*", 0)
    if not bllist then
--        xrandr = true
        return nil
    end
    for file in function() return bllist:next_file() end do
        local bl = file:get_display_name()
        xrandr = false
        sysfspath = blbasepath .. bl .. '/'
        return bl
    end
--    xrandr = true
    return nil
end

function brightness.update()
    if sysfspath == '' then return end
    if xrandr == true then
        awful.spawn.easy_async_with_shell('xrandr --current --verbose | grep -i brightness | head -n1 | cut -f2 -d" "' , function(stat)
            local val = tonumber(stat)
            if val and val == val then
                percentage = math.max(0, math.min(100, val * 100))
                vbar:set_value(percentage)
            end
        end)
    else
        gio.File.new_for_path(sysfspath .. 'brightness'):load_contents_async(nil,function(file,task,c)
            local content = file:load_contents_finish(task)
            if content then
                local cur = tonumber(string.gsub(content, "\n$", ""))
                local max = tonumber(maxsysfsbrightness)
                if cur and cur == cur and max and max > 0 then
                    percentage = math.max(0, math.min(100, math.floor(cur / max * 100)))
                    vbar:set_value(percentage)
                end
            end
        end)
    end
end

function brightness.get_max()
    if sysfspath == '' then return end
    gio.File.new_for_path(sysfspath .. 'max_brightness'):load_contents_async(nil,function(file,task,c)
        local content = file:load_contents_finish(task)
        if content then
            local max = tonumber(string.gsub(content, "\n$", ""))
            if max and max > 0 then
                maxsysfsbrightness = max
                brightness.update()
            end
        end
    end)
end

function brightness.adjust(amount)
    local max = tonumber(maxsysfsbrightness)
    if sysfspath == '' or not max or max <= 0 then return end
    local newperc = percentage + amount
    local amountabs = math.abs(amount)
    if newperc > 100 then newperc = 100 end
    if newperc < amountabs then newperc = amountabs end
    newperc = math.floor((newperc + amountabs / 2) / amountabs) * amountabs

--    if xrandr == true then
--        local newxbrightness = newperc / 100
--        awful.spawn.with_shell('for i in $(xrandr --current | grep " conn" | cut -f1 -d" "); do xrandr --current --output $i --brightness ' .. newxbrightness .. "; done")
--    else
    local newsysfsbrightness = math.floor(max / 100 * newperc + 0.5)
    gio.File.new_for_path(sysfspath .. 'brightness'):replace_contents_async(tostring(newsysfsbrightness),nil,nil,{},nil,nil,0)
--    end

    vbar:set_value(newperc)
    naughty.notification {
        title = "Brightness",
        message = tostring(newperc),
        timeout = 2,
        screen = awful.screen.focused(),
    }
    percentage = newperc
end

function brightness.new(o)
    setmetatable(o, brightness.mt)
    if not o.check_backlight() then
        local openbox = wibox.widget.textbox()
        openbox:set_markup('')
        local empty = { layout = wibox.layout.fixed.horizontal, openbox }
        o.widget = empty
        o.get_widget = function() return empty end
        return o
    end
    --if not xrandr then o.get_max() end
    o.get_max()
    local bar = wibox.widget {
        {
            color            = beautiful.fg_normal,
            border_color     = beautiful.bg_normal,
            background_color = beautiful.graph_bg,
            max_value        = 100,
            widget           = vbar,
        },
        forced_width     = 4,
        direction        = 'east',
        layout           = wibox.container.rotate,
    }
    local bar_unrotated = wibox.widget {
        {
            vbar,
            strategy = 'exact',
            width    = beautiful.menu_height,
            height   = 4,
            widget   = wibox.container.constraint,
        },
        valign = 'center',
        widget = wibox.container.place,
    }

    brightnessicon:set_image(beautiful.brightness)

    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup( shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, " ]"))

    local widgetboxes = {openbox, brightnessicon, bar, bar_unrotated, closebox}
    for i, widgetbox in ipairs(widgetboxes) do
        widgetbox:buttons(
            gears.table.join(
                awful.button({ }, 1, function() o.adjust(-5) end),
                awful.button({ }, 3, function() o.adjust( 5) end),
                awful.button({ }, 4, function() o.adjust( 1) end),
                awful.button({ }, 5, function() o.adjust(-1) end)
            )
        )
    end

    gears.timer {
        autostart = true,
        timeout   = 5,
        callback  = function()
            o.update()
        end
    }

    o.update()

    o.widget = {layout = wibox.layout.fixed.horizontal, openbox, brightnessicon, bar, closebox}
    local widget_rotated = {layout = wibox.layout.fixed.horizontal, openbox, brightnessicon, bar_unrotated, closebox}
    o.get_widget = function(rotated)
        return rotated and widget_rotated or o.widget
    end
    return o
end

return setmetatable({}, { __call = function(_, ...) return brightness:new(...) end })
