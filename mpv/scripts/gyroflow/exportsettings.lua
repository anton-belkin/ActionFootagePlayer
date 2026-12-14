-- An export's settings (docs/design/export-settings.md): one description for every file the player makes and for the
-- Action Footage Library's Share, whose renders the player makes too (export.lua's export-batch and photo-at). A video:
--   size     original (the default: as the export has always been), 2160, 1080, 720: the short side at most, never
--            enlarged (gyroflow-export --resolution)
--   encode   fast (the default: the encoder's real-time mode, the source's bit rate for the size) or quality (its
--            quality mode, half as much bit rate again) (gyroflow-export --encode)
--   quality  displayed ("Custom", the first: the picture-quality settings this computer plays with, Performance &
--            Quality's, as every export took them so far, each part changed on its own below), quickest (each of them
--            at its lightest), balanced (each at its best but the encoder's real-time mode, at the smallest size that
--            keeps all the picture shows) or highest (each at its best, the clip's own size)
--   Custom's parts (taken only with Custom; the first value of each is as this computer plays):
--   denoise  displayed, off, light, full (a video's temporal denoise)
--   radius   displayed, 0, 3, 7 (a photo cleaned up from the frames on each side of it)
--   edges    displayed, sphere (the trail), smooth (the frame's edge spread out), off (a plain colour)
--   chromatic yes (the colour fringes taken out where the clip says so), no (left as recorded)
-- A photo: size, quality and its parts, the same names; it has no encoder to choose.
-- Each setting's first choice is what was exported before these settings existed: a request without it (the Library's
-- renders as they were made) gets that. Where the player starts is registry.json's default where it has one: Quality
-- Balanced (gyroflow.conf's export_quality, photo_quality; M.START).
-- Plain Lua, no mpv (registry.lua on package.path): tests/exportsettings_test.lua

local M = {}

-- Each setting's choices, in order: { value, label, note }, the first its default; the settings each kind of file has.
-- registry.json's (the workspace plugin's, beside this one), which the Library's Share dialog and its recipe read too
local reg = require 'registry'
M.CHOICES, M.DEFAULT, M.START = {}, {}, {}
for _, s in ipairs(reg.export.settings) do
    M.CHOICES[s.key] = {}
    for _, c in ipairs(s.choices) do table.insert(M.CHOICES[s.key], { c.value, c.label, c.note }) end
    M.DEFAULT[s.key] = s.choices[1].value
    M.START[s.key] = s.default or s.choices[1].value
end
M.KEYS = reg.export.kinds
M.CUSTOM = {}
for _, s in ipairs(reg.export.settings) do if s.custom then M.CUSTOM[s.key] = true end end

local function valid(key, v)
    for _, c in ipairs(M.CHOICES[key] or {}) do if c[1] == v then return true end end
    return false
end

-- The settings of a kind (video, photo) from what's kept (a table, maybe partial or stale): each one valid, else its
-- default
function M.normalize(t, kind)
    local out = {}
    for _, k in ipairs(M.KEYS[kind] or M.KEYS.video) do
        local v = type(t) == "table" and t[k] ~= nil and tostring(t[k]) or nil
        out[k] = (v and valid(k, v)) and v or M.DEFAULT[k]
    end
    return out
end

function M.is_default(t, kind)
    local s = M.normalize(t, kind)
    for k, v in pairs(s) do if v ~= M.DEFAULT[k] then return false end end
    return true
end

-- How much temporal denoise the export takes (apply sets it so in the settings): the clip's transform still says
-- whether; highest takes the full one even where this computer plays it lighter or not at all, quickest none
function M.amount(s, amount)
    if s and (s.quality == "highest" or s.quality == "balanced") then return "full" end
    if s and s.quality == "quickest" then return "off" end
    if s and s.quality == "displayed" and s.denoise and s.denoise ~= "displayed" then return s.denoise end
    return amount
end

-- Balanced's size: the smallest that keeps every line the picture shows. The picture shows short / zoom of the clip's
-- short side (the stabilization's crop: its level's, half of it in the wider view; a photo's framing zooms in
-- further); that rounded to 10, the first size at or above it (never more than the clip's own). Returns the size's
-- value (720, 1080, 2160, original) and the lines shown; nil for a clip of unknown size.
-- Twin: docs/design/export-settings.md's table (tests/exportsettings_test.lua)
local LEVEL_CROP = { weak = 0.10, medium = 0.20, strong = 0.30 }
function M.zoom(st, photo_zoom)
    local z = 1
    st = st or {}
    -- (the settings JSON's: lens stabilized or recorded is stabilizing; a Gyroflow project's own zoom isn't known here,
    -- taken as none)
    local gyroflow = type(st.project) == "string" and st.project:lower():match("%.gyroflow$") ~= nil
    local stab = (st.lens == nil or st.lens == "stabilized" or st.lens == "recorded") and not gyroflow
    local crop = stab and LEVEL_CROP[st.level or "medium"] or nil
    if crop then z = 1 / (1 - (st.wide == true and crop / 2 or crop)) end
    if photo_zoom and photo_zoom > 1 then z = z * photo_zoom end
    return z
end
-- How much a photo's framing zooms in, on top of the stabilization (crop: user-data/gyroflow/crop's shape: frame in
-- shares of the video on screen, camera { zoom } with its margin, or flat { zoom } (a power of 2); aspect: the clip's
-- width over its height): its zoom, over the share of the clip's short side the frame keeps
function M.photo_zoom(crop, aspect)
    if type(crop) ~= "table" or not crop.active then return 1 end
    local f = type(crop.frame) == "table" and crop.frame or { w = 1, h = 1 }
    local a = (type(aspect) == "number" and aspect > 0) and aspect or 16 / 9
    -- The frame's short side, in shares of the video's height (its short side when it's landscape)
    local keep = math.min((f.w or 1) * a, f.h or 1) / math.min(a, 1)
    local z = 1
    if type(crop.camera) == "table" and crop.camera.zoom then z = 1 / (crop.camera.zoom * (crop.margin or 0.8))
    elseif type(crop.flat) == "table" then z = 2 ^ (crop.flat.zoom or 0) end
    return z / math.max(0.01, math.min(1, keep))
end

function M.balanced_size(short, zoom)
    if type(short) ~= "number" or short <= 0 then return nil end
    local lines = math.floor(short / math.max(1, zoom or 1) / 10 + 0.5) * 10
    if lines <= 720 and short > 720 then return "720", lines end
    if lines <= 1080 and short > 1080 then return "1080", lines end
    if lines <= 2160 and short > 2160 then return "2160", lines end
    return "original", lines
end

-- Whether the photo is rendered by gyroflow-export itself, not taken from the frame on screen: at the best qualities,
-- and with Custom's parts set other than as it plays (the frame on screen has those as it plays)
function M.photo_renders(s)
    s = M.normalize(s, "photo")
    if s.quality == "highest" or s.quality == "balanced" then return true end
    if s.quality ~= "displayed" then return false end
    for k in pairs(M.CUSTOM) do
        if s[k] ~= nil and s[k] ~= M.DEFAULT[k] then return true end
    end
    return false
end

-- The radius a photo is cleaned up from at its best (gyroflow-export's still::MAX_RADIUS)
M.PHOTO_RADIUS_MAX = reg.export.photo_radius_max

-- The settings into the settings JSON gyroflow-export takes (settings.lua's, `st`), for a video or a photo: the size
-- and the encoder as its keys, the quality preset as the keys it stands for (each of the picture-quality settings
-- playback has that a file can have; fps and the size rendered on screen aren't: a file has every frame, at its size):
--   quickest  no temporal denoise, edges filled by the frame's edge spread out (not the trail), the water's color
--             fringes left as recorded, bilinear interpolation (both paths), a photo not cleaned up from its neighbours
--   highest   the full temporal denoise where the clip has it, edges by the trail, Lanczos (both paths, at any frame
--             rate: playback takes bicubic above 31 fps), a photo cleaned up from 7 frames each side, rendered by
--             gyroflow-export itself (not the player's frame on screen: the caller leaves out --image)
--   displayed nothing changed: as it plays here
--   balanced  highest's, but the encoder's real-time mode and the size Balanced's (facts.short: the clip's short side,
--             facts.photo_zoom: a photo's framing; the clip's own size where it's unknown)
--   displayed as it plays here, with Custom's parts where they're set
-- Returns the settings used
function M.apply(st, t, kind, facts)
    local s = M.normalize(t, kind)
    -- Size and encoder are Custom's parts too: the presets have their own
    if s.quality == "balanced" then
        local size = M.balanced_size(facts and facts.short, M.zoom(st, facts and facts.photo_zoom))
        s.size, s.encode = size or "original", "fast"
    elseif s.quality == "quickest" then s.size, s.encode = "original", "fast"
    elseif s.quality == "highest" then s.size, s.encode = "original", "quality" end
    if kind == "photo" then s.encode = nil end
    if s.size ~= "original" then st.resolution = s.size end
    if kind ~= "photo" and s.encode == "quality" then st.encode = "quality" end
    if s.quality == "displayed" then
        if s.denoise and s.denoise ~= "displayed" then
            if s.denoise == "off" then st.temporal_denoise = "off"
            elseif st.denoise ~= false then st.temporal_denoise = s.denoise end
        end
        if s.edges and s.edges ~= "displayed" then st.edges = s.edges end
        if s.chromatic == "no" then st.chromatic = false end
        if kind == "photo" and s.radius and s.radius ~= "displayed" then st.still_radius = tonumber(s.radius) end
    elseif s.quality == "quickest" then
        st.temporal_denoise = "off"
        if st.edges == "sphere" then st.edges = "smooth" end
        st.chromatic = false
        st.interpolation, st.engine_interpolation = "bilinear", "bilinear"
        if kind == "photo" then st.still_radius = 0 end
    elseif s.quality == "highest" or s.quality == "balanced" then
        if st.denoise ~= false then st.temporal_denoise = "full" end
        if st.edges == "smooth" then st.edges = "sphere" end
        st.interpolation, st.engine_interpolation = "lanczos", "lanczos"
        -- (a photo denoised only where the clip has its denoise on, as a video is: Anton 2026-12-14, Save photo said
        -- "denoised from 7 frames" with the denoise off, and it was)
        if kind == "photo" then st.still_radius = st.denoise ~= false and M.PHOTO_RADIUS_MAX or 0 end
    end
    return s
end

-- Why a setting can't be had for this export, nil when it can: the 360° exports (the whole sphere, the Flat video along
-- the recording) are their own renderer: the size and the encoding they take, the temporal denoise, the edge fill and
-- the chromatic aberration removal they haven't
local NOT_360 = { denoise = true, edges = true, chromatic = true, radius = true }
function M.unavailable(key, export_kind)
    if NOT_360[key] and (export_kind == "360" or export_kind == "flat") then return "Not for 360° exports" end
    return nil
end

return M
