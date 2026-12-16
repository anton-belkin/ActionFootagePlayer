# The stretches a lens is found on: picked by the clip's motion

**Status:** built (this PR): Find and Estimate lens fit and judge on the stretches a scan of the clip picks; the profile's
own readout measured again on the best one. The scoring's numbers are first guesses checked on a few clips (§4).

Anton, 2026-12-16: the lens and readout estimates pick by themselves the stretches of the clip they fit on. No manual
"measure here".

## 1. Before

- **Estimate** (`lens_find::estimate`) fitted on the first ~10 s of the clip (`fragment_from(0, …, MAX_FRAMES)`), whatever
  was in them, and was judged on three fixed parts (`automatic_fragments`: ~1 s, 50 %, 80 %).
- **Find** tried every known lens on those three fixed parts.
- A profile's own readout was never measured again (`let_go` frees it only when the profile has none): a wrong one stayed.
- Anton's hypothesis: readouts come out wrong, and pictures skew on sharp jerks, because the stretches were poor ones.

## 2. The scan (`vs-gyroflow/src/stretches.rs`)

Small and quick, over the whole clip, kept in the cache (`lensscan/`).

The picture, 480 px wide, gray, from the cheapest source:

1. The camera's low-resolution copy beside the clip (`afp_catalog::workspace::low_res_names`: DJI's `<stem>.LRF`,
   GoPro's `GL<rest>.LRV` and the HERO3/4's `<stem>.LRV`), when it lasts as long as the clip (±0.1 s). Every frame
   when nothing else says how fast the camera turned; else each keyframe and the 4 frames after it.
2. Else the clip itself: each keyframe and the frames after it, ~130 ms of them (5 frames at 30 fps, 9 at 60).
   `bursts.rs` reads the MP4's sample tables itself and sends only those samples to one ffmpeg as an elementary stream:
   ffmpeg's concat demuxer can't seek DJI's MP4s ("timescale not set"), and a process per keyframe costs ~0.5 s.
   HEVC goes to the hardware decoder (VideoToolbox on a Mac): 80 s on the CPU against 8.5 s for a 4:31 4K60 clip.
3. Never the frames' packet sizes: they grow with any motion in the scene, the camera's or a fish's (Anton).

Each pair of frames that follow each other: points tracked (Gyroflow's KLT, 400 points), one affine motion of the whole
picture fitted to them by RANSAC (within 1 px at 480, or a tenth of how far the points moved), and from it:

- **rigid:** the share of the points it holds. Fish, waves, people, a skier on a selfie stick that moves with the camera:
  they don't follow the camera's motion over the scene, and lose.
- **speed** of the middle of the picture on each axis (frame widths a second), and its roll.
- **texture:** points tracked; **cover:** the share of the frame's 3×3 parts with points held.

The rate the camera turned at, where it's known without decoding: the clip's gyro (`GyroSource::parse_telemetry_file`:
`raw_imu`, or the camera's own orientations where it gives those, as DJI's do), else its `.afp-motion`'s chained
rotations (`video_base`). It replaces the picture's speed for the readout's
score: it sees every frame, the bursts a seventh of them.

## 3. The score of a stretch

Windows of the stretch's length every 0.5 s (`score`, `best`):

- rigid (squared), texture, the frame covered (square root), unbroken (squared: pairs that lost their points, a cut or
  a blur or the camera covered);
- times 0.2 + 0.45 × **readout** + 0.35 × **sweep**:
  - readout: how fast it turned across the frame, full at 0.5 frame widths a second, falling past 2 (the blur loses the
    points), nothing past 4; taken from the fastest quarter of the stretch, so a sharp turn of 2–3 s counts in full
    inside 10 s (a drone flies slowly but for its turns);
  - sweep: motion on both axes (the mean speed on each, full at 0.15 widths a second), so points reach the corners.

**Estimate** fits on the best stretch of its length (300 tracked frames, as before), then the next best when one has no
scene to fit (a camera turned on the spot); it is judged on the three best of Find's length that don't overlap it.
**Find** tries the lenses on the three best of 100 tracked frames that don't overlap. A clip that can't be scanned (not
an MP4 or MOV, no frames decoded) keeps the fixed parts.

**A profile's own readout, measured again:** for each lens tried that has a readout, the readout is fitted on the best
stretch with the lens as it is (`check_profile` with none given). Kept as `readout_here_ms`; the lens dialogs show it
beside the profile's own when they differ by more than 15 % and 1 ms.

`gyroflow-optical --lens-stretches <clip>` prints the scan's best stretches and every window's score;
`--estimate-lens --at <s>` fits on the stretch from there instead, to compare.

## 4. What it gave

2026-12-16, on Anton's M1 Pro, `gyroflow-optical --lens-stretches` and `--estimate-lens [--at <s>]` (rig:
`~/afp-lens-stretches/`, its `run_estimates.sh` and `summary.py`). Each estimate ~30–110 s, at most 830 MB.

**The scan's cost:**

| Clip | Picture | Rate from | Scan | Peak |
|---|---|---|---|---|
| Action 6, 4:31 4K60, RockSteady on | LRF keyframes + 4 | its `.afp-motion` | 9.0 s | 475 MB |
| Action 6, 70 s 4K, EIS off, under water | LRF keyframes + 4 | the camera's orientations | 1.7 s | 390 MB |
| the same, the clip's tags taken out | LRF, every frame | the picture | 7.7 s | 453 MB |
| HERO4 Black 2.7K24, 24 s / 39 s | LRV, every frame | the picture | 1.6 / 2.4 s | 270 MB |
| HERO7 Black 4K30, 21 s, no LRV | the clip's keyframes + 4 (VideoToolbox) | its gyro | 2.8 s | 475 MB |
| iPhone 14 Pro 4K HEVC (B-frames), 66 s / 146 s | the clip's keyframes + 4 | the picture | 1.7 / 3.5 s | 900 MB |

**The fits** (f in pixels at the clip's size; "first 10 s" is what Estimate did before):

- **Action 6 under water, EIS off** (DJI_20261025201922_0034). The camera records its own calibration: readout
  9.74 ms, f 1473 in air (≈1500–1508 in water, the November study). A copy without its tags, so Estimate runs:
  - picked 58.5–68.5 s: readout **9.72 ms**, f 1537; second pick 39–49 s: **9.99 ms**, f 1503, error 1.31, no doubts;
  - first 10 s: **17.8 ms**, f 1894 (poor, moved 43 of 21 px); other stretches at random: 1.8, 10.7, 10.0 ms;
  - the third pick, 5.5–15.5 s (score 0.26 against 0.41: little motion): 15.0 ms, f 1955. The best stretches agree
    with each other and with the camera; the low-scored ones don't.
- **HERO4 Black 2.7K Medium 24p** (GOPR1589, GOPR1586; the lens self-calibration study: f ≈ 1763, readout ≈ 31 ms).
  Here the best stretch is the first one: 30.6 and 32.7 ms, f 1763 and 1770. Second pick (13–25.5 s): 30.1 ms,
  f 1763. Third pick and the low-scored end (11.2–23.7 s): 25.2 ms and 0 ms.
- **HERO7 Black 4K30 night dive, HyperSmooth on** (GX010476): no lens fits a picture steadied in the camera, either
  way; the picked stretch moved 26.5 px against 51.7 for the first 10 s. Find's readout measured again: a Wide
  profile's 8.34 ms measured 8.59 ms on the best stretch; the Linear 2.7K one's 8.34 → 14.5 ms ("differs").
- **iPhone 14 Pro, as linear** (IMG_6442): poor wherever it's fitted (f 2860–3150, readout ≈ 0): the phone steadied
  the picture itself. Nothing to choose between stretches there.
- **Action 6 ski, RockSteady on** (DJI_20261206162317_0001): the picks were the mountains turning past (195–205 s,
  209–219 s), never the selfie stick (rigid 0.33) or the first 10 s (0.05–0.08); the fits, like any on a picture
  steadied in the camera, are poor.

- **DJI Mavic Pro and a 2023 DJI drone, as linear** (Anton: skew on sharp turns on every drone). Their clips play with
  the curated list's "focal length only, 26 mm" lens, which has no readout, and their `.afp-motion` was measured with
  **readout 0**: the rolling shutter is never corrected. Measured on the turns:
  - DJI_0107 (Mavic Pro, turn at 84–88 s): picked 80–90 s **26.0 ms**; 76.5–86.5 s 27.4 ms (loose, the best fit);
    first 10 s 30.4 ms (poor);
  - DJI_0108 (turn at 72–75 s): picked 69–79 s **31.3 ms**; 66–76 s 34.0 ms. Before the fastest-quarter rule the pick
    was 28–38 s, no turn in it: **0 ms**; first 10 s 7.1 ms;
  - DJI_0352 (2023, "DJI drone", turn at 34–38 s): picked 36.5–46.5 s **32.4 ms**; 31–41 s 32.0 ms; first 10 s
    **131 ms**;
  - an "Estimated as linear" Mavic Pro lens Anton made on DJI_0024 says 32.4 ms, but it was only tried on that clip,
    never made the mode's.

  A drone's readout comes out at 26–34 ms wherever a sharp turn is in the stretch, and anything at all (0 to 131 ms) without one. The fits
  are judged poor or loose on the rest of the clip (moved 10–40 px of 21): a drone's picture has little parallax.

**Not done yet:** a GoPro clip with visible skew on jerks (Anton's clip to name), and a HERO8+ clip without
HyperSmooth. The score's weights are first guesses; on these clips the two best stretches gave the right readout and
the third was worse, so only the best is fitted (the next only when it has no scene), as built.
