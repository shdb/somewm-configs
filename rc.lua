-- Standard awesome library
local gears = require("gears")
local awful = require("awful")
require("awful.autofocus")
-- Widget and layout library
local wibox = require("wibox")

-- Work around somewm 2.1.2 bug #946 (fixed upstream in commit b3bb66a):
-- hidden drawins with shapes crash in widget_nodes_clear() during lua_close()
-- after globalconf.L becomes NULL. Drop all Clay widget trees on "exit" while
-- globalconf.L is still valid.
do
    local drawables = setmetatable({}, { __mode = "k" })
    local orig_new = wibox.drawable.new
    wibox.drawable.new = function(d, ...)
        drawables[d] = true
        return orig_new(d, ...)
    end
    awesome.connect_signal("exit", function()
        for d in pairs(drawables) do
            pcall(d._clay_nodes, d, nil)
        end
    end)
end
-- Work around somewm 2.1.2 awful.menu hardcoding submenu attachment to 'right'
-- without checking screen edges, which sends submenus opened near the right
-- edge (e.g. systray DBusMenus) off screen.
do
    local attachment = require("awful._attachment")
    local orig_show = awful.menu.show
    awful.menu.show = function(self, args)
        orig_show(self, args)
        if not self.parent or not self.wibox.visible then return end

        local index = gears.table.hasitem(self.parent.child, self)
        local item = index and self.parent.items[index]
        if not item then return end

        local pg = self.parent.wibox:geometry()
        if not pg or pg.width <= 0 then return end

        local ps = self.parent.wibox.screen or awful.screen.focused()
        local sg = ps.geometry
        local bw = self.wibox.border_width or 0

        local sub_w, sub_h = 0, 0
        for _, it in ipairs(self.items) do
            if (it.width or 0) > sub_w then sub_w = it.width end
            sub_h = sub_h + (it.height or 0)
        end

        local fits_right = pg.x + pg.width + sub_w + bw <= sg.x + sg.width
        local fits_left  = pg.x - sub_w - bw >= sg.x
        local side
        if self.parent._attach_side == "left" then
            side = fits_left and "left" or "right"
        else
            side = (not fits_right and fits_left) and "left" or "right"
        end
        self._attach_side = side

        local item_y = pg.y
        for i = 1, index - 1 do
            item_y = item_y + (self.parent.items[i].height or 0)
        end
        local fits_down = item_y + sub_h + bw <= sg.y + sg.height
        local fits_up   = item_y + (item.height or 0) - sub_h - bw >= sg.y
        local anchor = (not fits_down and fits_up) and "back" or "front"

        if side ~= "right" or anchor ~= "front" then
            attachment.next_to(self.wibox, item._background, { side }, { anchor })
        end
    end
end

-- Theme handling library
local beautiful = require("beautiful")
beautiful.init(gears.filesystem.get_configuration_dir() .. "themes/shdb/theme.lua")
require("lockscreen").init()
-- Notification library
local naughty         = require("naughty")
local ruled           = require("ruled")
--local xrandr          = require("xrandr")
local shiny           = require("shiny")
local playerctl       = require("shiny.playerctl")()
local volume          = require("shiny.volume")()
local cpuwidget       = require("shiny.cpu")()
local memwidget       = require("shiny.mem")()
local batterywdget    = require("shiny.battery")()
local brightness      = require("shiny.brightness")()
local lanwidget       = require("shiny.lan")()
local textclock       = require("shiny.textclock")()
local binclock        = require("shiny.binclock")()
local sscreen         = require("shiny.screen")
local topapps         = require("shiny.topapps")
local keepaspectratio = require("shiny.keepaspectratio")
local notifications   = require("shiny.notifications")
local teardrop        = require("teardrop")
local hotkeys_popup   = require("awful.hotkeys_popup")
hotkeys_popup.widget.labels.Mod5 = "Alt Gr"
hotkeys_popup.widget.modifier_sort_order["Alt Gr"] = 5
local hotkeys = hotkeys_popup.widget.new({
    width  = 2400,
    height = 900,
})
local function show_hotkeys()
    hotkeys:show_help(nil, awful.screen.focused())
end

-- {{{ Error handling & notifications
naughty.connect_signal("request::display_error", function(message, startup)
    naughty.notification {
        urgency = "critical",
        title   = "Oops, an error happened" .. (startup and " during startup!" or "!"),
        message = message,
    }
end)

naughty.connect_signal("request::display", function(n)
    notifications { notification = n }
end)
-- }}}

-- {{{ Variable definitions
-- Themes define colours, icons, font and wallpapers.

-- This is used later as the default terminal and editor to run.
local terminal = "kitty -1"
local editor = os.getenv("EDITOR") or "nano"
local editor_cmd = terminal .. " -e " .. editor

-- Default modkey.
-- Usually, Mod4 is the key with a logo between Control and Alt.
-- If you do not like this or do not have such a key,
-- I suggest you to remap Mod4 to another key using xmodmap or other tools.
-- However, you can use another modifier like Mod1, but it may interact with others.
local modkey = "Mod4"
local alt    = "Mod1"
local ctrl   = "Control"
local shift  = "Shift"
local altgr  = "Mod5"

-- Work around somewm's io.popen wrapper using string.format('%q', cmd),
-- which double-quotes for `sh -c` and breaks commands containing `$`
-- (including awful.completion.shell with zsh).
if io.popen_raw then
    local popen_raw = io.popen_raw
    io.popen = function(cmd, mode)
        local wrapped_cmd = "timeout -s 9 3 sh -c '" .. cmd:gsub("'", "'\\''") .. "'"
        return popen_raw(wrapped_cmd, mode)
    end
end

local function get_hostname()
    local f = io.open("/proc/sys/kernel/hostname", "r")
    if not f then return nil end
    local name = f:read("*l")
    f:close()
    return name
end

local hostname = awesome.hostname or get_hostname()

-- eu keyboard layout
awful.input.xkb_layout = "eu"
if hostname ~= "vhaeraun" then
    awful.input.xkb_options = "caps:swapescape"
end

-- autostart
if hostname == "shar" then
    awful.spawn.once("nm-applet --indicator")
end

-- Table of layouts to cover with awful.layout.inc, order matters.
tag.connect_signal("request::default_layouts", function()
    awful.layout.append_default_layouts({
        -- awful.layout.suit.floating,
        awful.layout.suit.tile,
        awful.layout.suit.tile.left,
        awful.layout.suit.tile.bottom,
        awful.layout.suit.tile.top,
        awful.layout.suit.fair,
        awful.layout.suit.fair.horizontal,
        -- awful.layout.suit.spiral,
        -- awful.layout.suit.spiral.dwindle,
        awful.layout.suit.max,
        -- awful.layout.suit.max.fullscreen,
        --awful.layout.suit.magnifier,
        --awful.layout.suit.corner.nw,
        -- awful.layout.suit.corner.ne,
        -- awful.layout.suit.corner.sw,
        -- awful.layout.suit.corner.se,
    })
end)
-- }}}

-- Setup the menu/launcher with an "s" instead of AwesomeWM's "a".
-- Same blocky style as beautiful.theme_assets.gen_awesome_name (the "s" letter
-- is letter 3 in the "awesome" wordmark): a square filled with `fg`, with two
-- thin horizontal cuts in `bg` at y=1/3 (right two-thirds) and y=2/3 (left
-- two-thirds).
do
    local cairo = require("lgi").cairo
    local size = beautiful.menu_height
    local fg   = beautiful.wallpaper_logo_color or beautiful.fg_focus
    local bg   = beautiful.wibar_bg or beautiful.bg_normal

    local img = cairo.ImageSurface(cairo.Format.ARGB32, size, size)
    local cr  = cairo.Context(img)
    cr:set_line_width(size / 18)

    cr:set_source(gears.color(fg))
    cr:rectangle(0, 0, size, size)
    cr:fill()

    if bg then
        cr:set_source(gears.color(bg))
    else
        cr:set_operator(cairo.Operator.CLEAR)
    end
    cr:move_to(size/3, size/3); cr:rel_line_to(size*2/3, 0); cr:stroke()
    cr:move_to(0, size*2/3);    cr:rel_line_to(size*2/3, 0); cr:stroke()
    cr:set_operator(cairo.Operator.OVER)

    beautiful.awesome_icon = img
end

-- lock the screen after 15 minutes
awesome.set_idle_timeout("auto-lock", 900, function()
    playerctl:pause()
    awesome.lock()
end)

-- turn off monitors 1 minute after locking (user input wakes them back up)
awesome.set_idle_timeout("dpms", 960, function()
    awesome.dpms_off()
end)

-- {{{ Helper functions
local function client_menu_toggle_fn()
    local instance = nil

    return function ()
        if instance and instance.wibox.visible then
            instance:hide()
            instance = nil
        else
            instance = awful.menu.clients({theme = {width = 250}})
        end
    end
end
-- }}}

-- {{{ Menu
-- Create a main menu
local myawesomemenu = {
   {"hotkeys", function() return false, show_hotkeys end},
   {"manual", terminal .. " -e man somewm"},
   {"edit config", editor_cmd .. " " .. awesome.conffile},
   {"restart", awesome.restart},
   {"quit", function() awesome.quit() end}
}

local mymainmenu = awful.menu({
    items = {
        {"somewm", myawesomemenu, beautiful.awesome_icon},
        {"open terminal", terminal}
    }
})
-- }}}

-- Keyboard map indicator and switcher
-- mykeyboardlayout = awful.widget.keyboardlayout()

-- {{{ Wibar
-- Create a textclock widget
-- mytextclock = wibox.widget.textclock()

local systray = wibox.widget.systray()
systray:set_base_size(beautiful.menu_height)
local function update_systray_visibility()
    systray.visible = #systray:get_children() > 0
end
awesome.connect_signal("systray::update", update_systray_visibility)
update_systray_visibility()

-- Create a wibox for each screen and add it
local taglist_buttons = gears.table.join(
    awful.button({}, 1, function(t) t:view_only() end),
    awful.button({modkey}, 1, function(t)
        if client.focus then
            client.focus:move_to_tag(t)
        end
    end),
    awful.button({}, 3, awful.tag.viewtoggle),
    awful.button({modkey}, 3, function(t)
                              if client.focus then
                                  client.focus:toggle_tag(t)
                              end
                          end),
    awful.button({}, 4, function(t) awful.tag.viewnext(t.screen) end),
    awful.button({}, 5, function(t) awful.tag.viewprev(t.screen) end)
)

local tasklist_buttons = gears.table.join(
    awful.button({}, 1, function (c)
        if c == client.focus then
            c.minimized = true
        else
            -- Without this, the following
            -- :isvisible() makes no sense
            c.minimized = false
            if not c:isvisible() and c.first_tag then
                c.first_tag:view_only()
            end
            -- This will also un-minimize
            -- the client, if needed
            client.focus = c
            c:raise()
        end
    end),
    awful.button({}, 3, client_menu_toggle_fn()),
    awful.button({}, 4, function ()
        awful.client.focus.byidx(1)
    end),
    awful.button({}, 5, function ()
        awful.client.focus.byidx(-1)
    end)
)

screen.connect_signal("request::wallpaper", function(s)
    awful.wallpaper { screen = s, bg = "#000000" }
end)

if hostname == "vhaeraun" then
    local output_layout = {
        ["DP-2"] = { mode = { width = 3840, height = 2160 }, transform = "270",    transform_id = 3, position = { x = 0,    y = 0   } },
        ["DP-5"] = { mode = { width = 3840, height = 2160 }, transform = "270",    transform_id = 3, position = { x = 2160, y = 0   } },
        ["DP-1"] = { mode = { width = 3840, height = 2160 }, transform = "normal", transform_id = 0, position = { x = 4320, y = 680 } },
        ["DP-4"] = { mode = { width = 3840, height = 2160 }, transform = "normal", transform_id = 0, position = { x = 8160, y = 680 } },
    }

    output.connect_signal("added", function(o)
        local cfg = output_layout[o.name]
        if not cfg then return end
        local cur = o.current_mode
        if not cur or cur.width ~= cfg.mode.width or cur.height ~= cfg.mode.height then
            o.mode = cfg.mode
        end
        if o.transform ~= cfg.transform_id then
            o.transform = cfg.transform
        end
        o.position = cfg.position
    end)
end

-- Keep screen indices ordered left-to-right (top-to-bottom on ties)
for i = 1, screen.count() - 1 do
    local best = i
    for j = i + 1, screen.count() do
        local a, b = screen[j].geometry, screen[best].geometry
        if a.x < b.x or (a.x == b.x and a.y < b.y) then
            best = j
        end
    end
    if best ~= i then
        screen[i]:swap(screen[best])
    end
end

awful.screen.connect_for_each_screen(function(s)
    -- Each screen has its own tag table.
    awful.tag({"1", "2", "3", "4", "5", "6", "7", "8", "9"}, s, awful.layout.layouts[1])

    -- Create a promptbox for each screen
    s.mypromptbox = awful.widget.prompt()
    -- Create an imagebox widget which will contain an icon indicating which layout we're using.
    -- We need one layoutbox per screen.
    s.mylayoutbox = awful.widget.layoutbox(s)
    s.mylayoutbox:buttons(gears.table.join(
                           awful.button({}, 1, function () awful.layout.inc( 1) end),
                           awful.button({}, 3, function () awful.layout.inc(-1) end),
                           awful.button({}, 4, function () awful.layout.inc( 1) end),
                           awful.button({}, 5, function () awful.layout.inc(-1) end)))
    -- Create a taglist widget
    s.mytaglist = awful.widget.taglist(s, awful.widget.taglist.filter.all, taglist_buttons)

    -- Create a tasklist widget
    s.mytasklist = awful.widget.tasklist(s, awful.widget.tasklist.filter.currenttags, tasklist_buttons)

    -- Create the wibox
    local wdir = "north"
    if s.index == 1 and screen.count() > 1 then
        s.mywibox = awful.wibar({position = "left", screen = s, width = beautiful.menu_height})
        wdir = "east"
    elseif s.index == 4 then
        s.mywibox = awful.wibar({position = "right", screen = s, width = beautiful.menu_height})
        wdir = "west"
    else
         s.mywibox = awful.wibar({position = "top", screen = s, height = beautiful.menu_height})
    end

    local rotated = wdir ~= "north"

    -- Add widgets to the wibox
    s.mywibox:setup {
            direction     = wdir,
            layout        = wibox.container.rotate,
            {
            layout = wibox.layout.align.horizontal,
            { -- Left widgets
                layout = wibox.layout.fixed.horizontal,
                --mylauncher,
                s.mytaglist,
                sscreen(s.index, { 1, 2, 3, 4 }),
                s.mypromptbox,
            },
            s.mytasklist, -- Middle widget
            { -- Right widgets
                layout = wibox.layout.fixed.horizontal,
                --mykeyboardlayout,
                playerctl.widget,
                cpuwidget,
                memwidget.get_widget(rotated),
                batterywdget.get_widget(rotated),
                brightness.get_widget(rotated),
                lanwidget,
                volume.get_widget(rotated),
                systray,
                textclock,
                binclock,
                s.mylayoutbox,
            },
        }
    }
end)
-- }}}

-- Mouse bindings
awful.mouse.append_global_mousebindings({
    awful.button({ctrl, alt}, 4, function() volume.up() end),
    awful.button({ctrl, alt}, 5, function() volume.down() end),
    awful.button({}, 3, function () mymainmenu:toggle() end),
    awful.button({}, 4, awful.tag.viewnext),
    awful.button({}, 5, awful.tag.viewprev)
})

-- {{{ Key bindings
awful.keyboard.append_global_keybindings({
    awful.key({modkey}, "s", show_hotkeys,
              {description="show help", group="awesome"}),
    awful.key({modkey}, "h", awful.tag.viewprev,
              {description = "view previous", group = "tag"}),
    awful.key({modkey}, "l", awful.tag.viewnext,
              {description = "view next", group = "tag"}),
    awful.key({modkey}, "Escape", awful.tag.history.restore,
              {description = "go back", group = "tag"}),

    awful.key({modkey}, "j",
        function ()
            awful.client.focus.byidx( 1)
        end,
        {description = "focus next by index", group = "client"}
    ),
    awful.key({modkey}, "k",
        function ()
            awful.client.focus.byidx(-1)
        end,
        {description = "focus previous by index", group = "client"}
    ),
    awful.key({modkey}, "w", function () mymainmenu:show() end,
              {description = "show main menu", group = "awesome"}),

    -- Layout manipulation
    awful.key({modkey, shift}, "j", function () awful.client.swap.byidx(  1)    end,
              {description = "swap with next client by index", group = "client"}),
    awful.key({modkey, shift}, "k", function () awful.client.swap.byidx( -1)    end,
              {description = "swap with previous client by index", group = "client"}),
    awful.key({modkey}, "n", function () awful.screen.focus_relative( 1) end,
              {description = "focus the next screen", group = "screen"}),
    awful.key({modkey}, "p", function () awful.screen.focus_relative(-1) end,
              {description = "focus the previous screen", group = "screen"}),
--    awful.key({modkey, shift}, ",", function() xrandr.xrandr()                  end,
--              {description = "arrange multiple screens", group = "screen"}),
    awful.key({modkey}, "u", awful.client.urgent.jumpto,
              {description = "jump to urgent client", group = "client"}),
    awful.key({modkey}, "Tab",
        function ()
            awful.client.focus.history.previous()
            if client.focus then
                client.focus:raise()
            end
        end,
        {description = "go back", group = "client"}),

    -- Standard program
    awful.key({modkey}, "Return", function () awful.spawn(terminal) end,
              {description = "open a terminal", group = "launcher"}),
    awful.key({modkey}, "space", function() teardrop(terminal) end,
              {description = "toggle dropdown terminal", group = "launcher"}),
    awful.key({modkey, ctrl}, "r", awesome.restart,
              {description = "reload awesome", group = "awesome"}),
    awful.key({modkey, shift}, "q", awesome.quit,
              {description = "quit awesome", group = "awesome"}),

    awful.key({modkey}, "Right", function () awful.tag.incmwfact( 0.05)          end,
              {description = "increase master width factor", group = "layout"}),
    awful.key({modkey}, "Left", function () awful.tag.incmwfact(-0.05)          end,
              {description = "decrease master width factor", group = "layout"}),
    awful.key({modkey, shift}, "h", function () awful.tag.incnmaster( 1, nil, true) end,
              {description = "increase the number of master clients", group = "layout"}),
    awful.key({modkey, shift}, "l", function () awful.tag.incnmaster(-1, nil, true) end,
              {description = "decrease the number of master clients", group = "layout"}),
    awful.key({modkey, ctrl}, "Left", function () awful.tag.incncol( 1, nil, true)    end,
              {description = "increase the number of columns", group = "layout"}),
    awful.key({modkey, ctrl}, "Right", function () awful.tag.incncol(-1, nil, true)    end,
              {description = "decrease the number of columns", group = "layout"}),
    awful.key({modkey}, ".", function () awful.layout.inc( 1)                end,
              {description = "select next", group = "layout"}),
    awful.key({modkey}, ",", function () awful.layout.inc(-1)                end,
              {description = "select previous", group = "layout"}),

    awful.key({modkey, ctrl}, "i",
              function ()
                  local c = awful.client.restore()
                  -- Focus restored client
                  if c then
                      client.focus = c
                      c:raise()
                  end
              end,
              {description = "restore minimized", group = "client"}),

    -- Prompt
    awful.key({modkey},            "r",     function () awful.screen.focused().mypromptbox:run() end,
              {description = "run prompt", group = "launcher"}),

    awful.key({modkey}, "x",
              function ()
                  awful.prompt.run {
                      prompt       = "Run Lua code: ",
                      textbox      = awful.screen.focused().mypromptbox.widget,
                      exe_callback = function(s) return assert((loadstring or load)(s))() end,
                      history_path = gears.filesystem.get_cache_dir() .. "/history_eval"
                  }
              end,
              {description = "lua execute prompt", group = "awesome"}),
    -- Menubar
    -- awful.key({modkey}, "p", function() menubar.show() end,
    --           {description = "show the menubar", group = "launcher"})
    awful.key({}, "XF86AudioRaiseVolume", function() volume.up() end,
        {description = "volume up", group = "media"}),
    awful.key({}, "XF86AudioLowerVolume", function() volume.down() end,
        {description = "volume down", group = "media"}),
    awful.key({ctrl, alt}, "k",           function() volume.up() end,
        {description = "volume up", group = "media"}),
    awful.key({ctrl, alt}, "j",           function() volume.down() end,
        {description = "volume down", group = "media"}),
    awful.key({ctrl, altgr}, "#45",       function() volume.up() end),   -- k
    awful.key({ctrl, altgr}, "#44",       function() volume.down() end), -- j
    awful.key({}, "XF86AudioMute",        function() volume.toggle() end,
        {description = "toggle mute", group = "media"}),
    awful.key({ctrl, alt}, "m",           function() volume.toggle() end,
        {description = "toggle mute", group = "media"}),
    awful.key({ctrl, altgr}, "#58",       function() volume.toggle() end), -- m
    awful.key({}, "XF86AudioPlay",        function() playerctl:playpause() end,
        {description = "play / pause", group = "media"}),
    awful.key({}, "XF86AudioNext",        function() playerctl:next() end,
        {description = "next track", group = "media"}),
    awful.key({}, "XF86AudioPrev",        function() playerctl:previous() end,
        {description = "previous track", group = "media"}),
    awful.key({ctrl, alt}, "space",       function() playerctl:playpause() end,
        {description = "play / pause", group = "media"}),
    awful.key({ctrl, alt}, "l",           function() playerctl:next() end,
        {description = "next track", group = "media"}),
    awful.key({ctrl, alt}, "h",           function() playerctl:previous() end,
        {description = "previous track", group = "media"}),
    awful.key({ctrl, altgr}, "space",     function() playerctl:playpause() end),
    awful.key({ctrl, altgr}, "#46",       function() playerctl:next() end),     -- l
    awful.key({ctrl, altgr}, "#43",       function() playerctl:previous() end), -- h
    awful.key({modkey, ctrl, alt}, "k",   function() playerctl:seekfw() end,
        {description = "seek forward", group = "media"}),
    awful.key({modkey, ctrl, alt}, "j",   function() playerctl:seekbw() end,
        {description = "seek backward", group = "media"}),
    awful.key({modkey, ctrl, alt}, "l",   function() playerctl:pause(); awesome.lock() end,
        {description = "lock the screen", group = "screen"}),
    awful.key({modkey, ctrl, altgr}, "#45", function() playerctl:seekfw() end), -- k
    awful.key({modkey, ctrl, altgr}, "#44", function() playerctl:seekbw() end), -- j
    awful.key({modkey, ctrl, altgr}, "#46", function() playerctl:pause(); awesome.lock() end), -- l
    awful.key({modkey, ctrl, alt}, "s",   function()
            playerctl:pause()
            awesome.lock()
            awful.spawn({ "systemctl", "suspend-then-hibernate" })
        end,
        {description = "suspend the machine", group = "screen"}),
    awful.key({modkey, ctrl, alt}, "h",   function()
            playerctl:pause()
            awesome.lock()
            awful.spawn({ "systemctl", "hibernate" })
        end,
        {description = "hibernate the machine", group = "screen"}),
    awful.key({}, "XF86MonBrightnessDown", function() brightness.adjust(-5) end,
        {description = "brightness down", group = "screen"}),
    awful.key({}, "XF86MonBrightnessUp",   function() brightness.adjust( 5) end,
        {description = "brightness up", group = "screen"}),

    awful.key({modkey, shift, ctrl}, "0",
        function()
            local c = client.focus
            if not c then return end
            local scr = c.screen or mouse.screen or screen[1]

            for _, t in pairs(scr.tags) do
                local ison = false
                local clientcount = #t:clients()

                for _, m in pairs(c:tags()) do
                    if t == m then ison = true break end
                end

                if not ison and clientcount > 0 then
                    c:toggle_tag(t)  -- put it on a tag with other clients
                elseif ison and clientcount == 1 and #c:tags() > 1 then
                    c:toggle_tag(t)  -- remove it from a tag with no other clients
                end
            end
            client.focus = c
        end,
        {description = "put the client on all tags with clients", group = "tag"})
})

client.connect_signal("request::default_keybindings", function()
    awful.keyboard.append_client_keybindings({
        awful.key({modkey}, "f",
            function (c)
                c.fullscreen = not c.fullscreen
                c:raise()
            end,
            {description = "toggle fullscreen", group = "client"}),
        awful.key({modkey}, "c", function (c) c:kill() end,
                  {description = "close", group = "client"}),
        awful.key({modkey, ctrl}, "space",  function (c) c.floating = not c.floating end,
                  {description = "toggle floating", group = "client"}),
        awful.key({modkey, ctrl}, "Return",
                  function (c)
                      local master = awful.client.tiled(c.screen)[1] or awful.client.visible(c.screen)[1]
                      if master and master ~= c then c:swap(master) end
                  end,
                  {description = "move to master", group = "client"}),
        awful.key({modkey}, "o", function (c) c:move_to_screen() end,
                  {description = "move to screen", group = "client"}),
        awful.key({modkey}, "t", function (c) c.ontop = not c.ontop end,
                  {description = "toggle keep on top", group = "client"}),
    --    awful.key({modkey, alt, ctrl}, "k", function() keyboard.toggle() end,
    --              {description = "toggle keyboard layout", group = "screen"}),
        awful.key({modkey}, "i",
            function (c)
                -- The client currently has the input focus, so it cannot be
                -- minimized, since minimized clients can't have the focus.
                c.minimized = true
            end ,
            {description = "minimize", group = "client"}),
        awful.key({modkey}, "m",
            function (c)
                c.maximized = not c.maximized
                c:raise()
            end ,
            {description = "(un)maximize", group = "client"}),
        awful.key({modkey, ctrl}, "m",
            function (c)
                c.maximized_vertical = not c.maximized_vertical
                c:raise()
            end ,
            {description = "(un)maximize vertically", group = "client"}),
        awful.key({modkey, shift}, "m",
            function (c)
                c.maximized_horizontal = not c.maximized_horizontal
                c:raise()
            end ,
            {description = "(un)maximize horizontally", group = "client"}),

        awful.key({modkey, ctrl}, "t",
            function(c)
                if c.class and topapps[c.class] ~= nil then
                    topapps[c.class] = not topapps[c.class]
                    c.ontop = topapps[c.class]
                elseif c.instance and topapps[c.instance] ~= nil then
                    topapps[c.instance] = not topapps[c.instance]
                    c.ontop = topapps[c.instance]
                else
                    c.ontop = not c.ontop
                end
            end,
            {description = "toggle keep on top", group = "client"}),
        awful.key({modkey, alt, ctrl}, "i",
            function(c)
                local lines = {}
                local fields = {
                    { "Class",    c.class },
                    { "Instance", c.instance },
                    { "Name",     c.name },
                    { "Role",     c.role },
                }
                for _, field in ipairs(fields) do
                    if field[2] and field[2] ~= "" then
                        lines[#lines + 1] = shiny.bold(field[1] .. ": ") .. gears.string.xml_escape(field[2])
                    end
                end
                naughty.notification {
                    title   = "Client Info",
                    message = table.concat(lines, "\n"),
                }
            end,
            {description = "show client info", group = "client"}),

    })
end)

-- tag (numrow)
--
-- These bindings work as four Mod variants:
--   Mod+N            view only this tag
--   Mod+Ctrl+N       toggle viewing this tag (multi-tag view)
--   Mod+Shift+N      move focused client to this tag
--   Mod+Ctrl+Shift+N toggle focused client on this tag (one client, many tags)
awful.keyboard.append_global_keybindings({
    awful.key {
        modifiers   = { modkey },
        keygroup    = "numrow",
        description = "only view tag",
        group       = "tag",
        on_press    = function(index)
            local screen = awful.screen.focused()
            local tag = screen.tags[index]
            if tag then
                tag:view_only()
            end
        end,
    },
    awful.key {
        modifiers   = { modkey, "Control" },
        keygroup    = "numrow",
        description = "toggle tag",
        group       = "tag",
        on_press    = function(index)
            local screen = awful.screen.focused()
            local tag = screen.tags[index]
            if tag then
                awful.tag.viewtoggle(tag)
            end
        end,
    },
    awful.key {
        modifiers   = { modkey, "Shift" },
        keygroup    = "numrow",
        description = "move focused client to tag",
        group       = "tag",
        on_press    = function(index)
            if client.focus then
                local tag = client.focus.screen.tags[index]
                if tag then
                    client.focus:move_to_tag(tag)
                end
            end
        end,
    },
    awful.key {
        modifiers   = { modkey, "Control", "Shift" },
        keygroup    = "numrow",
        description = "toggle focused client on tag",
        group       = "tag",
        on_press    = function(index)
            if client.focus then
                local tag = client.focus.screen.tags[index]
                if tag then
                    client.focus:toggle_tag(tag)
                end
            end
        end,
    },
})

client.connect_signal("request::default_mousebindings", function()
    awful.mouse.append_client_mousebindings({
        awful.button({ }, 1, function(c)
            c:activate { context = "mouse_click" }
        end),
        awful.button({ modkey }, 1, function(c)
            c:activate { context = "mouse_click", action = "mouse_move" }
        end),
        awful.button({ modkey }, 3, function(c)
            c:activate { context = "mouse_click", action = "mouse_resize" }
        end),
        awful.button({ctrl, alt}, 4, function()
            volume.up()
        end),
        awful.button({ctrl, alt}, 5, function()
            volume.down()
        end),
    })
end)

-- {{{ Rules
-- Rules to apply to new clients.
ruled.client.connect_signal("request::rules", function()
    -- All clients will match this rule.
    ruled.client.append_rule {
        id = "global",
        rule = {},
        properties = {
            border_width = beautiful.border_width,
            border_color = beautiful.border_normal,
            focus = awful.client.focus.filter,
            raise = true,
            --keys = clientkeys,
            --buttons = clientbuttons,
            screen = awful.screen.preferred,
            placement = awful.placement.no_overlap+awful.placement.no_offscreen
        }
    }

    -- Floating clients.
    ruled.client.append_rule {
        id = "floating",
        rule_any = {
            instance = {
              "DTA",  -- Firefox addon DownThemAll.
              "copyq",  -- Includes session name in class.
            },
            class = {
              "Arandr",
              "Gpick",
              "Kruler",
              "MessageWin",  -- kalarm.
              "Sxiv",
              "Wpa_gui",
              "pinentry",
              "veromix",
              "mpv",
              "xtightvncviewer"
            },
            name = {
              "Event Tester",  -- xev.
            },
            role = {
              "AlarmWindow",  -- Thunderbird's calendar.
              "pop-up",       -- e.g. Google Chrome's (detached) Developer Tools.
            }
        },
        properties = {floating = true}
    }

    -- Add titlebars to normal clients and dialogs
    ruled.client.append_rule {
        id = "titlebars",
        rule_any = {
            type = {"normal", "dialog"}
        },
        properties = {titlebars_enabled = false}
    }

    -- Set Firefox to always map on the tag named "2" on screen 1.
    -- ruled.client.append_rule {
    --     rule = { class = "Firefox" },
    --     properties = { screen = 1, tag = "2" }
    -- }
end)
-- }}}

-- {{{ Signals
-- Signal function to execute when a new client appears.
client.connect_signal("request::manage", function (c)
    -- Set the windows at the slave,
    -- i.e. put it at the end of others instead of setting it master.
    -- if not awesome.startup then awful.client.setslave(c) end

    if awesome.startup and
      not c.size_hints.user_position
      and not c.size_hints.program_position then
        -- Prevent clients from being unreachable after screen count changes.
        awful.placement.no_offscreen(c)
    end
end)

-- Add a titlebar if titlebars_enabled is set to true in the rules.
client.connect_signal("request::titlebars", function(c)
    -- buttons for the titlebar
    local buttons = gears.table.join(
        awful.button({}, 1, function()
            client.focus = c
            c:raise()
            awful.mouse.client.move(c)
        end),
        awful.button({}, 3, function()
            client.focus = c
            c:raise()
            awful.mouse.client.resize(c)
        end)
    )

    awful.titlebar(c) : setup {
        { -- Left
            awful.titlebar.widget.iconwidget(c),
            buttons = buttons,
            layout  = wibox.layout.fixed.horizontal
        },
        { -- Middle
            { -- Title
                halign = "center",
                widget = awful.titlebar.widget.titlewidget(c)
            },
            buttons = buttons,
            layout  = wibox.layout.flex.horizontal
        },
        { -- Right
            awful.titlebar.widget.floatingbutton(c),
            awful.titlebar.widget.maximizedbutton(c),
            awful.titlebar.widget.stickybutton(c),
            awful.titlebar.widget.ontopbutton(c),
            awful.titlebar.widget.closebutton(c),
            layout = wibox.layout.fixed.horizontal()
        },
        layout = wibox.layout.align.horizontal
    }
end)

-- Enable sloppy focus, so that focus follows mouse.
client.connect_signal("mouse::enter", function(c)
    if awful.layout.get(c.screen) ~= awful.layout.suit.magnifier then
        c:activate { context = "mouse_enter", raise = false }
    end
end)

-- No border for maximized clients
--function border_adjust(c, notfocus)
--    if c.maximized or #awful.screen.focused().tiled_clients == 1 and not c.floating == true then
--        c.border_width = 0
--    --elseif #awful.screen.focused().clients > 1 then
--    else
--        c.border_width = beautiful.border_width
--        if not notfocus then
--            c.border_color = beautiful.border_focus
--        end
--    end
--end
--
--
--client.connect_signal("property::maximized", border_adjust)

screen.connect_signal("arrange", function (s)
    if not s.selected_tag then return end
    local max = s.selected_tag.layout.name == "max"
    local only_one = #s.tiled_clients == 1 -- use tiled_clients so that other floating windows don't affect the count
    -- but iterate over clients instead of tiled_clients as tiled_clients doesn't include maximized windows
    for _, c in pairs(s.clients) do
        local bw = ((max or only_one) and not c.floating or c.maximized or c.fullscreen) and 0 or beautiful.border_width
        if c.border_width ~= bw then
            c.border_width = bw
        end
    end
end)

client.connect_signal("unfocus", function(c)
    c.border_color = beautiful.border_normal
--    border_adjust(c, true)
end)

-- Work around somewm 2.1.2 always rendering maximized (implicitly floating)
-- windows above tiled windows: unmaximize visible maximized windows on the
-- same screen when focusing a tiled window. Deferred via delayed_call so
-- manage handlers (e.g. teardrop) finish setting floating/ontop first.
client.connect_signal("focus", function(c)
    c.border_color = beautiful.border_focus
    gears.timer.delayed_call(function()
        if not c.valid or client.focus ~= c or not c.screen then return end
        if c.floating or c.maximized or c.maximized_vertical or c.maximized_horizontal
            or c.fullscreen or c.ontop or c.above or c.skip_taskbar then
            return
        end
        if awful.layout.get(c.screen) == awful.layout.suit.floating then return end
        for _, other in ipairs(c.screen.clients) do
            if other ~= c and other.maximized then
                other.maximized = false
            end
        end
    end)
end)
-- }}}
