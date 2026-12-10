-- The underwater colour's default (mpv/scripts/dlogm/uwcolor.lua, on=auto): on for a GoPro's plain SDR clip under
-- water, off for the rest; it follows the water answer until it's switched by hand or the clip has its own.
-- Run: luajit tests/uwcolor_auto_test.lua
package.path = "mpv/scripts/dlogm/?.lua;" .. package.path

local failures = 0
local function check(name, got, want)
    if got ~= want then failures = failures + 1; print("FAIL " .. name .. ": got " .. tostring(got) .. ", want " .. tostring(want)) end
end

local props = { path = "/m/GX010001.MP4" }
local observers, messages, ran = {}, {}, {}
local mp = { msg = { info = function() end, verbose = function() end, warn = function() end } }
function mp.get_property(k) local v = props[k]; return v ~= nil and tostring(v) or nil end
function mp.get_property_native(k) return props[k] end
function mp.get_property_number(k, d) return tonumber(props[k]) or d end
function mp.set_property_native(k, v) props[k] = v end
function mp.observe_property(k, _, fn) observers[k] = observers[k] or {}; table.insert(observers[k], fn) end
function mp.register_event() end
function mp.register_script_message(n, fn) messages[n] = fn end
function mp.add_key_binding() end
function mp.add_periodic_timer() return { kill = function() end, stop = function() end, resume = function() end } end
function mp.command_native_async() end
function mp.commandv(...) ran[#ran + 1] = table.concat({ ... }, " ") end
function mp.get_script_name() return "dlogm" end
function mp.get_time() return 0 end
function mp.osd_message() end
package.preload['mp'] = function() return mp end
package.preload['mp.options'] = function() return { read_options = function() end } end
package.preload['uw_estimate'] = function() return setmetatable({}, { __index = function() return function() return {} end end }) end

local uw = require 'uwcolor'
local function ws(t) props["user-data/workspace"] = t; for _, fn in ipairs(observers["user-data/workspace"] or {}) do fn() end end
local function state() return props["user-data/uwcolor"] end
local function last() return ran[#ran] end

-- A GoPro SDR clip, unanswered: plays as under water, so on
ws({ path = "/m/GX010001.MP4", input = {}, folder = {} })
check("gopro unanswered: on", uw.file_start(true), true)
check("…its default says so", state().defaults.uw, true)
-- Answered above water: off, the dlogm plugin told
ran = {}
ws({ path = "/m/GX010001.MP4", input = { underwater = "no" }, folder = {} })
check("answered no: off", state().uw, false)
check("…the curve taken away", last(), "script-message-to dlogm uw-color no")
-- The folder says under water
ws({ path = "/m/GX010001.MP4", input = {}, folder = { underwater = "yes" } })
check("folder yes: on", state().uw, true)

-- Not a GoPro SDR clip (log, HDR, another camera): off, even under water
ws({ path = "/m/GX010001.MP4", input = { underwater = "yes" }, folder = {} })
check("other clip: off", uw.file_start(false), false)
ws({ path = "/m/GX010001.MP4", input = { underwater = "no" }, folder = {} })
check("other clip: the answer doesn't move it", state().uw, false)

-- Its own uw in the source: that, whatever the rule
ws({ path = "/m/GX010001.MP4", input = { uw = false, underwater = "yes" }, folder = {} })
check("own uw: kept", uw.file_start(true), false)

-- Switched by hand: the answer no longer moves it
ws({ path = "/m/GX010001.MP4", input = { underwater = "yes" }, folder = {} })
uw.file_start(true)
messages["uw-set"]("uw", "no")
check("by hand: off", state().uw, false)
ws({ path = "/m/GX010001.MP4", input = { underwater = "yes" }, folder = { underwater = "yes" } })
check("by hand: stays off", state().uw, false)

if failures > 0 then print(failures .. " failed"); os.exit(1) end
print("uwcolor_auto_test: ok")
