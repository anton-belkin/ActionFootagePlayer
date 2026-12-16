-- The Lens profile picker's preview in the gyroflow plugin (measure.lua) over a fake mpv (Anton 2026-12-15: "clicking a
-- lens only selects it; Preview the next 10 s or the whole clip; Apply, Save for this mode, Cancel back to what was
-- applied"): what it runs, in what order, and when the clip plays again. And Anton's IMG_3606: the clip's own lens
-- forgotten where its mode has none isn't measured again ("The motion couldn't be measured" while it played steady).
-- From the repository's folder: luajit tests/lens_preview_flow_test.lua

package.path = "mpv/scripts/gyroflow/?.lua;" .. package.path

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

local tmp = os.tmpname()
os.remove(tmp)
os.execute("mkdir -p '" .. tmp .. "'")
local clip = "/footage/IMG_3606.MOV"

-- The fake mpv: script messages, subprocesses (answered by the test), properties, timers run at once when asked
local props = { path = clip, ["time-pos"] = 8, duration = 42.5 }
local handlers, events, runs, sets, cards = {}, {}, {}, {}, {}
local timeouts = {}
package.loaded['mp'] = {
    get_script_directory = function() return tmp end,
    register_script_message = function(name, fn) handlers[name] = fn end,
    register_event = function(name, fn) events[name] = events[name] or {}; table.insert(events[name], fn) end,
    add_key_binding = function() end,
    add_periodic_timer = function() return { kill = function() end } end,
    add_timeout = function(_, fn) timeouts[#timeouts + 1] = fn end,
    set_property_native = function(k, v) sets[k] = v end,
    get_property = function(k) return props[k] end,
    get_property_number = function(k, d) return props[k] or d end,
    get_property_native = function(k) return props[k] end,
    get_time = function() return 1 end,
    commandv = function(...) end,
    command_native = function(t) runs[#runs + 1] = { args = t.args, sync = true } end,
    command_native_async = function(t, cb) runs[#runs + 1] = { args = t.args, cb = cb }; return { id = #runs } end,
    msg = { warn = function() end, info = function() end, verbose = function() end },
}
package.loaded['mp.utils'] = {
    join_path = function(a, b) return a .. "/" .. b end,
    getpid = function() return 1 end,
    parse_json = parse,
    format_json = serialize,
}
package.loaded['platform'] = { exe = function(n) return n end, photo_shown = function() return false end,
                               temp_dir = function() return tmp end, save_options = function() end }

-- What plays: a clip whose motion is measured from the picture (else its gyro), and how often it played again (from where)
local source = { kind = "default", optical = {} }
-- (how: "loaded" again, or "in place" once measured: not loaded again, Anton 2026-12-16)
local again, how = {}, {}
require('measure').setup({ source = function() return source end, path = function() return props.path end,
                           again = function(pos) again[#again + 1] = pos or "here"; how[#how + 1] = "loaded" end,
                           in_place = function(pos, done) again[#again + 1] = pos or "here"; how[#how + 1] = "in place"; if done then done() end end,
                           notify = function(c) cards[#cards + 1] = c end, options = {} })

local function tool(r) return r.args[1]:match("([^/]+)$") end
local function last() return runs[#runs] end
-- The last subprocess answered: its stdout a table; a measuring's status file written (made or not) first
local function answer(out, status)
    local r = last()
    if status then
        local req = parse(io.open(r.args[3]):read("*a"))
        local f = io.open(req.status, "w"); f:write(serialize(status)); f:close()
    end
    local cb = r.cb
    r.cb = nil
    cb(true, { status = 0, stdout = serialize(out or {}) })
end
local function flush() local t = timeouts; timeouts = {}; for _, f in ipairs(t) do f() end end
local function request() return parse(io.open(last().args[3]):read("*a")) end

-- 1. Anton's IMG_3606: the clip's own lens forgotten, its mode has none: not measured again, played again as it is
handlers["lens-forget"]("clip")
expect("forget: --try-lens forget", table.concat(last().args, " ", 2, 4), "--try-lens " .. clip .. " forget")
answer({ file = "/footage/IMG_3606.afp.json", forgotten = true })
expect("forget, the mode has no lens: nothing measured", tool(last()), "gyroflow-optical")
expect("…the clip played again", again[#again], "here")
expect("…loaded again (a lens changed, nothing measured)", how[#how], "loaded")
expect("…said plainly", cards[#cards].title, "The clip's own lens forgotten")
-- Its mode has a lens: measured again with it
handlers["lens-forget"]("clip")
answer({ file = "/footage/IMG_3606.afp.json", forgotten = true, mode_lens = "iPhone 7 wide" })
expect("forget, the mode has a lens: measured again", last().args[2], "--batch")
answer(nil, { made = 1 })
flush()

-- 2. Preview the next 10 s: what it had kept aside (--preview-lens), then only those seconds measured, from where it is
local n_again = #again
handlers["lens-preview"]("assign", "tried:x.json", "10")
expect("preview: --preview-lens first", table.concat(last().args, " ", 2), "--preview-lens " .. clip .. " assign tried:x.json")
answer({ file = "/footage/IMG_3606.afp.json", lens = "Estimated as linear · iPhone 7 · 32.4 mm" })
expect("preview: then measured", last().args[2], "--batch")
local req = request()
expect("…the next 10 s from the playhead", req.range and (req.range[1] .. "+" .. req.range[2]), "8+10")
expect("…stoppable", type(req.stop), "string")
expect("…said as measuring", sets["user-data/gyroflow/lens_preview"].state, "measuring")
answer(nil, { made = 1 })
expect("…played again from the stretch's start", again[#again], 8)
expect("…in place, not loaded again", how[#how], "in place")
expect("…ready", sets["user-data/gyroflow/lens_preview"].state, "ready")
expect("…the measured isn't made the clip's choice (a preview)", #again, n_again + 1)

-- 3. Cancel: what it had put back, played again
handlers["lens-cancel"]()
expect("cancel: --preview-end cancel", table.concat(last().args, " ", 2), "--preview-end " .. clip .. " cancel")
expect("…nothing pending at once", sets["user-data/gyroflow/lens_preview"], false)
answer({ file = "/footage/IMG_3606.afp.json", ended = true })
expect("…played again", again[#again], "here")

-- 4. Previewed on 10 s, applied to this clip: kept, then the whole clip measured with it
handlers["lens-preview"]("assign", "tried:x.json", "10")
answer({ lens = "L" })
answer(nil, { made = 1 })
handlers["lens-apply"]("clip", "assign", "tried:x.json")
expect("apply: --preview-end apply", table.concat(last().args, " ", 2), "--preview-end " .. clip .. " apply")
answer({ ended = true })
expect("…the whole clip measured", last().args[2], "--batch")
expect("…all of it", request().range, nil)
answer(nil, { made = 1 })

-- 5. Previewed on the whole clip, saved for the mode: kept, made the mode's, the clip's own let go; not measured again
handlers["lens-preview"]("keep", "estimate", "all")
answer({ lens = "Estimated" })
expect("preview whole: all of it", request().range, nil)
answer(nil, { made = 1 })
handlers["lens-apply"]("mode", "keep", "estimate")
answer({ ended = true })
expect("save for mode: --promote-lens", last().args[2], "--promote-lens")
answer({ mode = "Apple iPhone 7 · straight" })
expect("…the clip's own let go", table.concat(last().args, " ", 2), "--try-lens " .. clip .. " forget")
local before = #runs
answer({ file = "/footage/IMG_3606.afp.json" })
expect("…not measured again (the whole was)", #runs, before)
expect("…played again", again[#again], "here")

-- 6. Cancel while it's measuring: stopped first, then put back once it ended
handlers["lens-preview"]("assign", "tried:x.json", "all")
answer({ lens = "L" })
local stop = request().stop
handlers["lens-cancel"]()
expect("cancel while measuring: asked to stop", io.open(stop) ~= nil, true)
expect("…not put back yet", last().args[2], "--batch")
answer(nil, { made = 0 })
flush()
expect("…put back once it stopped", table.concat(last().args, " ", 2), "--preview-end " .. clip .. " cancel")
answer({ ended = true })

-- 7. A clip with its own gyro: nothing to measure, it just plays with the lens
source = { kind = "default" }
local m = #runs
handlers["lens-preview"]("assign", "L", "10")
answer({ lens = "L" })
expect("gyro: no measuring", #runs, m + 1)
expect("…played again", again[#again], "here")
-- Another clip opened with it previewed: put back
props.path = "/footage/IMG_3607.MOV"
for _, f in ipairs(events["file-loaded"]) do f() end
expect("left with a preview: put back", table.concat(last().args, " ", 2), "--preview-end " .. clip .. " cancel")
answer({ ended = true })
-- Quitting with one previewed: put back before the player goes
props.path = clip
handlers["lens-preview"]("assign", "L", "10")
answer({ lens = "L" })
for _, f in ipairs(events["shutdown"]) do f() end
expect("quit with a preview: put back at once", last().sync and table.concat(last().args, " ", 2), "--preview-end " .. clip .. " cancel")

-- 8. Measure readout (Anton 2026-12-16): the lens without a readout has it measured and saved for the mode; the clip
-- plays again with it; its motion measured from the picture is measured again only when the card is answered so
source = { kind = "default", optical = {} }
local n_again, n_cards = #again, #cards
handlers["lens-readout"]()
expect("readout: a batch", last().args[2], "--batch")
expect("…measure-readout", request().action, "measure-readout")
expect("…said as running", sets["user-data/gyroflow/lens_job"].kind, "readout")
local runs_before = #runs
answer(nil, { state = "done", results = { { path = clip, readout_ms = -31.34, mode = "DJI Mavic Pro · main · 3840x2160 · 29.97 fps" } } })
expect("…done", sets["user-data/gyroflow/lens_job"].state, "done")
expect("…played again with the lens", #again, n_again + 1)
expect("…nothing measured unasked", #runs, runs_before)
local card = cards[#cards]
expect("…a card says so", card.title, "Readout measured: 31.3 ms")
expect("…and offers to measure the motion again", card.kind == "hint" and card.buttons[1].id, "measure")
card.on_answer("later")
expect("…Later: nothing measured", #runs, runs_before)
card.on_answer("measure")
expect("…asked: the motion measured again", last().args[2], "--batch")
expect("…all of it", request().action == nil and request().range == nil, true)
answer(nil, { made = 1 })
-- It failed: said, nothing played again
local a2 = #again
handlers["lens-readout"]()
answer(nil, { state = "done", results = { { path = clip, error = "no readout could be measured" } } })
expect("readout failed: said", cards[#cards].kind, "error")
expect("…not played again", #again, a2)
-- A clip with its own gyro: the lens with its readout plays at once, nothing to measure again
source = { kind = "default" }
handlers["lens-readout"]()
answer(nil, { state = "done", results = { { path = clip, readout_ms = 28.0, mode = "M" } } })
expect("gyro: a plain card", cards[#cards].kind, "done")
expect("…played again", #again, a2 + 1)
expect("cards came", #cards > n_cards, true)

os.execute("rm -rf '" .. tmp .. "'")
print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
