-- The output's lens over a clip's own Gyroflow project (#196), in the gyroflow plugin (mpv/scripts/gyroflow/main.lua)
-- over a fake mpv: the bundle saved for the clip (its .afp.json's view, as the workspace plugin publishes it) or the
-- Lens drop-down's pick reaches the warp's arguments (gyroflow-gpu-table --player's request): a projection in place of
-- the project's (linear too), the project's own (none given), the lens as recorded. From the repository's folder: luajit tests/gyroflow_lens_test.lua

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
write(dir .. "/GX010001.gyroflow", serialize({ video_info = { width = 3840, height = 2160, fps = 50 },
                                                 stabilization = { output_projection = "Equidistant", horizon_lock_amount = 0 },
                                                 output = { output_width = 3840, output_height = 2160 } }))
write(dir .. "/gyroflow-gpu-table", "")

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
        if args[2] == "--player" then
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

-- The clip loaded (the on_load hook), with what the workspace plugin publishes for it: view, the bundle saved, or none
local function load(view)
    props["user-data/workspace"] = { path = clip, clip = clip, view = view }
    requests = {}
    for _, h in ipairs(hooks) do
        if h.name == "on_load" then h.fn({ defer = function() end, cont = function() end }) end
    end
end
-- The warp's arguments as last asked for
local function filter()
    return parse(requests[#requests])
end

-- No bundle saved: the project's own lens, corrected; no projection given
load(nil)
local ud = filter()
expect("a project clip: stabilized with it", ud and ud.project, dir .. "/GX010001.gyroflow")
expect("none saved: the project's own projection", ud and ud.projection, nil)
expect("…the lens corrected", ud and ud.lens, "stabilized")
expect("published: the project's own", props["user-data/gyroflow/projection"], "project")
expect("published: corrected", props["user-data/gyroflow/lens_mode"], "corrected")

-- A bundle saved with a fisheye: over the project, as for any clip
load({ view = "normal", level = "medium", projection = "stereographic", lens = "corrected" })
ud = filter()
expect("saved stereographic: given (1)", ud and ud.projection, 1)
expect("…stabilized", ud and ud.lens, "stabilized")
-- Linear in place of the project's equidistant: given too (0), not left to the project
load({ view = "normal", projection = "linear", lens = "corrected" })
ud = filter()
expect("saved linear over a project: given (0)", ud and ud.projection, 0)
-- The project's own, saved
load({ view = "normal", projection = "project", lens = "corrected" })
ud = filter()
expect("saved project's own: none given", ud and ud.projection, nil)
-- As recorded, saved
load({ view = "normal", projection = "project", lens = "as-recorded" })
ud = filter()
expect("saved as recorded: the lens left as recorded", ud and ud.lens, "recorded")
expect("published: as recorded", props["user-data/gyroflow/lens_mode"], "as-recorded")
-- The stabilization off over the project, the lens corrected: the lens alone, in its projection
load({ view = "off", projection = "equisolid", lens = "corrected" })
ud = filter()
expect("off: the lens alone", ud and ud.lens, "only")
expect("…in the projection picked (3)", ud and ud.projection, 3)

-- The Lens drop-down's picks while it plays (none saved): the warp written again with them
load(nil)
messages.lens("orthographic")
ud = filter()
expect("picked orthographic: given (4)", ud and ud.projection, 4)
expect("published", props["user-data/gyroflow/projection"], "orthographic")
messages.lens("as-recorded")
ud = filter()
expect("picked as recorded", ud and ud.lens, "recorded")
messages.lens("stereographic")
ud = filter()
expect("from as recorded to a projection: corrected", ud and ud.lens, "stabilized")
expect("…in it (1)", ud and ud.projection, 1)
messages.lens("project")
ud = filter()
expect("picked the project's own: none given", ud and ud.projection, nil)
-- Not the session's: a project clip's pick doesn't carry over to clips without one
expect("the session's projection untouched (the default: the camera's own lens)", (props["user-data/gyroflow/session"] or {}).projection, "recorded")
expect("the session's lens untouched", (props["user-data/gyroflow/session"] or {}).lens, "corrected")

-- As recorded over the project (the Lens list's first row): the camera's own lens in air, no projection given
messages.lens("recorded")
ud = filter()
expect("picked As recorded: the lens in air", ud and ud.lens, "recorded_air")
expect("…no projection given", ud and ud.projection, nil)
expect("…published", props["user-data/gyroflow/projection"], "recorded")
messages.lens("as-recorded")
ud = filter()
expect("as recorded (with the water, under water): Gyroflow's 0 %", ud and ud.lens, "recorded")
messages.lens("linear")
ud = filter()
expect("from as recorded to Linear: corrected", ud and ud.lens, "stabilized")

-- The Lens & frame switch off (Anton, 2026-12-15): the block's defaults, As recorded with the colour fringes left in,
-- whatever the list has chosen; on again: the choice back
messages["lens-mode"]("off")
ud = filter()
expect("switch off: the lens in air", ud and ud.lens, "recorded_air")
expect("…no projection given", ud and ud.projection, nil)
expect("…the fringes left in", ud and ud.gpu_chromatic, false)
expect("…published off", props["user-data/gyroflow/lens_mode"], "off")
expect("…the choice kept, published", props["user-data/gyroflow/projection"], "linear")
expect("…and its lens", props["user-data/gyroflow/lens_back"], "corrected")
messages["lens-mode"]("on")
ud = filter()
expect("switch on: Linear again", ud and ud.lens, "stabilized")
expect("…given (0)", ud and ud.projection, 0)
expect("…published corrected", props["user-data/gyroflow/lens_mode"], "corrected")
-- The water's row kept through the switch
messages.lens("as-recorded")
messages["lens-mode"]("toggle")
expect("toggled off from the water's row", props["user-data/gyroflow/lens_mode"], "off")
messages["lens-mode"]("toggle")
expect("…on again: the water's row", props["user-data/gyroflow/lens_mode"], "as-recorded")
-- A lens picked from the list while off: the switch on, with it
messages["lens-mode"]("off")
messages.lens("equisolid")
ud = filter()
expect("picked while off: on, in it", props["user-data/gyroflow/lens_mode"], "corrected")
expect("…(3)", ud and ud.projection, 3)

-- Without a project: the default is the camera's own lens, "project" isn't a choice
os.remove(dir .. "/GX010001.gyroflow")
load(nil)
messages.lens("project")
ud = filter()
expect("no project: no project's own", props["user-data/gyroflow/projection"], "recorded")
messages.lens("stereographic")
ud = filter()
-- (no motion data without the probe: nothing to stabilize with here; the projection is what's published)
expect("no project: a projection sticks to the session", (props["user-data/gyroflow/session"] or {}).projection, "stereographic")

-- What the warp can't do (a Sony lens profile): as recorded, nothing of the warp's in the list, a card saying why, and
-- the panel told (user-data/gyroflow/unstabilized)
write(dir .. "/GX010001.gyroflow", serialize({ video_info = { width = 3840, height = 2160, fps = 50 }, output = { output_width = 3840, output_height = 2160 } }))
-- The last card of the stabilization's own (not the loading card)
local function unstab_card()
    for i = #cards, 1, -1 do if cards[i].id == "gyroflow:unstabilized" then return cards[i] end end
    return {}
end
local function warps()
    local n = 0
    for _, sh in ipairs(props["file-local-options/glsl-shaders"] or {}) do if sh:find("mpv%-gyroflow%-") or sh:find("gpu_hold") then n = n + 1 end end
    return n
end
unsupported, cards = "lens model sony", {}
props.path = clip
load(nil)
local card = unstab_card()
expect("unsupported: a card", card.id, "gyroflow:unstabilized")
expect("…naming Sony's lens profiles", tostring(card.detail):find("Sony lens profiles", 1, true) ~= nil, true)
expect("…published for the panel", tostring(props["user-data/gyroflow/unstabilized"]):find("Sony", 1, true) ~= nil, true)
expect("…not stabilizing", props["user-data/gyroflow/available"], false)
expect("…no warp in the list", warps(), 0)
-- Loaded again: not asked again, the same card
requests = {}
load(nil)
expect("loaded again: gyroflow-gpu-table not asked", #requests, 0)
expect("…the card again", tostring(unstab_card().detail):find("Sony", 1, true) ~= nil, true)
unsupported = nil

-- An mpv without the frame's PTS (a distribution's 0.41): as recorded, the card says which mpv it needs
props["mpv-version"], props.path, cards, requests = "mpv 0.41.0", clip .. "x", {}, {}
load(nil)
expect("mpv 0.41: a card", unstab_card().id, "gyroflow:unstabilized")
expect("…naming 0.42", tostring(unstab_card().detail):find("0.42", 1, true) ~= nil, true)
expect("…gyroflow-gpu-table not asked", #requests, 0)
props["mpv-version"] = "mpv 0.42.0"

os.execute("rm -rf '" .. dir .. "'")
print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
