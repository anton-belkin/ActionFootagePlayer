// SPDX-License-Identifier: GPL-3.0-or-later
//
// The stretches of a clip a lens and its rolling shutter's readout are found on, picked by the clip's own motion
// (Anton 2026-12-16: by themselves, no "measure here"). Before this, Estimate fitted on the first ten seconds and Find
// judged at fixed spots, whatever was in them: a still start, a fish swimming through, the sky.
//
// A scan first, small and quick, of what the camera did through the whole clip:
// - Its picture, at SCAN_WIDTH: the camera's low-resolution copy beside the clip when there's one (DJI's LRF, GoPro's
//   LRV), every frame of it; else each keyframe of the clip and a few frames after it (bursts.rs). Never the size of
//   the frames' packets: they grow with any motion in the scene, the camera's or a fish's (Anton).
//   Each pair of frames that follow each other: points tracked, one motion of the whole picture fitted to them with
//   RANSAC (an affine map: a camera turning over a scene that holds still), and how many of the points it holds (the
//   scene is rigid: fish, waves and people moving on their own lose), how far the picture moved, and how much there is
//   to track.
// - The rate it turned at, where it's already known without decoding: the clip's own gyro, else its measured motion
//   (.afp-motion's chained rotations). The picture's own otherwise.
//
// Then windows of a stretch's length, scored (`score`): rigid and trackable first, then the turning across the frame
// that shows the readout (fast, but short of the blur that loses the points), and a sweep on both axes for the lens
// (points reach the corners). Find judges on the best few that don't overlap; Estimate fits on the best and is judged
// on the next. The scan is kept for the clip in the cache.

use std::path::Path;
use gyroflow_core::{ gyro_source::TrackingMethod, synchronization::optical_motion::{ KltDevice, Observation, Tracker } };
use serde::{ Deserialize, Serialize };

/// Width the scan tracks at, and the points it keeps alive
pub const SCAN_WIDTH: u32 = 480;
const SCAN_POINTS: usize = 400;
/// Frames after each keyframe of the clip a burst decodes (5 frames: 67 ms at 60 fps)
const BURST_AFTER: usize = 4;
/// What the kept scans are made with: changed when a scan would come out differently
const VERSION: &str = "1";

/// A pair of frames that follow each other
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Pair {
    /// The second frame's time, and the time between the two, ms of the clip
    pub ms: f64,
    pub dt: f64,
    /// How fast the middle of the picture moved, frame widths a second (both axes in widths), and turned in it, °/s
    pub vx: f64,
    pub vy: f64,
    pub roll: f64,
    /// Points tracked from one to the other, the share of them one motion of the whole picture holds, and the share of
    /// the frame's 3x3 parts that have some of those
    pub tracked: usize,
    pub rigid: f64,
    pub cover: f64,
}

/// What the scan found
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Scan {
    /// What it decoded: "low-res copy, every frame", "low-res copy, keyframes", "clip, keyframes"
    pub picture: String,
    /// Where the rate it turned at comes from: "gyro", "measured motion", "picture"
    pub rate_from: String,
    pub duration_ms: f64,
    pub pairs: Vec<Pair>,
    /// The rate it turned at when known apart from the picture: (ms, frame widths a second)
    pub rates: Vec<(f64, f64)>,
    /// Seconds it took
    pub seconds: f64,
}

/// A stretch of the clip and what the scan says of it
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Stretch {
    pub from_ms: f64,
    pub to_ms: f64,
    pub score: f64,
    /// Its parts, 0-1: rigid, something to track, the frame covered, unbroken, turning for the readout, sweep for the lens
    pub rigid: f64,
    pub texture: f64,
    pub cover: f64,
    pub unbroken: f64,
    pub readout: f64,
    pub sweep: f64,
}

// ---------------------------------------------------------------------------------------------------- one motion

/// An affine map of the picture: [a b c; d e f]
type Affine = [f64; 6];

fn apply(m: &Affine, p: [f64; 2]) -> [f64; 2] { [m[0] * p[0] + m[1] * p[1] + m[2], m[3] * p[0] + m[4] * p[1] + m[5]] }

/// The affine map taking `a` to `b` in least squares, over the points `idx` (at least 3)
fn fit_affine(a: &[[f64; 2]], b: &[[f64; 2]], idx: &[usize]) -> Option<Affine> {
    use nalgebra::{ Matrix3, Vector3 };
    if idx.len() < 3 { return None; }
    // Centred, for the conditioning
    let n = idx.len() as f64;
    let ca = idx.iter().fold([0.0, 0.0], |s, i| [s[0] + a[*i][0] / n, s[1] + a[*i][1] / n]);
    let mut m = Matrix3::zeros();
    let mut rx = Vector3::zeros();
    let mut ry = Vector3::zeros();
    for i in idx {
        let v = Vector3::new(a[*i][0] - ca[0], a[*i][1] - ca[1], 1.0);
        m += v * v.transpose();
        rx += v * b[*i][0];
        ry += v * b[*i][1];
    }
    let inv = m.try_inverse()?;
    let (x, y) = (inv * rx, inv * ry);
    // Back from the centred coordinates
    let out = [x[0], x[1], x[2] - x[0] * ca[0] - x[1] * ca[1], y[0], y[1], y[2] - y[0] * ca[0] - y[1] * ca[1]];
    out.iter().all(|v| v.is_finite()).then_some(out)
}

/// One motion of the whole picture by RANSAC: the map and which points it holds, within `tol` px. Deterministic: the
/// same pair gives the same answer
fn ransac(a: &[[f64; 2]], b: &[[f64; 2]], tol: f64) -> Option<(Affine, Vec<usize>)> {
    let n = a.len();
    if n < 6 { return None; }
    let mut seed = 0x2545F4914F6CDD1Du64 ^ n as u64;
    let mut next = || { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; seed };
    let within = |m: &Affine| -> Vec<usize> { (0..n).filter(|i| { let p = apply(m, a[*i]); (p[0] - b[*i][0]).hypot(p[1] - b[*i][1]) <= tol }).collect() };
    let mut best: Vec<usize> = Vec::new();
    for _ in 0..150 {
        let s = [(next() % n as u64) as usize, (next() % n as u64) as usize, (next() % n as u64) as usize];
        if s[0] == s[1] || s[1] == s[2] || s[0] == s[2] { continue; }
        // Three points nearly in a line say nothing of the map
        let area = (a[s[1]][0] - a[s[0]][0]) * (a[s[2]][1] - a[s[0]][1]) - (a[s[2]][0] - a[s[0]][0]) * (a[s[1]][1] - a[s[0]][1]);
        if area.abs() < 20.0 { continue; }
        let Some(m) = fit_affine(a, b, &s) else { continue };
        let inl = within(&m);
        if inl.len() > best.len() { best = inl; }
        if best.len() * 10 >= n * 9 { break; }
    }
    if best.len() < 3 { return None; }
    // Refitted on all it holds, twice
    let mut m = fit_affine(a, b, &best)?;
    for _ in 0..2 {
        let inl = within(&m);
        if inl.len() < 3 { break; }
        m = fit_affine(a, b, &inl)?;
        best = inl;
    }
    Some((m, best))
}

/// What a pair of frames `size` px says, its points tracked from one to the other (`obs`), `dt` ms apart
fn pair_of(obs: &[Observation], size: (u32, u32), ms: f64, dt: f64) -> Pair {
    let a: Vec<[f64; 2]> = obs.iter().map(|o| [o.a[0] as f64, o.a[1] as f64]).collect();
    let b: Vec<[f64; 2]> = obs.iter().map(|o| [o.b[0] as f64, o.b[1] as f64]).collect();
    let mut pair = Pair { ms, dt, tracked: obs.len(), ..Default::default() };
    // Within a pixel at the scan's width, or a tenth of how far the points moved: a fish across the frame at 30 fps
    // moves some pixels its own way, the scene's points hold within a fraction of one
    let mut moved: Vec<f64> = a.iter().zip(&b).map(|(p, q)| (q[0] - p[0]).hypot(q[1] - p[1])).collect();
    moved.sort_by(f64::total_cmp);
    let median = moved.get(moved.len() / 2).copied().unwrap_or(0.0);
    let tol = (0.1 * median).max(1.0) * size.0 as f64 / SCAN_WIDTH as f64;
    let Some((m, inl)) = ransac(&a, &b, tol) else { return pair };
    pair.rigid = inl.len() as f64 / obs.len() as f64;
    let (w, h) = (size.0 as f64, size.1 as f64);
    let c = apply(&m, [w / 2.0, h / 2.0]);
    let s = 1000.0 / dt.max(1e-3);
    pair.vx = (c[0] - w / 2.0) / w * s;
    pair.vy = (c[1] - h / 2.0) / w * s;
    pair.roll = (m[3] - m[1]).atan2(m[0] + m[4]).to_degrees() * s;
    let mut cells = [0usize; 9];
    for i in inl { let p = b[i]; cells[((p[1] / h * 3.0).clamp(0.0, 2.0) as usize) * 3 + (p[0] / w * 3.0).clamp(0.0, 2.0) as usize] += 1; }
    pair.cover = cells.iter().filter(|n| **n >= 2).count() as f64 / 9.0;
    pair
}

// ---------------------------------------------------------------------------------------------------- the scan

/// The camera's low-resolution copy beside the clip (DJI's LRF, GoPro's LRV: the Library's and the seek bar's rule,
/// tests/scrub_sidecar_cases.txt), when it lasts as long as the clip (within 0.1 s)
pub fn low_res_copy(clip: &Path, duration_ms: f64) -> Option<(std::path::PathBuf, crate::bursts::Coded)> {
    let dir = clip.parent()?;
    let stem = clip.file_stem()?.to_string_lossy().into_owned();
    afp_catalog::workspace::low_res_names(&stem).into_iter().map(|n| dir.join(n))
        .filter(|p| std::fs::metadata(p).is_ok_and(|m| m.is_file() && m.len() >= 1024))
        .find_map(|p| {
            let c = crate::bursts::coded(&p).ok()?;
            let last = c.samples.iter().map(|s| s.ms).fold(0.0, f64::max) + 1000.0 / c.fps().max(1.0);
            ((last - duration_ms).abs() <= 100.0).then_some((p, c))
        })
}

/// The rate the camera turned at, from its gyro: (ms, rad/s), every sample
fn gyro_rates(clip: &Path, size: (usize, usize), fps: f64) -> Option<Vec<(f64, f64)>> {
    use gyroflow_core::gyro_source::{ FileLoadOptions, GyroSource };
    let p = clip.to_string_lossy().into_owned();
    let mut file = std::fs::File::open(clip).ok()?;
    let len = file.metadata().ok()?.len();
    let md = GyroSource::parse_telemetry_file(&mut file, len, &p, &FileLoadOptions::default(), size, fps, |_| (), std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false))).ok()?;
    let rates: Vec<(f64, f64)> = md.raw_imu.iter().filter_map(|x| x.gyro.map(|g| (x.timestamp_ms, (g[0] * g[0] + g[1] * g[1] + g[2] * g[2]).sqrt().to_radians()))).collect();
    if rates.len() > 10 { return Some(rates); }
    // A camera that writes its orientation rather than its gyro (DJI's quaternions): the turn between two of them
    let q: Vec<(&i64, &nalgebra::UnitQuaternion<f64>)> = md.quaternions.iter().collect();
    let rates: Vec<(f64, f64)> = q.windows(2).filter(|w| w[1].0 > w[0].0)
        .map(|w| (*w[1].0 as f64 / 1000.0, w[0].1.angle_to(w[1].1) / ((w[1].0 - w[0].0) as f64 / 1e6))).collect();
    (rates.len() > 10).then_some(rates)
}

/// The rate the camera turned at, from its measured motion (.afp-motion: the rotations between its frames, chained)
fn measured_rates(clip: &Path) -> Option<Vec<(f64, f64)>> {
    let m = crate::afp_motion::read_for(clip)?.ok()?;
    let base = &m.correction.video_base;
    let q = |x: &[f32; 4]| nalgebra::UnitQuaternion::from_quaternion(nalgebra::Quaternion::new(x[0] as f64, x[1] as f64, x[2] as f64, x[3] as f64));
    let rates: Vec<(f64, f64)> = base.windows(2).filter(|w| w[1].0 > w[0].0)
        .map(|w| (w[1].0 as f64 / 1000.0, q(&w[0].1).angle_to(&q(&w[1].1)) / ((w[1].0 - w[0].0) as f64 / 1e6))).collect();
    (rates.len() > 10).then_some(rates)
}

/// Rates averaged over each 1/30 s, (ms, frame widths a second): `focal` is the lens's focal length in frame widths
fn binned(rates: &[(f64, f64)], focal: f64) -> Vec<(f64, f64)> {
    let mut out: Vec<(f64, f64, usize)> = Vec::new();
    for (ms, r) in rates {
        let bin = (ms / (1000.0 / 30.0)).floor();
        match out.last_mut() {
            Some(last) if last.0 == bin => { last.1 += r; last.2 += 1; }
            _ => out.push((bin, *r, 1)),
        }
    }
    out.into_iter().map(|(bin, r, n)| ((bin + 0.5) * 1000.0 / 30.0, r / n as f64 * focal)).collect()
}

fn scan_file(clip: &Path) -> Option<std::path::PathBuf> {
    crate::file_cache("lensscan", &clip.to_string_lossy(), VERSION)
}

/// The scan of a clip, kept in the cache; made when there's none. `size`, `fps`, `duration_ms`: the clip's; `focal`:
/// the focal length of a lens near the clip's, in frame widths (the rates the gyro says turned into the picture's)
pub fn scan(clip: &Path, size: (usize, usize), fps: f64, duration_ms: f64, focal: f64, stop: &dyn Fn() -> bool, progress: &dyn Fn(f64)) -> Result<Scan, String> {
    if let Some(s) = scan_file(clip).and_then(|f| std::fs::read_to_string(f).ok()).and_then(|t| serde_json::from_str::<Scan>(&t).ok()) {
        return Ok(s);
    }
    let started = std::time::Instant::now();
    let mut out = Scan { duration_ms, ..Default::default() };
    // The rate first: what's there without decoding
    let rates = match gyro_rates(clip, size, fps) {
        Some(r) => { out.rate_from = "gyro".into(); Some(r) }
        None => measured_rates(clip).inspect(|_| out.rate_from = "measured motion".into()),
    };
    if let Some(r) = &rates { out.rates = binned(r, focal); } else { out.rate_from = "picture".into(); }
    // The picture: the low-res copy, every frame of it when nothing else says how fast the camera turned
    let (file, coded, runs, hardware) = match low_res_copy(clip, duration_ms) {
        Some((p, c)) if rates.is_none() => { out.picture = "low-res copy, every frame".into(); let n = c.samples.len(); (p, c, vec![crate::bursts::Run { first: 0, count: n }], false) }
        Some((p, c)) => { out.picture = "low-res copy, keyframes".into(); let r = crate::bursts::key_runs(&c, BURST_AFTER, 1); (p, c, r, false) }
        None => {
            let c = crate::bursts::coded(clip)?;
            out.picture = "clip, keyframes".into();
            // A 60 fps clip's bursts span what a 30 fps one's do
            let after = BURST_AFTER * (c.fps() / 30.0).round().max(1.0) as usize;
            let r = crate::bursts::key_runs(&c, after, 1);
            (clip.to_path_buf(), c, r, true)
        }
    };
    let mut tracker = Tracker::new(SCAN_POINTS, TrackingMethod::Klt, KltDevice::Gpu(None))?;
    let total = runs.iter().map(|r| r.count).sum::<usize>().max(1);
    let mut last: Option<(usize, f64)> = None;
    let mut done = 0usize;
    let mut failed = None;
    // The frames' size, as decode makes them; a first frame of a run starts the tracker over
    let w = SCAN_WIDTH.min(coded.size.0).max(16) & !1;
    let h = ((coded.size.1 as f64 * w as f64 / coded.size.0.max(1) as f64 / 2.0).round() as u32 * 2).max(2);
    let decoded = crate::bursts::decode(&file, &coded, &runs, SCAN_WIDTH, hardware, &mut |run, ms, px| {
        if stop() { return false; }
        done += 1;
        if done % 64 == 0 { progress(done as f64 / total as f64); }
        if last.is_none_or(|l| l.0 != run) { tracker.reset(); }
        match tracker.track(w, h, w as usize, px) {
            Ok(obs) => {
                if let Some((_, prev)) = last.filter(|l| l.0 == run) {
                    if ms > prev { out.pairs.push(pair_of(&obs, (w, h), ms, ms - prev)); }
                }
            }
            Err(e) => { failed = Some(e); return false; }
        }
        last = Some((run, ms));
        true
    });
    if stop() { return Err("cancelled".into()); }
    if let Some(e) = failed { return Err(format!("tracking: {e}")); }
    decoded?;
    out.seconds = started.elapsed().as_secs_f64();
    log::info!("Lens stretches: {} scanned ({}, rate from {}) in {:.1} s: {} pairs", clip.display(), out.picture, out.rate_from, out.seconds, out.pairs.len());
    if let Some(f) = scan_file(clip) {
        if let Some(d) = f.parent() { let _ = std::fs::create_dir_all(d); }
        let _ = std::fs::write(&f, serde_json::to_string(&out).unwrap_or_default());
    }
    Ok(out)
}

// ---------------------------------------------------------------------------------------------------- scoring

/// Points tracked from one frame to the next at which a pair counts as having all there is to track
const TEXTURE_FULL: f64 = 150.0;
/// The speed across the frame (widths a second) at which the readout shows as much as it will, and past which the
/// blur starts to lose the points: past twice that, nothing
const READOUT_FULL: f64 = 0.5;
const BLUR: f64 = 2.0;
/// The speed on each axis at which the sweep counts as full
const SWEEP_FULL: f64 = 0.15;

fn mean(v: impl Iterator<Item = f64>) -> f64 {
    let (s, n) = v.fold((0.0, 0usize), |(s, n), x| (s + x, n + 1));
    if n == 0 { 0.0 } else { s / n as f64 }
}

/// The mean of the largest quarter of `v` (at least one)
fn fastest_quarter(mut v: Vec<f64>) -> f64 {
    if v.is_empty() { return 0.0; }
    v.sort_by(|a, b| b.total_cmp(a));
    let n = v.len().div_ceil(4);
    mean(v[..n].iter().copied())
}

/// How much a speed across the frame shows the readout: more the faster, up to READOUT_FULL; less past BLUR, as the
/// blur loses the points
fn readout_of(speed: f64) -> f64 {
    if speed <= BLUR { (speed / READOUT_FULL).min(1.0) } else { (1.0 - (speed - BLUR) / BLUR).max(0.0) }
}

/// The score of the stretch from `from` to `to` (ms)
pub fn score(scan: &Scan, from: f64, to: f64) -> Stretch {
    let pairs: Vec<&Pair> = scan.pairs.iter().filter(|p| p.ms >= from && p.ms < to).collect();
    let mut s = Stretch { from_ms: from, to_ms: to, ..Default::default() };
    if pairs.len() < 3 { return s; }
    let tracked: f64 = pairs.iter().map(|p| p.tracked as f64).sum();
    s.texture = mean(pairs.iter().map(|p| (p.tracked as f64 / TEXTURE_FULL).min(1.0)));
    s.rigid = if tracked > 0.0 { pairs.iter().map(|p| p.rigid * p.tracked as f64).sum::<f64>() / tracked } else { 0.0 };
    s.cover = mean(pairs.iter().map(|p| p.cover));
    // Broken where the points are lost: a cut, a blur, the camera covered
    let mut t: Vec<usize> = pairs.iter().map(|p| p.tracked).collect();
    t.sort_unstable();
    let typical = t[t.len() / 2] as f64;
    s.unbroken = 1.0 - pairs.iter().filter(|p| (p.tracked as f64) < (0.25 * typical).max(12.0)).count() as f64 / pairs.len() as f64;
    // The readout: how fast it turned (the rates the gyro or the measured motion say, else the picture's), in the
    // picture's terms. From the fastest quarter of the stretch: a sharp turn of 2-3 s shows the readout as well inside
    // 10 s as alone, and a drone's flight is slow but for its turns (Anton, 2026-12-16)
    let rates: Vec<f64> = scan.rates.iter().filter(|r| r.0 >= from && r.0 < to).map(|r| r.1).collect();
    s.readout = if rates.len() >= 10 { fastest_quarter(rates.iter().map(|r| readout_of(*r)).collect()) }
                else { fastest_quarter(pairs.iter().map(|p| readout_of(p.vx.abs() + 0.5 * p.vy.abs()) * p.rigid).collect()) };
    let (mx, my) = (mean(pairs.iter().map(|p| p.vx.abs())), mean(pairs.iter().map(|p| p.vy.abs())));
    s.sweep = ((mx / SWEEP_FULL).min(1.0) * (my / SWEEP_FULL).min(1.0)).sqrt();
    s.score = s.rigid * s.rigid * s.texture * s.cover.sqrt() * s.unbroken * s.unbroken * (0.2 + 0.45 * s.readout + 0.35 * s.sweep);
    s
}

/// The best stretches of `len_ms` that don't overlap each other or `taken` (but by a twentieth), best first, at most `count`; ones with
/// nothing to say (score 0) left out. Every half second tried
pub fn best(scan: &Scan, len_ms: f64, count: usize, taken: &[(f64, f64)]) -> Vec<Stretch> {
    let len = len_ms.min(scan.duration_ms);
    if !(len > 0.0) { return Vec::new(); }
    let mut all: Vec<Stretch> = Vec::new();
    let mut from = 0.0;
    loop {
        let to = (from + len).min(scan.duration_ms);
        all.push(score(scan, to - len, to));
        if to >= scan.duration_ms { break; }
        from += 500.0;
    }
    all.sort_by(|a, b| b.score.total_cmp(&a.score));
    let mut out: Vec<Stretch> = Vec::new();
    // A hair of overlap allowed: 300 frames at 29.97 fps are 10.01 s, and on a half-second grid two neighbours
    // would otherwise never both fit
    let slack = 0.05 * len;
    let free = |s: &Stretch, taken: &[(f64, f64)]| taken.iter().all(|t| s.to_ms <= t.0 + slack || s.from_ms + slack >= t.1);
    for s in all {
        if out.len() >= count || s.score <= 0.0 { break; }
        let mut used: Vec<(f64, f64)> = taken.to_vec();
        used.extend(out.iter().map(|o| (o.from_ms, o.to_ms)));
        if free(&s, &used) { out.push(s); }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn obs(points: &[([f64; 2], [f64; 2])]) -> Vec<Observation> {
        points.iter().enumerate().map(|(i, (a, b))| Observation { id: i as u32, a: [a[0] as f32, a[1] as f32], b: [b[0] as f32, b[1] as f32] }).collect()
    }

    /// A scene panned 4 px right and a school of fish (a third of the points) swimming 6 px down its own way: the pan
    /// is the motion found, the fish are what it doesn't hold
    #[test]
    fn fish_swimming_their_own_way_are_not_the_scene() {
        let mut pts = Vec::new();
        for i in 0..60 {
            let a = [10.0 + (i % 10) as f64 * 45.0, 10.0 + (i / 10) as f64 * 40.0];
            pts.push((a, [a[0] + 4.0, a[1]]));
        }
        for i in 0..30 {
            let a = [100.0 + (i % 6) as f64 * 20.0, 80.0 + (i / 6) as f64 * 15.0];
            pts.push((a, [a[0] + 1.0, a[1] + 6.0]));
        }
        let p = pair_of(&obs(&pts), (480, 270), 1000.0, 1000.0 / 30.0);
        assert!((p.rigid - 60.0 / 90.0).abs() < 0.02, "{p:?}");
        assert!((p.vx - 4.0 / 480.0 * 30.0).abs() < 1e-3 && p.vy.abs() < 1e-3, "{p:?}");
        assert!(p.cover > 0.8, "{p:?}");
    }

    #[test]
    fn a_turn_in_the_picture_is_its_roll() {
        let (c, a) = ([240.0, 135.0], 0.5f64.to_radians());
        let pts: Vec<([f64; 2], [f64; 2])> = (0..80).map(|i| {
            let p = [20.0 + (i % 10) as f64 * 48.0, 15.0 + (i / 10) as f64 * 32.0];
            let (dx, dy) = (p[0] - c[0], p[1] - c[1]);
            (p, [c[0] + dx * a.cos() - dy * a.sin(), c[1] + dx * a.sin() + dy * a.cos()])
        }).collect();
        let p = pair_of(&obs(&pts), (480, 270), 0.0, 100.0);
        assert!((p.roll - 5.0).abs() < 0.05 && p.rigid > 0.99, "{p:?}");
    }

    fn pair(ms: f64, vx: f64, vy: f64, rigid: f64, tracked: usize) -> Pair { Pair { ms, dt: 33.0, vx, vy, roll: 0.0, tracked, rigid, cover: 1.0 } }

    /// A clip that sits still for 10 s, then shakes over a rigid scene for 5 s, then follows fish that fill the frame:
    /// the shaking is the best, and only once
    #[test]
    fn the_shaking_over_a_still_scene_is_picked() {
        let mut scan = Scan { duration_ms: 30_000.0, ..Default::default() };
        for i in 0..900 {
            let ms = i as f64 * 1000.0 / 30.0;
            let shake = (i as f64 * 0.7).sin();
            scan.pairs.push(match ms {
                t if t < 10_000.0 => pair(ms, 0.01, 0.0, 0.95, 200),
                t if t < 15_000.0 => pair(ms, 0.5 * shake, 0.3 * (i as f64 * 0.4).cos(), 0.9, 180),
                _ => pair(ms, 0.4 * shake, 0.3, 0.35, 200),
            });
        }
        let best = best(&scan, 3300.0, 3, &[]);
        // (its middle in the shaking: a window needs only a quarter of it fast)
        let mid = (best[0].from_ms + best[0].to_ms) / 2.0;
        assert!((10_000.0..15_000.0).contains(&mid), "{best:?}");
        assert!(best.windows(2).all(|w| w[0].score >= w[1].score));
        // None of the rest overlaps it (but by a twentieth)
        assert!(best[1..].iter().all(|s| s.to_ms <= best[0].from_ms + 165.0 || s.from_ms + 165.0 >= best[0].to_ms), "{best:?}");
        // The fish lose to the still start
        let fish = score(&scan, 20_000.0, 23_300.0);
        let still = score(&scan, 2_000.0, 5_300.0);
        assert!(fish.rigid < 0.4 && fish.score < best[0].score / 3.0, "{fish:?}");
        assert!(still.readout < 0.1 && still.score < best[0].score, "{still:?}");
    }

    #[test]
    fn a_sharp_turn_counts_in_full_inside_a_slow_flight() {
        // 10 s of a drone gliding (0.02 widths a second) with a 2.5 s turn at 0.6: the turn is the readout's
        let rates: Vec<(f64, f64)> = (0..300).map(|i| { let ms = i as f64 * 1000.0 / 30.0; (ms, if (4000.0..6500.0).contains(&ms) { 0.6 } else { 0.02 }) }).collect();
        let pairs: Vec<Pair> = (0..60).map(|i| Pair { ms: i as f64 * 166.0, dt: 33.0, vx: 0.02, vy: 0.01, roll: 0.0, tracked: 300, rigid: 1.0, cover: 1.0 }).collect();
        let scan = Scan { picture: String::new(), rate_from: String::new(), duration_ms: 10_000.0, pairs, rates, seconds: 0.0 };
        let s = score(&scan, 0.0, 10_000.0);
        assert!(s.readout > 0.95, "{}", s.readout);
        let glide = Scan { rates: (0..300).map(|i| (i as f64 * 1000.0 / 30.0, 0.02)).collect(), ..scan.clone() };
        assert!(score(&glide, 0.0, 10_000.0).readout < 0.1);
    }

    #[test]
    fn past_the_blur_the_readout_counts_less() {
        assert_eq!(readout_of(0.0), 0.0);
        assert_eq!(readout_of(READOUT_FULL), 1.0);
        assert_eq!(readout_of(BLUR), 1.0);
        assert!(readout_of(BLUR * 1.5) < 0.6);
        assert_eq!(readout_of(BLUR * 3.0), 0.0);
    }
}
