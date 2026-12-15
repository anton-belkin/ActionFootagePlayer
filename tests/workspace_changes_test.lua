-- The Simple panel's explicit save (docs/design/simple-panel.md, "Saving") in the workspace plugin, over a fake mpv:
-- what plays against what the clip opened with (its saved transform, else the app's defaults) makes a change to save,
-- on any clip the gyroflow plugin plays, the ones with nothing to stabilize them with and no lens profile too (a
-- phone's clip, IMG_0608: its denoise can be switched since #406; Anton 2026-12-14: "there's no Save button!")
-- From the repository's folder: luajit tests/workspace_changes_test.lua

package.path = "mpv/scripts/workspace/?.lua;" .. package.path

local failures, checks = 0, 0
local function expect(what, got, want)
    checks = checks + 1
    if got ~= want then
        failures = failures + 1
        print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
    end
end

local props = {}
local mp = setmetatable({
    get_property_native = function(name, def)
        local v = props[name]
        if v == nil and name:find("^user%-data/gyroflow/") then
            local g = props["user-data/gyroflow"]
            v = type(g) == "table" and g[name:sub(#"user-data/gyroflow/" + 1)] or nil
        end
        if v == nil then return def end
        return v
    end,
    get_property = function(name, def) local v = props[name]; if v == nil or type(v) == "table" then return def end; return tostring(v) end,
    msg = setmetatable({}, { __index = function() return function() end end }),
}, { __index = function() return function() end end })
package.preload.mp = function() return mp end
package.preload["mp.utils"] = function()
    local function fmt(v)
        if type(v) == "table" then
            local keys = {}
            for k in pairs(v) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            local parts = {}
            for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. fmt(v[k]) end
            return "{" .. table.concat(parts, ",") .. "}"
        end
        return tostring(v)
    end
    return { format_json = fmt, parse_json = function() return nil end, join_path = function(a, b) return a .. "/" .. b end,
             split_path = function(p) return p:match("^(.*/)([^/]*)$") end, file_info = function() return nil end }
end

local transform = require 'transform'
local viewsave = require 'viewsave'
local function copy(t) local c = {}; for k, v in pairs(t or {}) do c[k] = v end; return c end
-- The gyroflow plugin's view as the workspace reads it (common.lua's current_view)
local function current_view()
    local g = props["user-data/gyroflow"]
    local v = {}
    for _, k in ipairs(transform.KEYS) do v[k] = g[k] end
    v.lens = g.lens_mode
    return (transform.complete(v, transform.session(mp.get_property_native)))
end
local state = { loaded = true, view_target = "source" }
viewsave.install({ state = state, current_view = current_view, copy = copy, publish = function() end, fs = {}, sidecar = {}, catalog = {} })

-- The app's defaults (gyroflow's user-data/gyroflow/defaults), the denoise on as on a stabilized clip
local DEFAULTS = { projection = "stereographic", aspect = "original", lens = "corrected", view = "normal", level = "medium",
                   horizon_lock = "no", underwater = "auto", denoise = true, chromatic = true, denoise_strong = false, orientation = "as-is" }
local function plays(g)
    local p = { projection = "stereographic", aspect = "original", lens_mode = "corrected", view = "normal", level = "medium",
                horizon_lock = "no", underwater = "auto", denoise = true, chromatic = true, denoise_strong = false, orientation = "as-is",
                defaults = DEFAULTS, session = DEFAULTS }
    for k, v in pairs(g) do p[k] = v end
    props["user-data/gyroflow"] = p
end

-- A stabilized clip: as it opened, nothing to save; the denoise switched off, a change
plays({ available = true, kind = "data", motion = true })
expect("stabilized, as it opened: nothing to save", viewsave.changes(), false)
plays({ available = true, kind = "data", motion = true, denoise = false })
expect("stabilized, the denoise switched off: a change", viewsave.changes(), true)

-- A phone's clip, no motion data and no lens profile (IMG_0608): the gyroflow plugin plays it (kind "lens") but has
-- nothing it could stabilize or correct (available false). It opens with the denoise off (#406)
local PHONE = { available = false, kind = "lens", motion = false }
plays(PHONE)
props["user-data/gyroflow"].denoise = false
props["user-data/gyroflow"].opened = { denoise = false }
expect("no lens, no motion, as it opened: nothing to save", viewsave.changes(), false)
props["user-data/gyroflow"].denoise = true
expect("…the denoise switched on: a change to save", viewsave.changes(), true)
props["user-data/gyroflow"].denoise = false
props["user-data/gyroflow"].view = "off"
expect("…the stabilization switched off: a change to save", viewsave.changes(), true)

-- Saved for the clip: against what's saved
props["user-data/gyroflow"].view = "normal"
props["user-data/gyroflow"].denoise = true
state.saved = current_view()
props["user-data/gyroflow"].denoise = false
expect("…saved with the denoise on, playing off: a change", viewsave.changes(), true)
props["user-data/gyroflow"].denoise = true
expect("…playing as saved: nothing to save", viewsave.changes(), false)
state.saved = nil

-- An old iPhone (an iPhone 4: Anton 2026-12-15): it opens denoised and Stronger, its stabilization off (steadied or
-- not, nothing to stabilize with): as it opened, nothing to save; Stronger switched off, a change
plays({ available = false, kind = "lens", motion = false, view = "off", denoise = true, denoise_strong = true })
props["user-data/gyroflow"].opened = { view = "off", lens = "corrected", denoise = true, denoise_strong = true }
expect("an iPhone 4, as it opened (denoised, Stronger): nothing to save", viewsave.changes(), false)
props["user-data/gyroflow"].denoise_strong = false
expect("…Stronger switched off: a change to save", viewsave.changes(), true)

-- No clip the gyroflow plugin plays (a photo; kind ""): nothing of its transform to save
plays({ available = false, kind = "", denoise = false })
expect("nothing the gyroflow plugin plays: nothing to save", viewsave.changes(), false)

print(("%d checks, %d failed"):format(checks, failures))
if failures > 0 then os.exit(1) end
