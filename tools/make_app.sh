#!/bin/bash
# tools/make_app.sh <out.app> <binaries> <dlogm_hlg.glsl> [<version>]: builds ActionFootagePlayer.app, with the mpv
# plugins in it. install.sh --apps and tools/make_release.sh use it.
#   <binaries>       a folder with gyroflow-probe, gyroflow-gpu-table, gyroflow-project, gyroflow-export, afp-rpu, afp-cut, afp-meta, afp-catalog, gyroflow-optical
#   <dlogm_hlg.glsl> the HDR shader, baked by tools/cube_to_glsl.py
#
#   Contents/MacOS/ActionFootagePlayer   the app: mpv with the plugins (macos/player.sh), offering the setup at
#                                        first launch
#   Contents/Resources/AppIcon.icns      the icon (macos/icon/, made by tools/make_icon.sh)
#   Contents/Resources/plugins/          the plugins: dlogm (without DJI's LUT, which isn't redistributed: the setup
#                                        downloads it), gyroflow, with the underwater preset as default.gyroflow,
#                                        dji-telemetry, highlights, footage-menu (the right-click menu),
#                                        side-panel (the settings beside the video), agent (notes for an AI agent)
#                                        and any-layout (the keys in a Cyrillic keyboard layout too)
#   Contents/Resources/app.conf          the app's mpv settings (mpv/app.conf)
#   Contents/Resources/VERSION           its version, which the menu shows
#   Contents/Resources/setup.sh         the setup (the welcome card's Set up; setup-offer.lua says to move the app from the disk image first), and the export script
#                                        of the Stabilize + LUT Quick Action
#   Contents/Resources/tools/            what the setup runs
#   Contents/Resources/sample/           with SAMPLE_CLIP (a file, tools/sample_clip.sh's): the sample dive clip
#   Contents/Helpers/, Frameworks/,      with BUNDLE_RUNTIME: mpv, ffmpeg and what they load, and their licenses and
#     Resources/ThirdParty/              sources (tools/bundle_runtime.py)
#
# With BUNDLE_RUNTIME set to Homebrew's prefix (`brew --prefix`), the app also gets Homebrew's mpv and ffmpeg and
# what they load, and Python for the setup, with their licenses (tools/bundle_runtime.py): it then needs no
# Homebrew, and the macOS the bottles were built for. Its mpv is MPV_BIN's when that's set (tools/build_mpv.sh's).
# Without BUNDLE_RUNTIME, the app runs Homebrew's mpv.
#
# Signed ad hoc; the app is read-only once signed (what's yours lives in ~/Library/Application Support/ActionFootagePlayer).
set -euo pipefail
cd "$(dirname "$0")/.."

app=${1:?usage: tools/make_app.sh <out.app> <binaries> <dlogm_hlg.glsl> [<version>]}
bin=${2:?}
hlg=${3:?}
version=${4:-dev}
PLAYER_ID="io.github.anton-belkin.action-footage-player"

rm -rf "$app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res"
install -m 755 macos/player.sh "$app/Contents/MacOS/ActionFootagePlayer"
install -m 644 macos/icon/AppIcon.icns "$res/AppIcon.icns"
# Video files, at rank Alternate: listed in Open With, the default only when made so (setup.sh default)
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ActionFootagePlayer</string>
    <key>CFBundleIdentifier</key><string>$PLAYER_ID</string>
    <key>CFBundleName</key><string>ActionFootagePlayer</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Video file</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array><string>public.mpeg-4</string><string>com.apple.quicktime-movie</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

dlogm="$res/plugins/dlogm"
gyroflow="$res/plugins/gyroflow"
telemetry="$res/plugins/dji-telemetry"
highlights="$res/plugins/highlights"
menu="$res/plugins/footage-menu"
panel="$res/plugins/side-panel"
sdrcheck="$res/plugins/sdr-check"
agent="$res/plugins/agent"
workspace="$res/plugins/workspace"
view360="$res/plugins/view360"
anylayout="$res/plugins/any-layout"
livephoto="$res/plugins/live-photo"
mkdir -p "$dlogm/shaders" "$dlogm/luts" "$gyroflow" "$telemetry" "$highlights" "$menu" "$panel" "$sdrcheck" "$agent" "$workspace" "$view360" "$anylayout" "$livephoto"
install -m 644 mpv/scripts/dlogm/main.lua mpv/scripts/dlogm/dji_color.lua mpv/scripts/dlogm/gopro_color.lua mpv/scripts/dlogm/video_color.lua \
    mpv/scripts/dlogm/uwcolor.lua mpv/scripts/dlogm/uw_estimate.lua "$dlogm/"
install -m 644 "$hlg" "$dlogm/shaders/dlogm_hlg.glsl"
install -m 644 shaders/denoise.glsl shaders/underwater_hlg.glsl "$dlogm/shaders/"
install -m 644 luts/dlogm_hlg.cube luts/gplog_hlg.cube "$dlogm/luts/"
# The Dolby Vision looks and their RPUs (tools/make_dv_rpu.sh)
mkdir -p "$dlogm/dv"
install -m 644 mpv/scripts/dlogm/dv/nbcu_fit.json mpv/scripts/dlogm/dv/nbcu_fit.rpu mpv/scripts/dlogm/dv/nbcu_fit.81.rpu "$dlogm/dv/"
# The other log curves' HDR shaders, from their makers' published formulas (tools/make_hdr_lut.py), and their LUTs
# for gyroflow-export
for curve in dlog gplog2 ilog; do
    python3 -I tools/make_hdr_lut.py "$curve" "$dlogm/luts/${curve}_hlg.cube" >/dev/null
    python3 -I tools/cube_to_glsl.py shaders/log_hlg.glsl.in "$dlogm/luts/${curve}_hlg.cube" "$dlogm/shaders/${curve}_hlg.glsl" >/dev/null
done
python3 -I tools/cube_to_glsl.py shaders/log_hlg.glsl.in luts/gplog_hlg.cube "$dlogm/shaders/gplog_hlg.glsl" >/dev/null
# NBCUniversal's HLG and PQ -> SDR, the NBCU look (its terms allow shipping them), and the HLG one for gyroflow-export
for nbcu in 3-NBCU_HLG2SDR_DL_v1.2:nbcu_hlg2sdr 5-NBCU_PQ2SDR_DL_v1.2:nbcu_pq2sdr; do
    python3 -I tools/cube_to_glsl.py shaders/nbcu_sdr.glsl.in "luts/${nbcu%%:*}.cube" "$dlogm/shaders/${nbcu#*:}.glsl" >/dev/null
done
install -m 644 luts/3-NBCU_HLG2SDR_DL_v1.2.cube luts/5-NBCU_PQ2SDR_DL_v1.2.cube "$dlogm/luts/"
install -m 644 mpv/scripts/gyroflow/main.lua mpv/scripts/gyroflow/export.lua mpv/scripts/gyroflow/platform.lua \
    mpv/scripts/gyroflow/still.lua mpv/scripts/gyroflow/crop.lua mpv/scripts/gyroflow/gestures.lua mpv/scripts/gyroflow/quality.lua mpv/scripts/gyroflow/exportsettings.lua mpv/scripts/gyroflow/settings.lua mpv/scripts/gyroflow/projectwatch.lua mpv/scripts/gyroflow/measure.lua mpv/scripts/gyroflow/compare.lua mpv/scripts/gyroflow/ahead.lua mpv/scripts/gyroflow/dnstep.lua \
    mpv/scripts/gyroflow/sources.lua mpv/scripts/gyroflow/framing.lua mpv/scripts/gyroflow/denoise.lua mpv/scripts/gyroflow/translation.lua mpv/scripts/gyroflow/bundle.lua mpv/scripts/gyroflow/shaders.lua mpv/scripts/gyroflow/gpupath.lua mpv/scripts/gyroflow/camera360.lua mpv/scripts/gyroflow/play.lua mpv/scripts/gyroflow/controls.lua mpv/scripts/gyroflow/gyroflowapp.lua mpv/scripts/gyroflow/steadied.lua mpv/scripts/gyroflow/phones.lua mpv/scripts/gyroflow/cameras.lua mpv/scripts/gyroflow/clipcamera.lua mpv/scripts/gyroflow/steps.lua \
    mpv/scripts/gyroflow/gpu_hold.glsl "$gyroflow/"
install -m 644 mpv/scripts/gyroflow/underwater.gyroflow "$gyroflow/default.gyroflow"
for f in gyroflow-probe gyroflow-project gyroflow-gpu-table gyroflow-export afp-rpu afp-cut afp-meta afp-catalog gyroflow-optical; do
    install -m 755 "$bin/$f" "$gyroflow/$f"
done
install -m 644 mpv/scripts/dji-telemetry/main.lua mpv/scripts/dji-telemetry/telemetry.lua "$telemetry/"
install -m 644 mpv/scripts/highlights/main.lua mpv/scripts/highlights/markers.lua "$highlights/"
install -m 644 mpv/scripts/side-panel/navkeys.lua mpv/scripts/side-panel/welcome.lua mpv/scripts/side-panel/tour.lua mpv/scripts/side-panel/unsaved.lua "$panel/"
install -m 644 mpv/scripts/footage-menu/main.lua "$menu/"
install -m 644 mpv/scripts/side-panel/main.lua mpv/scripts/side-panel/ui.lua mpv/scripts/side-panel/bar.lua mpv/scripts/side-panel/timeline.lua mpv/scripts/side-panel/exportkind.lua mpv/scripts/side-panel/tagchips.lua mpv/scripts/side-panel/notify.lua mpv/scripts/side-panel/notify_client.lua mpv/scripts/side-panel/trace.lua mpv/scripts/side-panel/simple.lua mpv/scripts/side-panel/simpleview.lua mpv/scripts/side-panel/simpleclip.lua mpv/scripts/side-panel/simplepick.lua mpv/scripts/side-panel/simpleout.lua mpv/scripts/side-panel/simpleadv.lua mpv/scripts/side-panel/simplehints.lua mpv/scripts/side-panel/winsize.lua "$panel/"
install -m 644 mpv/scripts/side-panel/scrub.lua "$panel/"
install -m 644 mpv/scripts/agent/main.lua "$agent/"
install -m 644 mpv/scripts/any-layout/main.lua "$anylayout/"
install -m 644 mpv/scripts/live-photo/main.lua mpv/scripts/live-photo/live.lua "$livephoto/"
install -m 644 mpv/scripts/workspace/main.lua mpv/scripts/workspace/workspace.lua mpv/scripts/workspace/link.lua mpv/scripts/workspace/moments.lua mpv/scripts/workspace/cut.lua mpv/scripts/workspace/sidecar.lua mpv/scripts/workspace/transform.lua mpv/scripts/workspace/projectfile.lua mpv/scripts/workspace/projectcache.lua mpv/scripts/workspace/longpath.lua mpv/scripts/workspace/tags.lua mpv/scripts/workspace/librarylist.lua mpv/scripts/workspace/journal.lua mpv/scripts/workspace/registry.lua mpv/scripts/workspace/registry.json mpv/scripts/workspace/folderfile.lua "$workspace/"
install -m 644 mpv/scripts/workspace/places.lua mpv/scripts/workspace/catalogtool.lua mpv/scripts/workspace/common.lua mpv/scripts/workspace/trash.lua mpv/scripts/workspace/momentlist.lua mpv/scripts/workspace/opening.lua mpv/scripts/workspace/momentsave.lua mpv/scripts/workspace/clippreviews.lua mpv/scripts/workspace/cutout.lua mpv/scripts/workspace/viewsave.lua mpv/scripts/workspace/marksjob.lua mpv/scripts/workspace/renders.lua mpv/scripts/workspace/tagging.lua mpv/scripts/workspace/inbox.lua mpv/scripts/workspace/batch.lua "$workspace/"
install -m 644 mpv/scripts/view360/main.lua mpv/scripts/view360/view.lua mpv/scripts/view360/recording.lua mpv/scripts/view360/view360.glsl "$view360/"
# Tells when macOS has an SDR monitor set up as the HDR display it had before: the plugin and its helper, for Apple
# Silicon (on an Intel Mac the helper doesn't run and the plugin stays quiet)
install -m 644 mpv/scripts/sdr-check/main.lua "$sdrcheck/"
swiftc -O -target arm64-apple-macos12 macos/sdr-check.swift -o "$sdrcheck/sdr-check"
# gyroflow-export --photo's HEIC with a gain map (Core Image), next to it
swiftc -O -target arm64-apple-macos12 macos/photo.swift -o "$gyroflow/afp-photo"
# The seek bar's pictures (tools/scrub/afp-scrub.c), on the libav libraries mpv links: with BUNDLE_RUNTIME, that
# prefix's ffmpeg (bundle_runtime.py copies them in and relinks it), which it must have; else this Mac's, and without
# them the bar has no pictures
if [ -n "${BUNDLE_RUNTIME:-}" ]; then
    FFMPEG_PREFIX="$BUNDLE_RUNTIME/opt/ffmpeg" tools/scrub/build.sh "$gyroflow/afp-scrub"
else
    tools/scrub/build.sh "$gyroflow/afp-scrub" || echo "No afp-scrub: the seek bar will have no pictures" >&2
fi

install -m 755 macos/setup.sh macos/export-finder.sh "$res/"
install -m 644 mpv/app.conf "$res/"
echo "$version" > "$res/VERSION"
if [ -n "${SAMPLE_CLIP:-}" ] && [ -f "$SAMPLE_CLIP" ]; then
    mkdir -p "$res/sample"
    install -m 644 "$SAMPLE_CLIP" "$res/sample/"
fi
install -m 644 macos/setup-offer.lua macos/finder-launch.lua "$res/"
mkdir -p "$res/tools"
install -m 644 tools/cube_to_glsl.py tools/make_workflow.py macos/default-app.py shaders/dlogm_lut3d.glsl.in "$res/tools/"

if [ -n "${BUNDLE_RUNTIME:-}" ]; then
    minos=$(python3 -I tools/bundle_runtime.py "$app" "$BUNDLE_RUNTIME")
    /usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersion string $minos" "$app/Contents/Info.plist"
fi

# Inside out: the binaries, then the app, which seals the rest. codesign's errors shown, not its "replacing
# existing signature"
sign() { codesign --force -s - "$1" 2>&1 | { grep -v "replacing existing signature" >&2 || true; }; return "${PIPESTATUS[0]}"; }
for f in "$gyroflow/gyroflow-probe" "$gyroflow/gyroflow-project" "$gyroflow/gyroflow-gpu-table" "$gyroflow/gyroflow-export" "$gyroflow/afp-rpu" "$gyroflow/afp-cut" "$gyroflow/afp-meta" "$gyroflow/afp-catalog" "$gyroflow/gyroflow-optical" \
          "$gyroflow/afp-photo" "$sdrcheck/sdr-check"; do
    sign "$f"
done
for f in "$gyroflow/afp-scrub"; do
    [ ! -f "$f" ] || sign "$f"
done
sign "$app"
