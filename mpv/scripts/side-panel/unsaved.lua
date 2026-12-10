-- Unsaved changes, asked about (docs/design/simple-panel.md, "Saving"). With the expert settings off, a clip opens
-- with what's saved for it, else the defaults; what's changed in the Simple panel since (the workspace plugin's
-- user-data/workspace/changes) is asked about before it goes: at the clip's end, before the next or the previous
-- clip by the keys, and before the window closes. The clip is paused and a card asks "Save the changes to this clip?":
-- Save (written beside it, then on), Don't save (back to what it opened with, then on), Cancel (stays, paused).
-- The master switch (as recorded) isn't a change. With the expert settings on, nothing is asked: their own Save,
-- Auto save and session stay as they were.
--
-- What it can't stop: a clip opened from the Library or Finder while one plays, Cmd+Q from the menu.
--
--   require('unsaved').init(env), from main.lua: env.notify (notify.lua), env.expert()

local mp = require 'mp'

local M = {}
M.ID = "simple:unsaved"
local env = nil
local asking = false
local keep_before = nil   -- keep-open before it was set to stop at the clip's end, while there are changes
local bound = false

local function changes()
    if env.expert() then return false end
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

-- While there are changes: the clip stops at its end (keep-open), and the keys that leave it ask first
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
    -- A clip opened another way meanwhile: the question goes with the one it was about
    mp.register_event("end-file", function()
        if asking then asking, pending = false, nil; env.notify.notify({ id = M.ID, kind = "hide" }) end
        -- What was tried on this clip doesn't follow to the next (gyroflow's session, back to the defaults)
        if not env.expert() then mp.commandv("script-message-to", "gyroflow", "session-reset") end
    end)
end

return M
