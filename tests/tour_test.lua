-- The tour over the sample dive (mpv/scripts/side-panel/tour.lua): armed by the welcome card, started as the sample
-- loads (the clip as recorded, stabilization and denoise off), its steps one by one, the waiting ones going on once
-- their switch is on, and Skip / Done leaving every switch on. Over a stand-in for mpv and the panel. From the
-- repository's folder: luajit tests/tour_test.lua

package.path = "mpv/scripts/side-panel/?.lua;" .. package.path

local props = {
    platform = "darwin", ["osd-dimensions"] = { w = 1600, h = 900 }, ["display-hidpi-scale"] = 1, border = true, fullscreen = false,
    ["video-margin-ratio-right"] = 0.2, ["video-margin-ratio-bottom"] = 0, path = "/m/Sample dive - Osmo Action 6.mp4",
}
local observers, events, messages, sent, set_props = {}, {}, {}, {}, {}
local timeouts = {}
local drawn = ""
local mp = {}
function mp.get_property_native(name, def) local v = props[name]; if v == nil then return def end; return v end
function mp.get_property(name, def) local v = props[name]; if v == nil or type(v) == "table" then return def end; return tostring(v) end
function mp.get_property_number(name, def) return tonumber(props[name]) or def end
function mp.set_property(name, v) set_props[name] = v end
function mp.observe_property(name, _, fn) observers[name] = observers[name] or {}; table.insert(observers[name], fn) end
function mp.register_event(name, fn) events[name] = fn end
function mp.register_script_message(name, fn) messages[name] = fn end
function mp.add_forced_key_binding() end
function mp.remove_key_binding() end
function mp.create_osd_overlay() return { update = function(self) drawn = self.data end, remove = function() drawn = "" end } end
function mp.add_timeout(sec, fn)
    local t = { sec = sec, fn = fn, on = true }
    t.kill = function() t.on = false end
    timeouts[#timeouts + 1] = t
    return t
end
function mp.commandv(...) sent[#sent + 1] = table.concat({ ... }, " ") end
mp.msg = { info = function() end, warn = function() end, error = function() end }
package.preload.mp = function() return mp end

local failures = 0
local function check(name, ok)
    if not ok then failures = failures + 1; print("FAIL " .. name) end
end
local function has(text) return drawn:find(text, 1, true) ~= nil end
local function was_sent(c) for _, s in ipairs(sent) do if s == c then return true end end return false end
-- The timeouts of that length that are due, run
local function fire(sec)
    local due = timeouts
    timeouts = {}
    for _, t in ipairs(due) do
        if t.sec == sec then if t.on then t.fn() end else timeouts[#timeouts + 1] = t end
    end
end

-- The panel, as the tour sees it
local f = { master = true, on = { color = true, lens = true, stab = true, dn = true } }
local panel = { opened = 0, hl = nil, row = nil, redraws = 0 }
-- The player's state changed: the tour hears it
local function changed()
    for _, fn in ipairs(observers["user-data/gyroflow"] or {}) do fn() end
end
package.loaded.welcome = { SAMPLE = "Sample dive - Osmo Action 6.mp4", setup_path = function() return nil end, camera_settings = function() sent[#sent + 1] = "camera" end,
                           feedback = function() sent[#sent + 1] = "feedback" end }
props["user-data/gyroflow"] = { view = "wide" }

local tour = require 'tour'
tour.init({
    facts = function() return f end,
    open_panel = function() panel.opened = panel.opened + 1 end,
    highlight = function(what) panel.hl = what end,
    open_row = function(a) panel.row = a end,
    redraw = function() panel.redraws = panel.redraws + 1 end,
})

-- Another file: no tour
tour.arm("/m/Sample dive - Osmo Action 6.mp4")
props.path = "/m/other.MP4"
events["file-loaded"]()
check("another file: none", not tour.active() and panel.opened == 0)
-- The sample: the panel opened, the file looped, then shown as recorded and step 1
props.path = "/m/Sample dive - Osmo Action 6.mp4"
tour.arm(props.path)
events["file-loaded"]()
check("panel opened at once", panel.opened == 1 and set_props["file-local-options/loop-file"] == "inf")
fire(tour.SETTLE)
check("stabilization off", was_sent("script-message-to gyroflow view off"))
check("denoise off", was_sent("script-binding gyroflow/still"))
check("as recorded", was_sent("script-message-to gyroflow afp-compare on"))
check("lens off", was_sent("script-message-to gyroflow lens-mode as-recorded"))
check("step 1", tour.step() == 1 and panel.hl == "master" and has("1 OF 10") and has("As your camera recorded it")
                and has("Turn on Action Footage Player") and has("Skip the tour"))
-- The switches are sent, not set at once: the master still on doesn't count
changed()
check("not on before it was seen off", tour.step() == 1 and not has("Done!"))
f.master, f.on.stab, f.on.lens, f.on.dn = false, false, false, false
changed()
f.master = true
changed()
check("on: a moment, then on", tour.step() == 1)
fire(tour.WAIT_AFTER)
check("step 2", tour.step() == 2 and panel.hl == "row:stab" and has("Press Stabilization.") and has("Waiting for your click"))
f.on.stab = true
changed()
check("step 2: done, a moment", has("Done!"))
fire(tour.WAIT_AFTER)
check("step 3: the lens, a step of its own", tour.step() == 3 and panel.hl == "row:lens" and has("Press Lens correction."))
f.on.lens = true
changed()
fire(tour.WAIT_AFTER)
check("step 4", tour.step() == 4 and panel.hl == "row:dn" and has("Press Denoise."))
f.on.dn = true
changed()
fire(tour.WAIT_AFTER)
check("step 5: Denoise opened, Next", tour.step() == 5 and panel.row == "dn" and has("Stronger") and has("Next"))
messages.tour("6")
check("step 6: the lights", tour.step() == 6 and panel.hl == "rows" and has("The lights"))
messages.tour("7")
check("step 7: quality", tour.step() == 7 and panel.hl == "quality" and has("pick Fast"))
messages.tour("8")
check("step 8: the camera's mark", tour.step() == 8 and has("yellow mark") and has("Next"))
messages.tour("9")
check("step 9: photo and clip", tour.step() == 9 and panel.hl == "keep" and has("Save photo") and has("Export clip"))
messages.tour("10")
check("step 10: own dives", tour.step() == 10 and panel.hl == nil and has("Movies › Action Footage Player")
                           and has("Done") and has("Camera settings") and has("Send feedback") and not has("Skip the tour"))
check("no Set up row without setup.sh", not has("Open my camera's clips here"))

-- With the Set up row: the buttons stay inside the card as the row grows (a line added under it after Set up)
local row_h = 64
local W = package.loaded.welcome
W.setup_path = function() return "/app/setup.sh" end
W.draw_setup_row = function(u, rx, rw, ry) u:box(rx, ry, rw, row_h, 10, "000000"); return ry + row_h end
local function hit(u, id) for _, t in ipairs(u.hits) do if t.id == id then return t end end end
for _, hgt in ipairs({ 64, 94 }) do
    row_h = hgt
    local u = tour.draw(1600, 900, { x0 = 0, y0 = 28, x1 = 1260, y1 = 834, s = 1 })
    local card, done = hit(u, "tour:card"), hit(u, "tour:done")
    check("Done inside the card (row " .. hgt .. ")", card and done and done.y0 >= card.y0 and done.y1 <= card.y1)
    check("card bottom kept (row " .. hgt .. ")", card and math.abs(card.y1 - (834 - 100)) < 0.5)
end
W.setup_path = function() return nil end

-- Done: every switch on (they are), the tour gone
sent = {}
tour.stop(true)
check("done", not tour.active() and drawn == "" and panel.hl == nil and was_sent("script-message-to gyroflow afp-compare off")
              and not was_sent("script-binding gyroflow/still"))

-- Skipped at step 2: stabilization, lens and denoise on again, the view as it was before
f.master, f.on.stab, f.on.lens, f.on.dn = false, false, false, false
messages.tour("2")
sent = {}
tour.stop(true)
check("skip: all on", was_sent("script-message-to gyroflow afp-compare off") and was_sent("script-message-to gyroflow view wide")
                      and was_sent("script-binding gyroflow/still")
                      and was_sent("script-message-to gyroflow lens-mode corrected"))

-- Another sample file played without the tour (from the Movies folder): it goes round all the same
set_props["file-local-options/loop-file"] = nil
props.path = "/Users/x/Movies/Action Footage Player/Sample dive - Osmo Action 6.mp4"
events["file-loaded"]()
check("the sample loops without the tour", set_props["file-local-options/loop-file"] == "inf" and not tour.active())
events["end-file"]()

-- A waiting step whose switch is on already and stays so: on after a moment
f.on.stab = true
messages.tour("2")
changed()
check("on already: waits", tour.step() == 2)
fire(2)
fire(tour.WAIT_AFTER)
check("on already: goes on", tour.step() == 3)

-- The clip closed: the tour ends, nothing switched
sent = {}
events["end-file"]()
check("end-file: gone", not tour.active() and #sent == 0)

if failures > 0 then print(failures .. " failed"); os.exit(1) end
print("tour_test: ok")
