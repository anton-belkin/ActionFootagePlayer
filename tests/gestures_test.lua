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

print(("gestures_test: %d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
