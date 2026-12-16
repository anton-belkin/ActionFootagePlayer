# Motion measured from the picture, played while it's measured

**Status:** design 2026-12-16 (Anton), in six steps, each its own PR. Step 1 built (no black screen after measuring);
steps 2–6 not built.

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
2. **A snapshot in the fork.** A snapshot of the measurements so far that doesn't consume the analysis
   (`OpticalMotionAnalysis`, anton-belkin/gyroflow). `measure` fits it every 2–5 s of clip; the header says how far it
   reaches and that it's partial. Check that the fit near the edge doesn't shift visibly as more frames come; time the
   fit on a long clip.
3. **Partial files in a local cache.** Overwriting beside a clip on the NAS makes a UGOS `#recycle` copy on every
   write, so partial files go to a cache on this computer. The player and the table server look for motion beside the
   clip and in the cache; the stamp covers whichever is used. Only the final file goes beside the clip.
4. **The player follows the updates.** Each update goes through the same in-place apply. The table is dropped from the
   old edge on; frames past the edge aren't stabilized. At the edge it pauses with a card, and plays on once the edge
   is ahead by the smoothing's look-ahead (Plain 1.4 s, Default 3.3–3.9 s).
5. **The seek bar** shows the measured stretch, growing live (a UI PR: before/after pictures).
6. **Contention.** Measuring and playing at once, 4K60 HEVC from the local disk and from the NAS, on the M1 Pro:
   measuring speed against real time, render p95/max against the ~16 ms budget.
