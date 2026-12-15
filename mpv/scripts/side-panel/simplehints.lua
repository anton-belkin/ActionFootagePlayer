-- The Simple panel's hints over the video (docs/design/simple-panel.md, "Hints over the video"), one at a time:
--   1. where the clip was shot, when nothing says: "Under water, behind a flat port?" Yes · No answered in place, a
--      box "Remember for this folder" (ticked), "Never under water with this camera" where the camera is known (No, kept for the
--      camera on this computer: its clips aren't asked again; Anton 2026-12-15), More settings… (the panel, the question
--      lit), × for this clip, Don't ask in a hint again;
--   2. once that's known, what an aspect that's on lacks, said as what it gains: Details… (the panel, Input data open
--      and lit), Ignore (this clip), Don't ask again.
-- None while the Simple panel is open (it shows the same), for a photo, or before the plugins have said what the clip
-- is. "Don't ask again" is kept on this computer (~~state/afp-simple-hints.json); × and Ignore for the clip, this session.
--
--   local hints = require('simplehints').new({ notify = notify, facts = fn, open_panel = fn(what), panel_open = fn,
--                                              state_file = path })
--   hints.update()   -- the facts may have changed: the hint shown follows

local mp = require 'mp'
local utils = require 'mp.utils'
local model = require 'simple'

local M = {}
M.ID = "simple:hint"
-- After a clip opens, the plugins are given this long to say what it is before a hint
M.SETTLE = 1.5

function M.new(env)
    local h = { shown = nil, shut = {}, never = {}, opened = nil }

    local function load_never()
        local f = env.state_file and io.open(env.state_file, "r")
        if not f then return end
        local t = utils.parse_json(f:read("*a") or "")
        f:close()
        if type(t) == "table" and type(t.never) == "table" then
            h.never = { water = t.never.water == true, missing = t.never.missing == true }
        end
    end
    local function save_never()
        if not env.state_file then return end
        local f = io.open(env.state_file, "w")
        if not f then return mp.msg.warn("couldn't keep the hints' choice in " .. env.state_file) end
        f:write(utils.format_json({ never = h.never }), "\n")
        f:close()
    end
    load_never()

    local function hide()
        if h.shown then env.notify.hide(M.ID) end
        h.shown = nil
    end

    local function answer_water(path, value, folder)
        mp.commandv("script-message-to", "gyroflow", "underwater", value)
        mp.commandv("script-message-to", "workspace", "input-keep", "underwater", value)
        if folder then mp.commandv("script-message-to", "workspace", "folder-set", "underwater", value) end
    end

    local function water_buttons(camera)
        local b = { { id = "no", label = "No" }, { id = "yes", label = "Yes", primary = true } }
        b[#b + 1] = { id = "more", label = "More settings…", link = true }
        b[#b + 1] = { id = "never", label = "Don't ask in a hint again", link = true }
        -- (a line of its own: the row is full)
        if camera then b[#b + 1] = { id = "camera-no", label = "Never under water with this camera", link = true, below = true } end
        return b
    end

    local function show(hint, path)
        local key = hint.kind .. "\0" .. (hint.camera or "") .. "\0" .. table.concat(hint.lines or {}, "\0")
        if h.shown == key then return end
        h.shown = key
        local shut = h.shut[path] or {}
        h.shut[path] = shut
        if hint.kind == "water" then
            env.notify.notify({
                id = M.ID, kind = "hint", title = "Under water, behind a flat port?",
                detail = "The lens bends the picture there: the player corrects it once it knows.",
                check = { label = "Remember for this folder", on = true },
                buttons = water_buttons(hint.camera),
                on_answer = function(button, checked)
                    h.shown = nil
                    if button == "yes" or button == "no" then answer_water(path, button, checked)
                    elseif button == "camera-no" then
                        -- (this clip plays above water through the camera's answer: nothing kept for it alone)
                        mp.commandv("script-message-to", "gyroflow", "camera-set", "underwater", "no")
                    elseif button == "more" then shut.water = true; env.open_panel("water")
                    elseif button == "never" then h.never.water = true; save_never()
                    else shut.water = true end
                    h.update()
                end,
            })
        else
            local lines = { "It needs your attention:" }
            for _, l in ipairs(hint.lines) do lines[#lines + 1] = "•  " .. l end
            env.notify.notify({
                id = M.ID, kind = "hint", title = "This clip can be improved", detail = table.concat(lines, "\n"),
                buttons = { { id = "ignore", label = "Ignore" }, { id = "details", label = "Details…", primary = true },
                            { id = "never", label = "Don't ask again", link = true } },
                on_answer = function(button)
                    h.shown = nil
                    shut.missing = true
                    if button == "details" then env.open_panel("input")
                    elseif button == "never" then h.never.missing = true; save_never() end
                    h.update()
                end,
            })
        end
    end

    -- What should show now, and showing it
    function h.update()
        local path = mp.get_property("path")
        if not path or path:find("://", 1, true) or env.panel_open() or type(mp.get_property_native("user-data/afp/photo")) == "table"
           or not h.opened or mp.get_time() - h.opened < M.SETTLE then
            return hide()
        end
        local f, raw = env.facts()
        -- A camera that records the water is listened to first (its telemetry is read as it plays)
        if f.can_auto and not f.gimbal and raw.t.water == "unknown" and not f.answer and not f.folder and not f.camera_answer then return hide() end
        local hint = model.hint(f, h.shut[path], h.never)
        if not hint then return hide() end
        hint.camera = f.camera
        show(hint, path)
    end

    mp.register_event("file-loaded", function()
        hide()
        h.opened = mp.get_time()
        mp.add_timeout(M.SETTLE + 0.05, h.update)
    end)
    mp.register_event("end-file", function() hide(); h.opened = nil end)

    return h
end

return M
