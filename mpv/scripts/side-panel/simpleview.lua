-- The side panel's Simple part, its Home (docs/design/simple-panel.md, the prototype of 2026-12-11): the clip's strip
-- (stars, Pick, Reject, its moments and tags), the question Under water? until it's answered, Input data, the
-- Enhancements switch over the five blocks (Colour, Stabilization, Lens & frame, Denoise, Telemetry), Save · Revert
-- and the default for new clips, Quality, Save photo and Export, Show panel on startup and Help & about. Views open over
-- Home ("‹ Home" in the header): This clip (simpleclip.lua), the pickers (simplepick.lua), the Advanced panels and
-- Custom quality (simpleadv.lua), Save photo and Export (simpleout.lua), the Dolby Vision trims and Help & about
-- (main.lua's parts). What it says comes from simple.lua (the model); the facts are gathered here from what the
-- plugins publish, and every control runs their own messages.
--
--   local view = require('simpleview').new({ state = state, close = fn, clip = fn(u, x, w, y) -> y,
--                                            part = fn(name, u, x, w, y) -> y, ... })
--   view.part(u, x, w, y) -> y; view.header(u, px, pw, t0, hh); view.facts() -> the model's facts

local mp = require 'mp'
local ui = require 'ui'
local model = require 'simple'

local M = {}
local C = ui.C

-- The lights, as ASS's BGR: improved, on but lacking, off at a quality step, not needed (a ring)
M.LAMP = { on = "6ACB4F", warn = "3BC6F5", lim = "0B9EF5", nn = "9AB58F", off = "6E6868" }
local AMBER = "0B9EF5"
-- The clip strip's colours (BGR): a star given, one not; Pick, Reject
local STAR_ON, STAR_OFF, PICK, REJECT = "42C5F5", "56565A", "6ACB4F", "5F6BFF"
-- The links, as the prototype's (a lighter blue than the buttons')
local LINK = "FF9B5B"
-- Quality: the steps the row offers (gyroflow's steps.lua has Fast too: it reads as Custom here)
local QUALITY = { fastest = "Fastest", fast = "Fast", balanced = "Balanced", best = "Best" }
local QUALITY_ROW = { "fastest", "balanced", "best" }
local RESOLUTION = { auto = "Auto", display = "Screen", ["1080"] = "1080p", ["720"] = "720p", video = "Video's own size" }
-- The header's words
M.TITLE, M.SUBTITLE = "Auto", "set up for each clip"
-- The views over Home: their titles
M.TITLES = { clip = "This clip", quality = "Custom quality", dv = "Dolby Vision trims", help = "Help & about" }
for k, t in pairs(require('simplepick').TITLES) do M.TITLES[k] = t end
for k, t in pairs(require('simpleout').TITLES) do M.TITLES[k] = t end
-- The Advanced panels of the blocks: their titles
local ADVANCED = { color = { "Advanced colour settings" }, stab = { "Advanced stabilization settings" },
                   lens = { "Advanced lens & frame settings" }, dn = { "Advanced denoise settings" },
                   tele = { "Advanced telemetry settings" } }
for a, adv in pairs(ADVANCED) do M.TITLES["adv:" .. a] = adv[1] end
-- A 360° clip: one block, the 360° view, with what it follows (no Stabilization row: Anton 2026-12-12, "a separate
-- Stabilization section isn't needed, only the 360 one"); its Advanced panel holds the rest: the projection, the field
-- of view, the horizon, the head's recording (the flat video)
M.TITLES.reframe = "Advanced 360° settings"
-- What a 360° view follows (view360's heading modes), as the prototype says them
local FOLLOWS = { { "travel", "Way", "The way you move (GPS)" },
                  { "camera", "Camera", "Where the camera points, smoothed" },
                  { "north", "North", "True north (GPS)" },
                  { "world", "World", "Where the camera first looked, held by GPS" } }
local PROJ360 = { { "auto", "Auto" }, { "rectilinear", "Rectilinear" }, { "stereographic", "Stereographic" }, { "planet", "Little planet" } }

-- The motion a clip with both plays with: the camera's gyro or measured from the picture (gyroflow's motion-source),
-- one switch wherever it's shown (Input data, Advanced stabilization, the Motion picker)
function M.motion_switch(u, x, w, y, f, id)
    return u:segmented(x, w, y, id, { { "Camera's gyro", "script-message-to gyroflow motion-source camera" },
                                       { "From the picture", "script-message-to gyroflow motion-source picture" } },
                       f.measured and 2 or 1)
end

function M.new(env)
    -- tour_hl: what the tour outlines (tour.lua): "master", "row:<aspect>", "rows", "quality", "keep"
    -- stack: the views shown, Home at the bottom ("home", "clip")
    local v = { open_row = nil, input_open = false, lit = nil, LIT_FOR = 4, tour_hl = nil, stack = { "home" } }
    -- What a hint opened the panel for ("water": the question, "input": Input data, opened), lit for a few seconds
    function v.light_up(what)
        v.lit = { what = what, till = mp.get_time() + v.LIT_FOR }
        v.stack = { "home" }
        if what == "input" then v.input_open = true end
    end
    local function lit(what) return v.lit and v.lit.what == what and mp.get_time() < v.lit.till end
    local function st(name) local t = env.state(name); return type(t) == "table" and t or {} end
    -- The view on top, a view opened over it, back to the one under it
    function v.top() return v.stack[#v.stack] end
    -- The pickers (simplepick.lua): what's previewed put back when one is left without Apply
    local pick = require('simplepick').new({ state = env.state, curves = env.curves or {}, curve_name = env.curve_name or function() end,
                                             model = model, back = function() if #v.stack > 1 then table.remove(v.stack) end end })
    -- The animations (docs/design/simple-panel.md, part 4): a view slides in from its side as the one under it fades;
    -- what both show (a block, Quality, Home's Save photo… and Export… buttons) flies from where it was. at: where
    -- those were on Home, and the block's top in its Advanced panel
    local SLIDE, FLY, FOLD, FLASH = 0.24, 0.32, 0.30, 1.2
    v.anim, v.at = nil, {}
    local function tick(dur) if env.tick then env.tick(dur) end end
    local function start(from, to, dir)
        if from == to then return end
        v.anim = { t0 = mp.get_time(), from = from, to = to, dir = dir }
        tick(FLY)
    end
    function v.go(name) start(v.top(), name, 1); v.stack[#v.stack + 1] = name; pick.opened(name) end
    -- Save photo left: the frame over the video goes with it (not for its Custom quality, opened over it)
    local function leaving(to)
        local c = st("gyroflow").crop
        if type(c) ~= "table" or not c.active then return end
        local under = false
        for _, name in ipairs(to or {}) do if name == "photo" then under = true end end
        for _, name in ipairs(v.stack) do
            if name == "photo" and not under then mp.commandv("script-message-to", "gyroflow", "crop", "no"); return end
        end
    end
    function v.back()
        local rest = {}
        for i = 1, #v.stack - 1 do rest[i] = v.stack[i] end
        pick.cancel(); leaving(rest)
        if #v.stack > 1 then start(v.top(), v.stack[#v.stack - 1], -1); table.remove(v.stack) end
    end
    function v.home() pick.cancel(); leaving({ "home" }); start(v.top(), "home", -1); v.stack = { "home" } end
    -- An animation's share done (0..1, eased), or nil when none runs for what's drawn now
    local function share(dur)
        local a = v.anim
        if not a or a.to ~= v.top() then return nil end
        local e, done = ui.ease(a.t0, dur, mp.get_time())
        if done then return nil end
        return e
    end

    -- What the model needs, from the plugins' user-data
    function v.facts()
        local g, d, t, ws, c = st("gyroflow"), st("dlogm"), st("dji_telemetry"), st("workspace"), st("uwcolor")
        local here = ws.path == mp.get_property("path")
        local input = here and type(ws.input) == "table" and ws.input or {}
        local folder = here and type(ws.folder) == "table" and ws.folder or {}
        -- How the camera steadied it: an action camera's mode, or an iPhone's own (the gyroflow plugin's phones.lua)
        local phone = type(g.phone) == "table" and g.phone or nil
        local in_camera = type(g.in_camera) == "string" and g.in_camera ~= "" and g.in_camera
                          or phone and type(phone.how) == "string" and phone.how or nil
        local cam = type(g.camera_answers) == "table" and g.camera_answers or {}
        local drone = type(t.subtitles) == "table" and t.subtitles.camera and true or false
        local optical = type(g.optical) == "table"
        local f = {
            project = g.kind == "project",
            log = d.log == true and d.curve ~= "uw", curve = true,
            hdr = (d.hdr or "") ~= "" and not d.log,
            can_auto = g.water == true or drone,
            gimbal = drone,
            answer = (input.underwater == "yes" or input.underwater == "no") and input.underwater or nil,
            -- the clip's own answer, Auto included: the question is answered
            own = (input.underwater == "yes" or input.underwater == "no" or input.underwater == "auto") and input.underwater or nil,
            folder = (folder.underwater == "yes" or folder.underwater == "no") and folder.underwater or nil,
            -- the answer kept for the camera on this computer, and the camera's name ("" not known yet)
            camera_answer = (cam.underwater == "yes" or cam.underwater == "no") and cam.underwater or nil,
            camera = type(g.camera) == "string" and g.camera ~= "" and g.camera or nil,
            -- an iPhone's own denoise: "strong", "normal" (an old one: it needs it), "none" (it denoised it itself)
            phone_dn = phone and phone.denoise or nil,
            -- (a picture already straight, an iPhone's: its focal length is the lens, nothing to correct, the motion
            -- measured from the picture with it)
            lens = g.available == true or (type(g.lens) == "table" and g.lens.focal_only == true),
            -- (a curated lens without the rolling shutter's readout: Measure readout, Anton 2026-12-16)
            no_readout = type(g.lens) == "table" and g.lens.lacks_readout == true,
            zoom_varies = in_camera ~= nil and (in_camera:find("Boost") ~= nil or in_camera:find("RockSteady%+") ~= nil),
            in_camera = in_camera,
            gyro = g.motion == true and not optical,
            -- the camera steadied it and the player undoes that: its turn is there to be used (HERO12+ HyperSmooth)
            turn = g.motion == true and not optical and not g.unstabilized,
            measured = optical,
            -- both its own motion data and one measured from the picture: the source chooses (motion-source), from what
            -- plays, "camera" or "picture"
            both = g.motion_both == true,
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
            -- (off: the block's defaults, As recorded with the fringes left in; the Lens list's choice kept)
            lens = g.lens_mode ~= "off",
            stab = g.view ~= "off",
            dn = g.denoise == true,
            -- shown, where there's some, or switched on for this clip (then "on, but none": yellow)
            tele = t.visible == true and (t.available == true or t.asked == true),
        }
        -- A 360° clip (the view360 plugin shows it): no water question (not supported under water), its lens the
        -- camera's own, its motion in its frames (a 360 camera's own file); the 360° view on or off; its stabilization
        -- always follows something (there's no off), and the still frame's denoise doesn't apply to it
        local v360 = st("view360")
        if v360.available == true then
            f.is360, f.stamped = true, v360.stamped == true
            f.answer, f.own, f.folder, f.camera_answer, f.plays_flat, f.water = "no", "no", nil, nil, nil, nil
            f.lens, f.zoom_varies, f.in_camera, f.measured = true, false, nil, false
            f.gyro, f.turn = f.stamped, f.stamped
            f.on.lens, f.on.stab, f.on.dn = v360.active == true, true, false
        end
        return f, { g = g, d = d, t = t, c = c, uw = uw, ws = here and ws or {}, v = v360 }
    end

    local function lamp(u, cx, cy, kind)
        local s = u.s
        if kind == "nn" or kind == "lim" then
            u:shape(ui.circle_path(cx, cy, 4.2 * s), M.LAMP[kind], { fill = false, border = 1.6 * s })
        else
            u:shape(ui.circle_path(cx, cy, 5 * s), M.LAMP[kind] or M.LAMP.off)
        end
    end
    -- A blue word that opens or does something; at the right of x (the next x) or on a line of its own (the next y)
    local function link_at(u, x, cy, id, label, cmd)
        local s = u.s
        local tw = ui.text_width(label, 12, s)
        u:text(x, cy, label, { size = 12, color = u:hovered(id) and C.text or LINK })
        u:hit(x - 2 * s, cy - 9 * s, tw + 4 * s, 18 * s, id, cmd)
        return x + tw
    end
    local function link(u, x, y, id, label, cmd)
        link_at(u, x, y + 9 * u.s, id, label, cmd)
        return y + 20 * u.s
    end
    local function run(...) local a = { ... }; return function() mp.commandv(unpack(a)) end end
    local function open(name) return function() v.go(name) end end
    local outline -- the tour's outline (further down)

    -- The header: what the part is (Auto: set up for each clip by itself; the clip's name is the window's title), Tab
    -- at the right (how it closes and opens again). Over Home, the view's title and "‹ Home" (back). title, sub, key:
    -- another part's header in this look (the Playlist's)
    -- A view's header: "‹ <the one under it>" at the left, its title in the middle. Also for main.lua's parts opened
    -- from Home (the Project: back to Simple)
    function v.back_header(u, px, pw, t0, hh, title, back_to, fn)
        local s = u.s
        local i0 = #u.events + 1
        local cy = t0 + hh / 2 * s
        local back = "‹ " .. back_to
        local bw = ui.text_width(back, 13, s, true)
        u:text(px + 14 * s, cy, back, { size = 13, bold = true, color = u:hovered("simple:back") and C.text or LINK })
        u:hit(px + 8 * s, cy - 14 * s, bw + 14 * s, 28 * s, "simple:back", fn)
        -- In the middle when it fits there; else at the right, after the back link ("‹ Export video  Custom" was
        -- "C…"), cut a letter at a time only when even that's too narrow
        local room = pw - 2 * (bw + 24 * s)
        if ui.text_width(title, 13, s, true) <= room then
            u:text(px + pw / 2, cy, title, { size = 13, bold = true, align = 5 })
        else
            room = pw - bw - 14 * s - 16 * s - 16 * s
            while #title > 4 and ui.text_width(title, 13, s, true) > room do
                title = title:gsub("…$", ""):gsub("[^\128-\191][\128-\191]*$", "") .. "…"
            end
            u:text(px + pw - 16 * s, cy, title, { size = 13, bold = true, align = 6 })
        end
        local e = share(SLIDE)
        if e then ui.move(u.events, i0, #u.events, 0, 0, e) end
    end
    function v.header(u, px, pw, t0, hh, title, sub, key)
        local s = u.s
        local cy = t0 + hh / 2 * s
        if not title and #v.stack > 1 then
            local under = v.stack[#v.stack - 1]
            return v.back_header(u, px, pw, t0, hh, M.TITLES[v.top()] or v.top(),
                                 -- "‹ Advanced colour": the view under it, short
                                 under == "home" and "Home" or ((M.TITLES[under] or under):gsub(" settings$", "")),
                                 function() v.back() end)
        end
        title, sub, key = title or M.TITLE, sub or M.SUBTITLE, key or "Tab"
        local i0 = #u.events + 1
        local kw = u:kbd(px + pw - 16 * s, cy, key)
        u:text(px + 16 * s, cy, title, { size = 14, bold = true })
        local room = pw - 2 * 16 * s - kw - 8 * s - ui.text_width(title, 14, s, true) - 8 * s
        if ui.text_width(sub, 11, s) <= room then
            u:text(px + 16 * s + ui.text_width(title, 14, s, true) + 8 * s, cy + 1 * s, sub, { size = 11, color = C.dim })
        end
        local e = share(SLIDE)
        if e then ui.move(u.events, i0, #u.events, 0, 0, e) end
    end

    -- The clip's strip: the stars, Pick (and Reject), and its moments and tags, which open This clip. One line while
    -- the question shows under it (Pick, or Reject when rejected), else two
    local function strip(u, x, w, y, raw, one_line)
        local s = u.s
        local ws = raw.ws
        local tags = type(ws.tags) == "table" and ws.tags or nil
        local cy = y + 11 * s
        local cx = x
        if tags then
            local rating = tonumber(tags.rating) or 0
            for i = 1, 5 do
                local id = "simple:star:" .. i
                local on = i <= rating
                u:text(cx + 7 * s, cy, "★", { size = 15, align = 5, color = on and STAR_ON or (u:hovered(id) and C.dim or STAR_OFF) })
                u:hit(cx, cy - 10 * s, 15 * s, 20 * s, id, run("script-message-to", "workspace", "tag-rate", tostring(i == rating and 0 or i)))
                cx = cx + 15 * s
            end
            u:text(cx + 6 * s, cy, "·", { size = 12, color = STAR_OFF, align = 5 })
            cx = cx + 12 * s
            local function pick(id, label, on, color, value)
                local tw = ui.text_width(label, 12, s) + 8 * s
                if u:hovered(id) then u:box(cx, cy - 10 * s, tw, 20 * s, 5, C.field) end
                u:text(cx + 4 * s, cy, label, { size = 12, color = on and color or (u:hovered(id) and C.text or C.dim) })
                u:hit(cx, cy - 10 * s, tw, 20 * s, id, run("script-message-to", "workspace", "tag-pick", on and "none" or value))
                cx = cx + tw + 2 * s
            end
            if one_line then
                if tags.pick == "reject" then pick("simple:pick", "✕ Reject", true, REJECT, "reject")
                else pick("simple:pick", "✓ Pick", tags.pick == "accept", PICK, "accept") end
            else
                pick("simple:pick", "✓ Pick", tags.pick == "accept", PICK, "accept")
                pick("simple:reject", "✕ Reject", tags.pick == "reject", REJECT, "reject")
            end
        end
        -- What's kept with it: its moments, its tags (three, then how many more)
        local bits = {}
        local n = type(ws.moments) == "table" and #ws.moments or 0
        if n > 0 then bits[#bits + 1] = n == 1 and "1 moment" or (n .. " moments") end
        if tags and type(tags.list) == "table" and #tags.list > 0 then
            local t = {}
            for i = 1, math.min(3, #tags.list) do t[i] = "#" .. tags.list[i] end
            bits[#bits + 1] = table.concat(t, " ") .. (#tags.list > 3 and (" +" .. (#tags.list - 3)) or "")
        end
        local more = (#bits > 0 and table.concat(bits, " · ") or "Tags, moments") .. " ›"
        if one_line and tags then
            u:text(cx + 6 * s, cy, "·", { size = 12, color = STAR_OFF, align = 5 })
            cx = cx + 12 * s
            local room = x + w - cx
            -- (too long: cut a character at a time before "… ›"; cutting 5 bytes and adding "… ›", 7, never ended)
            if ui.text_width(more, 12, s) > room then
                local base = more:gsub(" ›$", "")
                repeat base = base:sub(1, -2):gsub("[\194-\244][\128-\191]*$", "")
                until #base == 0 or ui.text_width(base .. "… ›", 12, s) <= room
                more = base .. "… ›"
            end
            link_at(u, cx, cy, "simple:clip", more, open("clip"))
            return y + 26 * s
        end
        if tags then y = y + 22 * s end
        link_at(u, x, y + 9 * s, "simple:clip", more, open("clip"))
        return y + 26 * s
    end

    -- Under water? behind a flat port: shown until it's answered (the clip's own answer, Auto included, or the
    -- folder's), for every camera; Auto offered where the camera can tell, but not chosen (Anton 2026-12-11)
    local function answer(value)
        return function()
            -- The card folds into Input data's line, which flashes (and stays closed) once the answer is in
            v.fold = { h = v.card_h or 0, asked = mp.get_time() }
            mp.commandv("script-message-to", "gyroflow", "underwater", value)
            mp.commandv("script-message-to", "workspace", "input-keep", "underwater", value)
        end
    end
    local function asked(f) return not f.is360 and not f.project and f.own == nil and f.folder == nil and f.camera_answer == nil end
    local function water_card(u, x, w, y, f)
        local s = u.s
        local top = y
        local h0 = #u.events
        y = y + 8 * s
        u:text(x + 10 * s, y + 9 * s, "Under water?", { size = 13, bold = true })
        u:text(x + 10 * s + ui.text_width("Under water?", 13, s, true) + 6 * s, y + 9 * s, "behind a flat port", { size = 11, color = C.dim })
        y = y + 22 * s
        local opts = {}
        if model.auto_offered(f) then opts[#opts + 1] = { "Auto", answer("auto") } end
        opts[#opts + 1] = { "Yes", answer("yes") }
        opts[#opts + 1] = { "No", answer("no") }
        y = u:segmented(x + 10 * s, w - 20 * s, y, "simple:water", opts, nil)
        local note
        if f.water == "flat" then note = "Not answered: goes by Auto, the camera felt the water"
        elseif f.water == "air" then note = "Not answered: goes by Auto, above water"
        elseif f.can_auto then note = "Not answered: the camera hasn't felt water. In a housing? Answer for it"
        else note = "Not answered: plays " .. (model.flat(f) and "as under water" or "as above water") .. ". This camera doesn't sense water" end
        y = u:caption(x + 10 * s, w - 20 * s, y - 2 * s, note, { color = AMBER }) + 4 * s
        -- A camera never under water (Anton 2026-12-15, his iPhone): No for every clip of it, not asked again
        if f.camera then
            y = link(u, x + 10 * s, y - 4 * s, "simple:camera-no", "Never under water with this camera", function()
                v.fold = { h = v.card_h or 0, asked = mp.get_time() }
                mp.commandv("script-message-to", "gyroflow", "camera-set", "underwater", "no")
            end) + 2 * s
        end
        local hl = lit("water") or v.tour_hl == "master"
        u:box(x, top, w, y - top, 10, C.card, { border = (hl and 2 or 1) * s, border_color = hl and C.accent or C.line })
        table.insert(u.events, h0 + 1, table.remove(u.events))
        return y + 10 * s
    end

    -- Input data: one row, one light, collapsed; open, its lines in a fixed order (under water once answered, the
    -- lens, the motion, the orientation, the telemetry, the colour profile), each with what changes it
    local TURNS = { [0] = "as recorded", [90] = "turned 90° ↻", [180] = "upside down", [270] = "turned 90° ↺" }
    local function input_line(u, x, w, y, id, mark, text, action)
        local s = u.s
        local cy = y + 11 * s
        local color = mark == "!" and M.LAMP.warn or mark == "–" and C.dim or mark == "dim" and C.line or M.LAMP.on
        u:text(x + 5 * s, cy, mark == "dim" and "✓" or mark, { size = 13, bold = true, align = 5, color = color })
        -- (the action at the right edge: text is measured by an estimate, so a link right after it landed off)
        local aw = action and ui.text_width(action[1], 12, s) or 0
        local room = w - 18 * s - (action and (aw + 10 * s) or 0)
        local shown = text
        while #shown > 4 and ui.text_width(shown, 12, s) > room do shown = shown:sub(1, -6) .. "…" end
        u:text(x + 18 * s, cy, shown, { size = 12, color = C.label })
        if action then link_at(u, x + w - aw, cy, "simple:in:" .. id, action[1], action[2]) end
        return y + 22 * s
    end
    local function input_data(u, x, w, y, f, raw)
        local s = u.s
        local items, green = model.input(f)
        local bad = {}
        for _, it in ipairs(items) do bad[it.id] = it.bad end
        local id = "simple:input"
        local h = 34 * s
        if lit("input") then u:box(x - 6 * s, y, w + 12 * s, h, 6, C.card, { border = 2 * s, border_color = C.accent })
        elseif u:hovered(id) then u:box(x - 6 * s, y, w + 12 * s, h, 6, C.card) end
        lamp(u, x + 5 * s, y + h / 2, green and "on" or "warn")
        u:text(x + 18 * s, y + h / 2, "Input data", { size = 13, bold = true })
        u:text(x + w - 18 * s, y + h / 2, green and "Complete" or "Incomplete", { size = 12, align = 6, color = green and C.dim or M.LAMP.warn })
        u:chevron(x + w - 6 * s, y + h / 2, v.input_open, C.dim)
        u:hit(x - 6 * s, y, w + 12 * s, h, id, function() v.input_open = not v.input_open end)
        y = y + h
        if not v.input_open then return y + 4 * s end
        local ix, iw = x + 13 * s, w - 13 * s
        local function to(view) return function() v.go(view) end end
        -- Under water, once answered (the question asks it above till then)
        if not asked(f) and not f.project and not f.is360 then
            local a = f.own or f.folder or f.camera_answer
            local what = a == "auto" and ("Auto, " .. (model.flat(f) and "yes" or "no")) or a
            local whose = f.own == nil and (f.folder and ", the folder's answer" or ", the camera's answer") or ""
            y = input_line(u, ix, iw, y, "water", "✓", "Under water: " .. what .. whose, { "Change", to("inwater") })
            -- The folder's answer and the camera's: given, or forgotten
            if f.own and f.own ~= "auto" and f.own ~= f.folder then
                y = link(u, ix + 18 * s, y - 4 * s, "simple:folder-set", "Same for the whole folder",
                         run("script-message-to", "workspace", "folder-set", "underwater", f.own))
            elseif f.folder then
                y = link(u, ix + 18 * s, y - 4 * s, "simple:folder-forget", "Forget for the folder",
                         run("script-message-to", "workspace", "folder-set", "underwater", "forget"))
            end
            if f.camera and f.own and f.own ~= "auto" and f.own ~= f.camera_answer then
                y = link(u, ix + 18 * s, y - 4 * s, "simple:camera-set", "Same for every clip of this camera",
                         run("script-message-to", "gyroflow", "camera-set", "underwater", f.own))
            elseif f.camera and f.camera_answer then
                y = link(u, ix + 18 * s, y - 4 * s, "simple:camera-forget", "Forget for this camera",
                         run("script-message-to", "gyroflow", "camera-set", "underwater", "forget"))
            end
        end
        -- The camera, as Gyroflow or the file's tags name it, and which of a phone's cameras recorded it
        local g = raw.g
        if not f.is360 and type(g.lens) == "table" then
            local cam = (g.lens.camera or ""):gsub("^%s+", "")
            y = input_line(u, ix, iw, y, "camera", cam ~= "" and "dim" or "–", cam ~= "" and ("Camera: " .. cam) or "Camera: not named in the file")
            -- (a phone's own camera on a line of its own: "telephoto camera, 77 mm" didn't fit beside the name)
            if cam ~= "" and g.lens.phone then y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, g.lens.phone) end
        end
        -- A lens without the rolling shutter's readout (Anton 2026-12-16: a drone's skewed on sharp turns): said, and
        -- measured on this clip when asked, the lens kept as it is, saved for its mode (gyroflow measure.lua lens-readout)
        local function readout_line(y)
            if not f.no_readout then return y end
            local job = type(g.lens_job) == "table" and g.lens_job or nil
            if job and job.kind == "readout" and job.state == "running" then
                return u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, string.format("Measuring its readout on the clip's sharpest turns… %d %%",
                                                                                     math.floor((tonumber(job.fraction) or 0) * 100)))
            end
            local mode = type(g.lens) == "table" and g.lens.mode_key or nil
            y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, "No readout in it: fast turns skew. Measured on this clip, it's saved for every clip of "
                          .. tostring(mode or "this camera mode"), { color = "0B9EF5" })
            return link(u, ix + 18 * s, y - 4 * s, "simple:readout", "Measure readout", run("script-message-to", "gyroflow", "lens-readout"))
        end
        -- The lens
        if f.is360 then
            -- A 360 camera's own: its lenses, stitched here; its motion in each frame
            local rig = type(g.rig360) == "table" and g.rig360 or {}
            local cam = ((rig.brand or "") .. " " .. (rig.model or "")):gsub("^%s+", ""):gsub("%s+$", "")
            y = input_line(u, ix, iw, y, "lens", "✓", "Lens: " .. (cam ~= "" and (cam .. ", stitched here") or "the camera's own"))
            y = input_line(u, ix, iw, y, "motion", f.stamped and "✓" or "–", f.stamped and "Motion: the camera's gyro" or "Motion: none in the frames")
        elseif f.zoom_varies then
            y = input_line(u, ix, iw, y, "lens", "!", "Lens: changes as it goes, not supported yet")
            y = u:caption(ix + 18 * s, iw - 18 * s, y, "Next dive: HyperSmooth On instead of AutoBoost, RockSteady instead of RockSteady+")
        elseif type(g.lens) == "table" and g.lens.focal_only and (g.lens.lens or "") ~= "" then
            -- A picture the camera already made straight (an iPhone's: curated_lenses.json): a focal length is all
            -- there is to know, nothing to correct
            local how = g.lens.lens:match("focal length only, (.*)$") or g.lens.lens
            y = input_line(u, ix, iw, y, "lens", f.no_readout and "!" or "✓", "Lens: straight already", { "Change", to("inlens") })
            y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, how)
            y = readout_line(y)
        elseif f.measured and type(g.optical) == "table" and (g.optical.lens or "") ~= ""
               and tostring(g.optical.lens):gsub("_", " ") ~= (type(g.lens) == "table" and tostring(g.lens.lens or "") or ""):gsub("_", " "):gsub(", for this clip only$", "") then
            -- Its motion measured from the picture plays with the lens it was measured with, whatever the lens set now
            -- (one forgotten or changed since: Anton's IMG_3606, 2026-12-15, "Lens: not known" while it played steady)
            local now = type(g.lens) == "table" and tostring(g.lens.lens or ""):gsub(", for this clip only$", "") or ""
            y = input_line(u, ix, iw, y, "lens", "✓", "Lens: " .. tostring(g.optical.lens):gsub("_", " "), { "Change", to("inlens") })
            y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, now ~= "" and ("Its motion was measured with it; the lens set now is " .. now .. ": Measure again to use it")
                                                               or "Its motion was measured with it; no lens is set for this clip or its mode", { color = "0B9EF5" })
            if now ~= "" then
                y = link(u, ix + 18 * s, y - 4 * s, "simple:measure-again", "Measure the motion again", run("script-binding", "gyroflow/measure-motion"))
            end
        elseif f.lens then
            local l = type(g.lens) == "table" and g.lens or {}
            local name = (l.lens or "") ~= "" and l.lens ~= "in the file" and l.lens or (l.camera or ""):gsub("^%s+", "")
            y = input_line(u, ix, iw, y, "lens", f.no_readout and "!" or "✓", "Lens: " .. (name ~= "" and name or "known"), { "Change", to("inlens") })
            y = readout_line(y)
            -- Where it comes from (the expert Source tab's words, Anton 2026-12-14)
            if l.from == "clip" then
                y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, "Tried on this clip only: its mode's other clips keep theirs", { color = C.saved })
            elseif not f.project and l.from ~= "file" and l.lens ~= "in the file" and (l.camera or "") ~= "" then
                y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, "Kept for every clip of " .. tostring(l.mode_key or "this mode"))
            end
        else
            local l = type(g.lens) == "table" and g.lens or {}
            y = input_line(u, ix, iw, y, "lens", bad.lens and "!" or "–", "Lens: not known")
            -- Why, plainly: what Gyroflow's database has of the camera (lens_pick::missing); else the lens type it was
            -- recorded in (or given) when it's named, and the camera's own number for the mode, for trying lenses on it
            local why = l.missing
            local what = l.type_label and (l.type_label .. (l.mode and (", mode " .. l.mode) or "")) or l.mode and ("mode " .. l.mode) or nil
            if why and why ~= "" then
                y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, why)
            elseif what or (l.camera or "") ~= "" then
                y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, "No ready lens" .. (what and (" (" .. what .. ")") or "")
                              .. ((l.camera or "") ~= "" and (" for the " .. (l.camera:gsub("^%s+", ""))) or ""))
            end
            y = u:button(ix + 18 * s, iw - 18 * s, y, "simple:lens", "Find the lens…", to("inlens"), { primary = true })
        end
        -- The motion
        if f.is360 then
            -- (above, with the lens)
        elseif f.both then
            -- Both in the clip: the choice right here (Anton 2026-12-14), the same as Advanced stabilization's
            y = input_line(u, ix, iw, y, "motion", "✓", "Motion: " .. (f.measured and "measured from the picture" or "the camera's gyro"),
                           { "Change", to("inmotion") })
            y = M.motion_switch(u, ix + 18 * s, iw - 18 * s, y, f, "simple:motion")
        elseif f.measured then
            y = input_line(u, ix, iw, y, "motion", "✓", "Motion: measured from the picture", { "Change", to("inmotion") })
        elseif f.gyro then
            y = input_line(u, ix, iw, y, "motion", bad.motion and "!" or "✓",
                           "Motion: " .. ((model.steadied(f) and not f.turn) and "gyro, the camera's turn not known" or "the camera's gyro"),
                           { "Change", to("inmotion") })
        elseif model.steadied(f) and not bad.motion then
            y = input_line(u, ix, iw, y, "motion", "✓", "Motion: the camera steadied it")
        else
            y = input_line(u, ix, iw, y, "motion", bad.motion and "!" or "–", "Motion: none in this file")
            y = u:button(ix + 18 * s, iw - 18 * s, y, "simple:measure", "Estimate the motion from the picture", "script-binding gyroflow/measure-motion",
                         { primary = f.lens, disabled = not f.lens })
            if not f.lens then y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, "Waits for the lens") end
        end
        -- How the camera was held
        if not f.project and not f.is360 then
            local turn = tonumber(g.rotation) or 0
            y = input_line(u, ix, iw, y, "turn", turn == 0 and "dim" or "✓", "Orientation: " .. (TURNS[turn] or (turn .. "°")), { "Change", to("inturn") })
            local ft = tonumber(g.file_rotation) or 0
            if ft ~= 0 then
                y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, "The file says it's turned " .. ft .. "°: shown upright, and turned more by this")
            end
        end
        -- The telemetry
        if f.telemetry then
            y = input_line(u, ix, iw, y, "tele", "✓", "Telemetry: " .. (env.camera and env.camera(raw.t.model) and ("from the " .. env.camera(raw.t.model)) or "in the file"))
        else
            y = input_line(u, ix, iw, y, "tele", bad.telemetry and "!" or "–", "Telemetry: none in this file")
        end
        -- The colour profile: the log curve, or none
        if f.log then
            local by_hand = type(raw.ws.input) == "table" and raw.ws.input.curve ~= nil and raw.ws.input.curve ~= "auto"
            y = input_line(u, ix, iw, y, "curve", "✓", "Colour profile: " .. (f.mode or "log") .. (by_hand and " (set by hand)" or ""), { "Change", to("incurve") })
        elseif f.hdr then
            y = input_line(u, ix, iw, y, "curve", "✓", "Colour profile: " .. (f.mode or "HDR"), { "Change", to("incurve") })
            local prof = raw.d and raw.d.dv_profile
            if prof and prof ~= "" then y = u:caption(ix + 18 * s, iw - 18 * s, y - 4 * s, "Dolby Vision profile " .. tostring(prof)) end
        else
            y = input_line(u, ix, iw, y, "curve", "✓", "Colour profile: standard", { "+ Add log curve", to("incurve") })
        end
        return y + 6 * s
    end

    -- Each aspect: its switch's command, given whether it's on
    local function toggle(a, f, raw)
        if a == "lens" and f.is360 then return "script-message-to view360 view360 toggle" end
        if a == "color" then
            -- Log: the conversion off and on, the look and the screen's HDR kept (dlogm's color)
            if f.log then return "script-message-to dlogm color " .. (f.on.color and "off" or "on") end
            return "script-message-to dlogm uw-set uw toggle"
        elseif a == "lens" then return "script-message-to gyroflow lens-mode " .. (f.on.lens and "off" or "on")
        -- (on: the view it was in, Wide or Crop; "normal" put a Wide clip in Crop)
        elseif a == "stab" then return "script-message-to gyroflow view " .. (f.on.stab and "off" or "on")
        elseif a == "tele" then
            return "script-message-to dji_telemetry show " .. (f.on.tele and '{"visible":false}' or '{"visible":true}')
        end
        return "script-binding gyroflow/still"
    end
    -- Under water as it plays (the file says so, the answer, or unanswered and played as under water)
    local function under_water(f, raw) return model.flat(f) or raw.t.water == "in" or f.plays_flat == true end
    -- What a row that works says it does. Colour: the look the file is in (dlogm's look), whatever the screen: an HDR
    -- look stays HDR on an SDR screen, macOS tones it down (Anton 2026-12-10: "to SDR" for Dolby Vision in HDR read
    -- as EDR being off)
    local LOOKS = { hdr = "HDR", dv = "HDR · Dolby Vision", dvsdr = "SDR · Dolby Vision", tonemap = "SDR",
                    nbcu = "SDR (NBCU)", maker = "SDR (maker's LUT)" }
    local LEVELS = { weak = "Weak", medium = "Medium", strong = "Strong" }
    -- The frame's shape after Lens & frame's line: its aspect, and a little frame (▭, or ▯ upright)
    local function frame_of(g)
        local a = type(g.frame_aspect) == "string" and g.frame_aspect ~= "original" and g.frame_aspect or g.source_aspect
        if type(a) ~= "string" then return "" end
        local fw, fh = a:match("^(%d+):(%d+)$")
        return " · " .. a .. ((fw and tonumber(fw) < tonumber(fh)) and " ▯" or " ▭")
    end
    local DOING = {
        -- (the underwater colour without its look: with it, the line was cut short)
        color = function(raw, f)
            if not f.log then return (f.mode or "SDR") .. " · underwater colour" end
            return (env.curve_name and env.curve_name(raw.d.curve) or "Log") .. " to " .. (LOOKS[raw.d.look or ""] or "HDR")
        end,
        -- The projection it's straightened into, the chromatic aberration (under water: above it there's none) and
        -- the frame's shape
        lens = function(raw, f)
            if f.is360 then
                -- What it follows, the projection, the field of view
                local p = raw.v.projection
                for _, r in ipairs(PROJ360) do if r[1] == p then p = r[2] end end
                local follows = "Level"
                for _, h in ipairs(FOLLOWS) do if f.stamped and h[1] == raw.v.heading then follows = "Follows the " .. h[2]:lower() end end
                -- (the projection only when not Auto, the takes in Advanced and Export's list: the line is short)
                return follows .. ((p and p ~= "Auto") and (" · " .. tostring(p)) or "") .. string.format(" · %.0f°", tonumber(raw.v.fov) or 100)
            end
            local kind = "Straightened"
            if env.lens_rows and raw.g.available == true then
                local rows, chosen = env.lens_rows(raw.g, under_water(f, raw))
                for _, r in ipairs(rows) do if r.kind == chosen then kind = r.label end end
            end
            if raw.g.chromatic_available ~= false and model.flat(f) then
                kind = kind .. (raw.g.chromatic ~= true and " · CA kept" or raw.g.chromatic_skip == true and " · CA off at this quality" or " · CA removed")
            end
            return kind .. frame_of(raw.g)
        end,
        stab = function(raw, f)
            if f.is360 then
                for _, h in ipairs(FOLLOWS) do
                    if h[1] == raw.v.heading then return "Follows the " .. h[2]:lower() .. " · horizon level" end
                end
                return "Horizon level"
            end
            return (raw.g.view == "wide" and "Wide" or "Crop") .. " · " .. (LEVELS[raw.g.level] or "Medium")
        end,
        dn = function(raw) return raw.g.denoise_strong and "Denoised · strong" or "Denoised" end,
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
        local off = not f.on[a] or not f.master
        if a == "color" then
            if f.log then
                y = u:caption(x, w, y, (f.mode or "Log") .. " converted for the screen")
            -- The underwater colour, its own box (Anton 2026-12-10): on by itself for a GoPro's SDR clip under water
            -- (uwcolor.conf on=auto), where the clip can have it (plain SDR)
            elseif raw.c.ok == true then
                y = u:checkbox(x, w, y, "simple:uw", "Underwater colour correction", raw.uw, "script-message-to dlogm uw-set uw toggle", not f.master)
                y = u:caption(x + 22 * s, w - 22 * s, y, raw.uw and "The green and brown taken out, the water blue" or "As the camera recorded it")
            else
                y = u:caption(x, w, y, "As the camera recorded it")
            end
        elseif a == "lens" and f.is360 then
            -- The 360° view: what it follows (the modes this clip lacks, no GPS: the way, north, greyed out; a take
            -- recording or the recording playing holds it), and looking ahead again. The projection, the field of view
            -- and the rest are in its Advanced panel (the wheel or a pinch on the video zooms)
            local vv = raw.v
            local modes = type(vv.modes) == "table" and vv.modes or nil
            local r = type(vv.recording) == "table" and vv.recording or {}
            local locked = r.taking == true or r.playing == true
            local opts, at = {}, nil
            for i, h in ipairs(FOLLOWS) do
                local has = h[1] == "camera" or h[1] == "world" or (modes and type(modes[h[1]]) == "table" and modes[h[1]].available == true)
                opts[i] = { h[2], "script-message-to view360 view360-heading " .. h[1], not has }
                if vv.heading == h[1] then at = i end
            end
            y = u:segmented(x, w, y, "simple:follows", opts, at, off or not f.stamped or locked)
            local note = "Only your head turns: no motion data in this clip"
            if f.stamped then
                for _, h in ipairs(FOLLOWS) do if h[1] == vv.heading then note = h[3] end end
                -- The world held by GPS only where there's some: else the gyro's drift turns it slowly
                local wm = modes and type(modes.world) == "table" and modes.world or {}
                if vv.heading == "world" and not wm.held_by then
                    note = "Where the camera first looked; drifts slowly (no GPS)"
                end
                if locked then note = (r.taking and "Recording" or "Playing the recording") .. ": it keeps what it follows" end
                local m = modes and modes[vv.heading]
                if type(m) == "table" and m.available ~= true and m.why then note = tostring(m.why) end
            end
            -- (Look ahead again, as a double click does: with the mouse's part in Advanced 360°)
            y = u:caption(x, w, y, note)
        elseif a == "lens" then
            -- The lens: as the camera recorded it, or corrected into Linear or a fisheye (over a Gyroflow project its own
            -- first; under water, last, as recorded with the water's distortion)
            if env.lens_rows and raw.g.available == true then
                local rows, chosen = env.lens_rows(raw.g, under_water(f, raw))
                y = u:select_row(x, w, y + 2 * s, "simple:projection", "Lens", rows, chosen,
                                 { disabled = off, field = math.floor(w * 0.56) })
            end
            local wet = model.flat(f)
            y = u:switch(x, w, y, "simple:fringes", "Remove chromatic aberration", raw.g.chromatic == true and wet, "script-message-to gyroflow chromatic toggle",
                         nil, off or not raw.g.chromatic_available or not wet)
            if not wet then y = u:caption(x, w, y - 4 * s, "Under water only: above it there is none")
            -- Left as recorded at Fastest (the clip's own switch stays as it is)
            elseif raw.g.chromatic_skip == true and raw.g.chromatic == true then
                y = u:caption(x, w, y - 4 * s, "Not allowed at this quality: Quality › Custom…", { color = AMBER })
            end
        elseif a == "stab" then
            -- Crop: zoomed in so no edge shows; Wide: the whole picture, the edges filled. Taken from the view it's in, or
            -- was in before it was turned off
            local view = raw.g.view ~= "off" and raw.g.view or raw.g.last_view or "wide"
            y = u:segmented(x, w, y, "simple:view", { { "Crop", "script-message-to gyroflow view normal" }, { "Wide", "script-message-to gyroflow view wide" } },
                            view == "wide" and 2 or 1, off) + 2 * s
            local lv = { weak = 1, medium = 2, strong = 3 }
            y = u:segmented(x, w, y, "simple:level", { { "Weak", "script-message-to gyroflow level weak" }, { "Medium", "script-message-to gyroflow level medium" },
                                                       { "Strong", "script-message-to gyroflow level strong" } }, lv[raw.g.level], off)
            -- Horizon lock, where the motion has gravity in it (gyro data; not measured from the picture, not a project's)
            if raw.g.motion and type(raw.g.optical) ~= "table" and raw.g.kind ~= "project" then
                y = u:switch(x, w, y, "simple:horizon", "Horizon lock", raw.g.horizon_lock == "yes",
                             "script-message-to gyroflow horizon-lock " .. (raw.g.horizon_lock == "yes" and "no" or "yes"), nil, off)
            end
        elseif a == "tele" then
            -- Four of the overlay's lines (the rest in Advanced telemetry): depth under water, height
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
            local toff = off or not f.telemetry
            local any = false
            local function line(id, label, on, cmd)
                any = true
                y = u:checkbox(x, w, y, "simple:tele:" .. id, label, on == true, cmd, toff)
            end
            if dh_has then
                line("dh", uw and "Depth" or "Height", dh, dh and fields({ "depth", "height", "altitude" }, false) or fields(dh_on, true))
            end
            if has.water then line("water", "In or out of water", shown.water, fields({ "water" }, not shown.water)) end
            if has.exposure then line("photo", "Exposure (ISO, shutter, aperture)", shown.exposure, fields({ "exposure" }, not shown.exposure)) end
            if has.speed then line("speed", "Speed", shown.speed, fields({ "speed" }, not shown.speed)) end
            if not any then
                y = u:caption(x, w, y, f.telemetry and "Nothing more to pick in this clip" or "None in this file")
            end
        elseif a == "dn" and f.is360 then
            y = u:caption(x, w, y, "Denoise isn't made for 360° clips yet")
        elseif a == "dn" then
            if f.iso then
                local m = math.floor(f.iso.at / 60)
                y = u:caption(x, w, y, string.format("ISO reached %d at %d:%02d", f.iso.max, m, math.floor(f.iso.at - 60 * m))
                    .. (f.iso_threshold and string.format(" · denoised from ISO %d (not measured yet)", f.iso_threshold) or ""))
            end
            y = u:switch(x, w, y, "simple:strong", "Strong", raw.g.denoise_strong == true, "script-message-to gyroflow denoise-strong toggle", nil, off)
        end
        -- The block's Advanced panel (not inside it, where the block is shown open)
        local adv = ADVANCED[a]
        if f.is360 and (a == "stab" or a == "lens") then
            -- 360: everything else of the view in its Advanced panel
            if a == "lens" and v.top() == "home" then
                y = link(u, x, y + 2 * s, "simple:reframe", "Advanced 360° settings ›", function() v.go("reframe") end)
            end
        elseif adv and v.top() == "home" then
            y = link(u, x, y + 2 * s, "simple:adv:" .. a, adv[1] .. " ›", function() v.go("adv:" .. a) end)
        end
        return y
    end

    -- A block: its light, its name and a chevron (it opens), its switch, and the line saying what it does
    local function block(u, x, w, y, a, f, raw)
        local s = u.s
        local l = model.light(f, a, DOING[a](raw, f))
        local id = "simple:row:" .. a
        local h = 42 * s
        local open_ = v.open_row == a
        if u:hovered(id) then u:box(x - 6 * s, y, w - 40 * s, h, 6, C.card) end
        lamp(u, x + 5 * s, y + 14 * s, l.lamp ~= "" and l.lamp or "off")
        u:text(x + 18 * s, y + 14 * s, (f.is360 and a == "lens") and "360° view" or model.NAMES[a], { size = 13, bold = true })
        -- A chevron after the names, one column for the five: the block opens (Anton 2026-12-10: nothing said so)
        local names_w = 0
        for _, n in pairs(model.NAMES) do names_w = math.max(names_w, ui.text_width(n, 13, s, true)) end
        u:chevron(x + 18 * s + names_w + 12 * s, y + 14 * s, open_, u:hovered(id) and C.text or C.dim)
        local text = l.text
        while #text > 4 and ui.text_width(text, 11, s) > w - 80 * s do text = text:sub(1, -6) .. "…" end
        u:text(x + 18 * s, y + 31 * s, text, { size = 11, color = l.lamp == "warn" and M.LAMP.warn or C.dim })
        u:hit(x - 6 * s, y, w - 40 * s, h, id, function() v.open_row = (not open_) and a or nil end)
        -- The switch, never locked; dimmed while Enhancements is off. A 360° clip's stabilization and denoise have
        -- none: view360 always follows something, and the still frame isn't made for the sphere
        y = y + h
        if f.is360 and (a == "stab" or a == "dn") then
            if open_ then y = inside(u, x + 18 * s, w - 18 * s, y, a, f, raw) + 4 * s end
            return y
        end
        y = y - h
        local tw, th = 32 * s, 18 * s
        local tx, cy = x + w - tw, y + 14 * s
        local on = f.on[a] == true
        u:box(tx, cy - th / 2, tw, th, 9, on and C.accent or C.line, { alpha = f.master and "00" or "80" })
        u:shape(ui.circle_path(on and (tx + tw - th / 2) or (tx + th / 2), cy, 7 * s), C.knob, { alpha = f.master and "00" or "80" })
        u:hit(tx - 4 * s, y, tw + 8 * s, h, "simple:on:" .. a, toggle(a, f, raw))
        y = y + h
        if open_ then y = inside(u, x + 18 * s, w - 18 * s, y, a, f, raw) + 4 * s end
        return y
    end

    -- The tour's outline round a part of the panel
    outline = function(u, x, w, top, bottom)
        local s = u.s
        u:box(x - 8 * s, top, w + 16 * s, bottom - top, 8, C.accent, { fill = false, border = 2 * s })
    end

    -- Quality: Fastest · Balanced · Best (gyroflow's steps.lua) · Custom (anything else: set one by one, or Fast);
    -- Custom opens the settings it's made of (Custom quality, simpleadv.lua)
    local OFF = { fastest = "denoise, CA off" }
    local function quality(u, x, w, y, f, raw)
        local s = u.s
        local step = f.quality
        local custom = step == nil or step == "fast"
        u:text(x, y + 10 * s, "Quality", { size = 13, bold = true })
        local note = custom and "your own settings" or OFF[step] or "everything on"
        u:text(x + w, y + 10 * s, note, { size = 11, align = 6, color = OFF[step] and AMBER or C.dim })
        local opts, at = {}, nil
        for i, name in ipairs(QUALITY_ROW) do
            opts[i] = { QUALITY[name], "script-message-to gyroflow quality-step " .. name }
            if name == step then at = i end
        end
        local edit = function() if v.top() ~= "quality" then v.go("quality") end end
        -- "Custom…": it opens a view of its own (Anton 2026-12-12)
        opts[#opts + 1] = { "Custom…", edit }
        if custom then at = #opts end
        y = u:segmented(x, w, y + 22 * s, "simple:quality", opts, at, false)
        if custom then
            -- (the chosen segment isn't clickable: its words open it)
            u:hit(x + w * 3 / 4, y - 36 * s, w / 4, 30 * s, "simple:quality:custom", edit)
            local g = raw.g
            local sum = (RESOLUTION[tostring(g.resolution or "")] or tostring(g.resolution or "Auto")) .. " · denoise " .. tostring(g.temporal_denoise or "light")
                        .. " · CA " .. (g.chromatic_skip == true and "kept" or "removed")
            u:text(x, y + 6 * s, sum, { size = 12, color = C.dim })
            link_at(u, x + ui.text_width(sum, 12, s) + 6 * s, y + 6 * s, "simple:quality:edit", "Edit ›", edit)
            y = y + 18 * s
        end
        return y
    end

    -- Home
    local function home(u, x, w, y)
        local s = u.s
        local f, raw = v.facts()
        local ask = asked(f)
        y = strip(u, x, w, y - 6 * s, raw, ask)
        local master_top = y
        local below = #u.events + 1
        local shared = nil
        if ask then
            local c0 = y
            y = water_card(u, x, w, y, f)
            v.card_h = y - c0
        elseif v.fold and not v.fold.t0 then
            -- The answer is in: the card's room closes, Input data flashes
            if mp.get_time() - v.fold.asked < 3 then
                v.fold.t0 = mp.get_time()
                v.lit = { what = "input", till = v.fold.t0 + FLASH }
                tick(FLASH + 0.05)
            else v.fold = nil end
        end
        y = input_data(u, x, w, y, f, raw)
        -- Enhancements: the player's switch over the blocks (the h compare, #363)
        u:divider(x, w, y + 2 * s)
        local mt = y + 4 * s
        y = u:switch(x, w, y + 8 * s, "simple:master", "Enhancements", f.master, "script-message-to gyroflow afp-compare toggle", "h")
        local cap = f.master and "all on as set below" or "off: as the camera recorded"
        u:text(x + w - 32 * s - 8 * s - 26 * s, y - 17 * s, cap, { size = 11, align = 6, color = C.dim })
        if v.tour_hl == "master" then outline(u, x, w, ask and master_top or mt, y) end
        local rows_top = y
        for _, a in ipairs(model.ASPECTS) do
            if f.is360 and a == "stab" then goto next_row end
            local top = y
            local j0 = #u.events + 1
            y = block(u, x, w, y, a, f, raw)
            v.at["row:" .. a] = { x = x, y = top }
            -- Back from its Advanced panel: the block flies down to its place
            if v.anim and (v.anim.from == "adv:" .. a or (a == "lens" and v.anim.from == "reframe")) and v.at.adv then
                shared = { j0, #u.events, 0, v.at.adv - top }
            end
            if v.tour_hl == "row:" .. a then outline(u, x, w, top, y) end
            ::next_row::
        end
        if v.tour_hl == "rows" then outline(u, x, w, rows_top, y) end
        -- Saving (docs/design/simple-panel.md, "Saving"): once something differs from what the clip opened with (its
        -- saved settings, else the defaults), Save · Revert; otherwise Reset to defaults. Under it, the transform's
        -- settings as the default for new clips (gyroflow's remember)
        if raw.ws.path then
            local half = (w - 8 * s) / 2
            y = y + 8 * s
            if raw.ws.changes == true then
                u:button(x, half, y, "simple:save", "Save", "script-message-to workspace changes-save", { primary = true })
                y = u:button(x + half + 8 * s, half, y, "simple:undo", "Revert", "script-message-to workspace changes-undo")
            else
                y = u:button(x, w, y, "simple:defaults", "Reset to defaults", "script-message-to workspace changes-defaults")
            end
            -- Where its settings are kept (the expert Transform tab's "Transform defined in", Anton 2026-12-14)
            local KEPT = { source = "Settings kept with this clip", moment = "Settings kept in this moment", preview = "Settings kept in this clip preview" }
            local from = raw.ws.view_from
            y = u:caption(x, w, y - 4 * s, KEPT[from] or "Nothing saved for this clip yet")
            y = link(u, x, y - 4 * s, "simple:remember", "Set as default for new clips", "script-message-to gyroflow remember")
        end
        u:divider(x, w, y + 4 * s)
        local q_top = y + 6 * s
        local j0 = #u.events + 1
        v.at.quality = { x = x, y = y + 12 * s }
        y = quality(u, x, w, y + 12 * s, f, raw)
        if v.anim and v.anim.from == "quality" and v.at.quality_view then
            shared = { j0, #u.events, 0, v.at.quality_view - v.at.quality.y }
        end
        if v.tour_hl == "quality" then outline(u, x, w, q_top, y) end
        u:divider(x, w, y + 4 * s)
        y = y + 12 * s
        local half = (w - 8 * s) / 2
        local keep_top = y
        v.at.photo, v.at.export = { x = x, y = y }, { x = x + half + 8 * s, y = y }
        u:button(x, half, y, "simple:photo", "Save photo…", function() v.go("photo") end)
        -- Exporting: its share on the button, which opens the panel with Cancel export
        local g = raw.g
        if g.exporting then
            local share = math.max(0, tonumber(g.export_share) or 0)
            local bx = x + half + 8 * s
            u:box(bx, y, half, 30 * s, 6, C.field)
            u:box(bx, y, math.max(12 * s, half * share), 30 * s, 6, C.accent, { alpha = "60" })
            u:text(bx + half / 2, y + 15 * s, string.format("Exporting… %d %%", math.floor(share * 100)), { size = 12, align = 5 })
            u:hit(bx, y, half, 30 * s, "simple:export", function() v.go("export") end)
            y = y + 38 * s
        else
            y = u:button(x + half + 8 * s, half, y, "simple:export", "Export…", function() v.go("export") end)
        end
        if v.tour_hl == "keep" then outline(u, x, w, keep_top - 4 * s, y - 2 * s) end
        -- Shown when a clip starts or not (Tab, the bar's buttons and the right-click menu show or hide it for now)
        u:divider(x, w, y + 4 * s)
        y = y + 10 * s
        if env.on_startup then
            local on = env.on_startup()
            y = u:switch(x, w, y, "simple:startup", "Show panel on startup", on, function() env.set_on_startup(not on) end)
        end
        -- Help & about: the version, Keys, the reports, the links (the expert view's Support, Anton 2026-12-14)
        y = link(u, x, y - 2 * s, "simple:help", "Help & about ›", function() v.go("help") end)
        -- The card's room closing: what's under it rises into its place
        if v.fold and v.fold.t0 then
            local e, done = ui.ease(v.fold.t0, FOLD, mp.get_time())
            if done then v.fold = nil else ui.move(u.events, below, #u.events, 0, v.fold.h * (1 - e), 1) end
        end
        return y, shared
    end

    -- An Advanced panel's settings under its block, or Custom quality's (simpleadv.lua)
    local function adv_draw(u, x, w, y, what, f)
        return require('simpleadv').draw(u, x, w, y, what, {
            state = env.state, facts = f, go = function(view) v.go(view) end, tick = env.tick,
            look_title = env.look_title or function(_, l) return l end, look_note = env.look_note,
            subtitles = env.subtitles or function(_, _, _, _, yy) return yy end, key = env.key })
    end
    -- Done at the end of a view with nothing else that ends it (Anton 2026-12-13: "a Done button at the bottom of
    -- every sub-panel that has no button finishing it yet"): back where it was opened from, as ‹ does
    local function done(u, x, w, y, shared)
        local s = u.s
        y = y + 10 * s
        u:box(x, y, w, 1 * s, 0, C.divider)
        return u:button(x, w, y + 10 * s, "simple:done", "Done", function() v.back() end), shared
    end
    local function view(u, x, w, y)
        local top, s_ = v.top(), u.s
        if top == "clip" and env.clip then return done(u, x, w, env.clip(u, x, w, y)) end
        if top ~= "home" and top ~= "clip" then
            local f, raw = v.facts()
            if M.TITLES[top] and top:find("^in") then return pick.draw(u, x, w, y, top, f) end
            if (top == "photo" or top == "export" or top == "photo-quality" or top == "export-quality") and env.out then
                -- (Save photo and Export end in Cancel and their own button; Custom, opened from them, in Done)
                local custom = top == "photo-quality" or top == "export-quality"
                env.out.back = function() if #v.stack > 1 then table.remove(v.stack) end end
                env.out.go = function(name) v.go(name) end
                env.out.state = env.state
                u.shared = nil
                y = require('simpleout').draw(u, x, w, y, top, env.out)
                -- From Home: its button flies into the panel's own
                local sh, from = u.shared, v.at[top]
                if custom then return done(u, x, w, y) end
                if sh and from and v.anim and v.anim.from == "home" then return y, { sh[1], sh[2], from.x - sh[3], from.y - sh[4] } end
                return y
            end
            local a = top:match("^adv:(.+)$") or (top == "reframe" and "lens")
            if a and ADVANCED[a] then
                -- The block as on Home, open; then only its further settings (simpleadv.lua)
                local saved = v.open_row
                v.open_row = a
                local j0, yb = #u.events + 1, y
                y = block(u, x, w, y, a, f, raw)
                v.open_row = saved
                v.at.adv = yb
                local from = v.at["row:" .. a]
                local shared = (from and v.anim and v.anim.from == "home") and { j0, #u.events, 0, from.y - yb } or nil
                return done(u, x, w, adv_draw(u, x, w, y + 4 * s_, top == "reframe" and "reframe" or a, f), shared)
            end
            if top == "quality" then
                local j0, yq = #u.events + 1, y
                v.at.quality_view = yq
                y = quality(u, x, w, y, f, raw)
                local from = v.at.quality
                local shared = (from and v.anim and v.anim.from == "home") and { j0, #u.events, 0, from.y - yq } or nil
                return done(u, x, w, adv_draw(u, x, w, y + 4 * s_, "quality", f), shared)
            end
            -- The Dolby Vision trims, over Advanced colour
            if top == "dv" then return done(u, x, w, env.part and env.part("dv", u, x, w, y) or y) end
            -- Help & about: the version, Keys, the reports, Set up again, the links (main.lua's support part)
            if top == "help" then return done(u, x, w, env.part and env.part("support", u, x, w, y) or y) end
            v.home()
        end
        return home(u, x, w, y)
    end

    function v.part(u, x, w, y)
        if not mp.get_property("path") then return u:caption(x, w, y, "Nothing plays") end
        local i0 = #u.events + 1
        local y1, shared = view(u, x, w, y)
        -- The animation between views: what both show flies from where it was and the rest fades in; else the view
        -- slides in from its side (from the right going in, from the left coming back)
        local e = share(shared and FLY or SLIDE)
        if e then
            local n = #u.events
            if shared then
                -- The rest shows once what flies is past halfway; what flies is drawn over it
                local k = math.max(0, (e - 0.5) * 2)
                ui.move(u.events, i0, shared[1] - 1, 0, 0, k)
                ui.move(u.events, shared[2] + 1, n, 0, 0, k)
                ui.move(u.events, shared[1], shared[2], shared[3] * (1 - e), shared[4] * (1 - e), 1)
                for _ = shared[1], shared[2] do table.insert(u.events, table.remove(u.events, shared[1])) end
            else
                ui.move(u.events, i0, n, v.anim.dir * 36 * u.s * (1 - e), 0, e)
            end
        elseif v.anim and v.anim.to == v.top() and mp.get_time() - v.anim.t0 > FLY then
            v.anim = nil
        end
        return y1
    end

    return v
end

return M
