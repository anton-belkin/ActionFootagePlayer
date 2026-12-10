-- dlogm: log video (DJI D-Log M, and D-Log, GoPro GP-Log and GP-Log2, Insta360 10-bit I-Log) shown in HDR, as mpv
-- plays it. An mpv plugin: this folder goes into ~~/scripts/.
--
-- The log curve is recognized by what the camera wrote into the file: DJI's color profile (dji_color.lua: Osmo
-- Action 6, Osmo 360) and GoPro's Protune color (gopro_color.lua: PTCL GPLOG2, or LOG from a HERO12 Black on
-- firmware 1.20 or later or a HERO13 Black, where GP-Log is what its LUT is for). DJI tags D-Log M video as BT.709
-- and names Normal-color clips *_D.MP4 too, so the metadata is the only reliable sign. Files it can't tell (other
-- DJI models, Insta360) play as they are; Ctrl+l picks the curve for one by hand.
--
-- A file tagged HDR (transfer HLG or PQ: the player's own exports, phones, GoPro's and DJI's HDR modes) plays in
-- HDR as it is, with no LUT: the target is set to match it and the display switched to HDR, as in the hdr mode. It
-- is never taken for log, whatever camera metadata or *_D name an export carries over: log is recorded tagged as
-- SDR. The tag is read from the MP4/MOV before the file plays (video_color.lua); in other containers from the
-- decoder once it starts, so there the first frames are in SDR.
--
-- Looks, from the GPU shaders in shaders/ (baked from .cube LUTs by install.sh). The log curve (Ctrl+l) is one
-- choice, the look another: which looks a file has depends on its curve.
--   hdr    <curve>_hlg.glsl, a HOOK MAIN shader: log -> Rec.2100 HLG 1000-nit, nothing after it. The video is tagged
--          as HLG (vf=format, labelled dlogm) and so is the target, so mpv's color pipeline passes the HLG-encoded
--          result through as it is; target-colorspace-hint=yes switches the display to HDR (vo=gpu-next). On an SDR
--          display macOS tone-maps the HLG output down. D-Log M's LUT is luts/dlogm_hlg.cube and GP-Log's
--          luts/gplog_hlg.cube, both from Zeb Gardner's LUTs; the others are made by tools/make_hdr_lut.py from
--          their makers' published formulas (docs/design/luts.md).
--   maker  the camera maker's own LUT to Rec.709, in SDR: dlogm_lut3d.glsl, DJI's D-Log M -> Rec.709. D-Log M only,
--          so far.
--   nbcu   the hdr look's HLG, then NBCUniversal's HLG -> SDR conversion (nbcu_hlg2sdr.glsl, from
--          luts/3-NBCU_HLG2SDR_DL_v1.2.cube): Rec.709 without a maker's look, the same for every curve.
--   tonemap  the hdr look's HLG tone-mapped to SDR by mpv itself (libplacebo, reference white at SDR white as
--          BT.2408 has it), not by macOS: as the hdr look shows on an SDR screen on Windows.
--   dv     the hdr look's HLG shown by macOS's own video layer (--macos-sample-buffer-layer, the app's mpv) with a
--          Dolby Vision RPU on each frame (dv/nbcu_fit.rpu: trims fitted to NBCU's conversion), so macOS's Dolby Vision display
--          management maps it for the screen, as QuickTime and Apple devices show an export carrying that RPU: on an
--          HDR screen in HDR (EDR), on an SDR one by the RPU's trims for SDR. Only where mpv has the option (macOS, the
--          app's mpv).
--   dvsdr  the same, always toned down to SDR by the RPU's trims (--macos-sample-buffer-edr=no), on an HDR screen too:
--          what an SDR screen shows of dv
--   off    the file as it is, flat as the camera recorded it (L; not one of Ctrl+s's)
-- The SDR looks tag the video as BT.709 for mpv, and leave the target as it was: on an HDR screen they show as an
-- SDR screen shows them.
-- A file tagged HDR has its own: as it is, in HDR (hdr; L too), or in SDR by NBCU's conversion for its transfer
-- (nbcu: nbcu_hlg2sdr.glsl, nbcu_pq2sdr.glsl, in BT.2020), or by mpv's tone mapping (tonemap), or by macOS with a
-- Dolby Vision RPU (dv, dvsdr): its own when it's signaled as profile 8 (a dvvC box: an HLG base layer, 8.4, or an
-- HDR10 one, 8.1), else the player's for its transfer (dv/nbcu_fit.rpu for HLG, dv/nbcu_fit.81.rpu for PQ, or the
-- user's trims). Profile 5 has no base layer to show: mpv's tone mapping only. Ctrl+l still grades one with a log
-- curve by hand.
-- Noise reduction while it plays (shaders/denoise.glsl, on the video's planes before mpv turns them into RGB) is off and
-- out of the menus: at the frame rates it plays at, the eye evens the noise out anyway. The code stays, for denoise=yes
-- in dlogm.conf; the paused frame's clean-up (the gyroflow plugin's Ctrl+p) is what does the job.
--
-- What a file starts in depends on the screen the window is on, HDR or SDR (macOS's EDR headroom, read once with
-- osascript; elsewhere, or when it can't tell, it counts as HDR): on an HDR screen in the HDR look last chosen (at
-- first Dolby Vision in HDR with the app's mpv, the hdr look without it), on an SDR screen in the SDR look last chosen
-- (at first Dolby Vision as macOS shows it with the app's mpv, mpv's tone mapping without it).
-- Choosing a look (Ctrl+s, Ctrl+h, the menu) makes it what files start in on that kind of screen, for the rest of the
-- session; an SDR look chosen on either becomes the SDR screen's. `remember` keeps both in dlogm.conf. A file goes to
-- that screen's look when its window goes to a screen of the other kind, unless its look was chosen by hand.
--
-- Keys (rebind with `<key> script-binding dlogm/<name>` in input.conf):
--   Ctrl+s  sdr    the next look this file has: hdr, Dolby Vision in HDR and in SDR, mpv's tone mapping, NBCU's and the
--                  maker's SDR
--   Ctrl+h  hdr    the hdr look, as Ctrl+s chooses one
--   L       off    this file only
--   Ctrl+l  curve  the source's log curve, by hand: D-Log M, D-Log, GP-Log, GP-Log2, I-Log (10-bit) in turn. Input:
--                  written into the source's own file at once (the workspace plugin's), for all its moments and clips
--
-- Script messages (`script-message-to dlogm <message>`, what the right-click menu runs; the footage-menu plugin):
--   look <look>       this file's look: hdr, dv, dvsdr, tonemap, nbcu or maker, as Ctrl+s would
--   curve <id>|auto   the source's log curve: dlogm, dlog, gplog, gplog2, ilog, or auto: the one its metadata says
--   remember          the looks files start in on each kind of screen, as the default, in dlogm.conf
--   dv-trim <name> <0..4095>  one of the dv look's trims (slope, offset, power, midContrast, clipTrim, saturation,
--                     chromaWeight, l3Min, l3Avg, l3Max; 2048 neutral): the look is kept in $DLOGM_DATA/dv (else
--                     ~~/dlogm-dv) and its RPU made by afp-rpu; the dv look and its exports use it
--   dv-reset          back to the shipped trims (NBCU fit)
--   dv-neutral        neutral trims: every one at 2048, Dolby Vision's own mapping with nothing added (the user's)
--   color on|off|toggle  the log conversion on or off (the side panel's Simple part: its Colour switch), the look and
--                     the screen's mode left as they are: off, the look's shader passes the camera's code values
--                     through as compare's as recorded does (glsl-shader-opts afp_color_off=1), at the next frame
--                     drawn, nothing reloaded. Not L's off: that one changes the target, and the screen leaves HDR
--                     (back on, it didn't come back: the window went dark). For the session; color_off says it
-- The state is in user-data/dlogm/ for the menu: log (a curve is applied), recorded (the curve the metadata says, or
-- ""), curve (the one applied, or ""), look (hdr, dv, dvsdr, tonemap, nbcu, maker, off, or "" when untouched), looks (the ones
-- the file has, in Ctrl+s's order), maker (whose LUT maker is, or ""), maker_lut (which LUT that is and where it's
-- from), sdr_look (the SDR look an export in SDR takes: maker or nbcu, or ""), screen (hdr, sdr, or "" when
-- unknown), hdr (the file is tagged HDR: hlg or pq, or ""), prim (its primaries), dv_profile (its own Dolby Vision:
-- "8.4", "8.1", "5", or ""), denoise (the noise reduction is on), dv_trims (the dv
-- look's), dv_custom (they're the user's), dv_neutral (they're all neutral), dv_live (each frame's L1 is measured and
-- written into the RPU: the scene levels, l3*, are left neutral), dv_own (the dv look is the file's own Dolby Vision).
--
-- Options (~~/script-opts/dlogm.conf):
--   hdr_screen=hdr    what log files start in on an HDR screen: hdr, dv, dvsdr, tonemap, nbcu or maker
--   sdr_screen=dv     and on an SDR screen (tonemap where mpv can't do dv)
--   (mode=sdr, as before these: maker on both)
--   dv_live_l1=yes   the dv looks write each frame's own L1 into the RPU (--macos-dovi-live-l1: measured as it's shown),
--                    instead of the RPU file's fixed one; no for the fixed one
--   denoise=no   the noise reduction while it plays, yes only by hand here (not in the menus). How strong it is is the
--                shader's: glsl-shader-opts=denoise_strength=2 in mpv.conf (1 by default)
--
-- Its files are looked for in $DLOGM_DATA first, then in this folder: an app that ships the plugin read-only
-- (ActionFootagePlayer) keeps what it can't ship there, DJI's LUT and the maker shader made from it, under the same
-- names.
--
-- Everything is set as file-local options, added to the user's own glsl-shaders and vf: mpv restores them when the
-- file ends. Source files are never modified.

local mp = require 'mp'
-- What it says on screen goes to the side panel's cards and dialog (side-panel/notify_client.lua), when it's there
pcall(function()
    package.path = package.path .. ";" .. mp.get_script_directory():gsub("[^/\\]*$", "") .. "side-panel/?.lua"
    require 'notify_client'
end)
-- (without it: mpv's own text, and the console asks)
mp.notify = mp.notify or function(t) if t.kind ~= "hide" then mp.osd_message((t.title or "") .. (t.detail and ("\n" .. t.detail) or ""), t.kind == "working" and 60 or 4) end end
mp.ask = mp.ask or function() return false end
local options = require 'mp.options'
local utils = require 'mp.utils'
-- The responsiveness journal (workspace/journal.lua, docs/design/responsiveness-journal.md): this plugin's keys, subprocesses,
-- file reads and what it draws, timed by default. Nothing where the workspace plugin isn't beside this one
do
    package.path = package.path .. ";" .. (mp.get_script_directory and mp.get_script_directory() or ".") .. "/../workspace/?.lua"
    pcall(require, 'journal')
end

-- Windows: paths past 260 characters (a clip deep in a trip's folders), by the workspace plugin's longpath.lua beside
-- this plugin's folder; without it, as before
do
    package.path = package.path .. ";" .. utils.join_path(utils.join_path(mp.get_script_directory(), "../workspace"), "?.lua")
    local ok, longpath = pcall(require, 'longpath')
    if ok then longpath.install(utils) end
end

-- The clip playing: mpv's path, or the original when the file playing is a moment (the workspace plugin's
-- user-data/workspace/clip, docs/design/moments-and-workspaces.md)
local function clip_path()
    local path = mp.get_property("path")
    local ws = mp.get_property_native("user-data/workspace")
    if path and type(ws) == "table" and ws.path == path and ws.redirected and ws.clip then return ws.clip end
    return path
end
local dji_color = require 'dji_color'
local gopro_color = require 'gopro_color'
local video_color = require 'video_color'

local o = { mode = "", hdr_screen = "", sdr_screen = "", denoise = false, dv_live_l1 = true }
options.read_options(o, "dlogm")

local DIR = mp.get_script_directory()
local DATA = os.getenv("DLOGM_DATA")
-- Where the plugin's files are looked for, in order
local DIRS = {}
if DATA and DATA ~= "" then table.insert(DIRS, DATA) end
table.insert(DIRS, DIR)
-- The log curves, in Ctrl+l's order, with their shaders: to HLG (hdr) and the maker's to Rec.709 (sdr, maker,
-- maker_lut). registry.json's (the workspace plugin's, beside this one), which gyroflow-export and the Library read too
local registry = require 'registry'
local CURVES = {}
for _, c in ipairs(registry.curves) do if c.log then table.insert(CURVES, c) end end
-- NBCU's HDR -> SDR, by the transfer it takes
local NBCU = { hlg = "shaders/nbcu_hlg2sdr.glsl", pq = "shaders/nbcu_pq2sdr.glsl" }
-- The noise reduction's shader
local DENOISE = "shaders/denoise.glsl"
-- The dv look's Dolby Vision RPU (made by afp-rpu from dv/nbcu_fit.json, tools/make_dv_rpu.sh) and its name
local DV_RPU = "dv/nbcu_fit.rpu"
-- The same for PQ video: profile 8.1 (an HDR10 base layer) instead of 8.4 (afp-rpu --profile 8.1)
local DV_RPU_PQ = "dv/nbcu_fit.81.rpu"
local DV_LOOK = "dv/nbcu_fit.json"
local DV_NAME = "NBCU fit"
-- The user's own trims, when changed (dv-trim): the look as JSON and its RPU, made by afp-rpu (the gyroflow plugin's,
-- beside this one), in two files taken in turn so mpv sees a new one each time
local DV_USER = (DATA and DATA ~= "") and utils.join_path(DATA, "dv") or mp.command_native({ "expand-path", "~~/dlogm-dv" })
local AFP_RPU = utils.join_path(utils.join_path(DIR, ".."), "gyroflow/afp-rpu")
-- The trims the panel offers, as DV Lab has them (12-bit, 2048 neutral)
local DV_TRIMS = { "slope", "offset", "power", "midContrast", "clipTrim", "saturation", "chromaWeight", "l3Min", "l3Avg", "l3Max" }
-- The scene levels' offsets from L1: neutral while L1 is each frame's own (DV_LIVE and dv_live_l1)
local DV_L3 = { l3Min = true, l3Avg = true, l3Max = true }
local CURVE = {}
for _, c in ipairs(CURVES) do CURVE[c.id] = c end
-- Underwater colour (uwcolor.lua's switch): a plain SDR clip (GoPro's, not log) corrected and turned into HLG
-- by its shader, then shown in the looks like a log curve. Not in Ctrl+l's round, never saved as the clip's curve
local UW = registry.curve("uw")
CURVE.uw = UW
local uwcolor = require 'uwcolor'

-- What the cameras' metadata says, as a curve
local DJI_CURVES = { dlogm = "dlogm", dlog = "dlog" }
local GOPRO_CURVES = { GPLOG2 = "gplog2", LOG = "gplog" }
-- GP-Log as gplog_hlg.cube is made for: by the firmware where GoPro's own LUTs put 18 % grey where it does. Earlier
-- HERO12 firmware recorded 2 stops darker, MAX2 2 stops brighter: their clips play as they are (Ctrl+l still works)
local GPLOG_FIRMWARE = { ["HERO12 Black"] = 1.20, ["HERO13 Black"] = 0 }
local PROBED_EXTENSIONS = { mp4 = true, mov = true }
-- The options this sets, as they are for the file before it does
local TARGET_OPTIONS = { "target-trc", "target-prim", "target-peak", "target-colorspace-hint" }
-- The dv look's, where mpv has them (the app's mpv on macOS): presenting through macOS's video layer, with an RPU
local DV_OK = mp.get_property("option-info/macos-sample-buffer-layer/name") ~= nil
if DV_OK then
    table.insert(TARGET_OPTIONS, "macos-sample-buffer-layer")
    table.insert(TARGET_OPTIONS, "macos-dovi-rpu-file")
end
-- And whether the layer shows HDR with the display's headroom or toned down to SDR (dvsdr)
local DV_EDR = DV_OK and mp.get_property("option-info/macos-sample-buffer-edr/name") ~= nil
if DV_EDR then table.insert(TARGET_OPTIONS, "macos-sample-buffer-edr") end
-- And whether each frame's L1 is measured and written into the RPU file's (the app's mpv, tools/mpv-patches/0007)
local DV_LIVE = DV_OK and mp.get_property("option-info/macos-dovi-live-l1/name") ~= nil
if DV_LIVE then table.insert(TARGET_OPTIONS, "macos-dovi-live-l1") end
-- The filter that tags the video as what the look's shaders turn it into, at the end of the chain (after the
-- stabilization); disabled when the file's own tags are right
local TAG_LABEL = "dlogm"
local HLG_TAGS = { gamma = "hlg", primaries = "bt.2020" }
local WINDOWS = package.config:sub(1, 1) == "\\"
local SDR_TAGS = { gamma = "bt.1886", primaries = "bt.709" }
-- For NBCU's on a file tagged HDR: its base layer, without Dolby Vision's reshaping, which would make it PQ (Dolby
-- Vision 8.4, as VideoToolbox writes HLG, the player's own exports among them, is HLG underneath)
local SDR_TAGS_NO_DOVI = { gamma = "bt.1886", primaries = "bt.709", dolbyvision = "no", colormatrix = "bt.2020-ncl" }
local SDR_LOOKS = { maker = true, nbcu = true, tonemap = true, dvsdr = true }
-- The looks macOS's video layer shows, with a Dolby Vision RPU
local DV_LOOKS = { dv = true, dvsdr = true }
-- What a kind of screen's choice can be
local CHOICES = { hdr = true, maker = true, nbcu = true, tonemap = true, dv = true, dvsdr = true }
-- The HDR transfers, by mpv's names for them (target-trc, video-dec-params/gamma)
local HDR_NAMES = { hlg = "HLG", pq = "PQ" }

local function choice(v, default)
    return CHOICES[v] and v or default
end
-- What log files start in on each kind of screen: dlogm.conf's, then the session's choices. On an HDR screen at first:
-- Dolby Vision in HDR where mpv can present through macOS (the app's mpv; since 2026-11-26, what Anton plays with),
-- else the hdr look
local old = o.mode == "sdr" and "maker" or nil
-- On an SDR screen at first: Dolby Vision as macOS shows it where mpv can present through macOS (the app's mpv), else
-- mpv's tone mapping (Homebrew's mpv; on Windows the hdr look is that too, the screen's kind unknown there)
local chosen = { hdr = choice(o.hdr_screen, old or (DV_OK and "dv" or "hdr")), sdr = choice(o.sdr_screen, old or (DV_OK and "dv" or "tonemap")) }
local denoise = o.denoise
local platform = mp.get_property("platform") or ""
-- The screens' HDR headroom by name (macOS's EDR: above 1 where it shows HDR; false: one it didn't know), and the
-- menu bar's screen, where a window opens; nil until known, {} when it can't be
local screens, main_screen = nil, nil
local waiting = {}
-- For the current file: the user's own values of what this changes, its log curve, and the mode it's in (nil:
-- untouched)
local base = nil
local curve = nil
local current = nil
local announce = false
-- What the file's metadata says
local recorded = nil
-- The file's HDR tag, { trc = "hlg" or "pq", prim = "bt.2020", ... } (nil: SDR), and whether the user has changed
-- how the file shows
local hdr = nil
local touched = false
-- The log conversion turned off (message color): the shaders' afp_color_off
local color_off = false
-- The kind of screen the file's look was chosen for
local shown_for = nil

-- The name of the screen the window is on, as macOS has it: mpv's display-names add a number, "Built-in Retina
-- Display (4251086178)"
local function window_screen()
    local name = (mp.get_property_native("display-names") or {})[1]
    return name and name:gsub("%s*%(%d+%)$", "")
end

-- The kind of screen the window is on (before there's a window, the one it opens on): "hdr", "sdr", or nil when it
-- can't tell
local function screen_kind()
    if not screens then return nil end
    local name = window_screen()
    if not name or name == "" then
        local wanted = mp.get_property("screen-name") or ""
        name = wanted ~= "" and wanted or main_screen
    end
    local headroom = name and screens[name]
    if not headroom then return nil end
    return headroom > 1 and "hdr" or "sdr"
end

-- The same, an unknown one counting as HDR: the display is asked for HDR and the system tone-maps it when it isn't
local function screen()
    return screen_kind() or "hdr"
end

local function label(m)
    local text
    if hdr and not curve then
        text = "HDR video (" .. HDR_NAMES[hdr.trc] .. ")"
        if m == "nbcu" then
            text = text .. " -> SDR (NBCU)"
        elseif m == "tonemap" then
            text = text .. " tone-mapped to SDR by mpv"
        elseif m == "dv" then
            text = text .. (hdr.dv_signaled and " with its Dolby Vision" or (" + Dolby Vision (" .. DV_NAME .. ")")) .. ", as macOS shows it"
        elseif m == "dvsdr" then
            text = text .. (hdr.dv_signaled and " with its Dolby Vision" or (" + Dolby Vision (" .. DV_NAME .. ")")) .. ", toned down to SDR by macOS"
        else
            text = text .. ", as it is"
        end
    else
        local c = curve or CURVE.dlogm
        if m == "hdr" then
            text = c.name .. " -> HDR"
        elseif m == "maker" then
            text = c.name .. " -> SDR (" .. (c.maker or "the maker") .. "'s LUT)"
        elseif m == "nbcu" then
            text = c.name .. " -> SDR (NBCU)"
        elseif m == "tonemap" then
            text = c.name .. " -> HDR, tone-mapped to SDR by mpv"
        elseif m == "dv" then
            text = c.name .. " -> HLG + Dolby Vision (" .. DV_NAME .. "), as macOS shows it"
        elseif m == "dvsdr" then
            text = c.name .. " -> HLG + Dolby Vision (" .. DV_NAME .. "), toned down to SDR by macOS"
        else
            return c.name .. " handling off: the file as it is"
        end
    end
    local kind = screen_kind()
    if m == "dv" then return text .. (kind == "sdr" and " on this SDR screen" or kind == "hdr" and " on this HDR screen" or "") end
    if kind == "sdr" and (m == "hdr" or m == "off") then return text .. ", tone-mapped by macOS for this SDR screen" end
    if kind == "hdr" and SDR_LOOKS[m] then return text .. ", as an SDR screen shows it" end
    return text
end

local function file_exists(path)
    local info = utils.file_info(path)
    return info ~= nil and info.is_file
end

-- A file of the plugin's, from $DLOGM_DATA or this folder; nil when it's in neither. Looked up each time: the app
-- may fetch DJI's LUT while a file plays
local function plugin_file(name)
    for _, dir in ipairs(DIRS) do
        if file_exists(utils.join_path(dir, name)) then return utils.join_path(dir, name) end
    end
    return nil
end

-- The player's Dolby Vision RPU for video in a transfer, and the underwater colour's (further down)
local our_rpu, uw_rpu

-- The looks this file has, in Ctrl+s's order: hdr and dv (the system tones them down), mpv's tone mapping, then
-- the SDR ones whose shaders are there. An HDR file's dv looks: its own Dolby Vision (profile 8: an HLG or HDR10 base
-- layer macOS shows with its RPU), else the player's RPU for its transfer; none for profile 5 (no base layer to show)
local function looks()
    if not base then return {} end
    if hdr and not curve then
        local list = { "hdr" }
        if DV_OK and not hdr.dovi and (hdr.dv_signaled or our_rpu(hdr.trc)) then
            table.insert(list, "dv")
            if DV_EDR then table.insert(list, "dvsdr") end
        end
        table.insert(list, "tonemap")
        if hdr.prim == "bt.2020" and not hdr.dovi and plugin_file(NBCU[hdr.trc]) then
            table.insert(list, "nbcu")
        end
        return list
    end
    if not curve then return {} end
    local list = { "hdr" }
    if DV_OK and plugin_file(DV_RPU) then
        table.insert(list, "dv")
        if DV_EDR then table.insert(list, "dvsdr") end
    end
    table.insert(list, "tonemap")
    if plugin_file(NBCU.hlg) then table.insert(list, "nbcu") end
    if curve.sdr and plugin_file(curve.sdr) then table.insert(list, "maker") end
    return list
end

-- The look for a choice: itself when the file has it, else for an SDR one another SDR look (NBCU's first: the
-- neutral one), else hdr
local function resolve(want)
    local has = {}
    for _, l in ipairs(looks()) do has[l] = true end
    if has[want] then return want end
    if SDR_LOOKS[want] or DV_LOOKS[want] then
        for _, l in ipairs({ "nbcu", "maker", "tonemap" }) do
            if has[l] then return l end
        end
    end
    return "hdr"
end

-- The dv look's trims: the shipped look (NBCU fit), or the user's, read once
local dv_look, dv_user_rpu, dv_user_rpu_pq = nil, nil, nil
local function read_json(path)
    local f = path and io.open(path, "r")
    if not f then return nil end
    local j = utils.parse_json(f:read("*a") or "")
    f:close()
    return j
end
local function load_dv_look()
    if dv_look then return dv_look end
    local user = read_json(utils.join_path(DV_USER, "look.json"))
    dv_look = user or read_json(plugin_file(DV_LOOK)) or {}
    if user and user.rpu then
        local rpu = utils.join_path(DV_USER, "look." .. user.rpu .. ".rpu")
        if file_exists(rpu) then dv_user_rpu = rpu end
        local pq = utils.join_path(DV_USER, "look." .. user.rpu .. ".81.rpu")
        if file_exists(pq) then dv_user_rpu_pq = pq end
    end
    return dv_look
end
local function dv_trims()
    if not DV_OK then return {} end
    local look, t = load_dv_look(), {}
    for _, k in ipairs(DV_TRIMS) do t[k] = look[k] or 2048 end
    return t
end
local function dv_neutral()
    for _, v in pairs(dv_trims()) do if v ~= 2048 then return false end end
    return DV_OK and load_dv_look().useL8 ~= false
end
-- Whether the dv looks write each frame's own L1 (the app's mpv has it, and dlogm.conf doesn't turn it off)
local function dv_live() return DV_LIVE and o.dv_live_l1 or false end
-- The player's RPU for video in `trc` (HLG: 8.4, PQ: 8.1): the user's trims when changed, else the shipped look's
our_rpu = function(trc)
    load_dv_look()
    if trc == "pq" then return dv_user_rpu_pq or plugin_file(DV_RPU_PQ) end
    return dv_user_rpu or plugin_file(DV_RPU)
end

-- For the right-click menu (the footage-menu plugin)
local function publish()
    local c = curve or CURVE.dlogm
    local sdr_look = ""
    if hdr and not curve then
        -- An HDR file in SDR: NBCU's conversion for its transfer, where there is one
        local has = {}
        for _, l in ipairs(looks()) do has[l] = true end
        sdr_look = has.nbcu and "nbcu" or ""
    elseif curve then
        sdr_look = (current == "maker" or current == "nbcu") and current
            or resolve((chosen.sdr == "maker" or chosen.sdr == "nbcu") and chosen.sdr or "maker")
        if sdr_look ~= "maker" and sdr_look ~= "nbcu" then sdr_look = "" end
    end
    local state = {
        log = curve ~= nil, recorded = recorded and recorded.id or "", curve = curve and curve.id or "",
        look = current or "", looks = looks(), maker = curve and c.sdr and plugin_file(c.sdr) and c.maker or "",
        sdr_look = sdr_look, screen = screen_kind() or "", hdr = hdr and hdr.trc or "", denoise = denoise, dv = DV_OK,
        maker_lut = curve and c.sdr and plugin_file(c.sdr) and c.maker_lut or "", dv_trims = dv_trims(), dv_custom = dv_user_rpu ~= nil, dv_neutral = dv_neutral(), dv_live = dv_live(),
        dv_own = hdr ~= nil and not curve and hdr.dv_signaled == true,
        -- The log conversion off (message color), the look kept
        color_off = color_off,
        -- What the file is, for the Source tab: its primaries, its Dolby Vision ("8.4", "8.1", "5", "" none)
        prim = hdr and hdr.prim or "", dv_profile = hdr and (hdr.dovi and "5" or hdr.dv_signaled and ("8." .. (hdr.trc == "pq" and "1" or "4"))) or "",
        -- A plain SDR clip, which the underwater colour can take (or has)
        uw_ok = base ~= nil and not hdr and recorded == nil and (curve == nil or curve == UW),
        -- The RPU files the dv look attaches, by what's made: hlg (8.4), pq (8.1), uw (the underwater colour's, else
        -- hlg's while it's made), "" none; for exports of a clip not playing (the Library's HDR renders, export.lua's
        -- batch `dv`). Empty where mpv has no dv look
        dv_rpu = DV_OK and { hlg = our_rpu("hlg") or "", pq = our_rpu("pq") or "", uw = (uw_rpu and uw_rpu(true)) or our_rpu("hlg") or "" } or {},
    }
    for k, v in pairs(state) do mp.set_property_native("user-data/dlogm/" .. k, v) end
end

-- The file's log curve from the camera's metadata, nil when it isn't one (or can't be told)
local function recorded_curve(path)
    if path:find("://", 1, true) then return nil end
    local ext = (path:match("%.([^./]+)$") or ""):lower()
    if not PROBED_EXTENSIONS[ext] then return nil end
    local color = dji_color.read(path)
    if color then
        mp.msg.verbose("recorded in " .. color)
        return CURVE[DJI_CURVES[color]]
    end
    local camera, firmware
    color, camera, firmware = gopro_color.read(path)
    if color then
        mp.msg.verbose("Protune color " .. color .. " on " .. (camera or "a GoPro") .. ", firmware " .. (firmware or "?"))
        local id = GOPRO_CURVES[color]
        if id == "gplog" and not (GPLOG_FIRMWARE[camera] and firmware and firmware >= GPLOG_FIRMWARE[camera]) then
            mp.msg.info("GP-Log from " .. (camera or "this GoPro") .. ": not what the GP-Log LUT is made for (Ctrl+l)")
            return nil
        end
        return CURVE[id]
    end
    return nil
end

-- The video tagged as `tags` (HLG_TAGS, SDR_TAGS), or as the file says (nil). The filter stays in the chain once
-- added, disabled when not needed
local function tag_video(tags)
    local vf = mp.get_property_native("vf") or {}
    local tag = nil
    for _, f in ipairs(vf) do
        if f.label == TAG_LABEL then tag = f end
    end
    if not tag then
        if not tags then return end
        tag = { name = "format", label = TAG_LABEL }
        table.insert(vf, tag)
    elseif not tags then
        if tag.enabled == false then return end
    elseif tag.enabled ~= false and tag.params and tag.params.gamma == tags.gamma and tag.params.primaries == tags.primaries
           and tag.params.dolbyvision == tags.dolbyvision then
        return
    end
    if tags then tag.params = tags end
    tag.enabled = tags ~= nil
    mp.set_property_native("file-local-options/vf", vf)
end

-- The target for HDR: the display switched to HDR (vo=gpu-next) and the signal sent to it encoded as `trc`, so mpv
-- passes HDR video in it through as it is. 1000 nits, as the hdr shader's HLG is graded for.
-- On Windows only the hint: the display is in HDR or not as Windows has it (Settings > Display > Use HDR), and an app
-- can't switch it. mpv sends HDR to one that is and tone-maps for one that isn't; HLG sent as it is to an SDR display
-- shows flat, its BT.2020 colors read as BT.709 and washed out
local function hdr_target(target, trc, prim)
    target["target-colorspace-hint"] = "yes"
    if WINDOWS then return end
    target["target-trc"] = trc
    target["target-prim"] = prim
    target["target-peak"] = "1000"
end

-- The dv looks: macOS's video layer presents, with `rpu` on the frames (nil: the file's own), in HDR where the screen
-- has it (dv) or toned down to SDR (dvsdr); our RPU with each frame's own L1 (dv_live_l1), a file's own as it is
local function dv_target(target, rpu, m)
    target["macos-sample-buffer-layer"] = "yes"
    target["macos-dovi-rpu-file"] = rpu or ""
    if DV_EDR then target["macos-sample-buffer-edr"] = m == "dvsdr" and "no" or "yes" end
    if DV_LIVE then target["macos-dovi-live-l1"] = (rpu and o.dv_live_l1) and "yes" or "no" end
end

-- tonemap: SDR as mpv makes it, the display left in SDR
local function sdr_target(target)
    target["target-colorspace-hint"] = "no"
end

-- The file's shaders: the user's own, the noise reduction's when it's on, and the look's (paths, in order)
local function shader_list(look)
    local shaders = {}
    for _, s in ipairs(base.shaders) do table.insert(shaders, s) end
    if denoise then
        local shader = plugin_file(DENOISE)
        if shader then
            table.insert(shaders, shader)
        else
            mp.msg.warn("missing " .. DENOISE .. " in " .. table.concat(DIRS, " and ") .. " (run install.sh)")
        end
    end
    for _, s in ipairs(look or {}) do table.insert(shaders, s) end
    return shaders
end

local function set_target(target)
    for _, opt in ipairs(TARGET_OPTIONS) do
        mp.set_property("file-local-options/" .. opt, target[opt])
    end
end

-- The plugin's shaders by name, as paths; nil (and why, on screen) when one isn't installed
local function shader_paths(names, m)
    local paths = {}
    for _, name in ipairs(names) do
        local path = plugin_file(name)
        if not path then
            mp.msg.warn("missing " .. name .. " in " .. table.concat(DIRS, " and ") .. " (run install.sh)")
            mp.osd_message(label(m) .. ": its shader isn't installed", 3)
            return nil
        end
        table.insert(paths, path)
    end
    return paths
end

-- An HDR file, without a log curve: as it is, in HDR (hdr, off), or in SDR by NBCU's conversion (nbcu) or mpv's
-- tone mapping (tonemap)
local function apply_hdr_file(m)
    local target = {}
    for k, v in pairs(base.target) do target[k] = v end
    local shaders = {}
    local tags = nil
    if m == "nbcu" then
        shaders = shader_paths({ NBCU[hdr.trc] }, m)
        if not shaders then return false end
        tags = SDR_TAGS_NO_DOVI
    elseif m == "tonemap" then
        sdr_target(target)
    elseif DV_LOOKS[m] then
        -- the base layer as it is, its own RPU for macOS (mpv would reshape it into PQ itself otherwise), or the
        -- player's for its transfer
        local rpu = nil
        if not hdr.dv_signaled then
            rpu = our_rpu(hdr.trc)
            if not rpu then
                mp.osd_message(label(m) .. ": its Dolby Vision RPU isn't installed", 3)
                return false
            end
        end
        hdr_target(target, hdr.trc, hdr.prim)
        dv_target(target, rpu, m)
        tags = { gamma = hdr.trc, primaries = hdr.prim, dolbyvision = "no", colormatrix = "bt.2020-ncl" }
    else
        m = "hdr"
        hdr_target(target, hdr.trc, hdr.prim)
    end
    tag_video(tags)
    mp.set_property_native("file-local-options/glsl-shaders", shader_list(shaders))
    set_target(target)
    current = m
    shown_for = screen()
    publish()
    return true
end

local function apply(m)
    if not base then return false end
    if hdr and not curve then return apply_hdr_file(m) end
    local c = curve or CURVE.dlogm
    if m == "maker" and not c.sdr then
        mp.osd_message(c.name .. ": no maker's Rec.709 LUT for it yet", 3)
        return false
    end
    local names = { hdr = { c.hdr }, maker = { c.sdr }, nbcu = { c.hdr, NBCU.hlg }, tonemap = { c.hdr }, dv = { c.hdr },
                    dvsdr = { c.hdr } }
    local rpu = nil
    if DV_LOOKS[m] then
        rpu = (c == UW and uw_rpu()) or dv_user_rpu or plugin_file(DV_RPU)
        if not (DV_OK and rpu) then
            mp.osd_message(label(m) .. ": not with this mpv", 3)
            return false
        end
    end
    local shaders = shader_paths(names[m] or {}, m)
    if not shaders then return false end
    local target = {}
    for k, v in pairs(base.target) do target[k] = v end
    if m == "hdr" or DV_LOOKS[m] then
        hdr_target(target, "hlg", "bt.2020")
        if DV_LOOKS[m] then dv_target(target, rpu, m) end
    elseif m == "tonemap" then
        sdr_target(target)
    elseif m == "off" and hdr then
        -- off on an HDR file graded by hand: as it is, in HDR
        hdr_target(target, hdr.trc, hdr.prim)
    end
    local hlg = m == "hdr" or m == "tonemap" or DV_LOOKS[m]
    tag_video(hlg and HLG_TAGS or (m == "maker" or m == "nbcu") and SDR_TAGS or nil)
    mp.set_property_native("file-local-options/glsl-shaders", shader_list(shaders))
    set_target(target)
    current = m
    shown_for = screen()
    publish()
    return true
end

-- The screens' headroom, asked of macOS once (and again for a screen it didn't know), then `done`
local SCREENS_JS = [[ObjC.import("AppKit"); var s = $.NSScreen.screens, o = [];
for (var i = 0; i < s.count; i++) { var x = s.objectAtIndex(i);
    o.push(x.localizedName.js + "\t" + x.maximumPotentialExtendedDynamicRangeColorComponentValue) }
o.join("\n")]]
local asking = false
local function ask_screens(done)
    if done then table.insert(waiting, done) end
    if asking then return end
    local function finish(found, main)
        asking = false
        -- A screen it still doesn't know stays unknown, not asked about again
        for name, headroom in pairs(screens or {}) do
            if headroom == false and found[name] == nil then found[name] = false end
        end
        screens, main_screen = found, main
        local w = waiting
        waiting = {}
        for _, f in ipairs(w) do f() end
    end
    if platform ~= "darwin" then return finish({}, nil) end
    asking = true
    -- osascript answers in a few tenths of a second; a file waits for it at most this long
    local timer = mp.add_timeout(1.5, function()
        if asking then
            mp.msg.warn("couldn't tell the screens' HDR: they count as HDR")
            finish(screens or {}, main_screen)
        end
    end)
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true,
                              args = { "osascript", "-l", "JavaScript", "-e", SCREENS_JS } }, function(ok, r)
        if not asking then return end
        timer:kill()
        local found, main = {}, nil
        if ok and r.status == 0 then
            for line in (r.stdout or ""):gmatch("[^\n]+") do
                local name, headroom = line:match("^(.-)\t([%d.]+)%s*$")
                if name then
                    found[name] = tonumber(headroom)
                    main = main or name
                    mp.msg.verbose("screen " .. name .. ": EDR headroom " .. headroom)
                end
            end
        end
        finish(found, main)
    end)
end
-- Asked as the player starts; the answer published (follow_screen, further down) for a file that didn't wait for it:
-- one that isn't log (a photo) is set up at once, and when its window came before the answer the screen stayed
-- unknown, counted as HDR: a Motion Photo's HDR rendition went to an SDR screen, tone-mapped grey (2026-11-20, Anton)
local follow_screen
ask_screens(function() if follow_screen then follow_screen() end end)

-- The log curve the source is read with (the workspace plugin's input, from its own file; docs/design/moments-and-workspaces.md
-- "Source and transform"): a curve's id, auto (its metadata's), or nil (nothing set)
local function saved_curve()
    local ws = mp.get_property_native("user-data/workspace")
    if type(ws) == "table" and ws.path == mp.get_property("path") and type(ws.input) == "table" then return ws.input.curve end
    return nil
end

-- The curve chosen by hand, into the source's own file at once: auto when it's the one the metadata says
local function keep_curve()
    local id = (curve == nil or curve == recorded or curve == UW) and "auto" or curve.id
    mp.commandv("script-message-to", "workspace", "input-set", "curve", id)
end

-- The gyroflow plugin's GPU warp (its gpu=auto): the shader of the playing file, put in place of the one before it in the
-- list this plugin builds its own from, so a look chosen later keeps it (an empty name: none)
mp.register_script_message("gyroflow-shader", function(old, new)
    if not base then return end
    local list, done = {}, false
    for _, s in ipairs(base.shaders) do
        if old ~= "" and s == old then
            if new ~= "" then table.insert(list, new) end
            done = true
        elseif s ~= new then
            table.insert(list, s)
        end
    end
    if new ~= "" and not done then table.insert(list, 1, new) end
    base.shaders = list
end)

-- After the file is opened (its metadata is known), before the video output is set up for it
mp.add_hook("on_preloaded", 50, function(hook)
    base, curve, current, announce, recorded, hdr, touched, shown_for = nil, nil, nil, false, nil, nil, false, nil
    local path = clip_path()
    if not path then return publish() end
    base = { shaders = mp.get_property_native("glsl-shaders") or {}, target = {} }
    -- The underwater colour as the clip's (or moment's) transform says, taken before the curve is picked
    local uw_on = uwcolor.file_start()
    for _, opt in ipairs(TARGET_OPTIONS) do base.target[opt] = mp.get_property(opt) end
    local trc, prim
    if not path:find("://", 1, true) then trc, prim = video_color.read(path) end
    if trc then
        -- Log is recorded tagged as SDR: what an HDR file's camera metadata says (an export's) isn't read
        hdr = { trc = trc, prim = prim or "bt.2020", tagged = true }
        -- Signaled as Dolby Vision (a dvvC box): Apple shows it with its RPU, the dv look does too. Profile 8 only (a
        -- base layer in the file's transfer); profile 5 has none, mpv's tone mapping takes it. Tracks aren't selected
        -- yet here: the one mpv will play (--vid, else the first video track that isn't a cover)
        local vid = tonumber(mp.get_property("vid"))
        local picked = nil
        for _, track in ipairs(mp.get_property_native("track-list") or {}) do
            if track.type == "video" and not track.albumart and not picked and (not vid or track.id == vid) then picked = track end
        end
        local profile = picked and tonumber(picked["dolby-vision-profile"])
        if profile == 8 then hdr.dv_signaled = true elseif profile == 5 then hdr.dovi = true end
    end
    -- The curve the clip is saved to play with, by hand (the workspace plugin's view: a curve's id, or auto)
    local saved = saved_curve()
    if saved and CURVE[saved] then curve = CURVE[saved] end
    if not trc then
        recorded = recorded_curve(path)
        curve = (saved and CURVE[saved]) or recorded
        if uw_on and not curve then curve = UW end
        if not curve then
            mp.msg.verbose("not log footage it knows")
            if denoise then mp.set_property_native("file-local-options/glsl-shaders", shader_list()) end
            return publish()
        end
    end
    -- In the look chosen for the screen, once it's known which kind that is
    local function start()
        announce = apply(resolve(chosen[screen()]))
        if announce then mp.msg.info(label(current)) end
    end
    if screens then return start() end
    hook:defer()
    ask_screens(function()
        if base then start() end
        hook:cont()
    end)
end)

-- An HDR file whose container didn't say (not MP4/MOV, or no colr box), from the decoder once it starts: in HDR as
-- it is from then on, unless the user has chosen otherwise. The decoder's, not video-params: the hdr mode's filter
-- tags the video as HLG after it
mp.observe_property("video-dec-params", "native", function(_, p)
    if not base or not p or not HDR_NAMES[p.gamma] then return end
    -- Dolby Vision without a base layer in the container's transfer (profile 5: no colr box) is only seen here, and
    -- only mpv's tone mapping takes it
    if hdr and not curve and p.colormatrix == "dolbyvision" and not hdr.tagged and not hdr.dovi then
        hdr.dovi = true
        if current == "nbcu" then apply("tonemap") end
        return publish()
    end
    if hdr or touched then return end
    hdr = { trc = p.gamma, prim = p.primaries or "bt.2020", dovi = p.colormatrix == "dolbyvision" }
    if curve then mp.msg.info(curve.name .. " in the metadata, but the video is tagged " .. HDR_NAMES[hdr.trc] .. ": not log") end
    recorded, curve = nil, nil
    -- (not said on screen: the panel shows the look)
    if apply(resolve(chosen[screen()])) then mp.msg.info(label(current)) end
end)

mp.register_event("file-loaded", function()
    -- What it plays with is the panel's to show, not said over the clip as it opens
    announce = false
end)

mp.register_event("end-file", function()
    base, curve, current, recorded, hdr = nil, nil, nil, nil, nil
    publish()
end)

-- A look for this file, `sticky`: the one files start in on this kind of screen from now on (an SDR one, on an SDR
-- screen too, unless that's set to hdr)
local function choose(m, sticky)
    if not base then return end
    touched = true
    if hdr and not curve and m == "off" then m = "hdr" end
    if current == m then
        mp.osd_message(label(m), 1.5)
        return
    end
    if not apply(m) then return end
    if sticky then
        local c = m
        if CHOICES[c] then
            chosen[screen()] = c
            if c ~= "hdr" and chosen.sdr ~= "hdr" then chosen.sdr = c end
        end
        publish()
    end
    mp.osd_message(label(m), 2)
end

-- Ctrl+s: the file's next look
local function next_look()
    if not base then return end
    local list = looks()
    if #list == 0 then
        mp.osd_message("Not log, as the camera says: the file as it is (Ctrl+l picks a curve)", 2)
        return
    end
    local i = 0
    for k, l in ipairs(list) do
        if l == current then i = k end
    end
    choose(list[i % #list + 1], true)
end

-- The look to keep when the curve changes: the one the file is in, else what this screen starts in
local function kept_look()
    return resolve(current and current ~= "off" and current or chosen[screen()])
end

-- The next curve for this file, in the look it's in (or the screen's, when it was off or untouched)
local function next_curve()
    if not base then return end
    touched = true
    local i = 0
    for k, c in ipairs(CURVES) do
        if c == curve then i = k end
    end
    curve = CURVES[i % #CURVES + 1]
    local m = kept_look()
    if apply(m) then
        mp.osd_message(label(m), 2)
        keep_curve()
    end
end

-- The window on a screen of the other kind: the file takes that screen's look (an SDR screen's DV SDR becomes Dolby
-- Vision in HDR on an HDR one), unless a look or curve was chosen for it by hand (Ctrl+s, Ctrl+h, L, the menu): that
-- one stays, and only what the panel says about the screen changes. (Until 2026-12-10 every file kept its look:
-- Anton dragged the window to his HDR screen and HDR never came on.) A screen macOS hasn't been asked about yet (just
-- connected) is asked about first
follow_screen = function()
    if not screens then return end
    local name = window_screen()
    if platform == "darwin" and name and name ~= "" and screens[name] == nil and not asking then
        screens[name] = false
        return ask_screens(follow_screen)
    end
    if not base or screen() == shown_for then return end
    shown_for = screen()
    if not touched and curve then
        local want = resolve(chosen[screen()])
        if want ~= current and apply(want) then return mp.msg.info("on this screen: " .. label(current)) end
    end
    publish()
end
mp.observe_property("display-names", "native", follow_screen)

-- The noise reduction on or off: the file's look applied again with it, or without one (not log), the shader alone
local function toggle_denoise()
    if not base then return end
    denoise = not denoise
    if current then
        apply(current)
    else
        mp.set_property_native("file-local-options/glsl-shaders", shader_list())
        publish()
    end
    mp.osd_message(denoise and "Noise reduction on" or "Noise reduction off", 1.5)
end

mp.add_key_binding("Ctrl+s", "sdr", next_look)
mp.add_key_binding("Ctrl+h", "hdr", function() choose("hdr", true) end)
mp.add_key_binding("L", "off", function() choose("off", false) end)
mp.add_key_binding("Ctrl+l", "curve", next_curve)
-- The noise reduction while it plays: no key, no menu item (denoise=yes in dlogm.conf still turns it on)
mp.register_script_message("denoise", toggle_denoise)

-- This file's curve by name, or the one its metadata says (auto: for a file it says isn't log, as it is again; an
-- HDR file in HDR)
mp.register_script_message("curve", function(id)
    if not base then return end
    touched = true
    if id == "auto" and not recorded then
        if hdr then
            curve = nil
            if apply(resolve(chosen[screen()])) then mp.osd_message(label(current), 2) end
            keep_curve()
            return
        end
        if current then apply("off") end
        curve, current = nil, nil
        publish()
        keep_curve()
        mp.osd_message("Not log, as the camera says: the file as it is", 2)
        return
    end
    local c = id == "auto" and recorded or CURVE[id]
    if not c then return end
    local before = curve
    curve = c
    local m = kept_look()
    if apply(m) then
        mp.osd_message(label(m), 2)
        keep_curve()
    else
        curve = before
    end
end)

-- The underwater colour on or off for this file (uwcolor.lua, as its switch changes): only a plain SDR clip,
-- not one given a curve by hand
mp.register_script_message("uw-color", function(v)
    if not base or hdr or recorded then return end
    if v == "yes" and curve == nil then
        curve = UW
        if apply(kept_look()) then mp.msg.info(label(current)) else curve = nil end
    elseif v == "no" and curve == UW then
        apply("off")
        curve, current = nil, nil
    end
    publish()
end)

-- This file's look by name, as Ctrl+s would choose it
mp.register_script_message("color", function(v)
    local off = (v == "off") or (v ~= "on" and not color_off)
    if off == color_off then return end
    color_off = off
    local opts = mp.get_property_native("glsl-shader-opts") or {}
    opts.afp_color_off = off and "1" or nil
    mp.set_property_native("glsl-shader-opts", opts)
    publish()
end)

mp.register_script_message("look", function(m)
    for _, l in ipairs(looks()) do
        if l == m then return choose(m, true) end
    end
end)

-- Sets options in ~~/script-opts/dlogm.conf, the rest of the file as it was; false when it can't be written
local function save_options(values)
    local path = mp.command_native({ "expand-path", "~~/script-opts/dlogm.conf" })
    local lines, done = {}, {}
    local f = io.open(path, "r")
    if f then
        for line in f:lines() do
            local key = line:match("^%s*([%w_%-]+)%s*=")
            if not (key and values[key]) then
                table.insert(lines, line)
            elseif not done[key] then
                table.insert(lines, key .. "=" .. values[key])
                done[key] = true
            end
        end
        f:close()
    end
    for key, value in pairs(values) do
        if not done[key] then table.insert(lines, key .. "=" .. value) end
    end
    local dir = path:match("^(.*)[/\\]")
    if dir and not utils.file_info(dir) then
        mp.command_native({ name = "subprocess", playback_only = false,
                            args = WINDOWS and { "cmd", "/d", "/c", "mkdir", dir } or { "mkdir", "-p", dir } })
    end
    f = io.open(path, "w")
    if not f then return false end
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
    return true
end

-- The dv look's trims changed (from the side panel): the look written with them, its RPU made again by afp-rpu,
-- and the dv look shown with it. Coalesced: while afp-rpu runs, later changes wait, only the last is made
local dv_busy, dv_again, dv_timer = false, false, nil
local function make_dv_rpu()
    if dv_busy then dv_again = true; return end
    if not file_exists(AFP_RPU) then return mp.msg.warn("no afp-rpu at " .. AFP_RPU) end
    dv_busy = true
    local look = load_dv_look()
    local next = look.rpu == "a" and "b" or "a"
    local out = utils.join_path(DV_USER, "look." .. next .. ".rpu")
    local saved = {}
    for k, v in pairs(look) do saved[k] = v end
    saved.rpu = nil
    local tmp = utils.join_path(DV_USER, "look.tmp.json")
    mp.command_native({ name = "subprocess", playback_only = false, args = { "mkdir", "-p", DV_USER } })
    local f = io.open(tmp, "w")
    if not f then dv_busy = false; return mp.msg.warn("can't write " .. tmp) end
    f:write(utils.format_json(saved))
    f:close()
    -- HLG's (8.4), then PQ's (8.1) from the same trims
    local out_pq = utils.join_path(DV_USER, "look." .. next .. ".81.rpu")
    local function done(r)
        dv_busy = false
        if r and r.status == 0 then
            look.rpu = next
            local lf = io.open(utils.join_path(DV_USER, "look.json"), "w")
            if lf then lf:write(utils.format_json(look)); lf:close() end
            dv_user_rpu, dv_user_rpu_pq = out, out_pq
            if DV_LOOKS[current] then apply(current) else publish() end
        else
            mp.msg.warn("afp-rpu: " .. ((r and r.stderr) or "failed"))
        end
        if dv_again then dv_again = false; make_dv_rpu() end
    end
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stderr = true,
                              args = { AFP_RPU, "--look", tmp, "-o", out } }, function(_, r)
        if not (r and r.status == 0) then return done(r) end
        mp.command_native_async({ name = "subprocess", playback_only = false, capture_stderr = true,
                                  args = { AFP_RPU, "--look", tmp, "--profile", "8.1", "-o", out_pq } }, function(_, r2) done(r2) end)
    end)
end

-- The underwater colour's RPU: the dv look's trims (the user's, else the shipped ones) with the chroma weight halfway
-- from theirs to its lowest (the author's 361: 180), so the lights that'd turn lilac on an SDR screen stay light and
-- neutral (Anton, 2026-11-24). Made by afp-rpu when the trims it's made from change (or there's none yet), kept beside the user's look
-- (look.uw.json: what it was made from); until it's there the dv look's own plays
local uw_made, uw_busy = nil, false
local function uw_wanted_look()
    local want = {}
    for k, v in pairs(load_dv_look()) do want[k] = v end
    want.rpu, want.made = nil, nil
    want.chromaWeight = math.floor((tonumber(want.chromaWeight) or 2048) / 2 + 0.5)
    return want, utils.format_json(want)
end
local function make_uw_rpu()
    if uw_busy or not file_exists(AFP_RPU) then return end
    local want, key = uw_wanted_look()
    local meta = read_json(utils.join_path(DV_USER, "look.uw.json"))
    if type(meta) == "table" and meta.made == key and meta.rpu and file_exists(utils.join_path(DV_USER, "look.uw." .. meta.rpu .. ".rpu")) then
        uw_made = { key = key, path = utils.join_path(DV_USER, "look.uw." .. meta.rpu .. ".rpu") }
        return
    end
    uw_busy = true
    local next = (type(meta) == "table" and meta.rpu == "a") and "b" or "a"
    local out = utils.join_path(DV_USER, "look.uw." .. next .. ".rpu")
    local tmp = utils.join_path(DV_USER, "look.uw.tmp.json")
    mp.command_native({ name = "subprocess", playback_only = false, args = { "mkdir", "-p", DV_USER } })
    local f = io.open(tmp, "w")
    if not f then uw_busy = false; return mp.msg.warn("can't write " .. tmp) end
    f:write(utils.format_json(want))
    f:close()
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stderr = true,
                              args = { AFP_RPU, "--look", tmp, "-o", out } }, function(_, r)
        uw_busy = false
        if not (r and r.status == 0) then return mp.msg.warn("afp-rpu (underwater colour): " .. ((r and r.stderr) or "failed")) end
        local mf = io.open(utils.join_path(DV_USER, "look.uw.json"), "w")
        if mf then mf:write(utils.format_json({ made = key, rpu = next })); mf:close() end
        uw_made = { key = key, path = out }
        if curve == UW and DV_LOOKS[current] then apply(current) else publish() end
    end)
end
-- The RPU for an underwater clip now (nil: not made yet for these trims, the dv look's own meanwhile); made if it
-- isn't, unless `peek`
uw_rpu = function(peek)
    local _, key = uw_wanted_look()
    if uw_made and uw_made.key == key and file_exists(uw_made.path) then return uw_made.path end
    if peek then return nil end
    make_uw_rpu()
    return uw_made and uw_made.key == key and uw_made.path or nil
end

-- The user's look changed: saved and its RPU made shortly (sliders send many). With each frame's own L1, the scene
-- levels' offsets go back to neutral: the panel no longer offers them, and they'd shift every frame's L1
local function dv_changed()
    if dv_live() then
        local look = load_dv_look()
        for k in pairs(DV_L3) do look[k] = 2048 end
    end
    publish()
    if dv_timer then dv_timer:kill() end
    dv_timer = mp.add_timeout(0.12, make_dv_rpu)
end

mp.register_script_message("dv-trim", function(key, value)
    local v = tonumber(value)
    local ok = false
    for _, k in ipairs(DV_TRIMS) do ok = ok or k == key end
    if not (DV_OK and ok and v) or (DV_L3[key] and dv_live()) then return end
    load_dv_look()[key] = math.floor(math.min(4095, math.max(0, v)) + 0.5)
    dv_changed()
end)

-- Neutral trims: all of them at 2048, as the user's own look (Dolby Vision's own mapping for the screen, by each
-- frame's L1, nothing added)
mp.register_script_message("dv-neutral", function()
    if not DV_OK then return end
    local look = load_dv_look()
    for _, k in ipairs(DV_TRIMS) do look[k] = 2048 end
    look.useL8 = true
    look.satVec, look.hueVec, look.msWeight = { 128, 128, 128, 128, 128, 128 }, { 128, 128, 128, 128, 128, 128 }, 2048
    dv_changed()
end)

-- Back to the shipped trims (NBCU fit)
mp.register_script_message("dv-reset", function()
    for _, n in ipairs({ "look.json", "look.a.rpu", "look.b.rpu", "look.a.81.rpu", "look.b.81.rpu", "look.tmp.json" }) do
        os.remove(utils.join_path(DV_USER, n))
    end
    dv_look, dv_user_rpu, dv_user_rpu_pq = nil, nil, nil
    if DV_LOOKS[current] then apply(current) else publish() end
end)

mp.register_script_message("remember", function()
    local saved = save_options({ hdr_screen = chosen.hdr, sdr_screen = chosen.sdr })
    local NAMES = { hdr = "HDR, HLG", maker = "the maker's SDR", nbcu = "NBCU's SDR", tonemap = "mpv's tone mapping to SDR",
                    dv = "HDR, HLG+DV", dvsdr = "SDR, HLG+DV" }
    mp.osd_message(saved and ("Log clips start in " .. NAMES[chosen.hdr] .. " on HDR screens, in " .. NAMES[chosen.sdr]
                              .. " on SDR screens (dlogm.conf)")
                   or "Couldn't write dlogm.conf", 3)
end)

-- What the dv look attaches, said before any file plays (user-data/dlogm/dv_rpu): a batch run (the Library's renders,
-- AFP_BATCH) plays none, and has the underwater colour's RPU made for its renders first
if DV_OK and (os.getenv("AFP_BATCH") or "") ~= "" then uw_rpu() end
publish()
