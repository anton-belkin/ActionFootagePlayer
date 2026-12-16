# Motion measured from the picture, played while it's measured

**Status:** design 2026-12-16 (Anton), in six steps, each its own PR. Steps 1 (no black screen after measuring) and
2 (snapshots) built; steps 3–6 not built.

Ctrl+m measures a clip's motion from its picture (`gyroflow-optical`, about a third of real time) and writes
`<stem>.afp-motion` beside it ([optical-without-gyroflow.md](optical-without-gyroflow.md)). Until 2026-12-16 you waited
for the whole clip; then the player loaded the clip again (`play_again`, `playlist-play-index current`) and the
screen went black while it did.

## What Anton wants

- Measure motion (Ctrl+m) publishes what it has measured so far, every few seconds.
- The player takes each update in place, with no reload: the measured part plays stabilized.
- The seek bar shows how far measuring has got. Anton decides when to press play.
- When playback catches up with the measured edge, the player pauses, like a video still loading, and plays on by
  itself once more motion is in. His choice, over playing on as recorded.

## Steps

1. **No black screen after measuring.** Built. When measuring ends, the player looks the clip's source up again
   (`find_source`, the probe) and sets it up as a load does (`add_filter`), while it plays: the new warp takes the old
   one's place in mpv's list (`gpu_apply`), and the clip goes on from where it was, paused or not
   (`gyroflow/play.lua` `play_in_place`). What the hand changed since it opened stays, as with `play_again`. That holds
   for a clip that wasn't on the GPU path as it opened (no motion data, played as recorded): it goes onto it. One the
   warp can't take (a 360 camera's file, nothing to stabilize with, an mpv without the GPU path) is still loaded again.
   The player's own shader reuse key includes the motion file's stamp (`gpupath.lua` `motion_stamp`), as the table
   server's key does (`afp_motion::stamp`): measured again with the same settings, the table is new.
   Test: `tests/gyroflow_measure_in_place_test.lua`.
2. **A snapshot in the fork.** Built. `OpticalMotionAnalysis::snapshot` (anton-belkin/gyroflow, branch
   `afp-v1.7.0-optical-snapshot`) measures a copy of what turns tracked pairs into measurements (only the measurements
   so far and a few seconds of pairs), flushed and finished as `finish` would, and leaves the analysis as it was
   (`a_snapshot_leaves_the_measuring_as_it_was`). `measure.rs` `measure_with_snapshots` fits one every
   `snapshot_every_s` seconds of clip (1–30) as the whole is fitted and hands it over as a motion file whose header's
   `measured.partial` (`to_frame`, `to_ms`) says how far it reaches. `gyroflow-optical --batch` with
   `"snapshot": {"every_s", "dir"}` writes it to `<dir>/<stem>.afp-motion` and names it in the status (`snapshot`,
   `measured_to_s`); it's removed once the clip's own file is written, or measuring stops. Nothing asks for snapshots
   yet (steps 3–4).
   Measured (`measure.rs` `snapshots_against_the_whole`, AFP_SNAPSHOT_CLIP; each snapshot loaded as the player loads
   it, against the whole measured at the end), on a 146 s 4K30 iPhone clip (IMG_6442) and a 70 s 4K60 Osmo Action clip
   measured with its own motion data set aside (DJI_20261025201922_0034), a snapshot every 3 s:
   - The motion itself (each frame's turn from the one before) is the whole's from a second before the edge on: p95
     0.000–0.003°. In the last second, p95 up to 0.17°.
   - The picture shown (after Default smoothing): in the last second up to 0.6° (p95) off, since the smoothing can't
     see past the edge; 1–4 s before the edge mostly ≤ 0.05° (about 3 px at this lens), up to 0.29° (17 px) around a
     fast move (edges at 24–30 s); further back mostly ≤ 0.02° (1 px), up to 0.16° (10 px) around that move. The DJI
     clip: 1–4 s before the edge ≤ 0.12°, further back ≤ 0.03°. So a switch
     to the next snapshot is invisible in calm stretches and a small jump around fast moves, 1–4 s before the edge:
     step 4's pause until the edge is the look-ahead ahead keeps the switch out of the last second.
   - The fit takes 67 ms at 3 s, 200–300 ms at 1 min, 300–600 ms at 2+ min (once 943 ms), with the Mac at load ~150-160
     from other work: about 13 s of the 82 s that measuring the iPhone clip took (1.8x real time); the DJI clip's
     92–389 ms each, measured at 1.05x real time. Measuring runs while the clip
     plays, so this is time off measuring, not off playback (step 6 measures both at once).
3. **Partial files in a local cache.** Overwriting beside a clip on the NAS makes a UGOS `#recycle` copy on every
   write, so partial files go to a cache on this computer. The player and the table server look for motion beside the
   clip and in the cache; the stamp covers whichever is used. Only the final file goes beside the clip.
4. **The player follows the updates.** Each update goes through the same in-place apply. The table is dropped from the
   old edge on; frames past the edge aren't stabilized. At the edge it pauses with a card, and plays on once the edge
   is ahead by the smoothing's look-ahead (Plain 1.4 s, Default 3.3–3.9 s).
5. **The seek bar** shows the measured stretch, growing live (a UI PR: before/after pictures).
6. **Contention.** Measuring and playing at once, 4K60 HEVC from the local disk and from the NAS, on the M1 Pro:
   measuring speed against real time, render p95/max against the ~16 ms budget.
