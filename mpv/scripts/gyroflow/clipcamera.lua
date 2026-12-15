-- The camera of the clip playing, and what follows from it as it opens (Anton's feedback 2026-12-15):
--   * an iPhone (phones.lua): whether the phone steadied the video itself (the Simple panel's Stabilization row says
--     "not needed" then, as for an action camera's own stabilization), and the denoise it gets where nothing is saved
--     for the clip: on and Stronger for the iPhone 5 and older, on for the 5s to the 6s, off from the 7 on;
--   * the answers kept for the camera on this computer (cameras.lua: never under water, say), where neither the clip
--     nor its folder answers and the camera doesn't record the water.
-- The camera is known as the clip opens where gyroflow-probe's plain answer names it (a clip without motion data: every
-- stock iPhone clip, source.camera), else once its lens answer comes (play.lua lens_loaded: S.current_lens.camera), a
-- moment after it starts: what it decides then follows where nothing was changed by hand meanwhile.
--
-- Published in user-data/gyroflow: camera (its name, "" not known yet), camera_answers ({ underwater }), phone
-- ({ model, steadied, denoise } or false). Script message camera-set <key> <value|forget>: an answer kept for the camera.
--
-- Loaded by main.lua (install); start from play.lua's add_filter, lens_known from its lens_loaded, answers from
-- bundle.lua's clip_settings, which says in S.water_by what decided the water: "camera" (this camera's answer),
-- "unanswered" (nobody said: the player's default), nil (the clip, its folder, the camera's telemetry, a project).
local mp = require 'mp'
local utils = require 'mp.utils'
local phones = require 'phones'
local still = require 'still'

local M = {}
local W, S
local store = nil
-- For the clip playing: what this set as it opened or later (denoise, denoise_strong, underwater) and what was saved
local auto = nil

local function name_of(source)
    return source and type(source.camera) == "string" and source.camera ~= "" and source.camera or nil
end

-- The camera's own answers ({} where none, or the camera isn't known), read once per camera (publish asks often)
local read = {}
function M.answers(name)
    if not store or not name then return {} end
    if not read[name] then read[name] = store.read(name) end
    return read[name]
end

-- The phone's denoise taken where nothing is saved for the clip: true when something changed
local function phone_denoise(saved)
    local p = S.phone
    if not p then return false end
    local changed = false
    if type(saved.denoise) ~= "boolean" then
        local on = p.denoise ~= "none"
        if still.switched() ~= on then changed = true end
        still.set(on)
        auto.denoise = on
    end
    if type(saved.denoise_strong) ~= "boolean" then
        local strong = p.denoise == "strong"
        if S.denoise_strong ~= strong then changed = true end
        S.denoise_strong = strong
        auto.denoise_strong = strong
    end
    return changed
end

-- The clip's source chosen (add_filter, after take and clip_settings, before what it opened with is noted)
function M.start(source, saved)
    saved = type(saved) == "table" and saved or {}
    local name = name_of(source)
    S.camera_name = name
    S.phone = phones.of(name)
    auto = { source = source, saved = saved, camera_known = name ~= nil }
    if source and source.kind ~= "project" then phone_denoise(saved) end
end

-- The lens answer came (play.lua lens_loaded: S.current_lens): the camera named, and which of a phone's cameras
function M.lens_known(lens, kind)
    if not auto or S.current_source ~= auto.source or type(lens) ~= "table" then return end
    local name = (lens.camera or ""):gsub("^%s+", "")
    if name == "" then name = S.camera_name end
    local late = not auto.camera_known and name ~= nil
    S.camera_name = name
    S.phone = phones.of(name, kind)
    -- (an older iPhone's front camera: not steadied after all, its stabilization switch as for any other clip)
    local changed = require('steadied').phone_known()
    if late and auto.source.kind ~= "project" then
        -- Not changed by hand since it opened
        local hand = type(S.opened) == "table" and S.opened.denoise ~= nil and still.switched() ~= S.opened.denoise
        if not hand then changed = phone_denoise(auto.saved) or changed end
        if changed then W.opened_now({ "denoise", "denoise_strong" }) end
        local a = M.answers(name).underwater
        if a and S.water_by == "unanswered" and S.underwater ~= a then
            S.underwater = a
            if a ~= "no" then S.underwater_back = a end
            S.water_by = "camera"
            require('steadied').recheck(false)
            changed = true
        end
        auto.camera_known = true
    end
    if changed then
        mp.msg.info("the camera known (" .. name .. "): " .. "denoise " .. (still.switched() and (S.denoise_strong and "strong" or "on") or "off")
                    .. ", the lens " .. (S.underwater == "no" and "above water" or "under water: " .. S.underwater))
        W.dn_sync()
        W.settings_changed()
        W.mpv_frame()
    end
    W.publish()
end

-- camera-set <key> <value|forget>: an answer kept for the camera playing; the clip follows it where nothing else answers
local function camera_set(key, value)
    local name = S.camera_name
    if not name then return mp.osd_message("The camera isn't known yet", 3) end
    local ok, err = store.set(name, key, value ~= "forget" and value or nil)
    read[name] = nil
    if not ok then return mp.osd_message("Couldn't keep it for the camera: " .. tostring(err), 4) end
    if key == "underwater" and auto and (S.water_by == "unanswered" or S.water_by == "camera") and value ~= "forget"
       and S.underwater ~= value then
        S.underwater = value
        if value ~= "no" then S.underwater_back = value end
        S.water_by = "camera"
        if require('steadied').recheck(false) then W.mpv_frame() end
        W.settings_changed()
    end
    W.publish()
end

function M.install(w)
    W, S = w, w.S
    store = require('cameras').new({ file = mp.command_native({ "expand-path", "~~state/afp-cameras.json" }),
                                     parse_json = utils.parse_json, format_json = utils.format_json })
    mp.register_script_message("camera-set", camera_set)
    -- (the next clip's camera not known yet: nothing of this one's said for it meanwhile, the underwater colour reads it)
    mp.register_event("end-file", function()
        auto, S.camera_name, S.phone = nil, nil, nil
        mp.set_property_native("user-data/gyroflow/camera", "")
        mp.set_property_native("user-data/gyroflow/camera_answers", {})
        mp.set_property_native("user-data/gyroflow/phone", false)
    end)
end

return M
