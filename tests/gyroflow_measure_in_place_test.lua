-- The motion measured from the picture (Ctrl+m) applied while the clip plays, in the gyroflow plugin over a fake mpv
-- (Anton 2026-12-16: "the screen goes black" as it was played again): the clip isn't loaded again (no
-- playlist-play-index), its source is looked at again, and the new warp takes the old one's place in mpv's list. That
-- holds for a clip measured again (the shader written before isn't reused: the motion file is part of its key) and
-- for one that wasn't on the GPU path as it opened (no motion data: played as recorded).
-- From the repository's folder: luajit tests/gyroflow_measure_in_place_test.lua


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
-- The plugin's temporary folder is this one: the fake below writes the warp's shaders (mpv-gyroflow-1-<n>.glsl), and
-- one left in the real TMPDIR would be reused by the other tests' fakes, which never write theirs (#436)
local real_getenv = os.getenv
os.getenv = function(name)
    if name == "TMPDIR" or name == "TEMP" or name == "TMP" then return dir end
    return real_getenv(name)
end
local clip = dir .. "/GX010001.MP4"
write(clip, "")
write(dir .. "/gyroflow-gpu-table", "")
write(dir .. "/gyroflow-probe", "")
write(dir .. "/gyroflow-optical", "")
-- What gyroflow-probe says of the clip (each case sets it)
local probe = {}
-- What it says once the motion is measured, and how many times it was
local after_measuring, measured_n, measuring_done = nil, 0, nil

-- The fake mpv: properties, observers, events, hooks, script messages; anything else does nothing
local props = { platform = "darwin", path = clip, filename = "GX010001.MP4", vo = "gpu-next", ["mpv-version"] = "mpv 0.42.0",
                -- The app's own mpv (patch 0015: it lets go of shaders itself)
                ["option-info/video-join/name"] = "video-join",
                ["osd-dimensions"] = { w = 1920, h = 1080 }, ["display-width"] = 1920, ["display-height"] = 1080, pause = false }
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
    -- (a file-local option is the option while the clip plays)
    set_property_native = function(name, v)
        props[name] = v
        local opt = name:match("^file%-local%-options/(.+)$")
        if opt then props[opt] = v end
        changed(name)
        return true
    end,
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
        elseif args[1] == dir .. "/gyroflow-optical" and args[2] == "--batch" then
            -- gyroflow-optical --batch: the motion written beside the clip, the status says it's made
            local f = io.open(args[3], "r")
            local req = parse(f:read("*a"))
            f:close()
            measured_n = measured_n + 1
            write(dir .. "/GX010001.afp-motion", string.rep("m", measured_n))
            write(req.status, serialize({ made = 1, fraction = 1 }))
            probe = after_measuring
            -- (answered after mpv returned the job, as mpv does)
            measuring_done = function() fn(true, { status = 0, stdout = "" }) end
        elseif args[2] == "--player" then
            requests[#requests + 1] = args[3]
            if unsupported then
                fn(true, { status = 0, stdout = "{[\"unsupported\"]=" .. string.format("%q", unsupported) .. "}" })
            else
                -- (the shader written: a file the plugin may use again)
                write(args[4], "//")
                fn(true, { status = 0, stdout = "{[\"shader\"]=" .. string.format("%q", args[4]) .. ",[\"mode\"]=\"grid\",[\"output\"]={3840,2160}}" })
            end
        end
        return {}
    end,
    create_osd_overlay = function() return { update = function() end, remove = function() end } end,
}
mp.set_property = function(name, v) return mp.set_property_native(name, v) end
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
            local size = f:seek("end")
            f:close()
            return { is_file = true, is_dir = false, size = size, mtime = 0 }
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

-- Every command (playlist-play-index: loaded again)
local commands = {}
mp.commandv = function(...) commands[#commands + 1] = table.concat({ ... }, " ") end
local function reloaded()
    for _, c in ipairs(commands) do if c:find("^playlist%-play%-index") then return true end end
    return false
end
local function load(p, view)
    probe = p
    props["user-data/workspace"] = { path = clip, clip = clip, input = { underwater = "no" }, folder = {}, view = view }
    props["glsl-shaders"] = {}
    requests = {}
    -- (opening: no position yet; then it plays)
    props["time-pos"] = nil
    for _, h in ipairs(hooks) do
        if h.name == "on_load" then h.fn({ defer = function() end, cont = function() end }) end
    end
    props["time-pos"], props.pause = 12.5, false
end
local function in_list(sh)
    for _, x in ipairs(props["glsl-shaders"] or {}) do if x == sh then return true end end
    return false
end
local function warps()
    local n = 0
    for _, x in ipairs(props["glsl-shaders"] or {}) do if x:find("mpv%-gyroflow%-") then n = n + 1 end end
    return n
end
local function measure(then_probe, meanwhile)
    after_measuring = then_probe
    commands, requests = {}, {}
    messages["measure-motion"]()
    if meanwhile then meanwhile() end
    local d = measuring_done
    measuring_done = nil
    if d then d() end
end

local MEASURED = { how = "optical", at = 1765700000, lens = "GoPro HERO12 Black Wide", in_water = false, readout_ms = 8.2, frames = 900, measured_frames = 900 }
local LENS = { lens = "GoPro HERO12 Black Wide", width = 3840, height = 2160, fps = 50, water = false, reason = "no motion data" }
local PICTURE = { mode = "default", motion = "optical", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = false, measured = MEASURED }
local NOTHING = { reason = "no motion data" }

-- A clip with no motion data, its lens known: plays through the warp (or as recorded), then measured
load(LENS)
expect("lens alone: its source", props["user-data/gyroflow/optical"], false)
local before = props["glsl-shaders"][1]
measure(PICTURE)
expect("measured: not loaded again", reloaded(), false)
expect("…its source looked at again: measured motion", type(props["user-data/gyroflow/optical"]), "table")
expect("…a table asked for", #requests, 1)
local now = props["glsl-shaders"] and props["glsl-shaders"][#props["glsl-shaders"]]
expect("…its warp in the list", now ~= nil and now:find("mpv%-gyroflow%-") ~= nil, true)
expect("…the one before out of it", before == nil or before == now or not in_list(before), true)
expect("…one warp", warps(), 1)
expect("…the card says so", cards[#cards].title, "Motion measured")
expect("…the table asked with the measured motion's water", parse(requests[1]).underwater, "project")

-- Measured again with the same settings: a new table (the motion file is in the reuse key), in place again
local first = now
measure(PICTURE)
expect("measured again: not loaded again", reloaded(), false)
expect("…a new table, not the one written before", #requests, 1)
now = props["glsl-shaders"][#props["glsl-shaders"]]
expect("…the new warp in the list", now ~= first and in_list(now), true)
expect("…the old one out", in_list(first), false)
expect("…one warp", warps(), 1)

-- What the hand changed since it opened stays, over a bundle saved for the clip (as when it was played again); it
-- plays on, not paused
load(LENS, { view = "normal", level = "medium", horizon_lock = "no", chromatic = false, aspect = "original", orientation = "as-is",
            projection = "linear", lens = "corrected", denoise = false, denoise_strong = false })
expect("saved: Medium as it opens", parse(requests[#requests]).level, "medium")
messages["level"]("strong")
measure(PICTURE)
expect("by hand: still Strong", parse(requests[#requests]).level, "strong")
expect("…not paused", props.pause, false)
expect("…no seek (it goes on from where it is)", (function() for _, c in ipairs(commands) do if c:find("^seek") then return true end end return false end)(), false)

-- Not on the GPU path as it opened (nothing to stabilize with: as recorded), then measured: on it now, in place
os.remove(dir .. "/GX010001.afp-motion")
load(NOTHING)
expect("nothing: not stabilized", #requests, 0)
expect("…no warp", warps(), 0)
measure(PICTURE)
expect("…measured: not loaded again", reloaded(), false)
expect("…a table asked for", #requests, 1)
expect("…its warp in the list", warps(), 1)
expect("…measured motion", type(props["user-data/gyroflow/optical"]), "table")

-- The clip left while it was measured: nothing done to the next one
load(LENS)
measure(PICTURE, function() props.path = dir .. "/other.MP4" end)
expect("another clip now: not touched", #requests, 0)
expect("…not loaded again", reloaded(), false)
props.path = clip

os.execute("rm -rf '" .. dir .. "'")
print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
