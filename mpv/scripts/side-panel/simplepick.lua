-- Simple's pickers (the redesigned panel, part 2): Under water, Lens, Motion, Orientation and Colour profile, each a
-- view opened over Home from Input data's Change. A choice is previewed on the video at once; Apply keeps it, Cancel
-- and ‹ Home put back what was there (prototype of 2026-12-11, docs/design/simple-panel.md)
--
-- M.new(env): env.state(name), env.curves ({ id, name } of the log curves), env.curve_name(id), env.back() (the view
-- closed), env.model (simple.lua), env.measure_key
local mp = require 'mp'
local ui = require 'ui'

local M = {}
local C = ui.C
local AMBER = "0B9EF5"
local GREEN_BG, GREEN_FG = "273B1F", "8AD16F"

M.TITLES = { inwater = "Under water?", inlens = "Lens profile", inmotion = "Motion data", inturn = "Recorded orientation",
             incurve = "Colour profile" }
M.TURNS = { { 0, "As recorded" }, { 90, "90° ↻" }, { 180, "180°" }, { 270, "90° ↺" } }


-- A pill at a row's right end: returns its left
local function pill(u, right, cy, text, green)
    local s = u.s
    local w = ui.text_width(text, 11, s) + 12 * s
    u:box(right - w, cy - 9 * s, w, 18 * s, 5, green and GREEN_BG or C.field)
    u:text(right - w / 2, cy, text, { align = 5, size = 11, color = green and GREEN_FG or C.label })
    return right - w
end

function M.new(env)
    local p = {}
    -- pv: the choice previewed ({ view, value, was }); nil: nothing tried
    local pv = nil
    local function st(name) local t = env.state(name); return type(t) == "table" and t or {} end

    -- What each view previews with, puts back and keeps
    local DO = {
        inwater = { try = function(v) mp.commandv("script-message-to", "gyroflow", "underwater", v) end,
                    keep = function(v) mp.commandv("script-message-to", "workspace", "input-keep", "underwater", v) end },
        inturn = { try = function(v) mp.commandv("script-message-to", "gyroflow", "rotate", tostring(v)) end },
        incurve = { try = function(v) mp.commandv("script-message-to", "dlogm", "curve", v) end },
    }
    -- The lens picked (Anton 2026-12-15): only selected, nothing runs until Preview ({ how, what, name }); nil: none
    local sel = nil
    local function lens_preview()
        local t = st("gyroflow").lens_preview
        return type(t) == "table" and t.path == mp.get_property("path") and t or nil
    end
    local function try(view, value, was)
        if pv and pv.view == view and pv.value == value then return end
        if not pv then pv = { view = view, was = was } end
        pv.value = value
        if value == pv.was then pv = nil end
        DO[view].try(value)
    end
    -- Cancel (and ‹ Home): what was there put back
    function p.cancel()
        -- The lens: what's previewed put back, the one picked let go
        if sel or lens_preview() then
            sel = nil
            if lens_preview() then mp.commandv("script-message-to", "gyroflow", "lens-cancel") end
        end
        if not pv then return end
        local d = DO[pv.view]
        if d.back then d.back(pv.value) elseif pv.was ~= nil then d.try(pv.was) end
        pv = nil
    end
    local function apply()
        if not pv then return end
        local d = DO[pv.view]
        if d.keep then d.keep(pv.value) end
        pv = nil
        env.back()
    end
    -- The view opened: nothing tried yet (its data asked for: the lenses)
    function p.opened(view)
        pv, sel = nil, nil
        if view == "inlens" then mp.commandv("script-message-to", "gyroflow", "lens-dialog") end
    end

    -- A radio row: its mark, its words, a note under them, a pill at its right
    local function row(u, x, w, y, id, label, on, fn, o)
        o = o or {}
        local s = u.s
        local h = (o.note and 40 or 28) * s
        if not o.disabled and u:hovered(id) then u:box(x - 6 * s, y, w + 12 * s, h - 2 * s, 6, C.hover) end
        local cy = y + 14 * s
        local col = o.disabled and C.dim or C.text
        u:shape(ui.circle_path(x + 7 * s, cy, 7 * s), on and C.accent or C.dim, { fill = on, border = 1.5 * s, border_color = on and C.accent or C.dim })
        if on then u:shape(ui.circle_path(x + 7 * s, cy, 3 * s), C.knob) end
        local right = x + w
        if o.pill then right = pill(u, right, cy, o.pill, o.green) - 6 * s end
        local text = label
        while #text > 4 and ui.text_width(text, 13, s) > right - (x + 24 * s) do text = text:sub(1, -6):gsub("[\194-\244][\128-\191]*$", "") .. "…" end
        u:text(x + 24 * s, cy, text, { size = 13, color = col })
        if o.strike then u:box(x + 24 * s, cy, ui.text_width(text, 13, s), 1 * s, 0, C.dim) end
        if o.note then u:text(x + 24 * s, cy + 17 * s, o.note, { size = 11, color = C.dim }) end
        if not o.disabled then u:hit(x - 6 * s, y, w + 12 * s, h - 2 * s, id, fn) end
        return y + h
    end
    local function preview_caption(u, x, w, y, view, idle)
        if pv and pv.view == view then return u:caption(x, w, y + 4 * u.s, "Previewing on the video, not applied yet", { color = AMBER }) end
        return u:caption(x, w, y + 4 * u.s, idle)
    end
    -- Cancel · Apply at the end
    local function bar(u, x, w, y, view)
        local s = u.s
        y = y + 10 * s
        u:box(x, y, w, 1 * s, 0, C.divider)
        local half = (w - 8 * s) / 2
        u:button(x, half, y + 10 * s, "pick:cancel", "Cancel", function() p.cancel(); env.back() end)
        local can = pv and pv.view == view
        return u:button(x + half + 8 * s, half, y + 10 * s, "pick:apply", "Apply", apply, { primary = can, disabled = not can })
    end

    -- Under water? Auto (where the camera senses water), Yes, No; the folder's answer under them
    local function water(u, x, w, y, f)
        local s = u.s
        local now = f.own or f.folder or f.camera_answer
        local shown = (pv and pv.view == "inwater") and pv.value or now
        y = u:heading(x, w, y, "Under water?")
        if env.model.auto_offered(f) then
            y = row(u, x, w, y, "pick:water:auto", "Auto", shown == "auto", function() try("inwater", "auto", now or "auto") end,
                    { note = "The camera senses it: " .. (env.model.flat(f) and "under water" or "above water") .. " in this clip" })
        end
        y = row(u, x, w, y, "pick:water:yes", "Yes", shown == "yes", function() try("inwater", "yes", now or "auto") end,
                { note = "Under water, behind a flat port" })
        y = row(u, x, w, y, "pick:water:no", "No", shown == "no", function() try("inwater", "no", now or "auto") end, { note = "Above water" })
        y = preview_caption(u, x, w, y, "inwater", "Colour, lens and chromatic aberration follow this answer")
        if f.own and f.own ~= "auto" and f.own ~= f.folder then
            y = u:button(x, w, y + 4 * s, "simple:folder-set", "Same for the whole folder",
                         function() mp.commandv("script-message-to", "workspace", "folder-set", "underwater", f.own) end)
        elseif f.folder then
            y = u:button(x, w, y + 4 * s, "simple:folder-forget", "Forget for the folder",
                         function() mp.commandv("script-message-to", "workspace", "folder-set", "underwater", "forget") end)
        end
        -- The camera's answer, kept on this computer: its clips that answer nothing themselves aren't asked again
        if f.camera and f.own and f.own ~= "auto" and f.own ~= f.camera_answer then
            y = u:button(x, w, y + 4 * s, "simple:camera-set", "Same for every clip of this camera",
                         function() mp.commandv("script-message-to", "gyroflow", "camera-set", "underwater", f.own) end)
        elseif f.camera and f.camera_answer then
            y = u:button(x, w, y + 4 * s, "simple:camera-forget", "Forget for this camera",
                         function() mp.commandv("script-message-to", "gyroflow", "camera-set", "underwater", "forget") end)
        end
        if f.camera then y = u:caption(x, w, y, "This camera: " .. f.camera) end
        return bar(u, x, w, y, "inwater")
    end

    -- How the camera was held: the picture and its horizon turned upright first
    local function turn(u, x, w, y)
        local now = tonumber(st("gyroflow").rotation) or 0
        local shown = (pv and pv.view == "inturn") and pv.value or now
        local was = (pv and pv.view == "inturn") and pv.was or now
        y = u:heading(x, w, y, "How the camera was held")
        for _, t in ipairs(M.TURNS) do
            y = row(u, x, w, y, "pick:turn:" .. t[1], t[2], shown == t[1], function() try("inturn", t[1], was) end,
                    { pill = was == t[1] and "In use" or nil, green = true })
        end
        y = preview_caption(u, x, w, y, "inturn", "For a clip recorded with the camera on its side: the picture and its horizon are turned "
            .. "upright first. The frame's own orientation is in Lens & frame")
        return bar(u, x, w, y, "inturn")
    end

    -- The clip's log curve: the clip's own, or one given by hand
    local function curve(u, x, w, y)
        local d = st("dlogm")
        local rec = d.recorded or ""
        local now = (d.curve == rec or d.curve == "uw" or (d.curve or "") == "") and "auto" or d.curve
        local shown = (pv and pv.view == "incurve") and pv.value or now
        local was = (pv and pv.view == "incurve") and pv.was or now
        y = u:heading(x, w, y, "The clip's log curve")
        y = row(u, x, w, y, "pick:curve:auto", rec ~= "" and ("From the clip: " .. (env.curve_name(rec) or rec)) or "From the clip: not log",
                shown == "auto", function() try("incurve", "auto", was) end)
        for _, c in ipairs(env.curves) do
            if c[1] ~= rec then
                y = row(u, x, w, y, "pick:curve:" .. c[1], c[2], shown == c[1], function() try("incurve", c[1], was) end)
            end
        end
        y = preview_caption(u, x, w, y, "incurve", "For a clip whose camera didn't say it's log: the colour is then converted from this curve")
        return bar(u, x, w, y, "incurve")
    end

    -- The lens (Anton 2026-12-15): what's in use on top, said as it is; Find and Estimate; the profiles, a row clicked
    -- only selects it; Preview plays the clip with it (the next 10 s from the playhead, or the whole clip: its motion
    -- measured with it where it's measured from the picture; with a gyro it just plays so); Apply for this clip, Save for
    -- this mode, or Cancel (what was in use put back), there as long as a choice is pending, the list on screen throughout
    local last = nil
    local function lens(u, x, w, y, f)
        local s = u.s
        local g = st("gyroflow")
        local d = type(g.lenses) == "table" and g.lenses or nil
        -- Read again as it plays again (measure.lua): the list as it was meanwhile, not "Reading…"
        if d and d.path == mp.get_property("path") then last = d elseif last and last.path == mp.get_property("path") then d = last end
        local job = type(g.lens_job) == "table" and g.lens_job or nil
        local running = job and job.state ~= "done" and job.state ~= "failed" and job.state ~= "stopped"
        local pvw = lens_preview()
        local measuring = type(g.measuring) == "number"
        local busy = running or measuring or (pvw and (pvw.state == "measuring" or pvw.state == "cancelling"))
        local l = type(g.lens) == "table" and g.lens or {}
        local now = d and type(d.now) == "table" and d.now or {}
        -- In use, and where it's from
        y = u:heading(x, w, y, "In use")
        -- (a preview pending: what was in use before it, gyroflow-optical --lenses "before")
        local before = d and type(d.before) == "table" and d.before or nil
        local in_use = tostring(before and (before.name or "") or now.name or l.lens or ""):gsub("_", " "):gsub(", for this clip only$", "")
        local from = d and d.in_file and "the camera's own, in the file"
                     or (before and before.clip or not before and d and d.clip_lens) and "this clip only"
                     or in_use ~= "" and "this camera mode" or nil
        y = u:caption(x, w, y - 4 * s, in_use ~= "" and in_use or "No lens", { color = C.text })
        if from then y = u:caption(x, w, y - 6 * s, "For " .. from) end
        local mo = before and before.motion or not before and d and type(d.motion) == "table" and d.motion.lens or nil
        if mo and mo ~= "" and mo:gsub("_", " ") ~= in_use and not (f and f.gyro and not f.measured) then
            y = u:caption(x, w, y - 2 * s, "Its motion was measured with " .. mo:gsub("_", " ") .. ": it plays with that until measured again", { color = AMBER })
            if not pvw then
                y = u:button(x, w, y, "pick:measure-again", "Measure the motion again", function() mp.commandv("script-binding", "gyroflow/measure-motion") end,
                             { disabled = busy })
            end
        end
        -- Without the rolling shutter's readout (a curated lens, a drone's: Anton 2026-12-16): Measure readout fits it on
        -- the clip's sharpest turns, the lens kept as it is, and saves the lens with it for every clip of the mode
        if not before and not pvw and now.lacks_readout == true then
            y = u:caption(x, w, y, "No readout in this lens: the rolling shutter isn't corrected, fast turns skew", { color = AMBER })
            y = u:button(x, w, y, "pick:lens-readout", "Measure readout", function() mp.commandv("script-message-to", "gyroflow", "lens-readout") end,
                         { primary = true, disabled = busy })
            y = u:caption(x, w, y, "Measured on this clip, the lens kept as it is; saved for every clip of " .. tostring(d.mode or "this camera mode"))
        end
        if pvw then
            local what = pvw.span == "10" and "on the next 10 s" or "on the whole clip"
            y = u:caption(x, w, y, pvw.state == "measuring" and ("Measuring the motion with " .. tostring(pvw.name) .. " " .. what .. "…")
                                   or pvw.state == "failed" and ("The preview of " .. tostring(pvw.name) .. " failed: Cancel puts back what was in use")
                                   or ("Previewing " .. tostring(pvw.name) .. " " .. what .. ": not applied yet"), { color = AMBER })
        end
        if running then
            local fr = tonumber(job.fraction) or 0
            y = u:caption(x, w, y, string.format("%s %d %%", job.kind == "estimate" and "Estimating the lens from the picture…"
                                                           or job.kind == "readout" and "Measuring the readout on the clip's sharpest turns…" or "Finding the lens…",
                                                 math.floor(fr * 100)))
            u:box(x, y, w, 6 * s, 3, C.line)
            u:box(x, y, math.max(6 * s, w * fr), 6 * s, 3, C.accent)
            y = y + 12 * s
        elseif measuring then
            y = u:caption(x, w, y, string.format("Measuring the motion… %d %%", math.floor(g.measuring * 100)))
            u:box(x, y, w, 6 * s, 3, C.line)
            u:box(x, y, math.max(6 * s, w * g.measuring), 6 * s, 3, C.accent)
            y = y + 12 * s
        end
        -- Find and Estimate: what they find shows in the list; an estimate made is selected (Preview, then Apply)
        y = y + 4 * s
        local half = (w - 8 * s) / 2
        local known = g.available == true
        u:button(x, half, y, "pick:lens-find", "Find lens", function() mp.commandv("script-message-to", "gyroflow", "lens-find") end,
                 { primary = not known, disabled = busy or not d })
        y = u:button(x + half + 8 * s, half, y, "pick:lens-estimate", "Estimate lens", function() sel = { estimate = true }; mp.commandv("script-message-to", "gyroflow", "lens-estimate") end,
                     { disabled = busy or not d })
        -- A picture the camera already made straight (a phone): only its focal length estimated
        y = u:button(x, w, y, "pick:lens-estimate-linear", "Estimate as linear (picture already straight)",
                     function() sel = { estimate = true }; mp.commandv("script-message-to", "gyroflow", "lens-estimate-linear") end, { disabled = busy or not d })
        y = u:checkbox(x, w, y, "pick:lens-quick", "Quick: stop at the first that fits", g.lens_quick ~= false,
                       function() mp.commandv("script-message-to", "gyroflow", "lens-quick") end)
        if job and job.state == "failed" and job.message then y = u:caption(x, w, y, tostring(job.message), { color = AMBER })
        else y = u:caption(x, w, y, "Find: tries the known profiles on this clip. Estimate: fits a new one from its picture. As linear: only its focal length, for a phone's straight picture") end
        if d and d.in_file then
            y = u:caption(x, w, y + 6 * s, "This camera writes its lens into the file: it's used as it is", { color = C.label })
        end
        if not d then return u:caption(x, w, y + 6 * s, "Reading its lenses…") end
        local cam = (l.camera or ""):gsub("^%s+", "")
        y = u:heading(x, w, y + 4 * s, "Profiles for " .. (cam ~= "" and cam or "this camera") .. (l.phone and (", " .. l.phone) or ""))
        if l.missing and l.missing ~= "" and (l.lens or "") == "" then y = u:caption(x, w, y, l.missing) end
        local list = type(d.lenses) == "table" and d.lenses or {}
        local VERDICT = { good = "Fits", single = "Fits", loose = "Not reliable", poor = "Doesn't fit", clip = "In use" }
        for i, r in ipairs(list) do
            local use = type(r.use) == "table" and r.use or nil
            local how = use and (use.promote and "promote" or use.keep ~= nil and "keep" or use.assign ~= nil and "assign") or nil
            local what = how == "promote" and "-" or how and tostring(use[how]) or nil
            -- An estimate just made: selected as it shows
            if sel and sel.estimate and how and use.keep == "estimate" and not running then sel = { how = how, what = what, name = r.name } end
            local picked = sel and sel.how == how and sel.what == what
            -- (the lens previewed is the clip's own for now: its row)
            local previewed = pvw and (pvw.how == how and pvw.what == what or how == "promote" and d.preview == true)
            if pvw and d.preview then r = setmetatable({ in_use = false }, { __index = r }) end
            local on = picked or (not sel and (previewed or (not pvw and r.in_use)))
            local fit = previewed and "Previewed" or r.in_use and "In use" or VERDICT[r.verdict]
            -- A name in parts ("Estimated · iPhone 14 Pro, wide camera"): the rest under it, whole, with the clip a lens
            -- tried on another clip of the mode was tried on (first in the list; Anton 2026-12-15)
            local name = tostring(r.name or ""):gsub("_", " ")
            local note = tostring(r.source or ""):match("^tried on ") and r.source or nil
            local head, rest = name:match("^(.-) · (.+)$")
            if head then name, note = head, note and (rest .. " · " .. note) or rest end
            y = row(u, x, w, y, "pick:lens:" .. i, name, on and true or false,
                    function()
                        -- (the one in use clicked: nothing picked)
                        if not how then return end
                        if r.in_use and not pvw then sel = nil else sel = { how = how, what = what, name = r.name } end
                    end,
                    { pill = fit, green = previewed or r.in_use or r.verdict == "good" or r.verdict == "single", disabled = not how, note = note })
        end
        if #list == 0 then y = u:caption(x, w, y, "No profile of this camera to pick: Estimate lens makes one from the clip") end
        -- Preview: the lens picked played on the video; for a clip whose motion is measured from the picture (or none),
        -- that motion measured with it: the next 10 s from the playhead (a few seconds), or the whole clip (longer)
        local target = sel and sel.how and sel or nil
        local new = target and target.how ~= "promote" and not (pvw and pvw.how == target.how and pvw.what == target.what and pvw.span == "all")
        local function preview(span) return function()
            mp.commandv("script-message-to", "gyroflow", "lens-preview", target.how, target.what, span); sel = nil end end
        y = y + 4 * s
        if f and f.gyro and not f.measured then
            y = u:button(x, w, y, "pick:lens-preview", "Preview", target and preview("all") or nil, { disabled = busy or not new })
        else
            u:button(x, half, y, "pick:lens-preview-10", "Preview the next 10 s", target and preview("10") or nil, { disabled = busy or not new })
            y = u:button(x + half + 8 * s, half, y, "pick:lens-preview-all", "Preview the whole clip", target and preview("all") or nil, { disabled = busy or not new })
        end
        y = u:caption(x, w, y, (sel or pvw) and "Nothing is applied until Apply or Save for this mode; Cancel goes back to what's in use"
                                           or "Pick a profile, then Preview it on the video")
        -- The lens chosen for the mode, forgotten (nothing pending)
        if not sel and not pvw and now.from == "own" and not (d and d.clip_lens) then
            local id = "pick:lens-forget"
            u:text(x, y + 8 * s, "Forget the lens chosen for this mode", { size = 12, color = u:hovered(id) and C.text or "FF9B5B" })
            u:hit(x, y, ui.text_width("Forget the lens chosen for this mode", 12, s), 18 * s, id,
                  function() mp.commandv("script-message-to", "gyroflow", "lens-forget", "mode") end)
            y = y + 22 * s
        end
        -- Cancel · Apply for this clip, then Save for this mode (every clip of this camera in this mode)
        local pending = (sel and sel.how) or pvw
        local choice = (sel and sel.how) and sel or pvw
        y = y + 10 * s
        u:box(x, y, w, 1 * s, 0, C.divider)
        u:button(x, half, y + 10 * s, "pick:cancel", "Cancel", function()
            sel = nil
            if pvw then mp.commandv("script-message-to", "gyroflow", "lens-cancel") end
        end, { disabled = not pending or busy and not (pvw and pvw.state == "measuring") })
        local to_clip = pending and choice.how ~= "promote"
        y = u:button(x + half + 8 * s, half, y + 10 * s, "pick:apply", "Apply for this clip", function()
            mp.commandv("script-message-to", "gyroflow", "lens-apply", "clip", choice.how, choice.what); sel = nil; env.back()
        end, { primary = to_clip, disabled = not to_clip or busy })
        local to_mode = pending or (d and d.clip_lens)
        y = u:button(x, w, y, "pick:lens-save-mode", "Save for this mode", function()
            if choice then mp.commandv("script-message-to", "gyroflow", "lens-apply", "mode", choice.how, choice.what)
            else mp.commandv("script-message-to", "gyroflow", "lens-apply", "mode") end
            sel = nil; env.back()
        end, { disabled = not to_mode or busy })
        return u:caption(x, w, y, "Save for this mode: every clip of " .. tostring(d.mode or "this camera in this mode") .. " takes it")
    end

    -- The motion: the camera's gyro, or measured from the picture (which waits for the lens)
    local function motion(u, x, w, y, f)
        local s = u.s
        local g = st("gyroflow")
        if type(g.measuring) == "number" then
            y = u:caption(x, w, y, string.format("Measuring the motion… %d %%", math.floor(g.measuring * 100)))
            u:box(x, y, w, 6 * s, 3, C.line)
            u:box(x, y, math.max(6 * s, w * g.measuring), 6 * s, 3, C.accent)
            y = y + 12 * s
        else
            y = u:button(x, w, y, "simple:measure", f.measured and "Measure again" or "Estimate the motion from the picture",
                         "script-binding gyroflow/measure-motion", { primary = f.lens and not f.measured and not f.gyro, disabled = not f.lens })
        end
        y = u:caption(x, w, y, f.lens and "Optical flow: the camera's turns measured in the video itself. Once per clip, kept beside it"
                                    or "Waits for the lens")
        y = u:heading(x, w, y + 4 * s, "Motion data for this clip")
        -- Both in the clip: either, the choice kept for the clip (motion-source, Anton 2026-12-14); one: the one it has
        local both = f.both == true
        local gyro_used = (f.gyro or both) and not f.measured
        local function choose(v) return function() mp.commandv("script-message-to", "gyroflow", "motion-source", v) end end
        y = row(u, x, w, y, "pick:motion:gyro", "The camera's gyro", gyro_used, choose("camera"),
                { pill = gyro_used and "In use" or (not (f.gyro or both) and "Not in this file" or nil), green = gyro_used,
                  disabled = not both, strike = not (f.gyro or both) })
        y = row(u, x, w, y, "pick:motion:optical", "From the picture", f.measured, choose("picture"),
                { pill = f.measured and "In use" or (both and "Measured" or "Not measured yet"), green = f.measured, disabled = not both })
        y = u:caption(x, w, y + 2 * s, both and "Both are in this clip: the one picked is kept for it, its moments and exports too"
                                            or f.gyro and "Measured from the picture too, either can be picked: the gyro has the horizon in it"
                                            or "Measured, it's used: there's nothing else in this file")
        y = u:heading(x, w, y + 6 * s, "Gyroflow")
        y = u:button(x, w, y, "pick:gyroflow", "Make a Gyroflow project…", "script-binding gyroflow/edit")
        y = u:caption(x, w, y, "A Gyroflow project beside the clip is used instead of the camera's own data")
        -- The same bar as the other pickers; a pick is taken at once (kept for the clip), so Apply has nothing to wait for
        return bar(u, x, w, y, "inmotion")
    end

    function p.draw(u, x, w, y, view, f)
        if view == "inwater" then return water(u, x, w, y, f)
        elseif view == "inturn" then return turn(u, x, w, y)
        elseif view == "incurve" then return curve(u, x, w, y)
        elseif view == "inlens" then return lens(u, x, w, y, f)
        elseif view == "inmotion" then return motion(u, x, w, y, f) end
        return y
    end
    return p
end

return M
