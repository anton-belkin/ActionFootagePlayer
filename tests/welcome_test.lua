-- The welcome card (mpv/scripts/side-panel/welcome.lua): shown when the player sits idle with no video, gone as a file
-- starts; its tiles, the Set up row and the links, and what they do. Over a stand-in for mpv. From the repository's folder:
-- luajit tests/welcome_test.lua

package.path = "mpv/scripts/side-panel/?.lua;" .. package.path

local tmp = os.tmpname()
os.remove(tmp)
os.execute("mkdir -p '" .. tmp .. "/app/plugins/side-panel' '" .. tmp .. "/home'")

local props = {
    platform = "darwin", ["osd-dimensions"] = { w = 1280, h = 800 }, ["display-hidpi-scale"] = 1, border = true, fullscreen = false,
    ["video-margin-ratio-right"] = 0, ["video-margin-ratio-bottom"] = 0, ["idle-active"] = false,
}
local observers, events, messages, bindings, sent, run = {}, {}, {}, {}, {}, {}
local timeouts = {}
local drawn = ""
local mp = {}
function mp.get_property_native(name, def) local v = props[name]; if v == nil then return def end; return v end
function mp.get_property(name, def) local v = props[name]; if v == nil or type(v) == "table" then return def end; return tostring(v) end
function mp.get_property_number(name, def) return tonumber(props[name]) or def end
function mp.observe_property(name, _, fn) observers[name] = observers[name] or {}; table.insert(observers[name], fn) end
function mp.register_event(name, fn) events[name] = fn end
function mp.register_script_message(name, fn) messages[name] = fn end
function mp.add_forced_key_binding(key, name, fn) bindings[name] = { key = key, fn = fn } end
function mp.remove_key_binding(name) bindings[name] = nil end
function mp.create_osd_overlay() return { update = function(self) drawn = self.data end, remove = function() drawn = "" end } end
function mp.add_timeout(_, fn)
    local t = { fn = fn, on = true }
    t.kill = function() t.on = false end
    timeouts[#timeouts + 1] = t
    return t
end
function mp.set_property_native(name, v) props[name] = v end
function mp.get_script_directory() return tmp .. "/app/plugins/side-panel" end
function mp.commandv(...) sent[#sent + 1] = { ... } end
function mp.command_native(c) run[#run + 1] = c.args; if c.args[1] == "mkdir" then os.execute("mkdir -p '" .. c.args[3] .. "'") end end
function mp.osd_message() end
mp.msg = { info = function() end, warn = function() end, error = function() end }
local utils = {
    join_path = function(a, b) return (a:gsub("/$", "")) .. "/" .. b end,
}
package.preload.mp = function() return mp end
package.preload["mp.utils"] = function() return utils end

local failures = 0
local function check(name, ok)
    if not ok then failures = failures + 1; print("FAIL " .. name) end
end
local function has(text) return drawn:find(text, 1, true) ~= nil end
local function set(name, v)
    props[name] = v
    for _, fn in ipairs(observers[name] or {}) do fn(name, v) end
end
local function fire()
    local due = timeouts
    timeouts = {}
    for _, t in ipairs(due) do if t.on then t.fn() end end
end

local real_getenv = os.getenv
os.getenv = function(k) if k == "HOME" then return tmp .. "/home" end return real_getenv(k) end

-- Asynchronous runs (the file dialog, setup.sh): answered by reply(args) -> output, status
local reply = function() return "", 0 end
function mp.command_native_async(c, done)
    run[#run + 1] = c.args
    local out, status = reply(c.args)
    done(true, { stdout = out, stderr = "", status = status })
end
local function ran(first, second)
    for _, a in ipairs(run) do if a[1] == first and (second == nil or a[2] == second) then return a end end
end

-- The tour, as the sample tile finds it
local armed = nil
package.loaded.tour = { arm = function(path) armed = path end }

local welcome = require 'welcome'

-- Idle: shown after a moment, not at once (a video opened from Finder comes a moment after the app starts)
check("not shown at start", not welcome.shown() and drawn == "")
set("idle-active", true)
check("not shown at once", not welcome.shown())
fire()
check("shown after a moment", welcome.shown() and has("Welcome to Action Footage Player"))
check("own clip tile", has("Open my own clip…") and has("drop a clip here") and has("copies keep the motion data"))
check("links", has("Camera settings for your next dive") and has("Send feedback"))
check("no sample tile without a sample", not has("Show me on a sample dive"))
check("no Set up row without setup.sh", not has("Open my camera's clips here") and #run == 0)

-- A file before the moment's up: never shown
welcome.hide()
set("idle-active", false)
set("idle-active", true)
events["start-file"]()
fire()
check("a file starting first: not shown", not welcome.shown())

-- A file starting while it shows: gone
welcome.show()
check("shown", welcome.shown())
events["start-file"]()
check("gone as a file starts", not welcome.shown() and drawn == "")

-- With the sample beside the plugins: its tile; pressed, it's copied to Movies, played here and the tour armed
os.execute("mkdir -p '" .. tmp .. "/app/sample'")
local f = io.open(tmp .. "/app/sample/" .. welcome.SAMPLE, "wb")
f:write(string.rep("x", 5 * 1024 * 1024 + 7))
f:close()
welcome.show()
check("sample tile", has("Show me on a sample dive") and has("Half a minute of reef"))
check("sample played", welcome.play_sample())
local copied = tmp .. "/home/Movies/Action Footage Player/" .. welcome.SAMPLE
local g = io.open(copied, "rb")
check("copied whole", g and g:seek("end") == 5 * 1024 * 1024 + 7)
if g then g:close() end
check("loaded here", sent[#sent][1] == "loadfile" and sent[#sent][2] == copied and sent[#sent][3] == "replace")
check("tour armed on it", armed == copied)
check("not shown in Finder", not ran("open", "-R"))

-- Idle in the app's empty window (force-window, a Mac): it goes first, the clip loads a moment later in a window of
-- its own (HDR and the Dolby Vision layer engage only on a new window; in the old one the picture blinked)
props["idle-active"], props["force-window"] = true, true
timeouts = {}
local before = #sent
welcome.load("/m/a.MP4")
check("empty window closed first", props["force-window"] == false and #sent == before)
fire()
check("then loaded", sent[#sent][1] == "loadfile" and sent[#sent][2] == "/m/a.MP4")
props["idle-active"] = false

-- Open my own clip: the system's file dialog, the clip picked loaded
reply = function(args) if args[1] == "osascript" then return "/Volumes/CARD/DCIM/DJI_0001.MP4\n", 0 end return "", 0 end
welcome.open_own()
check("file dialog", ran("osascript") ~= nil and ran("osascript")[3]:find("choose file", 1, true) ~= nil)
check("picked clip loaded", sent[#sent][1] == "loadfile" and sent[#sent][2] == "/Volumes/CARD/DCIM/DJI_0001.MP4")
local n = #sent
reply = function() return "", 1 end
welcome.open_own()
check("cancelled: nothing loaded", #sent == n)

-- The links: the divers' page at the camera settings, feedback to whoever handles afp-feedback
welcome.camera_settings()
check("camera settings page", ran("open", "https://actionfootageplayer.ch/divers.html#setup") ~= nil)
welcome.feedback()
check("feedback message", sent[#sent][1] == "script-message" and sent[#sent][2] == "afp-feedback")

-- The Mac app's setup.sh beside the plugins: the row, asked whether it's set already
local setup = tmp .. "/app/setup.sh"
local sf = io.open(setup, "w"); sf:write("#!/bin/sh\n"); sf:close()
welcome.hide()
reply = function(args) if args[2] == "is-default" then return "no\n", 0 end return "", 0 end
welcome.show()
check("asked is-default", ran(setup, "is-default") ~= nil and welcome.setup_state == "no")
check("Set up row", has("Open my camera's clips here") and has("Double-click an MP4") and has("Set up"))
-- Set up: setup.sh all; macOS's dialog still to confirm
reply = function(args)
    if args[2] == "all" then return "DJI's Rec.709 LUT: x\nActionFootagePlayer becomes the default app for MP4 videos once you confirm it in macOS's dialog\n", 0 end
    return "", 0
end
welcome.set_up(welcome.render)
check("ran setup all", ran(setup, "all") ~= nil)
check("set, confirm in macOS", welcome.setup_state == "yes" and has("✓ Set") and has("Confirm it in macOS"))
-- Asked again on another show: not (it's known)
local runs = #run
welcome.hide(); welcome.show()
check("asked once", #run == runs)
-- What went wrong, said under the row
welcome.setup_state, welcome.setup_note = "no", nil
reply = function(args)
    if args[2] == "all" then return "Couldn't make ActionFootagePlayer the default app for MP4 videos\n", 1 end
    return "", 0
end
welcome.set_up(welcome.render)
check("failed, said", welcome.setup_state == "failed" and has("Couldn't make ActionFootagePlayer") and has("Set up"))
-- Already the default when shown: set from the start
package.loaded.welcome = nil
reply = function(args) if args[2] == "is-default" then return "yes\n", 0 end return "", 0 end
local w2 = require 'welcome'
w2.show()
check("already set", w2.setup_state == "yes" and w2.setup_button() == "✓ Set")
w2.hide()

-- Windows: the sample to Videos, no Set up row (its installer sets the app for MP4 videos)
props.platform = "windows"
package.loaded.welcome = nil
check("Windows videos folder", (function()
    os.getenv = function(k) if k == "USERPROFILE" then return "C:\\Users\\a" end return real_getenv(k) end
    local w = require 'welcome'
    return w.videos_dir() == "C:\\Users\\a\\Videos\\Action Footage Player" and w.setup_path() == nil
end)())

os.execute("rm -rf '" .. tmp .. "'")
if failures > 0 then print(failures .. " failed"); os.exit(1) end
print("welcome_test: ok")
