# The Simple panel and the first run

**Status:** agreed with Anton 2026-12-09; steps 1–6 built (#371, #372, #373, #374, #375 and the welcome PR). Prototype and the full tables: https://claude.ai/artifact/U9iEpfoCzaqY4BifrmpTgr
(v6). Build order and PRs at the end.

**Redesign (2026-12-11):** Anton designed the panel again in a clickable prototype and declared it done
(https://claude.ai/artifact/PyzqDBCWYQEqeKTzNKAcMH; the file `reports/simple-panel-prototype.html` in the shared
checkout). It's being built in four PRs; *The redesigned panel* below says what each holds. Where it and the older
sections disagree, the redesign wins.

The side panel gets a second mode, **Simple**, open by default; the switch **Show expert settings** brings the rail of
today's tabs beside it (since Anton's first feedback, 2026-12-10: before, an **All settings ›** link). It is
built for the diver's first evening (the first persona): say honestly what the player can improve in
this clip, what it needs for that, and ask only the one question cameras don't answer.

## Top to bottom

1. **The header:** **Auto** *set up for each clip* (the part's name: the player sets it up by itself). On the right
   `Tab` and ×: × closes the panel, `Tab` next to it says how to open it again. (Before the first feedback: the file
   name and a line with the camera, log and stabilization mode; both said nothing about what the panel does.)
2. **Action Footage Player** block.
   - Its switch shows the clip as recorded when off (the `h` compare, #363).
   - Its lower half is the question **Under water?** *behind a flat port* · `Yes · No`. Air and a dome port bend
     nothing, so a dome is "No"; there is no dome answer.
   - `Auto` is offered only when the file itself knows: Osmo Action 6's depth sensor (in a housing it can't feel
     the water: Auto shows "?" and the question is asked), GoPro Labs DIVE, a drone. Other cameras: Yes or No only.
   - Unanswered, the clip plays as under water (we build for divers) and the block is amber.
   - After an answer: *Same for the whole folder*. A folder's answer covers its clips the file knows nothing about;
     a clip's own answer beats both the file's and the folder's; a file that knows beats the folder's. *forget for the folder* undoes it.
3. **Input data:** one row, one light. Green: enough for everything that's on. Yellow: something that's on lacks
   data. Always collapsed; the arrow opens a fixed list, **the lens, then the motion**, in the order to solve them.
   An item never moves: missing shows a yellow `!` with its action, fine shows a green ✓ in the same place.
   - Lens: *Find the lens automatically* → *Estimate the lens from the picture* · *Pick from the list…*. A lens that
     changes as it goes (HyperSmooth AutoBoost, RockSteady+): "not supported yet" and what to set next dive.
   - Motion: *Estimate the motion from the picture* (no gyro: HERO4, RockSteady, unknown cameras) or *Measure
     HyperSmooth's turn* (HERO7, #346). Both wait for the lens. A clip with both its gyro and motion measured from
     the picture: a switch, *Camera's gyro · From the picture* (see "The motion it's stabilized with" below).
4. **Four rows with a light**, one open at a time: **Colour, Lens correction, Stabilization, Denoise.** A chevron
   after each name says it opens.
5. **Quality:** Fastest · Fast · Balanced · Best (no Auto); "Step down?" when frames drop.
6. **Save photo** (the whole frame) and **Export clip** (*Whole clip · A part* with Start here / End here).
7. **Show expert settings** (a switch): on, the rail of all the parts (Source, Transform, Output…) is beside the panel,
   the Simple part one of them, its icon **AUTO**; off, Simple alone, without the rail, always open. As last left, for
   the app (`~~state/afp-expert`); off at first. Script message `side_panel expert on|off|toggle`.
   *(Removed 2026-12-14 with the whole expert view: see "The expert view removed" at the end.)*

## The lights

Each row first asks whether the aspect is **needed**, then whether there is **enough data**.

| Light | Means |
|---|---|
| green | improved: on and working |
| grey-green ring | not needed: the clip is fine as it is; off by default, can be switched on |
| yellow | on, not working: "On, not working · Needs the lens · see Input data"; Input data turns yellow too |
| amber ring | switched off by the quality step ("Off at Fast quality") |

**A switch is never locked.** Turned on without its data, the row goes yellow; turned off, Input data calms down if
nothing else needs the data.

### Colour

| Clip | Light |
|---|---|
| Log with a curve we have (D-Log M, D-Log, GP-Log, I-Log) | green, the camera's look |
| Not log (GoPro Natural, Normal), under water | green; switch *Correct underwater colour*, on by default, can be turned off |
| Not log above water; HLG/HDR | not needed: "Already in colour" / "Recorded in HDR" |
| Looks like log, curve unknown | yellow, *Pick the curve…* in the row |

Inside: Output *HDR · SDR* (SDR is the NBCU conversion; HDR greyed on an SDR screen).

### Lens correction

Needed only under water behind a flat port. Labs DIVE straightens it in the camera: not needed. It works without
stabilization (`lens-mode corrected` with `view off`). Inside: *Lens* (As recorded, the default; Linear; Stereographic, Equidistant, Equisolid and Orthographic, "fisheye" beside each; a Gyroflow project's own first; under water, last, As recorded with the water's distortion: `docs/design/lens-as-recorded.md`) and *Reduce colour fringes*. A clip the camera steadied
behind a flat port, with no motion data, has its lens corrected alone by default (step 4). ⚠ Still to check on such
clips: the camera moved its picture off the lens's centre, so the port's bending may need the camera's turn too.

### Stabilization

| Where | Camera | Light |
|---|---|---|
| Not behind a flat port | steadied in the camera (incl. HERO12/13 HyperSmooth and AutoBoost) | not needed: the camera's is right in air. **Default off** (step 4): the camera's own picture, lens as recorded |
| Not behind a flat port | not steadied, gyro and lens | green |
| Flat port | Labs DIVE | not needed |
| Flat port | not steadied | needs gyro and lens |
| Flat port | HyperSmooth on HERO12/13 | green: steadied again, the port's turn inside the housing (#345) |
| Flat port | HyperSmooth on HERO8–11 | data exists, the code allows HERO12+ only (#201): lift under water after a check on real clips |
| Flat port | HyperSmooth on HERO7 | turn measured from the picture (#346) |
| Flat port | RockSteady | motion estimated from the picture |
| Flat port | AutoBoost, RockSteady+ (zoom changes as it goes) | yellow, not supported yet |

**iPhones** (Anton 2026-12-15; `gyroflow/phones.lua`, keyed off the model #415 reads from the file's tags): every
iPhone from the 4S on steadies its back camera's video itself in the stock Camera app, always on; the front camera from
the XS and XR on (and the SE of 2020 and 2022). Such a clip is steadied in the camera like an action camera's: the row
says *Not needed · Steadied in the camera (iPhone's own)* with the ring, its switch off as it opens (no motion data
either way: on, it would say it lacks the motion). The file doesn't record whether the stabilization was on: an app
that turned it off (Blackmagic Camera, Filmic) looks the same. Which camera recorded it (front or back) comes with the
lens answer a moment after the clip opens; until then the back camera's is assumed, and an older phone's front camera
then gets its switch back as any clip's. An iPhone unanswered doesn't play as under water (an action camera does).
The water question, once answered *No* for the camera (the hint's and the panel's *Never under water with this camera*, or *Same for every clip of
this camera*), isn't asked again for its clips: `afp-cameras.json`, docs/reference/files-and-formats.md.

Advanced stabilization has *Estimate motion from the picture* for every clip but a project's, whatever motion it has
(Anton 2026-12-15): measured, a clip with its own gyro plays with the measured motion, the gyro kept to choose in Input
data › Motion; *Make a Gyroflow project…* stays the last step.

### Denoise

Needed when ISO, **watched while playing**, ever crosses the camera's threshold for its mode (a lower threshold when
the camera didn't steady, since its own noise reduction then copes less; the lowest under water, 200, where open
water shows the grain at almost any ISO). Once crossed, it is remembered for the clip.
No ISO in the file: not needed. A clip the camera steadied may denoise without motion data. An iPhone's by its model
(Anton 2026-12-15): the iPhone 5 and older always need it, *Stronger* (the 5c too); the 5s, 6 and 6s (their Plus, the
first SE) need it as usual; from the 7 on the phone cleans its video itself: not needed, *The phone denoised it*. As the
clip opens with nothing saved for it, the denoise is set so, and that's what it opened with (no Save for it). Thresholds are still to
be measured per camera. Inside: the ISO line ("ISO reached 1600 at 0:09: over 800…") and *Stronger*.

**Without the stabilization** (Anton 2026-12-14: "sometimes the camera is mechanically still; off by default, but not
forbidden; the warning that it may not work can stay"). With the Stabilization off, or nothing to stabilize with (no
motion data; a lens profile or none), the Denoise is off as the clip opens, whatever the ISO says, unless it's saved on
for the clip. Switched on, it runs on the picture as recorded: the warp's `plain` mode, nothing turned or smoothed,
the denoise after it matching each frame to its neighbours by its own search on the picture (as it does around the
gyro's prediction when stabilized), so a camera that stayed still, or only trembled, is cleaned; one that moved isn't,
and moving things keep their own pixels as always. Its light is yellow: "On · camera must stay still". A clip with no
lens profile goes through a neutral lens (`load_manager_as`: no distortion, centre in the middle; with the lens left as
recorded each pixel is read where it is, `tests/plain_lens.rs`). Exports take the same (`lens` `plain` in the settings,
`--lens-plain`). Not for a clip the camera steadied, a drone's or Labs DIVE: their picture is steady, the denoise on by
the ISO and green as before. 360° clips as before.

![Denoise without the stabilization, before and after: a dive clip with the Stabilization off, a phone's clip](../img/simple-panel/redesign16-denoise-without-stab-before-after.jpg)

## Hints over the video

The worst case is a closed panel: the person never sees the question and the clip quietly plays wrong. So the player
gives hints, one at a time:

1. **Water.** When the player can't tell where the clip was shot and no folder answer covers it: "Under water,
   behind a flat port?" · `Yes · No` answered in place, a checkbox *Remember for this folder* (on by default), *More
   settings…* (the only thing that opens the panel, with the question highlighted), × for this clip, *Don't ask in a
   hint again*.
2. **What's missing**, once the water is known and something that's on lacks data: "This clip can be improved · It
   needs your attention:" and one line per gap, said as the gain: "Steadier once the camera's motion is measured
   from the picture, about 25 s", "Straighter and steadier next dive, with HyperSmooth On instead of AutoBoost".
   Only *Details…* (panel open, Input data open and highlighted) · *Ignore* · *Don't ask again*.

## What has to exist first (checked on origin/main 2026-12-09)

- `in_camera` (probe `stabilized_in_camera`) is not published in `user-data/gyroflow`; ISO is read by
  dji-telemetry but not published. Both are needed by the lights.
- There is no per-folder setting anywhere, and no dome setting (fine: dome = No). **Decided 2026-12-09:** the folder's
  answer lives in a small file beside the clips, `.afp-folder.json` (`{ "underwater": "yes" | "no" }`), so it travels
  with the footage like the clip's own sidecar; it goes into `docs/reference/files-and-formats.md` with step 2.
- notify.lua cards have no buttons or checkbox; the hints need them.
- The master switch is #363's `afp-compare`; #358's welcome.lua waits for `M.COMPARE_KEY = "h"`.

## Build order

1. **Facts and the model** (this PR). `user-data/gyroflow/in_camera` and `user-data/dji_telemetry/iso` ({ max, at }:
   the highest ISO seen while playing; ISO is now always read). `side-panel/simple.lua`: need / missing / lights /
   Input data / hint lines, with the ISO thresholds (placeholders until measured; Lua only, so not in
   `registry.json`); `tests/simple_test.lua` covers every case above. Remembering a crossing for the clip across
   sessions comes with the view (step 2).
2. **The Simple view** (built, stacked on #371 and #363): `side-panel/simpleview.lua`, the panel's first part and its
   default; × and Tab; the water question in the player's block, kept for the clip (`workspace input-keep`) and for
   the folder (`folder-set`, `.afp-folder.json`, read by playback and by gyroflow-export's Auto, so by the Library's renders and the stream); Input data; the
   four rows with their switches. `user-data/dji_telemetry/water` (in/out/unknown, seen while playing) answers Auto.
   Until step 3's hints ask, an unanswered clip plays as it did (above water where the camera doesn't say), and the
   panel says so. Not yet: Quality steps (5), Export's Whole clip · A part, the Colour row's HDR · SDR.
3. **Hint cards** (built): notify.lua's `hint` kind (buttons, links, a box, ×, the answer back to the asker);
   `side-panel/simplehints.lua` shows the two hints, one at a time, 1.5 s after a clip opens, none while Simple is
   open or for a photo; a camera that records the water is heard first (its telemetry), asked only once it says
   "out of water". × and Ignore hold for the clip this session; Don't ask again on this computer
   (`~~state/afp-simple-hints.json`). With the hints, an unanswered clip from an action camera (motion recorded or its
   own stabilization known; not a drone) **plays as under water** (gyroflow bundle.lua), where gyroflow.conf leaves
   `underwater=auto`. gyroflow-export's Auto (the Library's renders) keeps the preset's for unanswered clips:
   **decided by Anton 2026-12-09**, so a land clip nobody answered isn't rendered with the underwater lens.
4. **Behaviour** (built): `gyroflow/steadied.lua` decides, for a clip the camera steadied (in_camera), as it opens
   and again once the water is known (Action 6 telemetry, the hint's or the panel's answer), never over what's saved
   for the clip or changed by hand: above water the camera's own picture (not steadied again, lens as recorded);
   under water steadied again where there's motion (HERO12+), else the lens alone corrected. Not for a Gyroflow
   project or measured motion (asked for). The denoise without motion data: the warp's new lens mode `plain`
   (vs-gyroflow LensMode::Plain: nothing smoothed, lens as recorded, no zoom, the lens's centre put back) carries
   the picture unchanged, so the denoise after it runs; Gyroflow's kernel moves no pixel by more than 0.0005 px
   (tests/plain_lens.rs, an Action 6 RockSteady clip, in air and under water); gyroflow-export copies the frames
   through as they are (its CPU engine reads a fraction of a pixel off, which rang at the edges). Checked on that clip
   (2 s at 60 s): plain without the denoise is bit for bit the untouched picture; with it the noise in flat parts is
   22–35 % lower, 99 % of the detail kept, no seam at the edges (the same denoise with the measured motion: 15–21 %).
   Only for camera-steadied clips: their frames already line up, which the denoise's own motion search relies on
   without a prediction.
5. **Quality steps** (built): `gyroflow/steps.lua`. Each step is a set of this computer's Performance & Quality
   settings, written to gyroflow.conf at once (`script-message quality-step <step>`):

   | | Fastest | Fast | Balanced (default) | Best |
   |---|---|---|---|---|
   | render size (`resolution`) | 720 | 1080 | auto: the screen, up to 1080p with the denoise | display: the screen |
   | denoise (`temporal_denoise`) | off | off | light; a clip with Stronger gets full's 5 frames | full |
   | edges | off | smooth | sphere | sphere |
   | colour fringes (`chromatic_skip`) | left | left | taken out | taken out |

   - The step isn't stored. It's read back from those settings and published as `user-data/gyroflow/quality_step`. A
     setting changed in the expert settings leaves no step picked: the panel says "set one by one".
   - The default `temporal_denoise` is now light, so the defaults are Balanced (**confirmed by Anton 2026-12-10**). Library renders take the same default
     from registry.json. A gyroflow.conf that says full keeps full.
   - Light with Stronger runs full's 5 frames, in the player (denoise.lua) and in gyroflow-export.
   - The panel's Quality row shows what the step leaves off. At Fast and Fastest the Denoise row's light is the amber
     ring "Off at Fast quality", and so is the colour fringes' line.
   - **"Step down?"** (quality.lua): frames dropping for more than 2 s at a step with one below it brings a card over
     the video: *Step down to Fast* · *Keep playing* · *Don't ask again*. Playback goes on. Off the steps, or without
     the side panel, the old list is shown with playback paused.
6. **Welcome v2 and the tour** (built, on #358). `side-panel/welcome.lua`: one card in the window when nothing plays,
   no system dialog:

   - two tiles: *Show me on a sample dive* (when the app carries the sample: copied to Movies › Action Footage Player,
     played here at once, the tour started on it) and *Open my own clip…* (the system's file dialog; dropping a clip
     on the window works as before);
   - the row *Open my camera's clips here* with **Set up** (Mac app only): `setup.sh all` run from the card; whether
     it's set already is asked of `setup.sh is-default` (read-only), so the row says **✓ Set**; what went wrong is said
     under it. The first-launch setup dialog is gone: `setup-offer.lua` now only says to move the app out of the
     disk image;
   - links: *Camera settings for your next dive* (the divers' page), *Send feedback*.

   `side-panel/tour.lua`: the sample loops, the panel opens on Simple, the clip is shown as recorded (colour and lens
   on, stabilization and denoise off), and a coach card at the video's bottom left takes it in 7 steps, the part of
   the panel each is about outlined (simpleview's `tour_hl`): turn the player on, press Stabilization, press Denoise
   (these wait for the switch, then go on 0.9 s later), Stronger, the lights, Quality, your own dives (Set up again,
   Done, Camera settings, Send feedback). *Skip the tour* and *Done* leave every switch on.

   The panel shows by default now (`side_panel.conf` `shown=yes`), and Tab or × is remembered
   (`~~state/afp-panel`).

   **First feedback (Anton 2026-12-10, on the sample):**
   - **Colour** off and on again left the window dark: the switch ran L's off (the target changes, the screen leaves
     HDR) and then Ctrl+h (the hdr look, kept as the screen's choice), not the look it was in. Now it's dlogm's
     `color off|on`: the log conversion alone, through the look shaders' as-recorded branch (`afp_color_off`, as
     compare's `afp_recorded`), the look and the screen's mode kept, at the next frame, nothing reloaded. An export
     or photo with it off is made as with look off.
   - **The frame moved on** with each switch, paused. A switch writes a new warp; its table arrives while the denoise
     refills its frames around the paused one, which plays them unpaused (frame-step N). The table kept ahead of
     playback (gpupath.lua) took that for playing, held it to wait for the motion data and, letting go, unpaused: the
     clip played on. Those frames count as paused now (denoise.lua's `W.dn_frames_playing`). Checked in a window on
     the sample, paused at 8 s in Wide: Lens, Stabilization, Denoise and Colour each off and on again come back to the
     same frame, still paused.
   - **Stabilization** on again went to Crop (`view normal`) from Wide: now `view on`, the view it was in.
   - **Second round (Anton, same day, on the installed build):**
     - "D-Log M to SDR" on the HDR screen: the row said SDR for every look but `hdr`, the Mac's default `dv`
       (HLG + Dolby Vision, macOS tones it down on an SDR screen) included, and read as EDR being off. The row now
       says the look: to HDR · Dolby Vision, to HDR, to SDR · Dolby Vision, to SDR. The look stays as it was on
       another screen (tried following the screen for a build; Anton: keep the HDR default, macOS does the rest).
     - The master switch ran the picture on: as recorded is the newest decoded frame, the denoise's `after` frames
       past the one shown. Paused, the clip is sought to the shown frame first, and back the ring starts again there.
     - Denoise on (Stronger too) or Lens on with stabilization off, paused: the new ring wasn't filled, as nothing
       had to be sought, so the picture stayed uncleaned until it played. Filled now; and a switch landing during a
       fill re-pauses, as a seek does (mpv kept the steps left and ran on).
     - Checked in a window, paused at 8 s with Stronger: the three come back to the frame they were on, cleaned.
   - **Third round (Anton, same day):**
     - The sample is its first 12 s (afp-cut, lossless, 24 MB; the `sample-clips` release asset replaced) and always
       loops, in the tour or not.
     - Rows: Colour, Stabilization, Lens correction, Denoise. The tour starts with the lens off too and has it as a
       step of its own after Stabilization ("Steady" → Press Lens correction → "Straight, and now you see the grain"):
       8 steps.
     - The panel is away while the welcome card shows; the next file brings it back as it was.
     - "Show panel on startup" switch under "Show expert settings" (~~state/afp-panel); Tab, × and the menu no longer
       change it. The right-click menu has "Show panel" first, ticked while it shows (put into select.lua's menu-data).
   - **Fourth round (Anton, after the merge):** "Reduce colour fringes"; Stabilization has Crop · Wide (the view
     it's in, or was in when off) above Weak · Medium · Strong, and "Lock the horizon" where the motion has gravity in
     it (gyro data, not a project's, not measured from the picture); Lens correction has the Projection drop-down;
     Fastest fills the edges with the frame's edge spread (smooth), as Fast does, never black.
   - **Telemetry (Anton, same day):** a fifth row, *Telemetry*, last: its switch is the overlay's (dji-telemetry's
     `toggle`, for this clip and the next). Open: *Depth* under water / *Height* above it (a drone's height, else the
     altitude), *Photo* (the exposure line: ISO, shutter, aperture, EV, white balance) and *Speed*; the rest stays in
     the expert settings. Input data lists *Telemetry* third: ✓ when the file has it, a dash when it hasn't and it's
     off (never yellow), ! when it's switched on and there's none. Lacking telemetry is never a hint: nothing to do.
   - **Saving (Anton, same day): explicit.** A clip opens with what's saved for it (`<clip>.afp.json`), else the
     defaults; nothing tried on one clip follows to the next (gyroflow `session-reset` at each clip's end; not when
     the gyroflow plugin plays the same clip again, a lens applied or its motion measured: `user-data/gyroflow/again`,
     and the changes made by hand since it opened go with it over a saved bundle, Anton 2026-12-15). What
     differs from that (the transform and the input: user-data/workspace `changes`) shows *Save changes* · *Undo
     changes* under the rows; with nothing changed, *Reset to defaults* (the defaults played: a change to save or
     undo). Before the clip goes with changes (its end: keep-open always while there are any; q, Q, the window's
     close button, > < Enter, the media keys), it pauses and asks "Save the changes to this clip?" Save · Don't save ·
     Cancel (unsaved.lua). The master switch isn't a change. With the expert settings on nothing is asked: their own Save, Auto save and session stay.
     Also caught (round 5): a clip opened from Finder or the Library over one with changes (mpv's own handling of
     opened files, `input-builtin-drag-and-drop`, is off while there are changes; unsaved.lua takes `dropped-files`
     and loads them as mpv would after the answer; subtitles and files queued after it aren't asked about), and
     Cmd+Q, the Dock icon's Quit and logging out (mpv patch 0017 puts CLOSE_WIN for them).
   - **What shows is saved too (round 5):** the clip's file keeps `show` beside `view`: `color` (log clips: the
     conversion on or off) and `telemetry` / `telemetry_fields` (the overlay and its lines, "auto": each clip's
     own; where the file has telemetry). Counted in the changes, written by Save, put back by Undo and Reset to
     defaults, applied as the clip opens; at a clip's end (expert settings off) Colour goes back on and the overlay
     to dji_telemetry.conf's defaults (`reset`). The Telemetry row's switch sets the overlay outright (`show`), so it
     can be switched on where there's none: only then is it yellow (`asked`). A fourth line, *In or out of water*.
   - **Telemetry lines (Anton, same day):** switched off, the overlay goes (it stayed: `show` forgot what it had
     drawn before taking it away). Inside, only the lines the clip has: the plugin always reads the values of
     depth, altitude, height, water, exposure and speed, and publishes `has` once the clip is read; none: "Nothing
     more to pick in this clip". The lines are checkboxes at the left (Ui:checkbox, 24 px a row), not switches: what to show, apart
     from the improvements' switches above them.
   - **Round 6 (Anton, same day):** Lens's line says the projection and the fringes ("Linear · fringes reduced",
     "· fringes kept"); Reduce colour fringes shows off and can't be switched above water (it never acted there).
     Colour's line says what the clip is in even as recorded ("SDR · as recorded", "HDR (HLG) · as recorded",
     "SDR · underwater colour"); inside, an *Underwater colour correction* box where the clip can have it (plain
     SDR), on by itself only for a GoPro's SDR clip under water (uwcolor.conf `on=auto`, following the water answer
     until it's switched by hand or saved). Next / Previous clip from the panel, the bar and the menu (and Cmd+← / →)
     ask about unsaved changes as the keys do (unsaved.lua `run`, `leave`).
   - **Tour:** two more steps before the last, *The camera's mark* (the yellow mark on the bar where the camera's
     button was pressed; the sample's mark moved to 8 s, inside the 12 s) and *Keep the best of it* (Save photo,
     Export clip, outlined): 10 steps.
   - The header, the clip's line, the rows' chevrons, **Show expert settings** and the AUTO icon: above.

   The sample's ISO is 236–400, under the old placeholder (800), so its Denoise row said "not needed" while steps 3–4
   say the water is grainy. **Anton 2026-12-10: lower the threshold.** Under water it's now 200 for every camera
   (`simple.lua` ISO_THRESHOLDS `water`; the grain shows on open water at almost any ISO), still a placeholder until
   measured.

## The redesigned panel (prototype of 2026-12-11)

Only what the player already does, put in new places, with the prototype's English wording. Four PRs:

1. **Home, navigation, This clip, Playlist, the bar's two buttons** (this PR).
   - The header: **Auto** *set up for each clip* and `Tab`; no × (Tab and the bar's Adjustments button close it). A
     view opened over Home has "‹ Home" and its title. The expert settings' parts opened from Home without the rail
     get the same header, "‹ Home" back to Simple.
   - **The clip strip** on top: five stars (`workspace tag-rate`; the one given again: none), ✓ Pick, ✕ Reject
     (`tag-pick`), and its moments and tags (three, then +N), which open **This clip**. One line while the question
     shows (Pick, or Reject when rejected), two once it's answered.
   - **Under water?** *behind a flat port*: a card on top until the clip has its own answer (Auto included) or the
     folder has one, for every camera except a Gyroflow project's; Auto offered where the camera senses water, but
     nothing is chosen (Anton 2026-12-11), the caption amber: "Not answered: goes by Auto, the camera felt the
     water" / "plays as under water. This camera doesn't sense water". Answered, it moves into Input data.
   - **Input data**, collapsed, *Complete* / *Incomplete*: Under water (once answered; *Same for the whole folder* /
     *Forget for the folder* under it), Lens (*Change*: the lens dialog; unknown: *Find the lens…*), Motion (none:
     *Estimate the motion from the picture*, blue once the lens is known), Orientation (a grey tick while as
     recorded), Telemetry, Colour profile (*+ Add log curve* when it isn't log). The links are at the right edge
     (text is measured by an estimate). *Change* for water, orientation and the curve opens the Source part until the
     pickers (PR 2).
   - **Enhancements**: the player's switch (`afp-compare`, h) as a row right above the blocks, "all on as set below"
     / "off: as the camera recorded".
   - Five blocks, **Colour, Stabilization, Lens & frame, Denoise, Telemetry**. Lens & frame's line: projection, "CA
     removed / kept / off at this quality" under water, the frame's aspect and ▭ (▯ upright). Inside: Crop · Wide (Wide
     by default, Anton 2026-12-15: Crop throws picture away, so only a choice makes it),
     Weak · Medium · Strong, *Horizon lock*; Projection, *Remove chromatic aberration*; *Strong*; the telemetry
     lines. Each open block ends with its *Advanced … settings ›*, for now the expert part holding them (Output, or
     Underwater colour for a plain clip; Transform; Performance & Quality; Telemetry).
   - **Save · Revert** when something changed, else *Reset to defaults*; under it *Set as default for new clips*
     (`gyroflow remember`: stabilization, lens & frame and denoise together).
   - **Quality: Fastest · Balanced · Best · Custom.** Fast and anything set one by one read as Custom, with a line
     of what it is ("Screen · denoise light · CA removed") and *Edit ›*; Custom opens Performance & Quality for now.
   - Save photo, Export clip, Show expert settings, Show panel on startup, as before (the photo and export panels:
     PR 3).
   - **This clip**: Rating (stars, Pick · Unrated · Reject), Tags (chips, × takes one off, *+ Add tag*), then the
     Project part's **Marks of this clip, Moments of this clip, Selected part** exactly as they are (main.lua's
     `moments_section`; Anton: don't redesign them now), **In the folder** (Clip N of M, ‹ Previous clip · Next clip
     ›, Autoplay next, Loop the clip) and **Project** (Open in Action Footage Library, Show all moments). The clip's
     comment is the Library's alone: not here.
   - **Playlist** (F8): the Playlist part as it is, with a header in Simple's look.
   - **The bar**: two buttons at its right, *Playlist* (F8) and *Adjustments* (Tab); the one whose panel is open is
     lit, and pressing it closes the panel. Tab from the Playlist brings Simple (Home).
   - The tour's words follow: *Turn on Enhancements*, *Press Lens & frame.*, *Strong*, *pick Fastest*.
   - `script-message-to side_panel simple view home|clip | row <aspect>|none | input open|closed`, for the rigs.
2. **The pickers and the Advanced panels** (simplepick.lua; on part 1).
   - Input data's *Change* (and *Find the lens…*, *+ Add log curve*) opens a picker over Home: **Under water?**
     (Auto where the camera senses water, Yes, No; the folder links under), **Lens profile** (Find lens · Estimate
     lens and Quick first, then the camera's profiles with Fits / In use), **Motion data** (Estimate the motion from
     the picture, waiting for the lens; the gyro, crossed out when the file has none, and From the picture; Make a
     Gyroflow project…), **Recorded orientation** (As recorded, 90° ↻, 180°, 90° ↺), **Colour profile** (the clip's
     own curve, or one by hand).
   - A pick is previewed on the video at once ("Previewing on the video, not applied yet", amber): water by
     `gyroflow underwater`, orientation by `rotate`, the curve by `dlogm curve`, a lens by `lens-try` (this clip
     alone). **Apply** keeps it (water: `input-keep`; a lens: `lens-use`, the camera mode's); orientation and curve
     then wait for Save like any change. **Cancel** and ‹ Home put back what was there (a lens: `lens-forget clip`).
   - Motion has no Apply: the player plays what it has (gyro, or the measured motion once measured).
   - **Advanced … settings ›** opens the block on its own, open, with the expert part that holds all its settings
     under it (Output or Underwater colour, Transform, Performance & Quality, Telemetry). **Custom ›** and *Edit ›*
     open **Custom quality**: the Quality row and the Performance & Quality part. The prototype's own Advanced
     layouts (only that block's settings) are left for later; nothing is lost meanwhile.
3. **Save photo… and Export… panels** (simpleout.lua; on part 2).
   - Home's buttons read **Save photo…** and **Export…** and open their panels; while the clip exports, the second
     reads "Exporting… N %" over its share (the gyroflow plugin publishes `user-data/gyroflow/export_share`, -1 when
     the clip isn't exporting) and opens the panel.
   - **Save photo**: Kind Still · Live; Live on a Mac asks Compatibility Apple (Live Photo) · Android, Windows (Motion
     Photo); elsewhere Live is the Motion Photo. *Frame the photo* (the crop mode): aspect in two rows, Zoom and
     Horizon sliders, Back to the start. Size and quality as Save frame's. Cancel · **Save photo**; leaving the panel
     takes the frame off the video.
   - **Export video**: What (the whole clip, or the marked part with Mark start / Mark end), Picture (exportkind's
     kinds as radios, remembered per kind of clip), Quality (size, encoding, quality), Show the last export.
     Cancel · **Export**; running, its share with Keep playing · Cancel export.
   - Left out (not in the player): "Most devices" and a JPEG still on the Mac; the export's own Balanced.
4. **The animations** (on part 3). The panel is ASS drawn again each time: `ui.move` shifts a run of events (their
   `\pos`) and fades them (their `\1a`, `\3a`), their `\clip` kept so what slides is cut at the panel's edges;
   main.lua draws the panel again at 40 fps while one runs (`motion.tick`).
   - A view opened over Home slides in from the right as it fades in (0.24 s); going back, from the left. The
     header fades in with it.
   - What both views show flies from where it was (0.32 s) and the rest shows once it's past halfway, under it: a
     block into its Advanced panel and back down to its place on Home, Quality into Custom quality and back, Home's
     Save photo… and Export… into the panel's own button.
   - The water question answered: the card's room closes (what's under it rises, 0.30 s) and Input data's line
     flashes for 1.2 s, staying closed.
   - Opened by Tab, F8 or the bar's buttons, what's in the panel rises 40 px into place over its background as it
     shows (0.26 s).
   - Not done: an "animations off" choice for people who get sick of motion (macOS's Reduce motion isn't readable
     from mpv's Lua).
5. **Fix round after Anton's review** (2026-12-12, on part 4; simpleadv.lua). The Advanced panels held the block
   and the whole expert part under it; now only that block's further settings, as the prototype's `adv(k)` has them:
   - Stabilization: the level's note (and Wide's edges); a Gyroflow project's own values and Edit in Gyroflow…, else
     Make a Gyroflow project… and where the edge fill is; "no horizon to lock" with motion from the picture.
   - Lens & frame: the frame's Aspect ratio and Orientation, and the way to Input data › Lens.
   - Colour, a log clip: the look, the maker's LUT missing, Dolby Vision trims… (a view over this one, "‹ Advanced
     colour"), Set as default for log clips (`dlogm remember`). A plain clip: underwater colour's strength, brighter
     highlights, the frame's analysis folded.
   - Denoise: how much, which Quality sets for this computer, and the way to Quality's settings.
   - Telemetry: the lines this clip has beyond the block's, Position (four corners), Units, Set as default for new
     clips (`dji_telemetry remember`), and the clip's subtitles (moved here from colour).
   - Custom quality: its own rows; "Allow chromatic aberration removal" with what it does now; the Quality row's
     button reads **Custom…** (it opens a view).
   - Motion data has the Cancel · Apply bar too; a clip with both kinds of motion picks one there at once (kept for
     the clip: see "The motion it's stabilized with").
   - Out of the panel (the features stay): Auto save, Sideways jerks (Ctrl+j). A moment's "Settings of its own"
     moved to This clip, under the moment that plays.
   - 360° clips: in part 6.
6. **360° clips** (on the fix round). A clip the view360 plugin shows as a sphere:
   - No Under water? question (360 under water isn't supported). Input data: the lens is the camera's own,
     stitched here; the motion is the gyro in its frames (or none, for a clip stitched elsewhere); no Orientation.
   - **Stabilization** says what the view follows: Way · Camera · North · World (`view360-heading`), the ones the
     clip lacks greyed out (no GPS: the way, north), held while a take records or the recording plays. It has no
     switch and no Advanced panel: view360 always follows something, and Advanced 360° stabilization is for later.
   - **360° view** in place of Lens & frame: its switch is the view on or off (off: the sphere unrolled flat);
     Projection (Auto, Rectilinear, Stereographic, Little planet), Field of view (20–300°), Look ahead again.
   - Its Advanced panel is **Reframe**: the Horizon (−45…45°) and the card Record a flat video (Record / Stop,
     the takes, Undo the last take, Clear the recording, Play the recording, Smooth the turns, Level the horizon,
     Hold on what's in the middle, Frame 16:9 · 9:16 · 1:1). The file comes from Export…, which has 360° video and
     Flat.
   - **Denoise** says "Not for 360° clips yet", without a switch: the clean still frame isn't made for the sphere.
   - Left out of Reframe: the flat video's Size (1080p, 4K) stays as last set, in the expert settings' 360° tab
     (part 9: gone, the export's Quality sets it).

- **Part 7: Save photo and Export as the prototype has them; the trackpad** (Anton, 2026-12-12: "the photo export
  isn't as designed, nor the video one; the trackpad stopped working in photo framing; the panel scrolls in jerks"):
   - **Quality** is one row in both: Quickest · Balanced · Highest · Custom…, each said under it. Balanced says its
     size and why ("1080p: the picture shows about 1510 of the clip's 2160 lines after the stabilization's crop: the
     smallest size that keeps it all"). Custom… is a card starting as this computer plays (Quality Balanced, say):
     Size, the frames a photo is cleaned up from or a video's Temporal denoise, Edge fill, Allow chromatic aberration
     removal, a video's Encoding. Balanced is where both start (Anton's decision on #394). The model:
     [export-settings.md](export-settings.md).
   - **Save photo's Compatibility** is shown for Still too: Apple (HEIC with a gain map; Live Photo) · Android,
     Windows (Ultra HDR JPEG; Motion Photo) · Most devices (Ultra HDR JPEG; no live photo plays on both: Live struck
     out, Save off, said in amber). `photo-system` message, `photo_system` in gyroflow.conf. gyroflow-export already
     wrote a still Ultra HDR JPEG on the Mac with `--format jpeg`: nothing new there.
   - **Export:** "At the frame on screen. Keys: [ and ]" under Mark start / end, and `[` and `]` now mark them (they
     were mpv's speed keys; a user's input.conf still wins). "Show the last export" only when there is one (as before).
   - **Trackpad in framing:** the panel takes the window's dragging while the mouse is over it and gave back what it
     had found as the mouse left. Framing turned on from the panel found `false` (the panel's) and kept it, and the
     panel then gave back `true`: a drag on the video moved the window. Now the panel says what it holds
     (`user-data/afp/window_dragging`), the gestures take that as theirs to give back, and while framing's or the 360
     view's gestures are on (`user-data/afp/gestures`) the panel leaves the window still as the mouse leaves.
     With the usage trace on, each hand-over is a `panel-mouse` record (the dragging, the gestures, the trackpad's
     messages), for a report if it happens again.
   - **Scrolling:** a trackpad sends many small wheel steps and each drew the whole panel. Now the first step draws at
     once and the ones within the next 1/60 s are drawn together. A render takes ~0.7 ms headless (0.55 on main), so
     the cost was the number of redraws queued behind the overlay, not one draw; the live feel is Anton's to judge.

   ![Save photo, before and after](../img/simple-panel/redesign7-photo-before-after.jpg)
   ![Export video, before and after](../img/simple-panel/redesign7-export-before-after.jpg)
   ![The Library's Share, before and after](../img/simple-panel/redesign7-library-share-before-after.jpg)
- **Part 8: Custom export quality in its own view; the trackpad in photo framing** (Anton, 2026-12-12: "custom export
  quality should go into a sub-panel, as with playback quality"; "the trackpad in the photo crop is slow and laggy:
  pinch, two-finger pan and rotate, while the mouse's drag and the trackpad's click-drag are perfect"):
   - **Custom…** in Save photo and Export opens a view of its own (`photo-quality`, `export-quality`, titled Custom,
     back to the panel it came from), as playback's Custom… does: the Quality row on top, then Size, the frames a
     photo is cleaned up from or a video's Temporal denoise, Edge fill, Allow chromatic aberration removal and a
     video's Encoding, each kept for the next one at once (no Apply, as playback's). In the panel, Custom chosen is
     one line of what it is ("Original · denoise Light · Trail · CA removed · Fast encoding") and Edit ›. The frame
     over the video stays on while Save photo's Custom is open over it. `simple view a/b` opens b over a (the rig's).
   - **Trackpad in framing:** every gesture message was one new camera for the warp, and setting `glsl-shader-opts`
     waits for the VO, up to a refresh. A trackpad sends 120 messages a second and more (a pinch's magnify and rotate
     interleaved), so the script fell further and further behind the fingers. The mouse's drag doesn't: mpv hands a
     script the mouse's position once per turn of its loop. Now the messages waiting are gathered and applied as one
     change once they're handled (`gestures.lua` with `h.move`, crop.lua's `move`), as the 360 view's apply_soon
     does. Headless (vo=null) a message costs ~0.4 ms in the script; the measured numbers are in the PR.
- **Part 9: 360° clips, one section** (Anton, 2026-12-12: "a separate Stabilization section isn't needed, there'll
  be only the 360 section"; "Advanced 360°: that's where most of it is, the head's recording, the projections";
  "why not take out its own Size, there's the common one close by"):
   - **No Stabilization row** for a 360° clip. The **360° view** row: its switch (looking around on or off), its line
     what it follows and the field of view ("Follows the camera · 100°", the projection only when not Auto), and,
     open, Follows (Way · Camera · North · World, greyed without GPS, one caption), Look ahead again and **Advanced
     360° settings ›**. The projection and the field of view left Home (the wheel or a pinch on the video zooms).
   - **Advanced 360° settings** (the view that was Reframe) has what the expert settings' 360° tab has but its
     export: Follows with the full caption (the GPS or compass it comes from, how sure it is now, why a mode is
     missing), Projection and its note, Field of view, Horizon, where it looks and Look ahead again, the gestures,
     then the card Record a flat video as before.
   - **The 360° exports take the export's Quality** (Quickest · Balanced · Highest · Custom…): Size and Encoding
     reach `gyroflow-export --360` and `--reframe` as `resolution` and `encode` in the settings JSON. The sphere
     (gyroflow.conf's `sphere_width`, else 5760 × 2880) or the flat frame at 4K is capped on its short side by the
     size; quality encoding is 1.5× the bit rate and the encoder's quality mode, as the other exports. Balanced: the
     sphere whole, the flat video at 1080p (a 100° view of a 5760 sphere is some 1600 pixels across). Quickest:
     1080p for both (the sphere 2160 × 1080), the fast encoder (Anton: "Quickest at 1080p"). In Custom,
     Temporal denoise, Edge fill and chromatic aberration are greyed out, saying "not for 360° exports". The 360°
     tab's own Size (1080p, 4K) is gone; `view360-size` is still taken and kept, unused.
   - Denoise stays "Not for 360° clips yet": neither the live sphere nor `export_360` has one.

   ![Part 9: Home, Advanced 360° settings, Export and its Custom for a 360° clip, before and after](../img/simple-panel/redesign9-360-before-after.jpg)

   ![Custom quality, before and after](../img/simple-panel/redesign8-custom-quality.jpg)
- **Part 10** (Anton, 2026-12-13):
   - **The trackpad scrolls the panel pixel by pixel.** As `WHEEL_*` keys a two-finger scroll came in steps ("it moves
     in jerks, as if my mouse scrolled it in steps"): mpv's macOS input makes each event a tenth of its coarse deltaY,
     and its dead zone swallows the start of each scroll; drawing once a frame (Part 8) didn't change that. While the
     mouse is over the panel, the panel turns on the app's `--macos-gesture-messages` (patch 0008) and scrolls by
     `gesture scroll`'s points (× the screen's HiDPI scale), the momentum after the fingers leave too, drawn once a
     frame. It says so in `user-data/afp/panel_scroll`: the framing's and the 360 view's gestures (gestures.lua) then
     leave the messages on as the mouse goes onto the panel and ignore them there, and the 360 view tells its VO to
     stop turning the view by them (patch 0012). A mouse wheel's clicks stay `WHEEL_*`, in steps; the lens dialog's
     list too; an mpv without the option scrolls as before.
   - **Framing a photo opens in Save photo**, no part of its own ("framing has few settings of its own… all the
     export settings right beside it"). Frame the photo (its key `c`, or the switch) shows Save photo with the frame's
     Aspect, Zoom, Horizon, where the camera's turned and Back to the start under the switch, and the photo's Kind,
     Compatibility and Quality around them; off again, back to where it was. The expert Save frame part is gone, and
     the frame's key, OSD and menu say "Frame the photo". Left out from the old part: Open in Gyroflow… with "this
     frames the photo only" (Ctrl+e and the Stabilization settings still have it), the Done framing button (the switch,
     Esc), and the keys beside the rows (the caption says Enter and Esc).
   - **"Denoise" for the temporal denoise**: the switch is Denoise, its line Denoised, a photo is "Denoised from N
     frames" (the photo's radius, Library Share too), the tour's step Denoised.

   ![Part 10: framing in Save photo, the Denoise row and switch, before and after](../img/simple-panel/redesign10-before-after.jpg)

   - **Framing turned on over the panel no longer leaves it deaf** (Anton tried dev-99fb809: right after framing was
     turned on the panel took no click and no scroll until the mouse had been over the video once). The framing's
     gestures bound the mouse's buttons and wheel after the panel had bound its own, and forced bindings go to the
     latest: theirs did nothing beside the video. Now gestures.lua says `user-data/afp/gestures` once its bindings
     are in, the panel binds its own again over them when the mouse is over it, and the trackpad's messages stay on
     for the panel's scroll as framing starts or ends there.
   - **Done at the end of every sub-panel with nothing else ending it** (Anton: "a Done button at the bottom of
     every sub-panel that has no button finishing it yet"): back where it was opened from, as ‹ does. Got it: the
     Advanced panels (colour, stabilization, lens & frame, denoise, telemetry), Advanced 360° settings, Custom
     quality (Home's), Custom (from Save photo and from Export), Dolby Vision trims, This clip, and an expert part
     opened from Simple (Done back to Simple). Already ended by their own buttons, no Done: the pickers (Cancel ·
     Apply), Save photo with framing in it (Cancel · Save photo), Export video (Cancel · Export).

   ![Done at the end of Advanced stabilization, Custom quality and Save photo's Custom, before and after](../img/simple-panel/redesign10-done.jpg)

   - **360°, less text and the mouse's part folded** (Anton: "too much text in the 360 panel; what the mouse does is
     shown as sliders: make that part collapsible, folded by default, with the keys listed inside"). Home's block:
     Follows and one short line (Look ahead again left it: a double click does it, and it's in the mouse's part).
     Advanced 360°: the follow modes this clip can't have on one line, each reason's first clause; the projection's
     note one line; **Mouse, trackpad and keys**, folded at first (open or folded kept while the player runs, as Input
     data is; its header shows the field of view and a tilted horizon): drag/two fingers look around, wheel/pinch
     zoom, Alt+drag/turning two fingers the horizon, double click looks ahead, the view's keys as bound (Alt+p, Alt+h,
     Alt+r, Alt+v), then the Field of view and Horizon sliders and Look ahead again. Record a flat video and its card
     as before, its texts shorter; Export… on Home said in one line.

   ![360°: Home's block, Advanced 360° with the mouse's part folded and opened, before and after](../img/simple-panel/redesign11-360-before-after.jpg)

   - **The flat video's Frame shows as it's picked** (Anton: "the Frame works strangely, it doesn't take effect right
     away"). The 360 view outlined the frame only while a take recorded or the recording played, so 16:9, 9:16 or 1:1
     picked before Record changed nothing on screen. The panel now says what it shows (`user-data/afp/panel_view`),
     and the view outlines the frame while that is Advanced 360° or the expert settings' 360° tab, paused too.

   ![The frame picked in Advanced 360°, before and after](../img/simple-panel/redesign12-frame-before-after.jpg)

- **Part 11** (Anton, 2026-12-14, looking at a 360° clip):
   - **The flat video's frame fits the window** (Anton: "when the frame is wider than the screen, its edges aren't
     visible, the window's size sets the height"). A frame wider than the video's area (16:9 beside the side panel,
     any frame in a tall window) wasn't outlined at all, and the export took more at the sides than the window
     showed. Now it's fitted to the area's width, dimmed above and below; the take keeps what's inside it (the field
     of view that shows the frame's middle that much larger), so the export is what was outlined, and the recording
     plays back as it was seen in that window. Flat clips' framing for a photo already fitted by whichever side limits.

   ![The 16:9 frame beside the side panel, before and after](../img/simple-panel/redesign13-frame-before-after.jpg)

   - **No framing for a 360° clip's photo** (Anton: "framing in photo mode works oddly, better to turn it off
     completely"). On a 360° clip Save photo has no Frame the photo switch: one line says the photo is the 360° view
     as it shows. The menu's Frame the photo… is greyed out there, and the key (and crop toggle message) says so and
     does nothing. Flat clips keep their framing.
   - **"Denoised from 7 frames" only when the photo is denoised** (Anton: "the text about removing noise from 7
     frames next to Save should appear only if denoise is actually on"). Balanced and Highest say it only where the
     clip's Denoise is on and the clip isn't 360°. And with the Denoise off those presets no longer denoise the photo
     anyway (they asked for 7 frames whatever the switch said; the video export already followed the switch).

   ![Save photo on a 360° clip, before and after](../img/simple-panel/redesign13-photo-before-after.jpg)

   - **The window as a clip opens, and its shape** (Anton: "the window doesn't always fit the panel drawn in it; on my
     Retina screen it came out really tiny; the window held to the video's aspect isn't what suits with the panel
     open: make it free"). mpv sizes a new window from the video alone, and since mpv 0.38 a video pixel is a screen
     pixel: on a Retina screen, half a point, so a 1080p clip opened at 960 × 540 points. The panel then took its 292
     points out of that, and its content (some 760 points high) didn't fit the window's height. Now a video pixel is a
     point (`hidpi-window-scale=yes`), and the side panel sizes the window before it comes up (`winsize.lua`): the video's
     place at the video's aspect plus the panel, at least as tall as the panel, at most 85 % of the screen's height and
     90 % of its width. The screen's size and scale are known once a window is on it, kept in `~~state/afp-screen` for
     the next start; on the very first start the window is sized as soon as it's up. After that the window is the
     user's: any shape (`keepaspect-window=no`, the video letterboxed in its place; mpv's own `keepaspect` untouched),
     and the clips after it keep the size (`auto-window-resize` off). A geometry or autofit of the user's own is left
     alone.

   ![The window as a clip opens on a 14" Retina screen, before and after (drawn from the sizes)](../img/simple-panel/redesign14-window-before-after.jpg)

   - **The title bar only near the top** (Anton: "the title bar flashes in and out on every mouse move, irritating
     while working in the side panel"; he chose: only with the mouse near the window's top). mpv showed it on every
     move over the video and faded it out half a second later. mpv patch 0018: in a window it shows while the mouse is
     within the bar's height and 12 points of the top; a move below that hides it after the usual half second, once.
     Full screen as before; dragging the window by the bar, double-clicking it and its buttons are the bar's own.
- **Part 12: framing says the saved photo is denoised** (#399; Anton 2026-12-14 chose this for now). While framing,
  the picture on screen isn't denoised: the live denoise takes no frames after the shown one then (the camera turns
  the newest frame as it's dragged), and paused it has none around it. The saved photo is: gyroflow-export renders it
  from the frames around it with the frame's camera. One line under the framing text, "Denoised when saved, not while
  framing", only where the saved photo will be denoised: Balanced or Highest with the clip's Denoise on, Custom with
  its frames set (or As on screen, where playback has the denoise on), never Quickest or a 360° clip. A stopgap: the
  real fix (#399's option B) denoises the framed picture once it stops moving.

  ![Save photo while framing, before and after](../img/simple-panel/redesign15-framing-denoise-before-after.jpg)

- **Part 13: the motion it's stabilized with** (Anton 2026-12-14: "a choice of the data used for stabilization:
  motion from the picture or the camera's data; where there is a choice, the switch in the Advanced stabilization
  sub-panel too"). A clip with both its own motion data (gyro, a HERO12+'s HyperSmooth turn) and motion measured from
  the picture beside it (`<stem>.afp-motion`) is stabilized with the camera's unless its source chose the picture:
  the source's input `motion` (`camera` / `picture`, in `<clip>.afp.json`'s `source`, for all its moments), kept at
  once as the water answer is (`input-keep`). One switch, *Camera's gyro · From the picture*, in three places that
  send the same message (`script-message-to gyroflow motion-source …`): Input data's Motion line, Advanced
  stabilization (with the Motion data heading; a clip with one kind says which there, as a line), and the Motion data
  picker (its rows pickable then). The clip is played again with the
  one picked; measured motion has no horizon in it, so the horizon lock is greyed out as for a clip with only that.
  The denoise aligns its frames by the warp's motion, so it follows. Exports take it: the settings' `motion`
  (`--motion`), from the playing clip's settings or a saved view's (`settings.lua of_view`), the Library's recipes
  from the source's keys. Measuring the motion of a clip that has gyro (Ctrl+m, the picker's button) is no longer
  refused: once measured it plays with it, the gyro kept to go back to. The probe says both (`measured_aside` with
  `measured`). A clip the camera steadied without its turn in the file (HERO7–11) has nothing to choose: its gyro
  alone doesn't stabilize it, the measured turn does.

  ![The motion data choice, before and after: Input data, then Advanced stabilization (the gyro, the picture)](../img/simple-panel/redesign17-motion-choice-before-after.jpg)

Not in the player, left out until Anton decides (2026-12-11): the clip's comment.

## The expert view removed (2026-12-14)

Anton: "remove all the expert panels: everything has moved to Home and its views". The switch *Show expert settings*,
the rail and its parts (Source, Transform, Output, Performance & Quality, Telemetry, Underwater colour, Player,
360° view, Support) are gone, with the lens dialog (`lensdialog.lua`) and the `side_panel expert` message. Simple is
the panel. Three parts stay, reached from it with ‹ Home and Done: the **Playlist** (F8), the **Dolby Vision trims**
(Advanced colour) and the **Project** view (This clip › Start a project…, and the workspace's `tab project` when
something needs a project). Twelve groups of controls had no home in Simple; Anton took the suggested place for each
("Yes, all 12"). Where every control is now:

| Expert part | Control | Where it is now |
|---|---|---|
| Source | Show in Finder, Copy path | This clip › In the folder: **Show in Finder**, **Copy path** *(new)* |
| Source | Open the whole clip at … (a moment plays) | This clip, at the top: **Open the whole clip at …** *(new)* |
| Source | Save to the source / Revert | Home › Save / Revert (the input is kept as it's picked) |
| Source | Log curve | Input data › Colour profile › Change |
| Source | Recorded turned 0/90/180/270 | Input data › Orientation › Change; the file's own turn said under it *(new)* |
| Source | Lens for the mode: Find, Estimate, Quick, list, try, use | Input data › Lens › Change (Lens profile picker) |
| Source | Lens: keep a try for this clip only; make one tried on this clip the mode's; forget the mode's / the clip's | Lens profile picker: **Keep it for this clip only**, the clip's lens pickable (Apply makes it the mode's), **Forget the lens …** *(new)* |
| Source | Under water Auto/Yes/No | Under water? card; Input data › Under water › Change |
| Source | Measure the motion again, Edit in Gyroflow… | Motion data picker; Advanced stabilization |
| Source | Marks, previous/next clip, Autoplay next, Loop the clip | This clip; the bar |
| Source | Info: Dolby Vision profile, "No ready lens (type, mode N)", where the lens comes from | Input data captions *(new)* |
| Project (copy in the rail) | Project folder in Finder; Show all clips; previews being made + Stop | This clip › Project *(new)* |
| Project | New moments stabilized on their own | This clip › Project *(new)* |
| Project | Moment: Stabilized on its own; Open the whole clip at t (moment, photo) | This clip, at the top *(new)* |
| Project | Open in Action Footage Library, Show all moments, moments ⋯ | This clip |
| Project | Accept/Reject, stars, tags, Tag… | Home strip; This clip |
| Project | Recent tags, one click | This clip › Tags: the recent ones as chips *(new)* |
| Output | Display look, look notes | Advanced colour › Look, with what the look is under it *(note new)* |
| Output | Dolby Vision trims… | Advanced colour › Dolby Vision trims (the part is kept) |
| Output | Subtitles | Advanced telemetry |
| Output | Marks, Clear, export settings, Export + kind, Cancel, last export | Export… (+ Custom) |
| Output | Save a photo of this frame | Save photo… |
| Output | Make these the defaults (look on this screen) | Advanced colour › **Set as default for log and HDR clips** (HDR clips too now) |
| Transform | Save / Revert / Use as default; Auto save | Home › Save / Revert / Set as default for new clips; where they're kept said under them *(new)* |
| Transform | Stabilization, Level, Horizon, Motion (#408) | Stabilization block; Advanced stabilization; Input data › Motion |
| Transform | Measure motion; Stabilize in / Make a Gyroflow project | Motion picker; Advanced stabilization |
| Transform | Lens, projection, aspect, orientation, colour aberration | Lens & frame; Advanced lens & frame |
| Transform | Temporal denoise, Stronger | Denoise block |
| Transform | Gyroflow project's values | Advanced stabilization, with its Projection *(new line)* |
| Performance & Quality | Size, Temporal denoise, Edges, Skip CA, Ask when slow | Quality › Custom… |
| Performance & Quality | Make these the defaults | Custom quality › **Set edge fill as default** *(new)*; the rest by Home's Set as default |
| Telemetry | Show, Corner, Units, Make default | Telemetry block; Advanced telemetry |
| Telemetry | Field switches | Advanced telemetry: each line the clip has, Depth, Height and Altitude apart *(new)* |
| Underwater colour | On, Brighter, Strength | Colour; Advanced colour |
| Underwater colour | This frame's analysis | Advanced colour › Analysis of this frame, with Water purple, Red, Blue, applied *(new)* |
| Player | Speed, Loop, Fullscreen | the bar |
| Player | Always on top; sound track (clips with more than one) | This clip › **Always on top**, **Sound** *(new)* |
| Support | Version, Keys…, Note for the agent…, Report this camera…, Set up again…, Website, GitHub, Something's wrong here (trace on) | Home › **Help & about ›** *(new view)* |
| 360° view | Look around, Follows | 360° view block |
| 360° view | Projection, FOV, Horizon, Look ahead again, recording, takes | Advanced 360° settings |
| 360° view | Export flat / 360 | Export… › Picture |
| Kept as they were | Playlist (F8), Dolby Vision trims, Project view (Start a project…) | reached from Simple, with ‹ Home / Done |
| Gone | Show expert settings switch, the rail, `side_panel expert`, `tab=`/`open=` options, the lens dialog (lensdialog.lua) | — |

![Before and after: the expert rail and its Source part; Home, This clip, Help & about](../img/simple-panel/redesign18-no-expert-before-after.jpg)
