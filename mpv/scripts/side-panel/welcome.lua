-- The welcome card (docs/design/simple-panel.md, step 6): what the window shows when the player is open with no video
-- (started from the Dock, the Start menu or Launchpad, or a video closed), in place of an empty black window. One card:
--
--   Welcome to Action Footage Player
--   [ Show me on a sample dive ]  [ Open my own clip… ]      two tiles; the second has "drop a clip here" on it
--   Open my camera's clips here   [ Set up ]                 macOS: the app for MP4 videos (setup.sh all), no dialog
--   Camera settings for your next dive  ·  Send feedback
--
-- Drawn in ASS in the panel's colors (ui.lua), on an overlay of its own under the cards (notify.lua). It shows once the
-- player has been idle for SHOW_AFTER seconds (opened from Finder, the video's Apple Event comes a moment after the app
-- starts: no flash of the card then), and goes as a file starts.
--
-- The sample: `sample/<SAMPLE>` beside the plugins (the Mac app's Contents/Resources/sample/, the Windows install's
-- sample\), put there by the packagers when the release has one. Its tile copies it to the user's videos folder
-- (Movies/Action Footage Player on a Mac, Videos\Action Footage Player on Windows: the app's own folder is read-only
-- on a Mac, and the user should see where it is; the tour's last step says so), plays it here and starts the tour
-- (tour.lua). Without the sample, the own-clip tile is the only one.
--
-- Set up: the Mac app's Contents/Resources/setup.sh (`all`: the app for MP4 videos, DJI's LUT, the Quick Actions).
-- Whether it's set already is asked of it (`is-default`) as the card shows. Elsewhere there's no row (the Windows
-- installer sets the app for MP4 videos).
--
-- Script messages (`script-message-to side_panel <message>`):
--   welcome [show|hide]   show or hide it now (the picture rig, the tests)

local mp = require 'mp'
local utils = require 'mp.utils'
local ui = require 'ui'

local M = {}
local C = ui.C
local SHOW_AFTER = 1.2
M.SAMPLE = "Sample dive - Osmo Action 6.mp4"
M.SITE = "https://actionfootageplayer.ch"
M.CAMERA_SETTINGS = M.SITE .. "/divers.html#setup"
local TITLE_BAR = 28

local platform = mp.get_property("platform") or ""
local overlay = mp.create_osd_overlay("ass-events")
overlay.z = 15

local shown = false
local hits = {}
local hover = nil
local captured = false
local timer = nil
-- The setup: nil not asked yet, "asking", "no", "busy", "yes", "failed" (M.setup_note says what went wrong)
M.setup_state = nil
M.setup_note = nil

local function scale() return mp.get_property_number("display-hidpi-scale", 1) or 1 end

-- This plugin's folder's parent's parent: where `sample/` and setup.sh are in the app
local function app_dir()
    local dir = mp.get_script_directory and mp.get_script_directory() or nil
    if not dir then return nil end
    dir = dir:gsub("[/\\]+$", "")
    local parent = dir:match("^(.*)[/\\][^/\\]+$")
    return parent and parent:match("^(.*)[/\\][^/\\]+$") or nil
end

local function exists(path)
    local f = path and io.open(path, "rb")
    if not f then return false end
    f:close()
    return true
end

function M.sample_path()
    local base = app_dir()
    if not base then return nil end
    local path = utils.join_path(utils.join_path(base, "sample"), M.SAMPLE)
    return exists(path) and path or nil
end

-- The Mac app's setup, where there is one
function M.setup_path()
    if platform ~= "darwin" then return nil end
    local base = app_dir()
    local path = base and utils.join_path(base, "setup.sh")
    return exists(path) and path or nil
end

-- Where the sample is copied to: the user's videos folder
function M.videos_dir()
    if platform == "windows" then
        local home = os.getenv("USERPROFILE")
        return home and (home .. "\\Videos\\Action Footage Player") or nil
    end
    local home = os.getenv("HOME")
    if not home then return nil end
    return home .. (platform == "darwin" and "/Movies" or "/Videos") .. "/Action Footage Player"
end

local function run(args)
    return mp.command_native({ name = "subprocess", args = args, playback_only = false, capture_stdout = true, capture_stderr = true })
end
local function run_async(args, done)
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false, capture_stdout = true, capture_stderr = true },
        function(_, r) done(((r and r.stdout or "") .. (r and r.stderr or "")):gsub("%s+$", ""), r and r.status or -1) end)
end

local function size_of(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local n = f:seek("end")
    f:close()
    return n
end

-- The sample copied to the videos folder (unless it's there already, whole): its path there, or nil
function M.copy_sample()
    local from, dir = M.sample_path(), M.videos_dir()
    if not from or not dir then return nil end
    local to = utils.join_path(dir, M.SAMPLE)
    if size_of(to) ~= size_of(from) then
        if platform == "windows" then run({ "cmd", "/c", "mkdir", dir }) else run({ "mkdir", "-p", dir }) end
        local src, dst = io.open(from, "rb"), io.open(to, "wb")
        if not src or not dst then
            if src then src:close() end
            if dst then dst:close() end
            mp.osd_message("Couldn't copy the sample to " .. dir, 5)
            return nil
        end
        while true do
            local chunk = src:read(4 * 1024 * 1024)
            if not chunk then break end
            dst:write(chunk)
        end
        src:close()
        dst:close()
    end
    return to
end

-- A clip loaded from the card. On a Mac the card's empty window goes first and the clip gets a window of its own:
-- its HDR (and the Dolby Vision look's own video layer) only engages cleanly on a window that comes up with the video.
-- Turned on in the empty window, already on screen, the picture blinked between grey and its colours the whole time
-- it played. force-window off while idle closes the window now (mpv keeps it once a file is loading, so
-- finder-launch.lua's start-file is too late for this); files after it each get a window of their own, as there
function M.load(path)
    if platform == "darwin" and mp.get_property_native("idle-active") and mp.get_property_native("force-window") then
        mp.set_property_native("force-window", false)
        mp.add_timeout(0.05, function() mp.commandv("loadfile", path, "replace") end)
    else
        mp.commandv("loadfile", path, "replace")
    end
end

-- The sample tile: copied, played here, the tour started on it (tour.lua, as it loads)
function M.play_sample()
    local path = M.copy_sample()
    if not path then return false end
    local tour = package.loaded.tour
    if tour then tour.arm(path) end
    M.load(path)
    return true
end

-- The own-clip tile: the system's file dialog, the clip picked played here
local function pick_command()
    if platform == "darwin" then
        return { "osascript", "-e", 'POSIX path of (choose file with prompt "Open a clip from your camera" of type {"public.movie", "public.image"})' }
    elseif platform == "windows" then
        return { "powershell", "-NoProfile", "-Command",
                 "Add-Type -AssemblyName System.Windows.Forms; $d = New-Object System.Windows.Forms.OpenFileDialog; "
                 .. "$d.Title = 'Open a clip from your camera'; $d.Filter = 'Videos and photos|*.mp4;*.mov;*.insv;*.lrv;*.360;*.jpg;*.jpeg;*.heic;*.dng|All files|*.*'; "
                 .. "if ($d.ShowDialog() -eq 'OK') { $d.FileName }" }
    end
    return { "zenity", "--file-selection", "--title=Open a clip from your camera" }
end
function M.open_own()
    run_async(pick_command(), function(out, status)
        local path = out:match("[^\r\n]+$")
        if status == 0 and path and path ~= "" then M.load(path) end
    end)
end

local function open_url(url)
    if platform == "darwin" then run({ "open", url })
    elseif platform == "windows" then run({ "rundll32", "url.dll,FileProtocolHandler", url })
    else run({ "xdg-open", url }) end
end
function M.camera_settings() open_url(M.CAMERA_SETTINGS) end
function M.feedback() mp.commandv("script-message", "afp-feedback") end

-- Whether the app opens MP4 videos already (setup.sh is-default), asked once
function M.check_setup(redraw)
    local setup = M.setup_path()
    if not setup or M.setup_state ~= nil then return end
    M.setup_state = "asking"
    run_async({ setup, "is-default" }, function(out)
        if M.setup_state ~= "asking" then return end
        M.setup_state = out:find("yes", 1, true) and "yes" or "no"
        if redraw then redraw() end
    end)
end

-- Set up: setup.sh all. What went wrong, in its own words, under the row
function M.set_up(redraw)
    local setup = M.setup_path()
    if not setup or M.setup_state == "busy" then return end
    M.setup_state, M.setup_note = "busy", nil
    if redraw then redraw() end
    run_async({ setup, "all" }, function(report, status)
        if status ~= 0 or report:find("Couldn't", 1, true) or report:find("Move ActionFootagePlayer", 1, true) then
            M.setup_state = "failed"
            M.setup_note = report:match("[^\n]*Couldn't[^\n]*") or report:match("[^\n]*Move ActionFootagePlayer[^\n]*") or "It couldn't be set up."
        elseif report:find("once you confirm", 1, true) then
            M.setup_state, M.setup_note = "yes", "Confirm it in macOS's dialog."
        else
            M.setup_state = "yes"
        end
        if redraw then redraw() end
    end)
end

-- The Set up row, in the card or the tour's last step: its button's label and whether it can be pressed
function M.setup_button()
    local st = M.setup_state
    if st == "yes" then return "✓ Set", false end
    if st == "busy" then return "Setting up…", false end
    return "Set up", true
end

-- The row "Open my camera's clips here", drawn at y in a box w wide; returns the y under it. id_prefix keeps the
-- card's and the tour's hits apart
function M.draw_setup_row(u, x, w, y, id_prefix, redraw)
    local s = u.s
    local bw = 104 * s
    local lines = ui.wrap("Double-click an MP4 in Finder and it plays in this player. macOS asks you to confirm.", w - bw - 36 * s, 11.5, s)
    local note = M.setup_note and ui.wrap(M.setup_note, w - bw - 36 * s, 11.5, s) or {}
    local h = (34 + 15 * (#lines + #note)) * s
    u:box(x, y, w, h, 10, C.field)
    u:text(x + 12 * s, y + 16 * s, "Open my camera's clips here", { size = 13, bold = true })
    local ly = y + 33 * s
    for _, l in ipairs(lines) do u:text(x + 12 * s, ly, l, { size = 11.5, color = C.dim }); ly = ly + 15 * s end
    for _, l in ipairs(note) do u:text(x + 12 * s, ly, l, { size = 11.5, color = M.setup_state == "failed" and "5A5AE8" or C.label }); ly = ly + 15 * s end
    local label, can = M.setup_button()
    u:button(x + w - 12 * s - bw, bw, y + (h - 28 * s) / 2, id_prefix .. "setup", label, function() M.set_up(redraw) end, { disabled = not can })
    return y + h
end

-- The video's place: beside the panel, above the bar when it's docked, under the title bar (macOS)
local function area(w, h)
    local right = mp.get_property_number("video-margin-ratio-right", 0) or 0
    local bottom = mp.get_property_number("video-margin-ratio-bottom", 0) or 0
    local s = scale()
    local t0 = (platform == "darwin" and not mp.get_property_native("fullscreen") and mp.get_property_native("border") ~= false)
               and TITLE_BAR * s or 0
    return { x0 = 0, y0 = t0, x1 = w * (1 - right), y1 = h * (1 - bottom), s = s }
end

-- A tile: its picture's place (the sample's ▶, or the drop area), then its title and line
local function tile(u, x, y, w, h, id, title, line, cmd, primary, picture)
    local s = u.s
    local hov = u:hovered(id)
    u:box(x, y, w, h, 12, hov and C.hover or C.card, { border = (primary and 2 or 1) * s, border_color = primary and C.accent or C.line })
    local px, py, pw, ph = x + 14 * s, y + 14 * s, w - 28 * s, 54 * s
    if picture == "sample" then
        u:box(px, py, pw, ph, 8, C.field)
        u:shape(string.format("m %s %s l %s %s l %s %s", px + pw / 2 - 8 * s, py + ph / 2 - 11 * s, px + pw / 2 + 12 * s, py + ph / 2,
                              px + pw / 2 - 8 * s, py + ph / 2 + 11 * s), C.accent)
    else
        u:box(px, py, pw, ph, 8, C.panel, { border = 1.5 * s, border_color = C.line })
        u:text(px + pw / 2, py + ph / 2, "drop a clip here", { align = 5, size = 12, color = C.dim })
    end
    u:text(x + 14 * s, py + ph + 18 * s, title, { size = 14, bold = true, color = primary and C.text or C.label })
    local ly = py + ph + 38 * s
    for _, l in ipairs(ui.wrap(line, w - 28 * s, 12, s)) do
        u:text(x + 14 * s, ly, l, { size = 12, color = C.dim })
        ly = ly + 16 * s
    end
    u:hit(x, y, w, h, id, cmd)
end

-- What it draws in a window w by h (area: the video's place, given by the picture rig)
function M.draw(w, h, a)
    a = a or area(w, h)
    local s = a.s
    local u = ui.new(s)
    u.hover = hover
    local vw, vh = a.x1 - a.x0, a.y1 - a.y0
    local cw = math.min(600 * s, vw - 32 * s)
    local p = 24 * s
    local sample = M.sample_path() ~= nil
    local setup = M.setup_path() ~= nil
    local th = 170 * s
    local iw = cw - 2 * p
    local x = a.x0 + (vw - cw) / 2
    -- Its content from y down; returns the card's height
    local function body(u, y)
        u:text(x + p, y + 34 * s, "Welcome to Action Footage Player", { size = 19, bold = true })
        u:text(x + p, y + 60 * s, "Clips from your action camera, in colour, steady and clean, as they play.", { size = 12.5, color = C.dim })
        local yy = y + 84 * s
        local own = { "own", "Open my own clip…", "Straight from the card: copies keep the motion data.", M.open_own, false, "drop" }
        if sample then
            local tw = (iw - 12 * s) / 2
            tile(u, x + p, yy, tw, th, "sample", "Show me on a sample dive",
                 "A few seconds of reef from an Osmo Action 6, made better step by step.", M.play_sample, true, "sample")
            tile(u, x + p + tw + 12 * s, yy, tw, th, own[1], own[2], own[3], own[4], own[5], own[6])
        else
            tile(u, x + p, yy, iw, th, own[1], own[2], own[3], own[4], own[5], own[6])
        end
        yy = yy + th + 14 * s
        if setup then yy = M.draw_setup_row(u, x + p, iw, yy, "welcome:", M.render) + 14 * s end
        local fy = yy + 8 * s
        u:text(x + p, fy, "Camera settings for your next dive", { size = 12, color = u:hovered("camera") and C.text or C.accent })
        u:hit(x + p, fy - 10 * s, ui.text_width("Camera settings for your next dive", 12, s) + 8 * s, 20 * s, "camera", M.camera_settings)
        local fw = ui.text_width("Send feedback", 12, s)
        u:text(x + cw - p, fy, "Send feedback", { size = 12, align = 6, color = u:hovered("feedback") and C.text or C.accent })
        u:hit(x + cw - p - fw - 8 * s, fy - 10 * s, fw + 8 * s, 20 * s, "feedback", M.feedback)
        return fy + 24 * s - y
    end
    -- Measured first, then drawn centred in the video's place over its box
    local ch = body(ui.new(s), 0)
    local y = a.y0 + math.max(16 * s, (vh - ch) / 2)
    u:box(x + 2 * s, y + 4 * s, cw, ch, 16, "000000", { alpha = "80" })
    u:box(x, y, cw, ch, 16, C.panel, { border = 1 * s, border_color = C.line })
    u:hit(x, y, cw, ch, "card", function() end)
    body(u, y)
    return u
end

local function capture(on)
    if on == captured then return end
    captured = on
    if on then
        mp.add_forced_key_binding("MBTN_LEFT", "welcome-click", function(info)
            if info.event ~= "down" and info.event ~= "press" then return end
            local pos = mp.get_property_native("mouse-pos")
            if not pos then return end
            for i = #hits, 1, -1 do
                local t = hits[i]
                if pos.x >= t.x0 and pos.x < t.x1 and pos.y >= t.y0 and pos.y < t.y1 then
                    if type(t.cmd) == "function" then t.cmd() end
                    return
                end
            end
        end, { complex = true })
        mp.add_forced_key_binding("MBTN_LEFT_DBL", "welcome-click-dbl", function() end)
    else
        mp.remove_key_binding("welcome-click")
        mp.remove_key_binding("welcome-click-dbl")
    end
end

local function over(pos)
    if not pos or not pos.hover then return nil end
    for i = #hits, 1, -1 do
        local t = hits[i]
        if pos.x >= t.x0 and pos.x < t.x1 and pos.y >= t.y0 and pos.y < t.y1 then return t end
    end
end

function M.render()
    local d = mp.get_property_native("osd-dimensions")
    if not shown or not d or d.w <= 0 then
        overlay:remove()
        hits = {}
        capture(false)
        return
    end
    local u = M.draw(d.w, d.h)
    hits = u.hits
    overlay.res_x, overlay.res_y = d.w, d.h
    overlay.data = u:render()
    overlay:update()
    capture(over(mp.get_property_native("mouse-pos")) ~= nil)
end

function M.show()
    shown = true
    M.check_setup(M.render)
    M.render()
end

function M.hide()
    if timer then timer:kill(); timer = nil end
    if not shown then return end
    shown = false
    hover = nil
    M.render()
end

function M.shown() return shown end

-- Idle with no file for SHOW_AFTER seconds: shown; a file starting: gone
mp.observe_property("idle-active", "bool", function(_, idle)
    if timer then timer:kill(); timer = nil end
    if idle then
        timer = mp.add_timeout(SHOW_AFTER, function()
            timer = nil
            if mp.get_property_native("idle-active") then M.show() end
        end)
    else
        M.hide()
    end
end)
mp.register_event("start-file", function() M.hide() end)

for _, p in ipairs({ "osd-dimensions", "video-margin-ratio-right", "video-margin-ratio-bottom", "fullscreen", "display-hidpi-scale" }) do
    mp.observe_property(p, "native", function() if shown then M.render() end end)
end
mp.observe_property("mouse-pos", "native", function(_, pos)
    if not shown then return end
    local t = over(pos)
    local h = t and t.id or nil
    if h ~= hover then hover = h; M.render() else capture(t ~= nil) end
end)

mp.register_script_message("welcome", function(what)
    if what == "hide" then M.hide() else M.show() end
end)

return M
