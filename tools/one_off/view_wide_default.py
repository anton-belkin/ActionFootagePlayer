#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""One-off: the stabilization's view left to the app's default, Wide, in Anton's gyroflow.conf.

Why: clips with no view saved for them open in Crop on Anton's computer although the app's default has been Wide since
2026-11-26 (3ae47486). His gyroflow.conf (the app's script-opts) has `view=normal` as its very first line: written by a
player from before that change, which saved the view as it was switched (save_options keeps a key's line where it is
and adds new keys at the end, so it was the first key the file ever had). gyroflow.conf's view wins over the plugin's
default, in the player (bundle.lua defaults_bundle) and in the Library's renders (renders.rs defaults_of) alike.
Anton, 2026-12-15: Wide is the default, Crop throws picture away, so only his choice should make it. Set as default
for new clips writes the view again whenever he wants Crop back.

What changes elsewhere: the Library's renders of a clip with nothing saved for it (no view in its .afp.json, no
moment bundle) were made with Crop; their recipe now says Wide, so they show as stale (renders.rs Found.stale) and
render again only when asked. Nothing is deleted.

NOT a feature: run once, by hand, on Anton's computer, with the player and the Library closed (a player still open
keeps Crop as its default and would write it back with Set as default), when he says so. Written 2026-12-15.

It says what it will do and does nothing without --go. With --go the file is copied beside itself first
(gyroflow.conf.before-wide) and written whole (a temporary file renamed over it). Only a `view=normal` line goes:
`view=wide`, a missing view, comments and every other line stay as they are.

  python3 tools/one_off/view_wide_default.py [gyroflow.conf] [--go]
"""
import os, shutil, subprocess, sys

DEFAULT = os.path.expanduser("~/Library/Application Support/ActionFootagePlayer/mpv/script-opts/gyroflow.conf")


def running(name):
    return subprocess.run(["pgrep", "-f", name], capture_output=True).returncode == 0


def plan(lines):
    """The lines kept, and the ones taken out: `view=normal` as mpv's options.lua reads it (no spaces trimmed)."""
    keep, out = [], []
    for line in lines:
        (out if line.rstrip("\r\n") == "view=normal" else keep).append(line)
    return keep, out


def main(argv):
    go = "--go" in argv
    args = [a for a in argv if a != "--go"]
    path = args[0] if args else DEFAULT
    if not os.path.isfile(path):
        print(f"no {path}: nothing to do (the app's default, Wide, plays)")
        return 0
    with open(path, encoding="utf-8") as f:
        lines = f.readlines()
    keep, out = plan(lines)
    if not out:
        print(f"{path}: no view=normal, nothing to do")
        return 0
    print(f"{path}: takes out {len(out)} line(s) view=normal; {len(keep)} kept")
    if not go:
        print("dry run: add --go to write it")
        return 0
    if running("ActionFootagePlayer.app/") or running("Action Footage Library.app/") or running("ActionFootageLibrary"):
        print("the player or the Library is open: close them first")
        return 1
    shutil.copy2(path, path + ".before-wide")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.writelines(keep)
    os.replace(tmp, path)
    print(f"written; the file before is {path}.before-wide")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
