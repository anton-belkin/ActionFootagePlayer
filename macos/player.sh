#!/bin/sh
# ActionFootagePlayer's executable (Contents/MacOS/ActionFootagePlayer): mpv, with this project's plugins, as the app
# itself. With MPVBUNDLE mpv runs as the app of a bundle: in the Dock and the menu bar as ActionFootagePlayer, with
# its icon (mpv on its own would put up its own), taking the videos Finder opens with it (Apple Events, which reach
# mpv once it's running: this script execs it). A video opened while one plays takes its place.
#
# The app is whole by itself: mpv gets the plugins in ActionFootagePlayer.app (Contents/Resources/plugins/) and no
# others, and its settings (Contents/Resources/app.conf), with a config folder of its own,
# ~/Library/Application Support/ActionFootagePlayer/mpv/, where the plugins keep what you set (script-opts/). An mpv
# you may also have, its ~/.config/mpv and the plugins install.sh puts there, isn't read: the first time, only the
# plugins' settings are copied over from it. What the plugins can't keep in the app, DJI's LUT and your default
# preset, is in ~/Library/Application Support/ActionFootagePlayer/ too (DLOGM_DATA, GYROFLOW_DATA). mpv is the app's
# own when it has one (tools/bundle_runtime.py: in Contents/Helpers/, with MoltenVK and the setup's Python beside
# it), else Homebrew's. The stabilization is Gyroflow's warp as an mpv shader: it needs mpv 0.42 (or the app's own)
# and vo=gpu-next.
#
# The first time it starts, it offers the setup (Contents/Resources/setup.sh, through setup-offer.lua): the default
# app for MP4 videos, the Finder Quick Actions and DJI's LUT. Once answered, or once set up (setup.sh, install.sh
# --apps), it doesn't again. Started from the disk image, it says to move the app to Applications first, and asks
# when it's started from there.

app=$(cd "$(dirname "$0")/../.." && pwd)
res="$app/Contents/Resources"
data="$HOME/Library/Application Support/ActionFootagePlayer"
# Steady Player's, as the app was called up to 0.3
old="$HOME/Library/Application Support/Steady Player"
[ -d "$old" ] && [ ! -e "$data" ] && mv "$old" "$data"
export DLOGM_DATA="$data/dlogm" GYROFLOW_DATA="$data/gyroflow" AGENT_DATA="$data/agent"

# Downloaded, the whole app carries the quarantine flag, and macOS would refuse the plugin's binaries
xattr -p com.apple.quarantine "$app" >/dev/null 2>&1 && xattr -dr com.apple.quarantine "$app" 2>/dev/null

# mpv's config folder, the app's own. The first time, the plugins' settings come over from mpv's (up to 0.6.0 the app
# read that one)
config="$data/mpv"
if [ ! -d "$config" ]; then
    mkdir -p "$config/script-opts"
    for opts in dlogm gyroflow dji_telemetry highlights footage_menu side_panel agent; do
        from="${MPV_HOME:-$HOME/.config/mpv}/script-opts/$opts.conf"
        [ -f "$from" ] && cp "$from" "$config/script-opts/"
    done
fi
# Started by Finder, the videos come as Apple Events once mpv runs: until then it waits, with its window up. The
# video gets a window of its own (finder-launch.lua), for HDR to engage
[ $# = 0 ] && set -- --player-operation-mode=pseudo-gui "--script=$res/finder-launch.lua"
for plugin in workspace gyroflow view360 dlogm dji-telemetry highlights footage-menu side-panel sdr-check agent any-layout live-photo; do
    set -- "--script=$res/plugins/$plugin" "$@"
done
set -- "--config-dir=$config" --load-scripts=no "--include=$res/app.conf" "$@"
# The menu offers the setup again
set -- "--script-opts-append=footage_menu-setup=$res/setup.sh" "$@"
# And says which version this is
if [ -f "$res/VERSION" ]; then
    read -r version < "$res/VERSION"
    set -- "--script-opts-append=footage_menu-version=$version" "$@"
fi

# The setup is offered in the welcome card (side-panel/welcome.lua's Set up row), not in a dialog. Opened from the disk
# image before it ran, a dialog says to move the app first (setup-offer.lua). Once it ran, DJI's LUT (Ctrl+s, exports
# with --sdr) is fetched in the background when the setup hasn't got it
# Action Footage Library runs it with no window to make a project's clip previews, moments, photos and exports
# (AFP_BATCH: the workspace plugin's batch mode): no setup offered then, and not in the Dock
if [ -n "${AFP_BATCH:-}" ]; then
    :
elif [ ! -e "$data/setup-offered" ]; then
    # Not set up yet (setup.sh writes the mark). Opened from the disk image (or a copy macOS runs read-only,
    # AppTranslocation), the setup can't be done there: it says to move the app first
    case "$app" in */AppTranslocation/*|/Volumes/ActionFootagePlayer*) set -- "--script=$res/setup-offer.lua" "$@" ;; esac
elif [ ! -f "$DLOGM_DATA/shaders/dlogm_lut3d.glsl" ]; then
    "$res/setup.sh" lut >/dev/null 2>&1 &
fi

[ -z "${AFP_BATCH:-}" ] && export MPVBUNDLE=true
# The player's log, a file a run (~/Library/Logs/ActionFootagePlayer/player-<time>-<pid>.log), the last five kept:
# what to look at when something didn't work. It's what mpv says on the terminal, in detail (with the commands run,
# the keys among them), not --log-file: that one takes every shader's source too, hundreds of MB in minutes. Not
# when started from a terminal (it's said there), nor for the Library's batches (their own --log-file)
log=
if [ -z "${AFP_BATCH:-}" ] && [ ! -t 1 ]; then
    logs="$HOME/Library/Logs/ActionFootagePlayer"
    if mkdir -p "$logs" 2>/dev/null; then
        ls -t "$logs"/player-*.log 2>/dev/null | tail -n +5 | while IFS= read -r stale; do rm -f "$stale"; done
        log="$logs/player-$(date +%Y%m%d-%H%M%S)-$$.log"
        # --terminal=yes last: opened from Finder or the Library the player is in pseudo-gui mode, whose profile turns
        # the terminal output off, and the log stopped right there, 8 KB in
        set -- --msg-level=all=v,cplayer=debug --msg-time --quiet "$@" --terminal=yes --input-terminal=no
    fi
fi
contents="$app/Contents"
if [ -x "$contents/Helpers/mpv" ]; then
    # The setup's Python, the Vulkan driver (mpv's HDR output, the warp), and the ffmpeg gyroflow-export runs
    export PATH="$contents/Helpers:$PATH"
    for home in "$contents"/Frameworks/Python.framework/Versions/[0-9]*; do export PYTHONHOME="$home"; done
    export VK_DRIVER_FILES="$res/vulkan/icd.d/MoltenVK_icd.json"
    export VK_ICD_FILENAMES="$VK_DRIVER_FILES" GYROFLOW_TOOLS="$contents/Helpers"
    [ -n "$log" ] && exec "$contents/Helpers/mpv" "$@" >"$log" 2>&1
    exec "$contents/Helpers/mpv" "$@"
fi
for mpv in /opt/homebrew/bin/mpv /usr/local/bin/mpv /opt/local/bin/mpv; do
    [ -x "$mpv" ] || continue
    [ -n "$log" ] && exec "$mpv" "$@" >"$log" 2>&1
    exec "$mpv" "$@"
done
osascript -e 'display alert "ActionFootagePlayer needs mpv" message "Install it with Homebrew: brew install mpv"' >/dev/null
exit 1
