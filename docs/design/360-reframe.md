# 360°: a flat video by looking around

**Status:** built in #166, #171 and #172 (v0.11.0), with #174 carried in by #177 (v0.11.0); parts not built: the "Later" list (keyframes as authoring, subject tracking, moments carrying their part of the recording, a crossfade at projection changes, the latency offset), a named Export flat into _Exports, Shift+E following the chosen export kind.

Design written 2026-11-09; steps 1–5 built in #166, #171 and #172 (v0.11.0), with #174 via #177, see [Steps](#steps). Follows [the 360 architecture](360-cameras.md) and its plan's step 7, which
already exports a flat view along keyframes of the head (`gyroflow-export --reframe`).

## In short

- **Recording the view.** In the side panel's 360° tab, **Record** saves where you look while the clip plays: the
  head's turn, tilt, roll and field of view, frame by frame. Recording again over a part replaces just that part.
- **Relative to what you follow.** The head is recorded, and tidied, relative to what the view follows, the choice
  already made while watching (*Follows*): the way you move, the camera, north or the world. Smoothing relative to
  the camera keeps the camera's turns and smooths only your head on top of them; smoothing relative to the world
  smooths the camera's turns too.
- **Tidying the recording.** Three checkboxes, all undoable: **smooth the turns** (on the angles), **level the
  horizon**, and **hold on what's in the middle**, which smooths by the picture: the motion between frames, measured in
  the view itself. **Play the recording** shows the result before anything is exported.
- **Exporting.** **Export flat** in the same tab renders the recorded view into a normal video. The Output tab has one
  **Export** button with a list beside it: *As it plays (HDR)*, *In SDR*, *360° video* and *Flat, the recording*. The
  360° video and the flat recording are there only for a 360° clip.

How others do it, and why recording comes first here, is in [What others do](#what-others-do).

## What others do

Every maker's app and every editor that reframes 360° keeps the two exports apart:
- a 360° video (equirect with spherical metadata, stabilized, the horizon level), for any 360 player;
- a flat video, where someone decides where the picture looks at every moment.

That decision is made in one of six ways, usually one way per part of the clip:

| Way | Who has it |
|---|---|
| Keyframes with easing per segment | Everyone: Insta360 (7 curves), GoPro, DJI, Premiere/FCP/Resolve plugins |
| Looking around while it plays, recorded | Insta360 Quick Edit, GoPro MotionFrame ("smooth" or "original"), DJI GyroFrame |
| Tracking a subject picked with a box | Insta360 Deep Track, GoPro AI tracking, DJI tracking, PowerDirector |
| Locked to a heading | GoPro POV (the GPS course) and its reverse, Selfie |
| Template moves | Insta360 Movement, GoPro CameraFx |
| AI picking highlights | Insta360 AI Frame |

None of them publishes how its paths are smoothed or tracked. The one open implementation, Reframe360 XL, blends
Euler angles through an easing curve.

**Why recording first here.** The player already turns the view at the screen's rate, ~9 ms from a gesture at 120 Hz,
and the heading modes already do what GoPro's POV does. Recording what the head does is a few hundred lines on top of
that. Keyframes and tracking can come later on the same path format (see [Later](#later)).

## Recording

### In the 360° tab

A new part at the bottom of the tab, **Flat video**, under *Follows*:

```
 Flat video                                   Alt+r
 ┌────────────────────────────────────────────────┐
 │  ●  Record                                     │   (while recording:  ■  Stop · 0:23)
 └────────────────────────────────────────────────┘
 Recorded 0:12–0:47 and 1:05–1:31 · 2 parts
 [ Play the recording ]                    ( on )
 Relative to what the view follows: Way
 ☑ Smooth the turns      [ Light | Medium | Strong ]
 ☑ Level the horizon
 ☐ Hold on what's in the middle (by the picture)
   Measuring… 40 %
 Frame  [ 16:9 | 9:16 | 1:1 ]   Size  [ 1080p | 4K ]
 ┌───────────────────────┐ ┌──────────────────────┐
 │  Export flat          │ │  Export 360°         │
 └───────────────────────┘ └──────────────────────┘
 Undo the last take          Clear the recording
```

Before anything is recorded, the part is just **Record** and a line: "Look around as it plays: what you see becomes a
flat video".

### What recording does

- **Record** (or Alt+r) starts recording at the current position and starts playback if it was paused. Each frame
  shown records the head as it was when that frame was on screen:
  - turn (yaw), tilt (pitch), roll and FOV, in the player's degrees, relative to what the view follows;
  - the projection.

  What the view follows (*Follows*: the way you move, the camera, north, the world) is the recording's own: the
  first take takes the one chosen when it starts, and the head is recorded relative to it. While a take records,
  *Follows* is locked (greyed out, "Recording: following the way"). A later take made under another choice is turned
  into the recording's (below), so a recording is always relative to one thing.
- **Stop** (Alt+r again, or the end of the clip) ends the take. So do pausing, seeking and leaving the 360 view: a
  take is a single stretch of playback. Recording resumes with the next Record.
- **At the clip's end** a take doesn't go on into the next clip of the playlist: the clip stays (`keep-open=always`
  while the take records) and plays again from the recording's start, by the recording. Once that's shown, the clip
  ends into the next one as before.
- **Punch-in.** A take replaces only the time it covers. Recording 0:20–0:30 over a recording of 0:12–0:47 keeps
  0:12–0:20 and 0:30–0:47 as they were. Where two parts meet, the smoothing below blends them; with smoothing off,
  it's a cut.
- **Undo the last take** restores what that take replaced; it goes back one take at a time, up to 20.
  **Clear the recording** asks first.
- **Where nothing is recorded**, the view holds the nearest recorded one, as `--reframe` does with keyframes now.
  Before the first part it holds the first frame of it, and after the last part the last.
- **While recording:**
  - a red dot and the time recorded so far appear in the corner of the video;
  - the chosen frame (16:9, 9:16 or 1:1) is drawn over the view as a light outline, the way crop mode draws its frame,
    so what lands in the video is what's inside it;
  - when the video's own area already has the frame's shape, there's no outline.
- **Paused**, the head turns as always but nothing is recorded, since there's no time to record it against.
  Recording while paused could later mean "hold this frame while the view moves"; it isn't part of this design.

### Playing the recording

**Play the recording** makes the view follow the tidied recording instead of your gestures: a preview of the export,
at the screen's rate, with the options applied. It turns on by itself after a take ends, so you see the result.
A drag, a scroll or a pinch turns it off ("Your view: the recording is paused") and the head is yours again, from
where the recording had it. Record starts from there too.

While the recording plays, *Follows* is the recording's choice: switching it there changes what the recording is
relative to (see [Relative to what](#relative-to-what)). Not playing the recording, *Follows* is the viewer's, as it
is now, and leaves the recording alone.

### Where it's kept

In the clip's own file, `<clip>.afp.json`, beside its marks and saved view:

```json
"view360": {
  "recording": {
    "follows": "travel",
    "parts": [
      { "from": 12.32, "to": 47.10,
        "samples": [[12.32, 0.0, -4.1, 0.0, 100.0, "auto"], [12.36, 0.4, -4.1, 0.0, 100.0], ...] }
    ],
    "tidy": { "turns": "medium", "level": true, "picture": false },
    "frame": "16:9", "size": "1080p",
    "undo": [ ... ]
  }
}
```

- **What a sample holds:** `[t, yaw, pitch, roll, fov]`, where `t` is the clip's own time, and the angles are the head
  relative to `follows`. A sample that also lists a projection marks a change; later samples keep it until the next
  change.
- **Thinning:** samples are thinned as they're written. A sample is dropped where the head moved less than 0.05°
  from a straight line between its neighbours (Ramer-Douglas-Peucker on the angles and the FOV's log). A still head is
  two samples; a 10-minute take of constant looking around is a few hundred kilobytes at most.
- **Undo** keeps what each of the last takes replaced, and the history is cleared when the clip closes.

**Open:** whether a moment made from a recorded part carries that part of the recording (its own `view360` in its
link file). That's natural, but it touches the Library's batches; it's left for after this design.

## Tidying

All of it runs in Rust, in one module (`vs-gyroflow/src/reframe.rs`). The preview and the export use the same code, so
Play the recording shows exactly what Export flat makes.

### Relative to what

Each frame carries, in its stamp, the yaw of every heading mode: the way you move, the camera, north, the world
(`sphere360::Motion` computes the same from the motion data alone, without rendering, as `gyroflow-probe --headings`
does already). What the eye sees is the head on top of the chosen one:

```
q_view(t) = R_up(heading_yaw_F(t)) · R(head_F(t))       F: what the view follows; world axes, gravity down
```

- **Recorded relative to F**, the recording's `follows`, the choice made while watching.
- **Tidied relative to F.** The smoothing below works on `head_F(t)`: the angles as recorded, relative to what the view
  follows. That choice decides what the smoothing keeps and what it takes out:

| Follows | What a smoothed head does |
|---|---|
| The way you move | Keeps the turns of the road (the GPS course), smooths only the head on top of them |
| The camera | Keeps the camera's turns (its heading, smoothed over a few seconds already), smooths only the head |
| North | Keeps the view tied to the compass, smooths the head |
| The world | Smooths everything that turns the view: the camera's turns, the road's and the head's together |

- **Changing it afterwards.** While the recording plays, choosing another *Follows* re-expresses the recording in it:
  `head_G(t) = R_up(heading_yaw_G(t))⁻¹ · R_up(heading_yaw_F(t)) · R(head_F(t))`, per frame, exactly, and `follows`
  becomes G. Untidied, the view is the same frame for frame, so nothing you looked at moves. Tidied, the smoothing now
  works relative to G. So the choice can be tried on the same take: following the camera, then the world, and see which
  smooths the way you want. A take made under another *Follows* than the recording's is re-expressed the same way as
  it's added.
- **Where a mode is unsure** (the way you move while standing, north without a compass fix), its stamped yaw is the
  camera's: the plugin already falls back that way, and so does the head re-expressed in it.
- **Stitched clips** carry no stamp: every mode is the clip's own frame, and `head_F` is just the head.

### Smooth the turns (on the angles)

- **Rotation:** a Gaussian over time on the head's rotation relative to what the view follows (on SO(3)). Its width σ is 0.25 s for Light, 0.6 s for Medium
  and 1.5 s for Strong.
  - Each frame's smoothed rotation is the weighted mean of its neighbours' quaternions, made sign-consistent, then
    normalized. Within a window of a few σ the spread is small, so this matches a proper mean on the sphere to well
    under a degree.
  - Near a part's end the window shrinks to what the part has, so the ends stay where they were recorded.
- **FOV:** smoothed the same way, in log(FOV), so a zoom in and a zoom out of the same factor take the same time.
- **Hard moves:** a deliberate fast turn (a whip pan) is smoothed into a slower one. If that turns out to bother,
  the Gaussian becomes adaptive: narrower where the turn is fast and steady, like a one-euro filter. Measure on real
  recordings first.

### Level the horizon

- The view's roll against gravity is set to 0, so the picture is level whatever the hand did. A roll you meant (a
  barrel roll) is lost while this is on, so it's a checkbox and on by default.
- Every heading frame is level already (a turn about the vertical, gravity from the stamp), so leveling is the
  head's roll set to 0, before the smoothing, whatever the view follows.

### Hold on what's in the middle (by the picture)

The angles say where you meant to look. The picture says what was there. Hand jitter, the camera's own residual
motion and parallax all make what's in the middle of the view drift and shake, even with the angles smooth. This
option makes the path follow the content near the middle, then smooths that.

- **Render** the view along the angle-smoothed path, small: 480 px wide, luma only, every frame, on the GPU, with
  `view360.wgsl` as `--reframe` does.
- **Measure** frame to frame how the middle of the view moved. The middle is the central 40 % of the frame. The
  measure is block matching, from `still.rs` (the clean still frame's motion search): a grid of 8×8 blocks over the
  middle, each block's shift, and the median shift with its spread.
  - The shift is turned into an angle at the view's middle: `dx / f`, `dy / f`, where `f` is the projection's focal
    length at the centre.
  - The confidence comes from the spread and from how many blocks matched.
- **Follow:** the measured angles accumulate into where the content went, and the path is pulled towards it. The
  correction is applied to the head, relative to what the view follows, like the rest of the tidying.
  - Weight by confidence: a frame with a low confidence (a flash, water, the sky, a fast subject across the middle)
    keeps the angle-smoothed path.
  - Never more than 8° from the recorded path, so it can't wander off what you looked at.
  - Smoothed again with the chosen strength, which takes out the matching noise.
- **Cost:** one small render and one match per frame, 2–4 ms on the M1 Pro estimated from `still.rs`'s timings at this
  size. A 10-minute clip at 25 fps is about a minute, run in the background with its progress in the panel
  ("Measuring… 40 %"). The result is cached beside the clip's temp files, keyed by the recording and the options, so
  turning the option off and on again is instant.
- **What it isn't:** subject tracking. It holds on whatever dominates the middle, mostly the scene. A rider crossing
  the middle fast is outvoted by the background or lowers the confidence, so the path is left alone there. Tracking a
  chosen subject is a [later](#later) way of authoring, which can reuse this measurement inside a box.

### When it runs

- **Smooth the turns** and **Level** are instant even on a long recording: a few thousand quaternions. The player
  runs them through `gyroflow-probe --reframe <clip>` after each take and each change of option or of *Follows*,
  which reads the recording and the motion and prints the tidied head per frame, relative to `follows`. The view360
  script plays that back with `follows` as the heading, as the shader composes it now.
- **Hold on what's in the middle** renders, so it runs in the background and the panel shows its progress. Play the
  recording uses the angle-smoothed path until the measurement is done.

## Exporting

### Export flat (the 360° tab)

```
gyroflow-export --reframe recording --size 1920x1080 <clip>
```

`--reframe recording` takes the recording and its tidying options from the clip's `.afp.json`, so the export and the
preview are the same code and the same file. The `"t:yaw,…;…"` keyframes form stays for scripts.

- **Frame and size:** the frame from the tab (16:9, 9:16, 1:1), at 4K (3840×2160, 2160×3840, 2160×2160), its
  short side at most the export's Quality size (since 2026-12-12: the tab's own 1080p/4K choice is gone; Balanced
  makes 1080p).
- **FOV:** the recorded one, measured across the picture's width as in the player. For 9:16 that is the width of a
  standing frame, so a recording made in a landscape window keeps its horizontal FOV and loses the top and bottom,
  as the outline showed while recording.
- **Part:** the recorded parts' span, from the first sample to the last. When the Output tab's start and end marks are
  set (`ab-loop`), the part between them.
- **Look:** the one the clip plays in: HDR as recorded or the SDR look. The same as the Output tab's *As it plays*
  and *In SDR*.
- **Projection:** per sample, as recorded. A change mid-take is a cut on that frame; a crossfade can come later.
- **Name:** `<name>_reframe.mp4`, as now. A named export (Shift+E) goes into `_Exports` with a link back, as other
  exports do.

**Export 360°** beside it is `gyroflow-export --360`: the whole sphere, stabilized, turned into the world and the
heading, with spherical metadata. The recording plays no part in it, as in every other app.

### One Export button in the Output tab

Output had *Export the clip* (HDR, as it plays) and *Export in SDR* as two buttons. It has one Export button with a
list (#171):

```
 Export
 A file of what plays: its source, its transform, in this look
 [ Mark start ]  [ Mark end ]
 ┌──────────────────────────────────┬────┐
 │  Export the clip · HDR           │ ▾  │
 └──────────────────────────────────┴────┘
                                    ┌─────────────────────────┐
                                    │ ✓ As it plays (HDR)     │
                                    │   In SDR                │
                                    │   360° video            │   (a 360° clip only)
                                    │   Flat, the recording   │   (a 360° clip with a recording)
                                    └─────────────────────────┘
 [ Show the last export ]
```

- **The main part** of the button exports the chosen kind. Its label says which: "Export the clip · HDR", "… · SDR",
  "… · 360°", "… · flat". With a part marked, it's "Export the part 0:12–0:47 · flat".
- **The ▾ part** opens the list under the button, drawn over the panel's content (the panel's first popover). A click
  picks a kind and closes the list; Esc or a click outside closes it without a change. The choice is remembered for the session, per
  kind of clip (360 or flat), so a 360 clip opens with what was last used on one.
- **What's listed:**
  - *In SDR*: where the clip has an SDR look (`sdr_look`), as now.
  - *360° video*: only for a 360° clip.
  - *Flat, the recording*: only when it has a recording. Otherwise its line says "Flat: record a view first" and is
    greyed out.
- **Same jobs as before:** the list sets what the existing `script-message-to gyroflow export <how>` gets.
  `how` becomes `hdr`, `sdr`, `360` or `flat`; `sdr` stays as it is, and nothing passed means `hdr`, as now.
- **The panel's UI** (`side-panel/ui.lua`) has a split button (`split_button`) and a dropdown list: the two halves of the button, and
  a list of rows with a check on the chosen one. The list closes when the panel scrolls or the tab changes.
- **The 360° tab's Export flat and Export 360°** run the same two kinds directly, so a 360° clip can be exported from
  where it's being looked at.

### The export itself

`export.lua`'s job (progress in the panel, Cancel, Show the last export) runs `gyroflow-export` with `--360` or
`--reframe recording` for those two kinds. It's the same subprocess and the same progress lines (`--progress`) as
for flat clips.

## Keys

| Key | What |
|---|---|
| Alt+r | Record / Stop |
| Alt+Shift+r | Play the recording on/off |

Alt+r is free in the player's bindings and mpv's defaults. Both can be rebound as `script-binding view360/record` and
`view360/play-recording`.

## What goes where

| Piece | Where |
|---|---|
| Recording, punch-in, undo, sidecar writes | `mpv/scripts/view360/recording.lua` (plain Lua, tested in `tests/view360_test.lua` with recorded sample streams) |
| The 360° tab's *Flat video* part | `side-panel/main.lua`, `view360_part` |
| Split button and dropdown | `side-panel/ui.lua` |
| The Export button's kinds, rows and label | `side-panel/exportkind.lua` (plain Lua, `tests/exportkind_test.lua`) |
| Tidying: re-expressing between heading modes, SO(3) Gaussian, level, picture hold | `vs-gyroflow/src/reframe.rs`, with Rust tests: a synthetic jittered path comes out smooth, a level path stays level, a held subject's drift is taken out in a rendered synthetic sphere |
| `gyroflow-probe --reframe <clip>` | the tidied head per frame, for the player's preview |
| `gyroflow-export --reframe recording` | reads the sidecar, renders through `export360.rs` |
| Export kinds, `how` = hdr/sdr/360/flat | `gyroflow/export.lua` |

## Steps

1. **Recording and playback, no tidying:** Record, Stop, punch-in, undo and the sidecar; Play the recording with the
   raw samples; Export flat through `--reframe recording`. That's already a usable feature.

   **Built** in #166 (v0.11.0), 2026-11-09:
   - `mpv/scripts/view360/recording.lua`: takes, punch-in, undo (20 takes, in memory: not in the file), RDP thinning
     (0.05°, the FOV as 100·ln), the head at any time. A sample's yaw is unwrapped within a take, so playback never
     turns the long way round. In a part the head is a straight line between samples (the FOV in its log) and a
     projection change is a cut at the later sample. Held before the first part (its start), **between parts (the
     end of the one before)** and after the last (its end). Where a take cuts into a part, the remains end 1 ms before
     it and start 1 ms after it, with the head interpolated there, so parts never share a time.
   - `view360/main.lua`: Alt+r (`view360/record`), Alt+Shift+r (`view360/play-recording`), script messages
     `view360-record`, `-play-recording`, `-undo`, `-clear`, `-frame`, `-size`. A sample per `time-pos` change during a
     take. Pausing, a seek (the event, or a jump of more than 1 s), the clip's end and leaving the view end a take.
     The red dot and the time are in the video's top **right** corner: mpv's messages take the top left. Follows is
     locked during a take and while the recording plays (Alt+h and the panel refuse, saying why); a take under another
     Follows is refused ("The recording follows the camera: switch to it, or clear the recording"). Playing the
     recording sets Follows to the recording's. Recording is for a 360 camera's own file only, not a moment playing.
   - Kept in `<clip>.afp.json` as `view360.recording` (`sidecar.lua` now keeps a file that holds only that).
   - The 360° tab: *Flat video* under *Follows*, with Record / Stop · time, "Recorded … · N parts" (parts that touch
     count as one), Play the recording, Frame (16:9, 9:16, 1:1) and Size (1080p, 4K), Export flat and **Export 360°**
     (from step 3), Show the last export, Undo the last take and Clear the recording (a second click within 4 s
     clears). Shown for stamped clips only.
   - `export.lua`: `export flat` and `export 360` run `gyroflow-export` in the same job (progress, Cancel, Show the last
     export), with the look's `--curve` and `--sdr`/`--nbcu`, the A–B part when it's set. Not through the workspace
     plugin's naming (Shift+E's `_Exports`): the file goes where `gyroflow-export` puts it (`stabilized/` by the clip).
   - `vs-gyroflow/src/reframe.rs`: the recording read from the sidecar and the head at a time, the same rules as the
     Lua; `export360::HeadPath` (keys or the recording). `gyroflow-export --reframe recording`: what it follows (over
     `--heading`), the span from the first sample to the last unless `--from`/`--to`, a projection per sample. The 360
     exports now take the look: a log curve's LUT to HLG, or to Rec.709 (`--sdr`, `--nbcu`); colors as recorded
     otherwise. A reframe that isn't 16:9 has its shape in the name (`_reframe_9x16_…`), so two shapes of one part
     don't replace each other.
   - **The FOV of 9:16 and 1:1** is as in the player: across a 16:9 picture at the frame's height. A 9:16 export is
     the middle strip of what was on screen at the same scale (what step 5's outline draws), not the recorded
     FOV across its own width as [Export flat](#export-flat-the-360-tab) says. That reading would show far more above
     and below than was seen, stretched in a rectilinear view.

   **Checked:** `tests/view360_test.lua` (synthetic streams: thinning within the tolerance, the wrap, punch-in, undo,
   holds, projection cuts, the file round trip; the script over a fake mpv: a take ended by a pause, a punch-in ended
   by a seek, Follows locked, a take under another refused, a gesture taking the view back, undo, clear, leaving the
   view), `tests/sidecar_test.lua`, the Rust tests in `reframe.rs`. On screen, the X5 sample, in a copy of the app
   with this branch's scripts and binaries, driven over IPC (the head turned by script messages and an IPC mouse drag,
   not by hand): two takes, the second punched into the first, a third undone; the file beside the clip; played back
   with the recorded head per frame; a drag pausing it; Export flat at 16:9 and 9:16 from the panel's job, the frames
   matching what was looked at; the recording read back after reopening; Alt+r and Alt+Shift+r. Headless: `--360` and
   the look path (`--curve ilog`, with and without `--nbcu`) on a 1 s part.

   **Open:** recording with real trackpad gestures by hand (only IPC-driven so far); a stitched clip (recording works
   but its export needs the 360 camera's file, so the part isn't shown); the named export into `_Exports` with a link;
   I-Log clips' look checked by eye (only the pipeline was run); the recording dot's size on a non-Retina screen.
2. **Smooth the turns and Level**, in `reframe.rs`, with the preview through `gyroflow-probe --reframe`.

   **Built** in #172 (v0.11.0):
   - `reframe.rs`: `Tidy` (`turns` off/light/medium/strong, `level`, `picture`) read from the recording's `tidy`;
     **not there: medium and level**, so a recording from step 1 exports smoothed. `Recording::tidied()`:
     - parts that touch (within 0.1 s, a punch-in's remains) are one run, so where they meet is blended;
     - each stretch of one projection is tidied on its own (a change stays a cut);
     - on a grid of 100 a second: level sets the roll to 0, then the head as a quaternion (`rot_yaw · rot_pitch ·
       rot_roll`, as the shader composes it) and the FOV's log are averaged with a Gaussian (σ 0.25/0.6/1.5 s, ±3σ),
       its σ shrinking to a third of the distance to the stretch's end, so the ends stay where they were recorded;
     - back to angles, the yaw unwrapped along the way, thinned as the player thins (RDP, 0.05°).
     The result is a recording again, so the player plays it with `recording.lua`'s own `head()`.
   - `gyroflow-probe --reframe <clip>` prints the tidied recording as the player keeps one (`{follows, parts, tidy}`), or
     `{error}`. ~0.5 s on the X5 sample (four parts, two of them touching, became two).
   - `gyroflow-export --reframe recording` renders along the tidied path.
   - `view360/main.lua`: after each take, undo, clear, change of how and when a clip opens, it runs the probe (async);
     the samples as recorded play until it answers, and an answer for a recording since changed is dropped. Script
     message `view360-tidy turns off|light|medium|strong|toggle` and `view360-tidy level yes|no|toggle`, kept with the
     recording in the clip's file (toggling the smoothing back on restores the strength chosen before).
   - The 360° tab: *Smooth the turns* (a switch, then Light / Medium / Strong) and *Level the horizon*, under the
     recording's line; "Tidying the recording…" while the probe works.

   **Checked:** Rust tests (angles ↔ quaternions; a steady turn with a 1° 8 Hz shake comes out within 0.1° of the turn;
   a 1 Hz sway kept in part by Light and gone with Medium; the ends kept; level takes out the roll and leaves the rest;
   the yaw continuous past 180°; a punch-in blended, parts apart and a projection change kept apart; the JSON read back).
   `tests/view360_test.lua`: the tidy options kept and read; the probe run after a take with the clip, the tidied path
   played once it answers, a stale answer dropped, nothing run with nothing to tidy, an error playing as recorded.
   Headless: the probe and a 3 s Export flat along the tidied recording of the X5 sample.

   **Open:** the preview on screen and by eye; whether Strong is too strong for a whip pan (the design's one-euro idea).
3. **The Output tab's one Export button** with its list, and Export 360° in the 360° tab.

   **Built** in #171 (v0.11.0), 2026-11-09; Export 360° in the 360° tab came with step 1):
   - `side-panel/ui.lua`: `split_button` (the main part, primary; the ▾ part lit while its list is open, and still
     clickable while the main part is disabled) and `dropdown` + `popover`, the panel's first popover: rows with a
     check on the chosen one, greyed rows that can't be picked, under the button with its right edge at the button's,
     above it when there's no room below, not drawn when the button is scrolled out of sight. It's drawn after
     everything else, the rail too, so it's on top and the mouse finds its rows first.
   - `side-panel/main.lua`: *Export the clip* and *Export in SDR* are one split button; Cancel export in its place
     while exporting, and Show the last export under it, now the panel's width. The list closes on a pick, Esc (bound
     only while it's open), a click anywhere else (on the panel, the bar or the video: the mouse is the panel's while
     it's open, and that click does nothing else), the wheel, another tab, the panel hidden, the button gone (an export
     started) and another file. `script-message-to side_panel popover export` opens it, for IPC tests.
   - `side-panel/exportkind.lua`: the kinds. *As it plays* says what the file will be: "HDR", "HDR + Dolby Vision"
     (the dv looks), "SDR" (the maker's LUT, NBCU, an SDR clip), "log, as recorded"; the button's word is the short
     one. *In SDR* is listed where the clip has an SDR look and doesn't play in it already (it would be As it plays
     twice). *360° video* and *Flat* for a 360 camera's own file only (`stamped`: a stitched clip can't export
     either, as in the 360° tab); Flat greyed "Flat: record a view first" until there's a recording. The choice is
     kept per kind of clip for the session; a kind not listed now (In SDR while it plays in SDR, Flat without a
     recording) makes the button As it plays, and the choice comes back when it's listed again. While a take
     records, the main part is disabled for 360° and flat, saying why. Labels as above: "Export the part 0:12–0:47 ·
     flat".

   **Checked:** `tests/exportkind_test.lua` (the rows for log, HDR, SDR, dv, 360 with and without a recording,
   stitched; the choice falling back; the labels; the split button's places; the list's geometry, its flip above,
   the greyed row, the check, not clipped by the scrolled area, not drawn when its button is out of sight) and
   `tests/sidepanel_test.lua`: `main.lua` itself over a stand-in for mpv, clicked where it drew: ▾ opens, a pick
   sets what `export <how>` gets, a click outside, ▾ again, Esc, a click on the video, the wheel, another tab,
   hiding the panel and an export starting all close it and run nothing else; a 360 clip with its own choice, Flat
   greyed then picked, Cancel export while exporting. Headless renders of the panel (`dump`, over a frame) for a
   flat clip, a 360 clip with and without a recording, and a part marked. On screen (Anton's OK, 2026-11-09), the X5
   sample with its recording in a copy of the app with this branch's panel, the mouse moved and clicked over IPC:
   ▾ opens the list, a row lit under the mouse, 360° picked; a click on the video closes it without turning the view,
   one on the bar's Play without playing; Esc closes it in full screen and stays in full screen; the wheel closes
   it; with A–B at 0:02–0:03, Flat picked: "Export the part 0:02–0:03 · flat" ran `gyroflow-export --reframe
   recording --size 1080x1920 --from 2.000 --to 3.000`, and Cancel export stopped it.

   **After Anton's try (2026-11-09),** in #174, merged through #177 (v0.11.0):
   - A take that reaches the clip's end plays the clip again by the recording, from its start, instead of the
     playlist going on (above, under Stop).
   - Over the side panel and the bar the 360 view's gestures are left alone (`gyroflow/gestures.lua`): the trackpad's
     messages (`macos-gesture-messages`) are off while the mouse is beside the video, so the panel scrolls by the
     wheel and the trackpad as before, and the VO doesn't turn the view by them either. A drag that starts over the
     video goes on into the panel. Turned on from the panel (Look around), they start off.
   - The panel's scroll bar can be held and dragged (and clicked beside the thumb); it's lit while held or under the
     mouse.
   Checked: `tests/view360_test.lua` (the gestures beside the video, the take to the clip's end and by hand, keep-open
   given back), `tests/sidepanel_test.lua` (the scroll bar dragged both ways); the app's mpv headless: keep-open set
   while playing keeps the clip at its end, a seek plays it again, and with keep-open back it ends into the next file.
   On screen by Anton (2026-11-09) in a copy of the app with this branch: all three work.

   **Open:** a click with a real mouse and trackpad (IPC's only so far); Shift+E still exports as it plays, not the
   kind chosen (the key belongs to `export.lua`, the choice to the panel); a part over an hour is cut with an
   ellipsis in the button's label.
4. **Hold on what's in the middle:** the measurement, its cache and its progress.

   **Built** in #172 (v0.11.0), with these changes from the design above:
   - **The measuring** (`gyroflow-export --reframe recording --measure-hold`, `measure_hold`): the view rendered at
     480×270 along the angle tidying, from a 2048-wide sphere, over the recorded span; luma only. The match is on the
     **CPU** (`reframe::measure_shift`), not `still.rs`'s GPU search: 8×8 blocks over the middle 40 %, those with
     nothing in them (sky, open water) left out, each searched within ±10 px **around where the view's own turn moved
     it** (the head's turn and the turn of what it follows, from the frame's stamp), to a fraction of a pixel; the
     median, sure by how many blocks agree with it (within 1 px) and how many had something in them. What's followed
     is **what's left after the view's own turn**: what moved in the world (parallax, what the stabilization left, a
     subject).
   - **The hold** (`reframe::hold`): per stretch, those turns add up, each weighted by how sure it is (nothing below
     0.4 of the blocks agreeing, fully from 0.8), **letting go over 4 s** (so the head comes back to where you looked),
     kept within 8° of the angle-tidied path, the matching's noise smoothed out over **0.1 s** (not the chosen
     strength: that would take out the shake it's there to hold). A screen turn across becomes a yaw over cos(pitch),
     so the horizon stays level. Not for the little planet.
   - **Kept** in the app's cache (`file_cache("reframe-hold")`), keyed by the clip and the angle-tidied path, so a
     change of smoothing or of the recording measures again, and turning the option off and on is instant.
   - **The player:** *Hold on what's in the middle* in the 360° tab (`view360-tidy picture`). The probe says
     `"hold": "needed"`; view360 runs the measuring at background priority, shows "Measuring… N %" from its progress
     file, plays the angle tidying meanwhile, and tidies again when it's done; a change of the recording or of how stops
     it. **An export** with the hold asked for and not measured measures first ("measuring the hold" in its progress).

   **Checked:** Rust tests (a textured picture moved by whole and half pixels and by 24 px around a predicted turn is
   found; nothing to match is not sure; the focal length at the middle; the head's own turn is no shift; the hold
   follows a steady drift, stays within 8°, ignores unsure frames, keeps its start; the cache is keyed by the path).
   `tests/view360_test.lua`: the switch, the probe saying it's needed, the measuring started with the clip, its
   progress, tidied again when done, stopped by a change. Headless on the X5 sample (a ride past a field): 387 frames
   measured in 35 s (**~11 fps**, far from the design's estimate: the sphere's stitching on the CPU dominates; a
   10-minute clip would take ~25 min); an export along the held path; an export measuring first when the smoothing
   changed.

   **Seen on the X5 sample:** the middle is mostly grass close to the road flowing past, so most frames are unsure
   (median 0.19) and add nothing; where enough blocks agree, the hold follows the field and moves the view up to ~6°
   off the smoothed path. That's what it promises (hold what's in the middle), but on a ride it's rarely what you want:
   **off by default**, worth trying on walking and diving clips. **Open:** by eye on screen; the speed (measuring on a
   GPU sphere, or every other frame).
5. **The frame outline while recording**, and 9:16 and 1:1.

   **Built** in #172 (v0.11.0): `view360/main.lua` draws the export's frame over the view while a
   take records **and while the recording plays** (the preview of the export, so it shows what the export keeps): a
   light 1-point edge left and right, what's outside dimmed, in the video's area beside the panel. At the same scale as
   the export (the FOV spans a 16:9 picture's width at the area's height; the frame is that height, its shape's width,
   in the middle), so 16:9 in a 16:9 area draws nothing, and a frame wider than the area draws nothing either. It
   follows the area (the panel opening, the window) and the Frame chosen in the tab; a gesture taking the view back
   removes it. 9:16 and 1:1 exports were already there (step 1).

   **Checked:** `tests/view360_test.lua` over a fake OSD overlay: 16:9 in a 1600×900 area has no outline, 9:16 and 1:1
   their strips, kept while the recording plays (without the dot), following a narrower area, gone with a gesture.

   **Open:** on screen, by eye.

Each step's live check (recording with real gestures, the preview, the exports played back) needs Anton's OK for
the screen.

## Later

- **Keyframes as a way of authoring:** turning a recording into editable keyframes, or the reverse. They share the
  path format; the keyframes are a thinned recording with an easing per segment.
- **Tracking a subject:** a box drawn on the view, the same block matching kept inside the box from frame to frame.
  It writes a part of the recording, so punch-in and tidying apply to it.
- **The heading as a part:** "look along the way here" written into the recording as a part with the head straight
  ahead. Today you get that by recording without moving.
- **Moments of a 360° clip** carrying their part of the recording.
- **A crossfade** where the projection changes.
- **The latency offset:** the recorded head is the one on screen with that frame. If measurement shows the frame on
  screen lags its `time-pos` by a refresh or two, the samples shift by it.
