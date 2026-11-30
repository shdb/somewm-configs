-- some clients should keep their aspect ratio when resizing in floating mode

local client = client
local awful  = require("awful")
local gears  = require("gears")

local artable = setmetatable({}, { __mode = "k" })
local keeparclients = {
    ["mpv"]      = true,
    ["Toolkit"]  = true,
}

client.disconnect_signal("request::geometry", awful.mouse.resize_handler)
client.connect_signal("request::geometry", function(c, context, hints)
    local t = c.screen and c.screen.selected_tag
    local layout = t and t.layout or nil

    if context == "mouse.resize"
        and hints and hints.width and hints.height
        and (c.floating or layout == awful.layout.suit.floating)
        and (keeparclients[c.class] or keeparclients[c.instance]) then

        if not artable[c] then
            local geo = c:geometry()
            if geo and geo.width > 0 and geo.height > 0 then
                artable[c] = geo.width / geo.height
            end
        end

        local ar = artable[c]
        if ar then
            hints = gears.table.clone(hints)
            hints.width  = gears.math.round(math.min(hints.width, ar * hints.height))
            hints.height = gears.math.round(math.min(hints.height, hints.width / ar))
        end
    end

    return awful.mouse.resize_handler(c, context, hints)
end)

client.connect_signal("request::unmanage", function(c)
    artable[c] = nil
end)
