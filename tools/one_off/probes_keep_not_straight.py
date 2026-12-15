#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""One-off: the Library's kept probe answers from geotag 12 taken as 13's, except a phone's clips and the clips of
cameras the curated list takes as already straight, where they have no lens of their own. So raising GEOTAG to 13
(the stabilization's crop by the phone's camera: main 1.21, ultra wide 1.18, telephoto 1.27, "Apple iPhone*" in
vs-gyroflow/resources/curated_lenses.json) reads again only those clips, not the whole library.

Its first version (11 → 12, 2026-12-15) was run on Anton's file: GEOTAG 12 took a focal length only for a camera whose
picture is already straight, with one crop of 1.27.

Why: every answer the probe works out reads ~32 MB of the clip (telemetry-parser's parse_mp4 reads the first and
last 15 MB: vs-gyroflow/src/prefetch.rs). Anton's library is ~4,400 clips on the NAS: all of them again would be
~130 GB from the NAS and ~50 min of the Library's probe worker. An answer of 12 is 13's for every other camera: 13
changed nothing else the probe says (the mode a lens is kept for stays the phone's own camera's: lens_db.rs).

Asked again: an answer whose clip is a phone's (lens_info.meta: named by its own tags) or of a camera the lists take
as straight (a key with "from_file" in the built-in list or the user's, "Apple iPhone*" matching every iPhone), and
whose lens comes from nowhere of its own (lens_info.from "", "list" or "database"; not "file", "clip", "own",
"builtin": those come before the list's type and stay).

NOT a feature: run once, by hand, on Anton's computer, with the Library closed, when he says so. Written 2026-12-15.

It lists what it will do and does nothing without --go. With --go the file is copied beside itself first
(probes.json.before-geotag-13) and written whole (a temporary file renamed over it). It deletes nothing.

  python3 tools/one_off/probes_keep_not_straight.py [probes.json] [--go]
"""
import json, os, shutil, subprocess, sys

DEFAULT = os.path.expanduser("~/Library/Caches/io.github.anton-belkin.action-footage-library/probes.json")
BUILT_IN = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "vs-gyroflow", "resources", "curated_lenses.json")
USERS = os.environ.get("AFP_CURATED_LENSES") or os.path.expanduser("~/Library/Application Support/ActionFootagePlayer/curated_lenses.json")
FROM, TO = 12, 13
OWN_LENS = {"file", "clip", "own", "builtin"}


def key(camera):
    """As lens_pick.rs camera_key: lower case, no spaces"""
    return (camera or "").lower().replace(" ", "")


def straight_keys():
    """The lists' camera keys whose types take the file's focal length ("appleiphone*")"""
    keys = set()
    for f in (BUILT_IN, USERS):
        try:
            cams = json.load(open(f)).get("cameras", {})
        except (OSError, ValueError):
            continue
        for name, c in cams.items():
            if any(isinstance(t.get("profile"), dict) and t["profile"].get("from_file") for t in c.get("types", [])):
                keys.add(key(name))
    return keys


def straight(camera, keys):
    k = key(camera)
    return bool(k) and any(k == s or (s.endswith("*") and k.startswith(s[:-1])) for s in keys)


def plan(known, keys):
    """The entries to take as TO's, and how many stay to be asked again."""
    keep, again = [], []
    for path, e in known.items():
        v = e.get("v") or {}
        if v.get("geotag") != FROM:
            continue
        li = v.get("lens_info") or {}
        camera = li.get("camera") or v.get("camera") or ""
        phone = bool(li.get("meta")) or straight(camera, keys)
        if phone and li.get("from", "") not in OWN_LENS:
            again.append(path)
        else:
            keep.append(path)
    return keep, again


def library_running():
    return subprocess.run(["pgrep", "-x", "ActionFootageLibrary"], capture_output=True).returncode == 0


def main(argv):
    go = "--go" in argv
    args = [a for a in argv if a != "--go"]
    file = args[0] if args else DEFAULT
    known = json.load(open(file))
    keys = straight_keys()
    keep, again = plan(known, keys)
    print(f"{file}: {len(known)} answers; cameras taken as straight: {', '.join(sorted(keys)) or 'none'}")
    print(f"{len(keep)} of geotag {FROM} taken as {TO}'s, {len(again)} phone clips without a lens of their own left to be asked again")
    if not go:
        print("nothing written (add --go)")
        return 0
    if library_running():
        print("the Library is open: close it first (it writes this file as it goes)")
        return 1
    shutil.copy2(file, file + ".before-geotag-13")
    for p in keep:
        known[p]["v"]["geotag"] = TO
    tmp = file + ".tmp"
    with open(tmp, "w") as f:
        json.dump(known, f, separators=(",", ":"))
    os.replace(tmp, file)
    print("written; the copy before is", file + ".before-geotag-13")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
