-- Simple's Save photo… and Export… panels (the redesigned panel, part 3): views opened over Home from its two buttons,
-- with Cancel and the panel's own button at their end (prototype of 2026-12-11, docs/design/simple-panel.md)
--
-- M.draw(u, x, w, y, view, env): view "photo", "export" or Custom quality's ("photo-quality", "export-quality");
-- env.go(view) (a view opened over this one), env.state(name), env.settings_rows(u, x, w, y, g, kind,
-- why) (main.lua's: an export's size, encoding and quality), env.clock(s), env.platform, env.export_choice (the kind
-- picked, per kind of clip), env.back() (the view closed)
local mp = require 'mp'
local ui = require 'ui'
local exportkind = require 'exportkind'
-- The gyroflow plugin's (beside this one: main.lua puts its folder on package.path): Balanced's size, worked out as the
-- export does
local es = require 'exportsettings'

local M = {}
local C = ui.C
local AMBER = "0B9EF5"

M.TITLES = { photo = "Save photo", export = "Export video", ["export-quality"] = "Custom", ["photo-quality"] = "Custom" }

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

-- A label over a row, its value at the right
local function kv(u, x, w, y, label, value)
    local s = u.s
    u:text(x, y + 9 * s, label, { size = 12, color = C.label })
    if value then u:text(x + w, y + 9 * s, value, { size = 12, color = C.dim, align = 6 }) end
    return y + 22 * s
end
local function seg(u, x, w, y, id, list, now, prefix, disabled)
    local opts, at = {}, nil
    for i, o in ipairs(list) do
        opts[i] = { o[2], prefix .. o[1] }
        if o[1] == now then at = i end
    end
    return u:segmented(x, w, y, id, opts, at, disabled)
end

-- Quality (docs/design/export-settings.md): Quickest · Balanced · Highest · Custom…, what each does under it; Custom a
-- card of its parts, starting as this computer plays. kind: video or photo
local QUALITIES = { { "quickest", "Quickest" }, { "balanced", "Balanced" }, { "highest", "Highest" }, { "displayed", "Custom…" } }
-- A setting's choices as the registry has them (registry.json's export settings), without "as it plays" (the card shows
-- what that is instead)
local function choices(key)
    local out = {}
    for _, c in ipairs(es.CHOICES[key] or {}) do if c[1] ~= "displayed" then out[#out + 1] = { c[1], c[2] } end end
    return out
end
local SIZE_NAMES = {}
for _, c in ipairs(es.CHOICES.size or {}) do SIZE_NAMES[c[1]] = c[2] end
local PLAYS = { fastest = "Fastest", fast = "Fast", balanced = "Balanced", best = "Best" }

-- Balanced's size for what plays now, and why (exportsettings' balanced_size, as the export works it out)
local function balanced(g, photo)
    local w, h = mp.get_property_number("video-params/w"), mp.get_property_number("video-params/h")
    if not w or not h or w <= 0 or h <= 0 then return "Original", "the clip's size isn't known yet" end
    local short = math.min(w, h)
    local filter = g.filter or ""
    local stab = { lens = (filter == "" or g.view == "off") and "off" or filter, wide = g.view == "wide", level = g.level,
                   project = (g.project or "") ~= "" and g.project or nil }   -- (a .gyroflow, or the clip itself)
    local sz = es.zoom(stab)
    local pz = photo and es.photo_zoom(g.crop, w / h) or 1
    local size, lines = es.balanced_size(short, sz * pz)
    local by = (sz > 1.001 and pz > 1.001) and " (the stabilization's crop and the photo's zoom)"
        or pz > 1.001 and " (the photo's zoom)" or " after the stabilization's crop"
    local why = sz * pz > 1.001 and string.format("the picture shows about %d of the clip's %d lines%s", lines, short, by)
        or string.format("the clip's own %d lines are all shown", short)
    return SIZE_NAMES[size] or "Original", why
end

-- The kind of file Export makes now (exportkind's: hdr, sdr, youtube, 360, flat), the one picked per kind of clip
local function export_kind(env)
    local d, v = st(env, "dlogm"), env.state("view360")
    return exportkind.chosen(exportkind.rows(d, v), (env.export_choice or {})[exportkind.clip_kind(v)])
end
-- A 360° export's (the whole sphere, the flat video along the recording): its sizes, as gyroflow-export makes them
-- (the sphere's width, gyroflow.conf's sphere_width, else 5760; the flat frame at 4K)
local FLAT_4K = { ["16:9"] = "3840 × 2160", ["9:16"] = "2160 × 3840", ["1:1"] = "2160 × 2160" }
local function sphere_own(g, xk, env)
    if xk == "flat" then
        local v = st(env, "view360")
        local r = type(v.recording) == "table" and v.recording or {}
        return "4K in the recorded frame: " .. (FLAT_4K[r.frame or "16:9"] or FLAT_4K["16:9"])
    end
    local sw = tonumber(type(g.settings) == "table" and g.settings.sphere_width) or 0
    sw = sw > 0 and sw or 5760
    return string.format("The whole sphere: %d × %d", sw, sw / 2)
end

-- Custom's parts, each as this computer plays it until it's set: in Custom quality's own view (as playback's Custom…).
-- xk: the kind of export (360's: denoise, edges and chromatic aberration greyed out, saying why)
local function custom_parts(u, x, w, y, env, kind, xk)
    local s = u.s
    local g = st(env, "gyroflow")
    local na = (xk == "360" or xk == "flat") and exportkind.part_unavailable(xk, "denoise") or nil
    local all = type(g.export_settings) == "table" and g.export_settings or {}
    local now = type(all[kind]) == "table" and all[kind] or {}
    local photo = kind == "photo"
    local prefix = "script-message-to gyroflow export-setting " .. kind .. " "
    y = kv(u, x, w, y, "Size")
    y = seg(u, x, w, y - 4 * s, kind .. ":size", choices("size"), now.size or "original", prefix .. "size ")
    local w0, h0 = mp.get_property_number("video-params/w"), mp.get_property_number("video-params/h")
    y = u:caption(x, w, y, (now.size or "original") == "original"
        and (na and sphere_own(g, xk, env) or ("The clip's own" .. (w0 and h0 and string.format(": %d × %d", w0, h0) or "")))
        or "On the short side, never enlarged")
    if photo then
        local r = now.radius == "displayed" and "0" or now.radius or "0"
        y = kv(u, x, w, y + 2 * s, "Denoised from the frames around it")
        y = seg(u, x, w, y - 4 * s, "photo:radius", choices("radius"), r, prefix .. "radius ")
    else
        local d = (now.denoise == nil or now.denoise == "displayed") and (g.temporal_denoise or "light") or now.denoise
        y = kv(u, x, w, y + 2 * s, "Temporal denoise")
        y = seg(u, x, w, y - 4 * s, "video:denoise", choices("denoise"), d, prefix .. "denoise ", na ~= nil)
    end
    local e = (now.edges == nil or now.edges == "displayed") and (g.edges or "sphere") or now.edges
    y = kv(u, x, w, y + 2 * s, "Edge fill")
    y = seg(u, x, w, y - 4 * s, kind .. ":edges", choices("edges"), e, prefix .. "edges ", na ~= nil)
    local ca = now.chromatic ~= "no"
    y = u:switch(x, w, y + 6 * s, kind .. ":chromatic", "Allow chromatic aberration removal", ca, prefix .. "chromatic " .. (ca and "no" or "yes"), nil, na ~= nil)
    -- (kept as they are for the other exports; greyed out, saying why)
    if na then y = u:caption(x, w, y - 2 * s, "Denoise, edge fill, chromatic aberration: " .. na, { color = AMBER }) end
    if not photo then
        y = kv(u, x, w, y, "Encoding")
        y = seg(u, x, w, y - 4 * s, "video:encode", choices("encode"), now.encode or "fast", prefix .. "encode ")
        y = u:caption(x, w, y, (now.encode or "fast") == "fast" and "The encoder's real-time mode, the clip's bit rate"
            or "The encoder's quality mode, 1.5× the bit rate")
    end
    return y
end

-- Custom in one line, as the panel shows playback's ("1080p · denoise Light · Trail · CA allowed · Fast")
local EDGE_NAMES, DN_NAMES = {}, {}
for _, c in ipairs(es.CHOICES.edges or {}) do EDGE_NAMES[c[1]] = c[2] end
for _, c in ipairs(es.CHOICES.denoise or {}) do DN_NAMES[c[1]] = c[2] end
local function custom_sum(g, now, photo, xk)
    local parts = { SIZE_NAMES[now.size or "original"] or "Original" }
    if xk == "360" or xk == "flat" then
        parts[#parts + 1] = (now.encode or "fast") == "quality" and "Quality encoding" or "Fast encoding"
        return table.concat(parts, " · ")
    end
    if photo then
        local r = now.radius == "displayed" and "0" or now.radius or "0"
        parts[#parts + 1] = r == "0" and "the frame alone" or (r .. " frames each side")
    else
        local d = (now.denoise == nil or now.denoise == "displayed") and (g.temporal_denoise or "light") or now.denoise
        parts[#parts + 1] = "denoise " .. (DN_NAMES[d] or d)
    end
    local e = (now.edges == nil or now.edges == "displayed") and (g.edges or "sphere") or now.edges
    parts[#parts + 1] = EDGE_NAMES[e] or e
    parts[#parts + 1] = now.chromatic == "no" and "CA kept" or "CA removed"
    if not photo then parts[#parts + 1] = (now.encode or "fast") == "quality" and "Quality encoding" or "Fast encoding" end
    return table.concat(parts, " · ")
end

-- The views Custom… opens (M.TITLES), per kind
local CUSTOM_VIEW = { video = "export-quality", photo = "photo-quality" }

-- Quality's row and what the chosen one does; Custom: its parts in a line and Edit › (Custom… opens its own view, as
-- playback's does: Anton 2026-12-12). in_view: drawn at the top of that view, without the line
-- xk: the kind of export (360's: their own sizes and what's done to them)
-- Whether a photo is denoised from the frames around it: the clip's denoise on (Transform's switch), not a 360° clip
local function photo_denoised(g, env)
    if st(env, "view360").available == true then return false end
    local on = g.still
    if type(g.denoise) == "boolean" then on = g.denoise end
    return on ~= false
end

-- Whether the photo saved from the frame (framing on) is denoised, though the frame on screen isn't: while framing
-- the warp's denoise has no frames after the one shown, and paused none around it (#399). gyroflow-export renders a
-- framed photo itself, from its neighbours: Balanced and Highest where the clip has its denoise on, Custom with its
-- frames set (As on screen: playback's, where it has the denoise on), Quickest never
local function framing_denoised(g, env, c)
    if not c.active or st(env, "view360").available == true then return false end
    local all = type(g.export_settings) == "table" and g.export_settings or {}
    local now = es.normalize(all.photo, "photo")
    if now.quality == "quickest" then return false end
    if now.quality == "balanced" or now.quality == "highest" then return photo_denoised(g, env) end
    if now.radius ~= "displayed" then return (tonumber(now.radius) or 0) > 0 end
    return c.camera ~= nil and photo_denoised(g, env) and g.temporal_denoise ~= "off"
end

local function quality_part(u, x, w, y, env, kind, xk, in_view)
    local s = u.s
    local g = st(env, "gyroflow")
    local all = type(g.export_settings) == "table" and g.export_settings or {}
    local now = type(all[kind]) == "table" and all[kind] or {}
    local photo = kind == "photo"
    local q = now.quality or "displayed"
    local prefix = "script-message-to gyroflow export-setting " .. kind .. " "
    local open = function()
        if q ~= "displayed" then mp.commandv("script-message-to", "gyroflow", "export-setting", kind, "quality", "displayed") end
        if not in_view and env.go then env.go(CUSTOM_VIEW[kind]) end
    end
    local opts, at = {}, nil
    for i, o in ipairs(QUALITIES) do
        opts[i] = { o[2], o[1] == "displayed" and open or (prefix .. "quality " .. o[1]) }
        if o[1] == q then at = i end
    end
    y = u:heading(x, w, y, "Quality")
    y = u:segmented(x, w, y, kind .. ":quality", opts, at)
    if (xk == "360" or xk == "flat") and q ~= "displayed" then
        -- 360's: the sphere whole or the flat frame, the encoder's mode (no denoise, edges or fringes there)
        local whole = sphere_own(g, xk, env)
        if q == "balanced" then
            return u:caption(x, w, y, xk == "flat" and "1080p: a 100° view of the sphere is some 1600 pixels across, 1080p keeps it all. The encoder's real-time mode"
                or (whole .. ", the encoder's real-time mode"))
        elseif q == "highest" then
            return u:caption(x, w, y, whole .. ", the encoder's quality mode, 1.5× the bit rate. Slowest")
        end
        -- (Quickest: 1080p for both, Anton 2026-12-12)
        return u:caption(x, w, y, (xk == "flat" and "1080p in the recorded frame" or "The whole sphere at 2160 × 1080")
            .. ", the encoder's real-time mode. Fastest")
    end
    -- A photo denoised from its neighbours only where the clip has its denoise on, and not a 360° clip's (Anton
    -- 2026-12-14: "the text about 7 frames only if the denoise is actually on")
    local dn = photo and photo_denoised(g, env)
    if q == "balanced" then
        local size, because = balanced(g, photo)
        return u:caption(x, w, y, size .. ": " .. because .. ": the smallest size that keeps it all"
            .. (not photo and ". The full temporal denoise, the trail at the edges, Lanczos, the encoder's real-time mode"
                or dn and ". Denoised from 7 frames on each side" or ""))
    elseif q == "highest" then
        return u:caption(x, w, y, photo and (dn and "The clip's own size, denoised from 7 frames on each side: least noise, takes a few seconds"
                                             or "The clip's own size, at its best")
            or "The clip's own size, the full temporal denoise, the trail at the edges, Lanczos, the encoder's quality mode. Slowest")
    elseif q == "quickest" then
        return u:caption(x, w, y, photo and "The clip's own size, the frame alone: nothing taken from its neighbours"
            or "The clip's own size, each at its lightest: no temporal denoise, fringes left, the encoder's real-time mode. Fastest")
    end
    if in_view then return y end
    -- Custom chosen: its segment isn't clickable, its words open the view
    u:hit(x + w * 3 / 4, y - 36 * s, w / 4, 30 * s, kind .. ":quality:custom", open)
    local sum = custom_sum(g, now, photo, xk)
    local edit_w = ui.text_width("Edit ›", 12, s)
    -- (wrapped when it doesn't fit beside Edit ›)
    local y1 = u:caption(x, w - edit_w - 8 * s, y + 2 * s, sum)
    local id = kind .. ":quality:edit"
    u:text(x + w, y + 8 * s, "Edit ›", { size = 12, color = u:hovered(id) and C.text or "F5C08A", align = 6 })
    u:hit(x + w - edit_w, y, edit_w, 18 * s, id, open)
    return math.max(y1, y + 20 * s)
end

-- Custom quality's own view (export-quality, photo-quality): the row, then each part, kept for the next one at once
local function custom_view(u, x, w, y, env, kind)
    local s = u.s
    local g = st(env, "gyroflow")
    local xk = kind == "video" and export_kind(env) or nil
    y = quality_part(u, x, w, y, env, kind, xk, true)
    local all = type(g.export_settings) == "table" and g.export_settings or {}
    local now = type(all[kind]) == "table" and all[kind] or {}
    if (now.quality or "displayed") ~= "displayed" then return y end
    y = u:heading(x, w, y + 6 * s, "Custom")
    y = u:caption(x, w, y - 4 * s, "Starts as it plays on this computer (Quality " .. (PLAYS[g.quality_step] or "Custom") .. "). Kept for the next "
        .. (kind == "photo" and "photo" or "export"))
    return custom_parts(u, x, w, y + 2 * s, env, kind, xk)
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


-- What a photo is saved as, for whose devices (the prototype's phFile): live or a still; sys apple, other or any
function M.file_caption(live, sys)
    if sys == "any" then
        return live and "No live format plays on both Apple's devices and Android, Windows. Pick Still, or one side"
            or "Ultra HDR JPEG (ISO gain map), the same file as for Android, Windows. Opens as a JPEG everywhere; HDR on Android 14 and later, iOS 18 and macOS 15 and later, Chrome and Edge 116 and later"
    elseif sys == "apple" then
        return live and "Live Photo: a HEIC and a .mov of the 3 s around it. Moves on iPhone and iPad from iOS 9, Mac from macOS 10.11 (Photos). Elsewhere: a still and a separate video"
            or "HEIC with a gain map. Opens on iPhone and iPad from iOS 11, Mac from macOS 10.13; HDR from iOS 17 and macOS 14, SDR before. Windows needs an extension to open it"
    end
    return live and "Motion Photo: an Ultra HDR JPEG with the 3 s inside. Moves in Google Photos (Android, web) and Samsung's Gallery; a still JPEG elsewhere, Windows included"
        or "Ultra HDR JPEG. Opens as a JPEG everywhere; HDR on Android 14 and later, Chrome and Edge 116 and later. Windows' Photos shows it in SDR"
end

-- Save photo: Still or Live (Apple's, or Android's and Windows' Motion Photo), framed or as on screen, its size and
-- quality; Save photo makes it (Alt+s's photo)
local function photo(u, x, w, y, env)
    local s = u.s
    local g = st(env, "gyroflow")
    local mac = env.platform == "darwin"
    local mode = g.live_photo or "no"
    local live = mode ~= "no"
    local sys = g.photo_system or (mac and "apple" or "other")
    local none = live and sys == "any"
    y = u:heading(x, w, y, "Kind")
    y = u:segmented(x, w, y, "photo:kind", { { "Still", "script-message-to gyroflow live-photo no" },
                                              { "Live", "script-message-to gyroflow live-photo " .. ((mac and sys == "apple") and "live" or "motion"), strike = none } },
                    live and 2 or 1)
    y = u:heading(x, w, y + 4 * s, "Compatibility")
    y = u:segmented(x, w, y, "photo:sys", { { "Apple", "script-message-to gyroflow photo-system apple", not mac },
                                             { "Android, Windows", "script-message-to gyroflow photo-system other" },
                                             { "Most devices", "script-message-to gyroflow photo-system any" }, fit = true },
                    sys == "apple" and 1 or sys == "other" and 2 or 3)
    y = u:caption(x, w, y, M.file_caption(live, sys), none and { color = AMBER } or nil)
    -- Framing: a frame over the video (the gyroflow plugin's crop mode). Not for a 360° clip: the 360 view is its
    -- frame (Anton 2026-12-14: "framing in photo mode works oddly there, better off altogether")
    local c = type(g.crop) == "table" and g.crop or {}
    if st(env, "view360").available == true then
        y = u:caption(x, w, y + 8 * s, "The photo is the 360° view as it shows: look around and zoom to frame it")
    else
        -- Framing: a frame over the video (the gyroflow plugin's crop mode)
        y = u:switch(x, w, y + 8 * s, "photo:frame", "Frame the photo", c.active == true, "script-message-to gyroflow crop toggle")
        if not c.active then
            y = u:caption(x, w, y, "The frame on screen, as it is. On: a frame over the video, to crop and turn it")
        else
            y = u:caption(x, w, y, c.camera and "A frame over the video. Drag, or two fingers on a trackpad: turn the camera. Wheel or pinch: zoom. "
                                           .. "Alt+drag or turning two fingers: the horizon. Enter saves, Esc ends framing"
                or "A frame over the video. Not stabilized: the picture itself moves and zooms. Drag to move it, wheel or pinch to zoom. "
                   .. "Enter saves, Esc ends framing")
            -- (#399: Anton 2026-12-14 chose this line for now; the preview denoised once framing stops is the real fix)
            if framing_denoised(g, env, c) then
                y = u:caption(x, w, y + 4 * s, "Denoised when saved, not while framing")
            end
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
                -- Where the camera's turned from the stabilization's
                local function turn(v, plus, minus)
                    if math.abs(v or 0) < 0.05 then return nil end
                    return string.format("%.1f° %s", math.abs(v), v > 0 and plus or minus)
                end
                local parts = {}
                for _, tt in ipairs({ turn(cam.yaw, "right", "left"), turn(cam.pitch, "down", "up") }) do parts[#parts + 1] = tt end
                y = u:caption(x, w, y + 4 * s, #parts > 0 and ("Turned " .. table.concat(parts, ", ")) or "Looking where the stabilization does")
            else
                local f = c.flat or { zoom = 0 }
                value("Zoom", string.format("%.0f %%", 100 * 2 ^ (f.zoom or 0)))
                y = u:slider(x, w, y + 14 * s, "photo:zoom", ((f.zoom or 0) + 1) / 4, function(p) set("zoom", p * 4 - 1) end, "Smaller", "Closer")
            end
            y = u:button(x, w, y + 8 * s, "photo:reset", "Back to the start", "script-message-to gyroflow crop-reset")
        end
    end
    y = quality_part(u, x, w, y + 8 * s, env, "photo")
    local ws = st(env, "workspace")
    y = u:caption(x, w, y + 4 * s, ws.project
        and "In this project it's kept as a photo link in _Stills/Generated: the Library's Share renders it with its own size and quality. Rendered now with these: Alt+Shift+s"
        or "With the clip's time and place (GPS). Into the stabilized folder beside the clip. These are kept for the next photo")
    -- Leaving: the frame over the video goes with the panel
    local function leave() if c.active then mp.commandv("script-message-to", "gyroflow", "crop", "no") end end
    return bar(u, x, w, y, { "photo:cancel", "Cancel", function() leave(); env.back() end },
               { "photo:save", "Save photo", function() mp.commandv("script-message-to", "gyroflow", "photo"); leave(); env.back() end,
                 { primary = not none, disabled = none } })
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
    y = u:caption(x + 24 * s, w - 24 * s, y, "At the frame on screen. Keys: [ and ]")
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
    y = quality_part(u, x, w, y + 4 * s, env, "video", kind)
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
    if view == "export-quality" then return custom_view(u, x, w, y, env, "video") end
    if view == "photo-quality" then return custom_view(u, x, w, y, env, "photo") end
    return y
end

return M
