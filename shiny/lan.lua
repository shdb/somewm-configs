local gears     = require("gears")
local lgi       = require("lgi")
local gio       = lgi.Gio
local glib      = lgi.GLib
local beautiful = require("beautiful")
local shiny     = require("shiny")
local wibox     = require("wibox")

local interface = nil
local nets      = {}

local function create_graph()
    return wibox.widget {
        color            = beautiful.fg_normal,
        background_color = beautiful.graph_bg,
        border_color     = beautiful.bg_normal,
        forced_width     = 50,
        step_width       = 2,
        step_spacing     = 1,
        scale            = true,
        widget           = wibox.widget.graph,
    }
end

local function process_net_data(data, iface)
    if not iface or iface == "" then
        return 0, 0
    end

    local now = glib.get_monotonic_time() / 1e6

    for line in data:gmatch("[^\n]+") do
        local name, rest = line:match("^%s*([^:%s]+):%s*(.*)$")
        if name == iface then
            local fields = {}
            for val in rest:gmatch("%S+") do
                fields[#fields + 1] = val
            end

            local rx = tonumber(fields[1])
            local tx = tonumber(fields[9])
            if not rx or not tx then
                return 0, 0
            end

            local down_kb, up_kb = 0, 0
            local prev = nets[name]
            if prev then
                local interval = now - prev.time
                if interval > 0 then
                    local down = math.max(0, rx - prev.rx) / interval
                    local up   = math.max(0, tx - prev.tx) / interval
                    down_kb = shiny.round_num(down / 1024, 1, 1)
                    up_kb   = shiny.round_num(up / 1024, 1, 1)
                end
            end

            nets[name] = { rx = rx, tx = tx, time = now }
            return down_kb, up_kb
        end
    end

    return 0, 0
end

local padding = 0
local paddu   = 0
local function padd(text)
    text = tostring(text)
    if #text >= padding then
        padding = #text
        paddu = 0
    else
        paddu = paddu + 1
        if paddu == 30 then
            paddu = 0
            padding = math.max(0, padding - 1)
        end
    end
    if #text < padding then
        text = string.rep(" ", padding - #text) .. text
    end
    return text
end

local function unit(number)
    if number < 1000 then
        return math.floor(number + 0.5) .. "K"
    elseif number < 1000000 then
        return math.floor(number / 1e2 + 0.5) / 10 .. "M"
    elseif number < 1000000000 then
        return math.floor(number / 1e5 + 0.5) / 10 .. "G"
    else
        return math.floor(number + 0.5) .. "K"
    end
end

local function get_interface()
    gio.File.new_for_path("/proc/net/route"):load_contents_async(nil, function(file, task)
        local content = file:load_contents_finish(task)
        if not content then return end

        local best_iface = nil
        local best_metric = math.huge

        for line in content:gmatch("[^\n]+") do
            local iface, dest, _, _, _, _, metric, mask =
                line:match("^(%S+)%s+(%x+)%s+(%x+)%s+(%x+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%x+)")
            if iface and dest == "00000000" and mask == "00000000" and not iface:match("^tun") then
                local m = tonumber(metric) or math.huge
                if m < best_metric then
                    best_metric = m
                    best_iface = iface
                end
            end
        end

        interface = best_iface
    end)
end

local function update(gd, gu, infobox)
    gio.File.new_for_path("/proc/net/dev"):load_contents_async(nil, function(file, task)
        local content = file:load_contents_finish(task)
        if not content then return end

        local down_kb, up_kb = process_net_data(content, interface)
        gd:add_value(down_kb)
        gu:add_value(up_kb)

        local text = padd(unit(down_kb))
            .. shiny.fg(beautiful.highlight, " / ")
            .. padd(unit(up_kb))
        infobox:set_markup(text)
    end)
end

local function new()
    local icon     = wibox.widget.imagebox()
    local infobox  = wibox.widget.textbox()
    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    icon:set_image(beautiful.network)
    openbox:set_markup( shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, " ]"))

    local graph_down = create_graph()
    local graph_up   = create_graph()

    get_interface()

    gears.timer {
        autostart = true,
        timeout   = 1,
        callback  = function()
            get_interface()
            update(graph_down, graph_up, infobox)
        end
    }

    return wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox, icon, infobox, graph_down, graph_up, closebox,
    }
end

return setmetatable({}, { __call = function(_, ...) return new(...) end })
