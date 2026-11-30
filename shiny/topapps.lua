-- apps like mpv should always be ontop
-- mpv looses the ontop flag when changing from fullscreen to windowed mode.

local pairs, mouse, client = pairs, mouse, client

-- keeps apps on top
local topapps = {
    ["Gkrellm"]  = true,
    ["MPlayer"]  = true,
    ["mplayer2"] = true,
    ["mpv"]      = true,
    ["Toolkit"]  = true,
}

local function update(c)
    local lscreen = (c and c.screen) or mouse.screen
    if not lscreen then return end
    for _, ttag in pairs(lscreen.selected_tags) do
        for _, tclient in pairs(ttag:clients()) do
            if (topapps[tclient.class] or topapps[tclient.instance]) and not tclient.fullscreen then
                tclient.ontop = true
                tclient:raise()
            end
        end
    end
end

client.connect_signal("focus", update)
client.connect_signal("unfocus", update)
client.connect_signal("request::unmanage", update)
client.connect_signal("property::fullscreen", update)

return topapps
