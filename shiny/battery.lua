local gears     = require('gears')
local awful     = require('awful')
local gio       = require('lgi').Gio
local wibox     = require('wibox')
local naughty   = require('naughty')
local beautiful = require('beautiful')
local math      = require('math')

local data = {}
data['energy_full'] = 0
data['energy']      = 0
data['power']       = 0
data['status']      = ''
local percentage    = 0
local infotext      = nil
local sysfspath     = '/sys/class/power_supply/BAT0/'
local batteryicon   = wibox.widget.imagebox()

local function have_battery()
   local f = io.open(sysfspath .. 'energy_now', 'r')
   if f ~= nil then
       io.close(f)
       return true
   else
       return false
   end
end

local function get_file_content(file, var)
    gio.File.new_for_path(file):load_contents_async(nil,function(file,task,c)
        local content = file:load_contents_finish(task)
        if content then
            data[var] = string.gsub(content, '\n$', '')
        end
    end)
end

local function update(wdg)
    get_file_content(sysfspath .. 'power_now',  'power')
    get_file_content(sysfspath .. 'energy_now', 'energy')
    get_file_content(sysfspath .. 'status',     'status')

    local energy = tonumber(data['energy'])
    local energy_full = tonumber(data['energy_full'])
    if not energy or energy ~= energy or not energy_full or energy_full <= 0 then
        return
    end

    percentage = math.max(0, math.min(100, math.floor(energy / energy_full * 100)))
    wdg:set_value(percentage)
    local charging = false
    if data['status'] == 'Charging' then charging = true end
    if percentage >= 30 then
        wdg:set_color(beautiful.fg_normal)
        if charging then
            batteryicon:set_image(beautiful.battery_plus)
        else
            batteryicon:set_image(beautiful.battery)
        end
    elseif percentage < 15 then
        wdg:set_color(beautiful.fg_urgent)
        if charging then
            batteryicon:set_image(beautiful.battery_red_plus)
        else
            batteryicon:set_image(beautiful.battery_red)
        end
    elseif percentage < 30 then
        wdg:set_color(beautiful.highlight)
        if charging then
            batteryicon:set_image(beautiful.battery_yellow_plus)
        else
            batteryicon:set_image(beautiful.battery_yellow)
        end
    end
end

local function add_info()
    local remaining_text = ''
    local remaining = 0

    local power = tonumber(data['power'])
    local energy = tonumber(data['energy'])
    local energy_full = tonumber(data['energy_full'])
    if not power or power == 0 or not energy or not energy_full then
        remaining = 0
    elseif data['status'] == 'Discharging' then
        remaining = (energy * 3600) / power / 60
    elseif data['status'] == 'Charging' then
        remaining = 3600 * (energy_full - energy) / power / 60
    end

    if remaining ~= 0 then
        local hours
        local minutes
        remaining_text = '\nremaining: '
        if remaining > 60 then
            hours = math.floor(remaining / 60)
            minutes = string.format('%02d', math.floor(remaining % 60 + 0.5))
            remaining_text = remaining_text  .. shiny.fg(beautiful.highlight, hours .. ':' .. minutes)
        else
            minutes = string.format('%02d', math.floor(remaining + 0.5))
            remaining_text = remaining_text .. shiny.fg(beautiful.highlight, minutes)
        end
    end

    infotext = naughty.notification {
        message = data['status'] .. ': ' .. shiny.fg(beautiful.highlight, tostring(percentage) .. '%') .. remaining_text,
        timeout = 0,
        hover_timeout = 0.5,
        screen = awful.screen.focused(),
        icon = beautiful.battery,
    }
end

local function new(args)
    local args = args or {}
    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()

    if not have_battery() then
        openbox:set_markup('')
        local empty = { layout = wibox.layout.fixed.horizontal, openbox }
        return {
            widget = empty,
            get_widget = function() return empty end,
        }
    end

    get_file_content(sysfspath .. 'energy_full', 'energy_full')
    local vbar = wibox.widget.progressbar()
    local bar = wibox.widget {
        {
            color            = beautiful.fg_normal,
            border_color     = beautiful.bg_normal,
            background_color = beautiful.graph_bg,
            max_value        = 100,
            widget           = vbar,
        },
        forced_width = 4,
        direction    = 'east',
        layout       = wibox.container.rotate,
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

    batteryicon:set_image(beautiful.battery)

    openbox:set_markup( shiny.fg(beautiful.highlight, '[ '))
    closebox:set_markup(shiny.fg(beautiful.highlight, ' ]'))

    gears.timer {
        autostart = true,
        timeout   = 5,
        callback  = function()
            update(vbar)
        end
    }

    local boxes = {batteryicon, bar, bar_unrotated, openbox, closebox}
    for boxCount = 1, #boxes do
        boxes[boxCount]:connect_signal('mouse::enter', function() add_info() end)
        boxes[boxCount]:connect_signal('mouse::leave', function() shiny.remove_notify(infotext) end)
    end

    update(vbar)

    local widget_normal = { layout = wibox.layout.fixed.horizontal, openbox, batteryicon, bar, closebox }
    local widget_rotated = { layout = wibox.layout.fixed.horizontal, openbox, batteryicon, bar_unrotated, closebox }

    return {
        widget = widget_normal,
        get_widget = function(rotated)
            return rotated and widget_rotated or widget_normal
        end,
    }
end

return setmetatable({}, { __call = function(_, ...) return new(...) end })
