-- side-panel: the plugins' settings in a panel at the right of the window, beside the video (it's moved over for it,
-- not covered): Simple (simpleview.lua, docs/design/simple-panel.md: Home, its blocks' Advanced panels, This clip,
-- Save photo and Export, Help & about), and the parts it opens with "‹ Home" (the Playlist, the Project), scrolled with
-- the wheel. The plugins' settings as controls: it reads the state they keep in user-data/<plugin>/ and runs their
-- commands. (Until 2026-12-14 a rail of expert parts sat beside it: Source, Transform, Output, Quality, Telemetry,
-- Underwater colour, 360°, Player, Support; everything in them moved into Simple, and they went.) While it's loaded, footage-menu leaves the right-click menu to mpv's own (it publishes
-- user-data/side_panel/loaded). An mpv plugin: this folder goes into ~~/scripts/.
--
-- Keys (rebind with `<key> script-binding side_panel/<name>` in input.conf):
--   TAB    toggle   the settings (Simple) shown, or the panel hidden when they show (the bar's Adjustments button)
--
-- The navigation bar at the bottom of the video is this plugin's too (bar.lua, docs/design/navigation-bar.md), in place of mpv's
-- own on-screen controller (osc=no in the app; elsewhere it's hidden): over the video, shown by the mouse, while the
-- panel is closed; below the video, always there, while it's open.
--   F8     playlist   the Playlist part, or the panel hidden when it shows (the bar's Playlist button; mpv's own F8
--                     shows the playlist as text)
--
-- Options (~~/script-opts/side_panel.conf):
--   shown=yes        the panel shows when a clip starts (no: the video alone, Tab shows the panel). Simple's "Show
--                    panel on startup" switch keeps its own choice (~~state/afp-panel: shown or hidden), which wins;
--                    Tab, × and the right-click menu's Show panel only show or hide it for now. Hidden while the
--                    welcome card shows (no file), back as it was once one starts
--
-- Script messages (`script-message-to side_panel <message>`):
--   tab <name>                      open the panel on that part: simple, playlist or project
--   popover [<id>]                  open a list over the panel (a drop-down's), or close it
--   dump <path> <w> <h> [<scale>]   write what it draws at that window size as an .ass file, the welcome card
--                                   (welcome.lua), the cards and the dialog (notify.lua) over it (for checking its
--                                   look without a window)
--   welcome [show|hide]             the welcome card shown or hidden now (welcome.lua)
--   simple view home|clip           Simple's views, for the rigs: Home or This clip; simple row <aspect>|none: a
--                                   block opened; simple input open|closed: Input data; simple look open|closed:
--                                   Advanced 360°'s mouse, trackpad and keys

local mp = require 'mp'
-- The responsiveness journal (workspace/journal.lua, docs/design/responsiveness-journal.md): this plugin's keys, subprocesses,
-- file reads and what it draws, timed by default; J.step / J.label for what's its own. A stand-in that does nothing
-- where the workspace plugin isn't beside this one
local J = (function()
    -- (and the gyroflow plugin's folder, after this one's and the workspace's: its exportsettings.lua, for Balanced's size)
    local dir = mp.get_script_directory and mp.get_script_directory() or "."
    package.path = package.path .. ";" .. dir .. "/../workspace/?.lua;" .. dir .. "/../gyroflow/?.lua"
    local ok, j = pcall(require, 'journal')
    if ok then return j end
    return setmetatable({}, { __index = function(_, k) return k == "span" and function() return function() end end or function() end end })
end)()
local options = require 'mp.options'
local ui = require 'ui'
local bar = require 'bar'
local tl = require 'timeline'
local exportkind = require 'exportkind'
local tagchips = require 'tagchips'
-- What the player is doing: the cards at the top of the video and the name dialog (notify.lua), for all the plugins
local notify = require 'notify'
-- What the window shows with no video: how to begin (welcome.lua); found again as package.loaded.welcome
require 'welcome'
-- The usage trace's part here (docs/design/usage-trace.md): the tab shown, and "Something's wrong here" (Alt+b, the flag)
local trace = require('trace').install(mp, J, notify)

local o = { shown = true }
options.read_options(o, "side_panel")

local C = ui.C
local PANEL, HEADER, PAD = 292, 44, 16
local platform = mp.get_property("platform") or ""
-- The picture over the seek bar under the mouse (scrub.lua, made by afp-scrub)
local scrub = require('scrub').new(mp, require 'mp.utils', J, platform)
-- Option/Alt+arrows a frame, Cmd (Ctrl)+arrows the playlist's items (navkeys.lua): before the keys are read below
require('navkeys').install(mp, platform == "darwin")
local WEBSITE = "https://actionfootageplayer.ch"
local REPO = "https://github.com/anton-belkin/ActionFootagePlayer"
local REVEAL = platform == "darwin" and "Show in Finder" or platform == "windows" and "Show in Explorer" or "Open folder"
local CAMERAS = { ["dvtm_ac206.proto"] = "DJI Osmo Action 6", ["dvtm_oq101.proto"] = "DJI Osmo 360" }
-- The log curves, { id, name } in Ctrl+l's order: registry.json's (the workspace plugin's, beside this one)
local CURVES = {}
for _, c in ipairs(require('registry').curves) do if c.log then table.insert(CURVES, { c.id, c.name }) end end
local CURVE_NAMES = { uw = "SDR, underwater colour" }
for _, c in ipairs(CURVES) do CURVE_NAMES[c[1]] = c[2] end
-- The aspects a frame can have (the Clip tab's output, Save frame's photo), in two rows
-- The output's lens (Gyroflow's output projection), the fisheyes' edges more and more compressed: by their own names,
-- "fisheye" beside them (Anton, 2026-12-15)
local PROJECTIONS = { { "linear", "Linear", "straight lines" }, { "stereographic", "Stereographic", "fisheye" },
                      { "equidistant", "Equidistant", "fisheye" }, { "equisolid", "Equisolid", "fisheye" },
                      { "orthographic", "Orthographic", "fisheye" } }

-- Shown or not, and the part shown: Simple, or one it opened (playlist, project)
local shown, tab = o.shown, "simple"
-- Shown at startup or not: Simple's switch, ~~state/afp-panel says "shown" or "hidden" (until 2026-12-10 Tab and ×
-- wrote it too; Anton wanted the choice said plainly, and the panel away from the welcome card)
local PANEL_STATE = mp.command_native({ "expand-path", "~~state/afp-panel" })
do
    local f = PANEL_STATE and io.open(PANEL_STATE, "r")
    if f then
        local said = (f:read("*l") or ""):match("^%s*(%a+)")
        f:close()
        if said == "shown" then shown = true elseif said == "hidden" then shown = false end
    end
end
-- The Library's tasks (AFP_BATCH) have no window to show it in
if (os.getenv("AFP_BATCH") or "") ~= "" then shown = false end
local on_startup = shown
local function set_on_startup(on)
    on_startup = on and true or false
    if not PANEL_STATE or PANEL_STATE == "" then return end
    local f = io.open(PANEL_STATE, "w")
    if f then f:write(on_startup and "shown\n" or "hidden\n"); f:close() end
end
-- While the welcome card shows (idle, no file) the panel is away; what it was is kept for the next file
local before_welcome = nil
local scroll = {}
local hover, hits = nil, {}
-- The list open over the panel (its id: "export", a drop-down's), or nil; set_popover opens or closes it (defined with
-- the mouse's bindings, below). The row the keys are on in it (a kind; nil: the one chosen), and the list as drawn
local popover, set_popover = nil, nil
local popover_focus, shown_list = nil, nil
-- The panel's scroll bar held
local scrolling_bar = false
local overlay = mp.create_osd_overlay("ass-events")
overlay.z = 10

local function state(plugin)
    return mp.get_property_native("user-data/" .. plugin)
end

local function local_file(path)
    return path and not path:find("://", 1, true)
end

local function clock(s)
    s = math.floor(s)
    if s >= 3600 then return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor(s % 3600 / 60), s % 60) end
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

-- The key each command is bound to (as footage-menu finds them): "Ctrl+g"; a capital letter as Shift+ it
local keys = {}
local function read_keys()
    local priority = {}
    keys = {}
    for _, b in ipairs(mp.get_property_native("input-bindings") or {}) do
        if b.cmd then b.cmd = b.cmd:gsub("^nonscalable ", "") end
        if b.cmd and not b.key:find("^MBTN") and not b.key:find("^MOUSE") and not b.key:find("^WHEEL")
           and (not priority[b.cmd] or b.priority > priority[b.cmd] or (b.priority == priority[b.cmd] and b.key == "SPACE")) then
            keys[b.cmd] = b.key:match("^%u$") and ("Shift+" .. b.key) or b.key
            priority[b.cmd] = b.priority
        end
    end
end

-- The parts' titles (their "‹ Home" header)
local TAB_TITLES = { project = "Project", playlist = "Playlist" }
-- The parts for a clip only: they give way to the playlist while a photo shows (the live-photo plugin's user-data/afp/photo)
local FOR_CLIPS = { simple = true }

local reveal_playlist

-- A drop-down's rows from a list of { value, label, note }: each runs cmd .. " " .. value
local function choices(list, cmd)
    local rows = {}
    for _, it in ipairs(list) do
        rows[#rows + 1] = { kind = it[1], label = it[2] or tostring(it[1]), note = it[3], cmd = cmd .. " " .. tostring(it[1]) }
    end
    return rows
end


-- The project tab's own state: the folder chosen to start a project in (and the list open), which "⋯" is open
local chosen_root, choosing, card_more, moment_more = nil, false, false, nil

-- A box drawn behind what was drawn since event `at`
local function behind(u, at, x, y, w, h, color, opts)
    u:box(x, y, w, h, 8, color, opts)
    table.insert(u.events, at, table.remove(u.events))
end

-- The text cut to fit width, with an ellipsis
local function fit(text, width, size, s, bold)
    -- Room to spare: the estimate is short for some names (capitals, wide letters)
    width = width * 0.9
    if ui.text_width(text, size, s, bold) <= width then return text end
    local chars = {}
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
    while #chars > 1 and ui.text_width(table.concat(chars) .. "…", size, s, bold) > width do table.remove(chars) end
    return table.concat(chars) .. "…"
end

-- The end of a text that fits width, after an ellipsis: a path's last folders
local function fit_end(text, width, size, s)
    width = width * 0.9
    if ui.text_width(text, size, s) <= width then return text end
    local chars = {}
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
    while #chars > 1 and ui.text_width("…" .. table.concat(chars), size, s) > width do table.remove(chars, 1) end
    return "…" .. table.concat(chars)
end

-- A folder's path as a line: its parts from the volume's name ("NAS › Trips › Egypt"), the home folder as "Home"
local function folder_label(path)
    local home = os.getenv(platform == "windows" and "USERPROFILE" or "HOME")
    if home and path:sub(1, #home + 1) == home .. "/" then path = "Home/" .. path:sub(#home + 2) end
    path = path:gsub("^/Volumes/", ""):gsub("^/media/[^/]+/", ""):gsub("^/run/media/[^/]+/", ""):gsub("^/mnt/", "")
    local parts = {}
    for p in path:gmatch("[^/\\]+") do parts[#parts + 1] = p end
    return #parts > 0 and table.concat(parts, " › ") or path
end

-- A row of the project tab: a label, a note at the right, highlighted when on ("play": a moment playing, with its
-- mark); a "⋯" at the right when more is given
local function list_row(u, x, w, y, id, label, note, on, cmd, more)
    local s = u.s
    local h = 26 * s
    local cy = y + h / 2
    if on then u:box(x - 6 * s, y, w + 12 * s, h, 6, C.card)
    elseif u:hovered(id) then u:box(x - 6 * s, y, w + 12 * s, h, 6, C.hover) end
    local right = x + w
    if more then
        local mid = id .. ":more"
        if u:hovered(mid) then u:box(right - 20 * s, y + 3 * s, 22 * s, h - 6 * s, 5, C.field) end
        u:text(right - 9 * s, cy - 1 * s, "⋯", { align = 5, size = 15, color = C.dim })
        u:hit(right - 20 * s, y, 22 * s, h, mid, more)
        right = right - 26 * s
    end
    local nw = note and (ui.text_width(note, 12, s) + 8 * s) or 0
    if note then u:text(right, cy, note, { align = 6, size = 12, color = C.dim }) end
    local lx = x
    if on == "play" then
        u:shape(string.format("m %.1f %.1f l %.1f %.1f %.1f %.1f", x, cy - 4.5 * s, x + 7 * s, cy, x, cy + 4.5 * s), C.text)
        lx = x + 13 * s
    end
    u:text(lx, cy, fit(label, right - nw - lx, 13, s), { size = 13 })
    u:hit(x - 6 * s, y, (right - x) + 6 * s, h, id, cmd)
    return y + h + 2 * s
end

-- Small text buttons in a row, what a "⋯" opens: { label, cmd }
local function actions(u, x, w, y, id, list)
    local s = u.s
    local at = #u.events + 1
    local top = y
    local cx = x + 8 * s
    local h = 24 * s
    for i, a in ipairs(list) do
        local tw = ui.text_width(a[1], 12, s) + 14 * s
        if cx + tw > x + w then cx, y = x + 8 * s, y + h end
        local aid = id .. ":" .. i
        if u:hovered(aid) then u:box(cx - 4 * s, y + 3 * s, tw, h - 6 * s, 5, C.hover) end
        u:text(cx + 3 * s, y + h / 2, a[1], { size = 12, color = C.label })
        u:hit(cx - 4 * s, y + 2 * s, tw, h - 2 * s, aid, a[2])
        cx = cx + tw + 4 * s
    end
    y = y + h
    behind(u, at, x, top, w, y - top, C.field)
    return y + 4 * s
end

-- The clip's marks, its moments and the part marked now (the Project part's lower half; the Simple part's This clip
-- shows it as it is): mo, the moment playing
local function moments_section(u, x, w, y, ws, mo, where)
    local s = u.s
    local h = state("highlights") or {}
    local pad = 10 * s
    local ix, iw = x + pad, w - 2 * pad
    local pos = tl.shown_time(mp.get_property_number("time-pos"), mp.get_property_native("user-data/gyroflow/gpu_delay")) or 0
    y = u:heading(x, w, y + (mo and 6 * s or 0), mo and "Marks in this moment" or "Marks of this clip", keys["script-binding highlights/mark"])
    local near = nil
    local times = h.times or {}
    for i, t in ipairs(times) do
        local m = h.marks and h.marks[i] or {}
        local label = (m.name and m.name ~= "") and m.name
            or (m.camera == "dji" and "DJI quick switch" or m.camera == "gopro" and "GoPro HiLight" or ("Mark " .. i))
        -- Here: within half a second, or the one just jumped to (a jump lands h.before seconds ahead of it)
        local here = math.abs(pos - t) <= 0.5 or (h.jumped == i and pos >= t - (h.before or 2) - 0.25 and pos <= t + 0.5)
        if here and not near then near = i end
        y = list_row(u, x, w, y, "mark:" .. i, label, clock(t), here, "script-message-to highlights go " .. i)
    end
    if #times == 0 then y = u:caption(x, w, y, "None yet") end
    y = u:button(x, w, y + 4 * s, "mark", near and "Remove the mark here" or "Add a mark here", "script-binding highlights/mark",
                 { key = keys["script-binding highlights/mark"] })

    local list = mo and {} or (ws.moments or {})
    local own_drawn = false
    if not mo then y = u:heading(x, w, y + 8 * s, "Moments of this clip") end
    for i, m in ipairs(list) do
        local playing = (ws.moment and ws.moment.file == m.file) or (ws.editing and ws.editing.file == m.file)
        y = list_row(u, x, w, y, "moment:" .. i, m.name, clock(m["in"]) .. "–" .. clock(m.out), playing and "play" or false,
                     "script-message-to workspace moment-play " .. i, function() moment_more = moment_more ~= i and i or nil end)
        -- The moment playing: its own settings or its clip's (This clip; moved from Transform, Anton 2026-12-12)
        if playing and ws.link then
            own_drawn = true
            y = u:switch(x + 12 * s, w - 12 * s, y, "view-own", "Settings of its own", ws.link.own == true, "script-message-to workspace view-own")
        end
        if moment_more == i then
            y = actions(u, x, w, y, "moment:" .. i, {
                { "Play", "script-message-to workspace moment-play " .. i },
                { "In its clip", "script-message-to workspace moment-edit " .. i },
                { "Rename…", "script-message-to workspace moment-rename " .. i },
                { "Remove", "script-message-to workspace moment-remove " .. i },
                { REVEAL, "script-message-to workspace moment-reveal " .. i },
            })
        end
    end
    if ws.link and not own_drawn then
        y = u:switch(x, w, y, "view-own", "Settings of its own", ws.link.own == true, "script-message-to workspace view-own")
        y = u:caption(x, w, y - 4 * s, "The " .. (ws.playing_preview and "clip preview" or "moment") .. " playing: its own settings, or its clip's")
    end
    if mo then
        -- nothing: the moment is what plays
    elseif not ws.project then
        y = u:caption(x, w, y, "Moments need the project: initialize it " .. (where or "above"))
    elseif #list == 0 then
        y = u:caption(x, w, y, "None yet: mark a part below, then " .. (keys["script-binding workspace/moment"] or "k"))
    end

    -- Only for a clip that is in an album (its link there: Action Footage Library makes them). No key: X is Reject
    -- (docs/design/tags-and-culling.md)
    if ws.project and not mo and ws.clip_preview == "made" then
        local label = "Take this clip out of its album"
        y = u:button(x, w, y + 6 * s, "not-interesting", label, "script-binding workspace/not-interesting", { disabled = ws.clips ~= nil })
    end

    -- The part marked now: it goes with the clip
    y = y + 10 * s
    local pat = #u.events + 1
    local ptop = y
    y = y + pad
    y = u:heading(ix, iw, y, "Selected part", keys["ab-loop"])
    local a, b = mp.get_property_number("ab-loop-a"), mp.get_property_number("ab-loop-b")
    local ihalf = (iw - 8 * s) / 2
    u:button(ix, ihalf, y, "part-a", a and ("Start " .. clock(a)) or "Mark start", "script-message-to side_panel part-a")
    y = u:button(ix + ihalf + 8 * s, ihalf, y, "part-b", b and ("End " .. clock(b)) or "Mark end", "script-message-to side_panel part-b", { disabled = not a })
    local k = keys["script-binding workspace/moment"]
    local m = ws.moment or ws.editing
    -- The part in the clip's time (a moment playing starts at its in)
    local off = ws.offset or 0
    if ws.saving then
        -- Its progress is on the card at the top of the video (notify.lua): here the button waits
        y = u:button(ix, iw, y, "save", "Saving “" .. fit(ws.saving, iw * 0.6, 12, s, true) .. "”…", nil, { disabled = true })
    elseif a and b and b > a and not ws.project then
        y = u:caption(ix, iw, y, "To keep it as a moment, initialize the project above")
        y = u:button(ix, iw, y, "part-clear", "Clear the part", "set ab-loop-a no; set ab-loop-b no")
    elseif a and b and b > a then
        if m and not m.missing and math.abs(a + off - m["in"]) < 0.001 and math.abs(b + off - m.out) < 0.001 then
            y = u:caption(ix, iw, y, m.name .. " as it is: move its start or end to change it")
        elseif m and not m.missing then
            y = u:button(ix, iw, y, "save", (mo and "Trim " or "Update ") .. fit(m.name, iw * 0.4, 12, s, true) .. " to " .. clock(a) .. "–" .. clock(b),
                         "script-binding workspace/moment", { primary = true, key = k })
        else
            y = u:button(ix, iw, y, "save", "Save as moment " .. clock(a) .. "–" .. clock(b), "script-binding workspace/moment", { primary = true, key = k })
        end
        y = u:button(ix, iw, y, "part-clear", "Clear the part", "set ab-loop-a no; set ab-loop-b no")
    else
        local l = keys["ab-loop"] or "l"
        y = u:caption(ix, iw, y, a and ("Now its end: " .. l) or mo and ("To trim the moment, mark the part of it to keep: " .. l .. ", then "
            .. l .. " again. To make it longer: Open the whole clip") or ("Its start: " .. l .. ", then its end: " .. l .. " again"))
    end
    behind(u, pat, x, ptop, w, y - ptop + pad - 6 * s, C.panel, { border = 1 * s, border_color = C.line })
    return y + pad
end

local function project_part(u, x, w, y)
    local s = u.s
    local ws = state("workspace")
    if not ws or not ws.clip then return u:caption(x, w, y, "Nothing plays") end
    if ws.clip:find("://", 1, true) then return u:caption(x, w, y, "A project is for footage on this computer or the NAS") end
    local h = state("highlights") or {}
    local pad = 10 * s
    local ix, iw = x + pad, w - 2 * pad

    -- The project, or how to start one
    local at = #u.events + 1
    local top = y
    y = y + pad
    if not ws.project then
        u:text(ix, y + 8 * s, "No project yet", { size = 14, bold = true })
        y = y + 22 * s
        y = u:caption(ix, iw, y, "A project is a trip's folder. What the player makes goes into a Generated folder in its kind's folder (_Moments, _Clips, _Stills, _Exports), from where you move it "
            .. "anywhere in the project; and the file Project.afproject, which opens the trip in Action Footage Library. A clip's own files, its marks and Gyroflow project, "
            .. "stay beside the clip. Every folder inside the project is part of it. Marks need no project: they're "
            .. "kept beside the clip anyway.")
        local choices = ws.project_choices or {}
        local known = false
        for _, c in ipairs(choices) do if c == chosen_root then known = true end end
        if not known then chosen_root = ws.project_new or choices[#choices] end
        y = y + 4 * s
        if chosen_root then
            -- The folder chosen by its name, the path to it below; the list, a folder a line, indented by depth
            local fh = 42 * s
            u:box(ix, y, iw, fh, 7, C.panel, { border = 1 * s, border_color = choosing and C.accent or C.line })
            local name = chosen_root:match("([^/\\]+)[/\\]?$") or chosen_root
            local parent = chosen_root:match("^(.*)[/\\][^/\\]+[/\\]?$")
            u:text(ix + 10 * s, y + 14 * s, fit(name, iw - 34 * s, 13, s, true), { size = 13, bold = true })
            u:text(ix + 10 * s, y + 30 * s, parent and parent ~= "" and fit_end("in " .. folder_label(parent), iw - 34 * s, 11, s) or "the top of the disk",
                   { size = 11, color = C.dim })
            u:text(ix + iw - 13 * s, y + fh / 2, choosing and "▴" or "▾", { align = 5, size = 12, color = C.dim })
            u:hit(ix, y, iw, fh, "choose", function() choosing = not choosing end)
            y = y + fh + 2 * s
            if choosing then
                for i, c in ipairs(choices) do
                    local id = "root:" .. i
                    local rh = 24 * s
                    if c == chosen_root then u:box(ix, y, iw, rh, 5, C.accent)
                    elseif u:hovered(id) then u:box(ix, y, iw, rh, 5, C.hover) end
                    local indent = math.min(i - 1, 6) * 10 * s
                    local cname = c:match("([^/\\]+)[/\\]?$") or c
                    u:text(ix + 8 * s + indent, y + rh / 2, fit(cname, iw - 16 * s - indent, 12, s), { size = 12, color = c == chosen_root and C.knob or C.label })
                    u:hit(ix, y, iw, rh, id, function() chosen_root, choosing = c, false end)
                    y = y + rh
                end
                y = y + 4 * s
            end
            local root = chosen_root
            y = u:button(ix, iw, y + 4 * s, "init", "Initialize the project here", function()
                mp.commandv("script-message-to", "workspace", "init-project", root)
            end, { primary = true })
        end
    else
        local name = ws.project:match("([^/\\]+)[/\\]?$") or ws.project
        u:text(ix, y + 9 * s, fit(name, iw - 30 * s, 14, s, true), { size = 14, bold = true })
        if u:hovered("card:more") then u:box(ix + iw - 22 * s, y - 2 * s, 24 * s, 22 * s, 5, C.field) end
        u:text(ix + iw - 10 * s, y + 8 * s, "⋯", { align = 5, size = 15, color = C.dim })
        u:hit(ix + iw - 22 * s, y - 2 * s, 24 * s, 22 * s, "card:more", function() card_more = not card_more end)
        y = y + 22 * s
        local st = ws.clips_stats
        local total = ws.moments_total or 0
        local parts = { total == 1 and "1 moment" or (total .. " moments") }
        if st and st.total > 0 then parts[#parts + 1] = st.previews .. " of " .. st.total .. " clips in albums" end
        y = u:caption(ix, iw, y, table.concat(parts, " · "))
        if card_more then
            y = actions(u, ix, iw, y + 2 * s, "card", {
                { platform == "darwin" and "Project folder in Finder" or "Project folder", "script-message-to workspace project-folder" },
                { (ws.moments_alone and "✓ " or "") .. "New moments stabilized on their own", "script-message-to workspace moments-alone" },
            })
        end
        local where = platform == "darwin" and "Finder" or "the folder"
        -- The trip's batches (clip previews, moments and photos of all marks, exports of all moments) are made in
        -- Action Footage Library, in the background, whatever plays here
        y = u:button(ix, iw, y + 2 * s, "library", "Open in Action Footage Library", "script-message-to workspace open-library", { primary = true })
        y = u:caption(ix, iw, y - 2 * s, "Albums are kept there (Add to an album…); moments and photos of all marks, exports of all moments are made there, in the background")
        if ws.clips then
            y = u:caption(ix, iw, y + 2 * s, "Making clip previews: " .. ws.clips.done .. " of " .. ws.clips.total, { color = C.text })
            y = u:button(ix, iw, y, "clips-stop", "Stop", "script-message-to workspace clips-stop")
        end
        if st and st.previews > 0 then
            y = u:button(ix, iw, y, "clips-show", "Show all clips in " .. where, "script-message-to workspace clips-folder")
        end
        if total > 0 then
            y = u:button(ix, iw, y, "moments-show", "Show all moments in " .. where, "script-message-to workspace moments-folder")
        end
    end
    behind(u, at, x, top, w, y - top + pad - 6 * s, C.card)
    y = y + pad

    -- This clip
    y = y + 8 * s
    u:divider(x, w, y)
    local file = ws.clip:match("([^/\\]+)$") or ws.clip
    -- A moment playing is a video of its own (its part of the clip): it's what the panel shows. A photo too (a photo's
    -- link: its clip's part around the frame; a photo the player made: the picture), with its clip a button away
    local mo = ws.moment and not ws.moment.missing and ws.offset and ws.moment or nil
    local ph = not mo and type(ws.photo) == "table" and ws.photo.clip and ws.photo or nil
    u:text(x, y + 14 * s, fit((mo and ("THIS MOMENT · " .. mo.name) or ph and ("THIS PHOTO · " .. (ph.name or file)) or ("THIS CLIP · " .. file)), w, 11, s, true), { size = 11, bold = true, color = C.dim })
    y = y + 28 * s
    if ph then
        -- (to the hundredth: photos of one clip are often a second apart)
        y = u:caption(x, w, y - 6 * s, "The frame at " .. tl.clock(ph.t) .. " of " .. (ph.clip:match("([^/\\]+)$") or ph.clip))
        y = u:button(x, w, y + 2 * s, "whole", "Open the whole clip at " .. tl.clock(ph.t), "script-message-to workspace open-original")
    elseif mo then
        y = u:caption(x, w, y - 6 * s, clock(mo["in"]) .. "–" .. clock(mo.out) .. " of " .. file)
        y = u:button(x, w, y + 2 * s, "whole", "Open the whole clip at " .. clock(mo["in"]), "script-message-to workspace open-original")
        -- How it's stabilized: on its own or with its clip, written into it (its transform is on the Transform tab)
        if ws.snap then
            y = u:switch(x, w, y, "alone", "Stabilized on its own", ws.alone == true, "script-message-to workspace moment-alone toggle")
            y = u:caption(x, w, y - 2 * s, ws.own_project and "Its own Gyroflow project: changes to the clip's don't reach it"
                or "Its own transform, as made: the source's, changed later, doesn't reach it")
        else
            y = u:caption(x, w, y, "Plays as its source: its transform is the source's (Transform: Settings of its own)")
        end
        local idx
        for i, m in ipairs(ws.moments or {}) do if m.file == mo.file then idx = i end end
        if idx then
            y = actions(u, x, w, y, "this-moment", {
                { "Rename…", "script-message-to workspace moment-rename " .. idx },
                { "Remove", "script-message-to workspace moment-remove " .. idx },
                { REVEAL, "script-message-to workspace moment-reveal " .. idx },
            })
        end
    elseif ws.playing_preview then
        -- A clip preview playing: its own transform (a variant of the clip's) or the source's, on the Transform tab
        local own = ws.link and ws.link.own
        y = u:caption(x, w, y, own and ("Its own transform" .. (ws.own_project and " and Gyroflow project (Ctrl+e opens it)" or "")
            .. ": a variant of the clip's. Copy the preview in Finder for another") or "The source's transform (Transform: Settings of its own)")
    elseif ws.editing then
        y = u:caption(x, w, y, "Editing the moment " .. ws.editing.name .. ": move its start or end below, then "
            .. (keys["script-binding workspace/moment"] or "k"), { color = C.text })
    end

    -- Keep it? Accept / Reject, stars, tags (the original's or the moment's: tagchips.lua, docs/design/tags-and-culling.md)
    if ws.tags then
        y = tagchips.draw(u, ui, x, w, y + 4 * s, ws.tags, { accept = keys["script-binding workspace/accept"], reject = keys["script-binding workspace/reject"],
                          tags = keys["script-binding workspace/tags"] }, function(...) mp.commandv("script-message-to", "workspace", ...) end) + 4 * s
    end

    -- A photo: no marks, moments or part of its own (those are its clip's: Open the whole clip)
    if ph then return y + 8 * s end
    return moments_section(u, x, w, y, ws, mo)
end

local function look_title(d, look)
    local file_hdr = not d.log and (d.hdr or "") ~= ""
    local base = file_hdr and d.hdr == "pq" and "PQ" or "HLG"
    if look == "hdr" then return "HDR, " .. base .. (file_hdr and ((d.dv_profile or "") ~= "" and " (base layer)" or ", as recorded") or "") end
    if look == "dv" then return d.dv_own and "HDR, its own Dolby Vision" or ("HDR, " .. base .. "+DV") end
    if look == "dvsdr" then return d.dv_own and "SDR, its own Dolby Vision" or ("SDR, " .. base .. "+DV") end
    if look == "tonemap" then return "SDR tone mapped from HDR by mpv" end
    if look == "nbcu" then return "SDR, NBCU" end
    if look == "maker" then return "SDR, camera maker's LUT" end
    return look
end

-- What the look chosen is, in a few words
local function look_note(d, look)
    if look == "hdr" then
        if platform == "windows" then return "The HDR picture as it is: an HDR display shows it, for an SDR one mpv tones it down" end
        return (d.hdr ~= "" and not d.log and ("The file's HDR (" .. d.hdr:upper() .. ") as it is. ") or "The HDR picture as it is. ")
            .. "An SDR screen gets it toned down by macOS"
    end
    if look == "dv" then
        if d.dv_own then return "HDR with the file's own Dolby Vision metadata: macOS tones it down by them, as Apple's devices do" end
        if d.hdr == "pq" and not d.log then return "PQ with Dolby Vision metadata (profile 8.1, HDR10 underneath), shown by macOS: in HDR on an HDR screen, "
            .. "toned down by the trims on an SDR one. " .. (d.dv_custom and "These are your own trims (Dolby Vision trims, below)." or "The trims are the author's, and can be changed in Dolby Vision trims, below.") end
        return "HLG with Dolby Vision metadata, shown by macOS: in HDR on an HDR screen, toned down by the metadata's trims "
            .. "on an SDR one, as QuickTime and Apple's devices show the export. " .. (d.dv_custom and "These are your own trims (Dolby Vision trims, below)."
            or "They're picked by Action Footage Player's author, fitted to NBCU's HLG to SDR conversion, and can be changed in Dolby Vision trims, below.")
    end
    if look == "dvsdr" then
        if d.dv_own then return "The file's own Dolby Vision, toned down to SDR by macOS on any screen, as an SDR screen shows it" end
        return "The same HLG + Dolby Vision, always toned down to SDR by macOS with the trims, on an HDR screen too: "
            .. "what an SDR screen shows. " .. (d.dv_custom and "These are your own trims (Dolby Vision trims, below)."
            or "The trims are the author's, fitted to NBCU's conversion, and can be changed in Dolby Vision trims, below.")
    end
    if look == "tonemap" then return "mpv tones the HDR down to SDR itself, its reference white at SDR white (BT.2408): the same on every system and screen" end
    if look == "nbcu" then return "NBCUniversal's HLG to SDR conversion (LUT v1.2): neutral, the same for every camera" end
    if look == "maker" then return (d.maker_lut or "") ~= "" and d.maker_lut or ((d.maker ~= "" and d.maker or "The maker") .. "'s own LUT to Rec.709") end
    if look == "off" then return "The log signal as the camera recorded it, without a look" end
    return nil
end

-- The dv look's trims (12-bit codes, 2048 neutral), as DV Lab has them; `scene`: the scene levels' offsets from L1,
-- not offered while L1 is each frame's own
local DV_TRIMS = {
    { "slope", "Slope", "Gain after the tone curve: lighter, the highlights clip sooner" },
    { "offset", "Offset", "Lifts everything, the shadows most" },
    { "power", "Power", "Mid-tones darker (right) or lighter (left)" },
    { "midContrast", "Mid contrast", "Contrast around the mid-tones" },
    { "clipTrim", "Highlight roll-off", "Right: highlights roll off to white; left: they clip" },
    { "saturation", "Saturation", nil },
    { "chromaWeight", "Chroma weight", "How much saturated colors are kept as brightness is compressed" },
    { "l3Avg", "Scene average", "The scene's average brightness Dolby Vision exposes by", scene = true },
    { "l3Max", "Scene highlights", "Right: highlights taken as brighter, given more room", scene = true },
    { "l3Min", "Scene blacks", nil, scene = true },
}

-- The dv look's trims (not for a file with its own Dolby Vision): as sliders, kept by dlogm as they change
local function dv_part(u, x, w, y)
    local s = u.s
    local d = state("dlogm")
    if not mp.get_property("path") then return u:caption(x, w, y, "Nothing plays") end
    if not d or not d.dv_trims then return u:caption(x, w, y, "Needs the dlogm plugin and the app's mpv") end
    if d.dv_own then return u:caption(x, w, y, "This file has its own Dolby Vision: the trims here are for log clips") end
    y = u:caption(x, w, y, "The metadata macOS tones HLG+DV down to SDR by. The author's are picked to taste, "
                  .. "fitted to NBCU's conversion; exports take what's set here", { color = C.label })
    if d.dv_live then
        y = u:caption(x, w, y + 4 * s, "The scene's levels (Dolby Vision's L1) are measured from every frame as it plays, "
                      .. "so macOS maps each scene for what's in it; the trims here go on top")
        y = u:caption(x, w, y + 4 * s, "Extreme values of some change the picture on an HDR screen too")
    else
        y = u:caption(x, w, y + 4 * s, "Extreme values of some, the scene levels most, change the picture on an HDR screen too")
    end
    if d.look ~= "dv" and d.look ~= "dvsdr" then
        local has = {}
        for _, l in ipairs(d.looks or {}) do has[l] = true end
        local m = has.dvsdr and "dvsdr" or "dv"
        y = u:button(x, w, y + 6 * s, "show-dv", "Show " .. (m == "dvsdr" and "SDR, HLG+DV" or "HDR, HLG+DV") .. ", to see them",
                     "script-message-to dlogm look " .. m, { primary = true })
    end
    y = y + 6 * s
    for _, t in ipairs(DV_TRIMS) do
        if not (t.scene and d.dv_live) then
            local v = d.dv_trims[t[1]] or 2048
            u:text(x, y + 8 * s, t[2], { size = 12, color = C.label })
            y = u:slider(x, w, y + 14 * s, "dv:" .. t[1], v / 4095, function(p)
                mp.commandv("script-message-to", "dlogm", "dv-trim", t[1], tostring(math.floor(p * 4095 + 0.5)))
            end, "", "")
            if t[3] then y = u:caption(x, w, y, t[3]) end
            y = y + 8 * s
        end
    end
    y = u:button(x, w, y + 4 * s, "dv-reset", d.dv_custom and "Back to the author's trims" or "These are the author's trims",
                 "script-message-to dlogm dv-reset", { disabled = not d.dv_custom })
    return u:button(x, w, y + 4 * s, "dv-neutral", d.dv_neutral and "These are neutral trims" or "Neutral trims: none added",
                    "script-message-to dlogm dv-neutral", { disabled = d.dv_neutral })
end

-- The Export button's kind chosen, per kind of clip ("360", "flat"): for this session
local export_choice = {}

-- Output: how it's shown on this screen (Display: the looks, this computer's), and a file of what plays (Export)
-- The clip's subtitles (the dji-telemetry plugin's v, docs: its main.lua): a switch, and what the track is when the
-- camera wrote it. Nothing when the clip has none (and heading: with its heading)
local function subtitles_block(u, x, w, y, heading, no_key)
    local s = u.s
    local t = state("dji_telemetry")
    local subs = type(t) == "table" and t.subtitles
    if type(subs) ~= "table" or (subs.count or 0) == 0 then return heading and y - 10 * s or y end
    local key = not no_key and keys["script-binding dji_telemetry/subtitles"] or nil
    if heading then y = u:heading(x, w, y, "Subtitles") end
    y = u:switch(x, w, y, "subtitles", subs.camera and subs.count == 1 and "Show the camera's text" or "Show subtitles",
                 subs.shown, "script-binding dji_telemetry/subtitles", key)
    if subs.camera then
        y = u:caption(x, w, y, "The camera wrote its data as subtitles: exposure, GPS, height. Off when a clip starts",
                      { color = C.label })
    end
    return y
end

-- The Lens drop-down (the gyroflow plugin's `lens`, docs/design/lens-as-recorded.md): over a Gyroflow project the
-- project's own first; As recorded, the camera's own lens (the default; under water with the water's distortion
-- removed, the warp's LensMode::resolved); Linear and the fisheyes; under water, last, the lens as recorded with the
-- water's distortion (`wet`: the clip plays under water). Returns its rows, the kind playing, and the kind saved (nil:
-- none)
local function lens_rows(g, project, saved, wet)
    local rows = {}
    if project then
        local info = type(g.project_info) == "table" and g.project_info or {}
        rows[1] = { kind = "project", label = "As in the project", note = (info.projection or "rectilinear"):lower(),
                    cmd = "script-message-to gyroflow lens project" }
    end
    -- The camera's own lens in air; under water with the water's distortion taken out (Anton, 2026-12-15)
    if wet then
        rows[#rows + 1] = { kind = "recorded", label = "As recorded · water distortion removed", cmd = "script-message-to gyroflow lens recorded" }
    else
        rows[#rows + 1] = { kind = "recorded", label = "As recorded", note = "the camera's lens", cmd = "script-message-to gyroflow lens recorded" }
    end
    for _, p in ipairs(PROJECTIONS) do
        rows[#rows + 1] = { kind = p[1], label = p[2], note = p[3], cmd = "script-message-to gyroflow lens " .. p[1] }
    end
    if wet then
        rows[#rows + 1] = { kind = "as-recorded", label = "As recorded with the water's distortion", cmd = "script-message-to gyroflow lens as-recorded" }
    end
    -- (above water the lens as recorded is the camera's own lens, either way it's kept; the switch off keeps the
    -- list's choice, shown greyed)
    local function kind(lens, projection)
        if lens == "as-recorded" then return wet and "as-recorded" or "recorded" end
        if projection == "recorded" then return "recorded" end
        if projection == "project" or projection == nil then return project and "project" or "linear" end
        return projection
    end
    local function chosen(lens) if lens == "off" then return g.lens_back or "corrected" end return lens or "corrected" end
    return rows, kind(chosen(g.lens_mode), g.projection), saved and kind(chosen(saved.lens), saved.projection) or nil
end

local function open_url(url)
    local args = platform == "darwin" and { "open", url } or platform == "windows" and { "rundll32", "url.dll,FileProtocolHandler", url }
                 or { "xdg-open", url }
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false }, function() end)
end

-- Help & about (Simple's view, linked at the bottom of Home; the expert view's Support until 2026-12-14): the app's
-- version, help and links, and with the usage trace on "Something's wrong here" (footage-menu runs the commands; the
-- app gives it its version and setup script)
local function support_part(u, x, w, y)
    local s = u.s
    local opts = mp.get_property_native("script-opts") or {}
    local version, setup = opts["footage_menu-version"] or "", opts["footage_menu-setup"] or ""
    local path = mp.get_property("path")
    local menu = state("footage_menu")
    u:text(x, y + 9 * s, "ActionFootagePlayer", { size = 14, bold = true })
    y = y + 22 * s
    y = u:caption(x, w, y, version ~= "" and ("Version " .. version) or "The plugins, in your own mpv")
    y = u:caption(x, w, y, mp.get_property("mpv-version") or "mpv")
    y = u:heading(x, w, y + 10 * s, "Help")
    y = u:button(x, w, y, "keys", "Keys…", "script-message-to footage_menu keys", { disabled = not menu })
    y = u:button(x, w, y, "note", "Note for the agent…", "script-binding agent/report",
                 { disabled = not path or not state("agent"), key = keys["script-binding agent/report"] })
    y = u:button(x, w, y, "report", "Report this camera…", "script-message-to footage_menu report",
                 { disabled = not menu or not local_file(path) })
    y = u:caption(x, w, y, "Opens an issue on GitHub with what the plugins found in this clip")
    if setup ~= "" then
        y = u:button(x, w, y + 4 * s, "setup", "Set up again…", "script-message-to footage_menu setup", { disabled = not menu })
        y = u:caption(x, w, y, "Runs the app's first setup again")
    end
    if trace.on() then
        y = u:button(x, w, y + 4 * s, "mark", "Something's wrong here", function() trace.drop("panel") end, { key = "Alt+b" })
        y = u:caption(x, w, y, "Marks this moment in the usage trace, for the report")
    end
    y = u:heading(x, w, y + 10 * s, "Links")
    local half = (w - 8 * s) / 2
    u:button(x, half, y, "website", "Website", function() open_url(WEBSITE) end)
    return u:button(x + half + 8 * s, half, y, "github", "GitHub", function() open_url(REPO) end)
end


-- The playlist: the files mpv plays one after the other (the videos in the clip's folder: autocreate-playlist, then
-- those of its subfolders, stabilized/, as it goes on into them), what has played kept, the one playing marked; a
-- click opens one. Shown with the one playing in view, when it opens and as the next one starts
local reveal, redraw = true, false
function reveal_playlist() reveal = true end
-- What has played: listed, though not a video by its extension (a 360° clip, .insv), once the playlist goes on from it
local played = {}
mp.register_event("start-file", function()
    local file = mp.get_property("playlist/" .. (mp.get_property_number("playlist-playing-pos") or -1) .. "/filename")
    if file then played[file] = true end
end)
local function playlist_part(u, x, w, y)
    local s = u.s
    local list = mp.get_property_native("playlist") or {}
    -- A list opened from Action Footage Library (the workspace plugin's librarylist.lua): all of it, as the Library
    -- showed it, and what it was. Photos in any list (the live-photo plugin shows them; a Live Photo's .mov is out of
    -- the playlist already)
    local lib = tl.library_list(list, mp.get_property_native("user-data/library-list"))
    local rows = tl.playlist_rows(list, not lib and tl.set_of(mp.get_property_native("video-exts")) or nil, played,
                                  tl.set_of(mp.get_property_native("image-exts")))
    if #rows == 0 then return u:caption(x, w, y, "Nothing plays") end
    local dir = not lib and tl.common_folder(list)
    if lib then
        u:text(x, y + 9 * s, fit_end(lib.label ~= "" and lib.label or "Action Footage Library", w, 13, s), { size = 13, bold = true })
        y = u:caption(x, w, y + 20 * s, (#rows == 1 and "1 item" or (#rows .. " items")) .. " as the Library showed them") + 6 * s
    else
    if dir and local_file(dir) then
        u:text(x, y + 9 * s, fit_end(folder_label(dir), w, 13, s), { size = 13, bold = true })
        y = y + 20 * s
    end
    y = u:caption(x, w, y, tl.rows_label(rows)) + 6 * s
    end
    for _, r in ipairs(rows) do
        if r.current and reveal and u.clip then
            reveal = false
            local top, bottom = u.clip[2], u.clip[4]
            if y < top or y + 28 * s > bottom then
                scroll.playlist = math.max(0, (scroll.playlist or 0) + y - (top + bottom) / 2)
                redraw = true
            end
        end
        local label, room = r.name, w - (r.current and 13 * s or 0)
        if ui.text_width(label, 13, s) > room * 0.9 then
            local n = #label
            while n > 4 and ui.text_width(tl.cut_middle(label, n), 13, s) > room * 0.9 do n = n - 1 end
            label = tl.cut_middle(label, n)
        end
        y = list_row(u, x, w, y, "pl:" .. r.index, label, nil, r.current and "play" or false,
                     r.current and function() end or ("playlist-play-index " .. r.index))
    end
    return y
end

-- The parts besides Simple: shown with "‹ Home" (project), in Simple's look (playlist), or drawn in Simple's own
-- views (dv: the Dolby Vision trims; support: Help & about)
local PARTS = { project = project_part, playlist = playlist_part, dv = dv_part, support = support_part }
-- The ones the panel shows by themselves (the tab message)
local SHOWN_PARTS = { simple = true, project = true, playlist = true }
-- The Simple part (simpleview.lua, docs/design/simple-panel.md): × closes the whole panel, Tab opens it again
local simple_closed -- the mouse let go once it's closed (capture, further down)
local redraw_panel -- update, further down
-- The panel's animations (simpleview's, and the panel sliding up as it opens): drawn again at 40 fps until `till`;
-- panel: when it began to open (PANEL_RISE long)
local motion = { till = 0, timer = nil, panel = nil, RISE = 0.26 }
function motion.tick(dur)
    motion.till = math.max(motion.till, mp.get_time() + dur)
    if motion.timer then return end
    motion.timer = mp.add_periodic_timer(1 / 40, function()
        if mp.get_time() > motion.till then motion.timer:kill(); motion.timer = nil end
        redraw_panel()
    end)
end
local simple = require('simpleview').new({
    state = state,
    -- The key a command is bound to ("Alt+p"), for the lists of keys
    key = function(cmd) return keys[cmd] end,
    close = function() shown = false; before_welcome = nil; simple_closed() end,
    -- The Lens drop-down's rows (`wet`: the clip plays under water)
    lens_rows = function(g, wet) return lens_rows(g, g.kind == "project", nil, wet) end,
    on_startup = function() return on_startup end,
    set_on_startup = function(on) set_on_startup(on) end,
    curve_name = function(id) return CURVE_NAMES[id] end,
    curves = CURVES,
    look_title = function(d, look) return look_title(d, look) end,
    look_note = function(d, look) return look_note(d, look) end,
    -- The clip's subtitles (camera data or a drone's .SRT) in Advanced telemetry, without the key chip
    subtitles = function(u, x, w, y) return subtitles_block(u, x, w, y, true, true) end,
    tick = function(dur) motion.tick(dur) end,
    -- Save photo… and Export… (simpleout.lua): the kind picked per kind of clip
    out = { clock = clock, platform = platform, export_choice = export_choice },
    -- A part drawn in one of Simple's views: the Dolby Vision trims, Help & about (the support part)
    part = function(name, u, x, w, y) return PARTS[name] and PARTS[name](u, x, w, y) or y end,
    -- The camera that recorded the telemetry, by its format
    camera = function(model) return CAMERAS[model or ""] end,
    -- This clip (simpleclip.lua): its rating and tags, the Project part's marks, moments and part as they are
    clip = function(u, x, w, y)
        return require('simpleclip').draw(u, x, w, y, { ws = state("workspace") or {}, moments = function(...) return moments_section(...) end,
                                                        choose = function(name) tab = name end })
    end,
})
PARTS.simple = simple.part
-- Its hints over the video (simplehints.lua): the panel opened by them on Simple, what they ask about lit
local hints = require('simplehints').new({
    notify = notify,
    facts = function() return simple.facts() end,
    panel_open = function() return shown and tab == "simple" end,
    open_panel = function(what)
        tab, shown = "simple", true
        simple.light_up(what)
        redraw_panel()
        mp.add_timeout(simple.LIT_FOR + 0.05, function() redraw_panel() end)
    end,
    state_file = mp.command_native({ "expand-path", "~~state/afp-simple-hints.json" }),
})
-- Unsaved changes asked about at the clip's end, before the next clip and before the window closes (unsaved.lua)
require('unsaved').init({ notify = notify })
-- The tour over the sample dive (tour.lua; the welcome card's sample tile starts it): the panel kept open on Simple,
-- the part each step is about outlined
require('tour').init({
    facts = function() return simple.facts() end,
    open_panel = function() tab, shown = "simple", true end,
    highlight = function(what) simple.tour_hl = what end,
    open_row = function(a) if a then simple.open_row = a end end,
    redraw = function() redraw_panel() end,
})
-- How wide it is, in pixels, at scale s
local function width(s)
    if not shown then return 0 end
    return PANEL * s
end

-- The window sized as a clip opens: the video's place and the panel beside it (winsize.lua)
require('winsize').install(mp, function() return width(1) end)

-- macOS shows the window's title bar over the video's top when the mouse moves there: the panel starts below it
local TITLE_BAR = 28

local drawn
-- final: the last try (drawn), whatever the scroll still wants: nil is never returned then
local function draw(w, h, s, hovered, final)
    local u = ui.new(s)
    u.hover = hovered
    -- The drop-downs: which is open, how one opens, the row the keys are on
    u.open_id, u.focus = popover, popover_focus
    u.set_popover = function(id) set_popover(id) end
    if not shown then
        if popover then set_popover(nil) end
        return u
    end
    -- What shows of the scrolled area, once it's drawn
    local seen, rise = nil, nil
    local t0 = (platform == "darwin" and not mp.get_property_native("fullscreen") and mp.get_property_native("border") ~= false)
               and TITLE_BAR * s or 0

    do
        local px = w - PANEL * s
        u:box(px, 0, PANEL * s, h, 0, C.panel)
        rise = #u.events + 1
        local x, cw = px + PAD * s, (PANEL - 2 * PAD) * s
        -- The header: Simple's has the clip's name, Tab and ×; the Playlist's is in Simple's look (F8); the Project's
        -- has "‹ Home"
        if tab == "simple" then simple.header(u, px, PANEL * s, t0, HEADER)
        elseif tab == "playlist" then simple.header(u, px, PANEL * s, t0, HEADER, "Playlist", "plays one after the other", "F8")
        else simple.back_header(u, px, PANEL * s, t0, HEADER, TAB_TITLES[tab] or tab, "Home", function() tab = "simple" end) end
        u:divider(px, PANEL * s, t0 + HEADER * s)

        local top, bottom = t0 + HEADER * s + 1, h
        seen = { top, bottom }
        local before = #u.events
        u.clip = { px, top, px + PANEL * s, bottom }
        local y0 = top + 14 * s
        local off = scroll[tab] or 0
        local fn = PARTS[tab]
        -- A part that fails says so in its place, and the log names the cause: the other parts and the bar
        -- are still drawn (an error here once left the panel and the bar black)
        local ok, y_end = true, y0
        if fn then
            ok, y_end = xpcall(fn, debug.traceback, u, x, cw, y0 - off)
            -- A part opened from Simple (its header "‹ Home"): Done at its end, back to Simple, as ‹ does
            -- (Anton 2026-12-13: a Done at the bottom of every sub-panel with nothing else finishing it)
            if ok and tab ~= "simple" and tab ~= "playlist" and type(y_end) == "number" then
                u:box(x, y_end + 10 * s, cw, 1 * s, 0, C.divider)
                y_end = u:button(x, cw, y_end + 20 * s, "part:done", "Done", function() tab = "simple" end)
            end
            if not ok then
                mp.msg.error("the " .. tostring(tab) .. " part failed: " .. tostring(y_end))
                for i = #u.events, before + 1, -1 do table.remove(u.events, i) end
                u.hits = {}
                y_end = u:caption(x, cw, y0, "This part couldn't be drawn (the log says why)")
            end
        end
        u.clip = nil
        if redraw and final then redraw = false end
        if redraw then
            redraw = false
            for i = #u.events, before + 1, -1 do table.remove(u.events, i) end
            u.hits = {}
            return nil
        end
        -- Scrolled within what there is
        local content = y_end + off - y0 + 24 * s
        local room = bottom - top
        local max = math.max(0, content - room)
        if off > max and not final then
            scroll[tab] = max
            for i = #u.events, before + 1, -1 do table.remove(u.events, i) end
            u.hits = {}
            return nil
        end
        if max > 0 then
            -- The scroll bar: held by its thumb, it follows the mouse; a click beside the thumb brings it there
            local bh = math.max(24 * s, room * room / content)
            local by = top + (room - bh) * off / max
            local lit = u:hovered("scrollbar") or scrolling_bar
            u:box(px + PANEL * s - (lit and 7 or 6) * s, by + 2 * s, (lit and 5 or 3) * s, bh - 4 * s, 2, lit and C.dim or C.line)
            local part, grab = tab, nil
            u:hit(px + PANEL * s - 12 * s, top, 12 * s, room, "scrollbar", {
                drag = function(_, my)
                    if not my then return end
                    if not grab then grab = (my >= by and my < by + bh) and (my - by) or bh / 2 end
                    scrolling_bar = true
                    scroll[part] = math.max(0, math.min(max, (my - grab - top) / math.max(1, room - bh) * max))
                end,
                release = function() scrolling_bar = false end,
                redraw = true,
            })
        end
    end

    -- The list open over it all; closed when what it's for isn't there any more (another tab, the export started)
    local where = u:popover(t0 + 8 * s, h - 8 * s, seen)
    shown_list = u.shown_list
    if not where and popover then set_popover(nil) end
    -- Opening: what's in the panel rises into place and shows, over its background
    if motion.panel and rise then
        local e, done = ui.ease(motion.panel, motion.RISE, mp.get_time())
        if done then motion.panel = nil else ui.move(u.events, rise, #u.events, 0, 40 * s * (1 - e), e) end
    end
    return u
end

-- On screen

local dims = { w = 0, h = 0 }
local function scale()
    return mp.get_property_number("display-hidpi-scale", 1) or 1
end

-- The navigation bar: its own overlay (it's drawn again as the time goes, the panel isn't), below the panel's
local bar_overlay = mp.create_osd_overlay("ass-events")
bar_overlay.z = 9
local bar_hits = {}
-- Over the video (the panel closed), shown until then (mp.get_time()); "never" while the agent's note hides it
local bar_until, bar_never, bar_drawn = 0, false, false
local SHOW_FOR = 1.5
-- The mouse: where it is, whether it's over the bar; the track held (its time, while it's dragged)
local mouse, over_bar = nil, false
local drag_t = nil
-- The time shown as the time left
local remaining = false

-- Below the video, always there, while the panel's open; else over it
local function docked()
    return shown and not bar_never
end

local function bar_shown()
    if bar_never or dims.w <= 0 then return false end
    return docked() or over_bar or drag_t ~= nil or mp.get_time() < bar_until
end

local bar_timer
-- The panel drawn: again while it moves its own scroll (a part bringing a row into view, the scroll past the end
-- clamped), at most a few times, the last drawn as it is. An error outside the parts (they're guarded in draw) is
-- logged and the panel hidden (Tab shows it again), so its margin isn't left there unpainted
function drawn(w, h, s, hovered)
    for i = 1, 4 do
        local ok, u = xpcall(draw, debug.traceback, w, h, s, hovered, i == 4)
        if not ok then
            mp.msg.error("the panel failed to draw, hidden: " .. tostring(u))
            shown = false
            if popover then popover = nil end
            return ui.new(s)
        end
        if u then return u end
    end
    return ui.new(s)
end
local function render_bar()
    local d = dims
    if d.w <= 0 then return end
    local s = scale()
    -- The video above it, not under it, while it's docked
    local margin = docked() and math.min(0.5, bar.HEIGHT * s / d.h) or 0
    if math.abs((mp.get_property_number("video-margin-ratio-bottom") or 0) - margin) > 1e-6 then
        mp.set_property_number("video-margin-ratio-bottom", margin)
    end
    if not bar_shown() then
        bar_hits = {}
        if bar_drawn then bar_overlay:remove(); bar_drawn = false end
        bar_timer:kill()
        scrub.hide()
        return
    end
    local u = ui.new(s)
    u.hover = hover
    local previewed = false
    bar.draw(u, 0, d.w - width(s), d.h, bar.snapshot(), {
        docked = docked(), hover = hover, mouse = over_bar and mouse or nil, dragging = drag_t ~= nil, drag_t = drag_t,
        remaining = remaining, keys = keys, panel = shown and (tab == "playlist" and "playlist" or "adjust") or nil,
        toggle_time = function() remaining = not remaining end,
        seek = function(t, exact)
            drag_t = not exact and t or nil
            mp.commandv("seek", tostring(t), exact and "absolute+exact" or "absolute+keyframes")
        end,
        preview = scrub.available and function(t, mx, x0, x1, top)
            previewed = true
            return scrub.want(t, mx, x0, x1, top, s)
        end or nil,
    })
    if not previewed then scrub.hide() end
    bar_hits = u.hits
    bar_overlay.res_x, bar_overlay.res_y = d.w, d.h
    bar_overlay.data = u:render()
    bar_overlay:update()
    bar_drawn = true
    if not bar_timer:is_enabled() then bar_timer:resume() end
end
-- The time as it plays, and the bar hidden once its time is up
bar_timer = mp.add_periodic_timer(0.1, function()
    -- Paused and docked, nothing moves: what changes is drawn as it changes (the properties observed, a seek done)
    if bar_drawn and docked() and mp.get_property_native("pause") and not over_bar then return end
    render_bar()
end)
bar_timer:kill()

-- Shown for a while (over the video: the mouse moved, a seek)
local function show_bar()
    bar_until = mp.get_time() + SHOW_FOR
    render_bar()
end

-- The right-click menu's Show panel ticked as the panel is (further down)
local menu_tick, menu_shown = nil, nil
local panel_view = nil
local function render()
    if menu_tick and shown ~= menu_shown then menu_shown = shown; menu_tick() end
    local d = mp.get_property_native("osd-dimensions")
    if not d or d.w <= 0 then return end
    dims = d
    local s = scale()
    local u = drawn(d.w, d.h, s, hover)
    hits = u.hits
    overlay.res_x, overlay.res_y = d.w, d.h
    overlay.data = u:render()
    overlay:update()
    -- The video beside it, not under it
    mp.set_property_number("video-margin-ratio-right", d.w > 0 and width(s) / d.w or 0)
    render_bar()
    notify.set_panel_open(shown)
    hints.update()
    trace.tab(shown and tab or "hidden")
    -- What the panel shows, said for the others ("reframe": Advanced 360°, where a flat video's frame is chosen, so
    -- the 360 view outlines the frame; "home", a part's name; "" closed)
    local view = (shown) and (tab == "simple" and simple.top() or tab) or ""
    if view ~= panel_view then
        panel_view = view
        mp.set_property_native("user-data/afp/panel_view", view)
    end
end

local function hit_at(x, y)
    for _, list in ipairs({ bar_hits, hits }) do
        for i = #list, 1, -1 do
            local h = list[i]
            if x >= h.x0 and x < h.x1 and y >= h.y0 and y < h.y1 then return h end
        end
    end
end

-- mpv's own on-screen controller hidden: the bar is in its place (the app has osc=no; an mpv the plugin is put into
-- has it on)
if mp.get_property_native("osc") then
    local opts = mp.get_property_native("script-opts") or {}
    opts["osc-visibility"] = "never"
    mp.set_property_native("script-opts", opts)
end

local update = render
redraw_panel = function() update() end

-- The mouse: clicks and the wheel are the panel's and the bar's while it's over them, the player's elsewhere
local captured = false

local function in_panel(pos)
    return pos ~= nil and pos.hover and shown and pos.x >= dims.w - width(scale())
end

local WHEEL_FRAME = 1 / 60
local wheel_draw, wheel_dirty = nil, false
-- The panel drawn as it scrolls: at once, then the steps within the frame after it together at its end, so the overlay
-- isn't redrawn faster than it shows and they don't queue up behind it
local function scrolled()
    if wheel_draw then
        wheel_dirty = true
    else
        render()
        wheel_dirty = false
        wheel_draw = mp.add_timeout(WHEEL_FRAME, function()
            wheel_draw = nil
            if wheel_dirty then wheel_dirty = false; render() end
        end)
    end
end
local function wheel(dir)
    return function(info)
        if info.event == "up" then return end
        -- The list open closes as the panel scrolls; over the video (the mouse is the panel's while it's open), that's all
        if popover then
            set_popover(nil)
            if not in_panel(mouse) and not over_bar then return render() end
        end
        if over_bar then
            -- Over the bar: a frame on (up, right) or back (down, left), as mpv's wheel seeks forward going up
            mp.command(dir < 0 and "script-binding gyroflow/frame-on" or "script-binding gyroflow/frame-back")
            return
        end
        if dir == 2 or dir == -2 then return end
        local s = scale()
        scroll[tab] = math.max(0, (scroll[tab] or 0) + dir * 48 * s * (info.scale or 1))
        scrolled()
    end
end

-- A trackpad over the panel, pixel by pixel (Anton 2026-12-13: "it moves in jerks, as if my mouse scrolled it in
-- steps"). As WHEEL_* keys a two-finger scroll comes in steps: mpv's macOS input makes each event a tenth of its
-- coarse deltaY and swallows the start of each scroll (its dead zone). The app's mpv can send the trackpad's own
-- scroll instead, in points as the content moves, the momentum after the fingers leave too
-- (--macos-gesture-messages, tools/mpv-patches/0008): on while the mouse is over the panel, said in
-- user-data/afp/panel_scroll for the framing's and the 360 view's gestures (gestures.lua), which leave them on there.
-- A mouse wheel's clicks stay WHEEL_* keys, in their steps; other mpv builds have no such option and scroll by those
local precise = false
local function precise_scroll(on, over_video)
    if on == precise then return end
    precise = on
    mp.set_property_native("user-data/afp/panel_scroll", on)
    if on then
        mp.set_property_native("macos-gesture-messages", true)
    else
        -- Left over the video while framing or a 360 view takes the gestures: theirs, on; else off
        local gs, held = mp.get_property_native("user-data/afp/gestures"), false
        for _, g in pairs(type(gs) == "table" and gs or {}) do if g then held = true end end
        mp.set_property_native("macos-gesture-messages", (over_video and held) and true or false)
    end
end
mp.register_script_message("gesture", function(kind, _, dy)
    if kind ~= "scroll" or not precise or not shown then return end
    if popover then set_popover(nil) end
    dy = tonumber(dy) or 0
    if dy == 0 then return end
    local hidpi = mp.get_property_number("display-hidpi-scale") or 1
    scroll[tab] = math.max(0, (scroll[tab] or 0) - dy * hidpi)
    scrolled()
end)

-- A slider held: its drag(x, y) follows the mouse until the button is let go, then its release(x); drawn again as
-- it moves when it's the panel's own (redraw: the scroll bar)
local dragging, released, drag_redraw = nil, nil, false

local function click(info)
    if info.event == "up" then
        local pos = mp.get_property_native("mouse-pos")
        if released and pos then released(pos.x) end
        local again = drag_redraw
        dragging, released, drag_redraw = nil, nil, false
        if again then render() end
        render_bar()
        return
    end
    if info.event ~= "down" and info.event ~= "press" then return end
    local pos = mp.get_property_native("mouse-pos")
    local h = pos and hit_at(pos.x, pos.y)
    -- A list open: a click off it closes it, and does nothing else
    if popover and not (h and h.popover) then
        set_popover(nil)
        return update()
    end
    if not h then return end
    -- Journal: the click is the button's action
    J.label("panel/" .. tostring(h.id))
    if type(h.cmd) == "table" and h.cmd.drag then
        -- A new press (bar.lua tells a click from a drag by where it was pressed)
        bar.press_x, bar.moved = nil, false
        h.cmd.drag(pos.x, pos.y)
        if info.event == "down" then dragging, released, drag_redraw = h.cmd.drag, h.cmd.release, h.cmd.redraw == true
        elseif h.cmd.release then h.cmd.release(pos.x) end
    elseif type(h.cmd) == "function" then h.cmd() else require('unsaved').run(h.cmd) end
    -- What the plugins change shows on their next publish; render now for what's the panel's own
    update()
end

-- mpv moves the window when it's dragged by the video: not while the mouse is over the panel (a slider would drag
-- the window instead), nor while framing or the 360 view's gestures are on (a drag turns the camera)
local function gestures_hold()
    local gs = mp.get_property_native("user-data/afp/gestures")
    for _, on in pairs(type(gs) == "table" and gs or {}) do if on then return true end end
    return false
end

-- The panel's clicks and wheel, over whatever else has the mouse (forced bindings: the latest wins)
local MOUSE_BINDINGS = { "click", "click-dbl", "wheel-up", "wheel-down", "wheel-right", "wheel-left" }
local function bind_mouse()
    for _, name in ipairs(MOUSE_BINDINGS) do mp.remove_key_binding(name) end
    mp.add_forced_key_binding("MBTN_LEFT", "click", click, { complex = true })
    mp.add_forced_key_binding("MBTN_LEFT_DBL", "click-dbl", function() end)
    mp.add_forced_key_binding("WHEEL_UP", "wheel-up", wheel(-1), { complex = true })
    mp.add_forced_key_binding("WHEEL_DOWN", "wheel-down", wheel(1), { complex = true })
    mp.add_forced_key_binding("WHEEL_RIGHT", "wheel-right", wheel(-2), { complex = true })
    mp.add_forced_key_binding("WHEEL_LEFT", "wheel-left", wheel(2), { complex = true })
end

local function capture(on)
    if on == captured then return end
    captured = on
    if on then
        -- What to give back, said for the framing's and the 360 view's gestures (gestures.lua): turned on from the
        -- panel, they take it as theirs to give back; turned off over it, they hand theirs back here. While they
        -- hold the window still already, they have it
        mp.set_property_native("user-data/afp/panel_captured", true)
        if not gestures_hold() then
            local before = mp.get_property_native("window-dragging")
            if before ~= nil then
                mp.set_property_native("user-data/afp/window_dragging", before)
                mp.set_property_native("window-dragging", false)
            end
        end
        bind_mouse()
    else
        for _, name in ipairs(MOUSE_BINDINGS) do mp.remove_key_binding(name) end
        -- Given back as it was, unless the framing's or the 360 view's gestures hold it (they give it back as they go)
        local before = mp.get_property_native("user-data/afp/window_dragging")
        if before ~= nil and not gestures_hold() then mp.set_property_native("window-dragging", before) end
        pcall(mp.del_property, "user-data/afp/window_dragging")
        mp.set_property_native("user-data/afp/panel_captured", false)
        precise_scroll(false, mouse ~= nil and mouse.hover == true and not in_panel(mouse) and not over_bar)
    end
    -- With the usage trace on: the mouse taken by the panel or given back, and who holds the window still (for a
    -- report of a drag that moved the window, or gestures that stopped)
    if J.trace then
        J.note("panel-mouse", { on = on, dragging = mp.get_property_native("window-dragging"), gestures = gestures_hold(),
                                messages = mp.get_property_native("macos-gesture-messages") })
    end
end
simple_closed = function() capture(false) end

-- The framing's or the 360 view's gestures taken (gestures.lua says so after binding the mouse's buttons and wheel):
-- with the mouse over the panel, its own bound again over theirs, and its trackpad's messages on again (Anton
-- 2026-12-13: right after framing was turned on the panel took no click and no scroll until the mouse had been over
-- the video once, as their bindings, taken later, came first and did nothing beside the video)
mp.observe_property("user-data/afp/gestures", "native", function()
    if not captured then return end
    bind_mouse()
    if precise then mp.set_property_native("macos-gesture-messages", true) end
end)

-- The keys in a list open: Up and Down move along its rows (past the greyed ones), Enter picks the one they're on
local LIST_KEYS = { { "UP", "popover-up" }, { "DOWN", "popover-down" }, { "ENTER", "popover-enter" }, { "KP_ENTER", "popover-kp-enter" } }

local function list_move(dir)
    local l = shown_list
    if not l then return end
    local rows = {}
    for _, r in ipairs(l.rows) do if not r.disabled then rows[#rows + 1] = r end end
    if #rows == 0 then return end
    local at = popover_focus
    if at == nil then at = l.chosen end
    local i
    for k, r in ipairs(rows) do if r.kind == at then i = k end end
    if not i then i = dir > 0 and 0 or #rows + 1 end
    popover_focus = rows[math.max(1, math.min(#rows, i + dir))].kind
    update()
end

local function list_enter()
    local l = shown_list
    local at = popover_focus
    if l and at == nil then at = l.chosen end
    local cmd
    for _, r in ipairs(l and l.rows or {}) do
        if r.kind == at and not r.disabled then cmd = r.cmd end
    end
    J.label("panel/list/" .. tostring(at))
    if type(cmd) == "function" then cmd() elseif cmd then require('unsaved').run(cmd) end
    set_popover(nil)
    update()
end

-- A list over the panel, opened (its id) or closed (nil): Esc closes it, and the mouse is the panel's while it's open,
-- so a click anywhere else closes it; the arrow keys and Enter are the list's
set_popover = function(id)
    if id == popover then return end
    popover, popover_focus = id, nil
    if id then
        mp.add_forced_key_binding("ESC", "popover-esc", function() set_popover(nil); update() end)
        mp.add_forced_key_binding("UP", "popover-up", function() list_move(-1) end, { repeatable = true })
        mp.add_forced_key_binding("DOWN", "popover-down", function() list_move(1) end, { repeatable = true })
        mp.add_forced_key_binding("ENTER", "popover-enter", list_enter)
        mp.add_forced_key_binding("KP_ENTER", "popover-kp-enter", list_enter)
    else
        mp.remove_key_binding("popover-esc")
        for _, k in ipairs(LIST_KEYS) do mp.remove_key_binding(k[2]) end
    end
    capture((in_panel(mouse) or over_bar or popover ~= nil) and true or false)
    precise_scroll(in_panel(mouse), false)
end

mp.observe_property("mouse-pos", "native", function(_, pos)
    if not pos then return end
    mouse = pos
    if dragging then
        dragging(pos.x, pos.y)
        if drag_redraw then return render() end
        return render_bar()
    end
    local s = scale()
    local inside = in_panel(pos)
    local was_over = over_bar
    over_bar = (pos.hover and not inside and not bar_never and pos.y >= dims.h - bar.HEIGHT * s) or false
    if over_bar and not was_over and scrub.available then scrub.warm() end
    capture((inside or over_bar or popover ~= nil) and true or false)
    precise_scroll(inside, pos.hover and not inside and not over_bar)
    -- Over the video, a move shows it; leaving the window hides it
    if pos.hover then bar_until = mp.get_time() + SHOW_FOR else bar_until = 0 end
    local h = (inside or over_bar) and hit_at(pos.x, pos.y) or nil
    local id = h and h.id or nil
    if id ~= hover then
        hover = id
        render()
    elseif over_bar or was_over or not bar_drawn then
        render_bar()
    end
end)

-- The seek bar's picture: afp-scrub's answer; another file, the pictures asked for it forgotten
mp.register_script_message("scrub", function(line)
    if scrub.reply(line) then render_bar() end
end)
mp.register_event("start-file", function() scrub.forget_clip() end)
mp.register_event("shutdown", function() scrub.quit() end)

-- A seek with the keys shows where it went
mp.register_event("seek", function() if not docked() then show_bar() end end)
mp.register_event("playback-restart", function() render_bar() end)

local MENU_CMD = "script-message-to side_panel panel toggle"
local function toggle_shown()
    shown = not shown
    before_welcome = nil
    capture(false)
    update()
end
-- Tab and F8, and the bar's Adjustments and Playlist buttons: each opens its own (the Playlist, or Simple), and closes
-- the panel when it's the one open
local function panel_key(root)
    if shown and ((root == "playlist") == (tab == "playlist")) then
        shown = false
    else
        if not shown then motion.panel = mp.get_time(); motion.tick(motion.RISE) end
        shown = true
        if root == "playlist" then tab = "playlist"; reveal_playlist()
        elseif tab == "playlist" then tab = "simple"; simple.home() end
    end
    before_welcome = nil
    capture(false)
    update()
end
mp.add_key_binding("TAB", "toggle", function() panel_key("adjust") end)
-- show, hide or toggle (toggle when none): the right-click menu's Show panel
mp.register_script_message("panel", function(v)
    if (v == "show" and shown) or (v == "hide" and not shown) then return end
    toggle_shown()
end)

-- The welcome card (no file): the panel away, as it was again once a file starts
mp.observe_property("idle-active", "bool", function(_, idle)
    if idle and not mp.get_property("path") and before_welcome == nil then
        before_welcome = shown
        shown = false
        update()
    end
end)
mp.register_event("start-file", function()
    if before_welcome ~= nil then
        shown, before_welcome = before_welcome, nil
        update()
    end
end)

-- The right-click menu (mpv's own, select.lua fills menu-data from its menu.conf): "Show panel" first, ticked while
-- it shows. Put back each time select.lua sets the menu again
local function menu_item()
    return { title = "Show panel", cmd = MENU_CMD, type = "checkbox", state = shown and { "checked" } or {} }
end
local function menu_with_item(_, data)
    if type(data) ~= "table" or #data == 0 then return end
    local first = data[1]
    local ours = type(first) == "table" and first.cmd == MENU_CMD
    if ours and ((type(first.state) == "table" and first.state[1] == "checked") == shown) then return end
    if ours then data[1] = menu_item() else table.insert(data, 1, menu_item()); table.insert(data, 2, { type = "separator" }) end
    mp.set_property_native("menu-data", data)
end
mp.observe_property("menu-data", "native", menu_with_item)
menu_tick = function() menu_with_item(nil, mp.get_property_native("menu-data")) end

-- The A–B part's ends at the frame on screen (with the GPU denoise, time-pos is a few frames ahead of it); [ and ] too
-- (Export's "Keys: [ and ]", in place of mpv's speed keys; an input.conf of the user's still has them first)
local function mark_part(e)
    local t = tl.shown_time(mp.get_property_number("time-pos"), mp.get_property_native("user-data/gyroflow/gpu_delay"))
    if t then mp.set_property_number("ab-loop-" .. e, t) end
end
for _, e in ipairs({ "a", "b" }) do
    mp.register_script_message("part-" .. e, function() mark_part(e) end)
end
mp.add_key_binding("[", "part-a-key", function() mark_part("a") end)
mp.add_key_binding("]", "part-b-key", function() mark_part("b") end)

mp.register_script_message("tab", function(name)
    if SHOWN_PARTS[name] then tab, shown = name, true; reveal_playlist(); update() end
end)

-- Simple's views, for the rigs and the tour: "view home|clip", "row <aspect>|none", "input open|closed"
mp.register_script_message("simple", function(what, arg)
    tab, shown = "simple", true
    -- (view a/b: b opened over a, as photo/photo-quality)
    if what == "view" then simple.home(); for name in (arg or ""):gmatch("[^/]+") do if name ~= "home" then simple.go(name) end end
    elseif what == "row" then simple.open_row = arg ~= "none" and arg or nil
    elseif what == "input" then simple.input_open = arg == "open"
    elseif what == "look" then require('simpleadv').set_look(arg == "open") end
    update()
end)

mp.register_script_message("popover", function(id)
    set_popover((id or "") ~= "" and id or nil)
    update()
end)

-- In place of mpv's playlist as text
mp.add_key_binding("F8", "playlist", function() panel_key("playlist") end)

-- The bar hidden (never) while the agent's note is written, and back (auto)
mp.register_script_message("bar", function(v)
    bar_never = v == "never"
    if bar_never then over_bar = false; capture(false) end
    update()
end)

-- What it draws, as an .ass file, at a window size given; the bar too, and what the mouse would show over it at x, y
-- with hover the id there ("bar:track", "bar:mark", "pl:3"); with a picture's size (preview "<w>x<h>", pixels) the
-- frame of the seek bar's picture too, and where the picture goes as a comment: "; preview <x> <y> <w> <h> <time>"
mp.register_script_message("dump", function(path, w, h, s, mx, my, hovered, preview)
    read_keys()
    w, h, s = tonumber(w), tonumber(h), tonumber(s) or 1
    local u = drawn(w, h, s, hovered)
    local pic = nil
    if not bar_never then
        local b = ui.new(s)
        b.hover = hovered
        local pw, ph = tostring(preview or ""):match("^(%d+)x(%d+)$")
        bar.draw(b, 0, w - width(s), h, bar.snapshot(), { docked = docked(), hover = hovered, keys = keys,
                 panel = shown and (tab == "playlist" and "playlist" or "adjust") or nil,
                 mouse = mx and { x = tonumber(mx), y = tonumber(my) } or nil, remaining = remaining,
                 preview = pw and function(t, px, x0, x1, top)
                     local x, y = require('scrub').place(px, tonumber(pw), tonumber(ph), x0, x1, top, s)
                     pic = { x = x, y = y, w = tonumber(pw), h = tonumber(ph), t = t }
                     return pic
                 end or nil })
        for _, e in ipairs(u.events) do b.events[#b.events + 1] = e end
        u = b
    end
    -- The cards and the dialog over them (notify.lua), as they are now
    local t0 = (platform == "darwin" and not mp.get_property_native("fullscreen") and mp.get_property_native("border") ~= false) and TITLE_BAR * s or 0
    local area = { x0 = 0, y0 = t0, x1 = w - width(s), y1 = h - (docked() and bar.HEIGHT * s or 0), s = s }
    -- The welcome card under them, when it shows (welcome.lua)
    if package.loaded.welcome.shown() then
        for _, e in ipairs(package.loaded.welcome.draw(w, h, area).events) do u.events[#u.events + 1] = e end
    end
    -- The tour's card, when it runs (tour.lua)
    if package.loaded.tour.active() then
        for _, e in ipairs(package.loaded.tour.draw(w, h, area).events) do u.events[#u.events + 1] = e end
    end
    for _, e in ipairs(notify.draw(w, h, area).events) do u.events[#u.events + 1] = e end
    local f = io.open(path, "w")
    if not f then return mp.msg.error("can't write " .. path) end
    f:write("[Script Info]\nScriptType: v4.00+\nPlayResX: " .. w .. "\nPlayResY: " .. h .. "\nScaledBorderAndShadow: yes\n\n")
    f:write("[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n")
    f:write("Style: Default," .. ui.FONT .. ",20,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,7,0,0,0,1\n\n")
    f:write("[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n")
    for line in u:render():gmatch("[^\n]+") do
        f:write("Dialogue: 0,0:00:00.00,9:00:00.00,Default,,0,0,0,," .. line .. "\n")
    end
    if pic then f:write(string.format("; preview %d %d %d %d %.3f\n", pic.x, pic.y, pic.w, pic.h, pic.t)) end
    f:close()
    mp.msg.info("wrote " .. path)
end)

-- What it shows comes from the plugins' state and the player's
for _, prop in ipairs({ "user-data/dlogm", "user-data/uwcolor", "user-data/gyroflow", "user-data/dji_telemetry", "user-data/highlights", "user-data/workspace",
                        "user-data/view360",
                        "user-data/footage_menu", "user-data/agent", "osd-dimensions",
                        "display-hidpi-scale", "border", "path", "pause", "fullscreen", "ontop", "loop-file", "speed",
                        "ab-loop-a", "ab-loop-b", "playlist-pos", "playlist-count", "playlist", "mute", "duration", "aid",
                        "chapter-list" }) do
    mp.observe_property(prop, "native", function() update() end)
end
-- A photo shown: a clip's part chosen gives way to the playlist, and comes back with the next clip
local before_photo = nil
mp.observe_property("user-data/afp/photo", "native", function(_, p)
    if type(p) == "table" then
        if FOR_CLIPS[tab] then before_photo, tab = tab, "playlist" end
    elseif before_photo then
        tab, before_photo = before_photo, nil
    end
    update()
end)

-- Crop mode on (its key, or Save photo's Frame the photo): Save photo shows, its framing open in it, with the photo's
-- own kind, compatibility and quality beside it (Anton 2026-12-13: framing has few settings of its own; no panel of
-- its own, with other names for the export's). Off again: back to the part there was, and out of Save photo if it
-- was opened for this
local crop_on, before_crop = false, nil
local PHOTO_VIEWS = { photo = true, ["photo-quality"] = true }
mp.observe_property("user-data/gyroflow/crop", "native", function(_, c)
    local on = type(c) == "table" and c.active == true
    if on ~= crop_on then
        crop_on = on
        if on then
            local opened = not (tab == "simple" and PHOTO_VIEWS[simple.top()])
            before_crop = { tab = tab, shown = shown, opened = opened }
            tab, shown = "simple", true
            if opened then simple.home(); simple.go("photo") end
        elseif before_crop then
            local was = before_crop
            before_crop = nil
            if was.opened and tab == "simple" and simple.top() == "photo" then simple.back() end
            if tab == "simple" then tab, shown = was.tab, was.shown end
        end
    end
    -- The camera's numbers as it turns
    update()
end)

mp.register_event("file-loaded", function()
    read_keys()
    scroll = {}
    set_popover(nil)
    reveal_playlist()
    update()
end)
-- The highlight that plays now
mp.add_periodic_timer(1, function() if shown and tab == "project" then render() end end)
read_keys()
-- For footage-menu: right click is mpv's own menu while the panel is there
mp.set_property_native("user-data/side_panel/loaded", true)
