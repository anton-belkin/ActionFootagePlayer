-- A folder's own answers, in .afp-folder.json beside its clips (docs/reference/files-and-formats.md): for now whether
-- its clips were shot under water behind a flat port ({ "underwater": "yes" | "no" }), asked by the Simple panel
-- (docs/design/simple-panel.md). A clip's own answer (its .afp.json's source.underwater) beats the folder's, and a
-- file that records the water itself beats the folder's (gyroflow's bundle.lua clip_settings; vs-gyroflow water.rs
-- folder_refraction for gyroflow-export's Auto). The file travels with the
-- footage, as the clips' own files do; with no answers left it's removed.
--
--   local folder = require('folderfile').new({ parse_json, format_json, parent, join, note })
--   folder.read(clip) -> the answers ({} when none), and folder.set(clip, key, value) (nil: forgotten) -> ok, err
local M = {}

M.NAME = ".afp-folder.json"
M.FORMAT = "afp-folder"
-- What a folder may answer, and the values
M.KEYS = { underwater = { yes = true, no = true } }

function M.new(env)
    local f = {}

    function f.path(clip)
        local dir = clip and env.parent(clip)
        return dir and env.join(dir, M.NAME) or nil
    end

    local function read_doc(file)
        local h = file and io.open(file, "r")
        if not h then return nil end
        local text = h:read("*a")
        h:close()
        local doc = env.parse_json(text or "")
        if type(doc) ~= "table" or doc.format ~= M.FORMAT then return nil end
        return doc
    end

    -- The answers that count: only known keys with known values
    function f.read(clip)
        local doc = read_doc(f.path(clip)) or {}
        local out = {}
        for k, values in pairs(M.KEYS) do
            if values[doc[k]] then out[k] = doc[k] end
        end
        return out
    end

    function f.set(clip, key, value)
        if not M.KEYS[key] or (value ~= nil and not M.KEYS[key][value]) then return false, "not a folder answer: " .. tostring(key) end
        local file = f.path(clip)
        if not file then return false, "no folder" end
        local doc = read_doc(file) or { format = M.FORMAT }
        doc[key] = value
        local any = false
        for k in pairs(M.KEYS) do if doc[k] ~= nil then any = true end end
        if not any then
            os.remove(file)
        else
            local json = env.format_json(doc)
            if not json then return false, "couldn't make the file" end
            local tmp = file .. ".tmp"
            local h, err = io.open(tmp, "w")
            if not h then return false, err end
            h:write(json, "\n")
            h:close()
            os.remove(file)
            local ok, rerr = os.rename(tmp, file)
            if not ok then os.remove(tmp); return false, rerr end
        end
        if env.note then env.note(file) end
        return true
    end

    return f
end

return M
