-- The window's size as a clip opens (Anton 2026-12-14: "the window doesn't always fit the panel drawn in it, and on my
-- Retina screen it came out really tiny"). mpv sizes a new window from the video alone: its pixels, at most 85% of
-- the screen (app.conf's autofit-larger), and the side panel then takes its width out of the video's place. Here the
-- window is the video's place at the video's aspect plus the panel beside it, at least as tall as the panel needs,
-- at most 85% of the screen's height and 90% of its width: mpv's geometry, set before the window comes up.
--
-- The screen is known only once a window is on it: its size and scale are kept (~~state/afp-screen) for the next
-- window and the next start. With none kept yet, the window comes up as mpv makes it and is sized as soon as it's on
-- screen. Once a clip's window is up the window is the user's: auto-window-resize off, the clips after it keep the size
-- it was given (the window's aspect is free: app.conf's keepaspect-window=no); a new window (after the welcome card)
-- is sized again. A geometry or autofit of the user's own (an mpv.conf of theirs) is left alone.
--
--   local winsize = require 'winsize'
--   winsize.size(t)          the window's width and height in pixels, or nil: t = { screen_w, screen_h (pixels),
--                            hidpi, video_w, video_h (as displayed), sphere (a 360 clip: its view any shape, 16:9
--                            here), panel (the panel's width in points, 0 hidden) }
--   winsize.install(mp, panel_width)   panel_width(): the panel's width in points as it will show (0 hidden)

local M = {}

-- At most this share of the screen; the panel's height (points: Home's blocks, the bar, the title bar)
M.MAX_W, M.MAX_H, M.PANEL_H = 0.9, 0.85, 760

function M.size(t)
    if not t or not t.screen_w or not t.screen_h or t.screen_w <= 0 or t.screen_h <= 0 then return nil end
    local s = t.hidpi and t.hidpi > 0 and t.hidpi or 1
    local max_w, max_h = M.MAX_W * t.screen_w, M.MAX_H * t.screen_h
    local aspect, natural
    if t.sphere then
        aspect, natural = 16 / 9, max_h
    else
        if not t.video_w or not t.video_h or t.video_w <= 0 or t.video_h <= 0 then return nil end
        -- (the video's own size in points: a pixel of it a point of the screen, as hidpi-window-scale=yes does)
        aspect, natural = t.video_w / t.video_h, t.video_h * s
    end
    local panel = (t.panel or 0) * s
    local h = math.min(natural, max_h)
    local w = h * aspect + panel
    if w > max_w then
        w = max_w
        h = (w - panel) / aspect
    end
    -- Tall enough for the panel (the video letterboxed in its place then)
    if panel > 0 then h = math.max(h, math.min(M.PANEL_H * s, max_h)) end
    return math.floor(w + 0.5), math.floor(h + 0.5)
end

-- The video's size as displayed, from the track mpv picked
local function video_dims(mp)
    local v = mp.get_property_native("current-tracks/video")
    if type(v) ~= "table" then return nil end
    local w, h = tonumber(v["demux-w"]), tonumber(v["demux-h"])
    if not w or not h or w <= 0 or h <= 0 then return nil end
    local par = tonumber(v["demux-par"])
    if par and par > 0 then w = w * par end
    local rot = tonumber(v["demux-rotation"]) or 0
    if rot % 180 == 90 then w, h = h, w end
    return w, h
end

function M.install(mp, panel_width)
    local STATE = mp.command_native({ "expand-path", "~~state/afp-screen" })
    local screen = nil
    do
        local f = STATE and io.open(STATE, "r")
        if f then
            local w, h, s = (f:read("*l") or ""):match("^(%d+) (%d+) ([%d.]+)")
            f:close()
            if w then screen = { w = tonumber(w), h = tonumber(h), hidpi = tonumber(s) } end
        end
    end
    -- The user's own: left alone
    local theirs = (mp.get_property("geometry") or "") ~= "" or (mp.get_property("autofit") or "") ~= ""
    local mine = nil          -- the geometry set here, as a string
    local pending = false     -- the clip loaded before the screen was known: sized once its window is up
    local clip_window = false -- a clip's window up (not the empty one of the welcome card or a Finder start)

    local function want()
        local vw, vh = video_dims(mp)
        local sphere = mp.get_property_native("user-data/gyroflow/spherical") ~= nil
            or mp.get_property_native("user-data/gyroflow/rig360") ~= nil
        if not sphere and not vw then return nil end
        return M.size({ screen_w = screen and screen.w, screen_h = screen and screen.h, hidpi = screen and screen.hidpi,
                        video_w = vw, video_h = vh, sphere = sphere, panel = panel_width() })
    end
    local function apply()
        local w, h = want()
        if not w then return false end
        local g = string.format("%dx%d", w, h)
        if g ~= mine then
            mine = g
            mp.set_property("geometry", g)
        end
        return true
    end

    -- A clip about to get a window of its own (no clip's up: the first, or the first after the welcome card; the empty
    -- window there either goes or takes the clip's size)
    mp.add_hook("on_preloaded", 55, function()
        if theirs or clip_window then return end
        pending = not (screen and apply())
    end)
    -- The screen, kept for the next window; the window up: sized if it couldn't be before, then the user's
    local function seen()
        local w, h = mp.get_property_number("display-width"), mp.get_property_number("display-height")
        local s = mp.get_property_number("display-hidpi-scale")
        if not w or not h or not s or w <= 0 or h <= 0 or s <= 0 then return end
        if not screen or screen.w ~= w or screen.h ~= h or screen.hidpi ~= s then
            screen = { w = w, h = h, hidpi = s }
            local f = STATE and io.open(STATE, "w")
            if f then f:write(string.format("%d %d %g\n", w, h, s)); f:close() end
        end
        if not mp.get_property_native("vo-configured") or mp.get_property_native("idle-active") then
            clip_window = false
            return
        end
        clip_window = true
        if pending and not theirs then
            pending = false
            apply()
        end
        mp.set_property_native("auto-window-resize", false)
    end
    -- (a file's own auto-window-resize, the 360 clips', goes back as it ends, to mpv's yes: no again for the next)
    mp.register_event("file-loaded", function()
        if clip_window then mp.set_property_native("auto-window-resize", false) end
    end)
    for _, p in ipairs({ "display-width", "display-height", "display-hidpi-scale", "vo-configured", "idle-active" }) do
        mp.observe_property(p, "native", seen)
    end
    return { want = want }
end

return M
