-- The Simple part's This clip (the prototype of 2026-12-11), opened from Home's clip strip: a moment's or a photo's
-- clip a button away (and a moment stabilized on its own or with its clip), its rating and Pick or Reject, its tags
-- (the recent ones a click away), then the Project part's marks, moments and the part marked now as they are
-- (main.lua's moments_section: Anton, "copy it as it is, fix it later"), the clip's place in the folder (in Finder,
-- its path), and its project (its folder, the clip previews, new moments on their own). What the expert view's
-- Source and Project parts had moved here when it went (Anton 2026-12-14).
--
--   require('simpleclip').draw(u, x, w, y, { ws = user-data/workspace, moments = fn(u, x, w, y, ws) -> y,
--                                           choose = fn(part) }) -> y

local mp = require 'mp'
local ui = require 'ui'

local M = {}
local C = ui.C
local STAR_ON, STAR_OFF = "42C5F5", "56565A"
local LINK = "FF9B5B"

local function clock(t)
    t = tonumber(t) or 0
    local s = math.floor(t)
    if s >= 3600 then return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor(s % 3600 / 60), s % 60) end
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end
local function send(...) mp.commandv("script-message-to", "workspace", ...) end
-- A blue link
local function link(u, x, y, id, text, fn)
    local s = u.s
    u:text(x, y + 8 * s, text, { size = 12, color = u:hovered(id) and C.text or LINK })
    u:hit(x, y, ui.text_width(text, 12, s), 18 * s, id, fn)
    return y + 22 * s
end
local platform = mp.get_property("platform") or ""
local FINDER = platform == "darwin" and "Finder" or platform == "windows" and "Explorer" or "the folder"


function M.draw(u, x, w, y, env)
    local s = u.s
    local ws = env.ws or {}
    local tags = type(ws.tags) == "table" and ws.tags or nil
    -- A moment or a photo playing: its clip a button away; a moment's stabilization on its own or with its clip
    local mo = type(ws.moment) == "table" and not ws.moment.missing and ws.offset and ws.moment or nil
    local ph = not mo and type(ws.photo) == "table" and ws.photo.clip and ws.photo or nil
    if mo or ph then
        local clip = (mo and ws.clip or ph.clip) or ""
        local file = clip:match("([^/\\]+)$") or clip
        y = u:heading(x, w, y, mo and ("Moment · " .. tostring(mo.name or "")) or "Photo")
        y = u:caption(x, w, y - 4 * s, mo and (clock(mo["in"]) .. "–" .. clock(mo.out) .. " of " .. file) or ("The frame at " .. clock(ph.t) .. " of " .. file))
        y = u:button(x, w, y, "clip:whole", "Open the whole clip at " .. clock(mo and mo["in"] or ph.t), "script-message-to workspace open-original")
        if mo and ws.snap then
            y = u:switch(x, w, y, "clip:alone", "Stabilized on its own", ws.alone == true, "script-message-to workspace moment-alone toggle")
            y = u:caption(x, w, y - 2 * s, ws.own_project and "Its own Gyroflow project: changes to the clip's don't reach it"
                or "Its own transform, as made: the clip's, changed later, doesn't reach it")
        end
        y = y + 6 * s
    end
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
        -- The recent tags not on it, one click each
        for _, n in ipairs(require('tagchips').offered(tags)) do
            local label = "+ #" .. n
            local tw = math.min(ui.text_width(label, 12, s) + 18 * s, w)
            if cx > x and cx + tw > x + w then cx, y = x, y + h + gap end
            local id = "clip:recent:" .. n
            u:box(cx, y, tw, h, 11, u:hovered(id) and C.hover or C.card, { border = 1 * s, border_color = C.line })
            u:text(cx + 9 * s, y + h / 2, label, { size = 12, color = C.dim })
            u:hit(cx, y, tw, h, id, function() send("tag-toggle", n) end)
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
    local path = mp.get_property("path") or ""
    local here = path ~= "" and not path:find("://", 1, true)
    u:button(x, half, y, "clip:reveal", platform == "darwin" and "Show in Finder" or platform == "windows" and "Show in Explorer" or "Open folder", "script-message-to footage_menu reveal", { disabled = not here })
    y = u:button(x + half + 8 * s, half, y, "clip:copy", "Copy path", "script-message-to footage_menu copy-path")
    u:button(x, half, y, "clip:prev", "‹ Previous clip", "playlist-prev", { disabled = n <= 0 })
    y = u:button(x + half + 8 * s, half, y, "clip:next", "Next clip ›", "playlist-next", { disabled = n >= count - 1 })
    y = u:switch(x, w, y, "clip:autoplay", "Autoplay next", ws.autoplay ~= false, "script-message-to workspace autoplay toggle")
    y = u:switch(x, w, y, "clip:loop", "Loop the clip", mp.get_property("loop-file") == "inf", "cycle-values loop-file inf no")
    -- The window on top of the others; a clip with more than one sound track, which plays (the expert Player tab's)
    y = u:switch(x, w, y, "clip:ontop", "Always on top", mp.get_property_native("ontop") == true, "cycle ontop")
    local audio = {}
    for _, tr in ipairs(mp.get_property_native("track-list") or {}) do
        if tr.type == "audio" then audio[#audio + 1] = tr end
    end
    if #audio > 1 then
        local rows, aid = {}, nil
        for _, tr in ipairs(audio) do
            rows[#rows + 1] = { kind = tr.id, label = tr.title or tr.lang or ("Track " .. tr.id), cmd = "set aid " .. tr.id }
            if tr.selected then aid = tr.id end
        end
        y = u:select_row(x, w, y + 4 * s, "clip:aid", "Sound", rows, aid)
    end

    -- Its project: opened in the Library, its moments in the Finder
    y = u:heading(x, w, y + 8 * s, "Project")
    if ws.project then
        local name = ws.project:match("([^/\\]+)[/\\]?$") or ws.project
        u:text(x, y + 8 * s, name, { size = 13 })
        y = y + 22 * s
        y = u:button(x, w, y, "clip:library", "Open in Action Footage Library", "script-message-to workspace open-library", { primary = true })
        -- The clip previews being made, and a way to stop them
        if type(ws.clips) == "table" then
            y = u:caption(x, w, y, "Making clip previews: " .. tostring(ws.clips.done) .. " of " .. tostring(ws.clips.total), { color = C.text })
            y = u:button(x, w, y, "clip:clips-stop", "Stop", "script-message-to workspace clips-stop")
        end
        y = link(u, x, y, "clip:project-folder", "Project folder in " .. FINDER, function() send("project-folder") end)
        local st = type(ws.clips_stats) == "table" and ws.clips_stats or nil
        if st and (st.previews or 0) > 0 then
            y = link(u, x, y - 4 * s, "clip:clips-folder", "Show all clips in " .. FINDER, function() send("clips-folder") end)
        end
        if (ws.moments_total or 0) > 0 then
            y = link(u, x, y - 4 * s, "clip:moments-folder", "Show all moments in " .. FINDER, function() send("moments-folder") end)
        end
        y = u:switch(x, w, y, "clip:moments-alone", "New moments stabilized on their own", ws.moments_alone == true, "script-message-to workspace moments-alone")
    else
        y = u:caption(x, w, y, "Not in a project yet")
        y = u:button(x, w, y, "clip:project", "Start a project…", function() env.choose("project") end)
    end
    return y
end

return M
