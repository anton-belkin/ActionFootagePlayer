-- Denoise without the stabilization (Anton 2026-12-14: "sometimes I want the denoise without the stabilization: the
-- camera can be mechanically still. Off by default without it, but not forbidden"), in the gyroflow plugin over a fake
-- mpv: a clip with its stabilization off, or nothing to stabilize it with (its lens profile known or not), plays as
-- recorded; its denoise is off as it opens unless saved on; switched on, the picture goes through the warp as
-- recorded with the denoise after it ("plain"). A stabilized clip as before.
-- From the repository's folder: luajit tests/gyroflow_plain_denoise_test.lua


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
local function gpu_denoise() local r = parse(requests[#requests]); return r and r.gpu_denoise end
local MOTION = { mode = "default", width = 3840, height = 2160, fps = 50, water = false, stabilized_in_camera = false }
local LENS_ONLY = { width = 2704, height = 1520, fps = 30, water = false, lens = "GoPro HERO4 Black 2.7K", stabilized_in_camera = false }
local NO_LENS = { width = 1920, height = 1080, fps = 30, water = false, lens = "", reason = "Unsupported file format" }

-- Steadied in the camera (RockSteady, no motion data): as before, the denoise on by default through the plain warp
load({ width = 3840, height = 2160, fps = 60, water = false, lens = "DJI Osmo Action 6 4K", stabilized_in_camera = "EIS: RockSteady" }, nil, "no")
expect("steadied in the camera: plain, denoised, as before", lens(), "plain")

-- Stabilized: as before, the denoise on by default and in the warp
load(MOTION, nil, "no")
expect("stabilized", lens(), "stabilized")
expect("…opened as the defaults: the denoise on", type(props["user-data/gyroflow/opened"]) == "table" and props["user-data/gyroflow/opened"].denoise, true)
expect("…the denoise in the warp", gpu_denoise(), true)
expect("…said as the clip's", props["user-data/gyroflow/denoise"], true)
-- Its stabilization switched off while it plays: the denoise stays as switched, through the warp as recorded
messages.view("off")
expect("stabilization off by hand: the lens alone", lens(), "only")
expect("…the denoise in it", gpu_denoise(), true)
messages["lens-mode"]("as-recorded")
expect("…the lens as recorded too: plain", lens(), "plain")
expect("…the denoise in it", gpu_denoise(), true)
expect("…said", props["user-data/gyroflow/plain"], true)
messages.still()
expect("…the denoise off: no warp", props["user-data/gyroflow/filter"], "")

-- Saved with the stabilization off: the denoise off as it opens
load(MOTION, { view = "off" }, "no")
expect("saved off: no warp", props["user-data/gyroflow/filter"], "")
expect("…the denoise off", props["user-data/gyroflow/denoise"], false)
-- switched on: as recorded, denoised
messages.still()
expect("…switched on: plain", lens(), "plain")
expect("…the denoise in it", gpu_denoise(), true)
-- Saved off with the denoise on: on at once
load(MOTION, { view = "off", denoise = true }, "no")
expect("saved off, denoise saved on: plain at once", lens(), "plain")

-- No motion data, a lens profile (a HERO4): as recorded, the denoise off as it opens
load(LENS_ONLY, nil, "no")
expect("lens alone: no warp", props["user-data/gyroflow/filter"], "")
expect("…the denoise off", props["user-data/gyroflow/denoise"], false)
messages.still()
expect("…switched on: plain", lens(), "plain")
-- its lens corrected by hand: the lens alone, denoised
messages["lens-mode"]("corrected")
expect("…the lens corrected: only", lens(), "only")
expect("…denoised", gpu_denoise(), true)

-- No motion data, no lens profile (a phone's clip): the same, and said nowhere as stabilizable
load(NO_LENS, nil, "no")
expect("no lens: no warp", props["user-data/gyroflow/filter"], "")
expect("…not a clip the plugin stabilizes", props["user-data/gyroflow/available"], false)
expect("…its lens left as set: the Lens row says it needs the lens, as before (Anton 2026-12-14)", props["user-data/gyroflow/lens_mode"], "corrected")
expect("…the denoise off", props["user-data/gyroflow/denoise"], false)
messages.still()
expect("…switched on: plain", lens(), "plain")
expect("…the denoise in it", gpu_denoise(), true)
expect("…its size", parse(requests[#requests]).input_width, 1920)
-- What it opened with, for the workspace's Save (its denoise off, not the defaults'): kept as it's switched
expect("…opened with the denoise off", type(props["user-data/gyroflow/opened"]) == "table" and props["user-data/gyroflow/opened"].denoise, false)
-- The Stabilization switch: it switches, with nothing to stabilize with (Anton 2026-12-14: "can't switch it off"), the
-- warp as it was, and no card that looks like an error
local before_cards = #cards
messages.view("off")
expect("…the stabilization switched off", props["user-data/gyroflow/view"], "off")
expect("…the warp as it was (plain, denoised)", lens(), "plain")
messages.view("on")
expect("…switched on again (the view it was in)", props["user-data/gyroflow/view"] ~= "off", true)
expect("…no card for it", #cards, before_cards)
expect("…what it opened with as it was", props["user-data/gyroflow/opened"].denoise, false)
-- its lens can't be corrected: still as recorded
messages["lens-mode"]("corrected")
expect("…the lens asked corrected: still plain", lens(), "plain")
messages.still()
expect("…the denoise off again: no warp", props["user-data/gyroflow/filter"], "")

-- A phone's clip the file says to show turned 180° (IMG_0608, an iPhone held upside down; Anton 2026-12-14: "on this clip,
-- turning denoise on gives just a black screen"): as recorded, mpv turns it as the file says; switched on, the plain
-- warp makes the file's turn itself, so mpv turns it no more (video-rotate no), as for any clip the warp makes; off
-- again, mpv's turn is back. Ctrl+p rebuilt the warp but left mpv turning it too
local TURNED = { width = 1280, height = 720, fps = 24.04, water = false, lens = "", rotation = 180, reason = "Unsupported file format" }
props["video-dec-params"] = { w = 1280, h = 720, rotate = 180 }
load(TURNED, nil, "no")
changed("video-dec-params")
expect("turned 180°, no warp: mpv turns it as the file says", props["file-local-options/video-rotate"], "0")
messages.still()
expect("…denoise on: plain", lens(), "plain")
expect("…the warp makes the turn, mpv turns it no more", props["file-local-options/video-rotate"], "no")
messages.still()
expect("…denoise off: no warp", props["user-data/gyroflow/filter"], "")
expect("…mpv turns it again", props["file-local-options/video-rotate"], "0")
-- Held upright either way (IMG_0609: the file says 90°): the same, mpv turns it no more while the warp makes the turn
for _, turn in ipairs({ 90, 270 }) do
    props["video-dec-params"] = { w = 1280, h = 720, rotate = turn }
    load({ width = 1280, height = 720, fps = 24.08, water = false, lens = "", rotation = turn, reason = "Unsupported file format" }, nil, "no")
    changed("video-dec-params")
    expect("turned " .. turn .. ", no warp: mpv turns it", props["file-local-options/video-rotate"], "0")
    messages.still()
    expect("…denoise on: the warp turns it, mpv no more", props["file-local-options/video-rotate"], "no")
    messages.still()
    expect("…denoise off: mpv turns it again", props["file-local-options/video-rotate"], "0")
end
props["video-dec-params"] = nil

os.execute("rm -rf '" .. dir .. "'")
print(("%d checks, %d failed"):format(checks, failures))
if failures > 0 then os.exit(1) end
