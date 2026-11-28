----------------------------------------------------------------
-- Drop-down applications manager for the awesome window manager
----------------------------------------------------------------
-- Blame: Adrian C. <anrxc@sysphere.org>
-- Licensed under the WTFPL version 2
--   * http://sam.zoy.org/wtfpl/COPYING
-- modified by shdb
----------------------------------------------------------------
-- Usage:
--   local teardrop = require("teardrop")
--   teardrop(prog, displacement, vert, horiz, width, height, sticky, screen)
--
-- Parameters:
--   prog         - Program to run; e.g. "kitty -1"
--   displacement - Offset in pixels (0 by default)
--   vert         - Vertical; "bottom", "center" or "top" (default)
--   horiz        - Horizontal; "left", "right" or "center" (default)
--   width        - Width in absolute pixels, or width fraction when <= 1 (1 by default)
--   height       - Height in absolute pixels, or height fraction when <= 1 (0.21 by default)
--   sticky       - Visible on all tags, true by default
--   screen       - Screen (optional), focused/mouse screen by default
----------------------------------------------------------------

local awful     = require("awful")
local beautiful = require("beautiful")

local capi = {
    mouse  = mouse,
    client = client,
    screen = screen,
}

local teardrop = {}
local dropdown = {}
local pending  = {}

local function place_client(c, s, displacement, vert, horiz, width, height)
    local screengeom = s.workarea
    local bw = beautiful.border_width or 0

    local w = width <= 1
        and math.floor(screengeom.width * width - 2 * bw + 0.5)
        or width
    local h = height <= 1
        and math.floor(screengeom.height * height - 2 * bw + 0.5)
        or height

    local x
    if horiz == "left" then
        x = screengeom.x + displacement
    elseif horiz == "right" then
        x = screengeom.x + screengeom.width - w - 2 * bw + displacement
    else
        x = screengeom.x + math.floor((screengeom.width - (w + 2 * bw)) / 2 + 0.5)
    end

    local y
    if vert == "bottom" then
        y = screengeom.y + screengeom.height - h - 2 * bw - displacement
    elseif vert == "center" then
        y = screengeom.y + math.floor((screengeom.height - (h + 2 * bw)) / 2 + 0.5)
    else
        y = screengeom.y + displacement
    end

    c:geometry({ x = x, y = y, width = w, height = h })
end

function teardrop.toggle(prog, displacement, vert, horiz, width, height, sticky, scr)
    displacement = displacement or 0
    vert         = vert         or "top"
    horiz        = horiz        or "center"
    width        = width        or 1
    height       = height       or 0.21
    if sticky == nil then sticky = true end

    local s = scr and capi.screen[scr] or awful.screen.focused() or capi.mouse.screen
    if not s or not s.valid then return end

    if not dropdown[prog] then
        dropdown[prog] = {}
        pending[prog]  = {}

        capi.client.connect_signal("request::unmanage", function(c)
            for k, cl in pairs(dropdown[prog]) do
                if cl == c then
                    dropdown[prog][k] = nil
                end
            end
        end)
    end

    local existing = dropdown[prog][s]
    if existing and not existing.valid then
        dropdown[prog][s] = nil
        existing = nil
    end

    if not existing then
        if pending[prog][s] then return end

        local spawnw
        spawnw = function(c)
            capi.client.disconnect_signal("request::manage", spawnw)
            pending[prog][s] = nil
            dropdown[prog][s] = c

            c.floating     = true
            c.border_width = beautiful.border_width
            c.ontop        = true
            c.above        = true
            c.skip_taskbar = true
            c.sticky       = sticky
            if c.titlebar then awful.titlebar.hide(c) end

            if s.selected_tag then
                c:move_to_tag(s.selected_tag)
            end
            place_client(c, s, displacement, vert, horiz, width, height)

            c:raise()
            c:activate { context = "teardrop", raise = true }
        end

        pending[prog][s] = spawnw
        capi.client.connect_signal("request::manage", spawnw)

        local pid = awful.spawn(prog, false)
        if type(pid) == "string" then
            capi.client.disconnect_signal("request::manage", spawnw)
            pending[prog][s] = nil
        end
    else
        local c = existing

        if c.hidden or not c:isvisible() then
            if s.selected_tag then
                c:move_to_tag(s.selected_tag)
            end
            place_client(c, s, displacement, vert, horiz, width, height)
            c.hidden = false
            c:raise()
            c:activate { context = "teardrop", raise = true }
        else
            c.hidden = true
            if not sticky then
                c:tags({})
            end
        end
    end
end

return setmetatable(teardrop, {
    __call = function(_, ...)
        return teardrop.toggle(...)
    end,
})
