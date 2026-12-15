# The lens as the camera recorded it, by default

**Status:** built (2026-12-15). Step 1 (#428): As recorded is the default lens, the Lens list has the projections' own
names, the warp takes the lens in air (`recorded_air`, `only_air`). Step 2: under water the water's distortion is taken
out (gyroflow-core's `water_out`, warp.glsl's `WATER_OUT`), and As recorded is the under-water default. Anton's answers
to the design (2026-12-15) are in "Decided" below.
Pictures and the first mock-up: https://claude.ai/artifact/USWHCJS64JBwCBmQsPdQqz (private to Anton).

Anton's complaint (2026-12-15): Lens & frame's projection changes by itself. iPhone clips (a straight lens) come out
as a fisheye, and older GoPro clips recorded Wide come out Linear. He wants the camera's own lens by default,
stabilized, with Linear and the fisheyes as choices. Under water he wants the lens and the water taken apart: the
water's distortion removed and the picture shown through the camera's lens in air.

## What is there today

- **As recorded in air is Gyroflow's lens correction at 0 %, and it already works on every path.** The transform's
  `lens=as-recorded` (the Lens & frame switch off, before this design) is `LensMode::Recorded`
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

## Decided (Anton, 2026-12-15)

1. **The Lens list carries every choice (alternative B).** Under water only, "As recorded with the water's
   distortion" is the list's last row. The Lens & frame switch is not how to reach it.
2. **No rewrite of saved clips, folders or moments.** Anton changes the ones he wants himself. His `gyroflow.conf`
   (`projection=stereographic`, saved with Set as default) stays and is read as before: his clips with nothing saved
   open in Stereographic until he picks As recorded and sets it as the default.
3. **Under water with no motion data:** the water removed alone is the default (step 2). Linear, the fisheyes and As
   recorded with the water stay selectable.
4. The name "As recorded · water distortion removed" is approved.
5. **The fisheyes by their own names:** Stereographic, Equidistant, Equisolid, Orthographic, each with a grey
   "fisheye" beside it. The block's line says the real name too.
6. **The Lens & frame switch off is the block's defaults:** As recorded (under water, after step 2, with the water's
   distortion removed), the colour fringes left in. The Lens list's choice is kept and comes back when it is on again;
   a lens picked while it is off turns it on. The transform's `lens=off` (`lens-mode off|on|toggle`); the warp gets
   `recorded_air` (`only_air` with nothing to stabilize, where the lens may be under water) and `chromatic` false.

## What the panel offers

The Lens & frame block's drop-down is **Lens** (it was Projection):

| Rows | Air | Under water (flat port) |
|---|---|---|
| over a Gyroflow project | *As in the project*, first | the same |
| the default | **As recorded** ("the camera's lens") | **As recorded · water distortion removed** |
| then | Linear (straight lines), Stereographic, Equidistant, Equisolid, Orthographic (each "fisheye") | the same |
| last | — | As recorded with the water's distortion (`lens=as-recorded`) |

- A clip not answered yet plays as the existing rule says (an action camera as under water, a phone as above it).
- Above water `lens=as-recorded` is the same picture as As recorded, and shows as it.
- The right-click menu's Lens submenu lists the same rows.
- With the stabilization off or no motion data: As recorded above water is the frame as decoded (no warp, or
  `plain` for the denoise). Under water the lens alone goes through the warp (`only_air`: the water's distortion removed
  alone, the lens as recorded in air).

## Where the choice is kept

- The transform bundle's keys stay `lens` and `projection`. `projection` gains **`recorded`**, the camera's own lens,
  and it is the default (`conf_default`). `lens=corrected` stays the default.
- A clip keeps it in its view as now (Save), and *Set as default for new clips* writes `gyroflow.conf`.
- **Old values keep their meaning.** `corrected` with linear or a fisheye is the same picture as before.
  `as-recorded` is Gyroflow's 0 % as before: under water with the water's distortion. A bundle without `projection`
  (from before the key) plays linear, its `neutral`.
- The warp's settings JSON (`registry.json` `settings_json`): `lens` gains `recorded_air` (stabilized, the lens in air)
  and `only_air` (the lens alone, in air). gyroflow-export takes `--lens-recorded-air` and `--lens-only-air`.
  vs-gyroflow resolves them once the clip's water is known (`water::wet`): above water `Recorded` and `Plain`; under
  water `Recorded` and `Only` at 0 %, with gyroflow-core's `water_out` set (`set_water_out`: the blend's output leg as
  the lens in air; `WATER_OUT` in the kernels' flags and in warp.glsl). Out of the water in a clip that goes in and
  out, the refraction is 1 there and the flag changes nothing.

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

## Not settled, to check live

- Water removed on a real dive in the player (Anton's eye), in Wide with the edge fill, and with the denoise (its
  prediction through `plane_point`).
- The colour fringes at 0 %: `dispersion.rs` is exact only at 100 %. This is the same path today's As recorded
  already takes, so check it under water with the switch on.

## Steps

- **Step 1 (built):** As recorded by default in air, the Lens list and its names, the right-click menu, the settings
  JSON's lens in air with its interim resolution under water, tests. No fork change.
- **Step 2 (built):** the water's distortion taken out. A flag in the fork's `KernelParamsFlags` read by `cpu_undistort.rs`,
  `wgpu_undistort.wgsl` and `opencl_undistort.cl`; the same in `warp.glsl` (`blend_residual`, the `a <= 0` branch,
  `plane_point`); `LensMode::resolved` keeps the lens in air under water; the list's under-water default row; a
  CPU-vs-GPU check on a synthetic grid.
- **Overlap:** whichever of this and the lens-picker or Wide-default work lands second rebases.
