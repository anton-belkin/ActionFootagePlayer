-- Simple's Advanced panels and Custom quality (the redesigned panel's fix round, 2026-12-12): under the block, only
-- that block's further settings, as the prototype's adv(k) has them (docs/design/simple-panel.md)
--
-- M.draw(u, x, w, y, what, env): what "stab", "lens", "color", "dn", "tele" or "quality"; env.state(name),
-- env.go(view) (a view opened over this one), env.look_title(d, look), env.subtitles(u, x, w, y) (the Subtitles block),
-- env.facts (simpleview's f)
local mp = require 'mp'
local ui = require 'ui'

local M = {}
local C = ui.C
local LINK = "F5C08A"
local AMBER = "0B9EF5"

local LEVEL_NOTES = { weak = "10 % cropped, smoothness 50 %", medium = "20 % cropped, smoothness 75 %", strong = "30 % cropped, smoothness 100 %" }
local RATIOS = { { "original", "Own" }, { "16:9", "16:9" }, { "4:3", "4:3" }, { "5:4", "5:4" }, { "1:1", "1:1" } }
local ORIENTS = { { "as-is", "As is" }, { "landscape", "Landscape" }, { "portrait", "Portrait" } }
local CORNERS = { { "top-left", "Top left" }, { "top-right", "Top right" }, { "bottom-left", "Bottom left" }, { "bottom-right", "Bottom right" } }
-- The telemetry lines the block doesn't hold (it has depth or height, in or out of water, exposure, speed)
-- (depth, height and altitude each a line of its own too: the block has them as one box; Anton 2026-12-14)
local MORE = { { "depth", "Depth" }, { "height", "Height (drone)" }, { "altitude", "Altitude" }, { "pressure", "Pressure" }, { "gps", "GPS" },
               { "temperature", "Sensor temperature" }, { "heartrate", "Heart rate" } }
local RES = { { "auto", "Auto" }, { "display", "Screen" }, { "1080", "1080p" }, { "720", "720p" }, { "video", "Video" } }
local DN = { off = "Off", light = "Light", full = "Full" }
local QN = { fastest = "Fastest", fast = "Custom", balanced = "Balanced", best = "Best" }

local function st(env, name) local t = env.state(name); return type(t) == "table" and t or {} end

-- A blue link (or its words dim when it has no action)
local function link(u, x, y, id, text, fn)
    local s = u.s
    u:text(x, y + 9 * s, text, { size = 12, color = u:hovered(id) and C.text or LINK })
    u:hit(x, y, ui.text_width(text, 12, s), 18 * s, id, fn)
    return y + 20 * s
end
-- A label and its value at the right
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

-- Stabilization: what the level does, Wide's edges; a Gyroflow project's own, or making one
local function stab(u, x, w, y, env)
    local s = u.s
    local g = st(env, "gyroflow")
    local project = g.kind == "project"
    if type(g.optical) == "table" then y = u:caption(x + 18 * s, w - 18 * s, y - 4 * s, "Motion measured from the picture has no gravity in it: no horizon to lock") end
    if project then
        local info = type(g.project_info) == "table" and g.project_info or {}
        y = u:heading(x, w, y + 6 * s, "In the Gyroflow project")
        y = u:caption(x, w, y - 4 * s, "The stabilization's settings come from the project: changed in Gyroflow")
        y = kv(u, x, w, y, "Smoothing", "its own")
        y = kv(u, x, w, y, "Horizon", (info.horizon or 0) > 0 and string.format("locked, %g %%", info.horizon) or "free")
        y = kv(u, x, w, y, "Frame", (info.width and info.height) and string.format("%d×%d", info.width, info.height) or "as the video")
        y = kv(u, x, w, y, "Projection", info.projection and tostring(info.projection):gsub("^%l", string.upper) or "Linear")
        return u:button(x, w, y + 4 * s, "adv:edit", "Edit in Gyroflow…", "script-binding gyroflow/edit")
    end
    if g.motion then
        y = u:caption(x + 18 * s, w - 18 * s, y - 2 * s, (g.view == "wide" and "No zoom: the edges show at times. " or "")
                      .. (LEVEL_NOTES[g.level] or ""))
    end
    -- The motion it's stabilized with: a switch where the clip has both (the same as Input data's, kept for the clip;
    -- Anton 2026-12-14), else the one it has, said
    if g.motion_both == true then
        y = u:heading(x, w, y + 8 * s, "Motion data")
        y = require('simpleview').motion_switch(u, x, w, y, { measured = g.motion_from == "picture" }, "adv:motion")
        y = u:caption(x, w, y - 2 * s, "Kept for this clip, its moments and exports")
    elseif g.motion then
        y = kv(u, x, w, y + 6 * s, "Motion data", type(g.optical) == "table" and "measured from the picture" or "the camera's gyro")
    end
    -- The motion from the picture, whatever else the clip has (its gyro, the camera's own stabilization): measured here,
    -- then chosen in Input data › Motion where the clip has both (Anton 2026-12-15: this is where it's looked for)
    if not (env.facts and env.facts.is360) then y = M.estimate(u, x, w, y, env) end
    y = u:heading(x, w, y + 8 * s, "Gyroflow")
    y = u:button(x, w, y, "adv:edit", g.motion and "Make a Gyroflow project…" or "Stabilize in Gyroflow…", "script-binding gyroflow/edit")
    y = u:caption(x, w, y, "Past the frame's edge: Quality › Custom… › Edge fill")
    return y
end

-- Estimate the motion from the picture (gyroflow's measure-motion, Ctrl+m): the button, or how far it is; a clip
-- measured before is measured again. It waits for the lens (Input data › Lens)
function M.estimate(u, x, w, y, env)
    local s = u.s
    local g = st(env, "gyroflow")
    local f = env.facts or {}
    local measured = type(g.optical) == "table" or g.motion_both == true
    y = u:heading(x, w, y + 8 * s, "Motion from the picture")
    if type(g.measuring) == "number" then
        y = u:caption(x, w, y, string.format("Measuring the motion… %d %%", math.floor(g.measuring * 100)))
        u:box(x, y, w, 6 * s, 3, C.line)
        u:box(x, y, math.max(6 * s, w * g.measuring), 6 * s, 3, C.accent)
        y = y + 12 * s
    else
        y = u:button(x, w, y, "adv:measure", measured and "Measure again" or "Estimate motion from the picture",
                     "script-binding gyroflow/measure-motion", { disabled = not f.lens })
    end
    local what = not f.lens and "Waits for the lens"
        or (g.motion and not measured) and "Plays with it once measured, the gyro kept to go back to"
        or (f.in_camera and not g.motion) and "Steadied again from the picture, over the camera's own"
        or "Optical flow: the camera's turns measured in the video itself. Once per clip, kept beside it"
    y = u:caption(x, w, y, what)
    return link(u, x, y - 2 * s, "adv:to-motion", f.lens and "Input data › Motion" or "Input data › Lens",
                function() env.go(f.lens and "inmotion" or "inlens") end)
end

-- Lens & frame: the frame's aspect and orientation; the lens profile is Input data's
local function lens(u, x, w, y, env)
    local s = u.s
    local g = st(env, "gyroflow")
    local f = env.facts
    local off = not f.master or not f.on.lens
    y = u:heading(x, w, y + 6 * s, "Frame")
    y = kv(u, x, w, y, "Aspect ratio")
    y = seg(u, x, w, y, "adv:aspect", RATIOS, g.aspect or "original", "script-message-to gyroflow aspect ", off)
    y = kv(u, x, w, y, "Orientation")
    y = seg(u, x, w, y, "adv:orient", ORIENTS, g.orientation or "as-is", "script-message-to gyroflow orientation ", off or g.aspect == "1:1")
    -- The lens: the one the clip plays with, and a lens tried on this clip alone saved for its whole mode ("Save for
    -- this mode", the expert lens dialog's "Use for the mode" before #410; Anton 2026-12-15)
    local l = type(g.lens) == "table" and g.lens or {}
    if (l.lens or "") ~= "" and l.lens ~= "in the file" then
        y = u:heading(x, w, y + 8 * s, "Lens")
        y = u:caption(x, w, y - 4 * s, (tostring(l.lens):gsub("_", " "):gsub(", for this clip only$", "")), { color = C.text })
        if l.from == "clip" then
            y = u:caption(x, w, y - 4 * s, "Tried on this clip only: the other clips of its mode keep theirs")
            y = u:button(x, w, y, "adv:lens-save-mode", "Save for this mode", "script-message-to gyroflow lens-use promote -", { primary = true })
        elseif l.from == "own" then
            y = u:caption(x, w, y - 4 * s, "Saved for every clip of " .. tostring(l.mode_key or "this mode"))
        end
    end
    u:text(x, y + 9 * s, "The lens profile itself:", { size = 12, color = C.dim })
    return link(u, x + ui.text_width("The lens profile itself:", 12, s) + 6 * s, y, "adv:to-lens", "Input data › Lens", function() env.go("inlens") end)
end

-- Colour: a log clip's look (and its Dolby Vision trims), the default for log clips; a plain clip's underwater colour
local frame_open = false
local function color(u, x, w, y, env)
    local s = u.s
    local d, c = st(env, "dlogm"), st(env, "uwcolor")
    local f = env.facts
    local off = not f.master or not f.on.color
    if f.log or f.hdr then
        y = u:heading(x, w, y + 6 * s, "Look")
        local rows = {}
        for _, look in ipairs(d.looks or {}) do
            rows[#rows + 1] = { kind = look, label = env.look_title(d, look), cmd = "script-message-to dlogm look " .. look }
        end
        if d.log then rows[#rows + 1] = { kind = "off", label = "As recorded, log", cmd = "script-binding dlogm/off" } end
        y = u:select(x, w, y, "adv:look", rows, d.look)
        if d.log and d.maker == "" then
            y = u:caption(x, w, y + 2 * s, d.curve == "dlogm" and "DJI's LUT isn't downloaded" or "No maker's LUT for this curve yet", { color = AMBER })
        end
        -- What the look playing is (the expert Output tab's notes, Anton 2026-12-14)
        local note = env.look_note and env.look_note(d, d.look)
        if note then y = u:caption(x, w, y + 2 * s, note) end
        y = u:caption(x, w, y + 2 * s, "Each screen kind keeps its own: HDR screens start in HDR")
        if (d.look == "dv" or d.look == "dvsdr") and not d.dv_own and d.dv_trims then
            y = u:button(x, w, y + 2 * s, "adv:dv", "Dolby Vision trims…", function() env.go("dv") end)
        end
        -- (an HDR clip's too: they open in the same looks; the expert Output tab had it for them, Anton 2026-12-14)
        y = u:heading(x, w, y + 8 * s, "Default")
        y = u:button(x, w, y, "adv:remember", "Set as default for log and HDR clips", "script-message-to dlogm remember")
        y = u:caption(x, w, y, "Log and HDR clips then open in the looks picked now: one for HDR screens, one for SDR")
        return y
    end
    -- A plain clip: the underwater colour's strength, brighter highlights, what it measured in this frame
    local on = c.uw == true
    y = u:heading(x, w, y + 6 * s, "Underwater colour")
    local strength = c.uw_strength or 1
    y = kv(u, x, w, y, "Strength", string.format("%d %%", math.floor(strength * 100 + 0.5)))
    y = u:slider(x, w, y - 4 * s, "adv:uw-strength", strength, function(p)
        mp.commandv("script-message-to", "dlogm", "uw-set", "uw_strength", string.format("%.2f", p))
    end, "Camera's colour", "Corrected", off or not on)
    y = u:switch(x, w, y + 6 * s, "adv:uw-hl", "Brighter highlights", c.uw_highlights == true, "script-message-to dlogm uw-set uw_highlights toggle",
                 nil, off or not on)
    local t = c.stats
    if c.active and type(t) == "table" and t.under_water then
        local id = "adv:frame"
        u:text(x, y + 9 * s, (frame_open and "▾ " or "▸ ") .. "Analysis of this frame", { size = 12, color = u:hovered(id) and C.text or C.label })
        u:hit(x, y, w, 20 * s, id, function() frame_open = not frame_open end)
        y = y + 22 * s
        if frame_open then
            local function pct(v) return string.format("%d %%", math.floor((v or 0) * 100 + 0.5)) end
            y = kv(u, x + 12 * s, w - 12 * s, y, "Under water", t.under_water >= 0.995 and "yes" or t.under_water <= 0.005 and "no" or pct(t.under_water))
            y = kv(u, x + 12 * s, w - 12 * s, y, "Smooth water", pct(t.water) .. " of the frame")
            if t.water_hue then y = kv(u, x + 12 * s, w - 12 * s, y, "Water hue", string.format("%d° → %d°", t.water_hue, t.water_hue_after or t.water_hue)) end
            -- (the rest of the expert Underwater colour tab's figures, Anton 2026-12-14)
            local function signed(v, n) return v and string.format("%+." .. (n or 2) .. "f", v) or "–" end
            if t.water_hue then y = kv(u, x + 12 * s, w - 12 * s, y, "Water purple (Oklab a)", signed(t.water_a, 3) .. " → " .. signed(t.water_a_after, 3)) end
            y = kv(u, x + 12 * s, w - 12 * s, y, "Green leaking into red", pct(t.leak) .. " taken out")
            y = kv(u, x + 12 * s, w - 12 * s, y, "Red (log R/G)", signed(t.red))
            y = kv(u, x + 12 * s, w - 12 * s, y, "Blue (log B/G)", signed(t.blue) .. ((t.blue_water or 0) > 0 and (" " .. signed(t.blue_water) .. " green water") or ""))
            y = kv(u, x + 12 * s, w - 12 * s, y, "Lightness", string.format("%+.1f stops", t.lift or 0))
            local a = type(t.applied) == "table" and t.applied or {}
            y = u:caption(x + 12 * s, w - 12 * s, y + 2 * s, string.format("This frame's median is %.2f of SDR white. What plays eases to these over a "
                .. "second (now red %s, blue %s, leak %s, %s stops). Measured in %d ms", t.median or 0, signed(a.red), signed(a.blue), pct(a.leak),
                signed(a.lift), t.ms or 0))
        end
    end
    return y
end

-- Denoise: how much, which is Quality's for this computer
local function dn(u, x, w, y, env)
    local s = u.s
    local g = st(env, "gyroflow")
    y = u:caption(x + 18 * s, w - 18 * s, y - 4 * s, "Strong: no grain kept, more frames taken in, dark specks out and the flat areas smoothed")
    y = u:heading(x, w, y + 6 * s, "How much")
    y = kv(u, x, w, y, "Temporal denoise", DN[tostring(g.temporal_denoise or "light")] or tostring(g.temporal_denoise))
    local text = "Set by Quality (" .. (QN[g.quality_step or ""] or "Custom") .. ") for this computer"
    y = u:caption(x, w, y - 4 * s, text)
    return link(u, x, y - 2 * s, "adv:to-quality", "Quality settings ›", function() env.go("quality") end)
end

-- Telemetry: the lines this clip has beyond the block's, where they show, the units; the clip's subtitles
local function tele(u, x, w, y, env)
    local s = u.s
    local t = st(env, "dji_telemetry")
    local f = env.facts
    local off = not f.master or not f.on.tele or not f.telemetry
    local has = type(t.has) == "table" and t.has or {}
    local shown = type(t.shown) == "table" and t.shown or {}
    local any = false
    for _, m in ipairs(MORE) do
        if has[m[1]] then
            any = true
            y = u:checkbox(x + 18 * s, w - 18 * s, y, "adv:field:" .. m[1], m[2], shown[m[1]] == true,
                           "script-message-to dji_telemetry field " .. m[1] .. " " .. (shown[m[1]] and "no" or "yes"), off)
        end
    end
    if f.telemetry then
        y = u:heading(x, w, y + 6 * s, "Position")
        local half = (w - 8 * s) / 2
        for i, c in ipairs(CORNERS) do
            local cx, cy = x + ((i - 1) % 2) * (half + 8 * s), y + math.floor((i - 1) / 2) * 26 * s
            u:radio(cx, half, cy, "adv:corner:" .. c[1], c[2], t.position == c[1], "script-message-to dji_telemetry position " .. c[1])
        end
        y = y + 54 * s
        y = u:heading(x, w, y + 4 * s, "Units")
        y = seg(u, x, w, y, "adv:units", { { "metric", "Metric" }, { "imperial", "Imperial" } }, t.units == "imperial" and "imperial" or "metric",
                "script-message-to dji_telemetry units ")
        y = u:button(x, w, y + 6 * s, "adv:tele-remember", "Set as default for new clips", "script-message-to dji_telemetry remember")
        y = u:caption(x, w, y, "Lines, position and units. Clips without their own telemetry settings open with them")
    elseif not any then
        y = u:caption(x, w, y, "No telemetry in this clip")
    end
    return env.subtitles(u, x, w, y + 8 * s)
end

-- Custom quality: what each step sets, one by one, for this computer
local function quality(u, x, w, y, env)
    local s = u.s
    local g = st(env, "gyroflow")
    local function q(key, v) return "script-message-to gyroflow quality " .. key .. " " .. v end
    y = u:heading(x, w, y + 6 * s, "Custom")
    y = u:caption(x, w, y - 4 * s, "Kept for this computer. Changing any of these makes Quality Custom")
    local rows = {}
    for _, r in ipairs(RES) do rows[#rows + 1] = { kind = r[1], label = r[2], cmd = q("resolution", r[1]) } end
    y = u:select_row(x, w, y + 2 * s, "adv:q-res", "Playback resolution", rows, tostring(g.resolution or "auto"))
    y = kv(u, x, w, y + 2 * s, "Temporal denoise")
    y = seg(u, x, w, y, "adv:q-dn", { { "off", "Off" }, { "light", "Light" }, { "full", "Full" } }, tostring(g.temporal_denoise or "light"),
            "script-message-to gyroflow quality temporal_denoise ")
    y = u:caption(x, w, y, "Full: 5 frames on each side. Light: 3, a quarter lighter on the GPU. Off: none on this computer")
    local edges = {}
    for _, e in ipairs({ { "sphere", "Trail by direction" }, { "smooth", "Frame's edge spread out" }, { "off", "Background color" } }) do
        edges[#edges + 1] = { kind = e[1], label = e[2], cmd = "script-message-to gyroflow edges " .. e[1] }
    end
    y = u:select_row(x, w, y + 4 * s, "adv:q-edges", "Edge fill", edges, g.edges, { field = math.floor(w * 0.6) })
    -- The edge fill alone is the clip's until kept: this computer's default from here, the transform left as it is (the
    -- expert Performance & Quality tab's, Anton 2026-12-14)
    y = u:button(x, w, y + 2 * s, "adv:q-remember", "Set edge fill as default", "script-message-to gyroflow remember-quality")
    local allowed = g.chromatic_skip ~= true
    y = u:switch(x, w, y + 4 * s, "adv:q-ca", "Allow chromatic aberration removal", allowed,
                 "script-message-to gyroflow quality chromatic_skip " .. (allowed and "yes" or "no"))
    local uw = g.underwater == "yes" or (g.underwater == "auto" and g.water == true)
    y = u:caption(x, w, y - 2 * s, not allowed and "Off on this computer, for smooth playback: exports and photos still have it"
        or (uw and g.chromatic == true) and "Active: the water's colour fringes are taken out"
        or uw and "Allowed: Lens & frame's switch turns it on"
        or "Allowed: there's none above water", not allowed and { color = AMBER } or nil)
    return u:switch(x, w, y, "adv:q-ask", "Pause and ask when it can't keep up", g.ask_when_slow ~= false,
                    "script-message-to gyroflow quality ask_when_slow " .. (g.ask_when_slow == false and "yes" or "no"))
end

-- Advanced 360° settings (a 360° clip's 360° view): what the view follows
-- and how sure it is, the projection, the field of view, the horizon, where it looks; then the flat video recorded from
-- the view as it plays (the view360 plugin's recording, docs/design/360-reframe.md): Record / Stop, the takes, Undo and
-- Clear, playing it, how it's tidied, its frame. The file itself comes from Export… on Home, its size from its Quality
local FOLLOWS = { { "travel", "Way" }, { "camera", "Camera" }, { "north", "North" }, { "world", "World" } }
local PROJ360 = { { { "auto", "Auto" }, { "rectilinear", "Rectilinear" } }, { { "stereographic", "Stereographic" }, { "planet", "Little planet" } } }
local PROJ_NOTES = { auto = "Straight lines up to 100°, the whole sphere from 160°",
                     rectilinear = "Straight lines, stretched past about 110°",
                     stereographic = "Shapes kept, nearly the whole sphere",
                     planet = "Looking down, the way ahead at the top" }
-- What it follows, said in full: where the way, north or the world come from, and how sure it is now
local function follows_text(v)
    local modes = type(v.modes) == "table" and v.modes or nil
    local m = modes and type(modes[v.heading]) == "table" and modes[v.heading] or {}
    local now = tonumber(v.heading_confidence)
    local function pct(c) return string.format("%d %%", math.floor((tonumber(c) or 0) * 100 + 0.5)) end
    if v.heading == "travel" then
        local text = "The GPS course" .. (m.sigma and string.format(", ±%.1f°", m.sigma) or "") .. "; held while standing"
        if now then text = text .. (now < 0.05 and " (standing, or no GPS fix, now)" or ("; sure now: " .. pct(now))) end
        return text
    elseif v.heading == "camera" then
        return "Where the camera points, smoothed"
    elseif v.heading == "north" then
        local text = m.source == "gps" and "True north, from the GPS track" or "Magnetic north, by the camera's compass"
        if m.source ~= "gps" and m.against_gps then text = text .. string.format(" (%.0f° from the GPS's true north)", m.against_gps) end
        return now and (text .. "; sure now: " .. pct(now)) or text
    end
    local wm = modes and type(modes.world) == "table" and modes.world or {}
    local text = "Where the camera first looked"
    if wm.held_by == "north" or wm.held_by == "gps" then
        return text .. ", held by " .. (wm.held_by == "north" and "the compass" or "GPS")
    end
    return modes and (text .. "; drifts slowly (no compass or GPS)") or text
end
local CLEAR_SECONDS = 4
local clear_asked = nil
-- The mouse's part of Advanced 360° open (folded at first, kept as it's left while the player runs)
local look_open = false
function M.set_look(open) look_open = open end
local function clock(t)
    t = math.max(0, tonumber(t) or 0)
    return string.format("%d:%02d", math.floor(t / 60), math.floor(t % 60))
end
local function reframe(u, x, w, y, env)
    local s = u.s
    local v = st(env, "view360")
    local f = env.facts
    local off = not f.master or not f.on.lens
    local r = type(v.recording) == "table" and v.recording or {}

    -- What the view follows and how sure it is (Camera's says no more than the block's), what this clip can't follow
    -- (Anton 2026-12-13: "too much text in the 360 panel": each said once, short)
    local modes = type(v.modes) == "table" and v.modes or nil
    if f.stamped then
        if v.heading ~= "camera" then y = u:caption(x, w, y + 2 * s, follows_text(v)) end
        if not modes then
            y = u:caption(x, w, y, "Reading the clip's GPS and compass…")
        else
            -- (one line, each reason's first clause)
            local missing = {}
            for _, h in ipairs(FOLLOWS) do
                local mm = modes[h[1]]
                if type(mm) == "table" and mm.available ~= true then
                    local why = tostring(mm.why or "not in this clip"):gsub(" %(.*$", ""):gsub(", and .*$", "")
                    missing[#missing + 1] = h[2] .. ": " .. why
                end
            end
            if #missing > 0 then y = u:caption(x, w, y, table.concat(missing, ". ")) end
        end
    end

    -- The projection (two rows of two)
    y = kv(u, x, w, y + 8 * s, "Projection")
    for row = 1, 2 do
        y = seg(u, x, w, y - (row == 1 and 4 or 0) * s, "adv:p360:" .. row, PROJ360[row], v.projection,
                "script-message-to view360 view360-projection ", off) + 2 * s
    end
    y = u:caption(x, w, y, PROJ_NOTES[v.projection] or "")

    -- What the mouse and the trackpad do on the view, folded (Anton: "what can be done with the mouse is shown as
    -- sliders: make that part collapsible, folded by default, the keys listed inside"): the gestures and the keys,
    -- then the field of view, the horizon and looking ahead again as sliders and a button, for those without them
    y = y + 8 * s
    local id, hh = "adv:look", 30 * s
    if u:hovered(id) then u:box(x - 6 * s, y, w + 12 * s, hh, 6, C.card) end
    local fov, roll = tonumber(v.fov) or 100, tonumber(v.roll) or 0
    u:text(x, y + hh / 2, "Mouse, trackpad and keys", { size = 13, bold = true })
    u:text(x + w - 18 * s, y + hh / 2, string.format("%.0f°", fov) .. (math.abs(roll) >= 0.05 and string.format(" · %.1f°", roll) or ""),
           { size = 12, align = 6, color = C.dim })
    u:chevron(x + w - 6 * s, y + hh / 2, look_open, C.dim)
    u:hit(x - 6 * s, y, w + 12 * s, hh, id, function() look_open = not look_open end)
    y = y + hh
    if look_open then
        local key = env.key or function() end
        local function row(what, does)
            u:text(x, y + 9 * s, what, { size = 12, color = C.label })
            u:text(x + w, y + 9 * s, does, { size = 12, color = C.dim, align = 6 })
            y = y + 20 * s
        end
        row("Drag · two fingers", "look around")
        row("Wheel · pinch", "zoom")
        row("Alt+drag · turn two fingers", "horizon")
        row("Double click", "look ahead")
        for _, k in ipairs({ { "script-binding view360/projection", "Alt+p", "next projection" },
                             { "script-binding view360/heading", "Alt+h", "next to follow" },
                             { "script-binding view360/record", "Alt+r", "record or stop" },
                             { "script-binding view360/toggle", "Alt+v", "360° view on or off" } }) do
            row(key(k[1]) or k[2], k[3])
        end
        local fmin, fmax = tonumber(v.fov_min) or 20, tonumber(v.fov_max) or 300
        y = kv(u, x, w, y + 6 * s, "Field of view", string.format("%.0f°", fov))
        y = u:slider(x, w, y - 4 * s, "adv:fov", math.log(fov / fmin) / math.log(fmax / fmin), function(p)
            mp.commandv("script-message-to", "view360", "view360-set", "fov", string.format("%.2f", fmin * (fmax / fmin) ^ p))
        end, "Closer", "Wider", off)
        y = kv(u, x, w, y + 6 * s, "Horizon", string.format("%.1f°", roll))
        y = u:slider(x, w, y - 4 * s, "adv:roll", math.max(0, math.min(1, (roll + 45) / 90)), function(p)
            mp.commandv("script-message-to", "view360", "view360-set", "roll", string.format("%.1f", p * 90 - 45))
        end, "−45°", "45°", off)
        y = u:button(x, w, y + 6 * s, "adv:look-ahead", "Look ahead again", "script-message-to view360 view360-reset", { disabled = off })
    end
    y = y + 4 * s

    -- The card: Record a flat video
    local at = y + 8 * s
    local ix, iw = x + 10 * s, w - 20 * s
    y = u:heading(ix, iw, at + 8 * s, "Record a flat video")
    y = u:caption(ix, iw, y - 4 * s, "Your turns as it plays become a flat video's camera")
    if r.taking then
        y = u:button(ix, iw, y + 2 * s, "adv:record", "■  Stop · " .. clock(r.seconds), "script-message-to view360 view360-record stop", { primary = true })
    else
        y = u:button(ix, iw, y + 2 * s, "adv:record", "●  Record", "script-message-to view360 view360-record start",
                     { primary = r.can == true and not off, disabled = r.can ~= true or off })
    end
    if r.can ~= true and r.why then y = u:caption(ix, iw, y, "Can't record here: " .. tostring(r.why), { color = AMBER }) end
    local parts = tonumber(r.parts) or 0
    if parts > 0 then
        local spans = {}
        for _, sp in ipairs(type(r.spans) == "table" and r.spans or {}) do spans[#spans + 1] = clock(sp[1]) .. "–" .. clock(sp[2]) end
        local listed = #spans > 3 and (spans[1] .. ", " .. spans[2] .. " … " .. spans[#spans]) or table.concat(spans, ", ")
        y = u:caption(ix, iw, y, string.format("Recorded %s · %d part%s", listed, parts, parts == 1 and "" or "s"), { color = C.text })
        local half = (iw - 8 * s) / 2
        local asking = clear_asked and mp.get_time() < clear_asked + CLEAR_SECONDS
        u:button(ix, half, y, "adv:undo", "Undo the last take", "script-message-to view360 view360-undo", { disabled = (tonumber(r.undo) or 0) == 0 or r.taking })
        y = u:button(ix + half + 8 * s, half, y, "adv:clear", asking and "Sure? Click again" or "Clear the recording", function()
            if clear_asked and mp.get_time() < clear_asked + CLEAR_SECONDS then
                clear_asked = nil
                mp.commandv("script-message-to", "view360", "view360-clear")
            else
                clear_asked = mp.get_time()
                if env.tick then env.tick(CLEAR_SECONDS + 0.05) end
            end
        end, { disabled = r.taking })
        y = u:switch(ix, iw, y + 4 * s, "adv:rec-play", "Play the recording", r.playing == true, "script-message-to view360 view360-play-recording toggle", nil, r.taking)
        local FOLLOWS = { travel = "the way", camera = "the camera", north = "north", world = "the world" }
        y = u:caption(ix, iw, y - 2 * s, r.playing and "The recorded turns play; a drag takes the view back"
            or ("Relative to what the view follows: " .. (FOLLOWS[r.follows or v.heading] or "the view")))
        local tidy = type(r.tidy) == "table" and r.tidy or {}
        local smooth = tidy.turns ~= nil and tidy.turns ~= "off"
        y = u:switch(ix, iw, y, "adv:rec-smooth", "Smooth the turns", smooth, "script-message-to view360 view360-tidy turns toggle", nil, r.taking)
        if smooth then
            y = seg(u, ix, iw, y, "adv:rec-strength", { { "light", "Light" }, { "medium", "Medium" }, { "strong", "Strong" } }, tidy.turns,
                    "script-message-to view360 view360-tidy turns ", r.taking) + 2 * s
        end
        y = u:switch(ix, iw, y, "adv:rec-level", "Level the horizon", tidy.level == true, "script-message-to view360 view360-tidy level toggle", nil, r.taking)
        y = u:switch(ix, iw, y, "adv:rec-hold", "Hold on what's in the middle", tidy.picture == true, "script-message-to view360 view360-tidy picture toggle", nil, r.taking)
        if r.measuring then
            y = u:caption(ix, iw, y - 2 * s, string.format("Measuring… %d %%. The smoothed turns play meanwhile", tonumber(r.measuring) or 0))
        elseif r.tidying then
            y = u:caption(ix, iw, y - 2 * s, "Tidying the recording…")
        end
    end
    y = kv(u, ix, iw, y + 4 * s, "Frame")
    y = seg(u, ix, iw, y - 4 * s, "adv:rec-frame", { { "16:9", "16:9" }, { "9:16", "9:16" }, { "1:1", "1:1" } }, r.frame or "16:9",
            "script-message-to view360 view360-frame ")
    u:box(x, at, w, y - at + 8 * s, 8, C.card, { fill = false, border = 1 * s, border_color = C.line })
    return u:caption(x, w, y + 16 * s, "The file: Export… on Home")
end

local DRAW = { stab = stab, lens = lens, color = color, dn = dn, tele = tele, quality = quality, reframe = reframe }
function M.draw(u, x, w, y, what, env)
    local fn = DRAW[what]
    return fn and fn(u, x, w, y, env) or y
end

return M
