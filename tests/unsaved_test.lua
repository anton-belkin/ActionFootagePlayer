-- Unsaved changes asked about (mpv/scripts/side-panel/unsaved.lua): while the workspace says a clip has changes, it
-- stops at its end and the keys that leave it ask first; Save, Don't save, Cancel. Run: luajit tests/unsaved_test.lua
package.path = "mpv/scripts/side-panel/?.lua;" .. package.path

local failures = 0
local function check(name, ok) if not ok then failures = failures + 1; print("FAIL " .. name) end end

local props = { path = "/m/a.mp4", ["keep-open"] = "no", ["playlist-pos"] = 0, ["playlist-count"] = 2,
                ["input-builtin-drag-and-drop"] = "yes", ["property-list"] = { "path", "dropped-files" } }
local observers, events, bindings, ran, timers = {}, {}, {}, {}, {}
local mp = {}
function mp.get_property(k) local v = props[k]; return v ~= nil and tostring(v) or nil end
function mp.get_property_native(k) return props[k] end
function mp.get_property_number(k, d) return tonumber(props[k]) or d end
function mp.set_property(k, v) props[k] = v end
function mp.set_property_native(k, v) props[k] = v end
function mp.observe_property(k, _, fn) observers[k] = fn end
function mp.register_event(n, fn) events[n] = fn end
local messages = {}
function mp.register_script_message(n, fn) messages[n] = fn end
function mp.add_forced_key_binding(key, name, fn) bindings[key] = { name = name, fn = fn } end
function mp.remove_key_binding(name) for k, b in pairs(bindings) do if b.name == name then bindings[k] = nil end end end
function mp.command(c) ran[#ran + 1] = c end
function mp.commandv(...) ran[#ran + 1] = table.concat({ ... }, " ") end
function mp.add_periodic_timer(_, fn) local t = { fn = fn, kill = function(self) self.dead = true end }; timers[#timers + 1] = t; return t end
package.preload['mp'] = function() return mp end

local cards = {}
local unsaved = require 'unsaved'
unsaved.init({ notify = { notify = function(c) cards[#cards + 1] = c end } })
local function ws(changes) props["user-data/workspace"] = { path = "/m/a.mp4", changes = changes }; observers["user-data/workspace"]() end
local function last_card() return cards[#cards] end
local function tick() for _, t in ipairs(timers) do if not t.dead then t.fn() end end end
local function has(c) for _, r in ipairs(ran) do if r == c then return true end end return false end

-- No changes: nothing set, nothing bound
ws(false)
check("clean: keep-open as it was", props["keep-open"] == "no")
check("clean: no keys taken", bindings.q == nil)

-- Changes: stops at its end, keys ask
ws(true)
check("changes: stops at the end", props["keep-open"] == "always")
check("changes: q taken", bindings.q ~= nil and bindings.CLOSE_WIN ~= nil and bindings[">"] ~= nil)

-- The end: paused, asked; Save writes, then on to the next clip once it's written
observers["eof-reached"](nil, true)
check("end: paused", props.pause == true)
check("end: asked", last_card() and last_card().title == "Save the changes to this clip?" and #last_card().buttons == 3)
last_card().on_answer("save")
check("save: sent", has("script-message-to workspace changes-save"))
check("save: not on before it's written", not has("playlist-next force"))
ws(false)
tick()
check("save: on to the next clip", has("playlist-next force"))
check("save: keep-open back", props["keep-open"] == "no")

-- q with changes: Don't save goes back and quits; Cancel stays
ran = {}
ws(true)
bindings.q.fn()
check("q: asked", last_card().title == "Save the changes to this clip?" and not has("quit"))
last_card().on_answer("cancel")
check("cancel: stays", not has("quit") and not has("script-message-to workspace changes-undo"))
bindings.q.fn()
last_card().on_answer("discard")
check("don't save: undone and quit", has("script-message-to workspace changes-undo") and has("quit"))

-- The card up at the end, then q: one card, and q's quit wins; undone from the panel meanwhile: the card goes
ran = {}
ws(true)
local before = #cards
observers["eof-reached"](nil, true)
bindings.q.fn()
check("end then q: one card", #cards == before + 1)
last_card().on_answer("discard")
check("end then q: q wins", has("quit") and not has("playlist-next force"))
ran = {}
ws(true)
observers["eof-reached"](nil, true)
ws(false)
check("undone from the panel: card hidden", last_card().kind == "hide" and props["keep-open"] == "no")
ws(true)
bindings.q.fn()
check("then q asks again", last_card().title == "Save the changes to this clip?")
last_card().on_answer("cancel")

-- Files opened over it (Finder, the Library): mpv's own handling off while there are changes; asked, then loaded
ran = {}
ws(false)
check("drop: mpv's own while clean", props["input-builtin-drag-and-drop"] == "yes")
ws(true)
check("drop: taken over with changes", props["input-builtin-drag-and-drop"] == "no")
observers["dropped-files"](nil, { time = 7, action = "replace", files = { "/m/b.mp4", "/m/c.mp4" } })
check("drop: asked", last_card().title == "Save the changes to this clip?" and not has("osd-auto loadfile /m/b.mp4 replace"))
last_card().on_answer("discard")
check("drop: then loaded as mpv would", has("osd-auto loadfile /m/b.mp4 replace") and has("osd-auto loadfile /m/c.mp4 append-play"))
ws(false)
check("drop: mpv's own again", props["input-builtin-drag-and-drop"] == "yes")
ran = {}
ws(true)
observers["dropped-files"](nil, { time = 8, action = "append", files = { "/m/d.mp4" } })
check("drop: appended without asking", has("osd-auto loadfile /m/d.mp4 append-play"))
observers["dropped-files"](nil, { time = 9, action = "replace", files = { "/m/b.srt" } })
check("drop: subtitles added", has("osd-auto sub-add /m/b.srt"))
ws(false)

-- The last clip with keep-open=yes: stays at its end after the answer
ran = {}
ws(false)
props["keep-open"], props["playlist-pos"] = "yes", 1
ws(true)
observers["eof-reached"](nil, true)
last_card().on_answer("discard")
check("last clip, keep-open yes: stays", not has("playlist-next force") and props["keep-open"] == "yes")

-- A clip ends: the session goes back to the defaults (always: the expert settings, which kept it, went on 2026-12-14)
ran = {}
events["end-file"]()
check("end-file: session reset", has("script-message-to gyroflow session-reset"))
check("end-file: colour and telemetry back", has("script-message-to dlogm color on") and has("script-message-to dji_telemetry reset"))
-- The same clip played again by the gyroflow plugin (a lens applied, its motion measured): nothing put back (Anton
-- 2026-12-15: a new lens put Wide back to Crop)
ran = {}
props["user-data/gyroflow/again"] = true
events["end-file"]()
check("end-file, the same clip played again: the session kept", not has("script-message-to gyroflow session-reset")
      and not has("script-message-to dlogm color on") and not has("script-message-to dji_telemetry reset"))
props["user-data/gyroflow/again"] = nil

-- The panel's / bar's / menu's Next clip: asked as the keys are; other commands just run
ran = {}
ws(true)
local n0 = #cards
unsaved.run("cycle pause")
check("run: other commands run", has("cycle pause"))
messages.leave("playlist-next")
check("button next: asked", #cards == n0 + 1 and cards[#cards].title == "Save the changes to this clip?" and not has("playlist-next"))
cards[#cards].on_answer("discard")
check("button next: don't save goes on", has("playlist-next"))
check("Cmd+→ taken while changed", bindings["Ctrl+RIGHT"] ~= nil or bindings["Meta+RIGHT"] ~= nil)
ran = {}
ws(false)
unsaved.run("playlist-next")
check("button next, no changes: straight on", has("playlist-next"))

if failures > 0 then print(failures .. " failed"); os.exit(1) end
print("unsaved_test: ok")
