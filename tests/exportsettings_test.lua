-- An export's settings (mpv/scripts/gyroflow/exportsettings.lua, docs/design/export-settings.md): the choices, their
-- defaults (what was exported before them), and each one into the settings gyroflow-export takes.
-- From the repository's folder: luajit tests/exportsettings_test.lua

package.path = "mpv/scripts/gyroflow/?.lua;mpv/scripts/workspace/?.lua;" .. package.path
local es = require 'exportsettings'

local failures, checks = 0, 0
local function expect(what, got, want)
    checks = checks + 1
    if got ~= want then
        failures = failures + 1
        print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
end
local function line(args) return " " .. table.concat(args, " ") .. " " end
local function has(args, part) return line(args):find(" " .. part .. " ", 1, true) ~= nil end

-- The choices and the defaults
local values = {}
for k, list in pairs(es.CHOICES) do
    values[k] = {}
    for _, c in ipairs(list) do table.insert(values[k], c[1]) end
end
expect("sizes", table.concat(values.size, ","), "original,2160,1080,720")
expect("encoder modes", table.concat(values.encode, ","), "fast,quality")
expect("quality presets", table.concat(values.quality, ","), "displayed,quickest,balanced,highest")
expect("Custom's parts: as it plays first", table.concat({ values.denoise[1], values.radius[1], values.edges[1], values.chromatic[1] }, ","), "displayed,displayed,displayed,yes")
local d = es.normalize(nil, "video")
expect("default size: as before", d.size, "original")
expect("default encoder: as before", d.encode, "fast")
expect("default quality: as displayed", d.quality, "displayed")
expect("a photo has no encoder", es.normalize({ encode = "quality" }, "photo").encode, nil)
expect("a stale value: its default", es.normalize({ size = "8K", quality = "best" }, "video").size, "original")
expect("…the other kept", es.normalize({ size = "720", quality = "best" }, "video").size, "720")
expect("defaults are default", es.is_default({}, "video"), true)
expect("…a size isn't", es.is_default({ size = "1080" }, "video"), false)
-- Where the player starts: Balanced (registry.json's default); a request without a quality is the render as made before
expect("the player starts at Balanced", es.START.quality, "balanced")
expect("…a request without one is Custom", es.normalize({}, "video").quality, "displayed")
expect("…the other settings start at their first", es.START.size, "original")

-- The defaults change nothing: an export is what it was (exportsettings apply, on the settings JSON gyroflow-export takes)
local base = { curve = "dlogm", edges = "sphere", denoise = true, temporal_denoise = "light", chromatic = true }
local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end
local function line(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. tostring(t[k]) end
    return table.concat(out, " ")
end
local a = copy(base)
es.apply(a, {}, "video")
expect("defaults: nothing changed", line(a), line(base))
es.apply(a, { size = "original", encode = "fast", quality = "displayed" }, "video")
expect("defaults said: nothing changed either", line(a), line(base))
expect("displayed: this computer's denoise amount", es.amount({ quality = "displayed" }, "light"), "light")

-- Size and encoder
a = copy(base)
es.apply(a, { size = "1080", encode = "quality" }, "video")
expect("size", a.resolution, "1080")
expect("encoder", a.encode, "quality")
a = copy(base)
es.apply(a, { size = "720", encode = "quality" }, "photo")
expect("a photo's size", a.resolution, "720")
expect("a photo: no encoder", a.encode, nil)

-- Quickest: each display setting at its lightest
a = copy(base)
a.denoise_strong = true
es.apply(a, { quality = "quickest" }, "video")
expect("quickest: no denoise", a.temporal_denoise, "off")
expect("quickest: edges spread out, not the trail", a.edges, "smooth")
expect("quickest: fringes left", a.chromatic, false)
expect("quickest: bilinear on the GPU path", a.interpolation, "bilinear")
expect("quickest: bilinear on the pipes", a.engine_interpolation, "bilinear")
expect("quickest: no denoise amount", es.amount({ quality = "quickest" }, "full"), "off")
a = { edges = "off" }
es.apply(a, { quality = "quickest" }, "video")
expect("quickest: no fill stays no fill", a.edges, "off")
a = {}
es.apply(a, { quality = "quickest" }, "photo")
expect("quickest photo: not cleaned up", a.still_radius, 0)

-- Highest: each at its best
a = copy(base)
es.apply(a, { quality = "highest" }, "video")
expect("highest: full denoise", a.temporal_denoise, "full")
expect("highest: the trail", a.edges, "sphere")
expect("highest: fringes as the clip says", a.chromatic, true)
expect("highest: Lanczos on the GPU path", a.interpolation, "lanczos")
expect("highest: Lanczos on the pipes", a.engine_interpolation, "lanczos")
expect("highest: full even where this computer has it off", es.amount({ quality = "highest" }, "off"), "full")
a = { edges = "smooth", denoise = false, temporal_denoise = "light" }
es.apply(a, { quality = "highest" }, "video")
expect("highest: smooth becomes the trail", a.edges, "sphere")
expect("highest: no denoise where the clip has none", a.temporal_denoise, "light")
a = {}
es.apply(a, { quality = "highest" }, "photo")
expect("highest photo: 7 frames each side", a.still_radius, 7)

-- What can't be had
expect("360: the Quality's size", es.unavailable("size", "360"), nil)
expect("flat: the Quality's encoding", es.unavailable("encode", "flat"), nil)
expect("360: the Quality itself", es.unavailable("quality", "360"), nil)
expect("360: no temporal denoise (its own renderer)", es.unavailable("denoise", "360") ~= nil, true)
expect("flat: no edge fill", es.unavailable("edges", "flat") ~= nil, true)
expect("360: no chromatic aberration removal", es.unavailable("chromatic", "360") ~= nil, true)
expect("an HDR export: denoise", es.unavailable("denoise", "hdr"), nil)
expect("SDR: all", es.unavailable("encode", "sdr"), nil)

-- Balanced: the smallest size keeping every line the picture shows
expect("balanced: a 4K clip at medium, wider view: 1940 lines: its own", es.balanced_size(2160, es.zoom({ level = "medium", wide = true })), "original")
expect("balanced: 4K clip, strong: 1510 lines", select(2, es.balanced_size(2160, es.zoom({ level = "strong" }))), 1510)
expect("…so 4K's own", es.balanced_size(2160, es.zoom({ level = "strong" })), "original")
expect("balanced: a 5.3K clip (2988), medium: 2390 lines: its own", es.balanced_size(2988, es.zoom({ level = "medium" })), "original")
expect("balanced: a 5.3K clip framed at 2×: 1200 lines → 4K", es.balanced_size(2988, es.zoom({ level = "medium" }, 2)), "2160")
expect("balanced: 1080 clip, framed at 1.6×: 720", es.balanced_size(1080, es.zoom({ lens = "only" }, 1.6)), "720")
expect("balanced: not stabilizing, no zoom", es.zoom({ lens = "only" }), 1)
expect("balanced: a project's zoom isn't known", es.zoom({ project = "/a.gyroflow", level = "strong" }), 1)
expect("balanced: unknown size", es.balanced_size(nil, 1), nil)
a = copy(base)
a.level = "strong"
es.apply(a, { quality = "balanced", encode = "quality" }, "video", { short = 2988 })
expect("balanced: the size", a.resolution, "2160")
expect("balanced: the encoder's real-time mode", a.encode, nil)
expect("balanced: the full denoise", a.temporal_denoise, "full")
a = copy(base)
es.apply(a, { quality = "balanced" }, "video")
expect("balanced, size unknown: the clip's own", a.resolution, nil)
a = {}
es.apply(a, { quality = "balanced" }, "photo", { short = 1080 })
expect("balanced photo: 7 each side", a.still_radius, es.PHOTO_RADIUS_MAX)

expect("photo zoom: not framing", es.photo_zoom({ active = false }, 16 / 9), 1)
expect("photo zoom: framed 1:1 of 16:9, full height, at 100 %", es.photo_zoom({ active = true, frame = { w = 9 / 16, h = 1 }, camera = { zoom = 1.25 }, margin = 0.8 }, 16 / 9), 1)
expect("photo zoom: flat, 2× zoom", es.photo_zoom({ active = true, frame = { w = 1, h = 1 }, flat = { zoom = 1 } }, 16 / 9), 2)
expect("photo zoom: half the height kept", es.photo_zoom({ active = true, frame = { w = 0.5, h = 0.5 }, flat = { zoom = 0 } }, 16 / 9), 2)

-- The presets' own size and encoder: Custom's are taken with Custom only
a = copy(base)
es.apply(a, { quality = "highest", size = "720" }, "video")
expect("highest: the clip's own size", a.resolution, nil)
expect("highest: the encoder's quality mode", a.encode, "quality")
a = copy(base)
es.apply(a, { quality = "quickest", size = "720", encode = "quality" }, "video")
expect("quickest: own size, real-time mode", tostring(a.resolution) .. " " .. tostring(a.encode), "nil nil")

-- Custom's parts: with Custom only
a = copy(base)
es.apply(a, { quality = "displayed", denoise = "full", edges = "smooth", chromatic = "no" }, "video")
expect("custom: denoise", a.temporal_denoise, "full")
expect("custom: edges", a.edges, "smooth")
expect("custom: fringes left", a.chromatic, false)
expect("custom: the amount", es.amount({ quality = "displayed", denoise = "off" }, "light"), "off")
a = copy(base)
es.apply(a, { quality = "highest", denoise = "off", edges = "off" }, "video")
expect("highest: Custom's parts not taken", a.temporal_denoise .. " " .. a.edges, "full sphere")
a = copy(base)
a.denoise = false
es.apply(a, { quality = "displayed", denoise = "full" }, "video")
expect("custom: no denoise where the clip has none", a.temporal_denoise, "light")
a = {}
es.apply(a, { quality = "displayed", radius = "3" }, "photo")
expect("custom photo: 3 each side", a.still_radius, 3)
expect("photo from the screen: as it plays", es.photo_renders({ quality = "displayed" }), false)
expect("photo rendered: a part set", es.photo_renders({ quality = "displayed", radius = "0" }), true)
expect("photo rendered: balanced", es.photo_renders({ quality = "balanced" }), true)
expect("photo from the screen: quickest", es.photo_renders({ quality = "quickest", edges = "off" }), false)

print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
