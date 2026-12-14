-- A clip the camera steadied itself (GoPro HyperSmooth, DJI RockSteady, ...: sources.lua's in_camera) as it starts
-- (docs/design/simple-panel.md, "Stabilization" and "Lens correction"):
--   above water: the camera's own picture. Its stabilization is right there, so it isn't steadied again, and the lens
--     stays as recorded (bundle.lua's filter_lens takes it through the warp still, "plain", where the temporal
--     denoise is on: the denoise comes after the warp);
--   under water behind a flat port: steadied again where there's motion to do it with (HERO12+ with the port's turn,
--     #345), else its lens alone corrected.
-- Decided as it opens and again once the water is known (the camera's telemetry as it plays, the hint's or the panel's
-- answer), for what's saved for the clip neither, and only while what plays is what this decided: a change by hand stays.
-- Not for a Gyroflow project's clip, or one whose motion was measured from the picture (asked for: it's steadied).
--
-- Loaded by main.lua (install), started by play.lua's add_filter (start), checked again by controls.lua's water
-- answer (recheck) and here as the telemetry says in or out of the water.
local mp = require 'mp'
local M = {}
local W, S
-- For the clip playing: its source, what's saved for it, the lens it had before (take's), and what this set
local auto = nil

-- Under water behind a flat port, as far as the player knows now
local function wet(source)
    if S.underwater == "yes" then return true end
    if S.underwater ~= "auto" or not source.water then return false end
    -- A camera that records the water: as its telemetry says, once read (dji-telemetry's water)
    local t = mp.get_property_native("user-data/dji_telemetry")
    return type(t) == "table" and t.water == "in"
end
M.wet = wet

-- What it should play with now: { stab_off, lens_mode } for what's not saved for it
local function wanted(a)
    local w = wet(a.source)
    local r = {}
    if a.source.kind ~= "lens" then
        if not a.saved.view then r.stab_off = not w end
        if not a.saved.lens then r.lens_mode = w and a.lens or "as-recorded" end
    elseif not a.saved.lens then
        r.lens_mode = w and "corrected" or "as-recorded"
    end
    return r
end

-- The clip's source chosen (add_filter, after take and the lens's rule): what it starts with
function M.start(source, saved)
    auto = nil
    if not source or type(source.in_camera) ~= "string" or source.in_camera == "" then return end
    if source.kind == "project" or source.optical then return end
    auto = { source = source, saved = type(saved) == "table" and saved or {}, lens = S.lens_mode, set = {}, hand = {} }
    local r = wanted(auto)
    if r.stab_off ~= nil then S.stab_off = r.stab_off end
    if r.lens_mode then S.lens_mode = r.lens_mode end
    auto.set = r
end

-- The water known or changed: what this set follows it, where nobody changed it since. true when something changed
-- (`refresh`: the warp written again then)
function M.recheck(refresh)
    if not auto or S.current_source ~= auto.source then return false end
    -- Changed by hand since (what plays isn't what this set): the person's from then on
    if auto.set.stab_off ~= nil and S.stab_off ~= auto.set.stab_off then auto.hand.stab_off = true end
    if auto.set.lens_mode and S.lens_mode ~= auto.set.lens_mode then auto.hand.lens_mode = true end
    local r, changed = wanted(auto), false
    if r.stab_off ~= nil and not auto.hand.stab_off and S.stab_off ~= r.stab_off then
        S.stab_off, auto.set.stab_off, changed = r.stab_off, r.stab_off, true
    end
    if r.lens_mode and not auto.hand.lens_mode and S.lens_mode ~= r.lens_mode then
        S.lens_mode, auto.set.lens_mode, changed = r.lens_mode, r.lens_mode, true
    end
    if changed then
        W.opened_now({ "view", "lens" })
        -- (a clip without motion data isn't stabilized again either way: only its lens is said)
        mp.msg.info("steadied in the camera, " .. (wet(auto.source) and "under water" or "above water") .. ": "
                    .. (auto.source.kind == "lens" and "" or "stabilization " .. (S.stab_off and "off" or "on") .. ", ")
                    .. "the lens " .. S.lens_mode)
        if refresh then
            W.settings_changed()
            W.mpv_frame()
            W.publish()
        end
    end
    return changed
end

function M.install(w)
    W, S = w, w.S
    local water = nil
    mp.observe_property("user-data/dji_telemetry", "native", function(_, t)
        local now = type(t) == "table" and t.water or nil
        if now == water then return end
        water = now
        M.recheck(true)
    end)
    mp.register_event("end-file", function() auto = nil end)
end

return M
