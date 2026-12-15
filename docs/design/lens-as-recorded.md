# The lens as the camera recorded it, by default

**Status:** design, waiting for Anton's OK (2026-12-15). Nothing built yet. Pictures and the panel mock-up:
https://claude.ai/artifact/USWHCJS64JBwCBmQsPdQqz (private to Anton).

Anton's complaint (2026-12-15): Lens & frame's projection changes by itself. iPhone clips (a straight lens) come out
as a fisheye, and older GoPro clips recorded Wide come out Linear. He wants the camera's own lens by default,
stabilized, with Linear and the fisheyes as choices. Under water he wants the lens and the water taken apart: the
water's distortion removed and the picture shown through the camera's lens in air.

## What is there today

- **As recorded in air is Gyroflow's lens correction at 0 %, and it already works on every path.** The transform's
  `lens=as-recorded` (the Lens & frame switch off) is `LensMode::Recorded`
  (`vs-gyroflow/src/lib.rs` `prepare`: `set_lens_correction_amount(0.0)`). The GPU warp renders it with `LENS_BLEND`
  (`warp.glsl` `blend_ray`, a twin of the fork's `wgpu_undistort.wgsl`). Wide, Crop, the edge fill, the denoise's
  `plane_point` and exports all take it. With the stabilization off, or with no motion data, it is `plain`: the frame
  as decoded.
- **Why iPhones showed a fisheye:** Anton's `gyroflow.conf` holds `projection=stereographic` and `lens=corrected`.
  *Set as default for new clips* (`controls.lua` `M.remember`) wrote them on 2026-12-15 at 16:35. Every clip with no
  view of its own opens with those settings. **Why GoPro clips came out Linear:** the app's own defaults are
  `lens=corrected` and `projection=linear` (`registry.json` `conf_default`).
- **Under water, our lens is always the lens in air.** The water is Gyroflow's refraction coefficient (1.33, Snell's
  law on each ray: `water.rs`, the fork's `light_refraction_coefficient`). That holds for Gyroflow's database
  profiles, the curated list, and our own estimates. *Estimate lens* fits under water with the refraction in, and
  saves the result as "the lens in air" (`lens_find.rs`, `linear_profile`). So the lens and the water are already
  apart for every clip. The one exception is a Gyroflow project whose lens was calibrated through the water without
  "Lens is underwater" (refraction 1). There the water is inside the lens and can't be taken out: that clip offers
  plain *As recorded* only, and the panel says why.
- **As recorded under water today keeps the water's distortion.** At 0 % the warp shows the source lens's own ray
  and undoes the refraction it applies on the way out (`blend_ray`'s `a <= 0` branch). The output is the picture
  through the lens and the port together. That is the "curiosity" mode.

## The new output lens: "As recorded · water distortion removed"

An output pixel at radius ρ shows the ray in the **water** at angle θw for which ρ = f′·D(θw). D is the camera's own
lens in air. The source is then read as now: the ray is refracted into the housing (sin θa = 1.33 · sin θw),
distorted by D, then the rolling shutter is applied. In the blend's terms, the output leg R(θ) loses its refraction.
Today the refraction is in both legs, so the two cancel.

- **In the warp:** one flag. In `blend_residual` and the `a <= 0` branch, the refraction is left out of the output
  leg. `plane_point` gets the same change (the denoise's prediction: the banding lesson of #286).
- **In the fork (gyroflow-core):** the same flag in `KernelParamsFlags`, read by `cpu_undistort.rs` (the pipes
  export, and `undistort_points`, which the zoom, the levels, `wide_fov` and the uncovered-edge measure use), by
  `wgpu_undistort.wgsl` and by `opencl_undistort.cl`. Without it, the zoom would be computed for the wrong map. That
  is about 40 lines plus tests, on our fork branch. An upstream PR to Gyroflow is optional, later: in Gyroflow it
  would be "Lens correction below 100 % under water: through the lens in air".
- **The frame fills itself.** The field in the water is narrower (the HERO4 Wide's 66° half-diagonal becomes 43°). The
  levels' still FOV and the wide FOV are measured through the new map, so the zoom adjusts by itself (about 1.36–1.45×
  of the 0 % picture's focal length).
- **What it looks like (pictures on the page):** behind a flat port, a wide lens's *as recorded with the water* is
  almost straight, because the port's pincushion cancels most of the fisheye's barrel. *Water removed* brings back the
  barrel the camera has in air, over the narrower field. On the Osmo Action 6 (the lens as Gyroflow reads it from
  the file, 39° half-diagonal) the difference is small. On a GoPro HERO4 Wide it is large.
- **In and out of the water** (Action 6, auto): the refraction is keyframed, so the water is removed only where the
  clip is in the water. Out of the water the two modes are the same.

## What the panel offers

Lens & frame keeps its switch and its drop-down. The drop-down becomes **Lens** (it was Projection):

| Rows | Air | Under water (flat port) | Not answered yet |
|---|---|---|---|
| 1 (default) | **As recorded** | **As recorded · water distortion removed** | as air (the existing rule: an unanswered clip plays as above the water) |
| then | Linear (straight lines), Fisheye 1–4 | the same | the same |
| over a Gyroflow project | *As in the project* first, its own default | the same | — |

- **Switch on** (the default): the drop-down's choice.
- **Switch off:** the camera's own picture, nothing done to the lens. In air that is the same as *As recorded*. Under
  water it is **As recorded with the water's distortion**: the curiosity mode, reached by the switch rather than a
  row. The block's line names it.
- *Alternative B, if Anton prefers:* the switch keeps no lens meaning, and "As recorded with the water's distortion"
  becomes the last row of the drop-down, under water only.
- The block's line says the row's name: "As recorded", "As recorded · water distortion removed", "Linear", "Fisheye 2",
  and so on.
- With the stabilization off or no motion data (iPhones, RockSteady, HERO4 without gyro): in air, As recorded is the
  frame as decoded (`plain`, as now). Under water, the water is removed alone (the lens only, nothing smoothed). Today
  that case gets the lens corrected into Linear.

## Where the choice is kept

- The transform bundle's keys stay `lens` and `projection`. `projection` gains **`recorded`**: the camera's own lens,
  in air. The default (`conf_default`) becomes `projection=recorded` with `lens=corrected` (the switch on).
- A clip keeps it in its view as now (Save), a camera mode doesn't, and *Set as default for new clips* writes
  `gyroflow.conf`.
- **Old values keep their meaning.** `corrected` with linear or a fisheye is the same picture as before. `as-recorded`
  (the switch off) is the same as before too: with the water. No compatibility code is needed.
- The warp's settings JSON (`registry.json` `settings_json`): `lens` gains `recorded_air` (stabilized, 0 %, the water
  removed) and `only_air` (the lens alone, 0 %, the water removed). gyroflow-export takes `--lens-air`. In air the
  player sends `recorded` or `plain`, which give the same picture.

## Every path

1. **Player:** `bundle.lua` (`lens_projection`, `filter_lens`), `framing.lua` (PROJECTIONS + `recorded`),
   `controls.lua`, side panel `lens_rows`, `simpleview.lua` (labels by water), footage menu. `gpu_table.rs` passes the
   flag, and `warp.glsl` takes it in three places.
2. **Export:** the GPU path through `warp.glsl`, the pipes path through the fork's CPU undistort. Both read the
   settings JSON as given (`apply_settings`).
3. **Photo, Live Photo, Motion Photo:** `still.rs` takes the same settings. Nothing of its own.
4. **Moment, Save frame view:** they carry the bundle, so they follow.
5. **Library:** `renders.rs` takes the valid values from the registry, and `defaults_of` reads the conf. The recipe's
   VERSION stays: a new value, and old recipes keep their hashes. Renders made with the old default lens become stale
   where the default changed, which is right because they show a different picture. Batch (`AFP_BATCH`) follows.
6. **NAS stream:** it runs the player headless, so it follows. The NAS Helper's own `gyroflow.conf`: check that it
   sets no `projection=`. Then a new image from CI.
7. **Packaging:** no new Lua module.

## Saved settings: one-off script

`tools/one_off/lens_as_recorded.py`, run once on Anton's library when he says so:

- His `gyroflow.conf`: `projection=stereographic` becomes `projection=recorded`.
- A dry run lists the clip views (`<clip>.afp.json`), folders and moments that hold `lens=corrected` with
  `projection` `project` (no Gyroflow project), `linear` or a fisheye. Most of these were saved through Save with
  the old defaults, not picked. Anton chooses: rewrite them all to `recorded`, or only those he names.

## Not settled, to check live

- Water removed on a real dive in the player (Anton's eye), in Wide with the edge fill, and with the denoise (its
  prediction through `plane_point`).
- The colour fringes at 0 %: `dispersion.rs` is exact only at 100 %. This is the same path today's As recorded
  already takes, so check it under water with the switch on.

## Effort (my working time; CI runs apart)

- **PR 1, air default + panel + conf + one-off script** (no fork change; under water it keeps today's Linear default
  until PR 2): about 4–5 h.
- **PR 2, water removed** (fork flag + fork build of about 3 GB / 20 min, `warp.glsl`, export flag, labels, tests: a
  CPU-vs-GPU check on a synthetic grid, the `plain_lens.rs` kind): about 7–9 h.
- **Weekly limit:** 35 % used now, resetting 2026-12-20. Both PRs together come to about 8–12 % (a guess). That fits.
- **Overlap:** the Wide-default session (`bundle.lua` `defaults_bundle`, the same lines) and the lens-picker session
  (`simplepick.lua`, not touched here). Whichever lands second rebases.
