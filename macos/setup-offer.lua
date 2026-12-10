-- Opened from the disk image before the setup ran (macos/player.sh loads this then): a dialog says to drag the app into
-- Applications first, where the welcome card's Set up can make it the app for MP4 videos (side-panel/welcome.lua).
-- Asked from inside mpv, once it runs as the app: an osascript started before it would be taken for the app by
-- macOS, and get the videos opened with it. It used to ask the setup question itself; that's the welcome card's now.

-- Its folder: mpv names the chunk "@<path>"
local res = debug.getinfo(1, "S").source:match("^@(.*)/")

local DIALOG = [[
on run {theMessage, iconPath, okButton}
    set theButtons to {"OK"}
    if okButton is not "OK" then set theButtons to {"Not Now", okButton}
    activate
    return button returned of (display dialog theMessage buttons theButtons default button okButton ¬
        with title "Action Footage Player" with icon (POSIX file iconPath as alias))
end run]]

local function run(args, done)
    mp.command_native_async({name = "subprocess", args = args, playback_only = false,
        capture_stdout = true, capture_stderr = true}, function(_, r)
        done(((r and r.stdout or "") .. (r and r.stderr or "")):gsub("%s+$", ""), r and r.status or -1)
    end)
end

local function dialog(message, ok_button, done)
    run({"osascript", "-e", DIALOG, message, res .. "/AppIcon.icns", ok_button}, done)
end

local MOVE = "To finish installing, drag Action Footage Player into the Applications folder, then open it from " ..
    "there.\n\nIt's running from the disk image now, where it can't be set up."

-- A video opened with the app waits while it asks
local paused = mp.get_property_native("pause")
mp.set_property_native("pause", true)
dialog(MOVE, "OK", function() mp.set_property_native("pause", paused) end)
