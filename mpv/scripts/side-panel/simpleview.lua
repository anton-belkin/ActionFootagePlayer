-- The side panel's Simple part (docs/design/simple-panel.md): the header ("Auto") with Tab and ×, the player's switch
-- with the water question, Input data, the four aspects with their lights, Quality, and the expert settings' switch
-- (the rail of all the parts). What it says comes from simple.lua (the model); the facts are gathered here from what
-- the plugins publish, and every control runs their own messages.
--
--   local view = require('simpleview').new({ state = state, keys = function() return keys end, close = fn,
--                                            open_lens = fn, choose = fn, expert = fn, set_expert = fn })
--   view.part(u, x, w, y) -> y; view.header(u, px, pw, t0, hh); view.facts() -> the model's facts

local mp = require 'mp'
local ui = require 'ui'
local model = require 'simple'

local M = {}
local C = ui.C

-- The lights, as ASS's BGR: improved, on but lacking, off at a quality step, not needed (a ring)
M.LAMP = { on = "6ACB4F", warn = "3BC6F5", lim = "0B9EF5", nn = "9AB58F", off = "6E6868" }
local AMBER = "0B9EF5"
local QUALITY = { fastest = "Fastest", fast = "Fast", balanced = "Balanced", best = "Best" }
local QUALITY_ORDER = { "fastest", "fast", "balanced", "best" }
-- The header's words
M.TITLE, M.SUBTITLE = "Auto", "set up for each clip"

function M.new(env)
    -- tour_hl: what the tour outlines (tour.lua): "master", "row:<aspect>", "rows", "quality"
    local v = { open_row = nil, input_open = false, lit = nil, LIT_FOR = 4, tour_hl = nil }
    -- What a hint opened the panel for ("water": the question, "input": Input data, opened), lit for a few seconds
    function v.light_up(what)
        v.lit = { what = what, till = mp.get_time() + v.LIT_FOR }
        if what == "input" then v.input_open = true end
    end
    local function lit(what) return v.lit and v.lit.what == what and mp.get_time() < v.lit.till end
    local function st(name) local t = env.state(name); return type(t) == "table" and t or {} end

    -- What the model needs, from the plugins' user-data
    function v.facts()
        local g, d, t, ws, c = st("gyroflow"), st("dlogm"), st("dji_telemetry"), st("workspace"), st("uwcolor")
        local here = ws.path == mp.get_property("path")
        local input = here and type(ws.input) == "table" and ws.input or {}
        local folder = here and type(ws.folder) == "table" and ws.folder or {}
        local in_camera = type(g.in_camera) == "string" and g.in_camera or nil
        local drone = type(t.subtitles) == "table" and t.subtitles.camera and true or false
        local optical = type(g.optical) == "table"
        local f = {
            project = g.kind == "project",
            log = d.log == true and d.curve ~= "uw", curve = true,
            hdr = (d.hdr or "") ~= "" and not d.log,
            can_auto = g.water == true or drone,
            gimbal = drone,
            answer = (input.underwater == "yes" or input.underwater == "no") and input.underwater or nil,
            folder = (folder.underwater == "yes" or folder.underwater == "no") and folder.underwater or nil,
            lens = g.available == true,
            zoom_varies = in_camera ~= nil and (in_camera:find("Boost") ~= nil or in_camera:find("RockSteady%+") ~= nil),
            in_camera = in_camera,
            gyro = g.motion == true and not optical,
            -- the camera steadied it and the player undoes that: its turn is there to be used (HERO12+ HyperSmooth)
            turn = g.motion == true and not optical and not g.unstabilized,
            measured = optical,
            iso = type(t.iso) == "table" and t.iso or nil,
            telemetry = t.available == true,
            master = mp.get_property_native("user-data/gyroflow/compare") ~= true,
            quality = type(g.quality_step) == "string" and g.quality_step or nil,
        }
        -- The clip's colour as recorded: its log curve, HDR (its transfer, Dolby Vision where it's signalled), else SDR
        if d.log == true and d.curve ~= "uw" then f.mode = env.curve_name and env.curve_name(d.curve) or "Log"
        elseif (d.hdr or "") ~= "" then f.mode = d.dv_own and "HDR · Dolby Vision" or ("HDR (" .. tostring(d.hdr):upper() .. ")")
        elseif d.curve ~= nil then f.mode = "SDR" end
        if drone then f.water = "air"
        elseif g.water == true and t.water == "in" then f.water = "flat" end
        -- What plays now where nobody answered (an unanswered clip plays above water until the hints ask: step 4)
        if model.answer(f) == nil then
            f.plays_flat = g.underwater == "yes" or (g.underwater == "auto" and t.water == "in")
        end
        f.iso_threshold = model.threshold(t.model, model.steadied(f), model.flat(f))
        local uw = c.uw == true or d.curve == "uw"
        f.on = {
            color = f.log and (d.look or "") ~= "off" and d.color_off ~= true or (not f.log and uw),
            -- the switches as set, whether or not they can work: a switch is never locked, the light says
            lens = g.lens_mode ~= "as-recorded",
            stab = g.view ~= "off",
            dn = g.denoise == true,
            -- shown, where there's some, or switched on for this clip (then "on, but none": yellow)
            tele = t.visible == true and (t.available == true or t.asked == true),
        }
        return f, { g = g, d = d, t = t, c = c, uw = uw, ws = here and ws or {} }
    end

    local function lamp(u, cx, cy, kind)
        local s = u.s
        if kind == "nn" or kind == "lim" then
            u:shape(ui.circle_path(cx, cy, 4.2 * s), M.LAMP[kind], { fill = false, border = 1.6 * s })
        else
            u:shape(ui.circle_path(cx, cy, 5 * s), M.LAMP[kind] or M.LAMP.off)
        end
    end
    local function link(u, x, y, id, label, cmd, color)
        local s = u.s
        local tw = ui.text_width(label, 12, s)
        u:text(x, y + 8 * s, label, { size = 12, color = color or (u:hovered(id) and C.text or C.accent) })
        u:hit(x - 2 * s, y, tw + 4 * s, 16 * s, id, cmd)
        return y + 18 * s
    end
    local function run(...) local a = { ... }; return function() mp.commandv(unpack(a)) end end
    local outline -- the tour's outline (further down)

    -- The header: what the part is (Auto: set up for each clip by itself; the clip's name is the window's title), and
    -- at the right Tab (how it opens again) and × (closes the panel)
    function v.header(u, px, pw, t0, hh)
        local s = u.s
        local cy = t0 + hh / 2 * s
        local bx = px + pw - 30 * s
        if u:hovered("simple:close") then u:box(bx - 2 * s, cy - 12 * s, 24 * s, 24 * s, 6, C.field) end
        local r = 5 * s
        local cx = bx + 10 * s
        local function at(dx, dy) return string.format("%.1f %.1f", cx + dx, cy + dy) end
        local col = u:hovered("simple:close") and C.text or C.dim
        u:shape("m " .. at(-r, -r + 1.2 * s) .. " l " .. at(-r + 1.2 * s, -r) .. " " .. at(r, r - 1.2 * s) .. " " .. at(r - 1.2 * s, r), col)
        u:shape("m " .. at(r - 1.2 * s, -r) .. " l " .. at(r, -r + 1.2 * s) .. " " .. at(-r + 1.2 * s, r) .. " " .. at(-r, r - 1.2 * s), col)
        u:hit(bx - 2 * s, cy - 12 * s, 24 * s, 24 * s, "simple:close", env.close)
        local kw = u:kbd(bx - 6 * s, cy, "Tab")
        u:text(px + 16 * s, cy, M.TITLE, { size = 14, bold = true })
        local room = pw - 2 * 16 * s - kw - 40 * s - ui.text_width(M.TITLE, 14, s, true) - 8 * s
        if ui.text_width(M.SUBTITLE, 11, s) <= room then
            u:text(px + 16 * s + ui.text_width(M.TITLE, 14, s, true) + 8 * s, cy + 1 * s, M.SUBTITLE, { size = 11, color = C.dim })
        end
    end

    -- The player's switch and, in the same block, the one question cameras don't answer
    local function master(u, x, w, y, f)
        local s = u.s
        local ask = model.ask_water(f)
        local top = y
        local h0 = #u.events
        y = y + 6 * s
        y = u:switch(x + 10 * s, w - 20 * s, y, "simple:master", "Action Footage Player", f.master,
                     "script-message-to gyroflow afp-compare toggle", "h")
        y = u:caption(x + 10 * s, w - 20 * s, y - 2 * s, f.master and "Improving this clip" or "Off: the clip as the camera recorded it")
        u:divider(x, w, y + 2 * s)
        y = y + 8 * s
        u:text(x + 10 * s, y + 9 * s, "Under water?", { size = 13, bold = true, color = ask and AMBER or C.text })
        u:text(x + 10 * s + ui.text_width("Under water?", 13, u.s, true) + 6 * s, y + 9 * s, "behind a flat port", { size = 11, color = C.dim })
        y = y + 22 * s
        local own = f.answer
        local opts, chosen = {}, nil
        local function answer(value)
            return function()
                mp.commandv("script-message-to", "gyroflow", "underwater", value)
                mp.commandv("script-message-to", "workspace", "input-keep", "underwater", value)
            end
        end
        if model.auto_offered(f) then
            opts[#opts + 1] = { f.water and "Auto" or "Auto · ?", answer("auto") }
            if not own and f.water then chosen = 1 end
        end
        opts[#opts + 1] = { "Yes", answer("yes") }
        opts[#opts + 1] = { "No", answer("no") }
        local n = #opts
        if own == "yes" then chosen = n - 1 elseif own == "no" then chosen = n
        elseif not chosen and f.folder then chosen = f.folder == "yes" and n - 1 or n end
        y = u:segmented(x + 10 * s, w - 20 * s, y, "simple:water", opts, chosen)
        local note
        if f.project then note = "The Gyroflow project says"
        elseif own then note = nil
        elseif f.water == "flat" then note = "Auto: yes, the camera felt the water"
        elseif f.water == "air" then note = "Auto: no, a drone"
        elseif f.folder then note = "The folder's answer"
        elseif f.can_auto then note = "The camera hasn't felt water: in a housing? Answer for it"
        else note = "Not answered: plays " .. (model.flat(f) and "as under water" or "as above water") end
        if note then y = u:caption(x + 10 * s, w - 20 * s, y - 2 * s, note, { color = ask and AMBER or C.dim }) end
        if own and own ~= f.folder then
            y = link(u, x + 10 * s, y, "simple:folder-set", "Same for the whole folder", run("script-message-to", "workspace", "folder-set", "underwater", own))
        elseif f.folder then
            y = link(u, x + 10 * s, y, "simple:folder-forget", "Forget for the folder", run("script-message-to", "workspace", "folder-set", "underwater", "forget"))
        end
        y = y + 6 * s
        -- The block's card, drawn last once its height is known, put under what's drawn in it
        local hl = lit("water") or v.tour_hl == "master"
        u:box(x, top, w, y - top, 10, C.card, { border = (hl and 2 or 1) * s, border_color = hl and C.accent or ask and AMBER or C.line })
        table.insert(u.events, h0 + 1, table.remove(u.events))
        return y
    end

    local INPUT_LABELS = { lens = "Lens", motion = "Motion", telemetry = "Telemetry" }
    local function input_data(u, x, w, y, f, raw)
        local s = u.s
        local items, green = model.input(f)
        local id = "simple:input"
        local h = 34 * s
        if lit("input") then u:box(x - 6 * s, y, w + 12 * s, h, 6, C.card, { border = 2 * s, border_color = C.accent })
        elseif u:hovered(id) then u:box(x - 6 * s, y, w + 12 * s, h, 6, C.card) end
        lamp(u, x + 5 * s, y + h / 2, green and "on" or "warn")
        u:text(x + 18 * s, y + h / 2, "Input data", { size = 13, bold = true })
        u:text(x + w - 18 * s, y + h / 2, green and "Enough" or "Something's missing", { size = 12, align = 6, color = green and C.dim or M.LAMP.warn })
        u:chevron(x + w - 6 * s, y + h / 2, v.input_open, C.dim)
        u:hit(x - 6 * s, y, w + 12 * s, h, id, function() v.input_open = not v.input_open end)
        y = y + h
        if not v.input_open then return y + 4 * s end
        for _, it in ipairs(items) do
            local cy = y + 10 * s
            local none = it.id == "telemetry" and not it.bad and not it.have
            u:text(x + 18 * s, cy, it.bad and "!" or none and "–" or "✓", { size = 13, bold = true, align = 5,
                                                                        color = it.bad and M.LAMP.warn or none and C.dim or M.LAMP.on })
            local what
            if it.id == "telemetry" then
                what = it.have and ((raw.t.model and raw.t.model ~= "") and ("from the " .. raw.t.model) or "in the file") or "none in this file"
            elseif it.id == "lens" then
                what = f.zoom_varies and "changes as it goes: not supported yet"
                       or f.lens and ((raw.g.lens and raw.g.lens.name) or "known") or "not known"
            else
                what = f.measured and "measured from the picture" or f.gyro and (model.steadied(f) and not f.turn and "gyro, the camera's turn not known" or "the camera's gyro")
                       or model.steadied(f) and "the camera steadied it" or "none"
            end
            u:text(x + 30 * s, cy, INPUT_LABELS[it.id] .. ": " .. what, { size = 12, color = C.label })
            y = y + 22 * s
            if it.bad and it.id == "lens" and not f.zoom_varies then
                y = u:button(x + 30 * s, w - 30 * s, y, "simple:lens", "Find the lens…", env.open_lens)
            elseif it.bad and it.id == "lens" then
                y = u:caption(x + 30 * s, w - 30 * s, y, "Next dive: HyperSmooth On instead of AutoBoost, RockSteady instead of RockSteady+")
            elseif it.bad and it.id == "motion" then
                y = u:button(x + 30 * s, w - 30 * s, y, "simple:measure", "Estimate the motion from the picture", "script-binding gyroflow/measure-motion",
                             { disabled = not f.lens })
                if not f.lens then y = u:caption(x + 30 * s, w - 30 * s, y - 4 * s, "Waits for the lens") end
            end
        end
        return y + 6 * s
    end

    -- Each aspect: its switch's command, given whether it's on
    local function toggle(a, f, raw)
        if a == "color" then
            -- Log: the conversion off and on, the look and the screen's HDR kept (dlogm's color)
            if f.log then return "script-message-to dlogm color " .. (f.on.color and "off" or "on") end
            return "script-message-to dlogm uw-set uw toggle"
        elseif a == "lens" then return "script-message-to gyroflow lens-mode " .. (f.on.lens and "as-recorded" or "corrected")
        -- (on: the view it was in, Wide or Crop; "normal" put a Wide clip in Crop)
        elseif a == "stab" then return "script-message-to gyroflow view " .. (f.on.stab and "off" or "on")
        elseif a == "tele" then
            return "script-message-to dji_telemetry show " .. (f.on.tele and '{"visible":false}' or '{"visible":true}')
        end
        return "script-binding gyroflow/still"
    end
    -- Under water as it plays (the file says so, the answer, or unanswered and played as under water)
    local function under_water(f, raw) return model.flat(f) or raw.t.water == "in" or f.plays_flat == true end
    -- The colour fringes taken out: switched on, and the lens under water (above it there are none to take out: the
    -- switch shows off there, Anton 2026-12-10), not left off at this quality
    local function fringes_on(f, raw) return raw.g.chromatic == true and model.flat(f) and raw.g.chromatic_skip ~= true end
    -- What a row that works says it does. Colour: the look the file is in (dlogm's look), whatever the screen: an HDR
    -- look stays HDR on an SDR screen, macOS tones it down (Anton 2026-12-10: "to SDR" for Dolby Vision in HDR read
    -- as EDR being off)
    local LOOKS = { hdr = "HDR", dv = "HDR · Dolby Vision", dvsdr = "SDR · Dolby Vision", tonemap = "SDR",
                    nbcu = "SDR (NBCU)", maker = "SDR (maker's LUT)" }
    local LEVELS = { weak = "Weak", medium = "Medium", strong = "Strong" }
    local DOING = {
        -- (the underwater colour without its look: with it, the line was cut short)
        color = function(raw, f)
            if not f.log then return (f.mode or "SDR") .. " · underwater colour" end
            return (env.curve_name and env.curve_name(raw.d.curve) or "Log") .. " to " .. (LOOKS[raw.d.look or ""] or "HDR")
        end,
        -- The projection it's straightened into, and the water's colour fringes (Anton 2026-12-10)
        lens = function(raw, f)
            local kind = "Straightened"
            if env.lens_rows and raw.g.available == true then
                local rows, chosen = env.lens_rows(raw.g)
                for _, r in ipairs(rows) do if r.kind == chosen then kind = r.label end end
            end
            if raw.g.chromatic_available == false then return kind end
            return kind .. " · " .. (fringes_on(f, raw) and "fringes reduced" or "fringes kept")
        end,
        stab = function(raw) return (raw.g.view == "wide" and "Wide" or "Crop") .. " · " .. (LEVELS[raw.g.level] or "Medium") end,
        dn = function(raw) return raw.g.denoise_strong and "Cleaned · stronger" or "Cleaned" end,
        tele = function(raw, f)
            local shown = type(raw.t.shown) == "table" and raw.t.shown or {}
            local out = {}
            if shown.depth or shown.height or shown.altitude then out[#out + 1] = under_water(f, raw) and "Depth" or "Height" end
            if shown.water then out[#out + 1] = "In water" end
            if shown.exposure then out[#out + 1] = "Photo" end
            if shown.speed then out[#out + 1] = "Speed" end
            return #out > 0 and table.concat(out, " · ") or "Shown"
        end,
    }

    local function inside(u, x, w, y, a, f, raw)
        local s = u.s
        if a == "color" then
            -- The underwater colour, its own box (Anton 2026-12-10): on by itself for a GoPro's SDR clip under water
            -- (uwcolor.conf on=auto), where the clip can have it (plain SDR)
            if not f.log and raw.c.ok == true then
                y = u:checkbox(x, w, y, "simple:uw", "Underwater colour correction", raw.uw, "script-message-to dlogm uw-set uw toggle")
                y = u:caption(x + 22 * s, w - 22 * s, y, raw.uw and "The green and brown taken out, the water blue" or "As the camera recorded it")
            elseif not f.log then
                y = u:caption(x, w, y, "As the camera recorded it")
            end
        elseif a == "lens" then
            -- The projection the lens is corrected into (Linear, the fisheyes; over a Gyroflow project its own first)
            if env.lens_rows and raw.g.available == true then
                local rows, chosen = env.lens_rows(raw.g)
                y = u:select_row(x, w, y + 2 * s, "simple:projection", "Projection", rows, chosen ~= "as-recorded" and chosen or nil,
                                 { disabled = not f.on.lens, field = math.floor(w * 0.56) })
            end
            local wet = model.flat(f)
            y = u:switch(x, w, y, "simple:fringes", "Reduce colour fringes", raw.g.chromatic == true and wet, "script-message-to gyroflow chromatic toggle",
                         nil, not raw.g.chromatic_available or not wet)
            if not wet then y = u:caption(x, w, y - 4 * s, "Under water only: above it there are none") end
            -- Left as recorded at Fast and Fastest (the clip's own switch stays as it is)
            if raw.g.chromatic_skip == true and raw.g.chromatic == true then
                y = u:caption(x, w, y - 4 * s, "Off at " .. (QUALITY[f.quality] or "this") .. " quality", { color = AMBER })
            end
        elseif a == "stab" then
            -- Crop: zoomed in so no edge shows; Wide: the whole picture, the edges filled. Taken from the view it's in, or
            -- was in before it was turned off
            local view = raw.g.view ~= "off" and raw.g.view or raw.g.last_view or "normal"
            y = u:segmented(x, w, y, "simple:view", { { "Crop", "script-message-to gyroflow view normal" }, { "Wide", "script-message-to gyroflow view wide" } },
                            view == "wide" and 2 or 1, not f.on.stab) + 6 * s
            local lv = { weak = 1, medium = 2, strong = 3 }
            y = u:segmented(x, w, y, "simple:level", { { "Weak", "script-message-to gyroflow level weak" }, { "Medium", "script-message-to gyroflow level medium" },
                                                       { "Strong", "script-message-to gyroflow level strong" } }, lv[raw.g.level], not f.on.stab)
            -- Horizon lock, where the motion has gravity in it (gyro data; not measured from the picture, not a project's)
            if raw.g.motion and type(raw.g.optical) ~= "table" and raw.g.kind ~= "project" then
                y = u:switch(x, w, y + 4 * s, "simple:horizon", "Lock the horizon", raw.g.horizon_lock == "yes",
                             "script-message-to gyroflow horizon-lock " .. (raw.g.horizon_lock == "yes" and "no" or "yes"), nil, not f.on.stab)
            end
        elseif a == "tele" then
            -- Four of the overlay's lines (the rest in the expert settings' Telemetry): depth under water, height
            -- above it (a drone's, else the altitude); in or out of water; the photo's exposure (ISO, shutter,
            -- aperture, EV, white balance, one line); the speed
            local shown = type(raw.t.shown) == "table" and raw.t.shown or {}
            local function fields(list, on)
                return function()
                    for _, k in ipairs(list) do mp.commandv("script-message-to", "dji_telemetry", "field", k, on and "yes" or "no") end
                end
            end
            local uw = under_water(f, raw)
            -- Only the lines this clip has (the plugin's has, once it's read): depth under water, height above it
            local has = type(raw.t.has) == "table" and raw.t.has or {}
            local dh = shown.depth or shown.height or shown.altitude
            local dh_on = uw and { "depth" } or { "height", "altitude" }
            local dh_has = uw and has.depth or (not uw and (has.height or has.altitude))
            local off = not f.on.tele or not f.telemetry
            local any = false
            local function line(id, label, on, cmd)
                any = true
                y = u:checkbox(x, w, y, "simple:tele:" .. id, label, on == true, cmd, off)
            end
            if dh_has then
                line("dh", uw and "Depth" or "Height", dh, dh and fields({ "depth", "height", "altitude" }, false) or fields(dh_on, true))
            end
            if has.water then line("water", "In or out of water", shown.water, fields({ "water" }, not shown.water)) end
            if has.exposure then line("photo", "Photo (ISO, shutter, aperture)", shown.exposure, fields({ "exposure" }, not shown.exposure)) end
            if has.speed then line("speed", "Speed", shown.speed, fields({ "speed" }, not shown.speed)) end
            if not any then
                y = u:caption(x, w, y, f.telemetry and "Nothing more to pick in this clip" or "None in this file")
            end
        elseif a == "dn" then
            if f.iso then
                local m = math.floor(f.iso.at / 60)
                y = u:caption(x, w, y, string.format("ISO reached %d at %d:%02d", f.iso.max, m, math.floor(f.iso.at - 60 * m))
                    .. (f.iso_threshold and string.format(" · cleaned from %d (not measured yet)", f.iso_threshold) or ""))
            end
            y = u:switch(x, w, y, "simple:strong", "Stronger", raw.g.denoise_strong == true, "script-message-to gyroflow denoise-strong toggle", nil, not f.on.dn)
        end
        return y
    end

    local function aspect_row(u, x, w, y, a, f, raw)
        local s = u.s
        local l = model.light(f, a, DOING[a](raw, f))
        local id = "simple:row:" .. a
        local h = 42 * s
        local open = v.open_row == a
        if u:hovered(id) then u:box(x - 6 * s, y, w - 40 * s, h, 6, C.card) end
        lamp(u, x + 5 * s, y + 14 * s, l.lamp ~= "" and l.lamp or "off")
        u:text(x + 18 * s, y + 14 * s, model.NAMES[a], { size = 13, bold = true })
        -- A chevron after the names, one column for the four: the row opens (Anton 2026-12-10: nothing said so)
        local names_w = 0
        for _, n in pairs(model.NAMES) do names_w = math.max(names_w, ui.text_width(n, 13, s, true)) end
        u:chevron(x + 18 * s + names_w + 12 * s, y + 14 * s, open, u:hovered(id) and C.text or C.dim)
        local text = l.text
        while #text > 4 and ui.text_width(text, 11, s) > w - 70 * s do text = text:sub(1, -6) .. "…" end
        u:text(x + 18 * s, y + 31 * s, text, { size = 11, color = l.lamp == "warn" and M.LAMP.warn or C.dim })
        u:hit(x - 6 * s, y, w - 40 * s, h, id, function() v.open_row = (not open) and a or nil end)
        -- The switch, never locked
        local tw, th = 32 * s, 18 * s
        local tx, cy = x + w - tw, y + 14 * s
        local on = f.on[a] == true
        u:box(tx, cy - th / 2, tw, th, 9, on and C.accent or C.line, { alpha = f.master and "00" or "80" })
        u:shape(ui.circle_path(on and (tx + tw - th / 2) or (tx + th / 2), cy, 7 * s), C.knob)
        u:hit(tx - 4 * s, y, tw + 8 * s, h, "simple:on:" .. a, toggle(a, f, raw))
        y = y + h
        if open then y = inside(u, x + 18 * s, w - 18 * s, y, a, f, raw) + 4 * s end
        return y
    end

    -- The tour's outline round a part of the panel
    outline = function(u, x, w, top, bottom)
        local s = u.s
        u:box(x - 8 * s, top, w + 16 * s, bottom - top, 8, C.accent, { fill = false, border = 2 * s })
    end

    -- Quality: Fastest · Fast · Balanced · Best (gyroflow's steps.lua), and what the step leaves off. Off the steps
    -- (set one by one in the expert settings) none is picked
    local OFF = { fastest = "denoise, colour fringes off", fast = "denoise, colour fringes off" }
    local function quality(u, x, w, y, f)
        local s = u.s
        u:text(x, y + 10 * s, "Quality", { size = 13, bold = true })
        local note = f.quality and (OFF[f.quality] or "everything on") or "set one by one"
        u:text(x + w, y + 10 * s, note, { size = 11, align = 6, color = OFF[f.quality] and AMBER or C.dim })
        local opts = {}
        local at
        for i, step in ipairs(QUALITY_ORDER) do
            opts[i] = { QUALITY[step], "script-message-to gyroflow quality-step " .. step }
            if step == f.quality then at = i end
        end
        return u:segmented(x, w, y + 22 * s, "simple:quality", opts, at, false)
    end

    function v.part(u, x, w, y)
        local s = u.s
        if not mp.get_property("path") then return u:caption(x, w, y, "Nothing plays") end
        local f, raw = v.facts()
        y = master(u, x, w, y, f)
        y = input_data(u, x, w, y + 10 * s, f, raw)
        u:divider(x, w, y)
        y = y + 4 * s
        local rows_top = y
        for _, a in ipairs(model.ASPECTS) do
            local top = y
            y = aspect_row(u, x, w, y, a, f, raw)
            if v.tour_hl == "row:" .. a then outline(u, x, w, top, y) end
        end
        if v.tour_hl == "rows" then outline(u, x, w, rows_top, y) end
        -- Saving (docs/design/simple-panel.md, "Saving"): once something differs from what the clip opened with (its
        -- saved settings, else the defaults), Save changes · Undo changes; otherwise Reset to defaults
        if raw.ws.path then
            local half = (w - 8 * s) / 2
            y = y + 8 * s
            if raw.ws.changes == true then
                u:button(x, half, y, "simple:save", "Save changes", "script-message-to workspace changes-save", { primary = true })
                y = u:button(x + half + 8 * s, half, y, "simple:undo", "Undo changes", "script-message-to workspace changes-undo")
            else
                y = u:button(x, w, y, "simple:defaults", "Reset to defaults", "script-message-to workspace changes-defaults")
            end
            y = y + 2 * s
        end
        u:divider(x, w, y + 2 * s)
        local q_top = y + 4 * s
        y = quality(u, x, w, y + 10 * s, f)
        if v.tour_hl == "quality" then outline(u, x, w, q_top, y) end
        u:divider(x, w, y + 4 * s)
        y = y + 12 * s
        local half = (w - 8 * s) / 2
        local keep_top = y
        u:button(x, half, y, "simple:photo", "Save photo", "script-message-to gyroflow photo")
        y = u:button(x + half + 8 * s, half, y, "simple:export", "Export clip", "script-binding gyroflow/export")
        if v.tour_hl == "keep" then outline(u, x, w, keep_top - 4 * s, y - 2 * s) end
        -- Expert settings: the rail of all the parts beside the panel (main.lua), as last left
        if env.expert then
            u:divider(x, w, y + 10 * s)
            local on = env.expert()
            y = u:switch(x, w, y + 16 * s, "simple:expert", "Show expert settings", on, function() env.set_expert(not on) end)
        end
        -- Shown when a clip starts or not (Tab, × and the right-click menu show or hide it for now)
        if env.on_startup then
            local on = env.on_startup()
            y = u:switch(x, w, y, "simple:startup", "Show panel on startup", on, function() env.set_on_startup(not on) end)
        end
        return y
    end

    return v
end

return M
