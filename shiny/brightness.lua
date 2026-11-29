local shiny     = require("shiny")
local gears     = require("gears")
local gstr      = require("gears.string")
local awful     = require("awful")
local gio       = require("lgi").Gio
local wibox     = require("wibox")
local naughty   = require("naughty")
local beautiful = require("beautiful")

local backend            = nil -- "sysfs" or "ddcutil"
local sysfs_name         = nil
local sysfs_path         = nil
local sysfs_max          = 0
local ddc_displays       = {}
local ddc_target_pct     = nil
local ddc_debounce_timer = nil

local percentage     = nil
local infotext       = nil
local osd            = nil
local osd_timer      = nil
local vbar           = wibox.widget.progressbar()
local brightnessicon = wibox.widget.imagebox()

local brightness = {}
brightness.mt = {}

local function is_alive(n)
    return n ~= nil and not (n._private and n._private.is_destroyed)
end

local function parse_monitor_model(raw)
    if not raw or raw == "" then return nil end
    local mfg, model = raw:match("^([^:]*):([^:]*)")
    if model and model ~= "" then
        return model:gsub("^%s+", ""):gsub("%s+$", "")
    end
    if mfg and mfg ~= "" then
        return mfg:gsub("^%s+", ""):gsub("%s+$", "")
    end
    return raw:gsub("^%s+", ""):gsub("%s+$", "")
end

local function parse_ddc_detect(output)
    local displays = {}
    local current = nil

    for line in (output .. "\n"):gmatch("([^\n]*)\n") do
        local disp_num = line:match("^Display%s+(%d+)")
        if disp_num then
            current = {
                id        = tonumber(disp_num),
                bus       = nil,
                connector = nil,
                model     = nil,
                pct       = nil,
                max       = 100,
                busy      = false,
                dirty     = false,
            }
            displays[#displays + 1] = current
        elseif line:match("^%S") then
            current = nil
        elseif current then
            local bus = line:match("I2C bus:%s*/dev/i2c%-(%d+)")
            if bus then
                current.bus = bus
            end
            local conn = line:match("DRM connector:%s*(%S+)")
            if conn then
                current.connector = conn:gsub("^card%d+%-", "")
            end
            local mon = line:match("Monitor:%s*(.+)$")
            if mon then
                current.model = parse_monitor_model(mon:gsub("%s+$", ""))
            end
        end
    end

    local valid = {}
    for _, d in ipairs(displays) do
        if d.bus then
            valid[#valid + 1] = d
        end
    end
    return valid
end

local function format_title()
    if not percentage then
        return shiny.bold("Brightness")
    end
    local pct = string.format("%d%%", math.floor(percentage + 0.5))
    return shiny.bold("Brightness: " .. shiny.fg(beautiful.highlight, pct))
end

local function format_info()
    if backend == "sysfs" then
        if sysfs_name then
            return "Device: " .. gstr.xml_escape(sysfs_name)
        end
        return "Backlight"
    end

    if backend == "ddcutil" and #ddc_displays > 0 then
        local rows = {}
        for _, d in ipairs(ddc_displays) do
            local label = d.connector or ("Bus " .. d.bus)
            local name = d.model or ("Display " .. tostring(d.id))
            local val = gstr.xml_escape(name)
            if d.pct then
                val = val .. string.format(" (%d%%)", math.floor(d.pct + 0.5))
            end
            rows[#rows + 1] = { label, val }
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
            lines[#lines + 1] = gstr.xml_escape(row[1]) .. ": " .. pad .. row[2]
        end
        return table.concat(lines, "\n")
    end

    return "Loading..."
end

local function refresh_popup()
    if is_alive(infotext) then
        infotext.title   = format_title()
        infotext.message = format_info()
    end
end

local function remove_osd()
    if osd_timer then
        osd_timer:stop()
    end
    if osd then
        local n = osd
        osd = nil
        shiny.remove_notify(n)
    end
end

local function show_osd()
    if is_alive(infotext) then
        refresh_popup()
        return
    end

    if is_alive(osd) then
        osd.title   = format_title()
        osd.message = format_info()
    else
        local n = naughty.notification {
            title   = format_title(),
            message = format_info(),
            timeout = 0,
            screen  = awful.screen.focused(),
            icon    = beautiful.brightness,
        }
        osd = n
        n:connect_signal("destroyed", function()
            if osd == n then
                osd = nil
            end
        end)
    end

    if not osd_timer then
        osd_timer = gears.timer {
            timeout     = 2,
            single_shot = true,
            callback    = remove_osd,
        }
    end
    osd_timer:again()
end

local function ddc_sync_percentage()
    local sum, count = 0, 0
    for _, d in ipairs(ddc_displays) do
        if d.pct then
            sum = sum + d.pct
            count = count + 1
        end
    end
    if count > 0 then
        percentage = math.max(0, math.min(100, math.floor(sum / count + 0.5)))
        vbar:set_value(percentage)
        refresh_popup()
    end
end

local function ddc_write_display(disp)
    if disp.busy then
        disp.dirty = true
        return
    end
    if ddc_target_pct == nil then return end

    disp.busy = true
    disp.dirty = false

    local target = ddc_target_pct
    local raw = math.floor(disp.max * target / 100 + 0.5)
    disp.pct = target

    awful.spawn.easy_async(
        { "ddcutil", "--bus", disp.bus, "--noverify", "setvcp", "10", tostring(raw) },
        function()
            disp.busy = false
            if disp.dirty then
                ddc_write_display(disp)
            end
        end
    )
end

local function ddc_flush_writes()
    if ddc_target_pct == nil then return end
    for _, d in ipairs(ddc_displays) do
        ddc_write_display(d)
    end
end

local function ddc_read_display(disp)
    if disp.busy then return end
    if ddc_debounce_timer and ddc_debounce_timer.started then return end

    disp.busy = true
    awful.spawn.easy_async(
        { "ddcutil", "--bus", disp.bus, "--terse", "getvcp", "10" },
        function(stdout, _, _, exitcode)
            disp.busy = false
            if disp.dirty then
                ddc_write_display(disp)
                return
            end
            if exitcode ~= 0 or not stdout then return end

            local cur, max = stdout:match("VCP%s+10%s+C%s+(%d+)%s+(%d+)")
            if not cur then
                cur, max = stdout:match("current value%s*=%s*(%d+),%s*max value%s*=%s*(%d+)")
            end
            cur = tonumber(cur)
            max = tonumber(max)
            if cur and max and max > 0 then
                disp.max = max
                disp.pct = math.max(0, math.min(100, math.floor(cur / max * 100 + 0.5)))
                ddc_sync_percentage()
            end
        end
    )
end

local function detect_sysfs()
    local base = "/sys/class/backlight/"
    local iter = gio.File.new_for_path(base):enumerate_children("standard::name", 0)
    if not iter then return nil end

    local names = {}
    for info in function() return iter:next_file() end do
        names[#names + 1] = info:get_name()
    end
    table.sort(names)

    if #names > 0 then
        sysfs_name = names[1]
        sysfs_path = base .. sysfs_name .. "/"
        return sysfs_name
    end
    return nil
end

function brightness.update()
    if backend == "sysfs" then
        if not sysfs_path or sysfs_max <= 0 then return end
        gio.File.new_for_path(sysfs_path .. "brightness"):load_contents_async(nil, function(file, task)
            local content = file:load_contents_finish(task)
            if not content then return end
            local cur = tonumber(content:gsub("%s+$", ""))
            if cur and sysfs_max > 0 then
                percentage = math.max(0, math.min(100, math.floor(cur / sysfs_max * 100 + 0.5)))
                vbar:set_value(percentage)
                refresh_popup()
            end
        end)
    elseif backend == "ddcutil" then
        for _, d in ipairs(ddc_displays) do
            ddc_read_display(d)
        end
    end
end

local function load_sysfs_max()
    if not sysfs_path then return end
    gio.File.new_for_path(sysfs_path .. "max_brightness"):load_contents_async(nil, function(file, task)
        local content = file:load_contents_finish(task)
        if not content then return end
        local max = tonumber(content:gsub("%s+$", ""))
        if max and max > 0 then
            sysfs_max = max
            brightness.update()
        end
    end)
end

function brightness.adjust(amount)
    if not backend or not percentage then return end
    if backend == "sysfs" and sysfs_max <= 0 then return end

    local amountabs = math.abs(amount)
    if amountabs == 0 then return end

    local min_pct = backend == "sysfs" and math.max(1, amountabs) or 0
    local newperc = percentage + amount
    if newperc > 100 then newperc = 100 end
    if newperc < min_pct then newperc = min_pct end
    newperc = math.floor((newperc + amountabs / 2) / amountabs) * amountabs
    newperc = math.max(min_pct, math.min(100, newperc))

    percentage = newperc
    vbar:set_value(newperc)

    if backend == "sysfs" then
        local raw = math.floor(sysfs_max / 100 * newperc + 0.5)
        gio.File.new_for_path(sysfs_path .. "brightness"):replace_contents_async(
            tostring(raw), nil, nil, {}, nil, nil, 0
        )
    elseif backend == "ddcutil" then
        ddc_target_pct = newperc
        for _, d in ipairs(ddc_displays) do
            d.pct = newperc
        end
        if not ddc_debounce_timer then
            ddc_debounce_timer = gears.timer {
                timeout     = 0.25,
                single_shot = true,
                callback    = ddc_flush_writes,
            }
        end
        ddc_debounce_timer:again()
    end

    show_osd()
end

local function add_info()
    if not percentage then return end
    remove_osd()

    if is_alive(infotext) then
        refresh_popup()
        return
    end

    local n = naughty.notification {
        title   = format_title(),
        message = format_info(),
        timeout = 0,
        screen  = awful.screen.focused(),
        icon    = beautiful.brightness,
    }
    infotext = n
    n:connect_signal("destroyed", function()
        if infotext == n then
            infotext = nil
        end
    end)

    if backend == "ddcutil" then
        brightness.update()
    end
end

local function remove_info()
    if infotext then
        local n = infotext
        infotext = nil
        shiny.remove_notify(n)
    end
end

function brightness.new(o)
    setmetatable(o, brightness.mt)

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

    brightnessicon:set_image(beautiful.brightness)

    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup( shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, " ]"))

    local buttons = gears.table.join(
        awful.button({}, 1, function() o.adjust(-5) end),
        awful.button({}, 3, function() o.adjust( 5) end),
        awful.button({}, 4, function() o.adjust( 1) end),
        awful.button({}, 5, function() o.adjust(-1) end)
    )

    local widget_normal = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, brightnessicon, bar, closebox,
    }
    local widget_rotated = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, brightnessicon, bar_unrotated, closebox,
    }

    for _, w in ipairs({ widget_normal, widget_rotated }) do
        w:buttons(buttons)
        w:connect_signal("mouse::enter", add_info)
        w:connect_signal("mouse::leave", remove_info)
    end

    if detect_sysfs() then
        backend = "sysfs"
        load_sysfs_max()
        gears.timer {
            autostart = true,
            timeout   = 5,
            callback  = function()
                o.update()
            end,
        }
    else
        widget_normal.visible  = false
        widget_rotated.visible = false

        awful.spawn.easy_async(
            { "ddcutil", "detect", "--brief" },
            function(stdout, _, _, exitcode)
                if exitcode ~= 0 or not stdout then return end
                local found = parse_ddc_detect(stdout)
                if #found == 0 then return end

                backend = "ddcutil"
                ddc_displays = found
                widget_normal.visible  = true
                widget_rotated.visible = true

                o.update()
                gears.timer {
                    autostart = true,
                    timeout   = 60,
                    callback  = function()
                        o.update()
                    end,
                }
            end
        )
    end

    o.widget = widget_normal
    o.get_widget = function(rotated)
        return rotated and widget_rotated or widget_normal
    end
    return o
end

return setmetatable({}, { __call = function(_, ...) return brightness:new(...) end })
