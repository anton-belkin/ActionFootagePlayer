-- The Simple part's This clip (the prototype of 2026-12-11), opened from Home's clip strip: its rating and Pick or
-- Reject, its tags, then the Project part's marks, moments and the part marked now as they are (main.lua's
-- moments_section: Anton, "copy it as it is, fix it later"), the clip's place in the folder, and its project.
--
--   require('simpleclip').draw(u, x, w, y, { ws = user-data/workspace, moments = fn(u, x, w, y, ws) -> y,
--                                           choose = fn(part) }) -> y

local mp = require 'mp'
local ui = require 'ui'

local M = {}
local C = ui.C
local STAR_ON, STAR_OFF = "42C5F5", "56565A"
local LINK = "FF9B5B"


function M.draw(u, x, w, y, env)
    local s = u.s
    local ws = env.ws or {}
    local tags = type(ws.tags) == "table" and ws.tags or nil
    if tags then
        -- Rating: five stars (the one given again: none), Pick · Unrated · Reject
        y = u:heading(x, w, y, "Rating")
        local rating = tonumber(tags.rating) or 0
        local cy = y + 10 * s
        for i = 1, 5 do
            local id = "clip:star:" .. i
            u:text(x + (i - 1) * 24 * s + 10 * s, cy, "★", { size = 20, align = 5,
                   color = i <= rating and STAR_ON or (u:hovered(id) and C.dim or STAR_OFF) })
            u:hit(x + (i - 1) * 24 * s, cy - 12 * s, 22 * s, 24 * s, id, function() mp.commandv("script-message-to", "workspace", "tag-rate", tostring(i == rating and 0 or i)) end)
        end
        y = y + 26 * s
        local at = tags.pick == "accept" and 1 or tags.pick == "reject" and 3 or 2
        y = u:segmented(x, w, y, "clip:pick", { { "✓ Pick", function() mp.commandv("script-message-to", "workspace", "tag-pick", "accept") end }, { "Unrated", function() mp.commandv("script-message-to", "workspace", "tag-pick", "none") end },
                                                { "✕ Reject", function() mp.commandv("script-message-to", "workspace", "tag-pick", "reject") end } }, at)
        y = u:caption(x, w, y - 2 * s, "Kept with the clip, in the project and the Finder's tags")
        -- Tags: a chip each (× takes it off), and a new one
        y = u:heading(x, w, y + 8 * s, "Tags")
        local h, gap = 22 * s, 4 * s
        local cx = x
        for _, n in ipairs(tags.list or {}) do
            local label = "#" .. n
            local tw = math.min(ui.text_width(label, 12, s) + 30 * s, w)
            if cx > x and cx + tw > x + w then cx, y = x, y + h + gap end
            u:box(cx, y, tw, h, 11, C.field, { border = 1 * s, border_color = C.line })
            u:text(cx + 9 * s, y + h / 2, label, { size = 12, color = C.label })
            local id = "clip:tag:" .. n
            u:text(cx + tw - 11 * s, y + h / 2, "×", { size = 13, align = 5, color = u:hovered(id) and C.text or C.dim })
            u:hit(cx + tw - 20 * s, y, 20 * s, h, id, function() mp.commandv("script-message-to", "workspace", "tag-toggle", n) end)
            cx = cx + tw + gap
        end
        local add = "+ Add tag"
        local aw = ui.text_width(add, 12, s) + 4 * s
        if cx > x and cx + aw > x + w then cx, y = x, y + h + gap end
        u:text(cx + 2 * s, y + h / 2, add, { size = 12, color = u:hovered("clip:tag-ask") and C.text or LINK })
        u:hit(cx, y, aw, h, "clip:tag-ask", function() mp.commandv("script-message-to", "workspace", "tag-ask") end)
        y = y + h + 8 * s
    end

    -- The marks, the moments, the part marked now: the Project part's, as they are
    if env.moments then y = env.moments(u, x, w, y, ws, nil, "below") end

    -- In the folder: where it is in the playlist, the clips before and after it
    y = u:heading(x, w, y + 8 * s, "In the folder")
    local n, count = mp.get_property_number("playlist-pos", 0), mp.get_property_number("playlist-count", 0)
    if count > 1 then y = u:caption(x, w, y - 4 * s, "Clip " .. (n + 1) .. " of " .. count) end
    local half = (w - 8 * s) / 2
    u:button(x, half, y, "clip:prev", "‹ Previous clip", "playlist-prev", { disabled = n <= 0 })
    y = u:button(x + half + 8 * s, half, y, "clip:next", "Next clip ›", "playlist-next", { disabled = n >= count - 1 })
    y = u:switch(x, w, y, "clip:autoplay", "Autoplay next", ws.autoplay ~= false, "script-message-to workspace autoplay toggle")
    y = u:switch(x, w, y, "clip:loop", "Loop the clip", mp.get_property("loop-file") == "inf", "cycle-values loop-file inf no")

    -- Its project: opened in the Library, its moments in the Finder
    y = u:heading(x, w, y + 8 * s, "Project")
    if ws.project then
        local name = ws.project:match("([^/\\]+)[/\\]?$") or ws.project
        u:text(x, y + 8 * s, name, { size = 13 })
        y = y + 22 * s
        y = u:button(x, w, y, "clip:library", "Open in Action Footage Library", "script-message-to workspace open-library", { primary = true })
        if (ws.moments_total or 0) > 0 then
            u:text(x, y + 8 * s, "Show all moments in the project", { size = 12, color = u:hovered("clip:moments-folder") and C.text or LINK })
            u:hit(x, y, ui.text_width("Show all moments in the project", 12, s), 18 * s, "clip:moments-folder", function() mp.commandv("script-message-to", "workspace", "moments-folder") end)
            y = y + 22 * s
        end
    else
        y = u:caption(x, w, y, "Not in a project yet")
        y = u:button(x, w, y, "clip:project", "Start a project…", function() env.choose("project") end)
    end
    return y
end

return M
