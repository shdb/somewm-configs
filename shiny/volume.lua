local gears     = require("gears")
local gstr      = require("gears.string")
local shiny     = require("shiny")
local naughty   = require("naughty")
local wibox     = require("wibox")
local awful     = require("awful")
local beautiful = require("beautiful")

local statusicon = wibox.widget.imagebox()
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

local current_vol   = nil
local is_muted      = false
local sink_name     = nil
local source_name   = nil
local source_vol    = nil
local source_muted  = false
local infotext      = nil

local subscribe_pid  = nil
local shutting_down  = false
local pending_sink   = false
local pending_dev    = false
local debounce_timer = nil
local retry_timer    = nil
local fallback_timer = nil

local volume = {}
volume.mt = {}

local function popup_visible()
    return infotext ~= nil and not (infotext._private and infotext._private.is_destroyed)
end

local function parse_wpctl_prop(output, prop)
    local escaped = prop:gsub("%.", "%%.")
    return output:match(escaped .. '%s*=%s*"([^"]*)"')
end

local function parse_node_name(output)
    local name = parse_wpctl_prop(output, "node.description")
        or parse_wpctl_prop(output, "node.nick")
        or parse_wpctl_prop(output, "node.name")
    if name and name ~= "" then
        return name
    end
    return nil
end

local function format_title()
    if not current_vol then
        return shiny.bold("Volume")
    end
    local pct = string.format("%d%%", math.floor(current_vol + 0.5))
    if is_muted then
        return shiny.bold("Volume: " .. pct .. " " .. shiny.fg(beautiful.fg_urgent, "[MUTED]"))
    end
    return shiny.bold("Volume: " .. shiny.fg(beautiful.highlight, pct))
end

local function format_volinfo()
    local rows = {}

    if sink_name then
        rows[#rows + 1] = { "Output", gstr.xml_escape(sink_name) }
    end

    if source_name then
        local src_text = gstr.xml_escape(source_name)
        if source_muted then
            src_text = src_text .. " (" .. shiny.fg(beautiful.fg_urgent, "MUTED") .. ")"
        elseif source_vol then
            src_text = src_text .. string.format(" (%d%%)", math.floor(source_vol + 0.5))
        end
        rows[#rows + 1] = { "Input", src_text }
    end

    if #rows == 0 then
        return "Loading..."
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
    if popup_visible() then
        infotext.title   = format_title()
        infotext.message = format_volinfo()
        infotext.icon    = is_muted and beautiful.muted or beautiful.volume
    end
end

local function update_devices()
    awful.spawn.easy_async(
        { "wpctl", "inspect", "@DEFAULT_AUDIO_SINK@" },
        function(stdout, _, _, exitcode)
            if exitcode ~= 0 or not stdout then return end
            sink_name = parse_node_name(stdout)
            refresh_popup()
        end
    )
    awful.spawn.easy_async(
        { "wpctl", "inspect", "@DEFAULT_AUDIO_SOURCE@" },
        function(stdout, _, _, exitcode)
            if exitcode ~= 0 or not stdout then
                source_name = nil
                refresh_popup()
                return
            end
            source_name = parse_node_name(stdout)
            refresh_popup()
        end
    )
    awful.spawn.easy_async(
        { "wpctl", "get-volume", "@DEFAULT_AUDIO_SOURCE@" },
        function(stdout, _, _, exitcode)
            if exitcode ~= 0 or not stdout then return end
            local vol = stdout:match("(%d+%.%d+)")
            if vol then
                source_vol = tonumber(vol) * 100
            end
            source_muted = stdout:match("MUTED") ~= nil
            refresh_popup()
        end
    )
end

local function add_info()
    if not current_vol then return end
    if popup_visible() then
        refresh_popup()
        update_devices()
        return
    end

    local n = naughty.notification {
        title   = format_title(),
        message = format_volinfo(),
        timeout = 0,
        screen  = awful.screen.focused(),
        icon    = is_muted and beautiful.muted or beautiful.volume,
    }
    infotext = n
    n:connect_signal("destroyed", function()
        if infotext == n then
            infotext = nil
        end
    end)

    update_devices()
end

local function remove_info()
    if infotext then
        local n = infotext
        infotext = nil
        shiny.remove_notify(n)
    end
end

function volume.update()
    awful.spawn.easy_async(
        { "wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@" },
        function(stat, _, _, exitcode)
            if exitcode ~= 0 or not stat then return end
            local lvol = stat:match("(%d+%.%d+)")
            if not lvol then return end

            lvol = tonumber(lvol) * 100
            if lvol > 100 then
                lvol = volume.set(100)
            end
            current_vol = lvol
            vbar:set_value(lvol)

            is_muted = stat:match("MUTED") ~= nil
            statusicon:set_image(is_muted and beautiful.muted or beautiful.volume)

            refresh_popup()
        end
    )

    if popup_visible() then
        update_devices()
    end
end

local function schedule_refresh(want_sink, want_devices)
    if want_sink then pending_sink = true end
    if want_devices then pending_dev = true end

    if not debounce_timer then
        debounce_timer = gears.timer {
            timeout     = 0.05,
            single_shot = true,
            callback    = function()
                local do_sink = pending_sink
                local do_dev  = pending_dev
                pending_sink  = false
                pending_dev   = false
                if do_sink then
                    volume.update()
                end
                if do_dev and not (do_sink and popup_visible()) then
                    update_devices()
                end
            end,
        }
    end
    debounce_timer:again()
end

local function start_fallback_timer()
    if fallback_timer then return end
    fallback_timer = gears.timer {
        autostart = true,
        timeout   = 3,
        callback  = function()
            volume.update()
        end,
    }
end

local function start_subscribe()
    if shutting_down or subscribe_pid then return end

    local pid = awful.spawn.with_line_callback(
        { "env", "LC_ALL=C", "pactl", "subscribe" },
        {
            stdout = function(line)
                if shutting_down or not line then return end
                local ev, kind = line:match("Event '(%w+)' on (%w+) #")
                if kind == "sink" then
                    schedule_refresh(true, ev ~= "change" or popup_visible())
                elseif kind == "source" then
                    schedule_refresh(false, true)
                elseif kind == "server" then
                    schedule_refresh(true, true)
                end
            end,
            exit = function()
                subscribe_pid = nil
                if shutting_down then return end
                if not retry_timer then
                    retry_timer = gears.timer {
                        timeout     = 5,
                        single_shot = true,
                        callback    = function()
                            if shutting_down then return end
                            start_subscribe()
                            volume.update()
                            update_devices()
                        end,
                    }
                end
                retry_timer:again()
            end,
        }
    )

    if type(pid) == "number" then
        subscribe_pid = pid
    else
        start_fallback_timer()
    end
end

function volume.up(amount)
    local delta = amount and (amount / 100) or 0.02
    awful.spawn.easy_async(
        { "wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@", string.format("%.2f+", delta) },
        function(_, _, _, exitcode)
            if exitcode == 0 then schedule_refresh(true, false) end
        end
    )
end

function volume.down(amount)
    local delta = amount and (amount / 100) or 0.02
    awful.spawn.easy_async(
        { "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", string.format("%.2f-", delta) },
        function(_, _, _, exitcode)
            if exitcode == 0 then schedule_refresh(true, false) end
        end
    )
end

function volume.set(amount)
    local clamped = math.max(0, math.min(100, tonumber(amount) or 0))
    awful.spawn.easy_async(
        { "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", string.format("%.2f", clamped / 100) },
        function(_, _, _, exitcode)
            if exitcode == 0 then schedule_refresh(true, false) end
        end
    )
    return clamped
end

function volume.toggle()
    awful.spawn.easy_async(
        { "wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle" },
        function(_, _, _, exitcode)
            if exitcode == 0 then schedule_refresh(true, false) end
        end
    )
end

function volume.new(o)
    setmetatable(o, volume.mt)
    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup( shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, " ]"))

    local buttons = gears.table.join(
        awful.button({}, 1, function() o.toggle() end),
        awful.button({}, 4, function() o.up(1) end),
        awful.button({}, 5, function() o.down(1) end)
    )

    local widget_normal = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, statusicon, bar, closebox,
    }
    local widget_rotated = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, statusicon, bar_unrotated, closebox,
    }

    for _, w in ipairs({ widget_normal, widget_rotated }) do
        w:buttons(buttons)
        w:connect_signal("mouse::enter", add_info)
        w:connect_signal("mouse::leave", remove_info)
    end

    awesome.connect_signal("exit", function()
        shutting_down = true
        if debounce_timer then debounce_timer:stop() end
        if retry_timer then retry_timer:stop() end
        if fallback_timer then fallback_timer:stop() end
        if subscribe_pid then
            pcall(awesome.kill, subscribe_pid, 15)
            subscribe_pid = nil
        end
    end)

    start_subscribe()
    o.update()
    update_devices()

    o.widget = widget_normal
    o.get_widget = function(rotated)
        return rotated and widget_rotated or widget_normal
    end
    return o
end

return setmetatable({}, { __call = function(_, ...) return volume:new(...) end })
