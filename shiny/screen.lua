local shiny     = require("shiny")
local gears     = require("gears")
local beautiful = require("beautiful")
local wibox     = require("wibox")

-- display active screen
local order     = {}
local infobox   = {}
local containers = {}
local timer     = nil

local function get_infobox(idx)
    if not infobox[idx] then
        infobox[idx] = wibox.widget.textbox()
    end
    return infobox[idx]
end

local function update()
    local count = screen.count()
    local show = count > 1

    for _, box in pairs(containers) do
        box.visible = show
    end

    if not show then return end

    local active = mouse.screen and mouse.screen.index
    local active_slot = active and (order[active] or active) or nil

    for s = 1, count do
        local parts = {}
        for ls = 1, count do
            if active == s and active_slot == ls then
                parts[ls] = shiny.fg(beautiful.highlight, ls)
            elseif active_slot == ls then
                parts[ls] = shiny.fg(beautiful.fg_focus, ls)
            else
                parts[ls] = tostring(ls)
            end
        end

        get_infobox(s):set_markup("  " .. table.concat(parts, " ") .. " ")
    end
end

local function sync_timer()
    if screen.count() > 1 then
        if not timer then
            timer = gears.timer {
                autostart = true,
                timeout   = 1,
                callback  = update,
            }
        elseif not timer.started then
            timer:start()
        end
    elseif timer and timer.started then
        timer:stop()
    end
    update()
end

client.connect_signal("focus", update)
client.connect_signal("unfocus", update)
screen.connect_signal("added", sync_timer)
screen.connect_signal("removed", function()
    gears.timer.delayed_call(sync_timer)
end)
sync_timer()

local function new(lsc, lorder)
    if lorder then
        order = lorder
    end

    local openbox  = wibox.widget.textbox()
    local closebox = wibox.widget.textbox()
    openbox:set_markup(shiny.fg(beautiful.highlight, "[ "))
    closebox:set_markup(shiny.fg(beautiful.highlight, "] "))

    local box = wibox.widget {
        visible = screen.count() > 1,
        layout  = wibox.layout.fixed.horizontal,
        openbox,
        get_infobox(lsc),
        closebox,
    }
    containers[lsc] = box
    sync_timer()
    return box
end

return setmetatable({}, { __call = function(_, ...) return new(...) end })
