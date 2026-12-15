-- The side panel itself (mpv/scripts/side-panel/main.lua) over a stand-in for mpv: the properties the plugins publish
-- are set, the panel draws, and the mouse clicks where it drew. For now: the Output tab's one Export button and its
-- list (docs/design/360-reframe.md, "One Export button in the Output tab").
-- From the repository's folder: luajit tests/sidepanel_test.lua

package.path = "mpv/scripts/side-panel/?.lua;mpv/scripts/workspace/?.lua;mpv/scripts/gyroflow/?.lua;" .. package.path

-- The stand-in: properties, observers, bindings, script messages; what's run is logged
local props = {
    platform = "darwin", ["osd-dimensions"] = { w = 1280, h = 1800 }, ["display-hidpi-scale"] = 1, border = true,
    fullscreen = false, path = "/footage/DJI_0001.MP4", filename = "DJI_0001.MP4", pause = true, duration = 60,
    ["time-pos"] = 3, ["playlist-count"] = 1, ["playlist-pos"] = 0, ["input-bindings"] = {}, osc = false,
}
local observers, events, messages, bindings, ran = {}, {}, {}, {}, {}
local now = 0
local mp = {}
function mp.get_property_native(name, def)
    local v = props[name]
    if v == nil then return def end
    return v
end
function mp.get_property(name, def)
    local v = props[name]
    if v == nil then return def end
    if type(v) == "table" then return def end
    return tostring(v)
end
function mp.get_property_number(name, def) return tonumber(props[name]) or def end
function mp.set_property_native(name, v)
    props[name] = v
    for _, o in ipairs(observers) do
        if o.name == name or name:sub(1, #o.name + 1) == o.name .. "/" then o.fn(o.name, props[o.name]) end
    end
end
mp.set_property_number = mp.set_property_native
function mp.observe_property(name, _, fn) table.insert(observers, { name = name, fn = fn }) end
-- Each event's handlers, all of them (the panel and its hints both hear file-loaded)
local handlers = {}
function mp.register_event(name, fn)
    handlers[name] = handlers[name] or {}
    table.insert(handlers[name], fn)
    events[name] = function(...) for _, f in ipairs(handlers[name]) do f(...) end end
end
function mp.register_script_message(name, fn) messages[name] = fn end
-- (the hooks, run where a test asks)
local hooks = {}
function mp.add_hook(name, _, fn) hooks[name] = fn end
function mp.add_key_binding(key, name, fn) bindings[name] = { key = key, fn = fn } end
-- (seq: the order they're bound in; forced bindings, the latest on a key wins)
local bind_seq = 0
function mp.add_forced_key_binding(key, name, fn) bind_seq = bind_seq + 1; bindings[name] = { key = key, fn = fn, forced = true, seq = bind_seq } end
-- The binding a key goes to: the latest bound
local function on_top(key)
    local best
    for name, b in pairs(bindings) do if b.key == key and b.seq and (not best or b.seq > bindings[best].seq) then best = name end end
    return best
end
function mp.remove_key_binding(name) bindings[name] = nil end
function mp.create_osd_overlay() return { update = function() end, remove = function() end } end
function mp.add_periodic_timer()
    local on = true
    return { kill = function() on = false end, resume = function() on = true end, is_enabled = function() return on end }
end
-- (kept, run only where a test asks: run_timeouts)
local timeouts = {}
function mp.add_timeout(_, fn)
    local tm = { fn = fn }
    tm.kill = function() tm.dead = true end
    timeouts[#timeouts + 1] = tm
    return tm
end
local function run_timeouts()
    local list = timeouts
    timeouts = {}
    for _, tm in ipairs(list) do if not tm.dead and tm.fn then tm.fn() end end
end
function mp.get_time() return now end
function mp.command(c) table.insert(ran, c) end
function mp.commandv(...) table.insert(ran, table.concat({ ... }, " ")) end
function mp.command_native() return nil end
function mp.command_native_async() end
function mp.get_script_name() return "side_panel" end
mp.msg = { info = function() end, warn = function() end, error = function() end, debug = function() end, verbose = function() end }
package.preload.mp = function() return mp end
package.preload["mp.utils"] = function() return { parse_json = function() return nil end, format_json = function() return "{}" end } end
package.preload["mp.options"] = function() return { read_options = function(o) o.shown, o.open, o.tab = true, true, "output" end } end

local ui = require 'ui'
local tl = require 'timeline'
local new = ui.new

dofile("mpv/scripts/side-panel/main.lua")
-- With the expert settings on (the rail of all the parts), the Output tab as side_panel.conf says
messages["expert"]("on")
messages["tab"]("output")

local failures, checks = 0, 0
local function expect(what, got, want)
    checks = checks + 1
    if got ~= want then
        failures = failures + 1
        print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
end

-- The panel's drawing with its places (the bar draws into its own); the bar's track
local panel, track
local function redraw()
    events["file-loaded"]()
end
local function find(id)
    for _, h in ipairs(panel and panel.hits or {}) do if h.id == id then return h end end
end
-- Drawn anywhere on the panel (a caption's lines joined)
local function drawn_any(text)
    local words = {}
    for _, e in ipairs(panel and panel.events or {}) do words[#words + 1] = (e:gsub("{[^}]*}", "")) end
    return table.concat(words, " "):find(text, 1, true) ~= nil
end
-- Drawn: the Ui whose places include the rail's (the panel, not the bar)
ui.new = function(s)
    local u = new(s)
    local hit = u.hit
    u.hit = function(self, x, y, w, h, id, cmd)
        if type(id) == "string" and (id:find("^rail:") or id:find("^simple:")) then panel = self end
        if id == "bar:track" then track = { x0 = x, y0 = y, x1 = x + w, y1 = y + h } end
        return hit(self, x, y, w, h, id, cmd)
    end
    return u
end
local function move(x, y)
    mp.set_property_native("mouse-pos", { x = x, y = y, hover = true })
end
local function click_at(x, y)
    move(x, y)
    local b = bindings.click
    if not b then return false end
    b.fn({ event = "down" })
    b.fn({ event = "up" })
    return true
end
local function click(id)
    local h = find(id)
    if not h then return false end
    return click_at((h.x0 + h.x1) / 2, (h.y0 + h.y1) / 2)
end
local function last_ran() return ran[#ran] end

-- A log clip with an SDR look, not a 360 one
mp.set_property_native("user-data/dlogm", { log = true, curve = "dlogm", recorded = "dlogm", hdr = "", look = "hdr",
                                            looks = { "hdr", "maker" }, sdr_look = "maker", maker = "DJI", screen = "sdr" })
mp.set_property_native("user-data/gyroflow", { available = true, exporting = false, last_export = "/footage/stabilized/x.mp4" })
mp.set_property_native("user-data/view360", { available = false })
redraw()
expect("the Export button", find("export") ~= nil, true)
expect("its ▾ part", find("export:more") ~= nil, true)
expect("no In SDR button any more", find("export-sdr"), nil)
expect("Show the last export still there", find("last") ~= nil, true)
click("export")
expect("the main part exports as it plays", last_ran(), "script-message-to gyroflow export hdr")

-- ▾ opens the list over the panel; Esc is the list's
click("export:more")
expect("the list open: its rows", find("export-kind:hdr") ~= nil and find("export-kind:sdr") ~= nil, true)
expect("no 360 rows for a flat clip", find("export-kind:360"), nil)
expect("Esc bound while it's open", bindings["popover-esc"] ~= nil and bindings["popover-esc"].key, "ESC")
-- A pick: the button makes that kind, the list closes
click("export-kind:sdr")
expect("a pick closes the list", find("export-kind:sdr"), nil)
expect("Esc let go", bindings["popover-esc"], nil)
local n = #ran
click("export")
expect("the main part makes the kind picked", last_ran(), "script-message-to gyroflow export sdr")
expect("one command for one click", #ran, n + 1)

-- A click off the list closes it and does nothing else
click("export:more")
local mark = find("mark-a")
n = #ran
click_at((mark.x0 + mark.x1) / 2, (mark.y0 + mark.y1) / 2)
expect("a click outside closes it", find("export-kind:hdr"), nil)
expect("…and runs nothing", #ran, n)
-- The ▾ again while open: closes it
click("export:more")
click("export:more")
expect("▾ again closes it", find("export-kind:hdr"), nil)
-- Esc
click("export:more")
bindings["popover-esc"].fn()
expect("Esc closes it", find("export-kind:hdr"), nil)
-- A click on the video while it's open: the mouse is still the panel's, and the click only closes it
click("export:more")
move(100, 300)
expect("over the video, clicks are the panel's while it's open", bindings.click ~= nil, true)
n = #ran
click_at(100, 300)
expect("a click on the video closes it", find("export-kind:hdr"), nil)
expect("…and runs nothing", #ran, n)
move(100, 310)
expect("closed: the video's clicks are mpv's again", bindings.click, nil)
-- The window's dragging: held still over the panel and given back as the mouse leaves; framing turned on from the
-- panel (its gestures, gestures.lua) keeps it still after the mouse leaves, and gives it back itself
function mp.del_property(name) props[name] = nil end
do
    local h = find("export") or panel.hits[1]
    props["window-dragging"] = true
    move(h.x0 + 5, h.y0 + 5)
    expect("dragging: still over the panel", props["window-dragging"], false)
    expect("dragging: what to give back, said", props["user-data/afp/window_dragging"], true)
    move(100, 310)
    expect("dragging: given back as the mouse leaves", props["window-dragging"], true)
    move(h.x0 + 5, h.y0 + 5)
    -- framing turned on now (gestures.lua takes the value said, and says it holds)
    props["window-dragging"] = false
    props["user-data/afp/gestures"] = { crop = true }
    move(100, 310)
    expect("dragging: framing on, kept still as the mouse leaves", props["window-dragging"], false)
    move(h.x0 + 5, h.y0 + 5)
    expect("dragging: framing on, the panel doesn't take it again", props["user-data/afp/window_dragging"], nil)
    props["user-data/afp/gestures"] = { crop = false }
    props["user-data/afp/window_dragging"] = true   -- framing off over the panel: handed back here
    move(100, 310)
    expect("dragging: framing off over the panel, given back as the mouse leaves", props["window-dragging"], true)
    props["window-dragging"] = nil
end
-- A trackpad over the panel: its own scroll, pixel by pixel (the app's mpv sends it as `gesture scroll` messages
-- while the panel has them on), the momentum too; given back as the mouse leaves
do
    -- (a short window: the panel scrolls)
    mp.set_property_native("osd-dimensions", { w = 1280, h = 420 })
    messages.tab("output")
    -- (a row of the part, scrolled with it: one of its own places well under the header, not the rail's, the bar's or
    -- the scroll bar's)
    local rid
    for _, hh in ipairs(panel.hits) do
        if type(hh.id) == "string" and not hh.id:find("^rail:") and not hh.id:find("^bar:") and hh.id ~= "scrollbar"
           and hh.y0 > 120 and hh.y1 < 300 then rid = hh.id; break end
    end
    local h0 = find(rid)
    move(h0.x0 + 5, h0.y0 + 5)
    expect("trackpad: the precise messages on over the panel", props["macos-gesture-messages"] == true and props["user-data/afp/panel_scroll"] == true, true)
    local function top() local x = find(rid); return x and x.y0 end
    run_timeouts()
    local y0 = top()
    messages.gesture("scroll", "0.0000", "-7.5000", "changed", "1.0", "1")
    run_timeouts()
    local y1 = top()
    expect("trackpad: moved by the fingers' 7.5 points, not a wheel step", y0 and y1 and math.abs((y0 - y1) - 7.5) < 0.01, true)
    messages.gesture("scroll", "0.0000", "-2.2500", "momentum", "1.1", "2")
    run_timeouts()
    expect("trackpad: the momentum goes on", math.abs((y1 - top()) - 2.25) < 0.01, true)
    messages.gesture("scroll", "0.0000", "9.7500", "changed", "1.2", "3")
    run_timeouts()
    expect("trackpad: back up", math.abs(top() - y0) < 0.01, true)
    move(100, 310)
    expect("trackpad: off over the video", props["macos-gesture-messages"] == false and props["user-data/afp/panel_scroll"] == false, true)
    messages.gesture("scroll", "0.0000", "-20", "changed", "1.3", "4")
    run_timeouts()
    expect("trackpad: the panel's no longer", math.abs(top() - y0) < 0.01, true)
    -- Framing takes the gestures over the video: left on as the mouse goes back there
    props["user-data/afp/gestures"] = { crop = true }
    move(h0.x0 + 5, h0.y0 + 5)
    move(100, 310)
    expect("trackpad: framing's, on over the video", props["macos-gesture-messages"], true)
    props["user-data/afp/gestures"] = { crop = false }
    move(h0.x0 + 5, h0.y0 + 5)
    move(100, 310)
    mp.set_property_native("osd-dimensions", { w = 1280, h = 1800 })
    messages.tab("output")
end
-- Framing turned on with the mouse over the panel: its gestures bind the mouse's buttons and wheel (another script's,
-- doing nothing beside the video), then say so; the panel's own bound again over them at once, its trackpad scroll on
-- (Anton 2026-12-13: right after framing was turned on the panel took no click or scroll until the mouse had been
-- over the video once)
do
    local h0 = find("export")
    move(h0.x0 + 5, h0.y0 + 5)
    expect("over the panel: its click on top", on_top("MBTN_LEFT"), "click")
    mp.add_forced_key_binding("MBTN_LEFT", "crop-key-drag", function() end)
    mp.add_forced_key_binding("WHEEL_DOWN", "crop-key-wheel-down", function() end)
    props["macos-gesture-messages"] = false   -- (taken: off, as the mouse is beside the video)
    mp.set_property_native("user-data/afp/gestures", { crop = true })
    expect("framing on over the panel: the panel's click on top again", on_top("MBTN_LEFT"), "click")
    expect("…its wheel too", on_top("WHEEL_DOWN"), "wheel-down")
    expect("…its trackpad scroll on", props["macos-gesture-messages"], true)
    bindings["crop-key-drag"], bindings["crop-key-wheel-down"] = nil, nil
    mp.set_property_native("user-data/afp/gestures", { crop = false })
    move(100, 310)
end
-- The wheel closes it
click("export:more")
local h = find("export")
move(h.x0 + 5, h.y0 + 5)
bindings["wheel-down"].fn({ event = "down" })
expect("scrolling closes it", find("export-kind:hdr"), nil)
-- Another tab closes it
messages.tab("output")
click("export:more")
messages.tab("transform")
expect("another tab closes it", bindings["popover-esc"], nil)
messages.tab("output")
expect("back on Output: closed", find("export-kind:hdr"), nil)
expect("…the kind picked kept", find("export") ~= nil, true)
click("export")
expect("still SDR", last_ran(), "script-message-to gyroflow export sdr")

-- A 360 clip: its own choice, 360° and flat listed, flat greyed until there's a recording
mp.set_property_native("user-data/view360", { available = true, stamped = true, active = true, heading = "camera",
                                              recording = { can = true, parts = 0, spans = {} } })
messages.tab("output")
click("export")
expect("a 360 clip starts as it plays (the choice is per kind of clip)", last_ran(), "script-message-to gyroflow export hdr")
click("export:more")
expect("360° listed", find("export-kind:360") ~= nil, true)
expect("flat greyed: no place", find("export-kind:flat"), nil)
n = #ran
local list = find("export-kind")
click_at(list.x0 + 20, list.y1 - 10)
expect("a click on the greyed row: the list stays", find("export-kind:360") ~= nil, true)
expect("…and nothing runs", #ran, n)
click("export-kind:360")
click("export")
expect("360°", last_ran(), "script-message-to gyroflow export 360")
-- Recorded: flat can be picked
mp.set_property_native("user-data/view360", { available = true, stamped = true, active = true, heading = "camera",
                                              recording = { can = true, parts = 2, spans = { { 1, 4 }, { 6, 9 } } } })
messages.tab("output")
click("export:more")
click("export-kind:flat")
click("export")
expect("flat", last_ran(), "script-message-to gyroflow export flat")
-- Recording now: the main part waits
mp.set_property_native("user-data/view360", { available = true, stamped = true, active = true, heading = "camera",
                                              recording = { can = true, parts = 2, taking = true, spans = { { 1, 4 } } } })
messages.tab("output")
expect("recording: the main part can't be clicked", find("export"), nil)
expect("recording: the list still opens", find("export:more") ~= nil, true)
-- Back to a flat clip: its own choice, SDR
mp.set_property_native("user-data/view360", { available = false })
messages.tab("output")
click("export")
expect("a flat clip again: its own choice", last_ran(), "script-message-to gyroflow export sdr")

-- Exporting: Cancel in its place, and the list closes
click("export:more")
mp.set_property_native("user-data/gyroflow", { available = true, exporting = true, last_export = "" })
expect("exporting closes the list", bindings["popover-esc"], nil)
click("export")
expect("Cancel export", last_ran(), "script-message-to gyroflow cancel-export")
-- The panel hidden (Tab) closes it
mp.set_property_native("user-data/gyroflow", { available = true, exporting = false, last_export = "" })
click("export:more")
bindings.toggle.fn()
expect("hiding the panel closes it", bindings["popover-esc"], nil)
bindings.toggle.fn()
-- The popover message (for IPC tests)
messages.popover("export")
expect("popover export opens it", find("export-kind:hdr") ~= nil, true)
messages.popover("")
expect("popover with nothing closes it", find("export-kind:hdr"), nil)

-- The scroll bar: a short window, the bar held and dragged down scrolls the panel, let go it stays
mp.set_property_native("osd-dimensions", { w = 1280, h = 420 })
messages.tab("output")
local bar_hit = find("scrollbar")
expect("a short window: a scroll bar", bar_hit ~= nil, true)
if bar_hit then
    expect("the Export button below what shows", find("export"), nil)
    move(bar_hit.x0 + 3, bar_hit.y0 + 5)
    bindings.click.fn({ event = "down" })
    mp.set_property_native("mouse-pos", { x = bar_hit.x0 + 3, y = bar_hit.y0 + 120, hover = true })
    local moved = find("export")
    expect("dragged down: the panel scrolls to it", moved ~= nil, true)
    bindings.click.fn({ event = "up" })
    local after = find("scrollbar")
    -- Dragged back up past its top: at the top again
    move(after.x0 + 3, after.y1 - 5)
    bindings.click.fn({ event = "down" })
    mp.set_property_native("mouse-pos", { x = after.x0 + 3, y = -500, hover = true })
    bindings.click.fn({ event = "up" })
    expect("dragged up past the top: back at the top", find("export"), nil)
    expect("…the top part showing", find("collapse") ~= nil and find("look") ~= nil, true)
end
mp.set_property_native("osd-dimensions", { w = 1280, h = 1800 })

-- Subtitles: a switch when the clip has some, which runs the dji-telemetry plugin's v; the camera's text (a DJI
-- drone's) is said to be the camera's data, also in Telemetry in place of "No telemetry"
messages.tab("output")
expect("no subtitles: no switch", find("subtitles"), nil)
mp.set_property_native("user-data/dji_telemetry", { available = false, model = "", visible = true,
                                                    subtitles = { count = 1, camera = true, shown = false, camera_shown = false } })
expect("the camera's text: a switch in Output", find("subtitles") ~= nil, true)
click("subtitles")
expect("the switch runs the plugin's key", last_ran(), "script-binding dji_telemetry/subtitles")
messages.tab("telemetry")
expect("…and in Telemetry, with no telemetry", find("subtitles") ~= nil, true)
mp.set_property_native("user-data/dji_telemetry", { available = false, model = "", visible = true,
                                                    subtitles = { count = 0, camera = false, shown = false } })
expect("no subtitles: none in Telemetry", find("subtitles"), nil)
messages.tab("output")

-- Drop-downs (#196): a single choice of more than three is a field with the value chosen; a click opens its list over
-- the panel, a pick runs it and closes the list; Esc, a click outside or the field again close it; Up, Down and Enter
-- work in it. Two or three choices are buttons in a row again, the chosen one lit (as before #196)
local stab = { available = true, kind = "default", motion = true, view = "normal", level = "medium", horizon_lock = "yes",
               lens_mode = "corrected", projection = "linear", filter = "stabilized", edges = "sphere", aspect = "original",
               orientation = "as-is", source_aspect = "4:3", frame_aspect = "4:3", exporting = false, last_export = "" }
mp.set_property_native("user-data/gyroflow", stab)
messages.tab("transform")
-- Three choices: buttons, each its own place, no field and no list
expect("level: buttons, no field", find("level") == nil and find("level:weak") ~= nil and find("level:strong") ~= nil, true)
expect("…the chosen one has no place (it's lit)", find("level:medium"), nil)
n = #ran
click("level:strong")
expect("a button runs its command", last_ran(), "script-message-to gyroflow level strong")
expect("…one", #ran, n + 1)
expect("…and opens no list", bindings["popover-esc"], nil)
expect("two choices: buttons (horizon)", find("horizon:no") ~= nil and find("horizon") == nil, true)
expect("three: buttons (the view)", find("view:wide") ~= nil and find("view:off") ~= nil, true)
-- Five: a drop-down
expect("aspect: one field, no buttons", find("ratio") ~= nil and find("ratio:2") == nil and find("ratio:16:9") == nil, true)
click("ratio")
expect("open: its rows", find("ratio:16:9") ~= nil and find("ratio:1:1") ~= nil, true)
expect("Esc bound while it's open", bindings["popover-esc"] ~= nil, true)
expect("Up, Down and Enter too", bindings["popover-up"] ~= nil and bindings["popover-down"] ~= nil and bindings["popover-enter"] ~= nil, true)
n = #ran
click("ratio:1:1")
expect("a pick runs its command", last_ran(), "script-message-to gyroflow aspect 1:1")
expect("…one", #ran, n + 1)
expect("…and closes the list", find("ratio:1:1"), nil)
expect("…and lets the keys go", bindings["popover-down"] == nil and bindings["popover-esc"] == nil, true)
-- A click outside: closed, nothing run
click("ratio")
n = #ran
click_at(100, 300)
expect("a click outside closes it", find("ratio:16:9"), nil)
expect("…and runs nothing", #ran, n)
-- The field again
click("ratio")
click("ratio")
expect("the field again closes it", find("ratio:16:9"), nil)
-- Esc
click("ratio")
bindings["popover-esc"].fn()
expect("Esc closes it", find("ratio:16:9"), nil)
-- Another drop-down's field while one is open: the click only closes the open one
click("ratio")
n = #ran
click("lens")
expect("one list at a time", find("lens:stereographic") == nil and find("ratio:16:9") == nil, true)
expect("…nothing run", #ran, n)
-- The keys: from the one chosen (its own), down and Enter
click("ratio")
bindings["popover-down"].fn()
bindings["popover-enter"].fn()
expect("Down, Enter: the next one", last_ran(), "script-message-to gyroflow aspect 16:9")
expect("Enter closes it", find("ratio:16:9") == nil and bindings["popover-enter"] == nil, true)
click("ratio")
bindings["popover-up"].fn()
bindings["popover-up"].fn()
bindings["popover-enter"].fn()
expect("Up past the top stays on the first", last_ran(), "script-message-to gyroflow aspect original")
-- Enter on the one chosen picks it again (no harm), and closes
click("ratio")
bindings["popover-kp-enter"].fn()
expect("Enter alone: the one chosen", last_ran(), "script-message-to gyroflow aspect original")
-- Greyed rows are skipped by the keys and can't be clicked
mp.set_property_native("user-data/view360", { available = true, active = true, stamped = true, heading = "camera", projection = "auto",
                                              modes = { travel = { available = false, why = "no GPS" }, north = { available = false } },
                                              recording = { can = true, parts = 0, spans = {} } })
messages.tab("view360")
click("view360-heading")
expect("a greyed row has no place", find("view360-heading:travel"), nil)
expect("…the others have", find("view360-heading:world") ~= nil, true)
bindings["popover-up"].fn()
bindings["popover-enter"].fn()
expect("Up from the first one it can be: stays", last_ran(), "script-message-to view360 view360-heading camera")
click("view360-heading")
bindings["popover-down"].fn()
bindings["popover-enter"].fn()
expect("Down skips north (greyed)", last_ran(), "script-message-to view360 view360-heading world")
-- A switch stays a switch
mp.set_property_native("user-data/view360", { available = false })
messages.tab("transform")
expect("on/off stays a switch", find("still") ~= nil and find("still:1") == nil, true)

-- The output's lens for a clip with its own Gyroflow project (#196): a drop-down there too, the project's own first,
-- the projections and as recorded; a pick goes to the gyroflow plugin as for any clip
local proj = {}
for k, v in pairs(stab) do proj[k] = v end
proj.kind, proj.project, proj.horizon_lock, proj.projection = "project", "/footage/DJI_0001.gyroflow", "project", "project"
proj.project_info = { horizon = 0, projection = "Equidistant" }
mp.set_property_native("user-data/gyroflow", proj)
messages.tab("transform")
expect("project: the lens can be picked", find("lens") ~= nil, true)
click("lens")
expect("project: its own listed", find("lens:project") ~= nil, true)
expect("…a projection", find("lens:stereographic") ~= nil and find("lens:linear") ~= nil, true)
expect("…and as recorded", find("lens:as-recorded") ~= nil, true)
local ids = {}
for _, h in ipairs(panel.hits) do if h.popover and h.id:find("^lens:") then ids[#ids + 1] = h.id end end
expect("project's own first", ids[1], "lens:project")
click("lens:stereographic")
expect("project: a projection picked", last_ran(), "script-message-to gyroflow lens stereographic")
click("lens")
click("lens:as-recorded")
expect("project: as recorded", last_ran(), "script-message-to gyroflow lens as-recorded")
-- Without a project: no "project's own" row
mp.set_property_native("user-data/gyroflow", stab)
click("lens")
expect("no project: no project's own", find("lens:project"), nil)
bindings["popover-esc"].fn()
-- Culling and tags (the workspace plugin's tags.lua, docs/design/tags-and-culling.md): Accept / Reject, the stars, the
-- original's tags (a click takes one off), the recent ones it hasn't (a click puts one on), Tag… (K); a moment's are
-- the moment's; the clip preview button isn't culling any more
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", clip = "/footage/DJI_0001.MP4", project = "/footage",
    relative = "DJI_0001.MP4", moments = {}, clip_preview = "made",
    tags = { kind = "original", pick = "accept", list = { "Turtle", "for family" }, rating = 2, recent = { "turtle", "Reef", "Dolphin" }, stores = { "finder" } } })
messages.tab("project")
expect("pick: both buttons", find("pick:accept") ~= nil and find("pick:reject") ~= nil, true)
click("pick:reject")
expect("pick: Reject clicked", last_ran(), "script-message-to workspace tag-pick reject")
click("pick:accept")
expect("pick: Accept clicked (on: the plugin takes it off)", last_ran(), "script-message-to workspace tag-pick accept")
click("not-interesting")
expect("the album button: takes the clip out of its album", last_ran(), "script-binding workspace/not-interesting")
expect("tags: its chips", find("tag:Turtle") ~= nil and find("tag:for family") ~= nil, true)
expect("tags: recent ones it hasn't", find("recent:Reef") ~= nil and find("recent:Dolphin") ~= nil, true)
expect("tags: one it has isn't offered again", find("recent:turtle"), nil)
click("tag:for family")
expect("tags: a chip clicked takes it off", last_ran(), "script-message-to workspace tag-toggle for family")
click("recent:Reef")
expect("tags: a recent one clicked puts it on", last_ran(), "script-message-to workspace tag-toggle Reef")
click("star:4")
expect("tags: a star clicked rates", last_ran(), "script-message-to workspace tag-rate 4")
click("tag-ask")
expect("tags: Tag… asks", last_ran(), "script-message-to workspace tag-ask")
mp.set_property_native("user-data/workspace", { path = "/footage/_Moments/Turtle.afplink.mp4", clip = "/footage/DJI_0001.MP4", project = "/footage",
    moment = { file = "/footage/_Moments/Turtle.afplink.mp4", name = "Turtle", ["in"] = 1, out = 4 }, offset = 1, moments = {},
    tags = { kind = "moment", list = {}, recent = {}, stores = {} } })
expect("tags: a moment's, none yet", find("tag:Turtle") == nil and find("tag-ask") ~= nil and find("star:1") ~= nil, true)
mp.set_property_native("user-data/workspace", { path = "https://x/y.mp4", clip = "https://x/y.mp4" })
expect("tags: none for a stream", find("tag-ask"), nil)
messages.tab("output")

-- The photo button and the export's settings (docs/design/export-settings.md): the Output tab's Export has its size, encoding
-- and quality, and a button saving a photo of the frame as Alt+s does; Save frame has the photo's kind, size and quality
-- and the same button, framing or not. The choices are the gyroflow plugin's (exportsettings.lua), published with them
local es = dofile("mpv/scripts/gyroflow/exportsettings.lua")
local function gyro(extra)
    local g = { available = true, exporting = false, last_export = "", live_photo = "no", export_settings = {
        video = { size = "original", encode = "fast", quality = "displayed" }, photo = { size = "original", quality = "displayed" }, choices = es.CHOICES } }
    for k, v in pairs(extra or {}) do g[k] = v end
    return g
end
mp.set_property_native("user-data/view360", { available = false })
mp.set_property_native("user-data/workspace", nil)
mp.set_property_native("user-data/gyroflow", gyro())
messages.tab("output")
expect("Output: the photo button", find("photo") ~= nil, true)
click("photo")
expect("…saves a photo as Alt+s does", last_ran(), "script-message-to gyroflow photo")
-- Size: four, a drop-down; encoding (two) and quality (three): buttons
expect("size: a drop-down", find("video-size") ~= nil and find("video-size:1080") == nil, true)
click("video-size")
click("video-size:1080")
expect("size picked", last_ran(), "script-message-to gyroflow export-setting video size 1080")
expect("encoding: buttons", find("video-encode:quality") ~= nil and find("video-encode") == nil, true)
expect("…the chosen one lit (no place)", find("video-encode:fast"), nil)
click("video-encode:quality")
expect("encoding picked", last_ran(), "script-message-to gyroflow export-setting video encode quality")
expect("quality: a drop-down (four)", find("video-quality") ~= nil and find("video-quality:highest") == nil, true)
click("video-quality")
click("video-quality:highest")
expect("quality picked", last_ran(), "script-message-to gyroflow export-setting video quality highest")
expect("Custom: its parts under it", find("video-denoise") ~= nil and find("video-edges") ~= nil, true)
-- The plugin keeps it and says so: drawn as chosen, Custom's parts gone
local g = gyro()
g.export_settings.video.quality = "highest"
mp.set_property_native("user-data/gyroflow", g)
expect("highest: no size, no parts", find("video-size") == nil and find("video-denoise") == nil, true)
g.export_settings.video.quality = "displayed"
mp.set_property_native("user-data/gyroflow", g)
-- A 360 export: the Quality's size and encoding; denoise, edges and chromatic aberration greyed out, saying why
mp.set_property_native("user-data/view360", { available = true, stamped = true, active = true, heading = "camera",
                                              recording = { can = true, parts = 0, spans = {} } })
messages.tab("output")
click("export:more")
click("export-kind:360")
expect("360: the size", find("video-size") ~= nil, true)
expect("360: no denoise to pick", find("video-denoise"), nil)
expect("360: says why", drawn_any("Denoise, edge fill, chromatic aberration: not for 360° exports"), true)
mp.set_property_native("user-data/view360", { available = false })
-- An older gyroflow plugin (no settings published): no rows, the export as it was
mp.set_property_native("user-data/gyroflow", { available = true, exporting = false, last_export = "" })
messages.tab("output")
expect("no settings published: no rows", find("video-size") == nil and find("video-encode:quality") == nil, true)
expect("…the export button still", find("export") ~= nil, true)
-- Framing on (its key): Save photo shows, the framing open in it, the photo's kind, compatibility and quality beside it;
-- no part of its own (Anton 2026-12-13); off again: back to the part there was
messages.tab("output")
mp.set_property_native("user-data/gyroflow", gyro({ crop = { active = true, aspect = "original", flat = { zoom = 0 } } }))
mp.set_property_native("user-data/gyroflow/crop", { active = true, aspect = "original", flat = { zoom = 0 } })
expect("framing: Save photo shows", find("photo:save") ~= nil and find("photo:aspect1:2") ~= nil, true)
expect("framing: its quality and kind there", find("photo:quality:1") ~= nil and find("photo:kind:2") ~= nil and find("photo:sys:2") ~= nil, true)
expect("framing: no Save frame part", find("crop-photo") == nil and find("rail:crop") == nil, true)
expect("Save photo: Cancel and Save end it, no Done", find("simple:done") == nil and find("photo:cancel") ~= nil, true)
click("photo:quality:custom")
expect("Custom (from Save photo): Done at its end", find("simple:done") ~= nil, true)
click("simple:done")
expect("…back to Save photo", find("photo:save") ~= nil, true)
expect("framing, not stabilized: says the picture moves", drawn_any("Not stabilized: the picture itself moves"), true)
mp.set_property_native("user-data/gyroflow", gyro({ crop = { active = false } }))
mp.set_property_native("user-data/gyroflow/crop", { active = false })
expect("framing off: back to the part there was", find("photo:save") == nil and find("export") ~= nil, true)
-- Started from Save photo itself (Frame the photo): Save photo stays, as it does once framing ends
messages.simple("view", "home/photo")
mp.set_property_native("user-data/afp/gestures", nil)
mp.set_property_native("user-data/gyroflow/crop", { active = true, aspect = "original", flat = { zoom = 0 } })
mp.set_property_native("user-data/gyroflow", gyro({ crop = { active = true, aspect = "original", flat = { zoom = 0 } } }))
expect("framing from Save photo: still there, back goes home", find("photo:aspect1:2") ~= nil and find("simple:back") ~= nil, true)
mp.set_property_native("user-data/gyroflow/crop", { active = false })
mp.set_property_native("user-data/gyroflow", gyro({ crop = { active = false } }))
expect("…off: still in Save photo", find("photo:save") ~= nil and find("photo:aspect1:2") == nil, true)
messages.simple("view", "home")
messages.tab("output")
-- Buttons for short lists, drop-downs for long ones: what fits a button decides too
expect("rule: 3 short labels are buttons", ui.as_buttons({ { label = "Off" }, { label = "Light" }, { label = "Full" } }, 260, 1), true)
expect("rule: 2 are buttons", ui.as_buttons({ { label = "Level" }, { label = "Free" } }, 260, 1), true)
expect("rule: 4 are a drop-down", ui.as_buttons({ { label = "A" }, { label = "B" }, { label = "C" }, { label = "D" } }, 260, 1), false)
expect("rule: 1 is a drop-down", ui.as_buttons({ { label = "A" } }, 260, 1), false)
expect("rule: labels too long for a third of the row: a drop-down",
       ui.as_buttons({ { label = "Trail by direction" }, { label = "Frame's edge spread out" }, { label = "Background color" } }, 260, 1), false)
expect("rule: a value off the list (1.5×): a drop-down", ui.as_buttons({ { label = "1×" }, { label = "2×" } }, 260, 1, { text = "1.5×" }), false)
mp.set_property_native("user-data/gyroflow", { available = true, edges = "sphere", resolution = "auto", temporal_denoise = "full" })
messages.tab("quality")
expect("Quality: the temporal denoise as buttons", find("denoise:light") ~= nil, true)
expect("Quality: no frame rate (the VapourSynth path's)", find("fps") == nil, true)
expect("Quality: the edges stay a drop-down (long labels)", find("edges") ~= nil and find("edges:smooth") == nil, true)
expect("Quality: the size (five) a drop-down", find("size") ~= nil, true)

-- The Playlist tab (the rail's button, F8) with the clip playing near the end of a long list: opening it scrolls the
-- clip into the middle, past the list's end, and the panel was drawn twice and given up (render's `draw() or draw()`
-- both nil): an error in render, the panel and the bar left unpainted, black (Anton). Now drawn until it settles
local list = {}
for i = 1, 60 do list[i] = { filename = ("/footage/DJI_%04d.MP4"):format(i), current = i == 59 or nil, playing = i == 59 or nil } end
mp.set_property_native("video-exts", { "mp4" })
mp.set_property_native("playlist", list)
mp.set_property_native("playlist-count", 60)
mp.set_property_native("playlist-pos", 58)
mp.set_property_native("osd-dimensions", { w = 1280, h = 700 })
for _, open_it in ipairs({ function() messages.tab("playlist") end, function() bindings.playlist.fn() end,
                           function() messages.tab("output"); click("rail:playlist") end }) do
    local ok, err = pcall(open_it)
    expect("the playlist opens near the list's end without an error" .. (ok and "" or (": " .. tostring(err))), ok, true)
    expect("…and the panel is drawn (its rail)", find("rail:playlist") ~= nil, true)
    expect("…the clip playing in view", find("pl:58") ~= nil, true)
    events["file-loaded"]()
end
-- An error in a part's drawing doesn't take the panel down: the part says so, the rail and the bar are still drawn
local list_rows = tl.playlist_rows
tl.playlist_rows = function() error("boom") end
local ok = pcall(function() messages.tab("playlist") end)
expect("a part that fails: no error out of the panel", ok, true)
expect("…the rail still drawn", find("rail:playlist") ~= nil, true)
tl.playlist_rows = list_rows
mp.set_property_native("osd-dimensions", { w = 1280, h = 1800 })
-- Underwater colour: its own tab, its switches and strength the source's input (Save to the source; the dot: what's saved)
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", clip = "/footage/DJI_0001.MP4", view_target = "source",
    view_status = "saved", view_from = "source", input_status = "changed", input = { uw = false, uw_highlights = false, uw_strength = 1 } })
mp.set_property_native("user-data/uwcolor", { uw = true, uw_highlights = false, uw_strength = 0.6, active = true, ok = true,
    session = {}, defaults = {}, stats = { under_water = 1, water = 0.48, water_hue = 263, water_hue_after = 263, water_a = -0.012,
    water_a_after = -0.043, leak = 0.5, red = 0.09, blue = 0.18, blue_water = 0, lift = 0.94, median = 0.12,
    applied = { red = 0.09, blue = 0.18, leak = 0.5, lift = 0.94 }, ms = 300 } })
messages.tab("water")
expect("underwater: the rail has its button", find("rail:water") ~= nil, true)
expect("underwater: its switches and strength", find("uw-on") ~= nil and find("uw-hl") ~= nil and find("uw-strength") ~= nil, true)
expect("underwater: the source's Save there, not the transform's", find("input-save") ~= nil and find("input-revert") ~= nil and find("view-save") == nil, true)
click("uw-on")
expect("underwater: the switch", last_ran(), "script-message-to dlogm uw-set uw toggle")
click("uw-hl")
expect("underwater: brighter highlights", last_ran(), "script-message-to dlogm uw-set uw_highlights toggle")
click("input-save")
expect("underwater: Save saves the source", last_ran(), "script-message-to workspace input-save")
messages.tab("source")
expect("underwater: in Source's colour too", find("uw-pick") ~= nil, true)
messages.tab("water")
mp.set_property_native("user-data/uwcolor", { uw = false, uw_highlights = false, uw_strength = 1, active = false, ok = true, stats = {} })
expect("underwater: off, highlights can't be switched", (function() local before = #ran; click("uw-hl"); return #ran == before end)(), true)
messages.tab("output")

-- The seek bar's track: a click is one exact seek; a drag seeks keyframes as it moves (Anton kept that, after trying
-- it), the exact frame where it's let go (docs/design/seek-and-scrub.md)
redraw()
local function seeks()
    local out = {}
    for _, c in ipairs(ran) do if c:find("^seek ") then out[#out + 1] = c end end
    return out
end
expect("the bar's track drawn", track ~= nil, true)
local ty = (track.y0 + track.y1) / 2
local before = #seeks()
click_at(track.x0 + 100, ty)
local s1 = seeks()
expect("a click: one seek", #s1 - before, 1)
expect("…exact", s1[#s1]:match("absolute%+exact$") ~= nil, true)
before = #s1
move(track.x0 + 50, ty)
bindings.click.fn({ event = "down" })
move(track.x0 + 150, ty)
move(track.x0 + 250, ty)
local s2 = seeks()
expect("dragged: keyframes as it moves", #s2 - before, 2)
expect("…keyframes", s2[#s2]:match("absolute%+keyframes$") ~= nil, true)
bindings.click.fn({ event = "up" })
local s3 = seeks()
expect("let go: the exact frame there", #s3 - #s2, 1)
expect("…exact", s3[#s3]:match("absolute%+exact$") ~= nil, true)

-- The Simple part (simpleview.lua, docs/design/simple-panel.md): a GoPro HERO12 clip with HyperSmooth, nobody has said
-- where it was shot
local function ran_has(c) for _, r in ipairs(ran) do if r == c then return true end end return false end
mp.set_property_native("user-data/gyroflow", { available = true, motion = true, kind = "default", view = "normal", level = "medium",
    lens_mode = "corrected", filter = "stabilized", underwater = "auto", water = false, in_camera = "HyperSmooth", denoise = false,
    chromatic = false, chromatic_available = true, optical = false, unstabilized = false })
mp.set_property_native("user-data/dlogm", { log = false, curve = "", hdr = "", look = "" })
mp.set_property_native("user-data/dji_telemetry", { available = false, iso = false, water = "unknown" })
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", input = {}, folder = {} })
mp.set_property_native("user-data/uwcolor", { uw = false })
messages.tab("simple")
redraw()
expect("simple: no × in its header (Tab and the bar close it)", find("simple:close"), nil)
expect("simple: the player's switch", find("simple:master") ~= nil, true)
expect("simple: Yes and No, no Auto (the camera doesn't record the water)", find("simple:water:1") ~= nil and find("simple:water:3") == nil, true)
expect("simple: the clip strip opens This clip", find("simple:clip") ~= nil, true)
-- The animations: what an event shows of a text (its \pos and \1a), as drawn now
local function shown_as(text)
    for _, e in ipairs(panel and panel.events or {}) do
        if e:find(text, 1, true) then
            local x, y = e:match("\\pos%(([%-%d%.]+),([%-%d%.]+)%)")
            return x, y, e:match("\\1a&H(%x%x)&")
        end
    end
end
local x_at, _, a_at
x_at, _, a_at = shown_as("Autoplay next")
expect("anim: no This clip yet", x_at, nil)
click("simple:clip")
redraw()
x_at, _, a_at = shown_as("Autoplay next")
local x0, a0 = x_at, a_at
now = now + 1
redraw()
x_at, _, a_at = shown_as("Autoplay next")
expect("anim: This clip slides in from the right, faded at first", tonumber(x0) > tonumber(x_at) and a0 ~= "00", true)
expect("anim: …in place after", a_at, "00")
click("simple:clip")
redraw()
expect("simple: This clip: the marks, the folder, ‹ Home", find("mark") ~= nil and find("clip:autoplay") ~= nil and find("simple:back") ~= nil, true)
-- A moment playing in its clip: its "Settings of its own" in its row (moved from Transform)
do
    local was = mp.get_property_native("user-data/workspace")
    local m = { file = "/footage/_Moments/Turtle.afplink.mp4", name = "Turtle", ["in"] = 1, out = 4 }
    mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", clip = "/footage/DJI_0001.MP4", project = "/footage",
        moments = { m }, editing = m, link = { own = false } })
    redraw()
    expect("simple: This clip: the playing moment's own settings", find("view-own") ~= nil, true)
    click("view-own")
    expect("simple: …switched", last_ran(), "script-message-to workspace view-own")
    mp.set_property_native("user-data/workspace", was)
    redraw()
end
click("simple:back")
redraw()
expect("simple: ‹ Home: back", find("simple:master") ~= nil, true)
expect("simple: four rows", find("simple:row:color") and find("simple:row:lens") and find("simple:row:stab") and find("simple:row:dn") and true, true)
expect("simple: no folder link before an answer", find("simple:folder-set"), nil)
click("simple:water:1")
expect("simple: Yes plays it under water", ran_has("script-message-to gyroflow underwater yes"), true)
expect("simple: …and keeps it for the clip", last_ran(), "script-message-to workspace input-keep underwater yes")
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", input = { underwater = "yes" }, folder = {} })
redraw()
local _, y_fold = shown_as("Input data")
now = now + 1
redraw()
local _, y_set = shown_as("Input data")
expect("anim: answered, what's under the card rises into its room", tonumber(y_fold) > tonumber(y_set), true)
expect("simple: answered, the question goes", find("simple:water:1"), nil)
click("simple:input")
redraw()
expect("simple: …into Input data", find("simple:in:water") ~= nil, true)
-- The Under water picker: a pick previewed, Cancel puts it back, Apply keeps it
click("simple:in:water")
redraw()
expect("pick: Under water? over Home", find("pick:water:no") ~= nil and find("simple:master") == nil, true)
expect("pick: Apply waits for a pick", (function() for _, h in ipairs(panel.hits) do if h.id == "pick:apply" then return h.disabled end end end)() ~= false, true)
click("pick:water:no")
expect("pick: No previewed on the video", last_ran(), "script-message-to gyroflow underwater no")
click("pick:cancel")
redraw()
expect("pick: Cancel: back to Yes", last_ran(), "script-message-to gyroflow underwater yes")
expect("pick: …and Home again", find("simple:master") ~= nil, true)
click("simple:in:water")
redraw()
click("pick:water:no")
redraw()
click("pick:apply")
redraw()
expect("pick: Apply keeps No for the clip", last_ran(), "script-message-to workspace input-keep underwater no")
expect("pick: …and Home again", find("simple:master") ~= nil, true)
click("simple:in:water")
redraw()
click("pick:water:no")
click("simple:back")
redraw()
expect("pick: ‹ Home cancels too", last_ran(), "script-message-to gyroflow underwater yes")
-- Orientation: turned on the video, put back
click("simple:in:turn")
redraw()
click("pick:turn:90")
expect("pick: turned 90°", last_ran(), "script-message-to gyroflow rotate 90")
click("pick:cancel")
expect("pick: turned back", last_ran(), "script-message-to gyroflow rotate 0")
redraw()
-- The lens picker asks for the lenses
click("simple:in:lens")
redraw()
expect("pick: the lens's profiles asked for", last_ran(), "script-message-to gyroflow lens-dialog")
expect("pick: Find lens first (waits for the lenses)", (function() for _, e in ipairs(panel.events) do if e:find("Find lens", 1, true) then return true end end return false end)(), true)
click("simple:back")
redraw()
-- An Advanced panel: the block open, then its expert part; Custom quality the same
click("simple:row:stab")
redraw()
click("simple:adv:stab")
redraw()
expect("adv: the block, open, without its link", find("simple:row:stab") ~= nil and find("simple:adv:stab") == nil, true)
expect("adv: only the block's own settings, not the Transform part", find("view") == nil and find("level") == nil and find("view-auto") == nil
       and find("translation") == nil and find("lens") == nil, true)
expect("adv: Make a Gyroflow project…", find("adv:edit") ~= nil, true)
-- Done at its end (Anton 2026-12-13: every sub-panel with nothing else finishing it): back home, as ‹ does
expect("adv: Done at its end", find("simple:done") ~= nil, true)
click("simple:done")
redraw()
expect("adv: Done goes back home", find("simple:back") == nil and find("simple:row:stab") ~= nil, true)
click("simple:adv:stab")
redraw()
click("simple:back")
redraw()
-- Lens & frame's Advanced: the frame, and a way to the lens profile
click("simple:row:lens")
redraw()
click("simple:adv:lens")
redraw()
expect("adv lens: aspect and orientation", (function() local a, o for _, e in ipairs(panel.events) do
    a = a or e:find("Aspect ratio", 1, true); o = o or e:find("Orientation", 1, true) end return a ~= nil and o ~= nil end)(), true)
click("adv:to-lens")
redraw()
expect("adv lens: Input data › Lens opens the lens picker", (function() for _, e in ipairs(panel.events) do
    if e:find("Find lens", 1, true) then return true end end return false end)(), true)
click("simple:back")
redraw()
click("simple:back")
redraw()
-- (one block open at a time: Stabilization again, as before)
click("simple:row:stab")
redraw()
-- Custom… opens Custom quality: its own settings, chromatic aberration allowed or not
click(find("simple:quality:4") and "simple:quality:4" or "simple:quality:custom")
redraw()
expect("quality: Custom quality, its own rows", find("adv:q-ca") ~= nil and find("adv:q-ask") ~= nil and find("fringes-skip") == nil, true)
click("adv:q-ca")
expect("quality: disallowing CA removal", last_ran(), "script-message-to gyroflow quality chromatic_skip yes")
expect("quality: Done at its end", find("simple:done") ~= nil, true)
click("simple:back")
redraw()
-- A 360° clip (the view360 plugin shows it): no water question; the lens and the motion are the camera's own, no
-- Orientation; the 360° view (projection, field of view, Reframe) and what the stabilization follows; no switch on
-- the stabilization and the denoise
do
    local was_v, was_g = mp.get_property_native("user-data/view360"), mp.get_property_native("user-data/gyroflow")
    local g360 = {}
    for k, val in pairs(was_g or {}) do g360[k] = val end
    g360.rig360 = { brand = "Insta360", model = "X5" }
    mp.set_property_native("user-data/gyroflow", g360)
    mp.set_property_native("user-data/view360", { available = true, stamped = true, active = true, heading = "camera", projection = "auto",
        fov = 100, fov_min = 20, fov_max = 300, roll = 0,
        modes = { travel = { available = false, why = "no GPS in this clip" }, north = { available = false }, camera = { available = true }, world = { available = true } },
        recording = { can = true, parts = 2, spans = { { 1, 3 }, { 5, 8 } }, undo = 1, frame = "16:9", follows = "camera",
                      tidy = { turns = "medium", level = true, picture = false } } })
    redraw()
    -- (a 360° clip opens the expert settings' 360° tab; Simple again)
    if find("rail:simple") and not find("simple:master") then click("rail:simple"); redraw() end
    -- (a caption wraps over several lines: their words joined)
    local function drawn(text)
        local words = {}
        for _, e in ipairs(panel.events) do words[#words + 1] = (e:gsub("{[^}]*}", "")) end
        return table.concat(words, " "):find(text, 1, true) ~= nil
    end
    expect("360: no water question", find("simple:water:1"), nil)
    if not find("simple:in:lens") and not drawn("Lens: Insta360 X5") then click("simple:input"); redraw() end
    expect("360: Input data, the camera's lens and gyro", drawn("Lens: Insta360 X5, stitched here") and drawn("Motion: the camera's gyro"), true)
    expect("360: no Orientation", drawn("Orientation:"), false)
    expect("360: the 360° view block, what it follows in its line", drawn("360° view") and drawn("Follows the camera · 100°"), true)
    expect("360: no Stabilization row", find("simple:row:stab") == nil and find("simple:on:stab") == nil, true)
    expect("360: no switch on the denoise", find("simple:on:dn") == nil and find("simple:on:lens") ~= nil, true)
    click("simple:on:lens")
    expect("360: the view's switch", last_ran(), "script-message-to view360 view360 toggle")
    -- (the row left open before stays open)
    local lens_was_open = find("simple:follows:4") ~= nil
    if not lens_was_open then click("simple:row:lens"); redraw() end
    expect("360: Follows in the 360° view, the way and north greyed out without GPS", find("simple:follows:4") ~= nil and find("simple:follows:1") == nil and find("simple:follows:3") == nil, true)
    click("simple:follows:4")
    expect("360: follows the world", last_ran(), "script-message-to view360 view360-heading world")
    expect("360: Home's row lean: no projection or field of view", find("simple:p360:1:2") == nil and find("simple:fov") == nil, true)
    expect("360: Home's row: no Look ahead again (a double click; in Advanced's mouse part)", find("simple:look-ahead"), nil)
    click("simple:reframe")
    redraw()
    expect("360: Advanced 360° settings, its title", drawn("Advanced 360°"), true)
    expect("360: the panel says it shows Advanced 360° (the view outlines the frame chosen there)", props["user-data/afp/panel_view"], "reframe")
    expect("360: Advanced holds the projection (Follows: the block, open above)",
           find("simple:follows:4") ~= nil and find("adv:follows:4") == nil and find("adv:p360:2:2") ~= nil, true)
    -- What the mouse does on the view, folded at first (Anton 2026-12-13): no sliders until it's opened
    expect("360: the mouse's part folded: no sliders", find("adv:look") ~= nil and find("adv:fov") == nil and find("adv:roll") == nil, true)
    click("adv:look")
    redraw()
    expect("360: opened: field of view, horizon, look ahead", find("adv:fov") ~= nil and find("adv:roll") ~= nil and find("adv:look-ahead") ~= nil, true)
    expect("360: opened: the gestures and keys", drawn("Alt+drag · turn two fingers") and drawn("next projection"), true)
    click("adv:look-ahead")
    expect("360: Look ahead again", last_ran(), "script-message-to view360 view360-reset")
    click("adv:look")
    redraw()
    expect("360: folded again", find("adv:fov"), nil)
    expect("360: Advanced, Camera's said once (the block's)", (function()
        local n = 0
        for _, e in ipairs(panel.events) do if e:find("Where the camera points, smoothed", 1, true) then n = n + 1 end end
        return n end)(), 1)
    expect("360: Advanced, why the way is greyed", drawn("Way: no GPS in this clip"), true)
    click("adv:p360:2:2")
    expect("360: Little planet", last_ran(), "script-message-to view360 view360-projection planet")
    expect("360: the recording's card", find("adv:record") ~= nil and find("adv:undo") ~= nil and find("adv:rec-hold") ~= nil, true)
    click("adv:rec-frame:2")
    expect("360: the frame 9:16", last_ran(), "script-message-to view360 view360-frame 9:16")
    click("adv:record")
    expect("360: Record", last_ran(), "script-message-to view360 view360-record start")
    click("simple:back")
    redraw()
    -- Export… a 360° video: the common Quality, its size and encoding; denoise, edges and fringes greyed out, saying why
    click("simple:export")
    redraw()
    click("export:kind:360")
    redraw()
    expect("360 export: the Quality row", find("video:quality:1") ~= nil, true)
    local gq = mp.get_property_native("user-data/gyroflow")
    gq.export_settings = gq.export_settings or {}
    local was_q = gq.export_settings.video
    gq.export_settings.video = { quality = "quickest" }
    mp.set_property_native("user-data/gyroflow", gq)
    redraw()
    expect("360 export: Quickest, the sphere at 1080p", drawn("The whole sphere at 2160 × 1080, the encoder's real-time mode"), true)
    gq.export_settings.video = was_q
    mp.set_property_native("user-data/gyroflow", gq)
    redraw()
    if find("video:quality:edit") then click("video:quality:edit") else click("video:quality:4") end
    redraw()
    expect("360 export: Custom's size and encoding", find("video:size:2") ~= nil and find("video:encode:2") ~= nil, true)
    expect("360 export: no denoise or edges to pick", find("video:denoise:1") == nil and find("video:edges:1") == nil, true)
    expect("360 export: says why", drawn("Denoise, edge fill, chromatic aberration: not for 360° exports"), true)
    expect("360 export: the sphere's own size", drawn("The whole sphere: 5760 × 2880"), true)
    click("simple:back")
    redraw()
    click("simple:back")
    redraw()
    mp.set_property_native("user-data/view360", was_v)
    mp.set_property_native("user-data/gyroflow", was_g)
    redraw()
    -- (as it was: Stabilization open)
    if not lens_was_open then click("simple:row:stab"); redraw() end
end
-- Save photo…: its own panel; Live picked, the photo saved, Home again
click("simple:photo")
redraw()
expect("photo: its panel", find("photo:save") ~= nil and find("simple:master") == nil, true)
click("photo:kind")
expect("photo: framing offered", find("photo:frame") ~= nil, true)
do
    -- (a caption wraps over several lines: their words joined)
    local function drawn(text)
        local words = {}
        for _, e in ipairs(panel.events) do words[#words + 1] = (e:gsub("{[^}]*}", "")) end
        return table.concat(words, " "):find(text, 1, true) ~= nil
    end
    local was = props["user-data/gyroflow"]
    local function with(t) local c = {} for k, v in pairs(was) do c[k] = v end for k, v in pairs(t) do c[k] = v end
        mp.set_property_native("user-data/gyroflow", c); redraw() end
    -- Quality: Quickest · Balanced · Highest · Custom…; Custom (as it plays) in a line, its parts in a view of its own
    -- (as playback's Custom…)
    expect("photo quality: the row, Custom chosen", find("photo:quality:1") ~= nil and find("photo:quality:4") == nil, true)
    expect("photo quality: Custom's parts not here", find("photo:radius:2") == nil and find("photo:edges:2") == nil, true)
    expect("photo quality: Custom in a line", drawn("Original · the frame alone · Trail · CA removed"), true)
    click("photo:quality:2")
    expect("photo quality: Balanced picked", last_ran(), "script-message-to gyroflow export-setting photo quality balanced")
    click("photo:quality:edit")
    redraw()
    expect("photo quality: Custom's own view", find("photo:radius:2") ~= nil and find("photo:edges:2") ~= nil and find("photo:chromatic") ~= nil
        and find("photo:save") == nil, true)
    expect("photo quality: Custom starts as it plays", drawn("Starts as it plays on this computer"), true)
    click("photo:radius:3")
    expect("photo quality: 7 each side", last_ran(), "script-message-to gyroflow export-setting photo radius 7")
    click("simple:back")
    redraw()
    expect("photo quality: back in Save photo", find("photo:save") ~= nil and find("photo:radius:2") == nil, true)
    -- Framing stays on over Custom quality's view, and when it comes back
    with({ crop = { active = true } })
    click("photo:quality:edit")
    redraw()
    click("photo:radius:2")
    click("simple:back")
    redraw()
    expect("photo quality: the frame kept", last_ran(), "script-message-to gyroflow export-setting photo radius 3")
    with({ crop = false })
    props["video-params/w"], props["video-params/h"] = 3840, 2160
    local es = require 'exportsettings'
    local function quality(q) local e = { video = es.normalize({ quality = q }, "video"), photo = es.normalize({ quality = q }, "photo"), choices = es.CHOICES }
        return e end
    with({ export_settings = quality("balanced"), filter = "stabilized", level = "strong", view = "normal", project = "" })
    expect("balanced: its size and why", drawn("Original: the picture shows about 1510 of the clip's 2160 lines after the stabilization's crop"), true)
    expect("balanced: no card", find("photo:radius:2"), nil)
    -- The denoise said only where the photo has it: the clip's denoise on, not a 360° clip's (Anton 2026-12-14)
    with({ export_settings = quality("highest"), denoise = true })
    expect("highest: what it does", drawn("denoised from 7 frames on each side: least noise"), true)
    with({ export_settings = quality("balanced"), denoise = true })
    expect("balanced, denoise on: denoised said", drawn("Denoised from 7 frames on each side"), true)
    with({ export_settings = quality("balanced"), denoise = false })
    expect("balanced, denoise off: no denoise said", drawn("Denoised from 7 frames"), false)
    with({ export_settings = quality("highest"), denoise = false })
    expect("highest, denoise off: no denoise said", drawn("denoised from 7 frames"), false)
    mp.set_property_native("user-data/view360", { available = true })
    -- (a 360° clip opens the expert settings' 360° tab: Save photo again)
    messages.tab("simple"); messages.simple("view", "home/photo")
    with({ export_settings = quality("highest"), denoise = true })
    expect("highest, a 360° clip: no denoise said", drawn("denoised from 7 frames"), false)
    expect("a 360° clip: no framing for the photo", find("photo:frame"), nil)
    expect("a 360° clip: says why", drawn("The photo is the 360° view as it shows"), true)
    mp.set_property_native("user-data/view360", { available = false })
    -- Framing: the frame on screen isn't denoised while framing (#399), the saved photo is: said where it will be
    -- (Anton 2026-12-14, for now)
    local said = "Denoised when saved, not while framing"
    local cam = { active = true, aspect = "original", camera = { yaw = 0, pitch = 0, roll = 0, zoom = 1 } }
    local function custom(radius) local e = quality("displayed"); e.photo = es.normalize({ quality = "displayed", radius = radius }, "photo"); return e end
    with({ crop = cam, export_settings = quality("highest"), denoise = true })
    expect("framing, highest, denoise on: the saved photo denoised, said", drawn(said), true)
    with({ crop = cam, export_settings = quality("balanced"), denoise = true })
    expect("framing, balanced, denoise on: said", drawn(said), true)
    with({ crop = cam, export_settings = quality("balanced"), denoise = false })
    expect("framing, balanced, denoise off: not said", drawn(said), false)
    with({ crop = cam, export_settings = quality("quickest"), denoise = true })
    expect("framing, quickest: not said", drawn(said), false)
    with({ crop = cam, export_settings = custom("3"), denoise = false })
    expect("framing, Custom with 3 frames: said", drawn(said), true)
    with({ crop = cam, export_settings = custom("0"), denoise = true })
    expect("framing, Custom with the frame alone: not said", drawn(said), false)
    with({ crop = cam, export_settings = custom("displayed"), denoise = true, temporal_denoise = "light" })
    expect("framing, Custom as on screen, denoise on: said", drawn(said), true)
    with({ crop = cam, export_settings = custom("displayed"), denoise = true, temporal_denoise = "off" })
    expect("framing, Custom as on screen, playback's denoise off: not said", drawn(said), false)
    with({ crop = { active = false }, export_settings = quality("highest"), denoise = true })
    expect("not framing: not said", drawn(said), false)
    with({ crop = false, temporal_denoise = was.temporal_denoise })
    with({ export_settings = quality("highest") })
    -- Compatibility: Apple · Android, Windows · Most devices, for a still too
    with({ live_photo = "no", photo_system = "apple" })
    expect("compatibility: for a still too", find("photo:sys:2") ~= nil and find("photo:sys:3") ~= nil, true)
    expect("compatibility: Apple's still, a HEIC", drawn("HEIC with a gain map"), true)
    click("photo:sys:3")
    expect("compatibility: most devices", last_ran(), "script-message-to gyroflow photo-system any")
    with({ live_photo = "no", photo_system = "any" })
    expect("most devices: an Ultra HDR JPEG", drawn("Ultra HDR JPEG (ISO gain map)"), true)
    with({ live_photo = "live", photo_system = "any" })
    expect("most devices, Live: no format, said", drawn("No live format plays on both"), true)
    expect("most devices, Live: Save can't", find("photo:save"), nil)
    with({ live_photo = "live", photo_system = "apple" })
    expect("Apple, Live: a Live Photo", drawn("Live Photo: a HEIC and a .mov"), true)
    props["video-params/w"], props["video-params/h"] = nil, nil
    mp.set_property_native("user-data/gyroflow", was)
    redraw()
end
click("photo:save")
redraw()
expect("photo: saved", ran_has("script-message-to gyroflow photo"), true)
expect("photo: …and Home again", find("simple:master") ~= nil, true)
-- Export…: its panel; the kind as it plays, Export starts it; while it runs, its share on Home's button
click("simple:export")
redraw()
expect("export: its panel", find("export:go") ~= nil and find("export:kind:hdr") ~= nil, true)
expect("export: the marked part waits for marks", find("export:part"), nil)
expect("export: the keys said", (function() for _, e in ipairs(panel.events) do if e:find("Keys: [ and ]", 1, true) then return true end end return false end)(), true)
expect("export: the quality row", find("video:quality:3") ~= nil and find("video:encode:2") == nil, true)
click("video:quality:edit")
redraw()
expect("export: Custom's own view", find("video:encode:2") ~= nil and find("export:go") == nil, true)
expect("export: Custom's title whole beside ‹ Export video, not C…", (function()
    local whole = false
    for _, e in ipairs(panel.events) do
        if e:find("C…", 1, true) then return false end
        if e:find("}Custom$") then whole = true end
    end
    return whole
end)(), true)
expect("export: Custom's temporal denoise, as it plays", find("video:denoise:1") ~= nil and find("video:denoise:2") == nil, true)
click("simple:back")
redraw()
click("export:go")
expect("export: started as it plays", last_ran(), "script-message-to gyroflow export hdr")
local g0 = props["user-data/gyroflow"]
local g1 = {}
for k, val in pairs(g0) do g1[k] = val end
g1.exporting, g1.export_share = true, 0.42
mp.set_property_native("user-data/gyroflow", g1)
redraw()
expect("export: running, Cancel export offered", find("export:stop") ~= nil and find("export:go") == nil, true)
click("export:keep")
redraw()
expect("export: Home's button says how far", (function() for _, e in ipairs(panel.events) do if e:find("Exporting… 42 %", 1, true) then return true end end return false end)(), true)
mp.set_property_native("user-data/gyroflow", g0)
redraw()
click("simple:row:stab")
redraw()
click("simple:folder-set")
expect("simple: same for the whole folder", last_ran(), "script-message-to workspace folder-set underwater yes")
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", input = { underwater = "yes" }, folder = { underwater = "yes" } })
redraw()
expect("simple: the folder has it: forget offered", find("simple:folder-forget") ~= nil and find("simple:folder-set") == nil, true)
click("simple:input")
redraw()
click("simple:master")
expect("simple: the player's switch is h's compare", last_ran(), "script-message-to gyroflow afp-compare toggle")
click("simple:on:stab")
expect("simple: stabilization's switch", last_ran(), "script-message-to gyroflow view off")
click("simple:row:stab")
redraw()
expect("simple: a row opens", find("simple:level:1") ~= nil, true)
expect("simple: Crop chosen, Wide offered", find("simple:view:2") ~= nil, true)
click("simple:view:2")
expect("simple: Wide", last_ran(), "script-message-to gyroflow view wide")
expect("simple: the horizon lock (gyro data)", find("simple:horizon") ~= nil, true)
click("simple:horizon")
expect("simple: horizon locked", last_ran(), "script-message-to gyroflow horizon-lock yes")
click("simple:row:lens")
redraw()
expect("simple: one row open at a time", find("simple:level:1") == nil and find("simple:fringes") ~= nil, true)
expect("simple: the projection", find("simple:projection") ~= nil, true)
click("simple:projection")
mp.set_property_native("pause", true)
local fish
for _, h in ipairs(panel.hits) do if h.popover and h.id:find("stereographic", 1, true) then fish = h end end
expect("simple: the projections offered", fish ~= nil, true)
if fish then click(fish.id); expect("simple: a fisheye picked", last_ran(), "script-message-to gyroflow lens stereographic") end
redraw()
-- Measured from the picture: no horizon to lock
local g0 = props["user-data/gyroflow"]
mp.set_property_native("user-data/gyroflow", setmetatable({ optical = { in_water = true } }, { __index = g0 }))
click("simple:row:stab")
redraw()
expect("simple: optical motion: no horizon lock", find("simple:horizon"), nil)
mp.set_property_native("user-data/gyroflow", g0)
click("simple:row:stab")
redraw()
-- Both the gyro and motion measured from the picture (Anton 2026-12-14): a switch in Input data and in Advanced
-- stabilization, the same message; one kind: no switch, Advanced says which
mp.set_property_native("user-data/gyroflow", setmetatable({ motion_both = true, motion_from = "camera" }, { __index = g0 }))
click("simple:row:stab")
redraw()
local opened_input = false
if not find("simple:motion:2") and find("simple:input") then click("simple:input"); opened_input = true; redraw() end
expect("simple: both: the switch in Input data", find("simple:motion:2") ~= nil, true)
if find("simple:motion:2") then click("simple:motion:2"); expect("simple: the picture picked", last_ran(), "script-message-to gyroflow motion-source picture") end
redraw()
click("simple:adv:stab")
redraw()
expect("adv stab: both: the switch", find("adv:motion:2") ~= nil, true)
mp.set_property_native("user-data/gyroflow", setmetatable({ motion_both = true, motion_from = "picture", optical = { in_water = false } }, { __index = g0 }))
redraw()
expect("adv stab: the picture in use: the gyro to pick", find("adv:motion:1") ~= nil and find("adv:motion:2") == nil, true)
if find("adv:motion:1") then click("adv:motion:1"); expect("adv stab: the gyro picked", last_ran(), "script-message-to gyroflow motion-source camera") end
mp.set_property_native("user-data/gyroflow", g0)
redraw()
expect("adv stab: one kind: no switch", find("adv:motion:1") == nil and find("adv:motion:2") == nil, true)
click("simple:back")
redraw()
if opened_input then click("simple:input"); redraw() end
click("simple:row:stab")
redraw()

-- No lens known and no motion data: Input data says what to do, in a fixed order
mp.set_property_native("user-data/gyroflow", { available = false, motion = false, kind = "", view = "normal", lens_mode = "corrected", underwater = "yes", water = false,
    in_camera = false, denoise = false, optical = false, unstabilized = false })
redraw()
expect("simple: Input data closed at first", find("simple:lens"), nil)
click("simple:input")
redraw()
expect("simple: Find the lens", find("simple:lens") ~= nil, true)
expect("simple: Estimate the motion, waiting for the lens", find("simple:measure"), nil)

-- Osmo Action 6 that felt the water: Auto, answered by the file
mp.set_property_native("user-data/gyroflow", { available = true, motion = true, kind = "default", view = "normal", level = "medium",
    lens_mode = "corrected", filter = "stabilized", underwater = "auto", water = true, in_camera = "", denoise = true, optical = false, unstabilized = false })
mp.set_property_native("user-data/dji_telemetry", { available = true, model = "dvtm_ac206.proto", iso = { max = 1600, at = 9 }, water = "in" })
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", input = {}, folder = {} })
redraw()
expect("simple: Auto offered", find("simple:water:3") ~= nil, true)
expect("simple: Auto offered, not chosen (Anton 2026-12-11)", find("simple:water:1") ~= nil, true)

-- Colour says the look the file is in, whatever the screen: Dolby Vision in HDR isn't "to SDR"
local function drawn(s) for _, e in ipairs(panel and panel.events or {}) do if e:find(s, 1, true) then return true end end return false end
for look, says in pairs({ dv = "to HDR · Dolby Vision", hdr = "to HDR", dvsdr = "to SDR · Dolby Vision", tonemap = "to SDR" }) do
    mp.set_property_native("user-data/dlogm", { log = true, curve = "dlogm", recorded = "dlogm", hdr = "", look = look })
    redraw()
    expect("simple: Colour in " .. look, drawn(says), true)
end
mp.set_property_native("user-data/dlogm", { log = false, curve = "", hdr = "", look = "" })

-- Tab closes the panel and opens it again; F8 shows the Playlist, F8 again closes it, Tab brings back Simple
panel = nil
bindings.toggle.fn()
redraw()
expect("simple: Tab closed it", find("simple:master"), nil)
panel = nil
bindings.toggle.fn()
redraw()
expect("simple: Tab opens it again", find("simple:master") ~= nil, true)
bindings.playlist.fn()
redraw()
expect("simple: F8: the Playlist", find("simple:master"), nil)
panel = nil
bindings.playlist.fn()
redraw()
expect("simple: F8 again closes it", panel == nil or #panel.hits == 0 or find("pl:1") == nil, true)
bindings.playlist.fn()
bindings.toggle.fn()
redraw()
expect("simple: Tab from the Playlist: Simple", find("simple:master") ~= nil, true)

-- The hints over the video (simplehints.lua): a GoPro clip nobody has answered, the panel on another part
local notify = require 'notify'
local function hint() for _, c in ipairs(notify.state().cards) do if c.id == "simple:hint" then return c end end end
-- Drawn again as a property changes (redraw() is a new file, which the hints start over with)
local function refresh() mp.set_property_native("pause", true) end
-- An answer as a click on the card's button gives it (× is "close")
local function answer(button, checked)
    local c = hint()
    if c.check and c.check.on ~= checked then c.check.on = checked end
    local id = button == "close" and ("hint-x:" .. c.id) or ("hint-b:" .. c.id .. ":" .. button)
    for _, t in ipairs(notify.draw(1280, 800).hits) do if t.id == id then return t.cmd() end end
    error("no " .. id)
end
mp.set_property_native("user-data/gyroflow", { available = true, motion = true, kind = "default", view = "normal", level = "medium",
    lens_mode = "corrected", filter = "stabilized", underwater = "yes", water = false, in_camera = "HyperSmooth", denoise = false,
    chromatic = false, chromatic_available = true, optical = false, unstabilized = false })
mp.set_property_native("user-data/dji_telemetry", { available = false, iso = false, water = "unknown" })
mp.set_property_native("user-data/dlogm", { log = false, curve = "", hdr = "", look = "" })
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", input = {}, folder = {} })
mp.set_property_native("user-data/afp/photo", false)
messages.tab("output")
now = 100
events["file-loaded"]()
expect("hints: none before the plugins have said", hint(), nil)
now = 102
refresh()
expect("hints: the water question", hint() and hint().title, "Under water, behind a flat port?")
expect("hints: remember for the folder, ticked", hint() and hint().check.on, true)
messages.tab("simple")
expect("hints: none while Simple is open (it asks there)", hint(), nil)
messages.tab("output")
expect("hints: back with the panel on another part", hint() ~= nil, true)
answer("yes", true)
expect("hints: Yes kept for the folder", ran_has("script-message-to workspace folder-set underwater yes"), true)
expect("hints: …and for the clip", ran_has("script-message-to workspace input-keep underwater yes"), true)
-- Answered: the lens isn't known any more, so what's missing is said as a gain
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", input = { underwater = "yes" }, folder = { underwater = "yes" } })
mp.set_property_native("user-data/gyroflow", { available = false, motion = false, kind = "", view = "normal", lens_mode = "corrected",
    underwater = "yes", water = false, in_camera = false, denoise = false, optical = false, unstabilized = false })
refresh()
expect("hints: this clip can be improved", hint() and hint().title, "This clip can be improved")
expect("hints: …a gain", hint() and hint().detail:find("Steadier and straighter", 1, true) ~= nil, true)
answer("details", false)
expect("hints: Details opens Simple", find("simple:master") ~= nil, true)
expect("hints: …with Input data open", find("simple:lens") ~= nil, true)
messages.tab("output")
expect("hints: ignored for this clip", hint(), nil)
-- A camera that records the water: no question while its telemetry hasn't said; asked once it says out of water
mp.set_property_native("user-data/workspace", { path = "/footage/DJI_0001.MP4", input = {}, folder = {} })
mp.set_property_native("user-data/gyroflow", { available = true, motion = true, kind = "default", view = "normal", lens_mode = "corrected",
    filter = "stabilized", underwater = "auto", water = true, in_camera = "", denoise = false, optical = false, unstabilized = false })
events["file-loaded"]()
now = 110
refresh()
expect("hints: Action 6, telemetry not read yet", hint(), nil)
mp.set_property_native("user-data/dji_telemetry", { available = true, iso = false, water = "out" })
refresh()
expect("hints: Action 6 out of water: in a housing?", hint() and hint().title, "Under water, behind a flat port?")
answer("never", true)
expect("hints: never again", hint(), nil)
events["file-loaded"]()
now = 120
refresh()
expect("hints: …for the next clip too", hint(), nil)

-- Expert settings off: Simple alone, without the rail, the Simple part's switch at its bottom; on again, the rail
messages["tab"]("output")
messages["expert"]("off")
refresh()
expect("expert off: no rail", find("rail:simple"), nil)
expect("expert off: Simple shown, its switch off", find("simple:expert") ~= nil, true)
expect("expert off: the panel at the window's edge", find("simple:expert") and find("simple:expert").x1 > 1280 - 20, true)
-- An expert part opened from Simple ("‹ Home"): Done at its end, back to Simple
messages.tab("transform")
refresh()
expect("part from Simple: Done at its end", find("part:done") ~= nil, true)
click("part:done")
refresh()
expect("…back to Simple", find("simple:expert") ~= nil, true)
click("simple:expert")
refresh()
expect("expert on: the rail back", find("rail:simple") ~= nil, true)
expect("expert on: still on Simple", find("simple:expert") ~= nil, true)

-- Telemetry, the fifth row: its switch is the overlay's; open, Depth (under water) · Photo · Speed
mp.set_property_native("user-data/dji_telemetry", { available = true, visible = true, water = "in", model = "Osmo Action 6",
    shown = { depth = true, exposure = false, speed = false }, has = { depth = true, water = true, exposure = true, speed = true } })
refresh()
expect("tele: a fifth row", find("simple:row:tele") ~= nil, true)
click("simple:on:tele")
expect("tele: the overlay's switch", last_ran(), 'script-message-to dji_telemetry show {"visible":false}')
click("simple:row:tele")
refresh()
expect("tele: Depth, In water, Photo, Speed", find("simple:tele:dh") and find("simple:tele:water") and find("simple:tele:photo") and find("simple:tele:speed") and true, true)
click("simple:tele:water")
expect("tele: the water line", last_ran(), "script-message-to dji_telemetry field water yes")
click("simple:tele:photo")
expect("tele: the photo line", last_ran(), "script-message-to dji_telemetry field exposure yes")
-- Only the lines this clip has: no speed, no water here
mp.set_property_native("user-data/dji_telemetry", { available = true, visible = true, water = "in", model = "HERO12",
    shown = { depth = true }, has = { depth = true, exposure = true } })
refresh()
expect("tele: only its lines", find("simple:tele:dh") and find("simple:tele:photo") and not find("simple:tele:speed") and not find("simple:tele:water") and true, true)
click("simple:row:tele")
refresh()

-- Colour: what the clip is in, said even as recorded; the underwater colour its own box where the clip can have it
mp.set_property_native("user-data/uwcolor", { uw = false, ok = true, stats = {} })
mp.set_property_native("user-data/dlogm", { log = false, curve = "", hdr = "", look = "dv" })
refresh()
expect("colour: SDR said as recorded", drawn("SDR · as recorded"), true)
click("simple:row:color")
refresh()
expect("colour: the underwater box", find("simple:uw") ~= nil, true)
click("simple:uw")
expect("colour: the box switches it", last_ran(), "script-message-to dlogm uw-set uw toggle")
mp.set_property_native("user-data/uwcolor", { uw = true, ok = true, stats = {} })
mp.set_property_native("user-data/dlogm", { log = true, curve = "uw", hdr = "", look = "dv" })
refresh()
expect("colour: on, what it plays as", drawn("SDR · underwater colour"), true)
mp.set_property_native("user-data/uwcolor", { uw = false, ok = false, stats = {} })
mp.set_property_native("user-data/dlogm", { log = false, curve = "", hdr = "hlg", look = "" })
refresh()
expect("colour: HDR said", drawn("HDR (HLG) · as recorded"), true)
expect("colour: no box where it can't have it", find("simple:uw"), nil)
click("simple:row:color")
-- Lens: the projection and the fringes in its line; above water the fringes' switch is off and can't be turned on
click("simple:row:lens")
refresh()
expect("lens: projection and fringes said", drawn("}Linear · CA removed") or drawn("}Linear · CA kept"), true)
local ws1 = props["user-data/workspace"]
mp.set_property_native("user-data/workspace", { path = ws1.path, input = { underwater = "no" }, folder = {} })
mp.set_property_native("user-data/dji_telemetry", { available = true, visible = true, water = "out", has = {} })
refresh()
local fr = find("simple:fringes")
expect("fringes: above water, nothing to click", fr, nil)
expect("fringes: …it says why", drawn("Under water only"), true)
mp.set_property_native("user-data/workspace", ws1)
click("simple:row:lens")
refresh()

-- Saving: Reset to defaults while nothing's changed; Save changes · Undo changes once something is
local ws0 = props["user-data/workspace"]
mp.set_property_native("user-data/workspace", setmetatable({ changes = false }, { __index = ws0 }))
refresh()
expect("save: Reset to defaults when nothing's changed", find("simple:defaults") ~= nil and find("simple:save") == nil, true)
click("simple:defaults")
expect("save: defaults played", last_ran(), "script-message-to workspace changes-defaults")
mp.set_property_native("user-data/workspace", setmetatable({ changes = true }, { __index = ws0 }))
refresh()
expect("save: Save and Undo once changed", find("simple:save") ~= nil and find("simple:undo") ~= nil and find("simple:defaults") == nil, true)
click("simple:save")
expect("save: saved", last_ran(), "script-message-to workspace changes-save")
click("simple:undo")
expect("save: undone", last_ran(), "script-message-to workspace changes-undo")
mp.set_property_native("user-data/workspace", ws0)
refresh()

-- Show panel on startup: Simple's switch under the expert one, off and on again
expect("startup: its switch, on", find("simple:startup") ~= nil, true)
click("simple:startup")
refresh()
click("simple:startup")
refresh()
expect("startup: the switch doesn't hide it now", find("simple:startup") ~= nil, true)

-- The welcome card (idle, no file): the panel away; the next file brings it back as it was
local path_before = props.path
props.path = nil
panel = nil
mp.set_property_native("idle-active", true)
refresh()
expect("welcome: the panel hidden", find("simple:startup"), nil)
props.path = path_before
events["start-file"]()
refresh()
expect("a file: the panel back", find("simple:startup") ~= nil, true)
mp.set_property_native("idle-active", false)

-- The right-click menu: Show panel first, ticked while it shows; put back when mpv's menu is set again
mp.set_property_native("menu-data", { { title = "Play", cmd = "cycle pause" }, { title = "Open" } })
local m = props["menu-data"]
expect("menu: Show panel first", m[1].title, "Show panel")
expect("menu: ticked", m[1].state[1], "checked")
expect("menu: a line, then mpv's", m[2].type == "separator" and m[3].title == "Play", true)
mp.command = function(c) table.insert(ran, c) end
messages.panel("toggle")
expect("menu: hidden, unticked", props["menu-data"][1].state[1], nil)
expect("menu: not added twice", props["menu-data"][3].title, "Play")
mp.set_property_native("menu-data", { { title = "Play", cmd = "cycle pause" } })
expect("menu: back after mpv sets it again", props["menu-data"][1].title == "Show panel" and props["menu-data"][1].state[1] == nil, true)
messages.panel("show")
expect("menu: shown, ticked", props["menu-data"][1].state[1], "checked")

print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
