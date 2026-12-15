#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""One-off: the Library's kept probe answers from geotag 10 taken as 11's where the clip's camera is named, so that
raising GEOTAG to 11 (cameras named by their own tags: vs-gyroflow/src/camera_meta.rs) reads again only the clips
whose camera wasn't named, not the whole library.

Why: every answer the probe works out reads ~32 MB of the clip (telemetry-parser's parse_mp4 reads the first and
last 15 MB: vs-gyroflow/src/prefetch.rs). Anton's library is ~4,400 clips on the NAS: all of them again would be
~130 GB from the NAS and ~50 min of the Library's probe worker. Answers of 10 for a named camera are as 11's but for
lens_info.missing (a sentence for a clip with no lens: it comes when the clip is asked again for another reason) and
lens_info.meta (the file's own tags: shown only for a camera named by them, which these aren't).

NOT a feature: run once, by hand, on Anton's computer, with the Library closed, when he says so. Written 2026-12-15.

It lists what it will do and does nothing without --go. With --go the file is copied beside itself first
(probes.json.before-geotag-11) and written whole (a temporary file renamed over it). It deletes nothing.

  python3 tools/one_off/probes_keep_named.py [probes.json] [--go]
"""
import json, os, shutil, subprocess, sys

DEFAULT = os.path.expanduser("~/Library/Caches/io.github.anton-belkin.action-footage-library/probes.json")
FROM, TO = 10, 11


def library_running():
    return subprocess.run(["pgrep", "-x", "ActionFootageLibrary"], capture_output=True).returncode == 0


def plan(known):
    """The entries to take as TO's: from FROM, with a camera named. And how many stay to be asked again."""
    keep, again = [], 0
    for path, e in known.items():
        v = e.get("v") or {}
        if v.get("geotag") != FROM:
            continue
        if (v.get("camera") or "").strip():
            keep.append(path)
        else:
            again += 1
    return keep, again


def main(argv):
    go = "--go" in argv
    args = [a for a in argv if a != "--go"]
    file = args[0] if args else DEFAULT
    known = json.load(open(file))
    keep, again = plan(known)
    print(f"{file}: {len(known)} answers; {len(keep)} of geotag {FROM} with a camera named taken as {TO}'s, "
          f"{again} without one left to be asked again")
    if not go:
        print("nothing written (add --go)")
        return 0
    if library_running():
        print("the Library is open: close it first (it writes this file as it goes)")
        return 1
    shutil.copy2(file, file + ".before-geotag-11")
    for p in keep:
        known[p]["v"]["geotag"] = TO
    tmp = file + ".tmp"
    with open(tmp, "w") as f:
        json.dump(known, f, separators=(",", ":"))
    os.replace(tmp, file)
    print("written; the copy before is", file + ".before-geotag-11")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
