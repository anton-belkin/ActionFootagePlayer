-- The Simple panel's quality steps (docs/design/simple-panel.md, "Quality"): Fastest · Fast · Balanced · Best, each a
-- set of this computer's Performance & Quality settings (gyroflow.conf). The step isn't kept on its own: it's read
-- back from those settings, so a change in All settings shows (nil: they match no step). Colour, the lens and the
-- stabilization are on at every step. Pure: no mpv here.
--
--               Fastest     Fast         Balanced (default)                Best
--   render      720p        1080p        the screen, up to 1080p with      the screen
--                                        the temporal denoise
--   denoise     off         off          light (a clip with Stronger:      full
--                                        full's frames, denoise.lua)
--   edges       the frame's edge spread   what was last seen there          the same
--               (never black: Anton 2026-12-10, the cheapest that continues the picture)
--   fringes     left        left         taken out                         taken out

local M = {}

M.ORDER = { "fastest", "fast", "balanced", "best" }
M.LABEL = { fastest = "Fastest", fast = "Fast", balanced = "Balanced", best = "Best" }
M.DEFAULT = "balanced"

local SETS = {
    fastest  = { resolution = "720",     temporal_denoise = "off",   edges = "smooth", chromatic_skip = "yes" },
    fast     = { resolution = "1080",    temporal_denoise = "off",   edges = "smooth", chromatic_skip = "yes" },
    balanced = { resolution = "auto",    temporal_denoise = "light", edges = "sphere", chromatic_skip = "no" },
    best     = { resolution = "display", temporal_denoise = "full",  edges = "sphere", chromatic_skip = "no" },
}
-- In the order they're applied
M.KEYS = { "resolution", "temporal_denoise", "edges", "chromatic_skip" }

-- A step's settings, { { key, value }, ... }
function M.settings(step)
    local set = SETS[step]
    if not set then return nil end
    local out = {}
    for _, k in ipairs(M.KEYS) do
        out[#out + 1] = { k, set[k] }
    end
    return out
end

-- The step the settings are at: { resolution, temporal_denoise, edges, chromatic_skip (bool or "yes"/"no") }; nil
-- when they match none
function M.current(s)
    local skip = s.chromatic_skip
    if type(skip) == "boolean" then skip = skip and "yes" or "no" end
    for _, step in ipairs(M.ORDER) do
        local set, ok = SETS[step], true
        for _, k in ipairs(M.KEYS) do
            local got = (k == "chromatic_skip") and skip or tostring(s[k])
            if got ~= set[k] then ok = false; break end
        end
        if ok then return step end
    end
    return nil
end

-- One step down; nil at Fastest or off the steps
function M.lower(step)
    for i, x in ipairs(M.ORDER) do if x == step then return M.ORDER[i - 1] end end
    return nil
end

-- What a step leaves off, for the Quality row and the Step down card: { "denoise", "colour fringes" }
function M.off(step)
    local set = SETS[step]
    if not set then return {} end
    local out = {}
    if set.temporal_denoise == "off" then out[#out + 1] = "denoise" end
    if set.chromatic_skip == "yes" then out[#out + 1] = "colour fringes" end
    return out
end

-- What going to `step` changes, in a few words: "renders at 1080p, denoise and colour fringes off"
function M.says(step)
    local set = SETS[step]
    if not set then return "" end
    local size = ({ ["720"] = "renders at 720p", ["1080"] = "renders at 1080p", auto = "renders at the screen's size, up to 1080p with denoise",
                    display = "renders at the screen's size" })[set.resolution]
    local off = M.off(step)
    local parts = { size }
    if #off > 0 then parts[#parts + 1] = table.concat(off, " and ") .. " off" end
    if set.edges == "off" then parts[#parts + 1] = "edges in the background colour" end
    return table.concat(parts, ", ")
end

return M
