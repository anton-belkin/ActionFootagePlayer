-- The Simple panel's Quality steps (gyroflow/steps.lua) and "Step down?" when frames drop (gyroflow/quality.lua over a
-- fake mpv): each step's settings and the step read back from them, the default settings at Balanced, and a card
-- offering the next step down where the settings are at a step (the old list, paused, where they're not).
-- From the repository's folder: luajit tests/gyroflow_steps_test.lua

package.path = "mpv/scripts/gyroflow/?.lua;" .. package.path

local failures, checks = 0, 0
local function expect(what, got, want)
    checks = checks + 1
    if got ~= want then
        failures = failures + 1
        print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
end

-- ---- steps.lua
local steps = require 'steps'
local function as_table(list)
    local t = {}
    for _, kv in ipairs(list) do t[kv[1]] = kv[2] end
    return t
end
for _, step in ipairs(steps.ORDER) do
    expect(step .. " reads back", steps.current(as_table(steps.settings(step))), step)
end
expect("fast's size", as_table(steps.settings("fast")).resolution, "1080")
expect("balanced's denoise", as_table(steps.settings("balanced")).temporal_denoise, "light")
expect("best's denoise", as_table(steps.settings("best")).temporal_denoise, "full")
expect("chromatic_skip as a bool", steps.current({ resolution = "auto", temporal_denoise = "light", edges = "sphere", chromatic_skip = false }), "balanced")
expect("off the steps", steps.current({ resolution = "video", temporal_denoise = "light", edges = "sphere", chromatic_skip = false }), nil)
expect("one down from balanced", steps.lower("balanced"), "fast")
expect("none below fastest", steps.lower("fastest"), nil)
expect("none below no step", steps.lower(nil), nil)
expect("what fast leaves off", table.concat(steps.off("fast"), ","), "denoise,colour fringes")
expect("best leaves nothing off", #steps.off("best"), 0)
expect("fast said", steps.says("fast"), "renders at 1080p, denoise and colour fringes off")

-- The player's defaults (main.lua's options) are Balanced
local main = io.open("mpv/scripts/gyroflow/main.lua"):read("*a")
local function default(key)
    return main:match("local o = {[^\n]-[ {]" .. key .. ' = "([^"]*)"') or main:match("local o = {[^\n]-[ {]" .. key .. " = (%a+)")
end
expect("defaults are Balanced", steps.current({ resolution = default("resolution"), temporal_denoise = default("temporal_denoise"),
                                                 edges = default("edges"), chromatic_skip = default("chromatic_skip") == "true" }), "balanced")

-- ---- quality.lua over a fake mpv
local now, timers, props, cards, osd = 0, {}, {}, {}, nil
local mp = {
    msg = { info = function() end, warn = function() end },
    get_time = function() return now end,
    register_event = function() end,
    observe_property = function() end,
    add_periodic_timer = function(_, fn) timers[#timers + 1] = fn end,
    get_property_number = function(k) return props[k] end,
    get_property_native = function(k) return props[k] end,
    set_property_native = function(k, v) props[k] = v end,
    osd_message = function(t) osd = t end,
    notify = function(t) cards[#cards + 1] = t end,
}
package.loaded.mp = mp
package.loaded['mp.input'] = false
package.loaded.notify_client = { there = function() return true end }
local quality = require 'quality'

local step, went, set = "balanced", nil, {}
local o = { ask_when_slow = true, resolution = "auto" }
quality.init(o, {
    stabilizing = function() return true end,
    short_side = function() return 1080 end,
    edges = function() return "sphere" end,
    chromatic = function() return false end,
    denoise = function() return "light" end,
    set = function(k, v) set[k] = v end,
    step = function() return step end,
    step_to = function(s) went = s end,
})
props["pause"], props["seeking"], props["speed"], props["estimated-vf-fps"] = false, false, 1, 60
local function play(seconds, dropped_per_second)
    for _ = 1, seconds do
        now = now + 1
        props["frame-drop-count"] = (props["frame-drop-count"] or 0) + dropped_per_second
        for _, fn in ipairs(timers) do fn() end
    end
end
play(10, 0)
expect("no card while it keeps up", #cards, 0)
play(5, 20)
expect("a card when frames drop", #cards, 1)
local c = cards[1] or {}
expect("it offers the step below", c.buttons and c.buttons[1].label, "Step down to Fast")
expect("playback goes on", props["pause"], false)
c.on_answer("down")
expect("Step down goes to Fast", went, "fast")

-- Off the steps: the old list, paused
quality.changed()
step, cards = nil, {}
play(10, 20)
expect("no card off the steps", #cards, 0)
expect("paused instead", props["pause"], true)

-- At Fastest with nothing lighter left: nothing asked
quality.changed()
props["pause"], osd, step = false, nil, "fastest"
local q2 = quality
q2.init({ ask_when_slow = true, resolution = "720" }, {
    stabilizing = function() return true end, short_side = function() return 720 end, edges = function() return "off" end,
    chromatic = function() return false end, denoise = function() return nil end, set = function() end,
    step = function() return "fastest" end, step_to = function() end,
})
play(10, 20)
expect("nothing below Fastest: no card", #cards, 0)

print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
