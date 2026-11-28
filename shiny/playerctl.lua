local lgi       = require("lgi")
local Gio       = lgi.Gio
local GLib      = lgi.GLib
local gears     = require("gears")
local shiny     = require("shiny")
local wibox     = require("wibox")
local awful     = require("awful")
local beautiful = require("beautiful")

local DBUS_NAME        = "org.freedesktop.DBus"
local DBUS_PATH        = "/org/freedesktop/DBus"
local DBUS_PROPS_IFACE = "org.freedesktop.DBus.Properties"
local MPRIS_PREFIX     = "org.mpris.MediaPlayer2."
local MPRIS_PATH       = "/org/mpris/MediaPlayer2"
local MPRIS_PLAYER     = "org.mpris.MediaPlayer2.Player"
local CALL_TIMEOUT_MS  = 2000

local playerctl = {}
playerctl.__index = playerctl

local function unpack_dict(dict_v)
    local out = {}
    if not dict_v then return out end
    for i = 0, dict_v:n_children() - 1 do
        local entry = dict_v:get_child_value(i)
        local key = entry:get_child_value(0):get_string()
        local val = entry:get_child_value(1):get_variant()
        out[key] = val
    end
    return out
end

local function extract_metadata(meta_v)
    local meta = unpack_dict(meta_v)
    local artist = ""
    local artist_v = meta["xesam:artist"]
    if artist_v then
        local t = artist_v:get_type_string()
        if t == "as" and artist_v:n_children() > 0 then
            artist = artist_v:get_child_value(0):get_string() or ""
        elseif t == "s" then
            artist = artist_v:get_string() or ""
        end
    end

    local title = ""
    local title_v = meta["xesam:title"]
    if title_v and title_v:get_type_string() == "s" then
        title = title_v:get_string() or ""
    end

    local length = 0
    local length_v = meta["mpris:length"]
    if length_v then
        length = (tonumber(length_v.value) or 0) / 1e6
    end

    local trackid = nil
    local trackid_v = meta["mpris:trackid"]
    if trackid_v then
        trackid = tostring(trackid_v.value or "")
    end

    return artist, title, length, trackid
end

function playerctl:formattime(time)
    time = tonumber(time)
    if not time or time <= 0 then return "" end

    local total   = math.floor(time + 0.5)
    local hours   = math.floor(total / 3600)
    local minutes = string.format("%02d", math.floor((total % 3600) / 60))
    local seconds = string.format("%02d", total % 60)

    if hours > 0 then
        return hours .. ":" .. minutes .. ":" .. seconds
    else
        return minutes .. ":" .. seconds
    end
end

function playerctl:get_property(name, prop, callback)
    if not self.dbus_connection or not name then return end
    self.dbus_connection:call(
        name,
        MPRIS_PATH,
        DBUS_PROPS_IFACE,
        "Get",
        GLib.Variant("(ss)", { MPRIS_PLAYER, prop }),
        GLib.VariantType("(v)"),
        Gio.DBusCallFlags.NO_AUTO_START,
        CALL_TIMEOUT_MS,
        nil,
        function(conn, result)
            local ret, err = conn:call_finish(result)
            if err or not ret or ret:n_children() < 1 then return end
            callback(ret:get_child_value(0):get_variant())
        end
    )
end

function playerctl:call_player(name, method, params, on_done)
    if not self.dbus_connection or not name then return end
    self.dbus_connection:call(
        name,
        MPRIS_PATH,
        MPRIS_PLAYER,
        method,
        params,
        nil,
        Gio.DBusCallFlags.NO_AUTO_START,
        CALL_TIMEOUT_MS,
        nil,
        function(conn, result)
            local ok = pcall(conn.call_finish, conn, result)
            if ok and on_done then
                on_done()
            end
        end
    )
end

function playerctl:have_playing()
    for i = #self.order, 1, -1 do
        local name = self.order[i]
        local state = self.players[name]
        if state and state.status == "Playing" then
            return name
        end
    end
    return nil
end

function playerctl:get_target_player(player)
    if player and self.players[player] then
        return player
    end

    local target = self.active
    if not target or not self.players[target] then
        target = self.order[#self.order]
    end
    if not target then return nil end

    -- When the active player is paused or stopped, prefer one that is playing
    local state = self.players[target]
    if state and state.status ~= "Playing" then
        local playing = self:have_playing()
        if playing then
            return playing
        end
    end

    return target
end

function playerctl:refresh_position(name)
    local state = self.players[name]
    if not state then return end
    self:get_property(name, "Position", function(val)
        if self.players[name] ~= state then return end
        state.position = (tonumber(val.value) or 0) / 1e6
        self:render()
    end)
end

function playerctl:apply_props(name, state, props)
    if self.players[name] ~= state then return end

    local need_position = false

    if props.PlaybackStatus then
        local status = props.PlaybackStatus:get_string() or ""
        state.status = status
        if status == "Playing" then
            self.active = name
        end
    end

    if props.Metadata then
        local artist, title, length, trackid = extract_metadata(props.Metadata)
        if trackid ~= state.trackid or title ~= state.title then
            need_position = true
        end
        state.artist  = artist
        state.title   = title
        state.length  = length
        state.trackid = trackid
    end

    if props.Position then
        state.position = (tonumber(props.Position.value) or 0) / 1e6
        need_position = false
    end

    self:render()

    if need_position then
        self:refresh_position(name)
    end
end

function playerctl:add_player(name)
    if not self.dbus_connection or self.players[name] then return end

    local state = {
        name     = name,
        status   = "",
        artist   = "",
        title    = "",
        length   = 0,
        position = 0,
        trackid  = nil,
        subs     = {},
    }
    self.players[name] = state
    table.insert(self.order, name)
    if not self.active or (self.players[self.active] and self.players[self.active].status ~= "Playing") then
        self.active = name
    end

    local sub_props = self.dbus_connection:signal_subscribe(
        name,
        DBUS_PROPS_IFACE,
        "PropertiesChanged",
        MPRIS_PATH,
        MPRIS_PLAYER,
        Gio.DBusSignalFlags.NONE,
        function(_, _, _, _, _, params)
            if self.players[name] ~= state then return end
            if not params or params:n_children() < 2 then return end
            local changed = unpack_dict(params:get_child_value(1))
            self:apply_props(name, state, changed)
        end
    )
    if sub_props then table.insert(state.subs, sub_props) end

    local sub_seeked = self.dbus_connection:signal_subscribe(
        name,
        MPRIS_PLAYER,
        "Seeked",
        MPRIS_PATH,
        nil,
        Gio.DBusSignalFlags.NONE,
        function(_, _, _, _, _, params)
            if self.players[name] ~= state then return end
            if not params or params:n_children() < 1 then return end
            state.position = (tonumber(params:get_child_value(0).value) or 0) / 1e6
            self:render()
        end
    )
    if sub_seeked then table.insert(state.subs, sub_seeked) end

    self.dbus_connection:call(
        name,
        MPRIS_PATH,
        DBUS_PROPS_IFACE,
        "GetAll",
        GLib.Variant("(s)", { MPRIS_PLAYER }),
        GLib.VariantType("(a{sv})"),
        Gio.DBusCallFlags.NO_AUTO_START,
        CALL_TIMEOUT_MS,
        nil,
        function(conn, result)
            local ret, err = conn:call_finish(result)
            if err or not ret or ret:n_children() < 1 then return end
            if self.players[name] ~= state then return end
            local props = unpack_dict(ret:get_child_value(0))
            self:apply_props(name, state, props)
            if not props.Position then
                self:refresh_position(name)
            end
        end
    )
end

function playerctl:remove_player(name)
    local state = self.players[name]
    if not state then return end

    if self.dbus_connection then
        for _, sub_id in ipairs(state.subs) do
            self.dbus_connection:signal_unsubscribe(sub_id)
        end
    end

    self.players[name] = nil
    for i, n in ipairs(self.order) do
        if n == name then
            table.remove(self.order, i)
            break
        end
    end

    if self.active == name then
        self.active = self:have_playing() or self.order[#self.order]
    end

    self:render()
end

function playerctl:render()
    local target = self:get_target_player()
    local state = target and self.players[target]

    if not state then
        self.statusicon:set_image(beautiful.player_stop)
        self.textbox:set_markup("")
        return
    end

    if state.status == "Paused" then
        self.statusicon:set_image(beautiful.player_pause)
    elseif state.status == "Playing" then
        self.statusicon:set_image(beautiful.player_play)
    else
        self.statusicon:set_image(beautiful.player_stop)
    end

    local artist   = gears.string.xml_escape(state.artist)
    local title    = gears.string.xml_escape(state.title)
    local length   = state.length
    local position = state.position

    local separatorartist   = (artist == "" or title == "") and "" or shiny.fg(beautiful.highlight, " / ")
    local separatorposition = (position <= 0) and "" or shiny.fg(beautiful.highlight, " | ")
    local separatortime     = (length <= 0) and "" or shiny.fg(beautiful.highlight, " / ")
    local space             = (length <= 0 and position <= 0 and artist == "" and title == "") and "" or " "

    self.textbox:set_markup(
        space .. artist .. separatorartist .. title .. separatorposition
        .. self:formattime(position) .. separatortime .. self:formattime(length)
    )
end

function playerctl:init_dbus(bus)
    self.dbus_connection = bus

    self.name_sub_id = bus:signal_subscribe(
        DBUS_NAME,
        DBUS_NAME,
        "NameOwnerChanged",
        DBUS_PATH,
        nil,
        Gio.DBusSignalFlags.NONE,
        function(_, _, _, _, _, params)
            if not params or params:n_children() < 3 then return end
            local name      = params:get_child_value(0):get_string()
            local new_owner = params:get_child_value(2):get_string()
            if not name or name:sub(1, #MPRIS_PREFIX) ~= MPRIS_PREFIX then return end
            if new_owner ~= "" then
                self:add_player(name)
            else
                self:remove_player(name)
            end
        end
    )

    bus:call(
        DBUS_NAME,
        DBUS_PATH,
        DBUS_NAME,
        "ListNames",
        nil,
        GLib.VariantType("(as)"),
        Gio.DBusCallFlags.NO_AUTO_START,
        CALL_TIMEOUT_MS,
        nil,
        function(conn, result)
            local ret, err = conn:call_finish(result)
            if err or not ret or ret:n_children() < 1 then return end
            local names = ret:get_child_value(0)
            for i = 0, names:n_children() - 1 do
                local name = names:get_child_value(i):get_string()
                if name and name:sub(1, #MPRIS_PREFIX) == MPRIS_PREFIX then
                    self:add_player(name)
                end
            end
        end
    )
end

function playerctl:playpause(player)
    self:call_player(self:get_target_player(player), "PlayPause")
end

function playerctl:play(player)
    self:call_player(self:get_target_player(player), "Play")
end

function playerctl:pause(player)
    self:call_player(self:get_target_player(player), "Pause")
end

function playerctl:next(player)
    self:call_player(self:get_target_player(player), "Next")
end

function playerctl:previous(player)
    self:call_player(self:get_target_player(player), "Previous")
end

function playerctl:stop(player)
    self:call_player(self:get_target_player(player), "Stop")
end

function playerctl:seekfw(amount, player)
    local target = self:get_target_player(player)
    local offset = math.floor((amount or 5) * 1e6)
    self:call_player(target, "Seek", GLib.Variant("(x)", { offset }), function()
        self:refresh_position(target)
    end)
end

function playerctl:seekbw(amount, player)
    local target = self:get_target_player(player)
    local offset = -math.floor((amount or 5) * 1e6)
    self:call_player(target, "Seek", GLib.Variant("(x)", { offset }), function()
        self:refresh_position(target)
    end)
end

function playerctl:new()
    local instance = setmetatable({
        statusicon      = wibox.widget.imagebox(beautiful.player_stop),
        textbox         = wibox.widget.textbox(),
        dbus_connection = nil,
        name_sub_id     = nil,
        active          = nil,
        players         = {},
        order           = {},
    }, playerctl)

    Gio.bus_get(Gio.BusType.SESSION, nil, function(_, result)
        local bus, err = Gio.bus_get_finish(result)
        if not bus then
            print("playerctl: failed to connect to session bus: " .. tostring(err))
            return
        end
        instance:init_dbus(bus)
    end)

    instance.timer = gears.timer {
        autostart = true,
        timeout   = 1,
        callback  = function()
            local target = instance:get_target_player()
            local state = target and instance.players[target]
            if state and state.status == "Playing" then
                instance:refresh_position(target)
            end
        end
    }

    awesome.connect_signal("exit", function()
        if instance.timer then
            instance.timer:stop()
        end
        if instance.dbus_connection then
            if instance.name_sub_id then
                instance.dbus_connection:signal_unsubscribe(instance.name_sub_id)
                instance.name_sub_id = nil
            end
            for _, state in pairs(instance.players) do
                for _, sub_id in ipairs(state.subs) do
                    instance.dbus_connection:signal_unsubscribe(sub_id)
                end
            end
        end
        instance.players = {}
        instance.order = {}
        instance.active = nil
    end)

    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup( shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, " ]"))

    instance.widget = wibox.widget {
        layout = wibox.layout.fixed.horizontal,
        openbox,
        instance.statusicon,
        instance.textbox,
        closebox,
    }
    instance.widget:buttons(
        gears.table.join(
            awful.button({}, 1, function() instance:playpause() end),
            awful.button({}, 2, function() instance:previous() end),
            awful.button({}, 3, function() instance:next() end),
            awful.button({}, 4, function() instance:seekbw(1) end),
            awful.button({}, 5, function() instance:seekfw(1) end)
        )
    )

    return instance
end

return setmetatable({}, { __call = function(_, ...) return playerctl:new(...) end })
