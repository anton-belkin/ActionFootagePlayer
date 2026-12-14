-- The window's size as a clip opens (mpv/scripts/side-panel/winsize.lua) and the app's window options (mpv/app.conf):
-- the video's place and the panel beside it, at the video's own size in points, never half of it on a Retina screen;
-- the window's aspect free (Anton 2026-12-14)
-- From the repository's folder: luajit tests/winsize_test.lua

package.path = "mpv/scripts/side-panel/?.lua;" .. package.path
local winsize = require 'winsize'

local checks, failures = 0, 0
local function expect(what, got, want)
    checks = checks + 1
    if got ~= want then
        failures = failures + 1
        print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
end

-- The app's options: a pixel of the video a point of the screen, the window any shape, the video's aspect kept
do
    local f = assert(io.open("mpv/app.conf"))
    local conf = f:read("*a")
    f:close()
    local function opt(name) return conf:match("\n" .. name:gsub("%-", "%%-") .. "=([^\n]*)") end
    expect("app.conf: hidpi-window-scale", opt("hidpi-window-scale"), "yes")
    expect("app.conf: keepaspect-window", opt("keepaspect-window"), "no")
    expect("app.conf: keepaspect (the video's) left alone", opt("keepaspect"), nil)
end

-- The sizes. A 14" MacBook Pro: 3024 × 1964 pixels, 2 to a point
local mac = { screen_w = 3024, screen_h = 1964, hidpi = 2 }
local function on(screen, t) for k, v in pairs(screen) do t[k] = v end return t end
do
    -- 4K with the panel: as wide as allowed (90 %), as tall as the panel needs (760 points)
    local w, h = winsize.size(on(mac, { video_w = 3840, video_h = 2160, panel = 292 }))
    expect("4K, panel: 90 % wide", w, 2722)
    expect("4K, panel: the panel's height", h, 1520)
    -- …the video's place beside the panel at least as wide as the video at that height would want, less is letterboxed
    expect("4K, panel: the video's place", w - 584 > 1000 * 2, true)
    -- 1080p: its own size in points (1920 × 1080), not in pixels (960 × 540: "really tiny")
    w, h = winsize.size(on(mac, { video_w = 1920, video_h = 1080, panel = 0 }))
    expect("1080p, no panel: 90 % wide", w, 2722)
    expect("1080p, no panel: not half", h > 1080, true)
    expect("1080p, no panel: the video's aspect", math.abs(w / h - 16 / 9) < 0.01, true)
    -- 720p with the panel: its own height (720 points) raised to the panel's
    w, h = winsize.size(on(mac, { video_w = 1280, video_h = 720, panel = 292 }))
    expect("720p, panel: the panel's height", h, 1520)
    expect("720p, panel: 90 % wide", w, 2722)
    -- Upright: the height the limit, narrow, the panel beside
    w, h = winsize.size(on(mac, { video_w = 1080, video_h = 1920, panel = 292 }))
    expect("upright, panel: 85 % high", h, 1669)
    expect("upright, panel: its width and the panel's", w, math.floor(1669.4 * 1080 / 1920 + 584 + 0.5))
    -- A 360 clip: its view any shape, 16:9 at 85 % high, capped by the width
    w, h = winsize.size(on(mac, { sphere = true, panel = 292 }))
    expect("360, panel: 90 % wide", w, 2722)
    expect("360, panel: the panel's height", h, 1520)
    -- An ordinary screen, one pixel a point: 4K with the panel
    w, h = winsize.size({ screen_w = 1920, screen_h = 1080, hidpi = 1, video_w = 3840, video_h = 2160, panel = 292 })
    expect("1080 screen, 4K, panel: 90 % wide", w, 1728)
    expect("1080 screen, 4K, panel: the video's height, over the panel's", h, 808)
    -- A short screen: the panel's height at most 85 %
    w, h = winsize.size({ screen_w = 1366, screen_h = 768, hidpi = 1, video_w = 1280, video_h = 720, panel = 292 })
    expect("short screen: 85 % high", h, 653)
    -- Nothing known: nothing
    expect("no screen: nothing", winsize.size({ video_w = 1, video_h = 1 }), nil)
    expect("no video: nothing", winsize.size(on(mac, {})), nil)
end

-- Installed: a stand-in for mpv
local function fake(state, props)
    local f = { props = props or {}, observers = {}, hooks = {}, set = {} }
    f.mp = {
        command_native = function(c) if c[1] == "expand-path" then return state end end,
        get_property = function(n) local v = f.props[n]; return v ~= nil and tostring(v) or nil end,
        get_property_native = function(n) return f.props[n] end,
        get_property_number = function(n) return tonumber(f.props[n]) end,
        set_property = function(n, v) f.props[n] = v; f.set[n] = v end,
        set_property_native = function(n, v) f.props[n] = v; f.set[n] = v end,
        observe_property = function(n, _, fn) table.insert(f.observers, { name = n, fn = fn }) end,
        add_hook = function(n, _, fn) f.hooks[n] = fn end,
        register_event = function(n, fn) f.hooks[n] = fn end,
    }
    function f.change(n, v)
        f.props[n] = v
        for _, o in ipairs(f.observers) do if o.name == n then o.fn(n, v) end end
    end
    return f
end
do
    local state = os.tmpname()
    os.remove(state)
    local clip = { ["current-tracks/video"] = { ["demux-w"] = 1920, ["demux-h"] = 1080 }, geometry = "", autofit = "" }
    -- The first start: the screen not known yet; the window comes up as mpv makes it, then is sized
    local f = fake(state, clip)
    winsize.install(f.mp, function() return 292 end)
    f.hooks.on_preloaded()
    expect("first start: no geometry before the window", f.set.geometry, nil)
    f.change("display-width", 3024); f.change("display-height", 1964); f.change("display-hidpi-scale", 2)
    f.change("vo-configured", true)
    expect("first start: sized once up", f.set.geometry, "2722x1520")
    expect("first start: then the user's", f.set["auto-window-resize"], false)
    -- The next start: the screen kept, the window sized before it comes up
    clip.geometry = ""
    f = fake(state, clip)
    winsize.install(f.mp, function() return 292 end)
    f.hooks.on_preloaded()
    expect("next start: sized before the window", f.set.geometry, "2722x1520")
    f.change("vo-configured", true)
    f.change("display-width", 3024); f.change("display-height", 1964); f.change("display-hidpi-scale", 2)
    expect("next start: then the user's", f.set["auto-window-resize"], false)
    -- The next clip in the same window: left as the user made it (a 360 clip's own auto-window-resize gone back to
    -- mpv's yes as it ended: no again)
    f.set.geometry = nil
    f.props["auto-window-resize"] = true
    f.hooks.on_preloaded()
    f.hooks["file-loaded"]()
    expect("next clip: the window left alone", f.set.geometry, nil)
    expect("next clip: no resizing to it", f.props["auto-window-resize"], false)
    -- Back to the welcome card, then a clip: a new window, sized again
    f.change("idle-active", true)
    f.change("vo-configured", false)
    f.props["idle-active"] = false
    f.props["current-tracks/video"] = { ["demux-w"] = 1080, ["demux-h"] = 1920 }
    f.hooks.on_preloaded()
    expect("after the welcome card: sized again", f.set.geometry, "1523x1669")
    -- A geometry of the user's own: left alone
    f = fake(state, { ["current-tracks/video"] = clip["current-tracks/video"], geometry = "50%x50%", autofit = "" })
    winsize.install(f.mp, function() return 292 end)
    f.hooks.on_preloaded()
    expect("the user's geometry: kept", f.set.geometry, nil)
    os.remove(state)
end

print(("winsize_test: %d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
