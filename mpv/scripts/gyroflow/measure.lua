-- Ctrl+m: the clip's motion measured from its picture (vs-gyroflow's gyroflow-optical, Gyroflow's own analysis run by
-- the player: no Gyroflow app, no project), kept in <stem>.afp-motion beside it, and the clip stabilized with it in
-- place, from where it plays, without loading it again (docs/design/optical-without-gyroflow.md,
-- docs/design/measure-while-playing.md). For a clip without motion data the player stabilizes with: none
-- recorded, or the camera's own stabilization on; one stabilized with its gyro too, then played with what's measured
-- (the gyro kept to choose: env.choose). A clip measured before is measured again; one with a Gyroflow project isn't
-- (the project plays).
--
-- How far it is: user-data/gyroflow/measuring, the fraction done (false when nothing is measured), for the side panel,
-- and a card. The measuring goes on while the clip plays; another clip opened meanwhile doesn't stop it.
--
-- Also the lens chosen in the side panel for the clip's whole mode (script messages assign-lens <id>, forget-lens), and
-- the panel's Lens profile picker (side-panel/simplepick.lua), the Library's in the player: lens-dialog (the mode's lenses,
-- gyroflow-optical --lenses, in user-data/gyroflow/lenses), lens-find / lens-estimate / lens-estimate-linear (Estimate as
-- linear: the picture already straight, only its focal length fitted; run on the clip playing, how far
-- in user-data/gyroflow/lens_job, the list read again as lenses are tried), lens-quick (Find stopped at the first lens
-- that fits: gyroflow.conf lens_quick, on by default), lens-use keep <n> | assign <id> | promote (the lens kept for the
-- mode, then the clip measured again where its motion is measured from the picture or it has none), lens-try keep <n> |
-- assign <id> (this clip alone takes it: source.lens in its own file, which wins over its mode's), lens-forget clip|mode;
-- the picker's flow (Anton 2026-12-15): lens-preview keep|assign <n|id> 10|all (played with it, what the clip had kept
-- aside: the next 10 s measured, or the whole clip), lens-apply clip|mode [keep|assign <n|id>], lens-cancel (what was
-- there put back), what's previewed in user-data/gyroflow/lens_preview.
--
-- Measure readout (lens-readout, Anton 2026-12-16): a lens without the rolling shutter's readout (the curated list's, a
-- drone's focal length only: gyroflow-probe --lens "lacks_readout") has it measured on the clip's best stretches, the
-- lens held as it is (gyroflow-optical's batch "measure-readout", how far in user-data/gyroflow/lens_job, kind
-- "readout"), and that lens with it saved for the clip's whole mode; the clip played again with it. Its motion measured
-- from the picture keeps the readout it was measured with: a card offers to measure it again, nothing runs unasked.
--
--   require('measure').setup(env), env: { source = function() -> the plugin's current source, path = clip_path,
--                                         again = play_again, in_place = play_in_place(pos, done),
--                                         notify = mp.notify, options = the plugin's options,
--                                         choose = function(path, "picture") the motion a clip with both plays with }

local mp = require 'mp'
local utils = require 'mp.utils'
local platform = require 'platform'

local M = {}

local OPTICAL = utils.join_path(mp.get_script_directory(), platform.exe("gyroflow-optical"))
local PROBE = utils.join_path(mp.get_script_directory(), platform.exe("gyroflow-probe"))

function M.setup(env)
    local job, again_after = nil, false
    -- The picker's list read again once the measured motion plays (set further down)
    local lenses_again
    local function measuring(v) mp.set_property_native("user-data/gyroflow/measuring", v) end
    measuring(false)

    -- o (optional): range = { start s, length s } (a lens previewed on the next seconds: only they measured), resume =
    -- where it plays from once measured (the stretch's start), done = function(ok) once it ended
    local stop_file, stop_asked = nil, false
    -- The measuring under way stopped (a lens preview cancelled): its done(false) follows
    local function stop()
        if not (job and stop_file) then return false end
        stop_asked = true
        local f = io.open(stop_file, "w")
        if f then f:write("stop") f:close() end
        return true
    end
    local function start(o)
        o = type(o) == "table" and o or {}
        if platform.photo_shown() then return end
        -- One under way: this one after it (a lens tried or used meanwhile: measured with it then, not lost)
        if job then
            again_after = o
            return env.notify({ id = "gyroflow:measure", kind = "info", seconds = 3, title = "Still measuring the motion…", detail = "measured again after it" })
        end
        local path = env.path()
        if not path or path:find("://", 1, true) then return end
        local source = env.source()
        if source and source.kind == "project" then
            return env.notify({ id = "gyroflow:measure", kind = "info", seconds = 4, title = "It has a Gyroflow project",
                                detail = "The project plays: its motion is the project's" })
        end
        -- A clip stabilized with its own gyro measured too: asked for, it then plays with the measured motion, the
        -- gyro kept to go back to (motion-source; Anton 2026-12-14, the choice where a clip has both)
        local had_gyro = source and source.kind == "default" and not source.optical
        local dir = platform.temp_dir()
        local tag = string.format("mpv-measure-%d-%d", utils.getpid(), math.floor(mp.get_time() * 1000))
        local request = utils.join_path(dir, tag .. ".json")
        local status = utils.join_path(dir, tag .. "-status.json")
        local f = io.open(request, "w")
        if not f then return env.notify({ id = "gyroflow:measure", kind = "error", title = "The motion couldn't be measured", detail = "can't write " .. request }) end
        stop_file = utils.join_path(dir, tag .. "-stop")
        f:write(utils.format_json({ clips = { path }, redo = true, status = status, range = o.range, stop = stop_file }))
        f:close()
        local name = path:match("([^/\\]+)$") or path
        local card = function(p)
            env.notify({ id = "gyroflow:measure", kind = "working", title = "Measuring the motion in the picture",
                         detail = name .. (p and string.format(" · %d %%", math.floor(p * 100)) or "") })
        end
        card(nil)
        measuring(0)
        local poll = mp.add_periodic_timer(0.5, function()
            local s = io.open(status, "r")
            if not s then return end
            local st = utils.parse_json(s:read("*a") or "")
            s:close()
            local p = type(st) == "table" and tonumber(st.fraction)
            if p then measuring(p) card(p) end
        end)
        job = mp.command_native_async({ name = "subprocess", args = { OPTICAL, "--batch", request }, capture_stdout = true, capture_stderr = true,
                                        playback_only = false }, function(_, r)
            poll:kill()
            job = nil
            measuring(false)
            if stop_file then os.remove(stop_file) end
            local stopped = stop_asked
            stop_file, stop_asked = nil, false
            -- Asked again meanwhile: measured again now, with what it has now
            if again_after then
                local a = again_after
                again_after = false
                mp.add_timeout(0.1, function() start(a) end)
            end
            local s = io.open(status, "r")
            local st = s and utils.parse_json(s:read("*a") or "") or nil
            if s then s:close() end
            os.remove(request)
            os.remove(status)
            local made = type(st) == "table" and tonumber(st.made) == 1
            if o.done then o.done(made and not stopped) end
            if stopped then return env.notify({ id = "gyroflow:measure", kind = "hide" }) end
            if not made then
                local why = type(st) == "table" and (type(st.failures) == "table" and st.failures[1] and st.failures[1][2]
                    or type(st.left_out) == "table" and st.left_out[1] and st.left_out[1][2] or st.message)
                    or r and (r.stderr or ""):match("([^\n]+)\n?$") or "gyroflow-optical failed"
                return env.notify({ id = "gyroflow:measure", kind = "error", title = "The motion couldn't be measured", detail = tostring(why) })
            end
            -- The motion measured beside the clip (<stem>.afp-motion) noted to the project's catalog, as the player's
            -- other writes are: the Library shows the clip as measured (its probe answer worked out again)
            mp.commandv("script-message-to", "workspace", "catalog-note", (path:gsub("%.[^./\\]+$", "") .. ".afp-motion"))
            if had_gyro and env.choose and not o.range then env.choose(path, "picture") end
            env.notify({ id = "gyroflow:measure", kind = "done", seconds = 4, title = o.range and "Lens previewed on these seconds" or "Motion measured",
                         detail = had_gyro and not o.range and (name .. ": played with it, the gyro kept (Stabilization › Motion data)") or name })
            -- Stabilized with it in place, from where it is (a preview: from its stretch's start), when it's still the clip
            -- playing: not loaded again, no black screen (Anton 2026-12-16). The picker's list read again, as a load does
            if env.path() == path then
                env.in_place(o.resume, function() if lenses_again then lenses_again(path) end end)
            end
        end)
    end

    mp.add_key_binding("Ctrl+m", "measure-motion", function() start() end)

    -- A lens chosen in the side panel's Source for the clip's whole mode (gyroflow-probe --assign-lens, the player's own
    -- lens database), or the one assigned taken away (--forget-lens); the clip played again with what it gives
    local function lens_command(args, done_title)
        local path = env.path()
        if not path or path:find("://", 1, true) then return end
        local name = path:match("([^/\\]+)$") or path
        table.insert(args, 3, path)
        mp.command_native_async({ name = "subprocess", args = args, capture_stdout = true, capture_stderr = true, playback_only = false }, function(_, r)
            local out = r and utils.parse_json((r.stdout or ""):match("[^\n]*") or "") or nil
            if not (r and r.status == 0 and type(out) == "table") then
                return env.notify({ id = "gyroflow:lens", kind = "error", title = "The lens couldn't be kept",
                                    detail = type(out) == "table" and tostring(out.error) or name })
            end
            env.notify({ id = "gyroflow:lens", kind = "done", seconds = 5, title = done_title, detail = tostring(out.mode or name) })
            if env.path() == path then env.again() end
        end)
    end
    mp.register_script_message("assign-lens", function(id)
        if id and id ~= "" then lens_command({ PROBE, "--assign-lens", id }, "Lens kept for this mode") end
    end)
    mp.register_script_message("forget-lens", function()
        lens_command({ PROBE, "--forget-lens" }, "Lens taken away from this mode")
    end)

    -- The lens dialog's
    local o = env.options or {}
    local lens_job = nil
    local function publish(k, v) mp.set_property_native("user-data/gyroflow/" .. k, v) end
    publish("lens_quick", o.lens_quick ~= false)
    local function read_lenses(path)
        mp.command_native_async({ name = "subprocess", args = { OPTICAL, "--lenses", path }, capture_stdout = true, capture_stderr = true, playback_only = false }, function(_, r)
            if env.path() ~= path then return end
            local out = r and utils.parse_json((r.stdout or ""):match("[^\n]*") or "") or nil
            publish("lenses", type(out) == "table" and out or { error = "its lenses couldn't be read" })
        end)
    end
    -- The clip the picker shows the lenses of: read again each time it plays again (a lens previewed, applied, put back),
    -- the list left as it was meanwhile; another clip: none until asked
    local dialog_path = nil
    local preview = nil
    local cancel_preview
    lenses_again = function(path) if path == dialog_path and env.path() == path then read_lenses(path) end end
    mp.register_event("file-loaded", function()
        local path = env.path()
        -- A clip left with a lens previewed on it: put back as it was (Anton 2026-12-15: Cancel is what's applied)
        if preview and preview.path ~= path then cancel_preview(false) end
        if path and path == dialog_path then read_lenses(path) else dialog_path = nil; publish("lenses", false) end
        if not lens_job then publish("lens_job", false) end
    end)
    mp.register_script_message("lens-dialog", function()
        local path = env.path()
        if not path or path:find("://", 1, true) then return end
        if path ~= dialog_path then publish("lenses", false) end
        dialog_path = path
        read_lenses(path)
    end)
    mp.register_script_message("lens-quick", function()
        o.lens_quick = not (o.lens_quick ~= false)
        publish("lens_quick", o.lens_quick)
        platform.save_options("gyroflow", { { "lens_quick", o.lens_quick and "yes" or "no" } })
    end)
    -- Measure readout done: the lens with its readout saved for the mode, the clip played again with it (its lens read
    -- again); a clip whose motion is measured from the picture has it measured again only when asked (the card)
    local function readout_measured(path, res, err)
        if err then
            return env.notify({ id = "gyroflow:lens", kind = "error", title = "The readout couldn't be measured", detail = tostring(err) })
        end
        local ms = string.format("%.1f ms", math.abs(tonumber(res.readout_ms) or 0))
        local saved = "Saved with the lens for every clip of " .. tostring(res.mode or "this mode")
        if env.path() ~= path then
            return env.notify({ id = "gyroflow:lens", kind = "done", seconds = 6, title = "Readout measured: " .. ms, detail = saved })
        end
        local source = env.source()
        local own = source and (source.kind == "project" or (source.kind == "default" and not source.optical))
        if own then
            env.notify({ id = "gyroflow:lens", kind = "done", seconds = 6, title = "Readout measured: " .. ms, detail = saved .. ": it plays with it now" })
        else
            env.notify({ id = "gyroflow:readout", kind = "hint", title = "Readout measured: " .. ms,
                         detail = saved .. ". This clip's motion was measured without it: it plays so until it's measured again.",
                         buttons = { { id = "measure", label = "Measure the motion again", primary = true }, { id = "later", label = "Later" } },
                         on_answer = function(button) if button == "measure" and env.path() == path then start() end end })
        end
        env.again()
    end
    local function lens_run(action, linear)
        if lens_job then return end
        local path = env.path()
        if not path or path:find("://", 1, true) then return end
        local dir = platform.temp_dir()
        local tag = string.format("mpv-lens-%d-%d", utils.getpid(), math.floor(mp.get_time() * 1000))
        local request, status = utils.join_path(dir, tag .. ".json"), utils.join_path(dir, tag .. "-status.json")
        local f = io.open(request, "w")
        if not f then return env.notify({ id = "gyroflow:lens", kind = "error", title = "The lens couldn't be found", detail = "can't write " .. request }) end
        f:write(utils.format_json({ action = action, clips = { path }, quick = o.lens_quick ~= false, linear = linear == true, status = status }))
        f:close()
        local kind = action == "estimate-lens" and "estimate" or action == "measure-readout" and "readout" or "find"
        lens_job = { kind = kind, state = "running", fraction = 0 }
        publish("lens_job", lens_job)
        local seen = ""
        local poll = mp.add_periodic_timer(0.5, function()
            local sf = io.open(status, "r")
            if not sf then return end
            local st = utils.parse_json(sf:read("*a") or "")
            sf:close()
            if type(st) ~= "table" then return end
            lens_job.fraction = tonumber(st.fraction) or lens_job.fraction
            publish("lens_job", lens_job)
            -- A lens more tried: the list read again, with what's found so far
            local r = type(st.results) == "table" and st.results[1] or nil
            local sig = r and (tostring(type(r.tried) == "table" and #r.tried or 0) .. (r.estimate and "e" or "")) or ""
            if sig ~= seen and env.path() == path then seen = sig; read_lenses(path) end
        end)
        mp.command_native_async({ name = "subprocess", args = { OPTICAL, "--batch", request }, capture_stdout = true, capture_stderr = true, playback_only = false }, function(_, r)
            poll:kill()
            local sf = io.open(status, "r")
            local st = sf and utils.parse_json(sf:read("*a") or "") or nil
            if sf then sf:close() end
            os.remove(request); os.remove(status)
            local res = type(st) == "table" and type(st.results) == "table" and st.results[1] or nil
            local err = type(res) == "table" and res.error or (not res and (r and (r.stderr or ""):match("([^\n]+)\n?$")) or nil)
            lens_job = nil
            publish("lens_job", { kind = kind, state = err and "failed" or "done", message = err and tostring(err) or nil })
            if kind == "readout" then return readout_measured(path, res, err) end
            if env.path() == path then read_lenses(path) end
        end)
    end
    mp.register_script_message("lens-find", function() lens_run("find-lens") end)
    mp.register_script_message("lens-estimate", function() lens_run("estimate-lens") end)
    mp.register_script_message("lens-estimate-linear", function() lens_run("estimate-lens", true) end)
    mp.register_script_message("lens-readout", function() lens_run("measure-readout") end)
    -- The clip played again with its lens as it is now: measured again with it first where its motion is the
    -- picture's or it has none (a clip with gyro waiting for a lens plays from its gyro now)
    local function after_lens(path, measure)
        if env.path() ~= path then return end
        local source = env.source()
        local own = source and (source.kind == "project" or (source.kind == "default" and not source.optical))
        if measure and not own then start() else env.again() end
    end
    -- Its own file written (a lens tried on it): noted to the project's catalog, as the player's other writes are
    local function noted(file) if file then mp.commandv("script-message-to", "workspace", "catalog-note", file) end end
    local function run(args, fail, done)
        mp.command_native_async({ name = "subprocess", args = args, capture_stdout = true, capture_stderr = true, playback_only = false }, function(_, r)
            local out = r and utils.parse_json((r.stdout or ""):match("[^\n]*") or "") or nil
            if not (r and r.status == 0 and type(out) == "table" and not out.error) then
                return env.notify({ id = "gyroflow:lens", kind = "error", title = fail, detail = type(out) == "table" and tostring(out.error) or "" })
            end
            done(out)
        end)
    end
    -- Use for the mode: the lens chosen kept for the whole mode (promote: the one tried on this clip, taken away from
    -- it then: the mode's is the same), the clip measured again with it
    mp.register_script_message("lens-use", function(how, what)
        local path = env.path()
        if not path or path:find("://", 1, true) or not what then return end
        if how == "promote" then
            return run({ OPTICAL, "--promote-lens", path }, "The lens couldn't be given to the mode", function(out)
                run({ OPTICAL, "--try-lens", path, "forget" }, "The clip's own lens couldn't be taken away", function(o2)
                    noted(o2.file)
                    env.notify({ id = "gyroflow:lens", kind = "done", seconds = 4, title = "Lens kept for this mode", detail = tostring(out.mode or "") })
                    after_lens(path, false)
                end)
            end)
        end
        local args = how == "keep" and { OPTICAL, "--keep-lens", path, what } or { PROBE, "--assign-lens", path, what }
        run(args, "The lens couldn't be kept", function(out)
            env.notify({ id = "gyroflow:lens", kind = "done", seconds = 4, title = "Lens kept for this mode", detail = tostring(out.mode or "") })
            after_lens(path, true)
        end)
    end)
    -- Try on this clip: the lens kept for this clip alone (source.lens in its own file), the clip measured again with it
    mp.register_script_message("lens-try", function(how, what)
        local path = env.path()
        if not path or path:find("://", 1, true) or not what then return end
        run({ OPTICAL, "--try-lens", path, how, what }, "The lens couldn't be tried", function(out)
            noted(out.file)
            env.notify({ id = "gyroflow:lens", kind = "done", seconds = 4, title = "Trying the lens on this clip alone", detail = tostring(out.lens or "") })
            after_lens(path, true)
        end)
    end)
    -- Forget: the lens tried on this clip (back to its mode's, measured again with it), or the mode's chosen one. A mode
    -- with no lens: nothing to measure with, the motion left as measured (it plays with the lens it was measured with;
    -- Anton's IMG_3606, 2026-12-15: "The motion couldn't be measured" while it played stabilized)
    mp.register_script_message("lens-forget", function(which)
        local path = env.path()
        if not path or path:find("://", 1, true) then return end
        if which == "clip" then
            return run({ OPTICAL, "--try-lens", path, "forget" }, "The clip's own lens couldn't be taken away", function(out)
                noted(out.file)
                local mode = type(out.mode_lens) == "string" and out.mode_lens or nil
                env.notify({ id = "gyroflow:lens", kind = "done", seconds = 5, title = mode and "Back to the mode's lens" or "The clip's own lens forgotten",
                             detail = mode or "Its mode has no lens: the motion stays as it was measured" })
                after_lens(path, mode ~= nil)
            end)
        end
        lens_command({ PROBE, "--forget-lens" }, "Lens taken away from this mode")
    end)

    -- The Lens profile picker's preview (Anton 2026-12-15): a lens picked only selects it; Preview plays the clip with it
    -- (gyroflow-optical --preview-lens: what the clip had kept aside first), its motion measured again with it where
    -- it's measured from the picture or it has none: the next 10 s from the playhead ("10") or the whole clip ("all").
    -- Apply keeps it (for this clip, or saved for its mode), Cancel puts back what was there. What's previewed:
    -- user-data/gyroflow/lens_preview {path, how, what, name, span, state: "measuring"|"ready"|"failed"}, false: none
    local function publish_preview() publish("lens_preview", preview and { path = preview.path, how = preview.how, what = preview.what,
                                                                         name = preview.name, span = preview.span, state = preview.state } or false) end
    publish_preview()
    local function measures(source)
        -- Measured from the picture, or nothing else to steady with: the motion goes with the lens
        return not (source and (source.kind == "project" or (source.kind == "default" and not source.optical)))
    end
    mp.register_script_message("lens-preview", function(how, what, span)
        local path = env.path()
        if not path or path:find("://", 1, true) or not what then return end
        if job then return env.notify({ id = "gyroflow:measure", kind = "info", seconds = 3, title = "Still measuring the motion…", detail = "preview when it's done" }) end
        span = span == "10" and "10" or "all"
        run({ OPTICAL, "--preview-lens", path, how, what }, "The lens couldn't be previewed", function(out)
            noted(out.file)
            preview = { path = path, how = how, what = what, name = tostring(out.lens or ""), span = span, state = "ready" }
            if env.path() ~= path then return publish_preview() end
            if not measures(env.source()) then
                preview.span = "all"
                publish_preview()
                env.notify({ id = "gyroflow:lens", kind = "info", seconds = 4, title = "Previewing the lens", detail = preview.name })
                return env.again()
            end
            -- The next seconds from the playhead (the last 10 near the end), played from their start once measured
            local range, resume = nil, nil
            if span == "10" then
                local pos = mp.get_property_number("time-pos", 0) or 0
                local dur = mp.get_property_number("duration", pos + 10) or (pos + 10)
                local from = math.max(0, math.min(pos, dur - 10))
                range, resume = { from, 10 }, from
            end
            preview.state = "measuring"
            publish_preview()
            start({ range = range, resume = resume, done = function(ok)
                if preview and preview.path == path then preview.state = ok and "ready" or "failed"; publish_preview() end
            end })
        end)
    end)
    -- Cancel: what was there before the preview put back (its lens, its measured motion), played again with it. A
    -- measuring under way stopped first (it would write the motion after it was put back). `again`: false for a clip
    -- left (the one playing now isn't it)
    cancel_preview = function(again)
        local pv = preview
        if not pv then return end
        if stop() then
            -- Ended once the measuring stopped (its done)
            pv.state = "cancelling"
            local was = pv
            mp.add_timeout(0.2, function() if preview == was then cancel_preview(again) end end)
            return
        end
        preview = nil
        publish_preview()
        run({ OPTICAL, "--preview-end", pv.path, "cancel" }, "The lens previewed couldn't be put back", function(out)
            noted(out.file)
            if again ~= false and env.path() == pv.path then
                env.notify({ id = "gyroflow:lens", kind = "info", seconds = 3, title = "Back to the lens it had" })
                env.again()
            end
        end)
    end
    mp.register_script_message("lens-cancel", function() cancel_preview(true) end)
    -- Apply: for this clip (the lens previewed, or picked without a preview: tried on it alone), or saved for its mode
    -- ("mode": the one previewed or picked, else the clip's own, given its mode). Its motion measured with it where it
    -- goes with the lens and wasn't (a 10 s preview, or none)
    mp.register_script_message("lens-apply", function(where, how, what)
        local path = env.path()
        if not path or path:find("://", 1, true) then return end
        local pv = preview and preview.path == path and preview or nil
        if pv and (pv.state == "measuring" or pv.state == "cancelling") then
            return env.notify({ id = "gyroflow:lens", kind = "info", seconds = 3, title = "Still previewing the lens…", detail = "apply when it's done" })
        end
        -- Picked, not the one previewed: the preview put back first, the lens picked applied as if never previewed
        if pv and how and what and (how ~= pv.how or what ~= pv.what) then
            return run({ OPTICAL, "--preview-end", path, "cancel" }, "The lens previewed couldn't be put back", function()
                preview = nil
                publish_preview()
                mp.commandv("script-message-to", "gyroflow", "lens-apply", where, how, what)
            end)
        end
        local measured_all = pv and pv.span == "all" and pv.state == "ready"
        local function after(title, detail)
            env.notify({ id = "gyroflow:lens", kind = "done", seconds = 4, title = title, detail = detail })
            if measured_all then env.again() else after_lens(path, true) end
        end
        local function to_mode()
            run({ OPTICAL, "--promote-lens", path }, "The lens couldn't be saved for this mode", function(out)
                run({ OPTICAL, "--try-lens", path, "forget" }, "The clip's own lens couldn't be taken away", function(o2)
                    noted(o2.file)
                    after("Lens saved for this mode", tostring(out.mode or ""))
                end)
            end)
        end
        if pv then
            return run({ OPTICAL, "--preview-end", path, "apply" }, "The lens couldn't be applied", function()
                preview = nil
                publish_preview()
                if where == "mode" then return to_mode() end
                after("Lens applied to this clip", pv.name)
            end)
        end
        if where == "mode" then
            if how and what and how ~= "promote" then
                local args = how == "keep" and { OPTICAL, "--keep-lens", path, what } or { PROBE, "--assign-lens", path, what }
                return run(args, "The lens couldn't be saved for this mode", function(out) after("Lens saved for this mode", tostring(out.mode or "")) end)
            end
            return to_mode()
        end
        if not (how and what) or how == "promote" then return end
        run({ OPTICAL, "--try-lens", path, how, what }, "The lens couldn't be applied", function(out)
            noted(out.file)
            after("Lens applied to this clip", tostring(out.lens or ""))
        end)
    end)
    -- Quitting with a lens previewed: put back as it was, before the player goes
    mp.register_event("shutdown", function()
        if not preview then return end
        stop()
        mp.command_native({ name = "subprocess", args = { OPTICAL, "--preview-end", preview.path, "cancel" }, playback_only = false,
                            capture_stdout = true, capture_stderr = true })
    end)
end

return M
