-- An iPhone's clip by its model (Anton's feedback 2026-12-15, points 1-3), in the gyroflow plugin over a fake mpv
-- (the rig of tests/gyroflow_plain_denoise_test.lua):
--   1. a phone that stabilizes its video (the 4S on, the front camera from the XS on) says so (phone.steadied, the
--      Simple panel's "optional" ring), an older one or an old one's front camera doesn't;
--   2. the denoise it opens with, unless saved for the clip: Stronger for the 5 and older, on for the 5s-6s, off from the
--      7 on, and that's what it opened with (user-data/gyroflow/opened: no Save for opening it);
--   3. "never under water" kept for the camera (camera-set, ~~state/afp-cameras.json): its next clips play above water
--      and aren't asked; a clip's own and its folder's answers still win; an action camera named only once its lens
--      answer comes follows it then.
-- And Wide by default (2026-12-15): a clip with nothing saved, or saved with the stabilization off, is on in Wide.
-- From the repository's folder: luajit tests/gyroflow_phone_test.lua


package.path = "mpv/scripts/gyroflow/?.lua;mpv/scripts/workspace/?.lua;" .. package.path

local failures, checks = 0, 0
local function expect(what, got, want)
    checks = checks + 1
    if got ~= want then
        failures = failures + 1
        print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
end

-- JSON stand-ins: Lua table literals
local function serialize(v)
    if type(v) == "table" then
        local parts = {}
        for k, x in pairs(v) do
            parts[#parts + 1] = "[" .. (type(k) == "string" and string.format("%q", k) or tostring(k)) .. "]=" .. serialize(x)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return type(v) == "string" and string.format("%q", v) or tostring(v)
end
local function parse(s)
    local f = loadstring("return " .. (s or ""))
    if not f then return nil end
    local ok, v = pcall(f)
    return ok and v or nil
end

-- A folder with the clip, its Gyroflow project, and the plugin's files the script looks for
local dir = os.tmpname()
os.remove(dir)
os.execute("mkdir -p '" .. dir .. "'")
local function write(p, text) local f = io.open(p, "w"); f:write(text); f:close() end
local clip = dir .. "/IMG_0608.MOV"
write(clip, "")
write(dir .. "/gyroflow-gpu-table", "")
write(dir .. "/gyroflow-probe", "")
-- What gyroflow-probe says of the clip, and its lens answer (--lens: once the clip plays; each case sets them)
local probe, lens_probe = {}, {}

-- The fake mpv: properties, observers, events, hooks, script messages; anything else does nothing
local props = { platform = "darwin", path = clip, filename = "IMG_0608.MOV", vo = "gpu-next", ["mpv-version"] = "mpv 0.42.0",
                -- The app's own mpv (patch 0015: it lets go of shaders itself)
                ["option-info/video-join/name"] = "video-join",
                ["osd-dimensions"] = { w = 1920, h = 1080 }, ["display-width"] = 1920, ["display-height"] = 1080, pause = true }
local observers, events, hooks, messages, requests = {}, {}, {}, {}, {}
-- What gyroflow-gpu-table says it can't do (nil: it can), and the cards shown
local unsupported, cards = nil, {}
-- The table's answer held back until the test lets it go (deferred.go()), and the output size it says
local deferred, reply_output = nil, { 3840, 2160 }
-- mpv's geometry and its shader list as the plugin writes them, in order
local writes = {}
local GEOMETRY = { ["file-local-options/video-rotate"] = true, ["file-local-options/video-aspect-override"] = true,
                   ["file-local-options/video-crop"] = true, ["file-local-options/glsl-shaders"] = true }
local function logged(name, v)
    if GEOMETRY[name] then
        local copy = v
        if type(v) == "table" then copy = {} for i, x in ipairs(v) do copy[i] = x end end
        writes[#writes + 1] = { name = name, value = copy }
    end
end
local function changed(name)
    for _, o in ipairs(observers) do
        if o.name == name or name:sub(1, #o.name + 1) == o.name .. "/" then o.fn(o.name, props[o.name]) end
    end
end
local mp = {
    msg = setmetatable({}, { __index = function() return function() end end }),
    get_script_directory = function() return dir end,
    get_script_name = function() return "gyroflow" end,
    -- mpv's shader list is the file's (file-local) as the plugin writes it
    get_property_native = function(name, def) if name == "glsl-shaders" then name = "file-local-options/glsl-shaders" end
        local v = props[name]; if v == nil then return def end; return v end,
    get_property = function(name, def) local v = props[name]; if v == nil or type(v) == "table" then return def end; return tostring(v) end,
    get_property_number = function(name, def) return tonumber(props[name]) or def end,
    get_property_bool = function(name, def) local v = props[name]; if v == nil then return def end; return v == true end,
    set_property_native = function(name, v) logged(name, v); props[name] = v; changed(name); return true end,
    observe_property = function(name, _, fn) observers[#observers + 1] = { name = name, fn = fn } end,
    register_event = function(name, fn) events[name] = events[name] or {}; table.insert(events[name], fn) end,
    add_hook = function(name, prio, fn) hooks[#hooks + 1] = { name = name, prio = prio, fn = fn } end,
    register_script_message = function(name, fn) messages[name] = fn end,
    -- As mpv's defaults.lua: a key binding's name is a script message too (one of the same name taken over)
    add_key_binding = function(_, name, fn) if name then messages[name] = function() fn({ event = "press" }) end end end,
    add_timeout = function(_, fn) local t = { kill = function() end, is_enabled = function() return false end, resume = function() end }; fn(); return t end,
    add_periodic_timer = function() return { kill = function() end, resume = function() end, is_enabled = function() return false end, stop = function() end } end,
    get_time = function() return 0 end,
    -- ~~state: the test's folder (the answers kept for a camera)
    command_native = function(c) if type(c) == "table" and c[1] == "expand-path" then return (c[2]:gsub("^~~state", dir)) end return nil end,
    -- gyroflow-gpu-table --player: the request kept, a shader answered at once
    command_native_async = function(c, fn)
        local args = c.args or {}
        if args[1] == dir .. "/gyroflow-probe" and args[2] == "--lens" then
            fn(true, { status = 0, stdout = serialize(lens_probe) })
        elseif args[1] == dir .. "/gyroflow-probe" then
            fn(true, { status = 0, stdout = serialize(probe) })
        elseif args[2] == "--player" then
            requests[#requests + 1] = args[3]
            if unsupported then
                fn(true, { status = 0, stdout = "{[\"unsupported\"]=" .. string.format("%q", unsupported) .. "}" })
            else
                local answer = function() fn(true, { status = 0, stdout = "{[\"shader\"]=" .. string.format("%q", args[4]) .. ",[\"mode\"]=\"grid\",[\"output\"]={"
                    .. reply_output[1] .. "," .. reply_output[2] .. "}}" }) end
                if deferred then deferred.pending[#deferred.pending + 1] = answer else answer() end
            end
        end
        return {}
    end,
    create_osd_overlay = function() return { update = function() end, remove = function() end } end,
}
mp.set_property = function(name, v) logged(name, v); props[name] = v; changed(name); return true end
mp.set_property_number = mp.set_property_native
mp.set_property_bool = mp.set_property_native
mp.notify = function(t) cards[#cards + 1] = t end
setmetatable(mp, { __index = function() return function() end end })
package.preload.mp = function() return mp end
package.preload["mp.options"] = function()
    return { read_options = function() end }
end
package.preload["mp.utils"] = function()
    return {
        join_path = function(a, b) return a .. "/" .. b end,
        split_path = function(p) return p:match("^(.*/)([^/]*)$") end,
        file_info = function(p)
            local f = io.open(p, "r")
            if not f then return nil end
            f:close()
            return { is_file = true, is_dir = false, size = 0, mtime = 0 }
        end,
        readdir = function() return {} end,
        parse_json = parse,
        format_json = serialize,
        getpid = function() return 1 end,
        get_env_list = function() return {} end,
        to_string = tostring,
    }
end

dofile("mpv/scripts/gyroflow/main.lua")

-- The clip loaded (the on_load hook) with what the probe says, what's saved for it, and the water answered
local function load(p, saved, answer, lp, folder)
    probe, lens_probe = p, lp or { camera = p.camera or "", lens = "" }
    props["user-data/workspace"] = { path = clip, clip = clip, view = saved, input = { underwater = answer }, folder = folder or {} }
    props["user-data/dji_telemetry"] = nil
    requests = {}
    for _, h in ipairs(hooks) do
        if h.name == "on_load" then h.fn({ defer = function() end, cont = function() end }) end
    end
    for _, fn in ipairs(events["file-loaded"] or {}) do fn() end
end
local function finish()
    for _, fn in ipairs(events["end-file"] or {}) do fn() end
end
local function lens() local r = parse(requests[#requests]); return r and r.lens or "none" end
local HERO12 = { mode = "default", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = "HyperSmooth" }
local ROCKSTEADY = { width = 3840, height = 2160, fps = 60, water = true, lens = "DJI Osmo Action 6 4K", stabilized_in_camera = "EIS: RockSteady" }
local function gpu_denoise() local r = parse(requests[#requests]); return r and r.gpu_denoise end
local MOTION = { mode = "default", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = false }
local LENS_ONLY = { width = 2704, height = 1520, fps = 30, water = false, lens = "GoPro HERO4 Black 2.7K", stabilized_in_camera = false }
local NO_LENS = { width = 1920, height = 1080, fps = 30, water = false, lens = "", reason = "Unsupported file format" }


local phones = require 'phones'
local function g(k) return props["user-data/gyroflow/" .. k] end
local function opened(k) local o = g("opened"); return type(o) == "table" and o[k] end
local function iphone(model, extra)
    local p = { width = 1280, height = 720, fps = 30, water = false, lens = "", reason = "Apple " .. model .. ": no motion data",
                camera = "Apple " .. model }
    for k, v in pairs(extra or {}) do p[k] = v end
    return p
end
local function lens_of(model, kind) return { camera = "Apple " .. model, lens = "", meta = { make = "Apple", model = model, lens = kind } } end

-- ---- The list itself
local CASES = {
    -- model, back camera steadied, front steadied, denoise
    { "iPhone", false, false, "strong" }, { "iPhone 3GS", false, false, "strong" }, { "iPhone 4", false, false, "strong" },
    { "iPhone 4S", true, false, "strong" }, { "iPhone 5", true, false, "strong" }, { "iPhone 5c", true, false, "strong" },
    { "iPhone 5s", true, false, "normal" }, { "iPhone 6", true, false, "normal" }, { "iPhone 6 Plus", true, false, "normal" },
    { "iPhone 6s Plus", true, false, "normal" }, { "iPhone SE", true, false, "normal" },
    { "iPhone 7", true, false, "none" }, { "iPhone 8 Plus", true, false, "none" }, { "iPhone X", true, false, "none" },
    { "iPhone XS", true, true, "none" }, { "iPhone XS Max", true, true, "none" }, { "iPhone XR", true, true, "none" },
    { "iPhone SE (2nd generation)", true, true, "none" }, { "iPhone 11 Pro Max", true, true, "none" },
    { "iPhone 14 Pro", true, true, "none" }, { "iPhone 16e", true, true, "none" }, { "iPhone Air", true, true, "none" },
}
for _, c in ipairs(CASES) do
    local back, front = phones.of("Apple " .. c[1], "wide"), phones.of(c[1], "front")
    expect(c[1] .. ": an iPhone", back ~= nil, true)
    expect(c[1] .. ": back camera steadied", back and back.steadied, c[2])
    expect(c[1] .. ": front camera steadied", front and front.steadied, c[3])
    expect(c[1] .. ": its denoise", back and back.denoise, c[4])
    expect(c[1] .. ": said where steadied", back and back.how ~= nil, c[2])
end
expect("the lens not known yet: as the back camera", phones.of("Apple iPhone 5s").steadied, true)
expect("not an iPhone", phones.of("GoPro HERO7 Black"), nil)
expect("nothing", phones.of(nil), nil)

-- ---- Point 1: steadied in the phone (the panel reads phone.how as the camera's own stabilization)
load(iphone("iPhone 14 Pro"), nil, "no", lens_of("iPhone 14 Pro", "wide"))
expect("14 Pro: the camera named", g("camera"), "Apple iPhone 14 Pro")
expect("…steadied in the phone", type(g("phone")) == "table" and g("phone").steadied, true)
expect("…said as the phone's own", g("phone").how, "iPhone's own")
expect("…no in_camera of the probe's: an action camera's rules stay out of it", g("in_camera"), false)
-- Its switch off as it opens, as for a clip an action camera steadied above water: the panel's "not needed", no Save
expect("…the stabilization off as it opens", g("view"), "off")
expect("…opened so", opened("view"), "off")
finish()
-- Saved with the stabilization on: as saved
load(iphone("iPhone 14 Pro"), { view = "normal" }, "no", lens_of("iPhone 14 Pro", "wide"))
expect("14 Pro saved on: on", g("view") ~= "off", true)
finish()
-- Under water (answered so): on, as an action camera's (steadied again where there's motion to do it with)
load(iphone("iPhone 14 Pro"), nil, "yes", lens_of("iPhone 14 Pro", "wide"))
expect("14 Pro under water: the stabilization on", g("view") ~= "off", true)
finish()
-- An iPhone 4: not steadied, its switch as any clip's
load(iphone("iPhone 4"), nil, "no")
expect("iPhone 4: not steadied", g("phone").steadied, false)
expect("…its switch as any clip's", g("view") ~= "off", true)
finish()
-- IMG_0608: an iPhone 5s's front camera (iOS 7: "Front"), not steadied
load(iphone("iPhone 5s"), nil, "no", lens_of("iPhone 5s", "front"))
expect("5s front camera: not steadied", g("phone").steadied, false)
expect("…no own stabilization to say", g("phone").how, nil)
expect("…its switch back as any clip's once that's known", g("view") ~= "off", true)
expect("…and opened so: no Save", opened("view") ~= "off", true)
finish()

-- ---- Point 2: the denoise it opens with
load(iphone("iPhone 4"), nil, "no")
expect("iPhone 4: denoised", g("denoise"), true)
expect("…Stronger", g("denoise_strong"), true)
expect("…through the warp as recorded", lens(), "plain")
expect("…opened so: no Save for it", opened("denoise"), true)
expect("…Stronger opened so too", opened("denoise_strong"), true)
-- switched off by hand: the person's, not what it opened with
messages.still()
expect("…switched off by hand", g("denoise"), false)
expect("…what it opened with as it was", opened("denoise"), true)
finish()
load(iphone("iPhone 6"), nil, "no")
expect("iPhone 6: denoised", g("denoise"), true)
expect("…not Stronger", g("denoise_strong"), false)
expect("…opened so", opened("denoise"), true)
expect("…not Stronger, opened so", opened("denoise_strong"), false)
finish()
load(iphone("iPhone 7"), nil, "no")
expect("iPhone 7: the phone denoised it: off", g("denoise"), false)
expect("…opened so", opened("denoise"), false)
finish()
-- The person's own switch, saved for the clip, wins
load(iphone("iPhone 5"), { denoise = false }, "no")
expect("iPhone 5 saved without denoise: off", g("denoise"), false)
finish()
load(iphone("iPhone 5"), { denoise = true, denoise_strong = false }, "no")
expect("iPhone 5 saved with the denoise not Stronger: as saved", g("denoise_strong"), false)
finish()
load(iphone("iPhone 14 Pro"), { denoise = true }, "no")
expect("14 Pro saved with the denoise on: on", g("denoise"), true)
finish()
-- Another camera: as before (no motion data: off)
load({ width = 1920, height = 1080, fps = 30, water = false, lens = "", reason = "Unsupported file format" }, nil, "no")
expect("not a phone: no phone", g("phone"), false)
expect("…the denoise off as before", g("denoise"), false)
finish()

-- ---- Point 3: never under water, kept for the camera
local function camera_file() local f = io.open(dir .. "/afp-cameras.json") if not f then return nil end local t = f:read("*a") f:close() return parse(t) end
-- Unanswered: a phone doesn't play as under water by default (an action camera does)
load(iphone("iPhone 14 Pro"), nil, nil)
expect("14 Pro unanswered: not as under water", g("underwater") ~= "yes", true)
expect("…nothing kept for the camera", next(g("camera_answers")), nil)
messages["camera-set"]("underwater", "no")
expect("…kept for the camera", camera_file() and camera_file().cameras["Apple iPhone 14 Pro"].underwater, "no")
expect("…said for the camera", g("camera_answers").underwater, "no")
expect("…this clip plays above water", g("underwater"), "no")
finish()
-- The next clip of that camera: above water, asked nothing (the panel's answer is the camera's)
load(iphone("iPhone 14 Pro"), nil, nil)
expect("next 14 Pro clip: above water", g("underwater"), "no")
expect("…the camera's answer said", g("camera_answers").underwater, "no")
finish()
-- Its own answer, and its folder's, win
load(iphone("iPhone 14 Pro"), nil, "yes")
expect("a 14 Pro clip answered yes itself: under water", g("underwater"), "yes")
finish()
load(iphone("iPhone 14 Pro"), nil, nil, nil, { underwater = "yes" })
expect("…its folder answered yes: under water", g("underwater"), "yes")
finish()
-- Another phone: not this one's answer
load(iphone("iPhone 7"), nil, nil)
expect("an iPhone 7: nothing kept for it", next(g("camera_answers")), nil)
finish()
-- An action camera named only by its lens answer: plays as under water as it opens (unanswered), above water once named
local HERO = { mode = "default", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = false }
load(HERO, nil, nil, { camera = "GoPro HERO7 Black", lens = "GoPro HERO7 Black Wide" })
expect("HERO7, nothing kept: as under water", g("underwater"), "yes")
messages["camera-set"]("underwater", "no")
expect("…kept for it: above water now", g("underwater"), "no")
finish()
load(HERO, nil, nil, { camera = "GoPro HERO7 Black", lens = "GoPro HERO7 Black Wide" })
expect("next HERO7 clip: above water once its lens answer names it", g("underwater"), "no")
expect("…what the warp asks", parse(requests[#requests]).underwater, "no")
finish()
-- Forgotten
load(iphone("iPhone 14 Pro"), nil, nil)
messages["camera-set"]("underwater", "forget")
expect("forgotten for the 14 Pro", camera_file().cameras["Apple iPhone 14 Pro"], nil)
expect("…said", next(g("camera_answers")), nil)
finish()

-- ---- Wide by default (Anton 2026-12-15: Crop throws picture away, so only a choice makes it)
load(MOTION, nil, "no")
expect("nothing saved: Wide", g("view"), "wide")
expect("…opened so: no Save", opened("view"), "wide")
finish()
load(MOTION, { view = "normal" }, "no")
expect("saved in Crop: Crop", g("view"), "normal")
expect("…opened so", opened("view"), "normal")
finish()
-- Saved with the stabilization off: on again in Wide, not in Crop (take() made every view but wide normal)
load(MOTION, { view = "off" }, "no")
expect("saved off: off", g("view"), "off")
expect("…in Wide when on again", g("last_view"), "wide")
messages["view"]("on")
expect("…on again: Wide", g("view"), "wide")
finish()
-- Steadied in the phone, its switch off as it opens: on in Wide
load(iphone("iPhone 14 Pro"), nil, "no", lens_of("iPhone 14 Pro", "wide"))
expect("14 Pro: on in Wide", g("last_view"), "wide")
finish()

os.execute("rm -rf '" .. dir .. "'")
print(("%d checks, %d failed"):format(checks, failures))
if failures > 0 then os.exit(1) end
