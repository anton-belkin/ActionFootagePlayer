#!/usr/bin/env python3
# The frame shader (mpv/scripts/gyroflow/framing.lua): on the GPU path a clip as recorded is turned and cut by a shader
# of the plugin's own in the warp's place, so switching the warp on or off never changes mpv's own turn, crop or shape
# (they reach only frames decoded after the change: the frames between showed turned, Anton 2026-12-14). Its picture
# must be the clip as players show it: the shader framing.lua writes, run by libplacebo (ffmpeg's libplacebo filter, as
# mpv's gpu-next runs it), against ffmpeg's own turn of the same frame, for 90, 180 and 270 and with a frame cut to 1:1.
# Needs luajit and AFP_GPU_FFMPEG (an ffmpeg with libplacebo); skipped without them.
# From the repository's folder: python3 tests/gyroflow_frame_shader_test.py
import os, shutil, subprocess, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# framing.lua's frame shader for a decoded frame w x h the file says to turn, the frame's aspect on top
DRIVER = r'''
package.path = "mpv/scripts/gyroflow/?.lua;mpv/scripts/?.lua;" .. package.path
local w, h, turn, aspect, out = tonumber(arg[1]), tonumber(arg[2]), tonumber(arg[3]), arg[4], arg[5]
local props = { path = "clip.mov", ["video-dec-params"] = { w = w, h = h, rotate = turn } }
package.preload.mp = function() return setmetatable({
    get_property_native = function(n) return props[n] end, get_property = function(n) local v = props[n]; return type(v) ~= "table" and v or nil end,
    msg = setmetatable({}, { __index = function() return function() end end }) }, { __index = function() return function() end end }) end
package.preload["mp.utils"] = function() return { join_path = function(a, b) return a .. "/" .. b end, getpid = function() return 7 end,
    file_info = function() return nil end, split_path = function(p) return p:match("^(.*/)([^/]*)$") end, get_env_list = function() return {} end } end
local M = require("framing")
local W = { S = { current_source = { width = w, height = h, rotation = turn } } }
M.install(W)
W.S.frame = { aspect = aspect, orientation = "as-is", rotation = 0, projection = "linear" }
local path, ow, oh = W.framing_shader()
local f = io.open(out, "w"); f:write(tostring(path or ""), " ", ow, " ", oh); f:close()
'''

def main():
    ff = os.environ.get("AFP_GPU_FFMPEG")
    if not shutil.which("luajit") or not ff or not os.path.exists(ff) or not shutil.which("ffmpeg"):
        print("no luajit or AFP_GPU_FFMPEG: skipped")
        return 0
    tmp = tempfile.mkdtemp(prefix="afp-frame-shader-")
    failed, checks = 0, 0
    try:
        clip = os.path.join(tmp, "flat.mp4")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30:duration=0.2",
                        "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "ultrafast", "-g", "1", clip], check=True)
        driver = os.path.join(tmp, "driver.lua")
        open(driver, "w").write(DRIVER)

        def gray(cmd, w, h, first=""):
            r = subprocess.run(cmd + ["-frames:v", "1", "-vf", f"{first}scale={w}:{h}:flags=area,format=gray", "-f", "rawvideo", "-"], capture_output=True)
            return r.stdout if r.returncode == 0 else b""

        def mse(a, b):
            return sum((x - y) ** 2 for x, y in zip(a, b)) / max(1, len(a)) if a and len(a) == len(b) else float("inf")

        TURNS = {90: "transpose=clock", 180: "hflip,vflip", 270: "transpose=cclock"}
        for turn, aspect in [(90, "original"), (180, "original"), (270, "original"), (90, "1:1"), (180, "1:1")]:
            what = f"turned {turn}, {aspect}"
            out = os.path.join(tmp, "out.txt")
            env = dict(os.environ, TMPDIR=tmp)
            subprocess.run(["luajit", driver, "320", "180", str(turn), aspect, out], cwd=REPO, env=env, check=True)
            path, ow, oh = open(out).read().split()
            ow, oh = int(ow), int(oh)
            # As players show it: ffmpeg's turn, then the middle of the aspect
            want_vf = TURNS[turn] + (f",crop={min(ow, oh)}:{min(ow, oh)}" if aspect == "1:1" else "")
            ref = os.path.join(tmp, "ref.mp4")
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", clip, "-vf", want_vf, "-c:v", "libx264", "-qp", "0", "-preset", "ultrafast", ref], check=True)
            want = gray(["ffmpeg", "-v", "error", "-i", ref], 32, 32)
            got = gray([ff, "-v", "error", "-i", clip], 32, 32, f"libplacebo=w={ow}:h={oh}:custom_shader_path={path}:format=yuv420p,")
            if not got:
                print(f"{what}: libplacebo didn't run here: skipped")
                return 0
            unturned = gray(["ffmpeg", "-v", "error", "-i", clip], 32, 32)
            right, wrong = mse(got, want), mse(got, unturned)
            checks += 1
            ok = right < 40 and right * 5 < wrong
            print(f"{'ok  ' if ok else 'FAIL'} {what}: {ow}x{oh}, {right:.1f} from the clip as shown, {wrong:.1f} from it as stored")
            if not ok:
                failed += 1
        print(f"{checks} checks, {failed} failed")
        return 1 if failed else 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

if __name__ == "__main__":
    sys.exit(main())
