// SPDX-License-Identifier: GPL-3.0-or-later
//
// A clip's lens found from its own picture (docs/design/optical-without-gyroflow.md, step 4), with Gyroflow's own code for it
// (gyroflow-core's lens_from_video, gyroflow/gyroflow#1296): the frames decoded here, tracked and judged there.
//
// - Find (`find`): the known lenses of the clip's camera, nearest first (lens_from_video::candidates: the one the player
//   takes now, then Gyroflow's database for this frame size, then other sizes scaled or cropped, then sibling cameras),
//   tried on three parts of the clip in air and under water. A lens without a readout, or with one for another frame
//   rate, gets it measured on the clip. Tens of seconds.
// - Estimate (`estimate`): a lens and its readout estimated from a stretch of the clip, then judged on the parts it
//   wasn't made from, as a known one is. Under a minute.
// - Estimate as linear (`estimate` with `linear`): the same, for a picture the camera has already made straight (a
//   phone, distortion correction or in-camera stabilization on): only the focal length and the readout are fitted
//   (lens_from_video::estimate_linear), and the lens is a "Focal length only" profile (lens_pick::focal_profile).
//
// What was found is kept for the clip (`Kept`, in the cache) with each lens as a profile of the clip's frame, the
// readout as measured. `keep` then makes one the lens of the clip's whole mode in the player's own database
// (lens_db::assign): nothing changes before that.

use std::io::Read;
use std::path::Path;
use std::process::{ Command, Stdio };
use gyroflow_core::{ filesystem, gyro_source::TrackingMethod, lens_profile::LensProfile, util,
                     stabilization_params::ReadoutDirection,
                     lens_from_video::{ self as lfv, Candidate, Fragment, FragmentBuilder, Verdict },
                     synchronization::optical_motion::{ KltDevice, Tracker } };
use serde::{ Deserialize, Serialize };
use crate::lens_pick::Clip;

/// One lens tried, or the estimate, as kept for the clip
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Tried {
    /// "0", "1"... in the order tried; "estimate"
    pub n: String,
    pub name: String,
    /// More of it, for an estimate: what it started from, its focal length ("" for one tried)
    #[serde(default)]
    pub about: String,
    /// "good", "single", "loose", "poor" (lens_from_video::Verdict); an estimate not judged on another part of the
    /// clip: "unchecked"
    pub verdict: String,
    /// It fits (good or single), as Gyroflow's Auto takes it
    pub fits: bool,
    /// The light's refraction it fits in (1 in air, 1.33 under water), and whether the picture told the two apart
    pub refraction: f64,
    pub medium_sure: bool,
    /// The readout, ms, and whether it was measured on the clip (not the profile's own)
    pub readout_ms: Option<f64>,
    pub readout_measured: bool,
    /// How far the lens moved when let go, px, and what a lens that fits stays within
    pub moved: f64,
    pub limit: f64,
    /// The profile it is in the clip's frame, the readout as measured: what `keep` keeps (Gyroflow's JSON)
    pub profile: Option<serde_json::Value>,
    /// A lens with a readout of its own: the readout measured with it on the clip's best stretch for it, ms (a wrong
    /// one in a profile was never measured again: the picture skewed on jerks). Shown beside its own where they differ
    #[serde(default)]
    pub readout_here_ms: Option<f64>,
}

/// What was found for a clip, kept in the cache until a lens of it is kept
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Kept {
    pub clip: String,
    /// The clip's mode as the player's own database keeps lenses (lens_db::ModeKey::describe)
    pub mode: String,
    pub tried: Vec<Tried>,
    /// The one that fits best (its `n`), as lens_from_video takes it
    pub accepted: Option<String>,
    /// Parts of the clip that had a scene to judge by; none moving through space (a camera turned on a tripod)
    pub fragments_with_scene: usize,
    pub no_translation: bool,
    pub estimate: Option<Tried>,
    pub doubts: Vec<String>,
    /// Found with Quick on (stopped at the first lens that fits), and how many lenses it left untried then
    #[serde(default)]
    pub quick: bool,
    #[serde(default)]
    pub untried: usize,
    /// The stretches of the clip it was found on (stretches.rs): Find's, the parts each lens was tried on, the best
    /// first; Estimate's, the one fitted on and those it was judged on. And what the scan read the clip's motion from
    #[serde(default)]
    pub tried_on: Vec<crate::stretches::Stretch>,
    #[serde(default)]
    pub fitted_on: Option<crate::stretches::Stretch>,
    #[serde(default)]
    pub judged_on: Vec<crate::stretches::Stretch>,
    #[serde(default)]
    pub scanned: String,
}

/// Where a clip's findings are kept
fn kept_file(video: &Path) -> Option<std::path::PathBuf> {
    crate::file_cache("lensfind", &video.to_string_lossy(), "1")
}

pub fn read_kept(video: &Path) -> Option<Kept> {
    serde_json::from_str(&std::fs::read_to_string(kept_file(video)?).ok()?).ok()
}

fn write_kept(video: &Path, k: &Kept) {
    if let Some(f) = kept_file(video) {
        if let Some(d) = f.parent() { let _ = std::fs::create_dir_all(d); }
        let _ = std::fs::write(&f, serde_json::to_string(k).unwrap_or_default());
    }
}

/// The clip as the lens is found for it: its path, size, rate, length, and its camera
struct Video {
    path: String,
    size: (usize, usize),
    fps: f64,
    duration_ms: f64,
    clip: Clip,
    /// Gyroflow's brand and model ("GoPro", "HERO4 Black")
    camera: (String, String),
}

fn video(path: &Path) -> Result<Video, String> {
    // The camera's own calibration of this very clip: nothing to find (Anton, 2026-11-24: not even offered)
    if crate::probe::lens_in_the_file(&path.to_string_lossy()) { return Err(crate::probe::LENS_IN_THE_FILE.into()); }
    video_of(path)
}

/// The clip, its own lens or not (the stretches' report reads the camera's readout of such a clip, to compare)
fn video_of(path: &Path) -> Result<Video, String> {
    let p = path.to_string_lossy().into_owned();
    let url = filesystem::path_to_url(&p);
    let mut file = std::fs::File::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let size = file.metadata().map_err(|e| e.to_string())?.len();
    let meta = util::get_video_metadata(&mut file, size, &url).map_err(|e| format!("not a video Gyroflow reads: {e}"))?;
    let options = gyroflow_core::telemetry_parser::InputOptions { probe_only: true, ..Default::default() };
    let clip = match gyroflow_core::telemetry_parser::Input::from_stream_with_options(&mut file, size, &p, |_| (), std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false)), options) {
        Ok(input) => Clip::from_input(&p, &input, meta.width, meta.height, meta.fps),
        Err(_) => Clip::from_file(&p, meta.width, meta.height, meta.fps),
    };
    let camera = match &clip.id {
        Some(id) if !id.brand.is_empty() => (id.brand.clone(), id.model.clone()),
        // A camera Gyroflow doesn't read (a HERO3, a HERO4): its brand and model as the player names it
        _ => match clip.camera.split_once(' ') { Some((b, m)) => (b.to_string(), m.to_string()), None => (clip.camera.clone(), String::new()) },
    };
    Ok(Video { path: p, size: (meta.width, meta.height), fps: meta.fps, duration_ms: meta.duration_s * 1000.0, clip, camera })
}

/// A part of the clip tracked as lens_from_video tracks it: every `frame_step`th frame, at TRACKED_WIDTH, gray
fn track(v: &Video, range_ms: (f64, f64), stop: &dyn Fn() -> bool) -> Result<Fragment, String> {
    let step = lfv::frame_step(v.fps);
    let tw = lfv::TRACKED_WIDTH.min(v.size.0 as u32);
    let th = (((v.size.1 as f64 * tw as f64 / v.size.0 as f64) / 2.0).round() * 2.0) as u32;
    let frames = (((range_ms.1 - range_ms.0) / 1000.0 * v.fps) / step as f64).floor().max(1.0) as usize;
    let mut cmd = Command::new(crate::tools::tool("ffmpeg"));
    cmd.args(["-nostdin", "-v", "error", "-noautorotate", "-ss", &format!("{:.3}", range_ms.0 / 1000.0), "-i"]).arg(&v.path)
        .args(["-map", "0:v:0", "-vf", &format!("select=not(mod(n\\,{step})),scale={tw}:{th}:flags=area"), "-fps_mode", "passthrough",
               "-frames:v", &frames.to_string(), "-pix_fmt", "gray", "-f", "rawvideo", "-"])
        .stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null());
    #[cfg(windows)]
    { use std::os::windows::process::CommandExt; cmd.creation_flags(0x0800_0000); }
    let mut ff = cmd.spawn().map_err(|e| format!("ffmpeg: {e}"))?;
    let mut out = ff.stdout.take().ok_or("ffmpeg: no output")?;
    let mut buf = vec![0u8; (tw * th) as usize];
    let mut tracker = Tracker::new(lfv::TRACKED_POINTS, TrackingMethod::Klt, KltDevice::Gpu(None))?;
    let interval = step as f64 * 1000.0 / v.fps;
    let mut builder = FragmentBuilder::new(v.size, (tw, th), interval);
    let mut slot = 0;
    while out.read_exact(&mut buf).is_ok() {
        if stop() { let _ = ff.kill(); let _ = ff.wait(); return Err("cancelled".into()); }
        builder.push_frame(range_ms.0 + slot as f64 * interval, &tracker.track(tw, th, tw as usize, &buf)?);
        slot += 1;
    }
    let _ = ff.wait();
    Ok(builder.finish())
}

/// The clip's best stretches for a lens, from a scan of its motion (stretches.rs): `count` of `frames` tracked frames
/// each, not overlapping each other or `taken`. None when the clip can't be scanned (a file that isn't an MP4): the
/// fixed parts then, as before. `focal`: a lens near the clip's, its focal length in frame widths
fn stretches_of(v: &Video, focal: f64, frames: usize, count: usize, taken: &[(f64, f64)], scanned: &mut String, stop: &dyn Fn() -> bool) -> Option<Vec<crate::stretches::Stretch>> {
    let scan = match crate::stretches::scan(Path::new(&v.path), v.size, v.fps, v.duration_ms, focal, stop, &|_| ()) {
        Ok(s) => s,
        Err(e) => { log::warn!("Lens stretches: {} not scanned ({e}): the fixed parts", v.path); return None; }
    };
    *scanned = format!("{}, its rate from the {}", scan.picture, scan.rate_from);
    let (a, b) = lfv::fragment_from(0.0, v.duration_ms, v.fps, frames);
    let best = crate::stretches::best(&scan, b - a, count, taken);
    for s in &best { log::info!("Lens stretches: {:.1}-{:.1} s, score {:.3} (rigid {:.2}, texture {:.2}, cover {:.2}, unbroken {:.2}, readout {:.2}, sweep {:.2})", s.from_ms / 1000.0, s.to_ms / 1000.0, s.score, s.rigid, s.texture, s.cover, s.unbroken, s.readout, s.sweep); }
    (!best.is_empty()).then_some(best)
}

/// A lens's focal length in frame widths (1 for none: only the scan's rates from the gyro use it)
fn focal_of(c: Option<&Candidate>, v: &Video) -> f64 {
    c.map(|c| (c.lens.fx + c.lens.fy) / 2.0 / v.size.0.max(1) as f64).filter(|f| f.is_finite() && *f > 0.0).unwrap_or(0.6)
}

/// The media a lens is tried in: the clip's own (source.underwater, else as the camera recorded), else both
fn media(path: &Path) -> Vec<f64> {
    match crate::water::refraction_for(path) {
        Some(r) => vec![r],
        None => vec![1.0, crate::water::WATER_REFRACTION],
    }
}

/// A candidate as a profile of the clip's frame, the readout as measured on it (none when not measured and it has none)
fn profile_of(c: &Candidate, v: &Video, readout_ms: Option<f64>) -> Option<LensProfile> {
    let mut p = if c.loadable { c.profile.clone()? } else { lfv::brought_profile(c, v.size, v.fps)? };
    if let Some(r) = readout_ms {
        p.frame_readout_time = Some(r.abs());
        p.frame_readout_direction = Some(if r < 0.0 { ReadoutDirection::BottomToTop } else { ReadoutDirection::TopToBottom });
    }
    Some(p)
}

fn verdict_name(v: Verdict) -> &'static str {
    match v { Verdict::Good => "good", Verdict::Single => "single", Verdict::Loose => "loose", Verdict::Poor => "poor" }
}

/// The known lenses of the clip's camera, the one the player takes now first; not a GoPro's Max Lens Mod for a clip
/// recorded without it (GX010020, Linear: Find tried only HERO12 Max Lens Mod fisheyes); a phone's, only its model's
/// and the camera of it that recorded the clip (IMG_6482, wide: an estimate started from the iPhone 14 Pro's 3x) — the
/// one the player takes now (a focal length only, from the curated list) stays first
fn candidates_for(v: &Video) -> Vec<Candidate> {
    let loaded = crate::lens_pick::for_clip(&v.path, &v.clip, false).map(|p| p.profile);
    let phone = v.clip.meta.as_ref().filter(|m| m.is_phone() && !m.model.trim().is_empty());
    lfv::candidates(crate::lens_pick::database(), (&v.camera.0, &v.camera.1, ""), v.size, v.fps, loaded.as_ref(), 1.0)
        .into_iter().filter(|c| {
            let p = c.profile.as_ref();
            !other_lens_mod(&v.camera.0, &v.camera.1, &v.clip.lens_mode, &[&c.name, p.map_or("", |p| &p.lens_model), p.map_or("", |p| &p.camera_setting)])
                && (c.is_loaded || phone.is_none_or(|m| p.is_some_and(|p| crate::lens_pick::phone_profile_of(m, p))))
        }).collect()
}

/// Whether a profile (its name, lens model, camera setting: `names`) is a GoPro's Max Lens Mod one ("Max..." or "MLM"
/// a word of them, the MAX camera itself aside) offered for a clip whose lens mode isn't the mod's: another lens
fn other_lens_mod(brand: &str, model: &str, lens_mode: &str, names: &[&str]) -> bool {
    let max_word = |t: &str| t.split(|ch: char| !ch.is_ascii_alphanumeric()).map(|w| w.to_ascii_lowercase())
        .any(|w| (w.starts_with("max") && w != "maximum") || w == "mlm");
    if !brand.eq_ignore_ascii_case("gopro") || max_word(model) { return false; }
    names.iter().any(|n| max_word(n)) && !lens_mode.to_ascii_lowercase().contains("max")
}

/// Find: the known lenses tried on three parts of the clip, nearest first. `quick`: stopped at the first that fits (a
/// "good" verdict, with a readout: its own or measured), else every one tried and the nearest of those that fit taken
/// (Gyroflow's Auto). `progress`: 0-1; `partial`: what's found so far, after each lens (the dialogs show it as it comes)
pub fn find(path: &Path, quick: bool, progress: &(dyn Fn(f64) + Sync), stop: &(dyn Fn() -> bool + Sync), partial: &dyn Fn(&Kept)) -> Result<Kept, String> {
    let v = video(path)?;
    let candidates = candidates_for(&v);
    if candidates.is_empty() { return Err(format!("{} {}: no known lens of this camera to try", v.camera.0, v.camera.1)); }
    // The parts tried on: the clip's best stretches (stretches.rs), else the fixed ones
    let mut scanned = String::new();
    let stretches = stretches_of(&v, focal_of(candidates.first(), &v), lfv::CHECK_FRAMES, 3, &[], &mut scanned, stop);
    if stop() { return Err("cancelled".into()); }
    let parts: Vec<(f64, f64)> = match &stretches {
        Some(s) => s.iter().map(|s| (s.from_ms, s.to_ms)).collect(),
        None => lfv::automatic_fragments(v.duration_ms, v.fps),
    };
    let mut fragments = Vec::new();
    for (i, r) in parts.iter().enumerate() {
        fragments.push(track(&v, *r, stop)?);
        progress(0.6 * (i + 1) as f64 / parts.len().max(1) as f64);
    }
    let media = media(path);
    let current = media[0];
    let mut k = read_kept(path).unwrap_or_default();
    k.clip = v.path.clone();
    k.mode = crate::lens_db::ModeKey::of(&v.path, &v.clip).describe();
    k.quick = quick;
    k.tried.clear();
    k.accepted = None;
    k.untried = 0;
    k.tried_on = stretches.unwrap_or_default();
    k.scanned = scanned;
    let best_tracks = fragments.first().map(|f| f.tracks());
    // One lens at a time, each told on its own (what's found so far shown as it comes, and Quick stops early)
    let mut known = lfv::KnownProfiles::default();
    for (i, c) in candidates.iter().enumerate() {
        let n = candidates.len() as f64;
        let one = lfv::find_known(&fragments, std::slice::from_ref(c), &media, current, stop, &|p| progress(0.6 + 0.4 * (i as f64 + p) / n));
        if stop() { return Err("cancelled".into()); }
        let Some(r) = one.tried.into_iter().next() else { continue };
        known.fragments_with_scene = known.fragments_with_scene.max(one.fragments_with_scene);
        known.no_translation |= one.no_translation;
        let m = r.matching();
        let good = m.verdict == Verdict::Good;
        // Its own readout measured again on the best stretch, the lens as it is (Anton 2026-12-16): a wrong one in a
        // profile skews the picture on jerks, and Find took it as it was
        let readout_here_ms = match (&best_tracks, c.readout_ms, fragments.first()) {
            (Some(t), Some(_), Some(f)) if !k.tried_on.is_empty() && f.frame_ms > 0.0 =>
                lfv::check_profile(t, &c.lens.with_refraction(r.refraction()), None, stop).ok().map(|x| x.readout * f.frame_ms).filter(|r| r.is_finite()),
            _ => None,
        };
        if let (Some(own), Some(here)) = (c.readout_ms, readout_here_ms) {
            log::info!("Lens from video: {} - its readout {own:.2} ms, measured on the best stretch {here:.2} ms{}", c.label(), if readout_differs(own, here) { " (differs)" } else { "" });
        }
        k.tried.push(Tried {
            n: i.to_string(), name: c.label(), about: String::new(), verdict: verdict_name(m.verdict).into(), fits: good || m.verdict == Verdict::Single,
            refraction: r.refraction(), medium_sure: r.medium_sure, readout_ms: m.readout_ms, readout_measured: m.readout_measured,
            moved: m.moved, limit: m.limit,
            profile: profile_of(c, &v, m.readout_ms).and_then(|p| p.get_json().ok()).and_then(|j| serde_json::from_str(&j).ok()),
            readout_here_ms,
        });
        known.tried.push(r);
        k.fragments_with_scene = known.fragments_with_scene;
        k.no_translation = known.no_translation;
        // Kept as it goes, for the lens dialogs to show what's found so far (gyroflow-optical --lenses)
        write_kept(path, &k);
        partial(&k);
        // Good enough: it fits, with a readout to correct the rolling shutter by
        if quick && good && m.readout_ms.is_some() {
            k.untried = candidates.len() - i - 1;
            break;
        }
    }
    // The nearest of those that fit (Quick: the one it stopped at)
    k.accepted = (0..known.tried.len()).filter(|i| known.tried[*i].matching().verdict == Verdict::Good)
        .min_by(|a, b| known.tried[*a].matching().moved.total_cmp(&known.tried[*b].matching().moved)).map(|i| i.to_string());
    write_kept(path, &k);
    Ok(k)
}

/// Estimate: a lens and its readout from a stretch of the clip (the first MAX_FRAMES tracked frames), started from the
/// nearest known one, judged on the other parts of the clip. In the clip's medium, else the one Find saw, else air.
/// `linear`: the picture taken as already straight, only its focal length and readout fitted (`linear_profile`)
pub fn estimate(path: &Path, linear: bool, progress: &(dyn Fn(f64) + Sync), stop: &(dyn Fn() -> bool + Sync)) -> Result<Kept, String> {
    estimate_at(path, linear, None, progress, stop)
}

/// Estimate, fitted on the stretch from `at` (ms) when it's given, for comparing stretches (gyroflow-optical
/// --estimate-lens --at): else on the clip's best (stretches.rs), the next best when one has no scene to fit
pub fn estimate_at(path: &Path, linear: bool, at: Option<f64>, progress: &(dyn Fn(f64) + Sync), stop: &(dyn Fn() -> bool + Sync)) -> Result<Kept, String> {
    let v = video(path)?;
    let mut k = read_kept(path).unwrap_or_default();
    let candidates = candidates_for(&v);
    // Started from what Find thought best, else the nearest known that Find didn't find to fit poorly (GX010020: an
    // estimate started from a fisheye of another lens), else a plain wide lens
    let poor = |i: usize| k.tried.iter().any(|t| t.n == i.to_string() && t.verdict == "poor");
    // A linear estimate without a lens of the camera starts from a 24 mm (the generic rectilinear one), not the fisheye
    let generic = lfv::candidates::generic(v.size).into_iter().nth(if linear { 1 } else { 0 });
    let start = k.accepted.as_ref().and_then(|n| n.parse::<usize>().ok()).and_then(|i| candidates.get(i).cloned())
        .or_else(|| candidates.iter().enumerate().find(|(i, _)| !poor(*i)).map(|(_, c)| c.clone()))
        .or(generic)
        .ok_or("no lens to start from")?;
    let refraction = crate::water::refraction_for(path)
        .or_else(|| k.accepted.as_ref().and_then(|n| k.tried.iter().find(|t| &t.n == n)).map(|t| t.refraction))
        .unwrap_or(1.0);
    // Fitted on the clip's best stretch for it (stretches.rs), else the next when one has no scene to fit (a camera
    // turned on the spot); a clip that can't be scanned, on its first ten seconds as before
    let mut scanned = String::new();
    let focal = focal_of(Some(&start), &v);
    let tries: Vec<Option<crate::stretches::Stretch>> = match at {
        Some(ms) => { let (a, b) = lfv::fragment_from(ms, v.duration_ms, v.fps, lfv::MAX_FRAMES); vec![Some(crate::stretches::Stretch { from_ms: a, to_ms: b, ..Default::default() })] }
        None => match stretches_of(&v, focal, lfv::MAX_FRAMES, 3, &[], &mut scanned, stop) {
            Some(s) => s.into_iter().map(Some).collect(),
            None => vec![None],
        },
    };
    if stop() { return Err("cancelled".into()); }
    progress(0.1);
    let fit = if linear { lfv::estimate_linear } else { lfv::estimate };
    let mut found = None;
    let mut why = String::new();
    for s in &tries {
        let fitted = s.map(|s| (s.from_ms, s.to_ms)).unwrap_or_else(|| lfv::fragment_from(0.0, v.duration_ms, v.fps, lfv::MAX_FRAMES));
        let fragment = track(&v, fitted, stop)?;
        progress(0.3);
        match fit(&fragment.tracks(), &start.lens.with_refraction(refraction), fragment.frame_ms, stop, &|p| progress(0.3 + 0.5 * p)) {
            Ok(e) => { found = Some((e, fitted, *s)); break; }
            Err(e) => { log::info!("Lens from video: no estimate on {:.1}-{:.1} s: {e:?}", fitted.0 / 1000.0, fitted.1 / 1000.0); why = format!("{e:?}"); }
        }
        if stop() { return Err("cancelled".into()); }
    }
    let (e, fitted, fitted_on) = found.ok_or_else(|| format!("no estimate: {why}"))?;
    if stop() { return Err("cancelled".into()); }
    // Judged as a known lens is, on the parts of the clip it wasn't made from: the best stretches apart from it, else
    // the fixed parts
    let judged: Vec<crate::stretches::Stretch> = if fitted_on.is_some() || at.is_some() {
        stretches_of(&v, focal, lfv::CHECK_FRAMES, 3, &[fitted], &mut scanned, stop).unwrap_or_default()
    } else { Vec::new() };
    let parts: Vec<(f64, f64)> = if judged.is_empty() { lfv::automatic_fragments(v.duration_ms, v.fps) } else { judged.iter().map(|s| (s.from_ms, s.to_ms)).collect() };
    let mut apart = Vec::new();
    for i in lfv::apart_from(&parts, fitted) { apart.push(track(&v, parts[i], stop)?); }
    progress(0.9);
    let m = (!apart.is_empty()).then(|| lfv::check_lens(&apart, &e.lens, Some(e.readout_ms), stop));
    let (brand, model) = (&v.camera.0, &v.camera.1);
    let profile = if linear { linear_profile(&e, v.size, v.fps, refraction != 1.0, (brand, model))? }
                  else { lfv::profile(&e, Some(e.readout_ms), v.size, v.fps, refraction != 1.0, (brand, model), start.profile.as_ref(), "Action Footage Player, from the footage") };
    // Not judged where the clip has no part apart from the stretch it was estimated from (a short clip)
    let verdict = m.map(|m| verdict_name(m.verdict)).unwrap_or("unchecked");
    k.clip = v.path.clone();
    k.mode = crate::lens_db::ModeKey::of(&v.path, &v.clip).describe();
    k.doubts = lfv::doubts(&e).into_iter().map(String::from).collect();
    k.fitted_on = Some(fitted_on.unwrap_or(crate::stretches::Stretch { from_ms: fitted.0, to_ms: fitted.1, ..Default::default() }));
    k.judged_on = judged;
    if !scanned.is_empty() { k.scanned = scanned; }
    k.estimate = Some(Tried {
        n: "estimate".into(),
        name: estimated_name(&v, linear.then(|| lfv::focal_35mm(&e.lens, v.size))),
        about: if linear { format!("Estimated as linear from {}: {:.1} mm (35 mm equivalent)", file_name(&v.path), lfv::focal_35mm(&e.lens, v.size)) }
               else { format!("Estimated from {} (started from {})", file_name(&v.path), start.label()) },
        verdict: verdict.into(),
        fits: verdict == "good" || verdict == "single", refraction, medium_sure: false, readout_ms: Some(e.readout_ms), readout_measured: true,
        moved: m.map(|m| m.moved).unwrap_or_default(), limit: m.map(|m| m.limit).unwrap_or_default(),
        profile: profile.get_json().ok().and_then(|j| serde_json::from_str(&j).ok()),
        readout_here_ms: None,
    });
    write_kept(path, &k);
    progress(1.0);
    Ok(k)
}

/// Measure readout: what it measured, and where the lens with it was saved
#[derive(Debug, Clone, Serialize)]
pub struct ReadoutMeasured {
    pub clip: String,
    /// The lens it was measured with, as the clip played with it (its label), held as it is
    pub lens: String,
    /// The readout, ms: negative read from the bottom up
    pub readout_ms: f64,
    /// The stretch it was measured on (the clip's best for it), and the next best ones it was measured on again to
    /// compare, with what each said (None: no scene there to measure on)
    pub measured_on: Option<crate::stretches::Stretch>,
    pub checked_on: Vec<crate::stretches::Stretch>,
    pub checked_ms: Vec<Option<f64>>,
    /// Whether those agree with it (`readout_differs` says they don't), when any said something
    pub agrees: Option<bool>,
    /// Saved for the clip's mode in the player's own database: the file, the mode, the lens's name there. Empty when
    /// not saved (`save` false: comparing)
    pub file: String,
    pub mode: String,
    pub saved_as: String,
    pub scanned: String,
}

/// A stretch tells the readout when the fit's cost with it is this much under the cost with none
const READOUT_TELLS: f64 = 0.99;

/// The readout alone fitted on a stretch's tracks, the lens held as it is (its focal length, distortion, centre), as
/// lens_from_video's Estimate as linear fits the focal length and the readout (its stage 1 on a third of the points,
/// stage 2 on all), the focal length held. Started from none, and from half a frame's time either way (read from the
/// top or from the bottom), the one that comes to rest lowest taken: the scene is made with none, and a fit started
/// there can stay there (Gyroflow's own, check_profile with no readout given: DJI_0107's sharp turn measured 0.00 ms,
/// where the lens let go found 26). The readout (ms), and the fit's cost with it and with none
fn fit_readout(t: &lfv::Tracks, lens: &lfv::Lens, frame_ms: f64, fps: f64, stop: &(dyn Fn() -> bool + Sync)) -> Option<(f64, f64, f64)> {
    use lfv::bundle::{ Bundle, FitOptions, Free };
    if frame_ms <= 0.0 || fps <= 0.0 { return None; }
    // As lens_from_video's own fits: pixels of a 2.7K frame, its loss, scene and thinning
    let px = t.size.0.max(t.size.1) as f64 / 2704.0;
    let loss = 1.5 * px;
    let (scene, _) = lfv::scene::rough_scene(t, lens, 2000, 5).ok()?;
    let mut b = Bundle::new(scene);
    b.fit(*lens, 0.0, &FitOptions::new(Free::NONE, 4, 4.0 * loss), stop);
    b.select_every(3);
    let start = b.state();
    // Half a frame's time, in the tracks' frame intervals
    let half = 0.5 * 1000.0 / fps / frame_ms;
    let (_, _, none) = b.fit(*lens, 0.0, &FitOptions::new(Free::NONE, 30, 2.0 * loss).tolerance(0.5 * px), stop);
    let mut best: Option<(f64, f64, _)> = None;
    for seed in [0.0, half, -half] {
        if stop() { return None; }
        b.restore(&start);
        let (_, tau, o) = b.fit(*lens, seed, &FitOptions::new(Free::READOUT, 30, 2.0 * loss).tolerance(0.5 * px), stop);
        log::debug!("Measure readout: from {:.1} ms: {:.2} ms, cost {:.1} (none {:.1})", seed * frame_ms, tau * frame_ms, o.cost, none.cost);
        if o.cost.is_finite() && tau.is_finite() && best.as_ref().is_none_or(|x| o.cost < x.1) { best = Some((tau, o.cost, b.state())); }
    }
    let (tau1, cost1, state) = best?;
    // Stage 2: every point, from where the best came to rest
    b.restore(&state);
    b.select_every(1);
    b.fit(*lens, tau1, &FitOptions::new(Free::NONE, 4, 2.0 * loss).points_only(), stop);
    let (_, tau, o) = b.fit(*lens, tau1, &FitOptions::new(Free::READOUT, 60, loss).tolerance(0.05 * px), stop);
    let tau = if o.sound() && tau.is_finite() { tau } else { tau1 };
    none.cost.is_finite().then_some((tau * frame_ms, cost1, none.cost))
}

/// A readout that can be a camera's: within a frame's time (a little over, for the noise), else the fit went astray
/// (DJI_0352's first ten seconds: 131 ms at 23.98 fps)
fn plausible_readout(ms: f64, fps: f64) -> bool {
    ms.is_finite() && fps > 0.0 && ms.abs() <= 1.15 * 1000.0 / fps
}

/// A profile as the lens it is in the clip's frame (scaled to it, as the render does): Gyroflow's fisheye, or a focal
/// length only (lens_pick::focal_profile: a pinhole, its coefficients zero and more than the fisheye's four, which
/// lens_from_video doesn't read: Find never tried a drone's "focal length only" either)
fn lens_of(p: &LensProfile, size: (usize, usize)) -> Option<lfv::Lens> {
    lfv::Lens::from_profile_for(p, size).or_else(|| {
        let (w, h) = (p.calib_dimension.w, p.calib_dimension.h);
        if w == 0 || h == 0 || p.fisheye_params.camera_matrix.len() != 3 || !p.fisheye_params.distortion_coeffs.iter().all(|k| *k == 0.0) { return None; }
        let m = p.get_camera_matrix((w, h));
        let (sx, sy) = (size.0 as f64 / w as f64, size.1 as f64 / h as f64);
        let lens = lfv::Lens::new_pinhole(m[(0, 0)] * sx, m[(1, 1)] * sy, m[(0, 2)] * sx, m[(1, 2)] * sy);
        lens.is_finite().then_some(lens)
    })
}

/// The name a lens takes with its readout measured: its own, then the readout ("Focal length only, 26 mm (35 mm
/// equivalent) · readout 31.3 ms": the dialogs show the part after " · " under the name)
fn with_readout_name(name: &str, readout_ms: f64) -> String {
    let base = name.split(" · readout ").next().unwrap_or(name).trim();
    let mut c = base.chars();
    let base = c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default();
    format!("{base} · readout {:.1} ms", readout_ms.abs())
}

/// Measure readout (Anton 2026-12-16): the rolling shutter's readout of the lens the clip plays with, measured on the
/// clip's best stretches for it (stretches.rs: sharp turns over a still scene), the lens held as it is (its focal
/// length and distortion: lens_from_video::check_profile, which fits the readout alone for a lens given without one).
/// Measured on the best stretch, then on the next two to compare. `save`: the lens with that readout kept for the
/// clip's whole mode in the player's own database (lens_db::assign, as Save for this mode does), so the mode's other
/// clips take it too. The motion measured from the picture keeps the readout it was measured with: it's measured again
/// only when asked
pub fn measure_readout(path: &Path, save: bool, progress: &(dyn Fn(f64) + Sync), stop: &(dyn Fn() -> bool + Sync)) -> Result<ReadoutMeasured, String> {
    let v = video(path)?;
    let pick = crate::lens_pick::for_clip(&v.path, &v.clip, false).ok_or("no lens to measure the readout with: Find lens or Estimate lens first")?;
    let lens = lens_of(&pick.profile, v.size).ok_or("the lens it plays with isn't one the readout can be measured with (a lens of another model)")?;
    let refraction = crate::water::refraction_for(path).unwrap_or(1.0);
    let lens = lens.with_refraction(refraction);
    let mut scanned = String::new();
    let focal = ((lens.fx + lens.fy) / 2.0 / v.size.0.max(1) as f64).max(1e-3);
    let best = stretches_of(&v, focal, lfv::MAX_FRAMES, 1, &[], &mut scanned, stop);
    if stop() { return Err("cancelled".into()); }
    progress(0.1);
    // One stretch measured: the readout, ms, or None where it has no scene or the fit went astray
    let measure = |range: (f64, f64), at: f64, share: f64| -> Result<Option<f64>, String> {
        let f = track(&v, range, stop)?;
        progress(at + share * 0.5);
        if f.frame_ms <= 0.0 { return Ok(None); }
        let r = fit_readout(&f.tracks(), &lens, f.frame_ms, v.fps, stop);
        log::info!("Measure readout: {:.1}-{:.1} s: {}", range.0 / 1000.0, range.1 / 1000.0,
                   r.map(|r| format!("{:.2} ms, cost {:.1} against {:.1} with none", r.0, r.1, r.2)).unwrap_or("no scene".into()));
        let r = r.filter(|r| r.1 < READOUT_TELLS * r.2).map(|r| r.0);
        progress(at + share);
        Ok(r.filter(|r| plausible_readout(*r, v.fps)))
    };
    let fitted = best.as_ref().and_then(|b| b.first().copied());
    let range = fitted.map(|s| (s.from_ms, s.to_ms)).unwrap_or_else(|| lfv::fragment_from(0.0, v.duration_ms, v.fps, lfv::MAX_FRAMES));
    let first = measure(range, 0.1, 0.4)?;
    if stop() { return Err("cancelled".into()); }
    // The next best, apart from it: to compare, and the first of them that measured where the best one didn't
    let checked_on = if fitted.is_some() { stretches_of(&v, focal, lfv::CHECK_FRAMES, 2, &[range], &mut scanned, stop).unwrap_or_default() } else { Vec::new() };
    let mut checked_ms = Vec::new();
    for (i, s) in checked_on.iter().enumerate() {
        checked_ms.push(measure((s.from_ms, s.to_ms), 0.5 + 0.25 * i as f64, 0.25)?);
        if stop() { return Err("cancelled".into()); }
    }
    let (readout_ms, measured_on) = match first {
        Some(r) => (r, fitted),
        None => checked_ms.iter().zip(&checked_on).find_map(|(r, s)| r.map(|r| (r, Some(*s))))
            .ok_or("no readout could be measured: the clip has no stretch turning over a still scene to measure it on")?,
    };
    if readout_ms.abs() < 1.0 {
        return Err(format!("the readout came out at {:.1} ms: no rolling shutter to correct, nothing saved", readout_ms.abs()));
    }
    let others: Vec<f64> = checked_ms.iter().flatten().copied().filter(|r| *r != readout_ms).collect();
    let agrees = (!others.is_empty()).then(|| others.iter().any(|o| !readout_differs(readout_ms, *o)));
    let key = crate::lens_db::ModeKey::of(&v.path, &v.clip);
    let saved_as = with_readout_name(if pick.name.is_empty() { &pick.profile.name } else { &pick.name }, readout_ms);
    let mut out = ReadoutMeasured { clip: v.path.clone(), lens: pick.label(), readout_ms, measured_on, checked_on, checked_ms, agrees,
                                    file: String::new(), mode: key.describe(), saved_as: saved_as.clone(), scanned };
    if save {
        let mut profile = pick.profile.clone();
        profile.name = saved_as;
        profile.frame_readout_time = Some(readout_ms.abs());
        profile.frame_readout_direction = Some(if readout_ms < 0.0 { ReadoutDirection::BottomToTop } else { ReadoutDirection::TopToBottom });
        let from = format!("{} ({}, {:.1}-{:.1} s)", pick.label(), v.path, measured_on.map_or(range.0, |s| s.from_ms) / 1000.0, measured_on.map_or(range.1, |s| s.to_ms) / 1000.0);
        let file = crate::lens_db::assign(&key, &profile, "measured on the footage", &from)?;
        out.file = file.display().to_string();
    }
    progress(1.0);
    Ok(out)
}

/// The clip's motion scanned for the stretches a lens is found on (gyroflow-optical --lens-stretches): what the scan
/// read, the best stretches for Estimate's fit and for Find's parts, and every window's score (of Find's length)
pub fn stretches_report(path: &Path) -> Result<serde_json::Value, String> {
    let v = video_of(path)?;
    let candidates = candidates_for(&v);
    let focal = focal_of(candidates.first(), &v);
    let scan = crate::stretches::scan(path, v.size, v.fps, v.duration_ms, focal, &|| false, &|_| ())?;
    let len = |frames| { let (a, b) = lfv::fragment_from(0.0, v.duration_ms, v.fps, frames); b - a };
    let check = len(lfv::CHECK_FRAMES);
    let mut windows = Vec::new();
    let mut from = 0.0;
    while from + check <= v.duration_ms { windows.push(crate::stretches::score(&scan, from, from + check)); from += 500.0; }
    // What the camera says of its own readout and lens, when it says (DJI writes its calibration into the file): to
    // compare a stretch's estimate with
    let camera = {
        use gyroflow_core::gyro_source::{ FileLoadOptions, GyroSource };
        std::fs::File::open(path).ok().and_then(|mut f| { let len = f.metadata().ok()?.len();
            GyroSource::parse_telemetry_file(&mut f, len, &v.path, &FileLoadOptions::default(), v.size, v.fps, |_| (), std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false))).ok() })
            .map(|md| serde_json::json!({ "readout_ms": md.frame_readout_time, "readout_direction": format!("{:?}", md.frame_readout_direction),
                                          "lens": md.lens_profile.as_ref().map(|l| serde_json::json!({ "camera_matrix": l.pointer("/fisheye_params/camera_matrix"),
                                              "distortion": l.pointer("/fisheye_params/distortion_coeffs"), "model": l.get("distortion_model"), "calib": l.get("calib_dimension") })) }))
    };
    Ok(serde_json::json!({ "path": v.path, "picture": scan.picture, "rate_from": scan.rate_from, "seconds": scan.seconds, "pairs": scan.pairs.len(), "camera": camera,
        "focal": focal, "fit": crate::stretches::best(&scan, len(lfv::MAX_FRAMES), 3, &[]), "check": crate::stretches::best(&scan, check, 3, &[]),
        "windows": windows }))
}

/// A readout measured on the clip that differs from a profile's own enough to say so: by more than 15 % and 1 ms
pub fn readout_differs(own: f64, here: f64) -> bool {
    let (own, here) = (own.abs(), here.abs());
    (own - here).abs() > (0.15 * own).max(1.0)
}

/// A clip's file name
fn file_name(path: &str) -> String {
    Path::new(path).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| path.to_string())
}

/// The camera a lens is estimated on, in words: a phone's model and which of its cameras ("iPhone 14 Pro, wide
/// camera"), else the camera and its lens mode ("GoPro HERO4 Black, Medium")
fn camera_words(clip: &Clip) -> String {
    if let Some(m) = clip.meta.as_ref().filter(|m| m.is_phone() && !m.model.trim().is_empty()) {
        return match m.lens.as_deref() {
            Some("telephoto") if m.focal_35mm.is_some() => format!("{}, telephoto camera ({:.0} mm)", m.model.trim(), m.focal_35mm.unwrap_or_default()),
            Some(kind) => format!("{}, {kind} camera", m.model.trim()),
            None => m.model.trim().to_string(),
        };
    }
    let camera = clip.camera.trim();
    let mode = clip.lens_mode.trim();
    match (camera.is_empty(), mode.is_empty()) {
        (true, _) => "this camera".into(),
        (false, true) => camera.into(),
        (false, false) => format!("{camera}, {mode}"),
    }
}

/// An estimate's name, by the camera it was made on (Anton 2026-12-15: so it means something picked on another clip):
/// "Estimated · iPhone 14 Pro, wide camera"; a linear one with its focal length, "Estimated as linear · …· 29.1 mm"
fn estimated_name(v: &Video, linear_mm: Option<f64>) -> String {
    match linear_mm {
        Some(mm) => format!("Estimated as linear · {} · {mm:.1} mm", camera_words(&v.clip)),
        None => format!("Estimated · {}", camera_words(&v.clip)),
    }
}

/// The profile of a linear estimate: a "Focal length only" one (lens_pick::focal_profile, a pinhole with its centre in
/// the middle, as the fit had it) with the focal length found, its 35 mm equivalent in its name, and the readout time
/// measured. Marked as estimated from the footage, as the profile of a full estimate is
pub fn linear_profile(e: &lfv::Estimate, size: (usize, usize), fps: f64, under_water: bool, camera: (&str, &str)) -> Result<LensProfile, String> {
    let mm = lfv::focal_35mm(&e.lens, size);
    let mut p = crate::lens_pick::focal_profile(Some(mm), None, size.0, size.1)?;
    if !camera.0.is_empty() { p.camera_brand = camera.0.to_string(); }
    if !camera.1.is_empty() { p.camera_model = camera.1.to_string(); }
    p.fps = fps;
    p.estimated_from_video = true;
    p.note = format!("Estimated as linear from the video (the picture already straight, no distortion): {} frames, error {:.2} px{}",
                     e.scene.frames, e.error, if under_water { ", shot under water (this is the lens in air)" } else { "" });
    if e.readout_ms.is_finite() && e.readout_ms.abs() > 0.05 {
        p.frame_readout_time = Some(e.readout_ms.abs());
        p.frame_readout_direction = Some(if e.readout_ms < 0.0 { ReadoutDirection::BottomToTop } else { ReadoutDirection::TopToBottom });
    }
    p.num_images = e.scene.frames;
    p.init();
    p.finalize();
    // After finalize, which names a profile by its camera and note
    p.name = format!("Focal length only, {mm:.1} mm (35 mm equivalent)");
    Ok(p)
}

/// One of what was found for the clip (`n`: a lens tried, or "estimate") kept as the lens of its whole mode in the
/// player's own database. The file written and the mode
pub fn keep(path: &Path, n: &str) -> Result<(std::path::PathBuf, String, String), String> {
    let k = read_kept(path).ok_or("nothing found for this clip yet: Find lens or Estimate lens first")?;
    let t = k.estimate.iter().chain(k.tried.iter()).find(|t| t.n == n).ok_or_else(|| format!("{n}: not one of what was found for this clip"))?;
    // Only what fits (an estimate too short to judge on another part as well): one that fits loosely isn't reliable
    if !(t.fits || t.verdict == "unchecked") { return Err(format!("{}: it doesn't fit reliably ({}), so it isn't kept", t.name, t.verdict)); }
    let json = t.profile.as_ref().ok_or("that lens can't be kept as a profile of this clip's frame")?;
    let mut profile = LensProfile::from_json(&json.to_string()).map_err(|e| e.to_string())?;
    if n == "estimate" { profile.name = t.name.clone(); }
    let v = video(path)?;
    let key = crate::lens_db::ModeKey::of(&v.path, &v.clip);
    let how = if n == "estimate" { "estimated from footage" } else if t.readout_measured { "found in the footage, readout measured" } else { "found in the footage" };
    let file = crate::lens_db::assign(&key, &profile, how, &format!("{} ({})", t.name, v.path))?;
    Ok((file, key.describe(), t.name.clone()))
}

#[cfg(test)]
mod tests {
    // Anton 2026-12-15: an estimate named by the camera it's of, so it means something picked on another clip
    #[test]
    fn an_estimate_is_named_by_its_camera() {
        use crate::camera_meta::CameraMeta;
        use crate::lens_pick::Clip;
        let phone = |kind: Option<&str>, mm: Option<f64>| Clip { camera: "Apple iPhone 14 Pro".into(),
            meta: Some(CameraMeta { make: "Apple".into(), model: "iPhone 14 Pro".into(), lens: kind.map(String::from), focal_35mm: mm, ..Default::default() }), ..Default::default() };
        assert_eq!(super::camera_words(&phone(Some("wide"), Some(24.0))), "iPhone 14 Pro, wide camera");
        assert_eq!(super::camera_words(&phone(Some("telephoto"), Some(77.0))), "iPhone 14 Pro, telephoto camera (77 mm)");
        assert_eq!(super::camera_words(&phone(None, None)), "iPhone 14 Pro");
        let gopro = Clip { camera: "GoPro HERO4 Black".into(), lens_mode: "Medium".into(), ..Default::default() };
        assert_eq!(super::camera_words(&gopro), "GoPro HERO4 Black, Medium");
        assert_eq!(super::camera_words(&Clip::default()), "this camera");
        let v = super::Video { path: "/clips/IMG_6482.MOV".into(), size: (3840, 2160), fps: 30.0, duration_ms: 1.0, clip: phone(Some("wide"), Some(24.0)),
                               camera: ("Apple".into(), "iPhone 14 Pro".into()) };
        assert_eq!(super::estimated_name(&v, None), "Estimated · iPhone 14 Pro, wide camera");
        assert_eq!(super::estimated_name(&v, Some(29.12)), "Estimated as linear · iPhone 14 Pro, wide camera · 29.1 mm");
    }

    /// Measure readout's lens keeps its name, the readout after it; measured again, the old readout replaced. A readout
    /// past a frame's time is a fit gone astray (DJI_0352's first ten seconds: 131 ms at 23.98 fps)
    #[test]
    fn a_measured_readout_names_the_lens_and_stays_within_a_frame() {
        assert_eq!(super::with_readout_name("focal length only, 26 mm (35 mm equivalent)", 31.34), "Focal length only, 26 mm (35 mm equivalent) · readout 31.3 ms");
        assert_eq!(super::with_readout_name("Focal length only, 26 mm (35 mm equivalent) · readout 31.3 ms", -28.0), "Focal length only, 26 mm (35 mm equivalent) · readout 28.0 ms");
        assert!(super::plausible_readout(32.4, 29.97) && super::plausible_readout(-34.0, 29.97));
        assert!(!super::plausible_readout(131.0, 23.976) && !super::plausible_readout(f64::NAN, 29.97) && !super::plausible_readout(10.0, 0.0));
        // The Mavic Pro's curated lens, a focal length only, is one it measures with: a pinhole of its focal length
        let p = crate::lens_pick::focal_profile(Some(26.0), None, 3840, 2160).unwrap();
        let l = super::lens_of(&p, (3840, 2160)).unwrap();
        assert!((l.fx - p.fisheye_params.camera_matrix[0][0]).abs() < 1e-6 && l.pinhole && l.k == [0.0; 4]);
        assert_eq!((l.cx, l.cy), (1920.0, 1080.0));
        let half = super::lens_of(&p, (1920, 1080)).unwrap();
        assert!((half.fx - l.fx / 2.0).abs() < 1e-6);
    }

    /// A profile's own readout and the one measured on the clip are told apart only past noise: 15 % and a millisecond
    #[test]
    fn a_readout_differs_past_noise() {
        assert!(!super::readout_differs(30.6, 30.2));
        assert!(!super::readout_differs(4.0, 4.9));
        assert!(super::readout_differs(30.6, 21.0));
        assert!(super::readout_differs(-8.0, 13.1));
    }

    #[test]
    fn no_max_lens_mod_for_a_clip_without_it() {
        let gx0020 = ["GoPro_HERO12 Black_Max_NO-EIS_1080p_16by9_1920x1080-23.98fps (scaled)", "", ""];
        assert!(super::other_lens_mod("GoPro", "HERO12 Black", "Linear", &gx0020));
        assert!(super::other_lens_mod("GoPro", "HERO12 Black", "", &["x", "Max Lens Mod 2.0", ""]));
        assert!(!super::other_lens_mod("GoPro", "HERO12 Black", "Max SuperView", &gx0020));
        assert!(!super::other_lens_mod("GoPro", "HERO12 Black", "Linear", &["GoPro_HERO12 Black_Linear_4K", "", ""]));
        assert!(!super::other_lens_mod("GoPro", "MAX", "", &gx0020));
        assert!(!super::other_lens_mod("DJI", "OsmoAction6", "Wide", &["DJI Max wide", "", ""]));
    }
}

/// A lens as the dialogs compare names: "GoPro_HERO4 Black_Medium__2.7k_..._23.98fps - estimated from footage" and
/// "GoPro HERO4 Black Medium 2.7k ..._23.98fps, built in" are the same one
fn same_name(name: &str) -> String {
    let mut s = name.to_lowercase().replace('_', " ");
    for tail in [" - estimated from footage", ", built in", ", estimated from footage", ", assigned", ", found in the footage, readout measured",
                 ", found in the footage", " (scaled)", " (cropped)"] {
        if let Some(i) = s.find(tail) { s.truncate(i); }
    }
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The lenses to choose from for a clip's mode, as the Library's and the player's lens dialog show them (`gyroflow-optical
/// --lenses`): the lens in use, then each lens with what Find or Estimate said of it on this clip (its verdict, its
/// readout, measured or its own) and how it's used: {"keep": n} (one found: kept with the readout measured, lens_find::keep)
/// or {"assign": id} (one of the mode's: lens_pick::assign). The ones found first, then those not tried
pub fn choices(path: &Path) -> Result<serde_json::Value, String> {
    use serde_json::json;
    let p = path.to_string_lossy().into_owned();
    let info = crate::probe::lens_info(&p).ok_or("the clip can't be read")?;
    if info.from == "file" {
        return Ok(json!({ "path": p, "camera": info.camera, "mode": info.mode_key, "in_file": true, "now": { "name": info.lens, "from": "file" }, "lenses": [] }));
    }
    let v = video(path)?;
    let now_pick = crate::lens_pick::for_clip(&v.path, &v.clip, false);
    // (incomplete: a lens without the readout, which Measure readout fills in: lens_pick::lacks_readout)
    let now = json!({ "name": info.lens, "from": info.from, "readout_ms": now_pick.as_ref().and_then(|p| p.profile.frame_readout_time).map(f64::abs),
                      "lacks_readout": now_pick.as_ref().is_some_and(|p| crate::lens_pick::lacks_readout(p, &v.clip)) });
    // A lens given to this clip alone: shown first, its mode's lens named beside it
    let own = crate::lens_pick::clip_lens(&v.path);
    let mode_pick = crate::lens_pick::for_mode(&v.path, &v.clip, false);
    let mode_lens = json!({ "name": mode_pick.as_ref().map(|p| p.label()), "readout_ms": mode_pick.as_ref().and_then(|p| p.profile.frame_readout_time).map(f64::abs) });
    let now_name = if own.is_some() { String::new() } else { same_name(&info.lens) };
    let cands = crate::lens_pick::candidates(&v.path, &v.clip, 24);
    let source = |c: &crate::lens_pick::Candidate| if !c.local { "Gyroflow’s database" } else if c.label.ends_with(", built in") { "built into the player" } else { "the player’s own" };
    let k = read_kept(path);
    let mut rows: Vec<serde_json::Value> = Vec::new();
    let mut seen = std::collections::HashSet::new();
    if let Some(l) = &own {
        // Shown once: not again among the mode's lenses
        seen.insert(same_name(&l.name));
        rows.push(json!({ "name": l.name, "source": format!("for this clip only, {}", if l.how.is_empty() { "chosen" } else { &l.how }),
                          "verdict": "clip", "fits": true, "readout_ms": l.profile.frame_readout_time.filter(|r| *r != 0.0).map(f64::abs),
                          "readout_measured": false, "in_use": true, "clip": true, "use": { "promote": true } }));
    }
    // Lenses tried on the mode's other clips (lens_db::tried, `lens_pick::candidates` has them first): before this
    // clip's findings and the rest (Anton 2026-12-15)
    let untried = |c: &crate::lens_pick::Candidate, prof: &LensProfile, source: &str| {
        json!({ "name": c.label, "source": source, "verdict": "untried", "fits": false,
                "readout_ms": prof.frame_readout_time.filter(|r| *r != 0.0).map(f64::abs), "readout_measured": false,
                "exact": c.exact, "in_use": same_name(&c.label) == now_name, "use": { "assign": c.id } })
    };
    for (c, prof) in cands.iter().filter(|(c, _)| c.id.starts_with("tried:")) {
        if !seen.insert(same_name(&c.label)) { continue; }
        rows.push(untried(c, prof, &c.note));
    }
    if let Some(k) = &k {
        let row = |t: &Tried, estimated: bool| {
            let cand = cands.iter().find(|(c, _)| same_name(&c.label) == same_name(&t.name)).map(|(c, _)| c);
            let used = if t.profile.is_some() { json!({ "keep": t.n }) } else if let Some(c) = cand { json!({ "assign": c.id }) } else { serde_json::Value::Null };
            // (an estimate by the camera it's of, "Estimated · iPhone 14 Pro, wide camera"; one kept before that named
            // it so, "Estimated from this clip")
            let named = t.name.starts_with("Estimated ·") || t.name.starts_with("Estimated as linear ·");
            json!({ "name": if estimated { if named { t.name.clone() } else { "Estimated from this clip".to_string() } }
                            else { cand.map(|c| c.label.clone()).unwrap_or_else(|| t.name.replace('_', " ")) },
                    "about": if !estimated { String::new() } else if named { t.about.clone() } else { t.name.clone() },
                    "source": if estimated { "estimated from this clip" } else { cand.map(source).unwrap_or("Gyroflow’s database") },
                    "verdict": t.verdict, "fits": t.fits, "readout_ms": t.readout_ms.map(f64::abs), "readout_measured": t.readout_measured,
                    "readout_here_ms": t.readout_here_ms.filter(|h| t.readout_ms.is_some_and(|own| !t.readout_measured && readout_differs(own, *h))).map(f64::abs),
                    "fitted_on": if estimated { k.fitted_on.map(|s| [s.from_ms / 1000.0, s.to_ms / 1000.0]) } else { None },
                    "moved": t.moved, "limit": t.limit, "refraction": t.refraction, "medium_sure": t.medium_sure,
                    "in_use": !estimated && same_name(&t.name) == now_name, "use": used })
        };
        if let Some(e) = &k.estimate { rows.push(row(e, true)); }
        for t in &k.tried { seen.insert(same_name(&t.name)); rows.push(row(t, false)); }
    }
    // Gyroflow's database has the built-in ones too (lens_profiles#41 is in it since v43): the player's own copy shown
    let file_key = |id: &str| { let f = id.rsplit(['/', ':']).next().unwrap_or(id); same_name(&f.split('#').next().unwrap_or(f).trim_end_matches(".json").replace(' ', "_")).replace(' ', "") };
    let local_keys: std::collections::HashSet<String> = cands.iter().filter(|(c, _)| c.local).map(|(c, _)| file_key(&c.id)).collect();
    for (c, prof) in &cands {
        if !c.local && local_keys.contains(&file_key(&c.id)) { continue; }
        if !seen.insert(same_name(&c.label)) { continue; }
        rows.push(untried(c, prof, source(c)));
    }
    // The motion measured from the picture plays with the lens it was measured with (its header's): named, so a lens
    // changed since without measuring again isn't taken for what plays
    let motion = crate::afp_motion::header_for(path).and_then(Result::ok).map(|h| json!({ "lens": h.lens_name }));
    Ok(json!({ "path": p, "camera": info.camera, "mode": info.mode_key, "in_file": false, "now": now, "mode_lens": mode_lens, "clip_lens": own.is_some(), "lenses": rows,
               "preview": preview_pending(path), "motion": motion,
               // A preview pending: what was in use before it (the clip's own lens, else its mode's; its motion's lens)
               "before": preview_was(path).map(|(lens, motion)| json!({ "name": lens.clone().or_else(|| mode_pick.as_ref().map(|p| p.label())), "clip": lens.is_some(), "motion": motion })),
               "found": k.as_ref().map(|k| json!({ "quick": k.quick, "untried": k.untried, "accepted": k.accepted, "fragments_with_scene": k.fragments_with_scene,
                                                     "estimated": k.estimate.is_some(), "tried": k.tried.len(),
                                                     "tried_on": k.tried_on.iter().map(|s| [s.from_ms / 1000.0, s.to_ms / 1000.0]).collect::<Vec<_>>(), "scanned": k.scanned })) }))
}

#[cfg(test)]
mod linear {
    use gyroflow_core::lens_from_video::{ Estimate, Lens, SceneInfo };
    use gyroflow_core::lens_profile::LensProfile;

    /// A linear estimate is kept as a "Focal length only" profile: the focal length found (its 35 mm equivalent in the
    /// name), no distortion, the centre in the middle, the readout measured, marked as estimated from the footage; and
    /// it reads back so from its JSON, as the player's database keeps it
    #[test]
    fn a_linear_estimate_is_a_focal_length_only_profile() {
        let size = (3840usize, 2160usize);
        let f = (3840f64).hypot(2160.0) * 30.5 / 43.2666;
        let e = Estimate { lens: Lens::new_pinhole(f, f, 1920.0, 1080.0), readout: 0.3, readout_ms: 10.0, scene: SceneInfo { frames: 300, ..Default::default() },
                           error_before: 3.0, error: 0.8, within_1px: 0.9, firmness: 0.5 };
        let p = super::linear_profile(&e, size, 29.97, false, ("Apple", "iPhone 14 Pro")).unwrap();
        let back = LensProfile::from_json(&p.get_json().unwrap()).unwrap();
        for p in [&p, &back] {
            assert_eq!(p.name, "Focal length only, 30.5 mm (35 mm equivalent)");
            assert!((p.fisheye_params.camera_matrix[0][0] - f).abs() < 1e-6 && (p.fisheye_params.camera_matrix[1][1] - f).abs() < 1e-6);
            assert_eq!((p.fisheye_params.camera_matrix[0][2], p.fisheye_params.camera_matrix[1][2]), (1920.0, 1080.0));
            assert!(p.fisheye_params.distortion_coeffs.iter().all(|k| *k == 0.0));
            assert_eq!((p.camera_brand.as_str(), p.camera_model.as_str(), p.calib_dimension.w, p.calib_dimension.h), ("Apple", "iPhone 14 Pro", 3840, 2160));
            assert!(p.estimated_from_video && p.frame_readout_time == Some(10.0) && p.note.contains("as linear"));
        }
        // The same as the curated list's focal-only lens of that focal length
        let curated = crate::lens_pick::focal_profile(Some(30.5), None, size.0, size.1).unwrap();
        assert_eq!(curated.fisheye_params.camera_matrix, p.fisheye_params.camera_matrix);
        assert_eq!(curated.distortion_model, p.distortion_model);
    }
}

#[cfg(test)]
mod names {
    #[test]
    fn same_lens_by_either_name() {
        assert_eq!(super::same_name("GoPro_HERO4 Black_Medium__2.7k_16by9_2704x1520-23.98fps - estimated from footage"),
                   super::same_name("GoPro HERO4 Black Medium 2.7k 16by9 2704x1520-23.98fps, built in"));
        assert_ne!(super::same_name("GoPro HERO4 Black Medium 2.7k 16by9 2704x1520-23.98fps"), super::same_name("GoPro HERO4 Black Medium 2.7k 16by9 2704x1520-29.97fps"));
    }
}

/// A lens the dialogs offer, as a profile: one found on the clip (`how` "keep", `what` its n: with the readout measured)
/// or one of the mode's (`how` "assign", `what` its candidates id). Its profile, name, how it came, where from
pub fn lens_to_use(path: &Path, how: &str, what: &str) -> Result<(LensProfile, String, String, String), String> {
    match how {
        "keep" => {
            let k = read_kept(path).ok_or("nothing found for this clip yet: Find lens or Estimate lens first")?;
            let t = k.estimate.iter().chain(k.tried.iter()).find(|t| t.n == what).ok_or_else(|| format!("{what}: not one of what was found for this clip"))?;
            let json = t.profile.as_ref().ok_or("that lens can't be kept as a profile of this clip's frame")?;
            let mut profile = LensProfile::from_json(&json.to_string()).map_err(|e| e.to_string())?;
            // An estimate kept or tried under its name ("Estimated · iPhone 14 Pro, wide camera"), not Gyroflow's
            if what == "estimate" { profile.name = t.name.replace('_', " "); }
            let how = if what == "estimate" { "estimated from footage" } else if t.readout_measured { "found in the footage, readout measured" } else { "found in the footage" };
            Ok((profile, t.name.replace('_', " "), how.into(), format!("{} ({})", t.name, path.display())))
        }
        "assign" => {
            let v = video(path)?;
            let (profile, label) = crate::lens_pick::candidate_profile(&v.path, &v.clip, what)?;
            Ok((profile, label, "chosen".into(), what.to_string()))
        }
        _ => Err(format!("{how}: keep or assign")),
    }
}

/// A lens tried on this clip alone (lens_pick::set_clip_lens): its own file written
/// Noted for its mode too (`noted_for_mode`), so the mode's other clips offer it first
pub fn try_on_clip(path: &Path, how: &str, what: &str) -> Result<(std::path::PathBuf, String), String> {
    let (profile, name, how, from) = lens_to_use(path, how, what)?;
    let file = crate::lens_pick::set_clip_lens(&path.to_string_lossy(), Some((&profile, &name, &how, &from)))?;
    noted_for_mode(path, &profile, &name, &how);
    Ok((file, name))
}

/// A lens tried on a clip alone (the player's `--try-lens`, the Library's `--lens-for`) noted for the clip's mode
/// (lens_db::note_tried): the mode's other clips offer it first (Anton 2026-12-15). Not noted: said in the log only
pub fn noted_for_mode(path: &Path, profile: &LensProfile, name: &str, how: &str) {
    let noted = video(path).and_then(|v| crate::lens_db::note_tried(&crate::lens_db::ModeKey::of(&v.path, &v.clip), profile, name, how, &v.path));
    if let Err(e) = noted { log::warn!("The lens tried isn't noted for its mode: {e}"); }
}

// A lens previewed (the Lens profile picker's Preview, Anton 2026-12-15): it plays on the clip as one tried on it alone
// would (source.lens in its own file, its motion measured again with it: the whole clip, or the next seconds alone),
// but what the clip had before is kept aside first, in this computer's cache (lens-preview/<hash of its path>/:
// state.json {"path", "lens": its source.lens or null, "motion": whether it had an .afp-motion} and `motion`, a copy of
// it). Apply drops it (preview_end keep); Cancel puts back exactly what was there (preview_end cancel), the lens and
// the motion. Previewed again before either: what was there first stays kept aside.

/// The lens of the clip's mode, a lens given to it alone aside (lens_pick::for_mode): its name, None without one (the
/// clip, its lens forgotten, can't be measured again: its motion is left as it was)
pub fn mode_lens_name(path: &Path) -> Option<String> {
    let v = video(path).ok()?;
    crate::lens_pick::for_mode(&v.path, &v.clip, false).map(|p| p.label())
}

/// Where what a clip had before a lens preview is kept
pub fn preview_dir(path: &Path) -> Option<std::path::PathBuf> {
    use sha2::{ Digest, Sha256 };
    let hash: String = Sha256::digest(path.to_string_lossy().as_bytes()).iter().take(16).map(|b| format!("{b:02x}")).collect();
    Some(crate::cache_base()?.join("lens-preview").join(hash))
}

/// A lens preview is under way on the clip: what it had is kept aside
pub fn preview_pending(path: &Path) -> bool {
    preview_dir(path).is_some_and(|d| d.join("state.json").is_file())
}

/// What the clip had before the lens previewed on it, as the picker says it's in use: its own lens's name (None: it had
/// none, its mode's played) and the lens its measured motion was measured with (None: no motion measured)
pub fn preview_was(path: &Path) -> Option<(Option<String>, Option<String>)> {
    let dir = preview_dir(path)?;
    let state: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(dir.join("state.json")).ok()?).ok()?;
    let lens = state.pointer("/lens/name").and_then(|v| v.as_str()).map(String::from);
    let motion = (state["motion"].as_bool() == Some(true)).then(|| std::fs::read(dir.join("motion")).ok()).flatten()
        .and_then(|b| { let line = b.split(|c| *c == b'\n').next()?.to_vec(); serde_json::from_slice::<serde_json::Value>(&line).ok() })
        .and_then(|h| h["lens_name"].as_str().map(String::from));
    Some((lens, motion))
}

/// What the clip has kept aside before a lens is previewed on it (the first preview's: a second keeps it)
pub fn preview_begin(path: &Path) -> Result<(), String> {
    preview_begin_at(&preview_dir(path).ok_or("no cache folder on this computer")?, path)
}

fn preview_begin_at(dir: &Path, path: &Path) -> Result<(), String> {
    if dir.join("state.json").is_file() { return Ok(()); }
    std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let motion = crate::afp_motion::path_for(path);
    let had_motion = motion.is_file();
    if had_motion { std::fs::copy(&motion, dir.join("motion")).map_err(|e| format!("{}: {e}", motion.display()))?; }
    let state = serde_json::json!({ "path": path.to_string_lossy(), "lens": crate::lens_pick::clip_lens_value(&path.to_string_lossy()),
                                    "motion": had_motion });
    // Written last: a preview is pending only once everything is kept
    std::fs::write(dir.join("state.json"), state.to_string()).map_err(|e| format!("{}: {e}", dir.display()))
}

/// A lens preview ended: kept (Apply: what was there before let go) or cancelled (it put back: the clip's own lens as it
/// was, its measured motion as it was or none). The clip's own file when it was written
pub fn preview_end(path: &Path, keep: bool) -> Result<Option<std::path::PathBuf>, String> {
    match preview_dir(path) { Some(dir) => preview_end_at(&dir, path, keep), None => Ok(None) }
}

fn preview_end_at(dir: &Path, path: &Path, keep: bool) -> Result<Option<std::path::PathBuf>, String> {
    if !dir.join("state.json").is_file() { return Ok(None) }
    let mut file = None;
    if !keep {
        let state: serde_json::Value = std::fs::read_to_string(dir.join("state.json")).ok().and_then(|t| serde_json::from_str(&t).ok())
            .ok_or("what the clip had before the preview can't be read")?;
        let lens = state.get("lens").filter(|v| v.is_object()).cloned();
        file = Some(crate::lens_pick::set_clip_lens_value(&path.to_string_lossy(), lens)?);
        let motion = crate::afp_motion::path_for(path);
        if state["motion"].as_bool() == Some(true) {
            let tmp = motion.with_extension("afp-motion.tmp");
            std::fs::copy(dir.join("motion"), &tmp).and_then(|_| std::fs::rename(&tmp, &motion)).map_err(|e| format!("{}: {e}", motion.display()))?;
        } else if motion.is_file() {
            std::fs::remove_file(&motion).map_err(|e| format!("{}: {e}", motion.display()))?;
        }
    }
    std::fs::remove_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    Ok(file)
}

#[cfg(test)]
mod preview {
    use std::path::Path;

    fn write(p: &Path, text: &str) { std::fs::write(p, text).unwrap(); }

    /// A lens previewed, then cancelled: the clip's own file and its measured motion as they were, to the byte; or
    /// applied: the preview's kept. Previewed twice: what was there first is what Cancel puts back. Anton's IMG_3606
    /// (2026-12-15): Cancel had forgotten the clip's lens and measured again with none
    #[test]
    fn a_lens_preview_cancelled_puts_back_what_was_there() {
        let root = std::env::temp_dir().join(format!("afp-lens-preview-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(&root).unwrap();
        let clip = root.join("IMG_3606.MOV");
        write(&clip, "not a video");
        let own = crate::workspace::own_file_of(&clip);
        let motion = crate::afp_motion::path_for(&clip);
        let lens_was = r#"{"format":"actionfootageplayer-clip","version":1,"source":{"underwater":"no","lens":{"name":"Estimated · iPhone 7","how":"chosen","from":"x","profile":{}}}}"#;
        write(&own, lens_was);
        write(&motion, "{\"lens_name\":\"Estimated · iPhone 7\"}\nmotion as measured\n");
        let dir = root.join("cache");
        let set = |name: &str| crate::lens_pick::set_clip_lens_value(&clip.to_string_lossy(), Some(serde_json::json!({ "name": name }))).unwrap();

        // Previewed (the lens and the motion changed), previewed again, cancelled
        super::preview_begin_at(&dir, &clip).unwrap();
        set("previewed");
        write(&motion, "measured with the previewed\n");
        super::preview_begin_at(&dir, &clip).unwrap();
        set("previewed again");
        super::preview_end_at(&dir, &clip, false).unwrap();
        let back: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(&own).unwrap()).unwrap();
        assert_eq!(back, serde_json::from_str::<serde_json::Value>(lens_was).unwrap());
        assert_eq!(std::fs::read_to_string(&motion).unwrap(), "{\"lens_name\":\"Estimated · iPhone 7\"}\nmotion as measured\n");
        assert!(!dir.exists(), "nothing left kept aside");

        // A clip that had no lens of its own and no motion: both taken away again
        write(&own, r#"{"format":"actionfootageplayer-clip","version":1,"source":{}}"#);
        std::fs::remove_file(&motion).unwrap();
        super::preview_begin_at(&dir, &clip).unwrap();
        set("previewed");
        write(&motion, "measured with the previewed\n");
        super::preview_end_at(&dir, &clip, false).unwrap();
        assert!(crate::lens_pick::clip_lens_value(&clip.to_string_lossy()).is_none());
        assert!(!motion.exists());

        // Applied: the preview stays
        super::preview_begin_at(&dir, &clip).unwrap();
        set("applied");
        write(&motion, "measured with the applied\n");
        super::preview_end_at(&dir, &clip, true).unwrap();
        assert_eq!(crate::lens_pick::clip_lens_value(&clip.to_string_lossy()).unwrap()["name"], "applied");
        assert_eq!(std::fs::read_to_string(&motion).unwrap(), "measured with the applied\n");
        assert!(!dir.exists());
        // Nothing pending: ending is nothing
        assert!(super::preview_end_at(&dir, &clip, false).unwrap().is_none());
        let _ = std::fs::remove_dir_all(&root);
    }
}

/// The lens tried on this clip made its whole mode's (lens_db::assign); the clip's own stays until it's taken away
pub fn promote(path: &Path) -> Result<(std::path::PathBuf, String, String), String> {
    let p = path.to_string_lossy().into_owned();
    let l = crate::lens_pick::clip_lens(&p).ok_or("this clip has no lens of its own to give its mode")?;
    let v = video(path)?;
    let key = crate::lens_db::ModeKey::of(&v.path, &v.clip);
    let how = if l.how.is_empty() { "tried on a clip".to_string() } else { l.how.clone() };
    let file = crate::lens_db::assign(&key, &l.profile, &how, &format!("{} (tried on {})", l.name, p))?;
    Ok((file, key.describe(), l.name))
}
