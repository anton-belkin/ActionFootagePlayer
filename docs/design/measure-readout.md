# Measure readout: a curated lens without one is incomplete

**Status:** built (this PR, on #435): the player says so and measures the readout on the clip, the lens held; the Mavic
Pro's and Mavic Air 2's 16:9 focal lengths corrected. Checked on three Mavic clips (§5); not tried in a live window.

Anton, 2026-12-16: the drone clips (Mavic) skew on sharp turns. Every one plays with the curated "focal length only"
lens, whose readout is 0: the rolling shutter isn't corrected. A curated lens without a readout counts as incomplete;
the player says so and offers to measure the readout, the lens kept as it is, on the clip's best stretches (#435's
scan). The result is a lens of the player's own list for this camera's mode, as "Save for this mode" keeps one, so the
model's later clips get it. The clip's motion was measured without it: measuring it again is offered, never done unasked.

## 1. Which lens is incomplete

`lens_pick::lacks_readout(pick, clip)`: the lens is the curated list's (`pick.curated`), its profile has no readout (or
0), and the rows weren't put right in the camera:

- not a phone (`meta.is_phone()`): the phone's own stabilization leaves no skew to correct;
- not a clip steadied in the camera: `in_camera` empty, and `id.additional` empty or saying "no …" (a GoPro's "HS EIS"
  or an Osmo's "EIS: RockSteady" is left out).

The probe says it (`gyroflow-probe --lens`: `lacks_readout: true`, left out when false), and so does `--lenses`' `now`.
`GEOTAG` is 14: the drones' focal lengths (§4) change their lens's print, so the Library asks the probe again and a
render made with the old lens is out of date (as #415 did for the iPhones).

## 2. What the player shows

- **Simple panel, Input data:** the lens line marks "!" and adds, in amber, "No readout in it: fast turns skew. Measured
  on this clip, it's saved for every clip of <mode>", with a **Measure readout** link. While it runs: "Measuring its
  readout on the clip's sharpest turns… N %".
- The Simple panel's lens light turns yellow only when the stabilization is on: on a drone (gimbal, stabilization "Not
  needed" by default) the readout doesn't matter until it's switched on.
- **Lens profile picker:** the same caption and a primary **Measure readout** button under the lens it plays with.
- Where the motion was measured with another lens than the one it plays with, both offer **Measure the motion again**
  (Ctrl+m's binding).

When it's done (`measure.lua` `readout_measured`): a hint card "Readout measured: X ms", "Saved with the lens for every
clip of <mode>. This clip's motion was measured without it: it plays so until it's measured again", buttons **Measure
the motion again** / **Later**. A clip whose motion is the camera's own (gyro) plays with the readout at once (a done
card). A failure is an error card, and the clip isn't played again.

## 3. The measurement

`lens_find::measure_readout(path, save, …)` (`gyroflow-optical --measure-readout [--dry] <video>…`, and the batch action
`measure-readout`):

1. The lens the clip plays with (`lens_pick::for_clip`), as a `lens_from_video::Lens`. A focal-only profile has five zero
   coefficients, which `Lens::from_profile` refuses (it takes four): built as `Lens::new_pinhole` from its focal length.
2. The best stretch #435's scan picks (`stretches_of`, `MAX_FRAMES`), and two more for checking (`CHECK_FRAMES`).
3. On each, the readout alone fitted with the lens held (`fit_readout`), as Estimate as linear fits its two unknowns:
   the scene settled with the lens, then the readout fitted on a third of the points from 0 and from half a frame's time
   either way (read from the top or the bottom), the lowest cost kept, then on every point. Gyroflow's own
   (`check_profile` with no readout given) starts at 0 and can stay there: DJI_0107's sharpest turn measured 0.00 ms.
4. A stretch counts when its cost with the readout is at least 1 % under its cost with none, and the readout is within a
   frame's time (1.15 × 1000 / fps). The best stretch's answer is taken, else the first check's; under 1 ms is "no
   rolling shutter to correct, nothing saved". `agrees`: whether the checks say the same (`readout_differs`).
5. Saved (unless `--dry`) with `lens_db::assign`, as "Save for this mode": the curated profile with
   `frame_readout_time` and its direction set, named "<lens> · readout X.X ms", "measured on the footage", keyed by
   `ModeKey` (camera · type · size · fps). `lens_pick::for_mode` then takes it before the curated type's default.

## 4. The drones' focal lengths

Held as they were, the curated focal lengths gave readouts that didn't agree (DJI_0107 22 ms, DJI_0108 40 ms: over a
frame, so nothing saved). Their 26 mm (Mavic Pro) and 24 mm (Mavic Air 2) are DJI's spec, for the 4:3 stills frame. The
16:9 video is narrower: a "16:9" size entry now gives 29.7 and 27.1 mm, estimated as linear on Anton's clips (DJI_0107,
DJI_0108: 27.9-31.4 mm on six stretches, median 29.7; DJI_0352: 27.1-27.3 mm on three). The 16:9 frame's shorter
diagonal accounts for 28.3 and 26.2 mm; the rest is the video's own crop. Other aspects (the Mavic Pro's 4096x2160) keep
the spec; the Mini 4 Pro's 24 mm isn't measured and stays.

Anton chose this over fitting the focal length in Measure readout (2026-12-16): the lens stays as it is there. Every
drone clip's picture changes (about 13 % narrower field than before), and its `.afp-motion` stays measured with the old
focal length until measured again.

## 5. Checked

Measure readout, 16:9 focal lengths (`--dry`; best stretch, then the checks):

| Clip | Readout | Stretches |
|---|---|---|
| DJI_0107 (Mavic Pro, 4K 29.97) | 28.7 ms | 80-90 s 28.7, 74-77 s 28.9, 17-21 s 34.1 |
| DJI_0108 (Mavic Pro) | 31.8 ms | 69-79 s 31.8 (the checks' fits barely beat none: 22.3, -8.8) |
| DJI_0352 (Mavic Air 2, 4K 29.97) | 32.4 ms | 36-46 s 32.4, 85-88 s 30.6, 13-16 s 33.5 |

Each run under 0.5 GB, 40-60 s.

With the lens saved (into a scratch list, `AFP_CURATED_LENSES`), DJI_0108, never measured, plays with the Mavic Pro's
lens at once (`from: own`, no `lacks_readout`). The three clips' motion measured again (`gyroflow-optical --redo`,
34-64 s, under 0.4 GB): the `.afp-motion` carries the readout. Each sharp turn rendered before (the old binary and
motion: 26/24 mm, readout 0) and after (`gyroflow-export --from --to --resolution 1080`, the pipes path), compared by
the non-similar part of an affine fit between frames 5 apart (shear, pixels over the frame's height):

| Clip, stretch | Shear before (median / p95 / max) | After |
|---|---|---|
| DJI_0352, 36.5-46.5 s | 3.7 / 33 / 84 | 2.9 / 18 / 25 |
| DJI_0107, 80-90 s | 22 / 520 / 5097 | 20 / 417 / 1844 |
| DJI_0108, 69-79 s | 4.2 / 287 / 8112 | 5.0 / 480 / 19008 |

DJI_0352 (buildings, a moderate turn) shows it clearly. DJI_0107 and DJI_0108 turn so fast over a lake that frames 5
apart share little rigid scene (blur, reflections): their numbers are the fit failing, not the skew. A measure of the
verticals' lean against the pan speed found no relation even before. Whether the skew is gone on those turns is for the
eye: `needs-live-check` issue below (side-by-side renders in the rig, `~/afp-lens-stretches/skew/side_by_side_*.mp4`).

## 6. Limits

- The binding includes the frame rate (`ModeKey`, as "Save for this mode"): a Mavic Pro clip at 24 fps doesn't get the
  29.97 one's readout. The readout is the sensor's, so it would fit; left as the mode key has it.
- A clip whose lens type was chosen by hand (`source.lens_type`) keeps the curated lens, readout 0 (`for_mode`'s
  `by_hand`).
- Phones and clips steadied in the camera are never offered it.
- The probe's `types[].profile` describes a type's own profile, not its size's: the picker shows "26 mm" for the Mavic
  Pro's main camera while a 16:9 clip plays with 29.7.
- The Library's lens dialog doesn't offer it (not done: issue below).
