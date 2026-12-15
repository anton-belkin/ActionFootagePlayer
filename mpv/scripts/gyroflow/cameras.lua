-- Answers kept for a camera, on this computer (~~state/afp-cameras.json, docs/reference/files-and-formats.md): for now
-- whether its clips are shot under water behind a flat port ({ "underwater": "yes" | "no" }), asked by the Simple
-- panel (Anton 2026-12-15: "I never shoot the iPhone under water: once said, don't ask again"). A camera is its name as
-- the player shows it ("Apple iPhone 14 Pro", "GoPro HERO7 Black"). A clip's own answer beats it, and so do its folder's
-- and a camera that records the water itself (bundle.lua clip_settings); it beats the player's default.
--
--   local cameras = require('cameras').new({ file = path, parse_json, format_json })
--   cameras.read(name) -> the answers ({} when none), cameras.set(name, key, value) (nil: forgotten) -> ok, err
local M = {}

M.FORMAT = "afp-cameras"
-- What may be answered for a camera, and the values
M.KEYS = { underwater = { yes = true, no = true } }

function M.new(env)
    local c = {}

    local function read_doc()
        local h = env.file and io.open(env.file, "r")
        if not h then return nil end
        local text = h:read("*a")
        h:close()
        local doc = env.parse_json(text or "")
        if type(doc) ~= "table" or doc.format ~= M.FORMAT or type(doc.cameras) ~= "table" then return nil end
        return doc
    end

    function c.read(name)
        local out = {}
        if type(name) ~= "string" or name == "" then return out end
        local doc = read_doc()
        local a = doc and doc.cameras[name]
        if type(a) ~= "table" then return out end
        for k, values in pairs(M.KEYS) do
            if values[a[k]] then out[k] = a[k] end
        end
        return out
    end

    function c.set(name, key, value)
        if type(name) ~= "string" or name == "" then return false, "the camera isn't known" end
        if not M.KEYS[key] or (value ~= nil and not M.KEYS[key][value]) then return false, "not a camera answer: " .. tostring(key) end
        if not env.file then return false, "nowhere to keep it" end
        local doc = read_doc() or { format = M.FORMAT, cameras = {} }
        local a = type(doc.cameras[name]) == "table" and doc.cameras[name] or {}
        a[key] = value
        local any = false
        for k in pairs(M.KEYS) do if a[k] ~= nil then any = true end end
        doc.cameras[name] = any and a or nil
        local json = env.format_json(doc)
        if not json then return false, "couldn't make the file" end
        local tmp = env.file .. ".tmp"
        local h, err = io.open(tmp, "w")
        if not h then return false, err end
        h:write(json, "\n")
        h:close()
        os.remove(env.file)
        local ok, rerr = os.rename(tmp, env.file)
        if not ok then os.remove(tmp); return false, rerr end
        return true
    end

    return c
end

return M
