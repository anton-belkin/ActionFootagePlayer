-- The trackpad's gestures in crop mode (mpv/scripts/gyroflow/gestures.lua, h.move): the messages waiting are gathered
-- and applied as one change once they're handled, as the 360 view does. Each change sets glsl-shader-opts, which waits
-- for the VO up to a refresh: one change per message fell further and further behind the fingers (Anton 2026-12-12:
-- pinch, pan and rotate slow and laggy in photo framing, the mouse's drag fine).
-- From the repository's folder: luajit tests/gestures_test.lua

local props, messages, timers = { ["mouse-pos"] = { x = 400, y = 300, hover = true }, ["display-hidpi-scale"] = 2 }, {}, {}
local mp = {
    get_property_native = function(k) return props[k] end,
    get_property_number = function(k) return tonumber(props[k]) end,
    set_property_native = function(k, v) props[k] = v end,
    observe_property = function() end,
    register_script_message = function(name, fn) messages[name] = fn end,
    add_timeout = function(_, fn) timers[#timers + 1] = fn end,
    add_forced_key_binding = function() end,
    remove_key_binding = function() end,
}
package.preload['mp'] = function() return mp end
package.path = "mpv/scripts/gyroflow/?.lua;" .. package.path
local gestures = require 'gestures'

local failures, checks = 0, 0
local function expect(what, got, want)
    checks = checks + 1
    if got ~= want then failures = failures + 1; print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want))) end
end
local function near(what, got, want)
    checks = checks + 1
    if type(got) ~= "number" or math.abs(got - want) > 1e-9 then
        failures = failures + 1; print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
end
-- The loop turned: what waits for the messages to be handled
local function turn()
    local t = timers
    timers = {}
    for _, fn in ipairs(t) do fn() end
end

local moves = {}
local g = gestures.new({ prefix = "crop", pan = function() end, zoom = function() end, roll = function() end,
                         reset = function() end, move = function(m) moves[#moves + 1] = m end })
g:set(true)
local msg = messages.gesture

-- A pinch turning as it goes, and a two-finger scroll: one change for the messages waiting
msg("magnify", "0.1", "changed", "1.0", "11")
msg("rotate", "2", "changed", "1.001", "12")
msg("magnify", "0.1", "changed", "1.002", "13")
msg("scroll", "3", "-1", "changed", "1.003", "14")
msg("scroll", "2", "0", "changed", "1.004", "15")
expect("nothing applied while messages wait", #moves, 0)
turn()
expect("applied once", #moves, 1)
local m = moves[1]
near("the zoom multiplied", m.zoom, 1.1 * 1.1)
near("the turns added", m.roll, 2)
near("the scroll added, in pixels", m.dx, 10)
near("…both ways", m.dy, -2)
near("the point taken: where the mouse was, moved by all of it", m.x, 410)
expect("the last message's number with it", g.input_seq, 15)
turn()
expect("nothing more", #moves, 1)

-- A coasting scroll after the fingers are off: left out, its number counted
msg("scroll", "5", "0", "momentum", "1.1", "16")
turn()
expect("coasting not applied", #moves, 1)
expect("…its number counted", g.input_seq, 16)

-- A mouse's smooth wheel (no phase): zooms, gathered too
msg("scroll", "0", "10", "none", "1.2", "17")
msg("scroll", "0", "10", "none", "1.21", "18")
turn()
expect("the wheel: one change", #moves, 2)
near("…its zoom, a click's for each 10 points", moves[2].zoom, gestures.WHEEL_ZOOM ^ 2)

-- Off: nothing gathered, nothing applied
g:set(false)
msg("magnify", "0.1", "changed", "1.3", "19")
turn()
expect("off: nothing", #moves, 2)


-- Over the side panel, which scrolls by the trackpad's messages (user-data/afp/panel_scroll): left on as the mouse
-- leaves the video (the panel turns them off as it leaves the panel); the 360 view told (its VO stops turning by them)
mp.set_property_native = function(k, v) props[k] = v; return true end
local told = {}
local g3 = gestures.new({ prefix = "view360", pan = function() end, zoom = function() end, roll = function() end,
                          reset = function() end, away = function(a) told[#told + 1] = a end })
g3:set(true)
expect("on over the video", props["macos-gesture-messages"], true)
props["user-data/afp/panel_scroll"] = true
g3.set_away(true)
expect("over the panel that scrolls by them: left on", props["macos-gesture-messages"], true)
expect("the 360 view told it's away", told[#told], true)
g3.set_away(false)
expect("back over the video: on", props["macos-gesture-messages"], true)
expect("…told", told[#told], false)
props["user-data/afp/panel_scroll"] = false
g3.set_away(true)
expect("beside the video with no panel scrolling: off", props["macos-gesture-messages"], false)
g3:set(false)

-- Framing turned on from the side panel (the mouse over it, the panel scrolling by the messages): the messages left on
-- for it, and the gestures said only once their bindings are in, so the panel binds its own over them (Anton
-- 2026-12-13: the panel took no click or scroll right after framing was turned on)
do
    local order = {}
    mp.add_forced_key_binding = function(_, name) order[#order + 1] = "bind " .. name end
    mp.set_property_native = function(k, v)
        if k == "user-data/afp/gestures" then order[#order + 1] = "said" end
        props[k] = v; return true
    end
    props["mouse-pos"] = { x = 1200, y = 300, hover = true }
    props["osd-dimensions"] = { w = 1280, h = 720 }
    props["video-margin-ratio-right"] = 0.3
    props["user-data/afp/panel_scroll"] = true
    props["macos-gesture-messages"] = true
    local gc = gestures.new({ prefix = "crop2", pan = function() end, zoom = function() end, roll = function() end,
                              reset = function() end, move = function() end })
    gc:set(true)
    expect("from the panel: away", gc.away, true)
    expect("from the panel: the messages left on for its scroll", props["macos-gesture-messages"], true)
    expect("said after the bindings", order[#order], "said")
    expect("…bound first", order[1] ~= nil and order[1]:find("^bind ") ~= nil, true)
    gc:set(false)
    expect("off with the mouse over the panel: still on for its scroll", props["macos-gesture-messages"], true)
    props["user-data/afp/panel_scroll"] = false
    props["video-margin-ratio-right"] = nil
end
print(("gestures_test: %d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
