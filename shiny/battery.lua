local shiny     = require("shiny")
local gears     = require("gears")
local awful     = require("awful")
local gio       = require("lgi").Gio
local wibox     = require("wibox")
local naughty   = require("naughty")
local beautiful = require("beautiful")

local battery_uevent = nil
local state          = nil
local infotext       = nil
local batteryicon    = wibox.widget.imagebox()

local function parse_uevent(content)
    local props = {}
    for line in content:gmatch("[^\n]+") do
        local key, val = line:match("^([%w_]+)=(.*)$")
        if key then
            props[key] = val:gsub("%s+$", "")
        end
    end
    return props
end

local function detect_battery()
    local base = "/sys/class/power_supply/"
    local dir_iter = gio.File.new_for_path(base):enumerate_children("standard::name", 0)
    if not dir_iter then return nil end

    local names = {}
    for info in function() return dir_iter:next_file() end do
        names[#names + 1] = info:get_name()
    end
    table.sort(names)

    for _, name in ipairs(names) do
        local uevent_path = base .. name .. "/uevent"
        local f = io.open(uevent_path, "r")
        if f then
            local content = f:read("*a")
            f:close()
            if content then
                local props = parse_uevent(content)
                local is_battery = props.POWER_SUPPLY_TYPE == "Battery"
                local is_device  = props.POWER_SUPPLY_SCOPE == "Device"
                local has_metrics = (props.POWER_SUPPLY_ENERGY_NOW and props.POWER_SUPPLY_ENERGY_FULL)
                    or (props.POWER_SUPPLY_CHARGE_NOW and props.POWER_SUPPLY_CHARGE_FULL)
                    or props.POWER_SUPPLY_CAPACITY
                if is_battery and not is_device and has_metrics then
                    return uevent_path
                end
            end
        end
    end

    return nil
end

local function compute_state(props)
    local status        = props.POWER_SUPPLY_STATUS or ""
    local energy_now    = tonumber(props.POWER_SUPPLY_ENERGY_NOW)
    local energy_full   = tonumber(props.POWER_SUPPLY_ENERGY_FULL)
    local energy_design = tonumber(props.POWER_SUPPLY_ENERGY_FULL_DESIGN)
    local charge_now    = tonumber(props.POWER_SUPPLY_CHARGE_NOW)
    local charge_full   = tonumber(props.POWER_SUPPLY_CHARGE_FULL)
    local charge_design = tonumber(props.POWER_SUPPLY_CHARGE_FULL_DESIGN)
    local power_now     = tonumber(props.POWER_SUPPLY_POWER_NOW)
    local current_now   = tonumber(props.POWER_SUPPLY_CURRENT_NOW)
    local voltage_now   = tonumber(props.POWER_SUPPLY_VOLTAGE_NOW)
    local capacity      = tonumber(props.POWER_SUPPLY_CAPACITY)

    local pct = nil
    if energy_now and energy_full and energy_full > 0 then
        pct = (energy_now / energy_full) * 100
    elseif charge_now and charge_full and charge_full > 0 then
        pct = (charge_now / charge_full) * 100
    elseif capacity then
        pct = capacity
    end
    if not pct then
        return nil
    end
    pct = math.max(0, math.min(100, math.floor(pct + 0.5)))

    local watts = nil
    if power_now and power_now ~= 0 then
        watts = math.abs(power_now) / 1e6
    elseif current_now and current_now ~= 0 and voltage_now and voltage_now > 0 then
        watts = (math.abs(current_now) * voltage_now) / 1e12
    end

    local remaining_min = nil
    if status == "Discharging" or status == "Charging" then
        local rem = nil
        if energy_now and energy_full then
            local rate = (power_now and power_now ~= 0) and math.abs(power_now)
                or (current_now and current_now ~= 0 and voltage_now and voltage_now > 0
                    and (math.abs(current_now) * voltage_now / 1e6))
            if rate and rate > 0 then
                if status == "Discharging" then
                    rem = (energy_now / rate) * 60
                else
                    rem = (math.max(0, energy_full - energy_now) / rate) * 60
                end
            end
        elseif charge_now and charge_full then
            local rate = (current_now and current_now ~= 0) and math.abs(current_now)
                or (power_now and power_now ~= 0 and voltage_now and voltage_now > 0
                    and (math.abs(power_now) * 1e6 / voltage_now))
            if rate and rate > 0 then
                if status == "Discharging" then
                    rem = (charge_now / rate) * 60
                else
                    rem = (math.max(0, charge_full - charge_now) / rate) * 60
                end
            end
        end
        if rem then
            local total_min = math.floor(rem + 0.5)
            if total_min > 0 then
                remaining_min = total_min
            end
        end
    end

    local health = nil
    if energy_full and energy_design and energy_design > 0 then
        health = math.max(0, math.min(100, (energy_full / energy_design) * 100))
    elseif charge_full and charge_design and charge_design > 0 then
        health = math.max(0, math.min(100, (charge_full / charge_design) * 100))
    end

    return {
        status        = status,
        percentage    = pct,
        watts         = watts,
        remaining_min = remaining_min,
        health        = health,
    }
end

local function color_pct(pct, text)
    if pct < 15 then
        return shiny.fg(beautiful.fg_urgent, text)
    elseif pct < 30 then
        return shiny.fg(beautiful.highlight, text)
    end
    return text
end

local function color_health(health, text)
    if health < 60 then
        return shiny.fg(beautiful.fg_urgent, text)
    elseif health < 80 then
        return shiny.fg(beautiful.highlight, text)
    end
    return text
end

local function current_icon()
    if not state then
        return beautiful.battery
    end
    local charging = state.status == "Charging"
    if state.percentage >= 30 then
        return charging and beautiful.battery_plus or beautiful.battery
    elseif state.percentage < 15 then
        return charging and beautiful.battery_red_plus or beautiful.battery_red
    else
        return charging and beautiful.battery_yellow_plus or beautiful.battery_yellow
    end
end

local function format_title()
    if not state then
        return shiny.bold("Battery")
    end
    local pct_str = color_pct(state.percentage, string.format("%d%%", state.percentage))
    if state.status ~= "" then
        return shiny.bold(state.status .. ": " .. pct_str)
    end
    return shiny.bold("Battery: " .. pct_str)
end

local function format_duration(total_min)
    if total_min >= 60 then
        return string.format("%d:%02d", math.floor(total_min / 60), total_min % 60)
    end
    return string.format("%d min", total_min)
end

local function format_batteryinfo()
    if not state then
        return "Loading..."
    end

    local rows = {}
    if state.remaining_min then
        rows[#rows + 1] = { "Remaining", shiny.fg(beautiful.highlight, format_duration(state.remaining_min)) }
    end
    if state.watts and state.watts >= 0.05 then
        rows[#rows + 1] = { "Power", string.format("%.1f W", state.watts) }
    end
    if state.health then
        rows[#rows + 1] = { "Health", color_health(state.health, string.format("%.1f%%", state.health)) }
    end

    if #rows == 0 then
        return state.status ~= "" and state.status or "Unknown"
    end

    local max_label = 0
    for _, row in ipairs(rows) do
        if #row[1] > max_label then
            max_label = #row[1]
        end
    end

    local lines = {}
    for _, row in ipairs(rows) do
        local pad = string.rep(" ", max_label - #row[1])
        lines[#lines + 1] = row[1] .. ": " .. pad .. row[2]
    end
    return table.concat(lines, "\n")
end

local function refresh_popup()
    if infotext and not (infotext._private and infotext._private.is_destroyed) then
        infotext.title   = format_title()
        infotext.message = format_batteryinfo()
        infotext.icon    = current_icon()
    end
end

local function update(wdg)
    if not battery_uevent then return end
    gio.File.new_for_path(battery_uevent):load_contents_async(nil, function(f, task)
        local content = f:load_contents_finish(task)
        if not content then return end

        local next_state = compute_state(parse_uevent(content))
        if not next_state then return end

        state = next_state
        wdg:set_value(state.percentage)

        if state.percentage >= 30 then
            wdg:set_color(beautiful.fg_normal)
        elseif state.percentage < 15 then
            wdg:set_color(beautiful.fg_urgent)
        else
            wdg:set_color(beautiful.highlight)
        end

        batteryicon:set_image(current_icon())
        refresh_popup()
    end)
end

local function add_info()
    if not state then return end
    if infotext and not (infotext._private and infotext._private.is_destroyed) then
        refresh_popup()
        return
    end

    local n = naughty.notification {
        title   = format_title(),
        message = format_batteryinfo(),
        timeout = 0,
        screen  = awful.screen.focused(),
        icon    = current_icon(),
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
    battery_uevent = detect_battery()

    if not battery_uevent then
        local empty = wibox.widget {
            visible = false,
            layout  = wibox.layout.fixed.horizontal,
        }
        return {
            widget = empty,
            get_widget = function() return empty end,
        }
    end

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

    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup( shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, " ]"))

    batteryicon:set_image(beautiful.battery)

    gears.timer {
        autostart = true,
        timeout   = 5,
        callback  = function()
            update(vbar)
        end
    }

    local widget_normal = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, batteryicon, bar, closebox,
    }
    local widget_rotated = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, batteryicon, bar_unrotated, closebox,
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
