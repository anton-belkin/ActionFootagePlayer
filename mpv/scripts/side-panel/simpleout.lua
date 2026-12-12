-- Simple's Save photo… and Export… panels (the redesigned panel, part 3): views opened over Home from its two buttons,
-- with Cancel and the panel's own button at their end (prototype of 2026-12-11, docs/design/simple-panel.md)
--
-- M.draw(u, x, w, y, view, env): view "photo" or "export"; env.state(name), env.settings_rows(u, x, w, y, g, kind,
-- why) (main.lua's: an export's size, encoding and quality), env.clock(s), env.platform, env.export_choice (the kind
-- picked, per kind of clip), env.back() (the view closed)
local mp = require 'mp'
local ui = require 'ui'
local exportkind = require 'exportkind'

local M = {}
local C = ui.C
local AMBER = "0B9EF5"

M.TITLES = { photo = "Save photo", export = "Export video" }

local ASPECTS = { { { "original", "Original" }, { "16:9", "16:9" }, { "4:3", "4:3" }, { "1:1", "1:1" } },
                  { { "4:5", "4:5" }, { "3:4", "3:4" }, { "9:16", "9:16" } } }

local function st(env, name) local t = env.state(name); return type(t) == "table" and t or {} end

-- A radio row: its mark, its words, a note at its right
local function radio(u, x, w, y, id, label, on, fn, note, disabled)
    local s = u.s
    local h = 28 * s
    if not disabled and u:hovered(id) then u:box(x - 6 * s, y, w + 12 * s, h - 2 * s, 6, C.hover) end
    local cy = y + 14 * s
    u:shape(ui.circle_path(x + 7 * s, cy, 7 * s), on and C.accent or C.dim, { fill = on, border = 1.5 * s, border_color = on and C.accent or C.dim })
    if on then u:shape(ui.circle_path(x + 7 * s, cy, 3 * s), C.knob) end
    local right = x + w
    if note then
        u:text(right, cy, note, { size = 11, color = C.dim, align = 6 })
        right = right - ui.text_width(note, 11, s) - 8 * s
    end
    local text = label
    while #text > 4 and ui.text_width(text, 13, s) > right - (x + 24 * s) do text = text:sub(1, -6):gsub("[\194-\244][\128-\191]*$", "") .. "…" end
    u:text(x + 24 * s, cy, text, { size = 13, color = disabled and C.dim or C.text })
    if not disabled then u:hit(x - 6 * s, y, w + 12 * s, h - 2 * s, id, fn) end
    return y + h
end

-- Two buttons at the end, side by side
local function bar(u, x, w, y, left, right)
    local s = u.s
    y = y + 10 * s
    u:box(x, y, w, 1 * s, 0, C.divider)
    local half = (w - 8 * s) / 2
    u:button(x, half, y + 10 * s, left[1], left[2], left[3], left[4])
    -- The panel's own button, where Home's flies to (simpleview's animations)
    local i0 = #u.events + 1
    local y1 = u:button(x + half + 8 * s, half, y + 10 * s, right[1], right[2], right[3], right[4])
    u.shared = { i0, #u.events, x + half + 8 * s, y + 10 * s }
    return y1
end


-- Save photo: Still or Live (Apple's, or Android's and Windows' Motion Photo), framed or as on screen, its size and
-- quality; Save photo makes it (Alt+s's photo)
local function photo(u, x, w, y, env)
    local s = u.s
    local g = st(env, "gyroflow")
    local mac = env.platform == "darwin"
    local mode = g.live_photo or "no"
    y = u:heading(x, w, y, "Kind")
    y = u:segmented(x, w, y, "photo:kind", { { "Still", "script-message-to gyroflow live-photo no" },
                                              { "Live", mac and "script-message-to gyroflow live-photo live" or "script-message-to gyroflow live-photo motion" } },
                    mode == "no" and 1 or 2)
    if mode ~= "no" and mac then
        y = u:heading(x, w, y + 4 * s, "Compatibility")
        y = u:segmented(x, w, y, "photo:sys", { { "Apple", "script-message-to gyroflow live-photo live" },
                                                 { "Android, Windows", "script-message-to gyroflow live-photo motion" } },
                        mode == "live" and 1 or 2)
    end
    y = u:caption(x, w, y, mode == "live" and "A HEIC and a .mov of the 3 s around it: one Live Photo for Apple's devices"
        or mode == "motion" and "An Ultra HDR JPEG with the 3 s around it inside: a Motion Photo for Android's"
        or (mac and "A HEIC, brighter where the screen has HDR" or "An Ultra HDR JPEG, brighter where the screen has HDR"))
    -- Framing: a frame over the video (the gyroflow plugin's crop mode)
    local c = type(g.crop) == "table" and g.crop or {}
    y = u:switch(x, w, y + 8 * s, "photo:frame", "Frame the photo", c.active == true, "script-message-to gyroflow crop toggle")
    if not c.active then
        y = u:caption(x, w, y, "The frame on screen, as it is. On: a frame over the video, to crop and turn it")
    else
        y = u:caption(x, w, y, "A frame over the video. Drag the video to turn the camera, wheel or pinch to zoom")
        local aspect = c.aspect or "original"
        for i, row in ipairs(ASPECTS) do
            local opts, at = {}, nil
            for j, a in ipairs(row) do
                opts[j] = { a[2], "script-message-to gyroflow crop-aspect " .. a[1] }
                if a[1] == aspect then at = j end
            end
            y = u:segmented(x, w, y + (i == 1 and 4 or 0) * s, "photo:aspect" .. i, opts, at)
        end
        local cam = c.camera
        local function set(key, v) mp.commandv("script-message-to", "gyroflow", "crop-set", key, string.format("%.5f", v)) end
        local function value(label, text)
            u:text(x, y + 8 * s, label, { size = 12, color = C.label })
            u:text(x + w, y + 8 * s, text, { size = 12, color = C.dim, align = 6 })
        end
        if cam then
            local zmin, zmax, margin = c.zoom_min or 0.15, c.zoom_max or 4, c.margin or 0.8
            value("Zoom", string.format("%.0f %%", 100 / (cam.zoom * margin)))
            y = u:slider(x, w, y + 14 * s, "photo:zoom", math.log(zmax / cam.zoom) / math.log(zmax / zmin),
                         function(p) set("zoom", zmax * (zmin / zmax) ^ p) end, "Wider", "Closer")
            y = y + 6 * s
            value("Horizon", string.format("%.1f°", cam.roll))
            y = u:slider(x, w, y + 14 * s, "photo:roll", math.max(0, math.min(1, (cam.roll + 45) / 90)),
                         function(p) set("roll", math.floor((p * 90 - 45) * 10 + 0.5) / 10) end, "−45°", "45°")
        else
            local f = c.flat or { zoom = 0 }
            value("Zoom", string.format("%.0f %%", 100 * 2 ^ (f.zoom or 0)))
            y = u:slider(x, w, y + 14 * s, "photo:zoom", ((f.zoom or 0) + 1) / 4, function(p) set("zoom", p * 4 - 1) end, "Smaller", "Closer")
        end
        y = u:button(x, w, y + 8 * s, "photo:reset", "Back to the start", "script-message-to gyroflow crop-reset")
    end
    y = u:heading(x, w, y + 8 * s, "Quality")
    y = env.settings_rows(u, x, w, y, g, "photo")
    local ws = st(env, "workspace")
    y = u:caption(x, w, y + 4 * s, ws.project
        and "In this project it's kept as a photo link in _Stills/Generated: the Library's Share renders it with its own size and quality"
        or "With the clip's time and place (GPS). Into the stabilized folder beside the clip. These are kept for the next photo")
    -- Leaving: the frame over the video goes with the panel
    local function leave() if c.active then mp.commandv("script-message-to", "gyroflow", "crop", "no") end end
    return bar(u, x, w, y, { "photo:cancel", "Cancel", function() leave(); env.back() end },
               { "photo:save", "Save photo", function() mp.commandv("script-message-to", "gyroflow", "photo"); leave(); env.back() end,
                 { primary = true } })
end

-- Export: the whole clip or the part marked, the picture (as it plays, SDR, YouTube; 360's), its size, encoding and
-- quality; Export starts it, and its progress shows here and on Home's button
local function export(u, x, w, y, env)
    local s = u.s
    local g, d, v = st(env, "gyroflow"), st(env, "dlogm"), env.state("view360")
    local a, b = mp.get_property_number("ab-loop-a"), mp.get_property_number("ab-loop-b")
    local marked = a ~= nil and b ~= nil
    local dur = mp.get_property_number("duration")
    y = u:heading(x, w, y, "What")
    y = radio(u, x, w, y, "export:whole", "The whole clip", not marked, "set ab-loop-a no; set ab-loop-b no",
              dur and env.clock(dur) or nil)
    y = radio(u, x, w, y, "export:part", "The marked part", marked, function() end,
              marked and (env.clock(a) .. "–" .. env.clock(b)) or "none yet", not marked)
    local half = (w - 32 * s) / 2
    u:button(x + 24 * s, half, y, "export:a", a and ("Start " .. env.clock(a)) or "Mark start", "script-message-to side_panel part-a")
    y = u:button(x + 32 * s + half, half, y, "export:b", b and ("End " .. env.clock(b)) or "Mark end", "script-message-to side_panel part-b",
                 { disabled = not a })
    y = u:caption(x + 24 * s, w - 24 * s, y, "At the frame on screen")
    -- The picture: the kinds of file, the one picked remembered per kind of clip
    local rows = exportkind.rows(d, v)
    local clip_kind = exportkind.clip_kind(v)
    local kind = exportkind.chosen(rows, env.export_choice[clip_kind])
    y = u:heading(x, w, y + 4 * s, "Picture")
    for _, r in ipairs(rows) do
        local k = r.kind
        y = radio(u, x, w, y, "export:kind:" .. k, r.label, kind == k, function() env.export_choice[clip_kind] = k end, nil, r.disabled)
    end
    local busy = exportkind.busy(kind, v)
    y = u:heading(x, w, y + 4 * s, "Quality")
    y = env.settings_rows(u, x, w, y, g, "video", exportkind.settings_unavailable(kind))
    y = u:caption(x, w, y + 4 * s, "Into the stabilized folder beside the clip. Quality is kept for the next export")
    if (g.last_export or "") ~= "" then
        local id = "export:last"
        local text = "Show the last export"
        u:text(x, y + 8 * s, text, { size = 12, color = u:hovered(id) and C.text or "F5C08A" })
        u:hit(x, y, ui.text_width(text, 12, s), 18 * s, id, "script-message-to gyroflow reveal-last-export")
        y = y + 20 * s
    end
    if busy then y = u:caption(x, w, y, busy, { color = AMBER }) end
    -- Running: its share, and Keep playing (back to Home) or Cancel export
    if g.exporting then
        local share = tonumber(g.export_share) or 0
        y = y + 10 * s
        u:box(x, y, w, 1 * s, 0, C.divider)
        y = u:caption(x, w, y + 6 * s, string.format("Exporting %s… %d %%", marked and "the marked part" or "the whole clip",
                                                     math.floor(math.max(0, share) * 100)))
        u:box(x, y, w, 6 * s, 3, C.line)
        u:box(x, y, math.max(6 * s, w * math.max(0, share)), 6 * s, 3, C.accent)
        y = y + 6 * s
        local hw = (w - 8 * s) / 2
        u:button(x, hw, y + 8 * s, "export:keep", "Keep playing", function() env.back() end)
        return u:button(x + hw + 8 * s, hw, y + 8 * s, "export:stop", "Cancel export", "script-message-to gyroflow cancel-export")
    end
    return bar(u, x, w, y, { "export:cancel", "Cancel", function() env.back() end },
               { "export:go", "Export", "script-message-to gyroflow export " .. kind, { primary = busy == nil, disabled = busy ~= nil } })
end

function M.draw(u, x, w, y, view, env)
    if view == "photo" then return photo(u, x, w, y, env) end
    if view == "export" then return export(u, x, w, y, env) end
    return y
end

return M
