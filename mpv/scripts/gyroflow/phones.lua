-- What the player knows of an iPhone's clips by its model (the camera the file's tags name: vs-gyroflow camera_meta.rs,
-- gyroflow-probe's "camera", "Apple iPhone 5s"):
--   steadied: the phone stabilized the video itself. Every iPhone from the 4S on (2011) steadies its back camera's video
--     in the stock Camera app, always on (no switch); the front camera from the XS and XR on (2018). The file doesn't
--     record whether it was on (no tag says stabilization, docs/design/simple-panel.md): a third-party app that turned
--     it off looks the same. Older phones and an older phone's front camera: not steadied;
--   denoise: how much temporal denoise its clips get when nothing is saved for them (Anton 2026-12-15): the iPhone 5 and
--     older (5c too: the 5 inside) "strong", the 5s, 6, 6s (and their Plus, the first SE: a 6s inside) "normal", the 7 and
--     newer "none" (the phone denoises them itself).
-- A model the list doesn't know ("iPhone 18", "iPhone Air") is taken as a new one. Not an iPhone: nil.
--
--   local phones = require 'phones'
--   phones.of("Apple iPhone 5s", "front") -> { model = "iPhone 5s", generation = 5.5, steadied = false, denoise = "normal" }
--   (lens: which of its cameras, camera_meta.rs's "front", "wide", ...; nil while not known: the back camera's then)
local M = {}

-- The models before the numbered ones and between them, by where they stand (the numbered ones are their number;
-- X, XR, XS between the 8 and the 11)
local NAMED = {
    [""] = 1, ["3g"] = 2, ["3gs"] = 3, ["4"] = 4, ["4s"] = 4.5, ["5"] = 5, ["5c"] = 5.2, ["5s"] = 5.5,
    ["6"] = 6, ["6s"] = 6.5, ["se"] = 6.5, ["x"] = 10, ["xr"] = 10.5, ["xs"] = 10.5,
}
-- The SE of 2020 and 2022 (an 8's and an 11's inside, its front camera steadied as the XS's); written "iPhone SE (2nd
-- generation)"
local SE_LATER = 11

-- Where the model stands among iPhones (4.5 the 4S, 10 the X), nil when it isn't an iPhone
function M.generation(camera)
    if type(camera) ~= "string" then return nil end
    local model = camera:gsub("^%s*[Aa]pple%s+", "")
    local rest = model:match("^iPhone(.*)$")
    if not rest then return nil end
    rest = rest:lower():gsub("^%s+", ""):gsub("%s+$", "")
    if rest:find("^se%s*%(") then return SE_LATER end
    -- "6 Plus", "XS Max", "11 Pro Max", "16e": the model's own name, its size left out
    local base = rest:gsub("%s+plus$", ""):gsub("%s+max$", ""):gsub("%s+pro$", ""):gsub("%s+mini$", "")
    if NAMED[base] then return NAMED[base] end
    local n = tonumber(base:match("^(%d+)"))
    if n then return n end
    -- A name the list doesn't have yet: a new one
    return 99
end

function M.of(camera, lens)
    local g = M.generation(camera)
    if not g then return nil end
    local front = lens == "front"
    local steadied = front and g >= 10.5 or (not front and g >= 4.5)
    return {
        model = (camera:gsub("^%s*[Aa]pple%s+", "")),
        generation = g,
        steadied = steadied,
        -- What the panel's Stabilization row says it did: "Not needed · Steadied in the camera (iPhone's own)"
        how = steadied and "iPhone's own" or nil,
        denoise = g <= 5.2 and "strong" or g < 7 and "normal" or "none",
    }
end

return M
