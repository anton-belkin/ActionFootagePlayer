-- Unsaved changes, asked about (docs/design/simple-panel.md, "Saving"). A clip opens with what's saved for it, else the defaults; what's changed in the Simple panel since (the workspace plugin's
-- user-data/workspace/changes) is asked about before it goes: at the clip's end, before the next or the previous
-- clip by the keys, the buttons or the menu, and before the window closes. The clip is paused and a card asks "Save the changes to this clip?":
-- Save (written beside it, then on), Don't save (back to what it opened with, then on), Cancel (stays, paused).
-- The master switch (as recorded) isn't a change.
--
-- A clip opened from Finder or the Library while one with changes plays (or files dropped on the window) is asked about
-- too: mpv's own handling of opened files (input-builtin-drag-and-drop) is off while there are changes, and they're
-- taken from dropped-files here, as mpv would (input/dnd.c). Quitting from the menu (Cmd+Q) and the Dock icon puts
-- the window's close key, CLOSE_WIN (mpv patch 0017), so it's asked about as the close button is.
--
--   require('unsaved').init(env), from main.lua: env.notify (notify.lua)

local mp = require 'mp'

local M = {}
M.ID = "simple:unsaved"
local env = nil
local asking = false
local keep_before = nil   -- keep-open before it was set to stop at the clip's end, while there are changes
local bound = false
local builtin_before = nil   -- input-builtin-drag-and-drop before it was turned off, while there are changes

local function changes()
    local w = mp.get_property_native("user-data/workspace")
    return type(w) == "table" and w.changes == true and w.path == mp.get_property("path")
end
M.changes = changes

-- After Save: on once the workspace says it's written (at most 2 s)
local function when_saved(go)
    local n = 0
    local t
    t = mp.add_periodic_timer(0.1, function()
        n = n + 1
        if not changes() or n >= 20 then t:kill(); go() end
    end)
end

-- The question; go() is what was about to happen (on to the next clip, the window closed). Asked again while it's
-- up (the clip's end, then q): one card, and the latest wins
local pending = nil
function M.ask(go)
    pending = go
    if asking then return end
    asking = true
    mp.set_property_native("pause", true)
    env.notify.notify({
        id = M.ID, kind = "hint", title = "Save the changes to this clip?",
        detail = "Saved, it plays like this every time it's opened.",
        buttons = { { id = "cancel", label = "Cancel" }, { id = "discard", label = "Don't save" }, { id = "save", label = "Save", primary = true } },
        on_answer = function(button)
            local go = pending
            asking, pending = false, nil
            if button == "save" then
                mp.commandv("script-message-to", "workspace", "changes-save")
                when_saved(go)
            elseif button == "discard" then
                mp.commandv("script-message-to", "workspace", "changes-undo")
                go()
            end
        end,
    })
end

-- A key that leaves the clip: asked first while there are changes
local function guarded(cmd)
    return function()
        if not changes() then return mp.command(cmd) end
        M.ask(function() mp.command(cmd) end)
    end
end
local KEYS = { { "CLOSE_WIN", "quit" }, { "q", "quit" }, { "Q", "quit-watch-later" }, { ">", "playlist-next" },
               { "<", "playlist-prev" }, { "ENTER", "playlist-next" }, { "NEXT", "playlist-next" }, { "PREV", "playlist-prev" } }
-- Cmd+← / → (Ctrl elsewhere: navkeys.lua) go to the previous / next clip too
for _, b in ipairs(require('navkeys').bindings(mp.get_property("platform") == "darwin")) do
    if b[2] == "playlist-next" or b[2] == "playlist-prev" then KEYS[#KEYS + 1] = { b[1], b[2] } end
end

-- The commands that leave the clip, from a button or the menu (the panel's Previous / Next clip, the bar's, the clip
-- menu's): asked first while there are changes, as the keys are. M.run runs any command, these guarded.
local LEAVING = { ["playlist-next"] = true, ["playlist-prev"] = true, ["quit"] = true, ["quit-watch-later"] = true }
function M.run(cmd)
    if type(cmd) == "string" and LEAVING[cmd] and env then return guarded(cmd)() end
    mp.command(cmd)
end

-- Opened or dropped files, as mpv's own handling does (input/dnd.c): subtitles added, else loaded in its place
-- (replace) or after it
local SUB_EXTS = { srt = true, ass = true, ssa = true, vtt = true, sub = true, sup = true, idx = true, lrc = true }
local function all_subtitles(files)
    for _, f in ipairs(files) do
        if not SUB_EXTS[(f:match("%.([^./\\]+)$") or ""):lower()] then return false end
    end
    return true
end
local function load_dropped(d)
    local files, action = d.files, d.action
    local mode = mp.get_property("drag-and-drop") or "auto"
    if mode == "no" then return end
    if mode ~= "auto" then action = mode end
    if all_subtitles(files) then
        for _, f in ipairs(files) do mp.commandv("osd-auto", "sub-add", f) end
    elseif action == "insert-next" then
        for i = #files, 1, -1 do mp.commandv("osd-auto", "loadfile", files[i], i > 1 and "insert-next" or "insert-next-play") end
    else
        for i, f in ipairs(files) do mp.commandv("osd-auto", "loadfile", f, (i == 1 and action == "replace") and "replace" or "append-play") end
    end
end
-- mpv 0.40 and later: dropped-files, and its own handling can be turned off
local has_dropped = nil
local function dnd_supported()
    if has_dropped == nil then
        has_dropped = false
        for _, p in ipairs(mp.get_property_native("property-list") or {}) do
            if p == "dropped-files" then has_dropped = true end
        end
    end
    return has_dropped
end
local last_drop = nil
local function dropped(_, d)
    if type(d) ~= "table" or type(d.files) ~= "table" or #d.files == 0 or d.time == last_drop then return end
    last_drop = d.time
    if builtin_before == nil then return end   -- mpv's own took them
    local replaces = d.action == "replace" or (mp.get_property("drag-and-drop") or "auto") == "replace"
    -- (subtitles are added to it, files after it are queued: it stays)
    if not replaces or all_subtitles(d.files) or not changes() then return load_dropped(d) end
    M.ask(function() load_dropped(d) end)
end

-- While there are changes: the clip stops at its end (keep-open), the keys that leave it ask first, and so do files
-- opened over it
local function follow()
    local ch = changes()
    if ch and keep_before == nil then
        keep_before = mp.get_property("keep-open") or "no"
        if keep_before ~= "always" then mp.set_property("keep-open", "always") end
    elseif not ch and keep_before ~= nil then
        -- Saved or undone from the panel while the card is up: nothing left to ask, it stays where it is
        if asking then asking, pending = false, nil; env.notify.notify({ id = M.ID, kind = "hide" }) end
        mp.set_property("keep-open", keep_before)
        keep_before = nil
    end
    -- (an mpv without dropped-files, older than 0.40: its own handling stays)
    if ch and builtin_before == nil then
        local b = mp.get_property("input-builtin-drag-and-drop")
        if b and dnd_supported() then
            builtin_before = b
            mp.set_property("input-builtin-drag-and-drop", "no")
        end
    elseif not ch and builtin_before ~= nil then
        mp.set_property("input-builtin-drag-and-drop", builtin_before)
        builtin_before = nil
    end
    if ch ~= bound then
        bound = ch
        for i, k in ipairs(KEYS) do
            if ch then mp.add_forced_key_binding(k[1], "unsaved-" .. i, guarded(k[2])) else mp.remove_key_binding("unsaved-" .. i) end
        end
    end
end

-- At the clip's end with changes: asked; then on as mpv would have gone (the next clip, or none: the welcome)
local function at_end(_, eof)
    if not eof or not changes() or keep_before == nil then return end
    local before = keep_before
    M.ask(function()
        mp.set_property("keep-open", before)
        keep_before = nil
        -- (keep-open yes stops only the last clip: the others go on)
        local pos, count = mp.get_property_number("playlist-pos", 0), mp.get_property_number("playlist-count", 1)
        if before == "no" or (before == "yes" and pos < count - 1) then mp.command("playlist-next force") end
    end)
end

function M.init(e)
    env = e
    mp.observe_property("user-data/workspace", "native", follow)
    mp.observe_property("eof-reached", "bool", at_end)
    mp.observe_property("dropped-files", "native", dropped)
    -- `script-message-to side_panel leave <command>`: the footage menu's Next / Previous clip
    mp.register_script_message("leave", function(cmd) M.run(cmd) end)
    -- A clip opened another way meanwhile: the question goes with the one it was about
    mp.register_event("end-file", function()
        if asking then asking, pending = false, nil; env.notify.notify({ id = M.ID, kind = "hide" }) end
        -- What was tried on this clip doesn't follow to the next: gyroflow's session, the log conversion and the
        -- telemetry overlay back to the defaults (a clip's saved ones come as it opens: the workspace's show). Not
        -- when the gyroflow plugin plays the same clip again (a lens applied, its motion measured): that changes only
        -- what it was played again for (Anton 2026-12-15: a new lens put Wide back to Crop)
        if mp.get_property_native("user-data/gyroflow/again") == true then return end
        mp.commandv("script-message-to", "gyroflow", "session-reset")
        mp.commandv("script-message-to", "dlogm", "color", "on")
        mp.commandv("script-message-to", "dji_telemetry", "reset")
    end)
end

return M
