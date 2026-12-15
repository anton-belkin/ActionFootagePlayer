-- The motion a clip is stabilized with where it has both its own (gyro) and motion measured from the picture beside
-- it (<stem>.afp-motion), in the gyroflow plugin over a fake mpv (Anton 2026-12-14: "a choice of the data used for
-- stabilization: motion from the picture or the camera's data"): the camera's unless the source chose the picture;
-- motion-source switches it, kept in the source's file (input-keep) and played again; what plays then is the
-- measured motion as a clip with only that (no horizon to lock), and the warp's request and the settings an export
-- takes say it (motion "picture"). A clip with one has nothing to choose.
-- From the repository's folder: luajit tests/gyroflow_motion_choice_test.lua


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
local clip = dir .. "/GX010001.MP4"
write(clip, "")
write(dir .. "/gyroflow-gpu-table", "")
write(dir .. "/gyroflow-probe", "")
-- What gyroflow-probe says of the clip (each case sets it)
local probe = {}

-- The fake mpv: properties, observers, events, hooks, script messages; anything else does nothing
local props = { platform = "darwin", path = clip, filename = "GX010001.MP4", vo = "gpu-next", ["mpv-version"] = "mpv 0.42.0",
                -- The app's own mpv (patch 0015: it lets go of shaders itself)
                ["option-info/video-join/name"] = "video-join",
                ["osd-dimensions"] = { w = 1920, h = 1080 }, ["display-width"] = 1920, ["display-height"] = 1080, pause = true }
local observers, events, hooks, messages, requests = {}, {}, {}, {}, {}
-- What gyroflow-gpu-table says it can't do (nil: it can), and the cards shown
local unsupported, cards = nil, {}
local function changed(name)
    for _, o in ipairs(observers) do
        if o.name == name or name:sub(1, #o.name + 1) == o.name .. "/" then o.fn(o.name, props[o.name]) end
    end
end
local mp = {
    msg = setmetatable({}, { __index = function() return function() end end }),
    get_script_directory = function() return dir end,
    get_script_name = function() return "gyroflow" end,
    get_property_native = function(name, def) local v = props[name]; if v == nil then return def end; return v end,
    get_property = function(name, def) local v = props[name]; if v == nil or type(v) == "table" then return def end; return tostring(v) end,
    get_property_number = function(name, def) return tonumber(props[name]) or def end,
    get_property_bool = function(name, def) local v = props[name]; if v == nil then return def end; return v == true end,
    set_property_native = function(name, v) props[name] = v; changed(name); return true end,
    observe_property = function(name, _, fn) observers[#observers + 1] = { name = name, fn = fn } end,
    register_event = function(name, fn) events[name] = events[name] or {}; table.insert(events[name], fn) end,
    add_hook = function(name, prio, fn) hooks[#hooks + 1] = { name = name, prio = prio, fn = fn } end,
    register_script_message = function(name, fn) messages[name] = fn end,
    -- As mpv's defaults.lua: a key binding's name is a script message too (one of the same name taken over)
    add_key_binding = function(_, name, fn) if name then messages[name] = function() fn({ event = "press" }) end end end,
    add_timeout = function(_, fn) local t = { kill = function() end, is_enabled = function() return false end, resume = function() end }; fn(); return t end,
    add_periodic_timer = function() return { kill = function() end, resume = function() end, is_enabled = function() return false end, stop = function() end } end,
    get_time = function() return 0 end,
    command_native = function() return nil end,
    -- gyroflow-gpu-table --player: the request kept, a shader answered at once
    command_native_async = function(c, fn)
        local args = c.args or {}
        if args[1] == dir .. "/gyroflow-probe" then
            fn(true, { status = 0, stdout = serialize(probe) })
        elseif args[2] == "--player" then
            requests[#requests + 1] = args[3]
            if unsupported then
                fn(true, { status = 0, stdout = "{[\"unsupported\"]=" .. string.format("%q", unsupported) .. "}" })
            else
                fn(true, { status = 0, stdout = "{[\"shader\"]=" .. string.format("%q", args[4]) .. ",[\"mode\"]=\"grid\",[\"output\"]={3840,2160}}" })
            end
        end
        return {}
    end,
    create_osd_overlay = function() return { update = function() end, remove = function() end } end,
}
mp.set_property = function(name, v) props[name] = v; changed(name); return true end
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

-- What the workspace plugin was told (script-message-to workspace …)
local told = {}
mp.commandv = function(...)
    local a = { ... }
    if a[1] == "script-message-to" and a[2] == "workspace" then told[#told + 1] = table.concat(a, " ", 3) end
end

-- The clip loaded (the on_load hook) with what the probe says and the source's input
local function load(p, input)
    probe = p
    props["user-data/workspace"] = { path = clip, clip = clip, input = input or { underwater = "no" }, folder = {} }
    requests = {}
    for _, h in ipairs(hooks) do
        if h.name == "on_load" then h.fn({ defer = function() end, cont = function() end }) end
    end
end
local function again()
    requests = {}
    for _, h in ipairs(hooks) do
        if h.name == "on_load" then h.fn({ defer = function() end, cont = function() end }) end
    end
end
local function request() return parse(requests[#requests]) or {} end
local MEASURED = { how = "optical", at = 1765700000, lens = "GoPro HERO12 Black Wide", in_water = false, readout_ms = 8.2, frames = 900, measured_frames = 300 }
local BOTH = { mode = "default", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = false,
               measured_aside = true, measured = MEASURED }
local GYRO = { mode = "default", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = false }
local PICTURE = { mode = "default", motion = "optical", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = false, measured = MEASURED }

-- Both, nothing chosen: the camera's gyro, the choice offered
load(BOTH)
expect("both: offered", props["user-data/gyroflow/motion_both"], true)
expect("…the camera's plays", props["user-data/gyroflow/motion_from"], "camera")
expect("…not measured motion", props["user-data/gyroflow/optical"], false)
expect("…the request asks for nothing else", request().motion, nil)
expect("…stabilized (the camera's own lens, the default)", request().lens, "recorded_air")
messages["horizon-lock"]("yes")
expect("…its horizon can be locked", request().horizon_lock, 100)

-- The picture chosen: kept in the source's file, played again with the measured motion
told = {}
messages["motion-source"]("picture")
expect("picture: kept in the source's file", told[#told], "input-keep motion picture")
again()
expect("…the measured motion plays", props["user-data/gyroflow/motion_from"], "picture")
expect("…as measured motion", type(props["user-data/gyroflow/optical"]), "table")
expect("…the request says so", request().motion, "picture")
expect("…no horizon to lock", request().horizon_lock, 0)
expect("…the settings an export takes too", props["user-data/gyroflow/settings"].motion, "picture")
expect("…still offered", props["user-data/gyroflow/motion_both"], true)
-- the same picked again: nothing played again
told = {}
messages["motion-source"]("picture")
expect("…picked again: kept again", told[#told], "input-keep motion picture")
-- back to the camera
messages["motion-source"]("camera")
again()
expect("camera again: the gyro plays", props["user-data/gyroflow/motion_from"], "camera")
expect("…the request asks for nothing else", request().motion, nil)

-- Saved for the clip: the picture as it opens (the source's input)
load(BOTH, { underwater = "no", motion = "picture" })
expect("saved picture: as it opens", request().motion, "picture")
expect("…measured motion", type(props["user-data/gyroflow/optical"]), "table")
load(BOTH, { underwater = "no", motion = "camera" })
expect("saved camera: the gyro", request().motion, nil)

-- One kind only: nothing to choose, a pick does nothing
load(GYRO)
expect("gyro alone: not offered", props["user-data/gyroflow/motion_both"], false)
told = {}
messages["motion-source"]("picture")
expect("…a pick isn't kept", #told, 0)
load(PICTURE)
expect("measured alone: not offered", props["user-data/gyroflow/motion_both"], false)
expect("…the measured motion plays", type(props["user-data/gyroflow/optical"]), "table")
expect("…the request asks for nothing else (the warp's own choice)", request().motion, nil)

-- Played again by the plugin (a lens applied, the motion measured, the motion's source switched): only that changes.
-- What the hand changed since it opened stays, over a bundle saved for the clip too; the side panel is told it's the
-- same clip (user-data/gyroflow/again), so it doesn't put the session back to the defaults as for the next clip.
-- Anton 2026-12-15: a new lens put Wide back to Crop
load(BOTH)
props["user-data/workspace"].view = { view = "normal", level = "medium", horizon_lock = "no", chromatic = false, aspect = "original",
                                      orientation = "as-is", projection = "linear", lens = "corrected", denoise = false, denoise_strong = false }
again()
expect("saved Crop: plays so", request().wide, nil)
messages["view"]("wide")
messages["level"]("strong")
expect("…Wide and Strong by hand", request().wide == true and request().level == "strong", true)
messages["motion-source"]("picture")
expect("…played again: the side panel told it's the same clip", props["user-data/gyroflow/again"], true)
again()
expect("…the told cleared as it loads", props["user-data/gyroflow/again"], false)
expect("…still Wide", request().wide, true)
expect("…still Strong", request().level, "strong")
expect("…what it was played again for changed", request().motion, "picture")
-- Opened another way (the next clip, or this one again from the playlist): as saved
load(BOTH, { underwater = "no", motion = "picture" })
props["user-data/workspace"].view = { view = "normal", level = "medium" }
again()
expect("opened again: as saved, Crop", request().wide, nil)
expect("…medium", request().level, "medium")

os.execute("rm -rf '" .. dir .. "'")
print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
