-- A clip the camera steadied itself (gyroflow/steadied.lua, docs/design/simple-panel.md), in the gyroflow plugin over a
-- fake mpv: above water the camera's own picture (not steadied again, the lens as recorded; through the warp still,
-- "plain", while the temporal denoise is on), under water steadied again where it has motion data, else its lens
-- corrected alone; decided again as the water becomes known, not over a choice saved or made by hand.
-- From the repository's folder: luajit tests/gyroflow_steadied_test.lua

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

-- The clip loaded (the on_load hook) with what the probe says, what's saved for it, and the water answered
local function load(p, saved, answer)
    probe = p
    props["user-data/workspace"] = { path = clip, clip = clip, view = saved, input = { underwater = answer }, folder = {} }
    props["user-data/dji_telemetry"] = nil
    requests = {}
    for _, h in ipairs(hooks) do
        if h.name == "on_load" then h.fn({ defer = function() end, cont = function() end }) end
    end
end
local function lens() local r = parse(requests[#requests]); return r and r.lens or "none" end
local HERO12 = { mode = "default", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = "HyperSmooth" }
local ROCKSTEADY = { width = 3840, height = 2160, fps = 60, water = true, lens = "DJI Osmo Action 6 4K", stabilized_in_camera = "EIS: RockSteady" }
local PLAIN = { mode = "default", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = false }

-- HERO12 with HyperSmooth, above water (answered no): the camera's own picture, the denoise through the plain warp
load(HERO12, nil, "no")
expect("HERO12 in air: not steadied again", props["user-data/gyroflow/view"], "off")
expect("…the lens as recorded (the Lens & frame switch off)", props["user-data/gyroflow/lens_mode"], "off")
expect("…through the warp for the denoise", lens(), "plain")
-- The denoise off (Ctrl+p): no warp at all
messages.still()
expect("…denoise off: no warp", props["user-data/gyroflow/filter"], "")
messages.still()
expect("…on again: plain", lens(), "plain")
-- Under water (unanswered, step 3's default): steadied again on top of HyperSmooth
load(HERO12, nil, nil)
-- (the default lens, As recorded, is the lens in air: under water the warp takes the water's distortion out)
expect("HERO12 unanswered (under water): steadied", lens(), "recorded_air")
-- Answered no while it plays: its own picture then
messages.underwater("no")
expect("…answered no: off", props["user-data/gyroflow/view"], "off")
expect("…plain", lens(), "plain")
-- Back under water
messages.underwater("yes")
expect("…answered yes: steadied again", lens(), "recorded_air")
-- Turned on by hand above water: stays on as the water changes
load(HERO12, nil, "no")
messages.lens("linear")
expect("by hand: the lens corrected", lens(), "only")
messages.underwater("yes")
messages.underwater("no")
expect("…kept through the answers", props["user-data/gyroflow/lens_mode"], "corrected")
-- (back to the default lens for the session's next clips)
messages.lens("recorded")
-- Saved for the clip: the saved view wins
load(HERO12, { view = "normal", lens = "corrected" }, "no")
expect("saved on: steadied above water too", lens(), "stabilized")

-- An Action 6 clip with RockSteady and no motion data: as recorded until its telemetry says it's under water
load(ROCKSTEADY, nil, nil)
expect("RockSteady, telemetry not read: as recorded (plain for the denoise)", lens(), "plain")
mp.set_property_native("user-data/dji_telemetry", { available = true, water = "in" })
expect("…in the water: its lens alone, in air (the water's distortion taken out)", lens(), "only_air")
mp.set_property_native("user-data/dji_telemetry", { available = true, water = "out" })
expect("…out again: as recorded", lens(), "plain")

-- A clip the camera didn't steady: as before
load(PLAIN, nil, "no")
expect("not steadied in the camera, in air: stabilized, the camera's own lens", lens(), "recorded_air")

os.execute("rm -rf '" .. dir .. "'")
print(("%d checks, %d failed"):format(checks, failures))
if failures > 0 then os.exit(1) end
