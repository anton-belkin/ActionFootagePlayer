-- The Simple panel's model (docs/design/simple-panel.md): from what the player knows about a clip, whether each of the
-- four aspects (colour, lens correction, stabilization, denoise) is needed, what it lacks, its light and the line under
-- its name; the Input data list; and the hint to show over the video. Pure: no mpv here, the panel gathers the facts.
--
-- The facts, all optional (nil reads as "no"):
--   project      a Gyroflow project beside the clip: it owns the lens and the motion
--   log, curve   recorded in log; the curve is known (a curve the player has, or one the person picked)
--   hdr          recorded in HDR (HLG): the camera's own colour
--   water        what the file itself says: "flat" (under water behind a flat port), "air", "mixed" (goes in and out);
--                nil where it says nothing
--   can_auto     the file could say (Osmo Action 6's depth sensor, even in a housing where it feels no water)
--   answer       the clip's own answer, "yes" or "no"; folder: the folder's answer; camera_answer: the one kept for
--                the camera on this computer (the gyroflow plugin's cameras.lua)
--   plays_flat   unanswered, whether it plays as under water now (nil: as under water, the design's default)
--   dive         GoPro Labs DIVE: the camera corrected the lens and steadied for water
--   gimbal       a drone: steadied by its gimbal
--   lens         a lens profile is known
--   no_readout   it lacks the rolling shutter's readout (a curated lens without one, a drone's: gyroflow-probe --lens
--                "lacks_readout"): fast turns skew while it's stabilized; Measure readout fills it in
--   zoom_varies  the lens changes as it goes (HyperSmooth AutoBoost, RockSteady+): not supported yet
--   in_camera    how the camera steadied it ("HyperSmooth", "EIS: RockSteady", "iPhone's own", ...); "" or nil: it didn't
--   phone_dn     an iPhone's own denoise (phones.lua): "strong", "normal" (an old one: it needs it), "none" (it did it)
--   gyro         the camera recorded its motion
--   turn         the camera recorded how its stabilization turned the picture (GoPro HERO8 and later)
--   measured     the motion was measured from the picture (.afp-motion)
--   iso          { max, at }: the highest ISO seen so far while playing; nil: the file has no ISO
--   iso_threshold the camera's threshold for this mode (threshold())
--   telemetry    the file has telemetry the player shows (depth, height, speed, exposure: dji-telemetry)
--   mode         the clip's colour as recorded, for the Colour row: "SDR", "HDR (HLG)", "D-Log M", ... (nil: not said)
--   on           { color, lens, stab, dn, tele }: the person's own switches, where they set them
--   master       the player's switch (off: as recorded)
--   quality      "fastest" | "fast" | "balanced" | "best"
local M = {}

-- (Lens correction after Stabilization, Anton 2026-12-10: in the tour it's a step of its own, after the shaking's gone)
-- Telemetry last (Anton 2026-12-10): shown over the video, not an improvement; lacking it is never a hint (nothing
-- to do about it), only the row and Input data say so while it's switched on
M.ASPECTS = { "color", "stab", "lens", "dn", "tele" }
M.NAMES = { color = "Colour", lens = "Lens & frame", stab = "Stabilization", dn = "Denoise", tele = "Telemetry" }
local QUALITY = { fastest = "Fastest", fast = "Fast", balanced = "Balanced", best = "Best" }

-- ISO above which a camera's own noise reduction stops coping, by mode: steadied in the camera or not (lower: without
-- its stabilization the camera cleans less), and under water (lowest: the grain shows on the flat blue of open water
-- at almost any ISO; the sample dive, ISO 236-400, is grainy). NOT MEASURED YET: placeholders until each camera is
-- measured (docs/design/simple-panel.md, "Denoise"). The first entry whose pattern the camera's name matches wins
M.ISO_THRESHOLDS = {
    { camera = "", steadied = 1600, unsteadied = 800, water = 200 },
}
function M.threshold(camera, steadied, under_water)
    for _, t in ipairs(M.ISO_THRESHOLDS) do
        if (camera or ""):find(t.camera) then
            if under_water then return t.water end
            return steadied and t.steadied or t.unsteadied
        end
    end
end

-- ---- Under water behind a flat port: "flat" or "air" (air and a dome port bend nothing)
local function file_knows(f) return f.water == "flat" or f.water == "air" or f.water == "mixed" end
-- Auto is offered only where the file itself could say
function M.auto_offered(f) return file_knows(f) or f.can_auto == true end
-- The answer that counts: the clip's own, else what the file knows, else the folder's, else the camera's; nil: nobody
-- said
function M.answer(f)
    if f.answer then return f.answer end
    if file_knows(f) then return f.water == "air" and "no" or "yes" end
    return f.folder or f.camera_answer
end
-- Still to be asked: nobody said, and no project decides it
function M.ask_water(f) return not f.project and M.answer(f) == nil end
-- Unanswered plays as under water: the player is made for divers. plays_flat: what the player actually does with an
-- unanswered clip, where that's known (until the default changes, docs/design/simple-panel.md step 4)
function M.flat(f)
    local a = M.answer(f)
    if a == nil and f.plays_flat ~= nil then return f.plays_flat end
    return a ~= "no"
end

-- ---- The ingredients
local function steadied(f) return f.in_camera ~= nil and f.in_camera ~= "" and not f.gimbal end
-- The motion to steady with: measured from the picture, or the gyro and, where the camera steadied, its turn
local function motion_ready(f) return f.measured or (f.gyro and (not steadied(f) or f.turn)) or false end
M.steadied, M.motion_ready = steadied, motion_ready

-- What an aspect that's on lacks: "lens", "zoom" (the lens changes as it goes), "motion"
function M.missing(f, a)
    local m = {}
    if a == "tele" then
        if not f.telemetry then m[1] = "telemetry" end
        return m
    end
    if f.project or a == "color" then return m end
    -- Denoise lacks nothing: without the stabilization it runs on the picture as recorded ("plain"), lens profile or
    -- not (Anton 2026-12-14); M.light warns where nothing steadies the picture
    if a == "dn" then return m end
    if not f.lens then m[#m + 1] = "lens" end
    if f.zoom_varies then m[#m + 1] = "zoom" end
    if a == "stab" and not motion_ready(f) then m[#m + 1] = "motion" end
    -- A picture the camera steadied has its lens corrected alone (gyroflow/steadied.lua); whether that needs the
    -- port's turn too is still to check on clips (simple-panel.md ⚠)
    return m
end

-- Whether the aspect improves this clip: { need, why }
function M.need(f, a)
    -- A 360° clip: its view and its stabilization always do something; the still frame's denoise isn't for it
    if f.is360 then
        if a == "lens" or a == "stab" then return { need = true } end
        if a == "dn" then return { need = false, why = "Not for 360° clips yet" } end
    end
    local flat = M.flat(f)
    if a == "color" then
        if f.log then return { need = true } end
        if f.hdr then return { need = false, why = "Recorded in HDR" } end
        if flat then return { need = true } end
        return { need = false, why = "Already in colour, above water" }
    elseif a == "lens" then
        if not flat then return { need = false, why = f.gimbal and "Above water: nothing bent" or "No flat port: nothing bent" } end
        if f.dive then return { need = false, why = "Labs DIVE: the camera straightened it" } end
        return { need = true }
    elseif a == "stab" then
        if f.gimbal then return { need = false, why = "Steadied by the drone's gimbal" } end
        if f.dive then return { need = false, why = "Labs DIVE: steadied for water in the camera" } end
        if steadied(f) and not flat then return { need = false, why = "Steadied in the camera (" .. f.in_camera .. ")" } end
        return { need = true }
    end
    if a == "tele" then
        if not f.telemetry then return { need = false, why = "None in this file" } end
        return { need = true }
    end
    -- denoise: an old iPhone always needs it, a newer one cleaned it itself (Anton 2026-12-15); else an ISO over the
    -- camera's threshold, seen while playing
    if f.phone_dn == "strong" or f.phone_dn == "normal" then return { need = true } end
    if f.phone_dn == "none" then return { need = false, why = "The phone denoised it" } end
    if not f.iso then return { need = false, why = "ISO not in the file" } end
    if not f.iso_threshold or f.iso.max < f.iso_threshold then
        return { need = false, why = "ISO up to " .. f.iso.max .. " · bright enough" }
    end
    return { need = true }
end

-- The picture is steady before the denoise: stabilized now, or by the camera, a drone's gimbal, Labs DIVE
function M.steady(f)
    return steadied(f) or f.gimbal == true or f.dive == true or M.active(f, "stab")
end
function M.is_on(f, a)
    local on = f.on and f.on[a]
    if on ~= nil then return on end
    -- Without the stabilization, off unless switched on (Anton 2026-12-14: "off by default, but not forbidden")
    if a == "dn" and not M.steady(f) then return false end
    return M.need(f, a).need
end
function M.works(f, a)
    if a == "color" then return not (f.log and not f.curve) end
    return #M.missing(f, a) == 0
end
local function fast(f) return f.quality == "fast" or f.quality == "fastest" end
function M.active(f, a) return f.master ~= false and M.is_on(f, a) and M.works(f, a) and not (a == "dn" and fast(f)) end
-- An ingredient is called for when an aspect that's on lacks it
function M.wanted(f, what)
    for _, a in ipairs(M.ASPECTS) do
        if M.is_on(f, a) then
            for _, m in ipairs(M.missing(f, a)) do if m == what then return true end end
        end
    end
    return false
end

-- The light and the line under the name: lamp "" off, "nn" not needed, "warn" on but lacking, "lim" off at this
-- quality, "on" improving. doing: what it does when it works ("Crop · Medium")
local LACKS = { lens = "Needs the lens", zoom = "Lens changes as it goes", motion = "Needs motion data", telemetry = "None in this file" }
function M.light(f, a, doing)
    local n, on, miss = M.need(f, a), M.is_on(f, a), M.missing(f, a)
    -- Colour says what the clip is in, whatever the row does (Anton 2026-12-10): "SDR · as recorded"
    local mode = a == "color" and f.mode and (f.mode .. " · ") or ""
    if f.master == false then return { lamp = n.need and "" or "nn", text = mode .. "Off with Enhancements" } end
    if a == "color" and f.mode and not on then return { lamp = n.need and "" or "nn", text = f.mode .. " · as recorded" } end
    if a == "tele" and not on then return { lamp = "", text = f.telemetry and "Off" or "Off · none in this file" } end
    if f.is360 and a == "dn" then return { lamp = "nn", text = "Not for 360° clips yet" } end
    if f.is360 and a == "lens" and not on then return { lamp = "", text = "Off: the sphere unrolled flat" } end
    if not on then return n.need and { lamp = "", text = "Off · as recorded" } or { lamp = "nn", text = "Not needed · " .. n.why } end
    if a == "color" and not M.works(f, a) then return { lamp = "warn", text = "Not working · pick the curve" } end
    -- Short enough for the row: Input data, just above, says what to do
    if #miss > 0 then return { lamp = "warn", text = "Not working · " .. LACKS[miss[1]]:gsub("^%u", string.lower) } end
    if a == "tele" then return { lamp = "on", text = doing or "Shown" } end
    if a == "dn" and fast(f) then return { lamp = "lim", text = "Off at " .. QUALITY[f.quality] .. " quality" } end
    -- On without the stabilization: it works where the camera stayed still (a shaking picture isn't cleaned)
    if a == "dn" and not f.is360 and not M.steady(f) then return { lamp = "warn", text = "On · camera must stay still" } end
    if not n.need then return { lamp = "on", text = "On, though not needed" } end
    return { lamp = "on", text = doing or "On" }
end

-- Input data: always the lens, the motion, then the telemetry, each in its place whether it's fine or lacking.
-- { id, bad, have }; bad items lack something an aspect that's on needs; have: the telemetry is there (none and not
-- asked for: neither, a dash, never yellow). green: nothing is lacking
function M.input(f)
    local lens_bad = M.wanted(f, "zoom") or M.wanted(f, "lens") or (M.wanted(f, "motion") and not f.lens and not steadied(f))
                     or (f.no_readout == true and M.is_on(f, "stab"))
    local items = { { id = "lens", bad = lens_bad or false }, { id = "motion", bad = M.wanted(f, "motion") },
                    { id = "telemetry", bad = M.wanted(f, "telemetry"), have = f.telemetry == true } }
    local green = true
    for _, it in ipairs(items) do if it.bad then green = false end end
    return items, green
end

-- What gets better, said for the hint: straighter (lens), steadier (stabilization), cleaner (denoise)
local GAIN = { lens = "straighter", stab = "steadier", dn = "cleaner" }
function M.gains(f, measure_time)
    local out = {}
    local function who(what)
        local g = {}
        for _, a in ipairs(M.ASPECTS) do
            if M.is_on(f, a) then
                for _, m in ipairs(M.missing(f, a)) do if m == what then g[#g + 1] = GAIN[a] end end
            end
        end
        if #g == 0 then return nil end
        local w = table.concat(g, " and ")
        return w:sub(1, 1):upper() .. w:sub(2)
    end
    local w = who("zoom")
    if w then
        local hs = (f.in_camera or ""):find("HyperSmooth")
        out[#out + 1] = w .. " next dive, with " .. (hs and "HyperSmooth On instead of AutoBoost" or "RockSteady instead of RockSteady+") .. "."
    end
    w = who("lens")
    if w then out[#out + 1] = w .. " once the player knows the lens: it can find it for you." end
    w = who("motion")
    if w then
        local what = (f.gyro and steadied(f) and not f.turn) and "the camera's turn is measured" or "the camera's motion is measured from the picture"
        out[#out + 1] = w .. " once " .. what .. (measure_time and (", about " .. measure_time) or "") .. "."
    end
    return out
end

-- The hint over the video, one at a time: where it was shot first, then what's lacking. shut: { water, missing } the
-- ones closed for this clip; never: the same, for good. nil: none
function M.hint(f, shut, never)
    shut, never = shut or {}, never or {}
    if M.ask_water(f) then
        if shut.water or never.water then return nil end
        return { kind = "water" }
    end
    if f.master == false or shut.missing or never.missing then return nil end
    local lines = M.gains(f)
    if #lines == 0 then return nil end
    return { kind = "missing", lines = lines }
end

return M
