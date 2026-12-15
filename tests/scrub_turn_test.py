#!/usr/bin/env python3
"""The seek bar's picture turned as players show the clip (Anton 2026-12-14: an iPhone clip its file says to turn 180°
showed upside down over the seek bar, and on its side before): afp-scrub (tools/scrub/afp-scrub.c, built here) asked
for a clip tagged 0, 90, 180 and 270 with the turn the side panel asks (scrub.lua: the file's, clockwise, as mpv's
video-dec-params rotate says) gives the picture ffmpeg shows turned as the file says, and the same frame unturned when
no turn is asked (a picture cached for one turn isn't given for another). Skipped without ffmpeg or the libav files to
build the helper.

    python3 tests/scrub_turn_test.py
"""
import os, shutil, subprocess, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
failures, checks = 0, 0


def expect(what, ok, detail=""):
    global failures, checks
    checks += 1
    if not ok:
        failures += 1
        print(f"FAIL {what} {detail}")


def main():
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        print("no ffmpeg: skipped")
        return 0
    tmp = tempfile.mkdtemp(prefix="afp-scrub-turn-")
    try:
        helper = os.path.join(tmp, "afp-scrub")
        b = subprocess.run(["sh", os.path.join(REPO, "tools/scrub/build.sh"), helper], capture_output=True, text=True)
        if b.returncode != 0:
            print("afp-scrub not built here: skipped (" + b.stderr.strip().splitlines()[-1][:120] + ")" if b.stderr.strip() else "skipped")
            return 0
        flat = os.path.join(tmp, "flat.mp4")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30:duration=1",
                        "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "ultrafast", "-g", "1", flat], check=True)
        p = subprocess.Popen([helper], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        n = 0

        def ask(clip, w, h, turn):
            nonlocal n
            n += 1
            out = os.path.join(tmp, f"{n}.bgra")
            p.stdin.write(f"{n}\t{clip}\t0.5000\tkey\t{out}\t{w}\t{h}\t\t{turn}\n")
            p.stdin.flush()
            reply = p.stdout.readline().strip().split("\t")
            if len(reply) < 2 or reply[1] != "ok":
                return None, reply
            with open(out, "rb") as f:
                return f.read(), reply

        def ffmpeg_frame(clip, w, h, autorotate):
            args = ["ffmpeg", "-v", "error"] + ([] if autorotate else ["-noautorotate"]) + ["-ss", "0.5", "-i", clip,
                    "-frames:v", "1", "-vf", f"scale={w}:{h}", "-f", "rawvideo", "-pix_fmt", "bgra", "-"]
            return subprocess.run(args, capture_output=True, check=True).stdout

        def diff(a, b):
            # Mean absolute difference over the colour channels
            return sum(abs(a[i] - b[i]) for i in range(len(a)) if i % 4 != 3) / (len(a) * 3 / 4)

        for ccw in (0, 90, 180, 270):
            clip = os.path.join(tmp, f"turned{ccw}.mp4")
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-display_rotation", str(ccw), "-i", flat, "-c", "copy", clip], check=True)
            r = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream_side_data=rotation",
                                "-of", "csv=p=0", clip], capture_output=True, text=True).stdout.strip()
            # Clockwise, as mpv's video-dec-params rotate says (ffprobe's rotation: counterclockwise)
            turn = (-int(float(r or 0))) % 360
            w, h = (96, 160) if turn in (90, 270) else (160, 96)
            got, reply = ask(clip, w, h, turn)
            expect(f"tagged {ccw}: a picture", got is not None, str(reply))
            if got is None:
                continue
            shown = ffmpeg_frame(clip, w, h, True)
            d = diff(got, shown)
            # (the right turn 9-13 off, the scalers' own difference; a wrong one about 200)
            expect(f"tagged {ccw} (turn {turn}): as players show it", d < 40, f"{d:.1f} from it")
            if turn == 180:
                # The same size unturned: another picture, not the one cached turned
                got0, reply0 = ask(clip, w, h, 0)
                raw = ffmpeg_frame(clip, w, h, False)
                expect("unturned: as decoded", got0 is not None and diff(got0, raw) < 40, str(reply0))
                expect("unturned: not the turned one", got0 is not None and diff(got0, shown) > 100)
        p.stdin.close()
        p.wait(timeout=10)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(f"{checks} checks, {failures} failed")
    return 1 if failures else 0


sys.exit(main())
