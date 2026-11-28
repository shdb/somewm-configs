local shiny     = require('shiny')
local gears     = require('gears')
local naughty   = require('naughty')
local awful     = require('awful')
local gstr      = require('gears.string')
local gio       = require('lgi').Gio
local wibox     = require('wibox')
local beautiful = require('beautiful')

local total_prev_cpu = {}
local idle_prev_cpu = {}
local percentage_cpu = {}
local hwmon_num = nil
local hwmon_best_prio = math.huge
local current_temp = nil
local infotext = nil

local hwmon_priority = {
    k10temp  = 1,
    coretemp = 1,
    zenpower = 1,
    acpitz   = 2,
}

local function color_pct(pct, text)
    if pct >= 80 then
        return shiny.fg(beautiful.fg_urgent, text)
    elseif pct >= 50 then
        return shiny.fg(beautiful.highlight, text)
    end
    return text
end

local function color_temp(deg, text)
    if deg >= 85 then
        return shiny.fg(beautiful.fg_urgent, text)
    elseif deg >= 70 then
        return shiny.fg(beautiful.highlight, text)
    end
    return text
end

local function format_title()
    local parts = {}
    if percentage_cpu['cpu'] then
        local total_pct = percentage_cpu['cpu']
        table.insert(parts, 'CPU: ' .. color_pct(total_pct, string.format('%5.1f%%', total_pct)))
    else
        table.insert(parts, 'CPU')
    end
    if current_temp then
        table.insert(parts, color_temp(current_temp, string.format('%.0f°C', current_temp)))
    end
    return shiny.bold(table.concat(parts, '  |  '))
end

local function format_cpuinfo()
    local cpu_perc = {}
    for i, percentage in pairs(percentage_cpu) do
        local cpu_num = tonumber(i:match('cpu(%d+)'))
        if cpu_num then
            cpu_perc[cpu_num + 1] = percentage
        end
    end

    if #cpu_perc == 0 then
        return 'Loading...'
    end

    local num_width = #tostring(math.max(0, #cpu_perc - 1))
    local entries = {}
    for i, percentage in ipairs(cpu_perc) do
        local label = string.format('CPU%' .. num_width .. 'd: ', i - 1)
        local value = color_pct(percentage, string.format('%5.1f%%', percentage))
        entries[i] = label .. value
    end

    if #entries >= 8 then
        local rows = math.ceil(#entries / 2)
        local lines = {}
        for r = 1, rows do
            local left = entries[r]
            local right = entries[r + rows]
            lines[r] = right and (left .. '   ' .. right) or left
        end
        return table.concat(lines, '\n')
    end

    return table.concat(entries, '\n')
end

local function refresh_popup()
    if infotext and not (infotext._private and infotext._private.is_destroyed) then
        infotext.title = format_title()
        infotext.message = format_cpuinfo()
    end
end

local function updateload(wdg)
    gio.File.new_for_path('/proc/stat'):load_contents_async(nil, function(file, task)
        local content = file:load_contents_finish(task)
        if content then
            local lines = gstr.split(content, '\n')
            for _, cpustr in ipairs(lines) do
                local cpu, user, nice, system, idle, iowait, irq, softirq, steal =
                    cpustr:match('(cpu%d*)%s+(%d+)%s(%d+)%s(%d+)%s(%d+)%s(%d+)%s(%d+)%s(%d+)%s(%d+)')

                if not cpu then break end
                local idle_total = idle + iowait
                local total = user + nice + system + idle + iowait + irq + softirq + steal
                local idle_prev = idle_prev_cpu[cpu]
                local total_prev = total_prev_cpu[cpu]

                if total_prev and total > total_prev then
                    local dtotal = total - total_prev
                    local percentage = math.max(0, math.min(100, (1 - (idle_total - idle_prev) / dtotal) * 100))
                    if cpu == 'cpu' then
                        wdg:add_value(percentage)
                    end
                    percentage_cpu[cpu] = percentage
                end

                total_prev_cpu[cpu] = total
                idle_prev_cpu[cpu] = idle_total
            end

            refresh_popup()
        end
    end)
end

local function updatetemp(textbox)
    if not hwmon_num then
        textbox:set_markup('nv')
        return
    end
    gio.File.new_for_path('/sys/class/hwmon/hwmon' .. hwmon_num .. '/temp1_input'):load_contents_async(nil, function(file, task)
        local content = file:load_contents_finish(task)
        local raw = content and tonumber(content:match('%-?%d+'))
        if raw then
            local deg = raw / 1000
            current_temp = deg
            textbox:set_markup(color_temp(deg, string.format('%.0f°', deg)))
        else
            current_temp = nil
            textbox:set_markup('nv')
        end
    end)
end

local function get_hwmon(textbox)
    local hwmon_path = '/sys/class/hwmon/'
    local file_list = gio.File.new_for_path(hwmon_path):enumerate_children('standard::*', 0)
    if not file_list then return end
    for file in function() return file_list:next_file() end do
        local hwmon = file:get_display_name()
        gio.File.new_for_path(hwmon_path .. hwmon .. '/name'):load_contents_async(nil, function(f, task)
            local content = f:load_contents_finish(task)
            if not content then return end
            local name = content:gsub('%s+$', '')
            local prio = hwmon_priority[name]
            if prio and prio < hwmon_best_prio then
                hwmon_best_prio = prio
                hwmon_num = hwmon:match('(%d+)$')
                updatetemp(textbox)
            end
        end)
    end
end

local function add_info()
    if infotext and not (infotext._private and infotext._private.is_destroyed) then
        refresh_popup()
        return
    end

    local n = naughty.notification {
        title   = format_title(),
        message = format_cpuinfo(),
        timeout = 0,
        screen  = awful.screen.focused(),
        icon    = beautiful.cpu,
    }
    infotext = n
    n:connect_signal('destroyed', function()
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
    local cpugraph_widget = wibox.widget {
        max_value        = 100,
        color            = beautiful.fg_normal,
        background_color = beautiful.graph_bg,
        border_color     = beautiful.bg_normal,
        forced_width     = 50,
        step_width       = 2,
        step_spacing     = 1,
        widget           = wibox.widget.graph
    }

    local tempbox = wibox.widget.textbox()

    local cpuicon = wibox.widget.imagebox()
    cpuicon:set_image(beautiful.cpu)

    local tempicon = wibox.widget.imagebox()
    tempicon:set_image(beautiful.temp)

    local openbox  = wibox.widget.textbox()
    local sepbox   = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup( shiny.fg(beautiful.highlight, '[ '))
    closebox:set_markup(shiny.fg(beautiful.highlight, ' ]'))
    sepbox:set_markup(  shiny.fg(beautiful.highlight, ' | '))

    get_hwmon(tempbox)
    gears.timer {
        autostart = true,
        timeout   = 1,
        callback  = function()
            updateload(cpugraph_widget)
            updatetemp(tempbox)
        end
    }

    local widget = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, cpuicon, cpugraph_widget, sepbox, tempicon, tempbox, closebox,
    }
    widget:connect_signal('mouse::enter', add_info)
    widget:connect_signal('mouse::leave', remove_info)

    updateload(cpugraph_widget)

    return widget
end

return setmetatable({}, { __call = function(_, ...) return new(...) end })
