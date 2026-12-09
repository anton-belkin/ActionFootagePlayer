# The Simple panel and the first run

**Status:** agreed with Anton 2026-12-09; steps 1–3 built (#371, #372 and the hints' PR), the rest not yet. Prototype and the full tables: https://claude.ai/artifact/U9iEpfoCzaqY4BifrmpTgr
(v6). Build order and PRs at the end.

The side panel gets a second mode, **Simple**, open by default; **All settings ›** switches to today's tabs. It is
built for the diver's first evening (the first persona): say honestly what the player can improve in
this clip, what it needs for that, and ask only the one question cameras don't answer.

## Top to bottom

1. **The clip's line:** file name, camera, log or not, the camera's stabilization mode. On the right `Tab` and ×: ×
   closes the panel, `Tab` next to it says how to open it again.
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
     HyperSmooth's turn* (HERO7, #346). Both wait for the lens.
4. **Four rows with a light**, one open at a time: **Colour, Lens correction, Stabilization, Denoise.**
5. **Quality:** Fastest · Fast · Balanced · Best (no Auto); "Step down?" when frames drop.
6. **Save photo** (the whole frame) and **Export clip** (*Whole clip · A part* with Start here / End here).
7. **All settings ›**.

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
stabilization (`lens-mode corrected` with `view off`). Inside: *Take out colour fringes*. ⚠ To check: a clip the camera
steadied behind a flat port may need the port's turn even for lens correction alone.

### Stabilization

| Where | Camera | Light |
|---|---|---|
| Not behind a flat port | steadied in the camera (incl. HERO12/13 HyperSmooth and AutoBoost) | not needed: the camera's is right in air. **Default off**: today the code steadies HERO12+ on top, to remove |
| Not behind a flat port | not steadied, gyro and lens | green |
| Flat port | Labs DIVE | not needed |
| Flat port | not steadied | needs gyro and lens |
| Flat port | HyperSmooth on HERO12/13 | green: steadied again, the port's turn inside the housing (#345) |
| Flat port | HyperSmooth on HERO8–11 | data exists, the code allows HERO12+ only (#201): lift under water after a check on real clips |
| Flat port | HyperSmooth on HERO7 | turn measured from the picture (#346) |
| Flat port | RockSteady | motion estimated from the picture |
| Flat port | AutoBoost, RockSteady+ (zoom changes as it goes) | yellow, not supported yet |

### Denoise

Needed when ISO, **watched while playing**, ever crosses the camera's threshold for its mode (a lower threshold when
the camera didn't steady, since its own noise reduction then copes less). Once crossed, it is remembered for the clip.
No ISO in the file: not needed. A clip the camera steadied may denoise without motion data. Thresholds are still to
be measured per camera. Inside: the ISO line ("ISO reached 1600 at 0:09: over 800…") and *Stronger*.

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
4. **Behaviour:** in-camera stabilization kept in air by default (HERO12/13 too); lens correction alone for clips
   the camera steadied behind a flat port; denoise without motion data for them (⚠ check first).
5. **Quality steps** and "Step down?".
6. **Welcome v2** on #358 and the tour.
