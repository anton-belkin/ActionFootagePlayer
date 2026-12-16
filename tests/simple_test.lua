-- The Simple panel's model (mpv/scripts/side-panel/simple.lua) against the cases of docs/design/simple-panel.md, one
-- clip per camera and mode. From the repository's folder: luajit tests/simple_test.lua

package.path = "mpv/scripts/side-panel/?.lua;" .. package.path
local S = require "simple"

local failed, ran = 0, 0
local function check(name, got, want)
    ran = ran + 1
    if got ~= want then
        failed = failed + 1
        print(("FAIL %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
end
local function copy(t, more)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    for k, v in pairs(more or {}) do c[k] = v end
    return c
end
-- The four lamps in order, "color lens stab dn"
local function lamps(f)
    local out = {}
    for _, a in ipairs(S.ASPECTS) do
        local l = S.light(f, a).lamp
        out[#out + 1] = l == "" and "off" or l
    end
    return table.concat(out, " ")
end
local function input(f)
    local items, green = S.input(f)
    return (items[1].bad and "!" or "ok") .. " " .. (items[2].bad and "!" or "ok") .. (green and " green" or " yellow")
end

-- The clips, as the prototype's (https://claude.ai/artifact/U9iEpfoCzaqY4BifrmpTgr)
local A6 = { log = true, curve = true, water = "flat", can_auto = true, lens = true, gyro = true, iso = { max = 1600, at = 9 }, iso_threshold = 800 }
local A6BOX = copy(A6, { water = false, iso = { max = 3200, at = 3 } })
local A6EIS = copy(A6, { lens = false, gyro = false, in_camera = "EIS: RockSteady", iso = { max = 1600, at = 21 }, iso_threshold = 1600 })
local GP12 = { log = true, curve = true, lens = true, gyro = true, turn = true, in_camera = "HyperSmooth", iso = { max = 1600, at = 40 }, iso_threshold = 1600 }
local GP12AB = copy(GP12, { in_camera = "HyperSmooth (AutoBoost)", zoom_varies = true, iso = { max = 800, at = 1 } })
local GP12DIVE = { water = "flat", dive = true, lens = true, gyro = true, turn = true, in_camera = "HyperSmooth", iso = { max = 3200, at = 15 }, iso_threshold = 1600 }
local GP7 = { lens = true, gyro = true, turn = false, in_camera = "HyperSmooth", iso = { max = 800, at = 2 }, iso_threshold = 1600 }
local HERO4 = { lens = true }
local UNKNOWN = { log = true, curve = false }
local DRONE = { log = true, curve = true, water = "air", can_auto = true, gimbal = true, lens = true, iso = { max = 100, at = 0 }, iso_threshold = 800 }
local PROJECT = copy(A6, { project = true })

-- Osmo Action 6 without a housing: everything on and working, nothing asked
check("a6 lamps", lamps(A6), "on on on on off")
check("a6 input", input(A6), "ok ok green")
check("a6 no hint", S.hint(A6), nil)
check("a6 auto offered", S.auto_offered(A6), true)

-- In a housing the depth sensor can't feel the water: Auto offered, still asked, plays as under water
check("a6box asks", S.ask_water(A6BOX), true)
check("a6box auto offered", S.auto_offered(A6BOX), true)
check("a6box hint", S.hint(A6BOX).kind, "water")
check("a6box plays flat", lamps(A6BOX), "on on on on off")
check("a6box water hint shut", S.hint(A6BOX, { water = true }), nil)

-- RockSteady under water: lens and motion lacking; denoise works without motion data (the camera steadied it)
check("a6eis lamps", lamps(A6EIS), "on warn warn on off")
check("a6eis input", input(A6EIS), "! ! yellow")
local h = S.hint(A6EIS)
check("a6eis hint", h.kind, "missing")
-- (its denoise lacks nothing: steadied in the camera, as recorded through a neutral lens, Anton 2026-12-14)
check("a6eis gain lens", h.lines[1], "Steadier and straighter once the player knows the lens: it can find it for you.")
check("a6eis gain motion", h.lines[2], "Steadier once the camera's motion is measured from the picture.")
check("a6eis lens found, measured", lamps(copy(A6EIS, { lens = true, measured = true })), "on on on on off")
-- above water the camera's stabilization is right: nothing to do
check("a6eis air", lamps(copy(A6EIS, { answer = "no" })), "on nn nn on off")
check("a6eis air input", input(copy(A6EIS, { answer = "no" })), "ok ok green")

-- GoPro HERO12 HyperSmooth: asked (no Auto); under water steadied again (#345); in air left to the camera
check("gp12 asks", S.ask_water(GP12), true)
check("gp12 no auto", S.auto_offered(GP12), false)
check("gp12 yes", lamps(copy(GP12, { answer = "yes" })), "on on on on off")
check("gp12 no", lamps(copy(GP12, { answer = "no" })), "on nn nn on off")
check("gp12 stab why", S.light(copy(GP12, { answer = "no" }), "stab").text, "Not needed · Steadied in the camera (HyperSmooth)")

-- AutoBoost: under water the lens changes as it goes, not supported; above water the camera's is kept
local ab = copy(GP12AB, { answer = "yes" })
check("gp12ab yes", lamps(ab), "on warn warn nn off")
check("gp12ab stab text", S.light(ab, "stab").text, "Not working · lens changes as it goes")
check("gp12ab gain", S.hint(ab).lines[1], "Steadier and straighter next dive, with HyperSmooth On instead of AutoBoost.")
check("gp12ab no", lamps(copy(GP12AB, { answer = "no" })), "on nn nn nn off")
check("gp12ab no hint", S.hint(copy(GP12AB, { answer = "no" })), nil)

-- Labs DIVE: the camera straightened and steadied it for water; the colour still wants the underwater correction
check("dive lamps", lamps(GP12DIVE), "on nn nn on off")
check("dive not asked", S.ask_water(GP12DIVE), false)

-- HERO7 HyperSmooth under water: its turn isn't recorded, to be measured (#346)
local g7 = copy(GP7, { answer = "yes" })
check("gp7 lamps", lamps(g7), "on warn on nn off")
check("gp7 input", input(g7), "ok ! yellow")
check("gp7 gain", S.hint(g7).lines[1], "Steadier once the camera's turn is measured.")
check("gp7 measured", lamps(copy(g7, { measured = true })), "on on on nn off")

-- HERO4: no gyro, no ISO
local h4 = copy(HERO4, { answer = "yes" })
check("hero4 lamps", lamps(h4), "on warn on nn off")
check("hero4 dn why", S.light(h4, "dn").text, "Not needed · ISO not in the file")
check("hero4 gain", S.gains(h4, "25 s")[1], "Steadier once the camera's motion is measured from the picture, about 25 s.")

-- An unknown camera that looks like log: pick the curve; lens and motion lacking
local u = copy(UNKNOWN, { answer = "yes" })
check("unknown lamps", lamps(u), "warn warn warn nn off")
check("unknown colour text", S.light(u, "color").text, "Not working · pick the curve")
check("unknown curve picked", S.light(copy(u, { curve = true }), "color").lamp, "on")
check("unknown input", input(u), "! ! yellow")

-- A drone: nothing needed; switching stabilization on asks for the motion, measured it works, "though not needed"
check("drone lamps", lamps(DRONE), "on nn nn nn off")
check("drone not asked", S.ask_water(DRONE), false)
local d = copy(DRONE, { on = { stab = true } })
check("drone stab on", S.light(d, "stab").lamp, "warn")
check("drone stab input", input(d), "ok ! yellow")
check("drone stab measured", S.light(copy(d, { measured = true }), "stab", "Crop · Medium").text, "On, though not needed")
check("doing", S.light(A6, "stab", "Crop · Medium").text, "Crop · Medium")
check("drone stab off again", input(copy(d, { on = { stab = false } })), "ok ok green")

-- Denoise without the stabilization (Anton 2026-12-14: "sometimes the camera is mechanically still; off by default,
-- but not forbidden; the warning that it may not work can stay"): it runs on the picture as recorded, lacking nothing
local noisy = { iso = { max = 3200, at = 4 }, iso_threshold = 800 }
-- the stabilization switched off on a clip with motion data: off as it opens, though the ISO asks for it
local off = copy(A6, copy(noisy, { answer = "yes", on = { stab = false } }))
check("stab off: dn off by default", S.is_on(off, "dn"), false)
check("stab off: dn off said", S.light(off, "dn").text, "Off · as recorded")
-- switched on by hand: it works, with the warning
local on = copy(off, { on = { stab = false, dn = true } })
check("stab off, dn on: works", S.works(on, "dn") and S.active(on, "dn"), true)
check("stab off, dn on: warned", S.light(on, "dn").lamp .. " " .. S.light(on, "dn").text, "warn On · camera must stay still")
check("stab off, dn on: input green", input(copy(on, { answer = "no", water = "air" })), "ok ok green")
-- no motion data and no lens at all (a phone's clip): the same
local phone = copy(noisy, { answer = "no" })
check("no motion, no lens: dn off by default", S.is_on(phone, "dn"), false)
-- (its Stabilization switched off: on, it would ask for the motion itself)
local phone_on = copy(phone, { on = { dn = true, stab = false } })
check("no motion, no lens, dn on: warned", S.light(phone_on, "dn").text, "On · camera must stay still")
check("no motion, no lens, dn on: nothing asked for", input(phone_on), "ok ok green")
check("no motion, no lens, dn on: no hint", S.hint(phone_on), nil)
-- stabilized: on by the ISO, and no warning
check("stabilized: dn on by default", S.is_on(copy(A6, noisy), "dn"), true)
check("stabilized: dn on", S.light(copy(A6, copy(noisy, { on = { dn = true } })), "dn").lamp, "on")
-- steadied by a drone's gimbal or the camera: no warning
check("gimbal, dn on: no warning", S.light(copy(DRONE, copy(noisy, { on = { dn = true } })), "dn").lamp, "on")
check("Fast quality still says so first", S.light(copy(on, { quality = "fast" }), "dn").text, "Off at Fast quality")
-- 360: as before
check("360: as before", S.light(copy(on, { is360 = true }), "dn").text, "Not for 360° clips yet")

-- A Gyroflow project owns the lens and the motion, and the water
check("project lamps", lamps(PROJECT), "on on on on off")
check("project not asked", S.ask_water(copy(PROJECT, { water = false })), false)

-- A non-log clip above water is already in colour; under water it gets the underwater colour
check("plain air colour", S.light(copy(HERO4, { answer = "no" }), "color").lamp, "nn")
check("plain water colour", S.light(h4, "color").lamp, "on")
check("hdr colour", S.need(copy(HERO4, { hdr = true, answer = "yes" }), "color").why, "Recorded in HDR")

-- The folder's answer covers clips the file knows nothing about; the clip's own answer beats it; a file that knows beats both
check("folder answers", S.ask_water(copy(GP12, { folder = "no" })), false)
check("folder no", S.flat(copy(GP12, { folder = "no" })), false)
check("own beats folder", S.flat(copy(GP12, { folder = "no", answer = "yes" })), true)
check("file beats folder", S.flat(copy(A6, { folder = "no" })), true)
check("folder: no water hint", S.hint(copy(GP12, { folder = "yes" })), nil)

-- The switches: off with the player; Denoise off at Fast quality; a switch is never locked
check("master off", S.light(copy(A6, { master = false }), "stab").text, "Off with Enhancements")
check("fast quality", S.light(copy(A6, { quality = "fast" }), "dn").text, "Off at Fast quality")
check("switched off", S.light(copy(A6, { on = { stab = false } }), "stab").text, "Off · as recorded")
check("hint missing shut", S.hint(A6EIS, { missing = true }), nil)
check("hint never", S.hint(A6BOX, nil, { water = true }), nil)
check("no hint with the player off", S.hint(copy(A6EIS, { master = false })), nil)

-- Thresholds: placeholders until measured, lower without the camera's stabilization
check("threshold steadied", S.threshold("GoPro HERO12", true), 1600)
check("threshold unsteadied", S.threshold("GoPro HERO12", false), 800)
check("threshold under water", S.threshold("GoPro HERO12", false, true), 200)
check("threshold under water, steadied", S.threshold("DJI Osmo Action 6", true, true), 200)
-- The sample dive (ISO 236-400, under water): denoise needed
check("sample dive needs denoise", S.need(copy(A6, { iso = { max = 400, at = 12 }, iso_threshold = S.threshold("", false, true) }), "dn").need, true)

-- A drone's curated lens without the rolling shutter's readout (Anton 2026-12-16: Mavic clips skewed on sharp turns once
-- stabilized): Input data incomplete while it's stabilized, nothing to say while the gimbal alone steadies it
local MAVIC = copy(DRONE, { measured = true, no_readout = true })
check("drone without readout, gimbal only", input(MAVIC), "ok ok green")
check("drone without readout, stabilized", input(copy(MAVIC, { on = { stab = true } })), "! ok yellow")
check("drone with its readout, stabilized", input(copy(MAVIC, { no_readout = false, on = { stab = true } })), "ok ok green")
check("drone without readout: the stabilization still works", S.light(copy(MAVIC, { on = { stab = true } }), "stab").lamp, "on")

print(("%d checks, %d failed"):format(ran, failed))
os.exit(failed == 0 and 0 or 1)
