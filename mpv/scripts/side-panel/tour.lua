-- The tour (docs/design/simple-panel.md, step 6): the sample dive made better one step at a time, in the Simple panel.
-- The welcome card's sample tile arms it (M.arm) and plays the sample; as that file loads, the panel opens on Simple,
-- the clip is shown as the camera recorded it (the player off; colour on, stabilization, lens and denoise off) and a
-- coach card at the video's bottom left says what to do, step by step ("N OF 10"), with the part of the panel it's about
-- outlined (simpleview's v.tour_hl). Steps that ask for a switch wait for it: once it's on, the next comes 0.9 s later.
-- The sample (its first 12 s since 2026-12-10) loops, in the tour or not (M.init). Skip the tour, or the last step's Done, leaves every switch on.
--
-- Drawn in ASS in the panel's colors (ui.lua), on an overlay of its own, like the welcome card.
--
--   require('tour').init(env), from main.lua: env.facts() (simpleview's), env.open_panel(), env.highlight(what),
--   env.open_row(aspect or nil), env.redraw() (the panel)
--
-- Script messages (`script-message-to side_panel <message>`):
--   tour <n>|stop   show step n now over whatever plays (the picture rig, the tests), or end it

local mp = require 'mp'
local ui = require 'ui'

local M = {}
local C = ui.C
M.WAIT_AFTER = 0.9   -- s from the switch turned on to the next step
M.SETTLE = 1.0       -- s after the sample loads before it's set to as recorded (gyroflow publishes its state)

local platform = mp.get_property("platform") or ""
local function folder_words()
    return (platform == "darwin" and "Movies" or "Videos") .. " › Action Footage Player"
end

local function cmd(...) local a = { ... }; return function() mp.commandv(unpack(a)) end end

M.STEPS = {
    { title = "As your camera recorded it",
      text = "Grey, bent, shaking and grainy: a log clip straight from an Osmo Action 6. Ordinary players show it like this.",
      button = "Turn on Action Footage Player", press = cmd("script-message-to", "gyroflow", "afp-compare", "off"),
      hl = "master", wait = function(f) return f.master end },
    { title = "Colour",
      text = "The grey log is now in colour. It still shakes.",
      act = "Press Stabilization.", hl = "row:stab", wait = function(f) return f.on.stab end },
    { title = "Steady",
      text = "Held still, the picture shows what the shaking hid: the housing's glass bends the lines towards the edges.",
      act = "Press Lens correction.", hl = "row:lens", wait = function(f) return f.on.lens end },
    { title = "Straight, and now you see the grain",
      text = "The lines are straight again, and there's grain all over the water.",
      act = "Press Denoise.", hl = "row:dn", wait = function(f) return f.on.dn end },
    { title = "Clean",
      text = "The grain is gone and the reef keeps its detail.",
      act = "Grain left on open water? Switch on Stronger here.", hl = "row:dn", open = "dn" },
    { title = "The lights",
      text = "Green: improved. A grey-green ring: nothing to improve, the clip is fine as it is. Yellow: it needs improving, "
             .. "but something is missing; Input data above turns yellow too and lists what, in order.",
      hl = "rows" },
    { title = "If it stutters",
      text = "On a slower computer pick Fast. It stays steady and in colour; Denoise goes first, and its light turns amber.",
      hl = "quality" },
    { title = "The camera's mark",
      text = "The yellow mark on the bar below the video is where the camera's button was pressed while it recorded. "
             .. "Click it to go there." },
    { title = "Keep the best of it",
      text = "Save photo keeps the frame on screen as a photo; Export clip, a part of the clip as a video. Both as they "
             .. "play here: in colour, steady and clean.",
      hl = "keep" },
    { title = "Your own dives",
      text = function() return "Set the camera to log and turn its stabilization off, and every dive plays like this. "
                               .. "The sample stays in " .. folder_words() .. "." end,
      last = true },
}

local env = nil
local overlay = mp.create_osd_overlay("ass-events")
overlay.z = 16
local armed = nil        -- the sample's path, until it loads
local step = nil         -- the step shown, or nil: no tour
local waiting = nil      -- the timer to the next step
local hits, hover, captured = {}, nil, false
local view_before = nil  -- the stabilization's view before the tour turned it off
-- A waiting step counts its switch once it has seen it off (the switches the tour sets are sent, not set at once)
local seen_off = false

function M.active() return step ~= nil end
function M.step() return step end

local function facts()
    local ok, f = pcall(env.facts)
    return ok and f or nil
end

-- Every switch on again: the player, the stabilization, the lens, the denoise
local function all_on()
    local f = facts()
    mp.commandv("script-message-to", "gyroflow", "afp-compare", "off")
    if f and not f.on.stab then mp.commandv("script-message-to", "gyroflow", "view", view_before or "wide") end
    if f and not f.on.lens then mp.commandv("script-message-to", "gyroflow", "lens-mode", "corrected") end
    if f and not f.on.dn then mp.commandv("script-binding", "gyroflow/still") end
end

function M.stop(leave_on)
    if waiting then waiting:kill(); waiting = nil end
    if not step then return end
    if leave_on then all_on() end
    step = nil
    hover = nil
    if env then env.highlight(nil); env.open_row(nil); env.redraw() end
    M.render()
end

function M.go(n)
    if waiting then waiting:kill(); waiting = nil end
    step = n
    seen_off = false
    local st = M.STEPS[n]
    -- A switch that's on already and stays so (the tour shown over a clip as it plays): on after a moment
    if st.wait then
        mp.add_timeout(2, function()
            if step == n and not seen_off and not waiting then seen_off = true; M.check() end
        end)
    end
    env.open_panel()
    env.highlight(st.hl)
    env.open_row(st.open)
    env.redraw()
    M.render()
    M.check()
end

-- A waiting step: its switch on, the next one a moment later
function M.check()
    if not step or waiting then return end
    local st = M.STEPS[step]
    if not st.wait then return end
    local f = facts()
    if not f then return end
    if not st.wait(f) then seen_off = true; return end
    if seen_off then
        waiting = mp.add_timeout(M.WAIT_AFTER, function()
            waiting = nil
            if step and M.STEPS[step] == st then M.go(step + 1) end
        end)
        M.render()
    end
end

-- The sample loaded: shown as recorded, colour on, stabilization, lens and denoise off; then step 1
local function begin()
    local f = facts()
    if not f then return end
    local g = mp.get_property_native("user-data/gyroflow") or {}
    view_before = (g.view and g.view ~= "off") and g.view or nil
    if f.on.stab then mp.commandv("script-message-to", "gyroflow", "view", "off") end
    if f.on.dn then mp.commandv("script-binding", "gyroflow/still") end
    if f.on.lens then mp.commandv("script-message-to", "gyroflow", "lens-mode", "as-recorded") end
    mp.commandv("script-message-to", "gyroflow", "afp-compare", "on")
    -- compare's own card ("Let go of H") says what the coach card says, for a key nobody pressed
    mp.add_timeout(0.4, function()
        mp.commandv("script-message-to", "side_panel", "notify", '{"kind":"hide","id":"gyroflow:compare"}')
    end)
    M.go(1)
end

-- The welcome card's sample tile: the tour starts once this file loads
function M.arm(path) armed = path end

-- The card's buttons: what each step shows at its bottom
local function buttons(st)
    if st.last then
        return { { id = "tour:done", label = "Done", cmd = function() M.stop(true) end, primary = true },
                 { id = "tour:camera", label = "Camera settings", cmd = function() package.loaded.welcome.camera_settings() end },
                 { id = "tour:feedback", label = "Send feedback", cmd = function() package.loaded.welcome.feedback() end } }
    end
    if st.button then
        return { { id = "tour:press", label = st.button, cmd = st.press, primary = true } }
    end
    if st.wait then return {} end
    return { { id = "tour:next", label = "Next", cmd = function() M.go(step + 1) end, primary = true } }
end

-- What it draws in a window w by h, a: the video's place ({ x0, y0, x1, y1, s })
function M.draw(w, h, a)
    local s = a.s
    local u = ui.new(s)
    u.hover = hover
    if not step then return u end
    local st = M.STEPS[step]
    local vw = a.x1 - a.x0
    local cw = math.min(350 * s, vw - 28 * s)
    local p = 15 * s
    local iw = cw - 2 * p
    local text = type(st.text) == "function" and st.text() or st.text
    local lines = ui.wrap(text, iw, 12.5, s)
    local acts = st.act and ui.wrap(st.act, iw, 12.5, s) or {}
    local welcome = package.loaded.welcome
    local setup = st.last and welcome and welcome.setup_path() ~= nil
    local bs = buttons(st)
    local wait_line = st.wait and not st.button
    local x = a.x0 + 14 * s
    -- Its content from y down; returns the card's height
    local function body(u, y)
        local yy = y + 13 * s + 6 * s
        u:text(x + p, yy, string.format("%d OF %d", step, #M.STEPS), { size = 11, color = C.dim })
        yy = yy + 20 * s
        u:text(x + p, yy, st.title, { size = 15, bold = true })
        yy = yy + 22 * s
        for _, l in ipairs(lines) do u:text(x + p, yy, l, { size = 12.5, color = C.label }); yy = yy + 18 * s end
        for _, l in ipairs(acts) do u:text(x + p, yy, l, { size = 12.5, bold = true }); yy = yy + 18 * s end
        yy = yy + 4 * s
        if setup then
            yy = welcome.draw_setup_row(u, x + p, iw, yy, "tour:", M.render) + 10 * s
        end
        local bx = x + p
        for _, b in ipairs(bs) do
            local bw = ui.text_width(b.label, 12, s, b.primary) + 26 * s
            u:button(bx, bw, yy, b.id, b.label, b.cmd, { primary = b.primary })
            bx = bx + bw + 8 * s
        end
        if wait_line then
            u:text(bx, yy + 14 * s, waiting and "Done!" or "Waiting for your click…", { size = 12, color = waiting and M.GREEN or C.dim })
        end
        if not st.last then
            local label = "Skip the tour"
            local tw = ui.text_width(label, 12, s)
            local sx = x + cw - p - tw
            u:text(sx, yy + 14 * s, label, { size = 12, color = u:hovered("tour:skip") and C.text or C.dim })
            u:box(sx, yy + 21 * s, tw, math.max(1, s), 0, u:hovered("tour:skip") and C.text or C.dim)
            u:hit(sx - 4 * s, yy, tw + 8 * s, 28 * s, "tour:skip", function() M.stop(true) end)
        end
        return yy + 28 * s + 12 * s - y
    end
    -- Measured first (a line added under Set up makes it taller), then drawn over its box. Its bottom stays put:
    -- above the bar, and above the telemetry's lines at the video's bottom left (dji-telemetry)
    local ch = body(ui.new(s), 0)
    local y = math.max(a.y0 + 8 * s, a.y1 - 100 * s - ch)
    u:box(x + 2 * s, y + 4 * s, cw, ch, 14, "000000", { alpha = "80" })
    u:box(x, y, cw, ch, 14, C.panel, { border = 1 * s, border_color = C.line })
    u:hit(x, y, cw, ch, "tour:card", function() end)
    body(u, y)
    return u
end
M.GREEN = "6CCB5F"

-- The video's place: beside the panel, above the bar when it's docked, under the title bar (macOS)
local TITLE_BAR = 28
local function area(w, h)
    local right = mp.get_property_number("video-margin-ratio-right", 0) or 0
    local bottom = mp.get_property_number("video-margin-ratio-bottom", 0) or 0
    local s = mp.get_property_number("display-hidpi-scale", 1) or 1
    local t0 = (platform == "darwin" and not mp.get_property_native("fullscreen") and mp.get_property_native("border") ~= false)
               and TITLE_BAR * s or 0
    return { x0 = 0, y0 = t0, x1 = w * (1 - right), y1 = h * (1 - bottom), s = s }
end

local function over(pos)
    if not pos or not pos.hover then return nil end
    for i = #hits, 1, -1 do
        local t = hits[i]
        if pos.x >= t.x0 and pos.x < t.x1 and pos.y >= t.y0 and pos.y < t.y1 then return t end
    end
end

local function capture(on)
    if on == captured then return end
    captured = on
    if on then
        mp.add_forced_key_binding("MBTN_LEFT", "tour-click", function(info)
            if info.event ~= "down" and info.event ~= "press" then return end
            local t = over(mp.get_property_native("mouse-pos"))
            if t and type(t.cmd) == "function" then t.cmd() end
        end, { complex = true })
        mp.add_forced_key_binding("MBTN_LEFT_DBL", "tour-click-dbl", function() end)
    else
        mp.remove_key_binding("tour-click")
        mp.remove_key_binding("tour-click-dbl")
    end
end

function M.render()
    local d = mp.get_property_native("osd-dimensions")
    if not step or not d or d.w <= 0 then
        overlay:remove()
        hits = {}
        capture(false)
        return
    end
    local u = M.draw(d.w, d.h, area(d.w, d.h))
    hits = u.hits
    overlay.res_x, overlay.res_y = d.w, d.h
    overlay.data = u:render()
    overlay:update()
    capture(over(mp.get_property_native("mouse-pos")) ~= nil)
end

function M.init(e)
    env = e
    mp.register_event("file-loaded", function()
        local path = mp.get_property("path")
        -- The sample goes round, a few seconds of it (welcome.lua's SAMPLE, wherever it's played from)
        local sample = package.loaded.welcome and package.loaded.welcome.SAMPLE
        if sample and path and path:sub(-#sample) == sample then mp.set_property("file-local-options/loop-file", "inf") end
        if armed and path == armed then
            armed = nil
            env.open_panel()
            mp.add_timeout(M.SETTLE, begin)
        end
    end)
    mp.register_event("end-file", function() if step then M.stop(false) end end)
    mp.observe_property("user-data/gyroflow", "native", function() M.check() end)
    mp.observe_property("user-data/gyroflow/compare", "native", function() M.check() end)
    for _, p in ipairs({ "osd-dimensions", "video-margin-ratio-right", "video-margin-ratio-bottom", "fullscreen", "display-hidpi-scale" }) do
        mp.observe_property(p, "native", function() if step then M.render() end end)
    end
    mp.observe_property("mouse-pos", "native", function(_, pos)
        if not step then return end
        local t = over(pos)
        local h = t and t.id or nil
        if h ~= hover then hover = h; M.render() else capture(t ~= nil) end
    end)
    mp.register_script_message("tour", function(what)
        if what == "stop" then return M.stop(false) end
        local n = tonumber(what) or 1
        if M.STEPS[n] then M.go(n) end
    end)
end

return M
