// SPDX-License-Identifier: GPL-3.0-or-later
//
// The GPU warp's table (docs/design/gpu-render.md, step 1: the spike): each frame's kernel parameters and its row rotations,
// from gyroflow-core as the engine computes them, packed for shaders/gyroflow/warp.glsl, which finds its frame by mpv's
// PTS. The rotations go as quaternion knots evenly over the frame's rows (nlerp between them in the shader), or one
// per row (Gyroflow's own nearest-row matrices). bin/gyroflow-gpu-table writes the shader file.

use gyroflow_core::stabilization::{ ComputeParams, FrameTransform };
use nalgebra::{ Matrix3, Rotation3, UnitQuaternion };
use crate::Underwater;

pub const TEMPLATE: &str = include_str!("../../shaders/gyroflow/warp.glsl");
/// The frame's parameters before its knots, in texels (warp.glsl's table layout)
pub const PARAM_TEXELS: usize = 16;

/// Gyroflow's lens models and digital lenses as GLSL (shaders/gyroflow/lens, copies of gyroflow-core's
/// distortion_models/*.glsl), by their ids. Sony's and the generic polynomial need mesh data the warp doesn't carry
const LENSES: &[(&str, &str)] = &[
    ("opencv_fisheye", include_str!("../../shaders/gyroflow/lens/opencv_fisheye.glsl")),
    ("opencv_standard", include_str!("../../shaders/gyroflow/lens/opencv_standard.glsl")),
    ("poly3", include_str!("../../shaders/gyroflow/lens/poly3.glsl")),
    ("poly5", include_str!("../../shaders/gyroflow/lens/poly5.glsl")),
    ("ptlens", include_str!("../../shaders/gyroflow/lens/ptlens.glsl")),
    ("gopro", include_str!("../../shaders/gyroflow/lens/gopro.glsl")),
    ("insta360", include_str!("../../shaders/gyroflow/lens/insta360.glsl")),
];
const DIGITAL_LENSES: &[(&str, &str)] = &[
    ("gopro_superview", include_str!("../../shaders/gyroflow/lens/gopro_superview.glsl")),
    ("gopro6_superview", include_str!("../../shaders/gyroflow/lens/gopro6_superview.glsl")),
    ("gopro_hyperview", include_str!("../../shaders/gyroflow/lens/gopro_hyperview.glsl")),
    ("gopro_warp", include_str!("../../shaders/gyroflow/lens/gopro_warp.glsl")),
    ("digital_stretch", include_str!("../../shaders/gyroflow/lens/digital_stretch.glsl")),
];

/// Why the warp can't render this clip as gyroflow-core does (the player then plays it as recorded), if it can't: the lens or digital lens it has no
/// GLSL for, the equirect output, a horizontal rolling shutter, IBIS/OIS, lens breathing or a mesh (Sony). A lens
/// correction below 100 % renders (warp.glsl's blend_ray, LENS_BLEND)
pub fn unsupported(clip: &Clip) -> Option<String> {
    let p = &clip.params;
    let lens = p.distortion_model.id();
    if !LENSES.iter().any(|(id, _)| *id == lens) { return Some(format!("lens model {lens}")); }
    if let Some(d) = &p.digital_lens {
        if !DIGITAL_LENSES.iter().any(|(id, _)| *id == d.id()) { return Some(format!("digital lens {}", d.id())); }
    }
    if p.output_projection == gyroflow_core::stabilization::projection::EQUIRECT { return Some("equirect output".into()); }
    if p.frame_readout_direction.is_horizontal() && clip.rows() > 1 { return Some("horizontal rolling shutter".into()); }
    let tr = clip.transform(clip.frame_count / 2, clip.output_size);
    if tr.matrices.iter().any(|m| m[9..14].iter().any(|v| *v != 0.0) || (m[14] > 0.0 && m[14] != 1.0)) { return Some("IBIS, OIS or lens breathing".into()); }
    if !tr.mesh_data.is_empty() { return Some("a lens mesh".into()); }
    None
}

/// The clip's lens and digital lens functions, for warp.glsl's @LENS@
fn lens_code(clip: &Clip) -> String {
    let p = &clip.params;
    let find = |list: &[(&str, &'static str)], id: &str| list.iter().find(|(i, _)| *i == id).map(|(_, t)| *t);
    let mut code = find(LENSES, p.distortion_model.id()).unwrap_or(LENSES[0].1).to_string();
    if let Some(d) = p.digital_lens.as_ref().and_then(|d| find(DIGITAL_LENSES, d.id())) { code += "\n"; code += d; }
    // A lens file's comments may not hold directive marks (libplacebo reads them anywhere in a pass)
    code.replace("//!", "// !")
}
/// The widest texture the table may be (Vulkan's maxImageDimension2D on Apple and Intel GPUs)
pub const MAX_TEX: usize = 16384;

/// A clip's motion as the filter renders it: a project, or the video with its own motion data
pub struct Clip {
    pub params: ComputeParams,
    pub size: (usize, usize),
    pub output_size: (usize, usize),
    pub fps: f64,
    pub frame_count: usize,
    pub frame_offset_us: i64,
}

/// The player's choices for a clip, as main.lua's player_args has them (the request's JSON; up to 2026-11 the VapourSynth
/// filter's user-data), plus the video's own size (`input_width`, `input_height`)
pub fn from_player_json(j: &serde_json::Value) -> Result<(Clip, f64), String> {
    let loaded = PlayerClip::load(j)?;
    Ok((loaded.clip(j), j.get("time_offset").and_then(|v| v.as_f64()).unwrap_or(0.0)))
}

/// A clip loaded for the player with every view it has (lib.rs's Views: normal and wide, and per level for a clip
/// without a project), so the view is picked without loading it again (gyroflow-gpu-table --serve keeps these)
pub struct PlayerClip {
    pub views: std::sync::Arc<crate::Views>,
    /// The video, whose translation compensation may be kept (translation.rs)
    video: String,
    /// Built tables, by view, the fringes taken out or not and the knots; whether the view's lens is under water
    tables: std::sync::Mutex<Vec<((usize, bool, usize), std::sync::Arc<Table>)>>,
    wet: std::sync::Mutex<Vec<(usize, bool)>>,
    pub size: (usize, usize),
    pub output_size: (usize, usize),
    pub fps: f64,
    pub frame_count: usize,
    pub frame_offset_us: i64,
    /// The stretch of the clip whose motion data it has (s into the clip), None: all of it. A clip without a project
    /// opens with the seconds it starts playing at, or a moment's part (motion_range): from a NAS its whole motion
    /// data took 20 s for a 1.5 GB clip, the stretch ~1-2 s
    pub covers: Option<(f64, f64)>,
    /// The table before this one for the clip as it plays (a stretch that this one extends): the frames both have and
    /// it had settled are copied from it, so the picture doesn't change where it plays as the new table comes in
    prev: std::sync::Mutex<Option<std::sync::Arc<PlayerClip>>>,
}

/// The motion data read for the first table, before where it starts playing (the smoothing's start: motion.rs's
/// WARM_UP_S, with room) and after (HEAD_S: the rest comes while those play, read gently, 2.5 GB from the NAS in
/// ~17 s; past HEAD_S until then the frames hold its last correction; a moment's part: AFTER_S past its end, the
/// player's look-ahead of 4 s with room). From a NAS a second of 4K60 is ~12 MB to read through (prefetch.rs): a
/// clip's first 12 s took 0.6 s, cold
pub const BEFORE_S: f64 = 4.0;
pub const HEAD_S: f64 = 20.0;
pub const AFTER_S: f64 = 6.0;
/// How far before the end of a stretch's motion data the smoothing is as it will be with more of it (smoothing.rs's
/// Predictive: 4 s held p99 under 1 px against the whole clip's), with room: the frames before it are settled
pub const SETTLE_S: f64 = 5.0;

/// The stretch of a clip without a project whose motion data the player's JSON asks for: a moment's part
/// (`time_offset` to `moment_end`), or the seconds from `start` to `until` (HEAD_S without it): a clip that streams,
/// its table extended ahead of where it plays (main.lua); None: all of it (`full`, or neither). And whether that's all
/// it will want (a moment's)
pub fn motion_range(j: &serde_json::Value) -> (Option<(f64, f64)>, bool) {
    let f = |k: &str| j.get(k).and_then(|v| v.as_f64());
    if j.get("full").and_then(|v| v.as_bool()).unwrap_or(false) { return (None, true); }
    if let (Some(a), Some(b)) = (f("time_offset"), f("moment_end")) {
        if b > a { return (Some(((a - BEFORE_S).max(0.0), b + AFTER_S)), true); }
    }
    if let Some(start) = f("start") {
        let end = f("until").filter(|u| *u > start).unwrap_or(start.max(0.0) + HEAD_S);
        return (Some(((start - BEFORE_S).max(0.0), end)), false);
    }
    (None, true)
}

/// The JSON's keys that change what PlayerClip::load computes; the rest (the view, the edges, the color fringes, the
/// denoise, the interpolation, the time offset) are the shader's, or a pick among the views
pub const PLAYER_GEOMETRY_KEYS: &[&str] = &["project", "preset", "fov", "level", "horizon_lock", "underwater", "trim_start", "trim_end", "alone",
                                            "rotation", "aspect", "projection", "lens", "input_width", "input_height"];

impl PlayerClip {
    pub fn load(j: &serde_json::Value) -> Result<PlayerClip, String> {
        let range = if j.get("project").and_then(|v| v.as_str()).is_some_and(crate::is_project_file) { None } else { motion_range(j).0 };
        Self::load_range(j, range, None)
    }

    /// The same with the stretch given (s into the clip; None: all of it), whatever the JSON asks for, and the table
    /// it extends (`prev`, the same clip and settings: see `prev`)
    pub fn load_range(j: &serde_json::Value, range: Option<(f64, f64)>, prev: Option<std::sync::Arc<PlayerClip>>) -> Result<PlayerClip, String> {
        use crate::{ Fov, Frame, LensMode, Level, MotionPref };
        let s = |k: &str| j.get(k).and_then(|v| v.as_str()).filter(|v| !v.is_empty());
        let f = |k: &str| j.get(k).and_then(|v| v.as_f64());
        let project = s("project").ok_or("no project")?;
        // Wide or not is a pick among the views: Fov::Project computes them all
        let fov = f("fov").filter(|v| *v > 0.0).map(|v| Fov::Set(v.clamp(0.1, 4.0))).unwrap_or(Fov::Project);
        let underwater = match s("underwater") { None => Underwater::Auto, Some(v) => Underwater::parse(v).ok_or(format!("underwater {v}"))? };
        let level = match s("level") { None => Level::Medium, Some(v) => Level::parse(v).ok_or(format!("level {v}"))? };
        let trim = match (f("trim_start"), f("trim_end")) { (Some(a), Some(b)) if b > a => Some((a, b)), _ => None };
        let alone = j.get("alone").and_then(|v| v.as_bool());
        let frame = Frame::new(j.get("rotation").and_then(|v| v.as_i64()).unwrap_or(0), s("aspect"), j.get("projection").and_then(|v| v.as_i64()))?;
        let lens = match s("lens") { None => LensMode::Stabilized, Some(v) => LensMode::parse(v).ok_or(format!("lens {v}"))? };
        let motion_pref = match s("motion") { None => MotionPref::Auto, Some(v) => MotionPref::parse(v).ok_or(format!("motion {v}"))? };
        let input = (f("input_width").unwrap_or(0.0) as usize, f("input_height").unwrap_or(0.0) as usize);
        // A clip's own motion data before it plays (lookahead 0): all of it, or the stretch (motion_range); a project
        // has its own
        let range = if crate::is_project_file(project) { None } else { range };
        let p = crate::prepare(project, s("preset"), fov, f("horizon_lock").map(|v| v.clamp(0.0, 100.0)), underwater, level, 0.0, input, None, trim, alone, frame, lens, motion_pref, range)?;
        let sp = p.stab.params.read();
        let video = if crate::is_project_file(project) { gyroflow_core::filesystem::url_to_path(&p.stab.input_file.read().url) } else { project.to_string() };
        // All of the clip after all: a stretch past both its ends
        let duration = sp.frame_count as f64 / sp.fps.max(1.0);
        let covers = range.filter(|(a, b)| *a > 0.0 || *b < duration);
        // Only one table back: the one before it has been on screen already, its own before it not
        if let Some(p) = &prev { p.prev.lock().unwrap().take(); }
        Ok(PlayerClip { video, views: p.views.clone(), tables: Default::default(), wet: Default::default(), size: sp.size, output_size: sp.output_size, fps: sp.fps, frame_count: sp.frame_count, frame_offset_us: p.frame_offset_us, covers,
                        prev: std::sync::Mutex::new(prev) })
    }

    /// The clip's length, s
    pub fn duration(&self) -> f64 { self.frame_count as f64 / self.fps.max(1.0) }

    /// Up to where (s into the clip) the frames are as they'll stay with more of the motion data read: the stretch's
    /// end less SETTLE_S, or the clip's end
    pub fn settled(&self) -> f64 {
        match self.covers { Some((_, b)) if b < self.duration() => (b - SETTLE_S).max(0.0), _ => self.duration() }
    }

    /// The index of the view the JSON asks for (wide, level) in `views`
    pub fn view(&self, j: &serde_json::Value) -> usize {
        let wide = j.get("wide").and_then(|v| v.as_bool().or(v.as_i64().map(|i| i != 0))).unwrap_or(false);
        let level = j.get("level").and_then(|v| v.as_str()).and_then(crate::Level::parse).unwrap_or(crate::Level::Medium);
        self.views.index(if wide { crate::edges::VIEW_WIDE } else { crate::edges::VIEW_NORMAL }, level).min(self.views.params.len() - 1)
    }

    /// Whether the lens is under water anywhere in the clip, in view `view` (every 15th frame), kept
    pub fn wet(&self, view: usize, clip: &Clip) -> bool {
        if let Some(w) = self.wet.lock().unwrap().iter().find(|(v, _)| *v == view).map(|(_, w)| *w) { return w; }
        let w = (0..clip.frame_count).step_by(15).any(|f| clip.transform(f, clip.output_size).kernel_params.light_refraction_coefficient > 1.0);
        self.wet.lock().unwrap().push((view, w));
        w
    }

    /// The table for `clip` (view `view`) with these options, built once (it depends on the view, the fringes and the
    /// knots; the whole clip's)
    pub fn table(&self, view: usize, clip: &Clip, opts: &Options) -> Result<std::sync::Arc<Table>, String> {
        let key = (view, opts.chromatic, opts.knots);
        if opts.range.is_some() { return Table::build(clip, opts).map(std::sync::Arc::new); }
        if let Some(t) = self.tables.lock().unwrap().iter().find(|(k, _)| *k == key).map(|(_, t)| t.clone()) { return Ok(t); }
        // A stretch's motion data: its frames' blocks alone (~0.06 ms a frame, the whole of a 7-minute clip 1.5 s), the
        // frames before and after it as its first and last (as gyroflow-core holds the nearest correction it has)
        // The frames it has motion data for (a stretch's; the frames before and after it hold its first and last, as
        // gyroflow-core holds the nearest correction it has: a stretch's frames' blocks alone, ~0.06 ms a frame, the
        // whole of a 7-minute clip 1.5 s)
        let frames = clip.frame_count.max(1);
        let known = self.covers.map(|c| self.frames_of(c)).unwrap_or((0, frames - 1));
        // The frames the table before this one had too and had settled: its own, copied (the picture doesn't change as
        // the new one comes in; past them this one's are within a pixel of what it had, SETTLE_S), the rest built
        let prev = self.prev.lock().unwrap().clone();
        let splice = match prev.filter(|p| p.frame_count == self.frame_count && p.views.params.len() == self.views.params.len()) {
            Some(prev) => {
                let (a, _) = prev.covers.unwrap_or((0.0, prev.duration()));
                let (c, d) = self.covers.unwrap_or((0.0, self.duration()));
                let (from, to) = (a.max(c), prev.settled().min(d));
                if to > from {
                    let (first, last) = self.frames_of((from, to));
                    let last = last.saturating_sub(1).max(first);
                    Some((prev.table(view, &prev.clip_at(view), opts)?, (first, last)))
                } else { None }
            }
            None => None,
        };
        let build = match &splice {
            Some((_, (first, last))) if *first <= known.0 && *last < known.1 => (*last + 1, known.1),
            _ => known,
        };
        let mut t = Table::build(clip, &Options { range: (build != (0, frames - 1)).then_some(build), ..*opts })?;
        if let Some((before, range)) = &splice { t.copy_frames(before, *range); }
        if known != (0, frames - 1) { t.hold_outside(known, frames); }
        let t = std::sync::Arc::new(t);
        let mut tables = self.tables.lock().unwrap();
        tables.push((key, t.clone()));
        if tables.len() > 4 { tables.remove(0); }
        Ok(t)
    }

    /// The translation compensation computed for this clip (gyroflow-export --translation), if it was: each frame's
    /// shift over the output's focal length
    pub fn translation(&self) -> Option<Vec<[f32; 2]>> {
        crate::translation::cached(&self.video).filter(|v| v.len() == self.frame_count)
    }

    /// Whether it has the motion data the JSON asks for (motion_range): all of it, or the stretch
    pub fn has(&self, j: &serde_json::Value) -> bool {
        match (self.covers, motion_range(j).0) {
            (None, _) => true,
            (Some(_), None) => false,
            (Some((a, b)), Some((c, d))) => a <= c.max(0.0) && b >= d.min(self.frame_count as f64 / self.fps.max(1.0)),
        }
    }

    /// Frames from `a` to `b` s into the clip, both ends in
    fn frames_of(&self, (a, b): (f64, f64)) -> (usize, usize) {
        let last = self.frame_count.max(1) - 1;
        let first = ((a * self.fps).floor().max(0.0) as usize).min(last);
        (first, ((b * self.fps).ceil().max(0.0) as usize).clamp(first, last))
    }

    /// The clip in the view the JSON asks for (wide, level)
    pub fn clip(&self, j: &serde_json::Value) -> Clip { self.clip_at(self.view(j)) }

    /// The clip in view `index` (of `views`)
    pub fn clip_at(&self, index: usize) -> Clip {
        Clip { params: self.views.params[index].clone(), size: self.size, output_size: self.output_size, fps: self.fps, frame_count: self.frame_count, frame_offset_us: self.frame_offset_us }
    }
}

impl Clip {
    /// Underwater as the project says, the project's output size, no horizon lock or FOV of the player's own: what
    /// the plugin does for a clip with a project, edges off. `readout_ms`: the rolling shutter's readout time instead
    /// of the project's
    pub fn load(project: &str, readout_ms: Option<f64>) -> Result<Clip, String> {
        let (stab, _, _) = crate::load_manager(project, None, None, Underwater::Project, 0.0, false, None)?;
        if let Some(ms) = readout_ms { stab.params.write().frame_readout_time = ms; }
        stab.invalidate_smoothing();
        stab.recompute_blocking();
        let params = ComputeParams::from_manager(&stab);
        let p = stab.params.read();
        Ok(Clip { size: p.size, output_size: p.output_size, fps: p.fps, frame_count: p.frame_count,
                  frame_offset_us: (p.frame_offset as f64 / p.fps * 1_000_000.0).round() as i64, params })
    }

    /// Frame `frame`'s transform, as the filter computes it for a frame shown at pts frame / fps (vs-gyroflow's
    /// Filter: the pts plus the frame offset), for an output buffer of `out` pixels
    pub fn transform(&self, frame: usize, out: (usize, usize)) -> FrameTransform {
        let ts_ms = ((frame as f64 * 1_000_000.0 / self.fps).round() as i64 + self.frame_offset_us) as f64 / 1000.0;
        let mut tr = FrameTransform::at_timestamp(&self.params, ts_ms, gyroflow_core::frame_at_timestamp(ts_ms, self.params.scaled_fps) as usize);
        let kp = &mut tr.kernel_params;
        (kp.width, kp.height) = (self.size.0 as i32, self.size.1 as i32);
        (kp.output_width, kp.output_height) = (self.output_size.0 as i32, self.output_size.1 as i32);
        kp.source_rect = [0, 0, self.size.0 as i32, self.size.1 as i32];
        kp.output_rect = [0, 0, out.0 as i32, out.1 as i32];
        tr
    }

    /// The rows of matrices a frame has: its height with a rolling shutter readout, else 1
    pub fn rows(&self) -> usize {
        if self.params.frame_readout_time.abs() > 0.0 { self.size.1 } else { 1 }
    }
}

/// How the passes are laid out (warp.glsl's header)
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Mode {
    /// One pass at MAIN, the geometry at every pixel
    Exact,
    /// The geometry on a coarse grid (a compute pass), then one sampling pass at MAIN
    Grid,
    /// The grid, then sampling passes at LUMA and CHROMA (libplacebo converts at the output's size)
    Planes,
}

/// The sphere trail's equirect width (its height half of it): 0.7° a texel, coarse on purpose (read back smooth, a
/// trace's border is soft; tools/edgefill/synth)
const SPHERE_W: usize = 512;

/// The frame's edge in this many sectors for the sphere (warp.glsl's "pass sphere"): about a tenth of a 16:9 frame's
/// width each
const SPHERE_SECTORS: usize = 32;

/// The sums per sector (warp.glsl's SPHERE_SUMS)
const SPHERE_SUMS: usize = 16;

/// The angles around the frame's axis the output's border's continuation is kept for (warp.glsl's SPHERE_WEDGES)
const SPHERE_WEDGES: usize = 64;

/// The sphere's buffer (warp.glsl's "pass sphere"), its variables as (GLSL type, name, count; 0: not an array)
fn sphere_buffer_vars() -> Vec<(&'static str, &'static str, usize)> {
    vec![("uint", "ge_sum", SPHERE_SECTORS * SPHERE_SUMS), ("uint", "ge_wsum", SPHERE_WEDGES * 4), ("float", "ge_d", SPHERE_SECTORS), ("float", "ge_dc", SPHERE_SECTORS),
         ("float", "ge_s", SPHERE_SECTORS), ("float", "ge_sc", SPHERE_SECTORS), ("float", "ge_w", SPHERE_WEDGES * 3), ("float", "ge_pts", 0), ("float", "ge_dt", 0),
         ("float", "ge_epoch", 0), ("uint", "ge_magic", 0)]
}

/// The largest output the grid texture is made for
const GRID_MAX: (usize, usize) = (8192, 4608);

#[derive(Clone, Copy, Debug)]
pub struct Options {
    pub mode: Mode,
    /// The grid's step in output pixels
    pub grid_step: usize,
    /// The grid interpolated bilinearly (4 reads) rather than Catmull-Rom (16)
    pub grid_linear: bool,
    /// Planes: the chroma sampled bilinearly whatever the luma's interpolation
    pub chroma_bilinear: bool,
    /// Under water, red and blue each read at their own coordinate (the water's color fringes taken out); needs the
    /// RGB layouts (exact, grid)
    pub chromatic: bool,
    /// Red and blue bilinear under chromatic (else with the main interpolation)
    pub chromatic_fast: bool,
    /// The uncovered edges filled (the plugin's smooth fill), blurred over this fraction of the frame's height; None: the
    /// background color
    pub edge_fill: Option<f32>,
    /// The edges filled from what was last seen in each direction of the world (the plugin's sphere trail), the smooth
    /// fill where nothing was; needs the RGB layouts
    pub sphere: bool,
    /// A moment played as a video of its own: where it starts in the clip, seconds
    pub time_offset: f64,
    /// The temporal denoise after the warp (the clean frame while it plays: warp.glsl's dn_ passes)
    pub denoise: bool,
    /// Knots a frame; 0: every row
    pub knots: usize,
    /// warp.glsl's INTERP: 0 bilinear, 1 B-spline, 2 bicubic, 3 Lanczos4, 4 EWA
    pub interp: i32,
    pub shrink: bool,
    /// Frames in the table (the rest show the background)
    pub range: Option<(usize, usize)>,
}

pub struct Table {
    pub width: usize,
    pub height: usize,
    /// rgba32f texels, row by row
    pub data: Vec<f32>,
    pub block: usize,
    pub cols: usize,
    /// Quaternions a frame (knots, or rows)
    pub per_frame: usize,
}

impl Table {
    pub fn build(clip: &Clip, opts: &Options) -> Result<Table, String> {
        let per_frame = if opts.knots == 0 { clip.rows() } else { opts.knots.max(2) };
        let block = PARAM_TEXELS + per_frame;
        if block > MAX_TEX { return Err(format!("{block} texels a frame don't fit a {MAX_TEX}-wide texture")); }
        let frames = clip.frame_count.max(1);
        // As many frames a row as fit whatever the clip's length, and the frame count in the table (texel 9's w): the
        // shader's text is then the same for clips alike, and mpv compiles it once
        let cols = (MAX_TEX / block).max(1);
        let (width, height) = (cols * block, frames.div_ceil(cols));
        let mut data = vec![0f32; width * height * 4];
        let (first, last) = opts.range.unwrap_or((0, frames - 1));
        // Each frame's block on its own (a rolling shutter's transform is a matrix a row: ~0.2 ms a frame), on every core
        let block_of = |frame: usize| -> Vec<[f32; 4]> {
            let tr = clip.transform(frame, clip.output_size);
            let kp = &tr.kernel_params;
            let k = |i: usize| [kp.k[i * 4], kp.k[i * 4 + 1], kp.k[i * 4 + 2], kp.k[i * 4 + 3]];
            let dl = |i: usize| [kp.digital_lens_params[i * 4], kp.digital_lens_params[i * 4 + 1], kp.digital_lens_params[i * 4 + 2], kp.digital_lens_params[i * 4 + 3]];
            let mut texels: Vec<[f32; 4]> = vec![
                [kp.f[0], kp.f[1], kp.c[0], kp.c[1]],
                k(0), k(1), k(2), k(3), k(4), k(5),
                [kp.fov, kp.lens_correction_amount, kp.light_refraction_coefficient, kp.field_limit],
                [kp.translation2d[0], kp.translation2d[1], kp.matrix_count as f32, 1.0],
                [kp.translation3d[0], kp.translation3d[1], kp.translation3d[2], frames as f32],
                dl(0), dl(1), dl(2), dl(3),
                {
                    // Red's and blue's index over green's where the frame is under water and the fringes are taken out
                    let n = kp.light_refraction_coefficient as f64;
                    let k = if opts.chromatic && n > 1.0 { crate::dispersion::water_ratios(n) } else { [1.0, 1.0] };
                    [kp.input_horizontal_stretch, kp.input_vertical_stretch, k[0], k[1]]
                },
                {
                    // The output camera in the world (the sphere trail): its quaternion
                    let ts_us = (frame as f64 * 1_000_000.0 / clip.fps).round() as i64 + clip.frame_offset_us;
                    let r: Matrix3<f64> = nalgebra::convert(crate::sphere::View::at(&clip.params, ts_us).rotation());
                    let q = UnitQuaternion::from_rotation_matrix(&Rotation3::from_matrix_unchecked(r));
                    [q.i as f32, q.j as f32, q.k as f32, q.w as f32]
                },
            ];
            debug_assert_eq!(texels.len(), PARAM_TEXELS);
            let quats = if opts.knots == 0 { row_quats(&tr.matrices) } else { knot_quats(&tr.matrices, per_frame) };
            texels.extend((0..per_frame).map(|i| quats[i.min(quats.len() - 1)]));
            texels
        };
        let list: Vec<usize> = (first..=last.min(frames - 1)).collect();
        // Gently (the whole clip's table while it plays, motion::gently): 2, the player's decoding and rendering first
        let threads = if crate::motion::is_gentle() { 2 } else { std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).clamp(1, 8) };
        let chunk = list.len().div_ceil(threads).max(1);
        let blocks: Vec<(usize, Vec<[f32; 4]>)> = std::thread::scope(|scope| {
            let handles: Vec<_> = list.chunks(chunk).map(|part| scope.spawn(|| part.iter().map(|&f| (f, block_of(f))).collect::<Vec<_>>())).collect();
            handles.into_iter().flat_map(|h| h.join().unwrap_or_default()).collect()
        });
        for (frame, texels) in blocks {
            let base = ((frame / cols) * width + (frame % cols) * block) * 4;
            for (i, v) in texels.iter().enumerate() { data[base + i * 4..base + i * 4 + 4].copy_from_slice(v); }
        }
        // Frame 0's block says how many frames there are, whatever the range
        data[9 * 4 + 3] = frames as f32;
        Ok(Table { width, height, data, block, cols, per_frame })
    }

    /// The frames before `range` as its first, after it as its last (their blocks copied)
    pub fn hold_outside(&mut self, range: (usize, usize), frames: usize) {
        let at = |frame: usize| ((frame / self.cols) * self.width + (frame % self.cols) * self.block) * 4;
        let len = self.block * 4;
        let (first, last) = (at(range.0), at(range.1));
        for frame in (0..range.0).chain(range.1 + 1..frames) {
            let from = if frame < range.0 { first } else { last };
            let to = at(frame);
            self.data.copy_within(from..from + len, to);
        }
        // Frame 0's block says how many frames there are
        self.data[9 * 4 + 3] = frames as f32;
    }

    /// Frames `range.0` to `range.1` (both in) as `other` has them: a table of the same clip and layout
    pub fn copy_frames(&mut self, other: &Table, range: (usize, usize)) {
        if other.width != self.width || other.block != self.block || other.cols != self.cols || other.data.len() != self.data.len() { return; }
        let at = |frame: usize| ((frame / self.cols) * self.width + (frame % self.cols) * self.block) * 4;
        let len = self.block * 4;
        for frame in range.0..=range.1 {
            let i = at(frame);
            if i + len > self.data.len() { break; }
            self.data[i..i + len].copy_from_slice(&other.data[i..i + len]);
        }
        // Frame 0's block says how many frames there are (copied too: the same clip)
    }

    /// Frame `frame`'s block of texels
    pub fn frame_block(&self, frame: usize) -> &[f32] {
        let i = ((frame / self.cols) * self.width + (frame % self.cols) * self.block) * 4;
        &self.data[i..i + self.block * 4]
    }

    pub fn hex(&self) -> String {
        const DIGITS: &[u8; 16] = b"0123456789abcdef";
        let mut s = Vec::with_capacity(self.data.len() * 8);
        for v in &self.data {
            for b in v.to_le_bytes() { s.push(DIGITS[(b >> 4) as usize]); s.push(DIGITS[(b & 15) as usize]); }
        }
        String::from_utf8(s).unwrap()
    }
}

/// Whether the lens correction is below 100 % anywhere in the clip: warp.glsl then solves each pixel's ray (LENS_BLEND)
pub fn lens_blend(clip: &Clip) -> bool {
    let p = &clip.params;
    p.output_projection != gyroflow_core::stabilization::projection::EQUIRECT
        && (p.lens_correction_amount < 0.999 || p.keyframes.is_keyframed(&gyroflow_core::keyframes::KeyframeType::LensCorrectionStrength))
}

/// The clip's constants for warp.glsl
pub fn defines(clip: &Clip, opts: &Options, table: &Table) -> String {
    let bg = clip.params.background;
    format!(
        "#define SRC_W {}\n#define SRC_H {}\n#define OUT_W {}\n#define OUT_H {}\n#define FPS gyroflow_fps\n#define COLS {}\n#define BLOCK {}\n#define KNOTS {}\n#define FULL_ROWS {}\n#define PROJ {}\n#define INTERP {}\n#define SHRINK {}\n#define BACKGROUND vec4({:.6}, {:.6}, {:.6}, 1.0)\n#define HAS_DIGITAL {}\n#define TIME_OFFSET gyroflow_time_offset\n#define CHROMATIC {}\n#define CHROMATIC_FAST {}\n#define EDGE_FILL {}\n#define EDGE_BLUR {:.5}\n#define SPHERE_FILL {}\n#define LENS_BLEND {}\n#define WATER_OUT {}",
        clip.size.0, clip.size.1, clip.output_size.0, clip.output_size.1, table.cols, table.block,
        table.per_frame.max(2), (opts.knots == 0) as i32, clip.params.output_projection.max(0), opts.interp, opts.shrink as i32,
        bg[0] / 255.0, bg[1] / 255.0, bg[2] / 255.0, clip.params.digital_lens.is_some() as i32,
        (opts.chromatic && opts.mode != Mode::Planes) as i32, opts.chromatic_fast as i32, opts.edge_fill.is_some() as i32, opts.edge_fill.unwrap_or(0.0),
        (opts.sphere && opts.edge_fill.is_some() && opts.mode == Mode::Grid) as i32, lens_blend(clip) as i32, clip.params.water_out as i32) + &if opts.mode == Mode::Exact { String::new() } else { format!("\n#define GRID_STEP {}\n#define GRID_LINEAR {}", opts.grid_step, opts.grid_linear as i32) }
}

/// warp.glsl with \n line ends, whatever the checkout gave it: Git for Windows (core.autocrlf, also on GitHub's
/// Windows runners) writes it with \r\n, and the section markers below are found by their \n
fn template() -> &'static str {
    static LF: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    // AFP_WARP_TEMPLATE: another warp.glsl in place of the built-in one, for work on the shader without a rebuild
    LF.get_or_init(|| std::env::var_os("AFP_WARP_TEMPLATE").and_then(|p| std::fs::read_to_string(p).ok())
        .unwrap_or_else(|| TEMPLATE.to_string()).replace("\r\n", "\n"))
}

/// warp.glsl's parts: the file's head (with @PASSES@), the common code, and each pass's body by name
fn sections() -> (&'static str, &'static str, Vec<(&'static str, &'static str)>) {
    split_sections(template())
}

fn split_sections(template: &str) -> (&str, &str, Vec<(&str, &str)>) {
    let common_at = template.find("// ==== common ====\n").expect("warp.glsl: no common section");
    let head = &template[..common_at];
    let rest = &template[common_at + "// ==== common ====\n".len()..];
    let mut parts = rest.split("// ==== pass ");
    let common = parts.next().unwrap();
    let passes = parts.map(|p| {
        let (name, body) = p.split_once(" ====\n").expect("warp.glsl: a pass without a name");
        (name, body)
    }).collect();
    (head, common, passes)
}

fn pass_body(name: &str) -> &'static str {
    sections().2.into_iter().find(|(n, _)| *n == name).map(|(_, b)| b).unwrap_or_else(|| panic!("warp.glsl: no pass {name}"))
}

/// One hook pass: its directives, the defines, the common code and its body
fn hook_pass(clip: &Clip, directives: &[String], defines: &str, extra: &str, body: &str) -> String {
    let (_, common, _) = sections();
    // The translation compensation's shifts, which frame_setup reads, in every pass with the common code
    let mut directives = directives.to_vec();
    if defines.contains("#define TRANS_BIND") { directives.push("//!BIND GYROFLOW_TRANS".to_string()); }
    format!("{}\n\n{defines}\n{extra}\n{}\n{body}\n", directives.join("\n"), common.replace("@LENS@", &lens_code(clip)))
}

/// The exact pass's GLSL without libplacebo's directives: the defines, the common code with the clip's lens and the
/// pass's body (`vec4 hook()`). The iPhone app (ios/afp-motion) wraps it as a plain fragment shader and translates it
/// to Metal
pub fn exact_glsl(clip: &Clip, opts: &Options, table: &Table) -> String {
    hook_pass(clip, &[], &defines(clip, opts, table), "", pass_body("exact"))
}

/// The denoise's ring of frames: 10 bits a channel (half of rgba16f's memory: 11 slots of 4K)
const FRAME_FORMAT: &str = "rgb10a2";

/// The smooth fill's grid: 135 cells down (edges.rs's, ~8 px a cell at 1080p), across as the output's shape has it
fn fill_grid(clip: &Clip) -> (usize, usize) {
    let h = 135;
    (((h as f64 * clip.output_size.0 as f64 / clip.output_size.1.max(1) as f64).round() as usize).max(1), h)
}

/// The passes for `opts.mode`, without the file's head
pub fn passes(clip: &Clip, opts: &Options, table: &Table, trans: Option<&[[f32; 2]]>) -> String {
    // The translation compensation kept for the clip (translation.rs): each frame's shift, one texel a frame
    const TRANS_PER_ROW: usize = MAX_TEX;
    let defs = defines(clip, opts, table) + &if trans.is_some() { format!("\n#define TRANS_BIND\n#define TRANS_PER_ROW {TRANS_PER_ROW}") } else { String::new() };
    let trans_head = trans.map(|b| {
        let frames = b.len().max(1);
        let (w, h) = (frames.min(TRANS_PER_ROW), frames.div_ceil(TRANS_PER_ROW));
        let mut data = vec![0f32; w * h * 4];
        for (f, v) in b.iter().enumerate() { data[f * 4..f * 4 + 2].copy_from_slice(v); }
        const DIGITS: &[u8; 16] = b"0123456789abcdef";
        let hex: String = data.iter().flat_map(|v| v.to_le_bytes()).flat_map(|b| [DIGITS[(b >> 4) as usize] as char, DIGITS[(b & 15) as usize] as char]).collect();
        format!("//!TEXTURE GYROFLOW_TRANS\n//!SIZE {w} {h}\n//!FORMAT rgba32f\n//!FILTER NEAREST\n{hex}\n\n")
    }).unwrap_or_default();
    let rb = opts.chromatic && opts.mode == Mode::Grid;
    let d = |v: &[&str]| v.iter().map(|s| s.to_string()).filter(|s| !s.is_empty()).collect::<Vec<_>>();
    let rb_bind = if rb { "//!BIND GYROFLOW_GRID_RB" } else { "" };
    let sphere = opts.sphere && opts.edge_fill.is_some() && opts.mode == Mode::Grid;
    let sphere_bind = if sphere { "//!BIND GYROFLOW_SPHERE" } else { "" };
    // The smooth fill's passes at a hook, ahead of the pass that draws it, and what that pass binds and defines
    let fill = |hook: &str, tag: &str, extra: &str, grid: bool| -> (String, String, String) {
        if opts.edge_fill.is_none() { return (String::new(), String::new(), String::new()); }
        let (fw, fh) = fill_grid(clip);
        let mut sizes = vec![(fw, fh)];
        while { let s = *sizes.last().unwrap(); s.0 > 1 || s.1 > 1 } {
            let s = *sizes.last().unwrap();
            sizes.push((s.0.div_ceil(2), s.1.div_ceil(2)));
        }
        let binds = |more: &[&str]| { let mut v = vec![format!("//!HOOK {hook}"), "//!BIND HOOKED".into(), "//!BIND GYROFLOW_TABLE".into()];
            if grid { v.push("//!BIND GYROFLOW_GRID".into()); if rb { v.push("//!BIND GYROFLOW_GRID_RB".into()); } v.push("//!BIND GYROFLOW_GRID_DONE".into()); }
            v.extend(more.iter().map(|s| s.to_string())); v };
        let io = |name: &str, prefix: &str| format!("#define {prefix}_RAW {name}_raw\n#define {prefix}_MUL {name}_mul\n#define {prefix}_SIZE {name}_size");
        let defs = format!("{defs}\n#define FILL_PASS\n#define FILL_W {fw}\n#define FILL_H {fh}");
        let pass = |more: Vec<String>, size: (usize, usize), desc: &str, ex: &str, body: &str| {
            let mut v = binds(&more.iter().map(|s| s.as_str()).collect::<Vec<_>>());
            v.extend([format!("//!WIDTH {}", size.0), format!("//!HEIGHT {}", size.1), "//!WHEN gyroflow_gpu_on".into(), format!("//!DESC gyroflow fill {desc}")]);
            hook_pass(clip, &v, &defs, &format!("{extra}\n{ex}"), pass_body(body))
        };
        let lo = |k: usize| format!("GF{tag}{k}");
        let up = |k: usize| format!("GP{tag}{k}");
        let mut out = vec![pass(vec![format!("//!SAVE {}", lo(0))], sizes[0], "frame", "", "fill_lo")];
        for k in 1..sizes.len() {
            out.push(pass(vec![format!("//!BIND {}", lo(k - 1)), format!("//!SAVE {}", lo(k))], sizes[k], "pull", &io(&lo(k - 1), "IN"), "fill_pull"));
        }
        let top = sizes.len() - 1;
        for k in (0..top).rev() {
            let coarse = if k + 1 == top { lo(top) } else { up(k + 1) };
            out.push(pass(vec![format!("//!BIND {}", lo(k)), format!("//!BIND {coarse}"), format!("//!SAVE {}", up(k))], sizes[k], "push",
                &format!("{}\n{}", io(&lo(k), "IN"), io(&coarse, "COARSE")), "fill_push"));
        }
        let first = if top == 0 { lo(0) } else { up(0) };
        let done = format!("GYROFLOW_FILL{tag}");
        out.push(pass(vec![format!("//!BIND {first}"), format!("//!SAVE GF{tag}H")], sizes[0], "blur", &format!("{}\n#define FILL_DIR ivec2(1, 0)", io(&first, "IN")), "fill_blur"));
        out.push(pass(vec![format!("//!BIND GF{tag}H"), format!("//!SAVE {done}")], sizes[0], "blur", &format!("{}\n#define FILL_DIR ivec2(0, 1)", io(&format!("GF{tag}H"), "IN")), "fill_blur"));
        (out.join("\n"), format!("//!BIND {done}"), format!("#define FILL_RAW {done}_raw\n#define FILL_MUL {done}_mul"))
    };
    // The sphere's passes at MAIN before the warp samples the frame (warp.glsl's "pass sphere"): each sector's colors
    // along the frame's edge against the sphere's memory of the same directions, the sectors' strengths, then the sphere
    // written (what the frame covers, and the edge continued where the sectors differ), then what the output doesn't
    // show of the changed sectors' wedges, so the warp reads it back in the same frame
    let sphere_passes = |bind: &str, fdefs: &str| -> String {
        if !sphere { return String::new(); }
        let head = |more: &[&str]| d(&[&["//!HOOK MAIN", "//!BIND HOOKED", "//!BIND GYROFLOW_TABLE", "//!BIND GYROFLOW_GRID", rb_bind, "//!BIND GYROFLOW_SPHERE",
            "//!BIND GYROFLOW_SPHERE_SLOW", "//!BIND GYROFLOW_EDGES", bind, "//!BIND GYROFLOW_GRID_DONE"][..], more].concat());
        let extra = |which: &str| format!("{fdefs}\n#define SPHERE_PASS\n#define SPHERE_SECTORS {SPHERE_SECTORS}\n#define {which}");
        let h = SPHERE_W / 2;
        let vars: String = sphere_buffer_vars().iter().map(|(t, n, c)| if *c > 0 { format!("//!VAR {t} {n}[{c}]\n") } else { format!("//!VAR {t} {n}\n") }).collect();
        format!("//!TEXTURE GYROFLOW_SPHERE\n//!SIZE {SPHERE_W} {h}\n//!FORMAT rgba32f\n//!STORAGE\n\n//!TEXTURE GYROFLOW_SPHERE_SLOW\n//!SIZE {SPHERE_W} {h}\n//!FORMAT rgba16f\n//!STORAGE\n\n//!BUFFER GYROFLOW_EDGES\n{vars}//!STORAGE\n\n{}\n{}\n{}\n{}\n",
            hook_pass(clip, &head(&["//!SAVE GYROFLOW_SPHERE_EDGES", "//!WIDTH OUTPUT.w gyroflow_render_scale * 4 /", "//!HEIGHT OUTPUT.h gyroflow_render_scale * 4 /",
                "//!WHEN gyroflow_gpu_on", "//!COMPUTE 8 8", "//!DESC gyroflow sphere edges"]), &defs, &extra("SPHERE_EDGES"), pass_body("sphere")),
            hook_pass(clip, &head(&["//!BIND GYROFLOW_SPHERE_EDGES", "//!SAVE GYROFLOW_SPHERE_SECTORS", &format!("//!WIDTH {SPHERE_WEDGES}"), "//!HEIGHT 1", "//!WHEN gyroflow_gpu_on",
                &format!("//!COMPUTE {SPHERE_WEDGES} 1"), "//!DESC gyroflow sphere sectors"]), &defs, &extra("SPHERE_SECTORS_PASS"), pass_body("sphere")),
            hook_pass(clip, &head(&["//!BIND GYROFLOW_SPHERE_SECTORS", "//!SAVE GYROFLOW_SPHERE_WRITTEN", "//!WIDTH OUTPUT.w gyroflow_render_scale * 4 /", "//!HEIGHT OUTPUT.h gyroflow_render_scale * 4 /",
                "//!WHEN gyroflow_gpu_on", "//!COMPUTE 8 8", "//!DESC gyroflow sphere"]), &defs, &extra("SPHERE_WRITE"), pass_body("sphere")),
            hook_pass(clip, &head(&["//!BIND GYROFLOW_SPHERE_WRITTEN", "//!SAVE GYROFLOW_SPHERE_DONE", &format!("//!WIDTH {SPHERE_W}"), &format!("//!HEIGHT {h}"),
                "//!WHEN gyroflow_gpu_on", "//!COMPUTE 8 8", "//!DESC gyroflow sphere beyond"]), &defs, &extra("SPHERE_BEYOND"), pass_body("sphere")))
    };
    let sample = |hook: &str, desc: &str, extra: &str, tag: &str| {
        let (passes, bind, fdefs) = fill(hook, tag, extra, true);
        let passes = if hook == "MAIN" { format!("{passes}\n{}", sphere_passes(&bind, &fdefs)) } else { passes };
        format!("{passes}\n{}", hook_pass(clip, &d(&[&format!("//!HOOK {hook}"), "//!BIND HOOKED", "//!BIND GYROFLOW_TABLE", "//!BIND GYROFLOW_GRID", rb_bind, sphere_bind, &bind,
            "//!BIND GYROFLOW_GRID_DONE", "//!WIDTH OUTPUT.w gyroflow_render_scale *", "//!HEIGHT OUTPUT.h gyroflow_render_scale *", "//!WHEN gyroflow_gpu_on", &format!("//!DESC {desc}")]), &defs, &format!("{extra}\n{fdefs}"), pass_body("sample")))
    };
    let grid = |hook: &str| {
        let s = opts.grid_step;
        let (gw, gh) = (GRID_MAX.0.div_ceil(s) + 4, GRID_MAX.1.div_ceil(s) + 4);
        let texture = |name: &str| format!("//!TEXTURE {name}\n//!SIZE {gw} {gh}\n//!FORMAT rgba32f\n//!STORAGE\n\n");
        format!("{}{}{}", texture("GYROFLOW_GRID"), if rb { texture("GYROFLOW_GRID_RB") } else { String::new() },
            hook_pass(clip, &d(&[&format!("//!HOOK {hook}"), "//!BIND GYROFLOW_TABLE", "//!BIND GYROFLOW_GRID", rb_bind, "//!SAVE GYROFLOW_GRID_DONE",
                &format!("//!WIDTH OUTPUT.w gyroflow_render_scale * {s} / 4 +"), &format!("//!HEIGHT OUTPUT.h gyroflow_render_scale * {s} / 4 +"), "//!WHEN gyroflow_gpu_on", "//!COMPUTE 8 8", "//!DESC gyroflow grid"]),
                &defs, "#define GRID_PASS", pass_body("grid")))
    };
    let warp = match opts.mode {
        Mode::Exact => {
            let (passes, bind, fdefs) = fill("MAIN", "M", "", false);
            format!("{passes}\n{}", hook_pass(clip, &d(&["//!HOOK MAIN", "//!BIND HOOKED", "//!BIND GYROFLOW_TABLE", &bind, "//!WIDTH OUTPUT.w gyroflow_render_scale *", "//!HEIGHT OUTPUT.h gyroflow_render_scale *",
                "//!WHEN gyroflow_gpu_on", "//!DESC gyroflow warp"]), &defs, &fdefs, pass_body("exact")))
        }
        Mode::Grid => format!("{}\n{}", grid("MAIN"), sample("MAIN", "gyroflow warp", "", "M")),
        Mode::Planes => format!("{}\n{}\n{}", grid("LUMA"),
            sample("LUMA", "gyroflow warp luma", "#undef BACKGROUND\n#define BACKGROUND vec4(0.0625)\n#define PLANE_LUMA", "L"),
            sample("CHROMA", "gyroflow warp chroma", &format!("#undef BACKGROUND\n#define BACKGROUND vec4(0.5)\n#define PLANE_CHROMA\n#define PLANE_OFFSET vec2(0.25, 0.0){}",
                if opts.chromatic_bilinear_planes() { "\n#undef INTERP\n#define INTERP 0" } else { "" }), "C")),
    };
    let warp = format!("{trans_head}{warp}");
    if !opts.denoise { return warp; }
    format!("{warp}\n{}", denoise_passes(clip, opts, &defs, &[rb_bind, sphere_bind], DN_SLOT))
}

/// The denoise's ring slot in the player: the largest output it denoises (4K)
const DN_SLOT: (usize, usize) = (3840, 2160);

/// The temporal denoise's passes (after the warp, at MAIN), with the warp's defines and what its passes bind beside the
/// table (the grid's textures); `slot`, the size of each frame's place in the ring: the largest output it denoises
fn denoise_passes(clip: &Clip, opts: &Options, defs: &str, binds: &[&str], slot: (usize, usize)) -> String {
    // The temporal denoise after it, at MAIN (RGB in both layouts by then): the shared code binds what it reads
    let mut common: Vec<&str> = vec!["//!BIND GYROFLOW_TABLE", if opts.mode == Mode::Exact { "" } else { "//!BIND GYROFLOW_GRID" }];
    common.extend_from_slice(binds);
    let with = |v: Vec<&str>| -> Vec<String> {
        let mut v: Vec<String> = v.into_iter().map(String::from).collect();
        let at = 2.min(v.len());
        for (k, c) in common.iter().enumerate() { v.insert(at + k, c.to_string()); }
        v.into_iter().filter(|s| !s.is_empty()).collect()
    };
    // The shown frame and DN_RADIUS frames on each side of it: a ring of 2 x DN_RADIUS + 1 slots, two across for 4K
    // (a texture's height is at most 16384), each the size of the largest output it takes
    const RADIUS: usize = 5;
    const RING: usize = 2 * RADIUS + 1;
    let (cols, rows) = dn_layout(slot, MAX_TEX).unwrap_or((2, RING.div_ceil(2)));
    let dn_defs = format!("{defs}\n#define DN_RADIUS {RADIUS}\n#define DN_RING {RING}\n#define DN_COLS {cols}\n#define DN_SLOT_W {}\n#define DN_SLOT_H {}\n#define DN_PASS", slot.0, slot.1);
    let dn = |extra: &str, name: &str| format!("{extra}\n{}", pass_body("dn_common")) + pass_body(name);
    let state = format!("//!BUFFER GDN\n//!VAR uint gdn_hist[8192]\n//!VAR float gdn_sigma[32]\n//!VAR vec4 gdn_quat[{RING}]\n//!VAR vec4 gdn_cam[{RING}]\n//!VAR float gdn_zoom[{RING}]\n//!VAR float gdn_pts[{RING}]\n//!VAR vec2 gdn_size\n//!VAR int gdn_head\n//!VAR int gdn_epoch\n//!VAR uint gdn_magic\n//!STORAGE\n\n");
    let texture = |name: &str, w: usize, h: usize, fmt: &str| format!("//!TEXTURE {name}\n//!SIZE {w} {h}\n//!FORMAT {fmt}\n//!STORAGE\n\n");
    let nb = (slot.0.div_ceil(32) + 1, slot.1.div_ceil(32) + 1);
    let ring = ["//!BIND GDN_FRAMES", "//!BIND GDN_QUART", "//!BIND GDN"];
    let pass = |head: &[&str], tail: &[&str]| with(head.iter().chain(ring.iter()).chain(tail.iter()).copied().collect());
    // After the frames' average: the guided filter's quarter-size statistics, its a and b, their means, and the filter
    // itself with the dark specks taken out first (warp.glsl's dn_clean)
    let q = |save: &str, desc: &str, binds: &[&str]| {
        let mut head = vec!["//!HOOK MAIN", "//!BIND HOOKED"];
        head.extend_from_slice(binds);
        let save = format!("//!SAVE {save}");
        let desc = format!("//!DESC gyroflow denoise {desc}");
        pass(&head, &[save.as_str(), "//!WIDTH HOOKED.w 4 /", "//!HEIGHT HOOKED.h 4 /", "//!COMPONENTS 4", "//!WHEN gyroflow_gpu_on", desc.as_str()])
    };
    let clean = [
        hook_pass(clip, &q("GDN_GF_LO", "filter quarter", &[]), &dn_defs, "", &dn("#define DN_GF_LO", "dn_clean")),
        hook_pass(clip, &q("GDN_GF_AY", "filter luma", &["//!BIND GDN_GF_LO"]), &dn_defs, "", &dn("#define DN_GF_AY", "dn_clean")),
        hook_pass(clip, &q("GDN_GF_AC", "filter color", &["//!BIND GDN_GF_LO"]), &dn_defs, "", &dn("#define DN_GF_AC", "dn_clean")),
        hook_pass(clip, &q("GDN_GF_MY", "filter luma means", &["//!BIND GDN_GF_AY"]), &dn_defs, "", &dn("#define DN_GF_MY", "dn_clean")),
        hook_pass(clip, &q("GDN_GF_MC", "filter color means", &["//!BIND GDN_GF_AC"]), &dn_defs, "", &dn("#define DN_GF_MC", "dn_clean")),
        hook_pass(clip, &pass(&["//!HOOK MAIN", "//!BIND HOOKED", "//!BIND GDN_GF_MY", "//!BIND GDN_GF_MC"], &["//!WHEN gyroflow_gpu_on", "//!DESC gyroflow denoise filter and specks"]),
            &dn_defs, "", &dn("#define DN_GF_APPLY", "dn_clean")),
    ].join("\n");
    format!("{state}{}{}{}\n{}\n{}\n{}\n{}\n{}\n{}\n{clean}",
        texture("GDN_FRAMES", slot.0 * cols, slot.1 * rows, FRAME_FORMAT), texture("GDN_QUART", slot.0 / 4 * cols, slot.1 / 4 * rows, "rgba16f"),
        texture("GDN_VEC", nb.0, nb.1 * RING, "rgba32f"),
        hook_pass(clip, &with(vec!["//!HOOK MAIN", "//!BIND HOOKED", "//!SAVE GDN_CUR4", "//!WIDTH HOOKED.w 4 /", "//!HEIGHT HOOKED.h 4 /",
            "//!WHEN gyroflow_gpu_on", "//!DESC gyroflow denoise luma"]), &dn_defs, "", pass_body("dn_luma")),
        hook_pass(clip, &pass(&["//!HOOK MAIN", "//!BIND HOOKED", "//!BIND GDN_CUR4"], &["//!SAVE GDN_STORE_DONE", "//!WIDTH HOOKED.w", "//!HEIGHT HOOKED.h",
            "//!WHEN gyroflow_gpu_on", "//!COMPUTE 8 8", "//!DESC gyroflow denoise store"]), &dn_defs, "#define DN_COMPUTE", &dn("#define DN_STORE", "dn_store")),
        hook_pass(clip, &pass(&["//!HOOK MAIN", "//!BIND HOOKED", "//!BIND GDN_CUR4", "//!BIND GDN_VEC"], &["//!SAVE GDN_MOTION_DONE", "//!WIDTH HOOKED.w 32 / 1 +",
            "//!HEIGHT HOOKED.h 32 / 1 +", "//!WHEN gyroflow_gpu_on", "//!COMPUTE 8 8", "//!DESC gyroflow denoise motion"]),
            &dn_defs, "#define DN_COMPUTE", &dn("#define DN_MOTION", "dn_motion")),
        hook_pass(clip, &pass(&["//!HOOK MAIN", "//!BIND HOOKED", "//!BIND GDN_VEC"], &["//!SAVE GDN_NV", "//!WIDTH HOOKED.w 32 / 1 +",
            &format!("//!HEIGHT HOOKED.h 32 / 2 + {} *", 2 * RADIUS), "//!WHEN gyroflow_gpu_on", "//!DESC gyroflow denoise motion chained"]),
            &dn_defs, "#define DN_COMPUTE", &dn("#define DN_COMPOSE", "dn_compose")),
        hook_pass(clip, &pass(&["//!HOOK MAIN", "//!BIND HOOKED", "//!BIND GDN_NV"], &["//!WHEN gyroflow_gpu_on", "//!DESC gyroflow denoise"]),
            &dn_defs, "", &dn("#define DN_BLEND", "dn_blend")),
        hook_pass(clip, &pass(&["//!HOOK MAIN", "//!BIND HOOKED"], &["//!SAVE GDN_STATE_DONE", "//!WIDTH 16", "//!HEIGHT 1", "//!WHEN gyroflow_gpu_on",
            "//!COMPUTE 16 1", "//!DESC gyroflow denoise state"]), &dn_defs, "#define DN_COMPUTE", &dn("#define DN_STATE", "dn_state")))
}

/// The temporal denoise alone, as a shader file of its own for a frame the warp didn't render (gyroflow-export: the
/// plugin's engine stabilizes it, user_shader.rs runs this on it): the file's head (the parameters, the table) and the
/// denoise's passes at MAIN, its ring made for `size`. The table's data is left out (`@TABLE_HEX@` empty): the caller
/// hands it over as it is (Table::data). The frame's size is the shader's RT, which the caller defines. None where the
/// ring of that size doesn't fit a texture
pub fn denoise_shader(clip: &Clip, opts: &Options, table: &Table, size: (usize, usize)) -> Option<String> {
    let slot = (size.0.div_ceil(4) * 4, size.1.div_ceil(4) * 4);
    dn_layout(slot, MAX_TEX)?;
    let opts = Options { mode: Mode::Exact, denoise: true, ..*opts };
    let passes = denoise_passes(clip, &opts, &defines(clip, &opts, table), &[], slot);
    Some(fill_head(table, "", &passes, opts.time_offset, clip.fps))
}

/// How the ring's slots of `slot` pixels go into one texture of at most `max` a side: (across, down), the fewest
/// across that fit (two for 4K, as the player has it); None: it doesn't fit
pub fn dn_layout(slot: (usize, usize), max: usize) -> Option<(usize, usize)> {
    const RING: usize = 11;
    (2..=RING).chain(std::iter::once(1)).map(|c| (c, RING.div_ceil(c))).find(|&(c, r)| c * slot.0 <= max && r * slot.1 <= max)
}

impl Options {
    fn chromatic_bilinear_planes(&self) -> bool { self.chroma_bilinear }

    /// The player's GPU path (gyroflow-gpu-table --player) for these choices: `interp` warp.glsl's INTERP, `wet` the
    /// color fringes taken out (some frame under water), `edge_fill` the smooth fill's blur, `sphere` the sphere trail.
    /// The colors read apart (fringes, sphere) need the RGB layout (grid at MAIN), else the planes. gyroflow-export's
    /// libplacebo path asks for the same shader (export_shader)
    pub fn player(interp: i32, wet: bool, edge_fill: Option<f32>, sphere: bool, denoise: bool, time_offset: f64) -> Options {
        let rgb = wet || sphere;
        Options { mode: if rgb { Mode::Grid } else { Mode::Planes }, grid_step: 8, grid_linear: true, chroma_bilinear: interp == 5,
                  chromatic: wet, chromatic_fast: true, edge_fill, sphere, time_offset, denoise, knots: 33, interp, shrink: false, range: None }
    }
}

/// A .cube LUT as the player's look shader (tools/cube_to_glsl.py with shaders/log_hlg.glsl.in: an `rgba16` 3-D
/// texture sampled trilinearly at MAIN), for gyroflow-export's GPU path: the look the export picks (its .cube, the
/// NBCU one composed as gpu_lut::compose_nbcu makes it) drawn as playback draws its looks
pub fn look_shader(cube: &std::path::Path) -> Result<String, String> {
    const TEMPLATE: &str = include_str!("../../shaders/log_hlg.glsl.in");
    let (n, data) = crate::gpu_lut::read_cube(cube)?;
    let mut hex = String::with_capacity(data.len() / 3 * 16);
    let unorm = |v: f32| ((v * 65535.0).round().clamp(0.0, 65535.0)) as u16;
    for rgb in data.chunks(3) {
        for v in [unorm(rgb[0]), unorm(rgb[1]), unorm(rgb[2]), 65535] {
            let b = v.to_le_bytes();
            hex.push_str(&format!("{:02x}{:02x}", b[0], b[1]));
        }
    }
    Ok(TEMPLATE.replace("\r\n", "\n").replace("@LUT_SIZE@", &n.to_string()).replace("@LUT_DATA@", &hex))
}

/// A `//!PARAM`'s default value set to `value` (what mpv's glsl-shader-opts would set: the filter has no way to)
pub fn set_param_default(shader: &str, name: &str, value: f64) -> Result<String, String> {
    let head = format!("//!PARAM {name}\n");
    let at = shader.find(&head).ok_or_else(|| format!("no parameter {name}"))?;
    let mut lines: Vec<&str> = shader[at..].splitn(16, '\n').collect();
    // The directives after the name, then the value line
    let i = lines.iter().skip(1).position(|l| !l.starts_with("//!")).map(|i| i + 1).ok_or("no value")?;
    let kind_int = lines[1..i].iter().any(|l| l.contains(" int"));
    let v = if kind_int { format!("{}", value.round() as i64) } else { format!("{value:.6}") };
    lines[i] = &v;
    Ok(format!("{}{}", &shader[..at], lines.join("\n")))
}

/// The hook passes a frame runs through, in a shader made by shader_with (each `//!HOOK` once; CHROMA's once for each
/// chroma plane libplacebo hooks: 1 for NV12/P010, 2 for planar 4:2:0). Every pass has `//!WHEN gyroflow_gpu_on`, on
/// by default
pub fn passes_per_frame(shader: &str, chroma_planes: usize) -> usize {
    shader.lines().filter(|l| l.starts_with("//!HOOK ")).map(|l| if l.trim_end() == "//!HOOK CHROMA" { chroma_planes } else { 1 }).sum()
}

/// The player's shader for ffmpeg's libplacebo filter (gyroflow-export's GPU path), which feeds no PTS: each pass finds
/// its frame by libplacebo's own counter instead, `frame` (1, 2, ... over every pass this shader's hook runs, from the
/// first frame the filter renders: `npass` of them a frame). The first frame is the clip's at `time_offset`
pub fn for_libplacebo(shader: &str, npass: usize) -> Result<String, String> {
    const PTS_PARAM: &str = "//!PARAM PTS\n//!TYPE DYNAMIC float\n0.0\n";
    if !shader.contains(PTS_PARAM) { return Err("warp.glsl: no PTS parameter where it's expected".into()); }
    if npass == 0 { return Err("no passes".into()); }
    // In every pass, after libplacebo's own #define frame: the defines come first in each pass's text (hook_pass)
    Ok(shader.replace(PTS_PARAM, "").replace("#define SRC_W ", &format!("#define PTS (float((frame - 1) / {npass}) / FPS)\n#define SRC_W ")))
}

/// The shader file mpv loads
pub fn shader(clip: &Clip, opts: &Options, table: &Table) -> String { shader_with(clip, opts, table, None) }

/// The same with the translation compensation kept for the clip (translation.rs)
pub fn shader_with(clip: &Clip, opts: &Options, table: &Table, trans: Option<&[[f32; 2]]>) -> String {
    fill_head(table, &table.hex(), &passes(clip, opts, table, trans), opts.time_offset, clip.fps)
}

/// warp.glsl's head with the table's size and data, the passes, the moment's start (`time_offset`) and the clip's frame
/// rate (`fps`): parameters, so the code stays the same from one moment, and one frame rate, to the next, for mpv's
/// pipeline cache
fn fill_head(table: &Table, hex: &str, passes: &str, time_offset: f64, fps: f64) -> String {
    let (head, _, _) = sections();
    head.replace("@TABLE_W@", &table.width.to_string()).replace("@TABLE_H@", &table.height.to_string())
        .replace("@TIME_OFFSET@", &format!("{time_offset:.6}")).replace("@FPS@", &format!("{fps:.9}"))
        .replace("@TABLE_HEX@", hex).replace("@PASSES@", passes)
}

/// The GPU path's 360 mode: a 360 camera's sphere shader (warp.glsl's sphere360 and stamp360 passes) for its lens
/// tracks joined side by side, from what Sphere360 would render it with (sphere360::prepare): per frame each lens's
/// block (its parameters and knots, as a flat clip's) and the stamp's levels after them; each lens's share of every
/// direction (rig.rs's weights) as a texture of a tenth of the sphere's size. Returns the shader and its output's size
/// (the sphere and the stamp's two rows)
pub fn sphere_shader(prep: &crate::sphere360::Prepared360, time_offset: f64) -> Result<(String, (usize, usize)), String> {
    // The stamp's codes at 10 bits (34 of them, in 9 texels), drawn under the sphere as gray, as Sphere360 draws them
    // into the luma: view360.glsl reads them from the RGB sphere (its MAIN stamp pass, gyroflow_stamp360)
    const STAMP_DEPTH: u32 = 10;
    const STAMP_TEXELS: usize = 9;
    let n = prep.rig.lenses.len();
    if n == 0 || n > 4 { return Err(format!("{n} lenses: the sphere shader takes 1 to 4")); }
    let opts = Options { mode: Mode::Exact, grid_step: 8, grid_linear: false, chroma_bilinear: false, chromatic: false, chromatic_fast: false, edge_fill: None,
                         sphere: false, time_offset, denoise: false, knots: 33, interp: 0, shrink: false, range: None };
    let clips: Vec<Clip> = prep.params.iter().zip(&prep.rig.lenses).map(|(p, l)| Clip {
        params: p.clone(), size: (l.rect.2, l.rect.3), output_size: prep.sphere, fps: prep.fps, frame_count: prep.frame_count, frame_offset_us: prep.frame_offset_us,
    }).collect();
    for c in &clips {
        let tr = c.transform(c.frame_count / 2, c.output_size);
        if !tr.mesh_data.is_empty() { return Err("a lens mesh".into()); }
    }
    let tables = clips.iter().map(|c| Table::build(c, &opts)).collect::<Result<Vec<_>, _>>()?;
    let lens_block = tables[0].block;
    let block = n * lens_block + STAMP_TEXELS;
    let frames = prep.frame_count.max(1);
    let cols = (MAX_TEX / block).max(1);
    let (width, height) = (cols * block, frames.div_ceil(cols));
    let mut data = vec![0f32; width * height * 4];
    for f in 0..frames {
        let base = ((f / cols) * width + (f % cols) * block) * 4;
        for (l, t) in tables.iter().enumerate() {
            let src = ((f / t.cols) * t.width + (f % t.cols) * t.block) * 4;
            data[base + l * lens_block * 4..base + (l + 1) * lens_block * 4].copy_from_slice(&t.data[src..src + lens_block * 4]);
        }
        let at = base + n * lens_block * 4;
        for (i, c) in prep.stamp_codes(f, STAMP_DEPTH).into_iter().enumerate() { data[at + i] = c as f32 / ((1u32 << STAMP_DEPTH) - 1) as f32; }
    }
    let table = Table { width, height, data, block, cols, per_frame: opts.knots };

    // Each lens's share, at the middle of each texel (a tenth of the sphere each way), in 255ths
    let (ww, wh) = ((prep.sphere.0 / 10).max(4), (prep.sphere.1 / 10).max(2));
    let mut weights = vec![0u8; ww * wh * 4];
    let (sx, sy) = (prep.sphere.0 as f64 / ww as f64, prep.sphere.1 as f64 / wh as f64);
    for y in 0..wh {
        for x in 0..ww {
            let d = crate::rig::equirect_direction((x as f64 + 0.5) * sx - 0.5, (y as f64 + 0.5) * sy - 0.5, prep.sphere.0, prep.sphere.1);
            for (l, v) in prep.rig.weights(d, prep.distance).into_iter().enumerate().take(4) { weights[(y * ww + x) * 4 + l] = (v * 255.0).round() as u8; }
        }
    }
    let hex: String = weights.iter().map(|b| format!("{b:02x}")).collect();

    let clip = &clips[0];
    let defs = defines(clip, &opts, &table) + &format!("\n#define LENSES {n}\n#define LENS_BLOCK {lens_block}\n#define STAMP_BASE {}\nconst vec2 LENS_OFFSET[{n}] = vec2[]({});",
        n * lens_block, prep.rig.lenses.iter().map(|l| format!("vec2({}.0, {}.0)", l.input as usize * prep.rig.picture.0 + l.rect.0, l.rect.1)).collect::<Vec<_>>().join(", "));
    let (sw, sh) = (prep.sphere.0, prep.sphere.1 + 2);
    let d = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    let passes = format!("//!TEXTURE GYROFLOW_WEIGHTS\n//!SIZE {ww} {wh}\n//!FORMAT rgba8\n//!FILTER LINEAR\n{hex}\n\n{}",
        hook_pass(clip, &d(&["//!HOOK MAIN", "//!BIND HOOKED", "//!BIND GYROFLOW_TABLE", "//!BIND GYROFLOW_WEIGHTS", &format!("//!WIDTH {sw}"), &format!("//!HEIGHT {sh}"),
                            "//!WHEN gyroflow_gpu_on", "//!DESC gyroflow 360 sphere"]), &defs, &format!("#undef target_size\n#define target_size vec2({}.0, {}.0)\n#define RT target_size", prep.sphere.0, prep.sphere.1), pass_body("sphere360")));
    Ok((fill_head(&table, &table.hex(), &passes, time_offset, clip.fps), (sw, sh)))
}

/// Each row's 3x3 (row-major, `M·d`) as a quaternion (x, y, z, w), signs kept continuous along the rows
pub fn row_quats(m: &[[f32; 16]]) -> Vec<[f32; 4]> {
    let mut out: Vec<[f32; 4]> = Vec::with_capacity(m.len());
    for r in m {
        let mat = Matrix3::new(r[0] as f64, r[1] as f64, r[2] as f64, r[3] as f64, r[4] as f64, r[5] as f64, r[6] as f64, r[7] as f64, r[8] as f64);
        let q = UnitQuaternion::from_rotation_matrix(&Rotation3::from_matrix_unchecked(mat));
        let mut v = [q.i as f32, q.j as f32, q.k as f32, q.w as f32];
        if let Some(p) = out.last() {
            if p[0] * v[0] + p[1] * v[1] + p[2] * v[2] + p[3] * v[3] < 0.0 { v = v.map(|x| -x); }
        }
        out.push(v);
    }
    out
}

/// `knots` quaternions evenly over the rows, knot j at row j·(rows−1)/(knots−1)
pub fn knot_quats(m: &[[f32; 16]], knots: usize) -> Vec<[f32; 4]> {
    let rows = m.len();
    let at = |j: usize| { let y = if rows > 1 { j as f64 * (rows - 1) as f64 / (knots - 1) as f64 } else { 0.0 }; ((y.floor() as usize).min(rows - 1), y) };
    // Only the rows around the knots made quaternions (row_quats' sign kept from one to the next: the rows between turn
    // a frame by a fraction of a degree, so the signs come out as with every row)
    let mut wanted: Vec<usize> = (0..knots).flat_map(|j| { let (a, _) = at(j); [a, (a + 1).min(rows - 1)] }).collect();
    wanted.dedup();
    let picked: Vec<[f32; 16]> = wanted.iter().map(|&r| m[r]).collect();
    let quats = row_quats(&picked);
    let q = |r: usize| quats[wanted.iter().position(|&w| w == r).unwrap_or(0)];
    (0..knots).map(|j| {
        let (a, y) = at(j);
        // Between two rows: their nlerp (a knot falls on a row only when (rows-1) divides evenly)
        nlerp(q(a), q((a + 1).min(rows - 1)), (y - y.floor()) as f32)
    }).collect()
}

/// Crop mode's camera as warp.glsl turns the output ray by it (gyroflow_cam_x..w): gyroflow-core's view rotation in
/// its matrices' axes (y and z turned), which each row's rotation is multiplied by on the right
pub fn camera_quat(cam: &crate::Camera) -> UnitQuaternion<f64> {
    let mut p = ComputeParams::default();
    p.view_rotation = (cam.yaw, cam.pitch, cam.roll);
    let v = gyroflow_core::stabilization::FrameTransform::view_rotation(&p);
    UnitQuaternion::from_quaternion(nalgebra::Quaternion::new(v.w, v.i, -v.j, -v.k))
}

pub fn nlerp(a: [f32; 4], b: [f32; 4], f: f32) -> [f32; 4] {
    let q = [0, 1, 2, 3].map(|i| a[i] + (b[i] - a[i]) * f);
    let l = q.iter().map(|x| x * x).sum::<f32>().sqrt();
    q.map(|x| x / l)
}

/// The rows' matrices rebuilt from `knots` knots as the shader does it (nlerp between the two knots around the row);
/// the other entries (IBIS, OIS, breathing) as they were
pub fn from_knots(m: &[[f32; 16]], knots: usize) -> Vec<[f32; 16]> {
    let k = knot_quats(m, knots);
    let rows = m.len();
    m.iter().enumerate().map(|(y, orig)| {
        let t = if rows > 1 { y as f32 / (rows - 1) as f32 * (knots - 1) as f32 } else { 0.0 };
        let j = (t as usize).min(knots - 2);
        let q = nlerp(k[j], k[j + 1], t - j as f32);
        let uq = UnitQuaternion::from_quaternion(nalgebra::Quaternion::new(q[3] as f64, q[0] as f64, q[1] as f64, q[2] as f64));
        let r = uq.to_rotation_matrix();
        let mut out = *orig;
        for i in 0..3 { for c in 0..3 { out[i * 3 + c] = r.matrix()[(i, c)] as f32; } }
        out
    }).collect()
}

#[cfg(test)]
mod tests {
    /// The player's request is the settings JSON's keys the table reads (registry.json settings_json, `table`): each key
    /// the table loads a clip by is one, and each one is read here or by gyroflow-gpu-table's shader
    #[test]
    fn the_request_is_the_settings_json_s() {
        let reg = crate::lists::get();
        for k in super::PLAYER_GEOMETRY_KEYS {
            assert!(reg.json_key(k).is_some_and(|x| x.table), "PLAYER_GEOMETRY_KEYS {k}: not a settings_json key the table reads");
        }
        let code = format!("{}{}", include_str!("gpu_table.rs"), include_str!("bin/gyroflow-gpu-table.rs"));
        for k in reg.settings_json.iter().filter(|k| k.table) {
            assert!(code.contains(&format!("\"{}\"", k.key)), "registry.json: the table reads {}, gpu_table.rs and gyroflow-gpu-table.rs don't", k.key);
        }
    }

    #[test]
    fn frames_copied_from_the_table_before() {
        // Two tables of the same layout: frames 1-3 of the new one become the old one's, the others stay
        let (cols, block) = (2usize, 10usize);
        let width = cols * block;
        let table = |v: f32| super::Table { width, height: 4, data: vec![v; width * 4 * 4], block, cols, per_frame: 0 };
        let (old, mut new) = (table(1.0), table(2.0));
        new.copy_frames(&old, (1, 3));
        for f in 0..7 { assert!(new.frame_block(f).iter().all(|v| *v == if (1..=3).contains(&f) { 1.0 } else { 2.0 }), "frame {f}"); }
        // Another layout: nothing copied
        let mut other = super::Table { width: 30, height: 4, data: vec![3.0; 30 * 4 * 4], block: 15, cols: 2, per_frame: 5 };
        other.copy_frames(&old, (0, 6));
        assert!(other.data.iter().all(|v| *v == 3.0));
    }

    #[test]
    fn a_stretch_asked_until() {
        let j = |v: serde_json::Value| super::motion_range(&v);
        assert_eq!(j(serde_json::json!({ "start": 10.0 })), (Some((6.0, 30.0)), false));
        assert_eq!(j(serde_json::json!({ "start": 10.0, "until": 55.0 })), (Some((6.0, 55.0)), false));
        // An end before the start: as without it
        assert_eq!(j(serde_json::json!({ "start": 10.0, "until": 5.0 })), (Some((6.0, 30.0)), false));
        assert_eq!(j(serde_json::json!({ "start": 1.0, "full": true })), (None, true));
    }

    #[test]
    fn frames_outside_a_stretch_hold_its_ends() {
        // 7 frames, 2 a row, blocks of 10 texels (PARAM_TEXELS + 0 knots past the first): frames 2-4 built
        let (cols, block) = (2usize, 10usize);
        let width = cols * block;
        let mut t = super::Table { width, height: 4, data: vec![0f32; width * 4 * 4], block, cols, per_frame: 0 };
        let at = |f: usize| ((f / cols) * width + (f % cols) * block) * 4;
        for f in 2..=4 { let a = at(f); t.data[a..a + block * 4].fill(f as f32 + 1.0); }
        t.hold_outside((2, 4), 7);
        for f in 0..7 {
            let want = if f < 2 { 3.0 } else if f > 4 { 5.0 } else { f as f32 + 1.0 };
            let a = at(f);
            assert!(t.data[a..a + block * 4].iter().enumerate().all(|(i, v)| *v == want || (f == 0 && i == 9 * 4 + 3)), "frame {f}");
        }
        assert_eq!(t.data[9 * 4 + 3], 7.0);
    }

    // warp.glsl against gyroflow-core's CPU kernel: the shader's passes (through naga's GLSL front end, on this
    // machine's GPU, no window) write each output pixel's source coordinate, compared with
    // Stabilization::undistort_coord at every pixel. On a real clip: AFP_GPU_CLIP=<project.gyroflow> cargo test
    // --release gpu_table -- --nocapture (skipped without it). A synthetic readout time, so the rolling shutter's path
    // runs too. What libplacebo declares is declared here around each pass's text, as view360.rs's test does.
    use super::*;
    use gyroflow_core::stabilization::Stabilization;
    use nalgebra::Vector2;

    const VS: &str = "@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4<f32> {
        let p = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
        return vec4<f32>(p * 2.0 - 1.0, 0.0, 1.0);
    }";

    #[repr(C)]
    #[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
    struct U { hooked_size: [f32; 2], out_size: [f32; 2], pts: f32, on: i32, cam: [f32; 4], zoom: f32, time_offset: f32 }

    const GRID_TEX: (u32, u32) = (600, 340);

    /// Pass `name` as a shader for naga: "grid" a compute shader, the others fragment shaders
    fn glsl(clip: &Clip, opts: &Options, table: &Table, name: &str, uv_out: bool) -> String {
        let compute = name == "grid" || name.starts_with("sphere_");
        // The frame rate is a parameter in libplacebo's passes (fill_head); a constant here
        let mut defs = format!("#define gyroflow_fps {:.9}\n", clip.fps) + &defines(clip, opts, table);
        if name == "grid" { defs += "\n#define GRID_PASS"; }
        // The sphere's four passes, one body (as sphere_passes puts them), with its buffer. naga's GLSL front end has no
        // atomicAdd nor memoryBarrierBuffer, and takes barrier() for a subgroup barrier wgpu won't validate here (the
        // denoise's passes aren't checked here for them): a plain add and nothing stand in, the rest is checked. libplacebo
        // compiles them as they are (tools/edgefill renders them)
        let which = match name { "sphere_edges" => "SPHERE_EDGES", "sphere_sectors" => "SPHERE_SECTORS_PASS", "sphere_write" => "SPHERE_WRITE", "sphere_beyond" => "SPHERE_BEYOND", _ => "" };
        if !which.is_empty() {
            let vars: String = sphere_buffer_vars().iter().map(|(t, n, c)| if *c > 0 { format!(" {t} {n}[{c}];") } else { format!(" {t} {n};") }).collect();
            defs += &format!("\n#define SPHERE_PASS\n#define SPHERE_SECTORS {SPHERE_SECTORS}\n#define {which}\n#define atomicAdd(a, b) (a += (b))\n#define memoryBarrierBuffer()\n#define barrier()\nlayout(set = 0, binding = 10, std430) buffer GyroflowEdges {{{vars} }};\nlayout(set = 0, binding = 11, rgba16f) uniform image2D sphere_slow_img;\n#define GYROFLOW_SPHERE_SLOW sphere_slow_img");
        }
        let name = if which.is_empty() { name } else { "sphere" };
        // The smooth fill's textures (its passes' own, and the grid they leave), as one more texture
        if name.starts_with("fill") { defs += "\n#define FILL_PASS\n#define FILL_W 240\n#define FILL_H 135\n#define FILL_DIR ivec2(1, 0)"; }
        if uv_out && std::env::var("AFP_GPU_STRICT").is_ok() { defs += "\n#define GRID_STRICT"; }
        if uv_out { defs += "\n#define UV_OUT 1\n#undef BACKGROUND\n#define BACKGROUND vec4(-1.0e6)"; }
        let head = format!("#version 450
{}
layout(set = 0, binding = 0, std140) uniform Params {{ vec2 hooked_size; vec2 out_size; float PTS; int gyroflow_gpu_on; float gyroflow_cam_x; float gyroflow_cam_y; float gyroflow_cam_z; float gyroflow_cam_w; float gyroflow_cam_zoom; float gyroflow_time_offset; }};
layout(set = 0, binding = 1) uniform texture2D hooked_t;
layout(set = 0, binding = 2) uniform sampler hooked_s;
layout(set = 0, binding = 3) uniform texture2D table_t;
layout(set = 0, binding = 4) uniform sampler table_s;
layout(set = 0, binding = 5, rgba32f) uniform {} image2D grid_img;
layout(set = 0, binding = 6, rgba32f) uniform {} image2D grid_rb_img;
layout(set = 0, binding = 7, rgba32f) uniform image2D sphere_img;
#define GYROFLOW_SPHERE sphere_img
#define GYROFLOW_GRID grid_img
#define GYROFLOW_GRID_RB grid_rb_img
#define GYROFLOW_TABLE sampler2D(table_t, table_s)
#define target_size out_size
#define RT out_size
layout(set = 0, binding = 8) uniform texture2D fill_t;
layout(set = 0, binding = 9) uniform sampler fill_s;
#define FILL_RAW sampler2D(fill_t, fill_s)
#define FILL_MUL 1.0
#define IN_RAW sampler2D(fill_t, fill_s)
#define IN_MUL 1.0
#define IN_SIZE vec2(240.0, 135.0)
#define COARSE_RAW sampler2D(fill_t, fill_s)
#define COARSE_MUL 1.0
#define COARSE_SIZE vec2(120.0, 68.0)
{}",
            if compute { "layout(local_size_x = 8, local_size_y = 8) in;" } else { "layout(location = 0) out vec4 o_color;" },
            if name == "grid" { "writeonly" } else { "readonly" },
            if name == "grid" { "writeonly" } else { "readonly" },
            // The grid pass binds no HOOKED in mpv: none here either
            if name == "grid" { "" } else { "#define HOOKED_raw sampler2D(hooked_t, hooked_s)\n#define HOOKED_mul 1.0\n#define HOOKED_tex(pos) texture(sampler2D(hooked_t, hooked_s), pos)\n#define HOOKED_size hooked_size\n#define HOOKED_pt (1.0 / hooked_size)\n#define HOOKED_pos (gl_FragCoord.xy / out_size)\n" });
        let (_, common, _) = sections();
        let common = common.replace("@LENS@", &lens_code(clip));
        let main = if compute { "void main() { hook(); }" } else { "void main() { o_color = hook(); }" };
        format!("{head}\n{defs}\n{common}\n{}\n{main}\n", pass_body(name))
    }

    struct Gpu { device: wgpu::Device, queue: wgpu::Queue }

    fn gpu() -> Gpu {
        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions::default())).expect("no GPU");
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor { required_limits: adapter.limits(), ..Default::default() })).expect("no device");
        Gpu { device, queue }
    }

    fn texture(g: &Gpu, w: usize, h: usize, data: Option<&[f32]>, usage: wgpu::TextureUsages) -> wgpu::Texture {
        let t = g.device.create_texture(&wgpu::TextureDescriptor {
            label: None, size: wgpu::Extent3d { width: w as u32, height: h as u32, depth_or_array_layers: 1 }, mip_level_count: 1, sample_count: 1,
            dimension: wgpu::TextureDimension::D2, format: wgpu::TextureFormat::Rgba32Float, usage: usage | wgpu::TextureUsages::COPY_DST, view_formats: &[],
        });
        if let Some(data) = data {
            g.queue.write_texture(wgpu::TexelCopyTextureInfo { texture: &t, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
                bytemuck::cast_slice(data), wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some((w * 16) as u32), rows_per_image: Some(h as u32) },
                wgpu::Extent3d { width: w as u32, height: h as u32, depth_or_array_layers: 1 });
        }
        t
    }

    fn module(g: &Gpu, src: &str, stage: wgpu::naga::ShaderStage) -> wgpu::ShaderModule {
        g.device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("warp"), source: wgpu::ShaderSource::Glsl { shader: src.into(), stage, defines: &[] } })
    }

    fn layout(g: &Gpu, vis: wgpu::ShaderStages, access: wgpu::StorageTextureAccess) -> wgpu::BindGroupLayout {
        let tex = |b: u32| wgpu::BindGroupLayoutEntry { binding: b, visibility: vis, ty: wgpu::BindingType::Texture { sample_type: wgpu::TextureSampleType::Float { filterable: false }, view_dimension: wgpu::TextureViewDimension::D2, multisampled: false }, count: None };
        let smp = |b: u32| wgpu::BindGroupLayoutEntry { binding: b, visibility: vis, ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::NonFiltering), count: None };
        g.device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor { label: None, entries: &[
            wgpu::BindGroupLayoutEntry { binding: 0, visibility: vis, ty: wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Uniform, has_dynamic_offset: false, min_binding_size: None }, count: None },
            tex(1), smp(2), tex(3), smp(4),
            wgpu::BindGroupLayoutEntry { binding: 5, visibility: vis, ty: wgpu::BindingType::StorageTexture { access, format: wgpu::TextureFormat::Rgba32Float, view_dimension: wgpu::TextureViewDimension::D2 }, count: None },
            wgpu::BindGroupLayoutEntry { binding: 6, visibility: vis, ty: wgpu::BindingType::StorageTexture { access, format: wgpu::TextureFormat::Rgba32Float, view_dimension: wgpu::TextureViewDimension::D2 }, count: None }] })
    }

    /// Each output pixel's (u, v) as the shader computes it, out.0 x out.1, for the frame at `pts`: the grid pass first
    /// when `grid` is given, then `fs` (a fragment pass's GLSL)
    fn render_uv(g: &Gpu, grid: Option<&str>, fs: &str, table: &Table, src_size: (usize, usize), out: (usize, usize), pts: f32, cam: Option<&crate::Camera>) -> Vec<[f32; 4]> {
        let d = &g.device;
        let hooked = texture(g, 4, 4, Some(&[0.5; 64]), wgpu::TextureUsages::TEXTURE_BINDING);
        let table_tex = texture(g, table.width, table.height, Some(&table.data), wgpu::TextureUsages::TEXTURE_BINDING);
        let grid_tex = texture(g, GRID_TEX.0 as usize, GRID_TEX.1 as usize, None, wgpu::TextureUsages::STORAGE_BINDING);
        let grid_rb_tex = texture(g, GRID_TEX.0 as usize, GRID_TEX.1 as usize, None, wgpu::TextureUsages::STORAGE_BINDING);
        let q = cam.map(camera_quat).unwrap_or_else(UnitQuaternion::identity);
        let u = U { hooked_size: [src_size.0 as f32, src_size.1 as f32], out_size: [out.0 as f32, out.1 as f32], pts, on: 1,
                    cam: [q.i as f32, q.j as f32, q.k as f32, q.w as f32], zoom: cam.map(|c| c.zoom as f32).unwrap_or(1.0), time_offset: 0.0 };
        let buf = d.create_buffer(&wgpu::BufferDescriptor { label: None, size: std::mem::size_of::<U>() as u64, usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });
        g.queue.write_buffer(&buf, 0, bytemuck::bytes_of(&u));
        let sampler = d.create_sampler(&wgpu::SamplerDescriptor::default());
        let group = |l: &wgpu::BindGroupLayout| d.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: l, entries: &[
            wgpu::BindGroupEntry { binding: 0, resource: buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&hooked.create_view(&Default::default())) },
            wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::Sampler(&sampler) },
            wgpu::BindGroupEntry { binding: 3, resource: wgpu::BindingResource::TextureView(&table_tex.create_view(&Default::default())) },
            wgpu::BindGroupEntry { binding: 4, resource: wgpu::BindingResource::Sampler(&sampler) },
            wgpu::BindGroupEntry { binding: 5, resource: wgpu::BindingResource::TextureView(&grid_tex.create_view(&Default::default())) },
            wgpu::BindGroupEntry { binding: 6, resource: wgpu::BindingResource::TextureView(&grid_rb_tex.create_view(&Default::default())) }] });
        let mut enc = d.create_command_encoder(&Default::default());
        if let Some(src) = grid {
            let l = layout(g, wgpu::ShaderStages::COMPUTE, wgpu::StorageTextureAccess::WriteOnly);
            let pl = d.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &[Some(&l)], immediate_size: 0 });
            let cs = module(g, src, wgpu::naga::ShaderStage::Compute);
            let p = d.create_compute_pipeline(&wgpu::ComputePipelineDescriptor { label: None, layout: Some(&pl), module: &cs, entry_point: Some("main"), compilation_options: Default::default(), cache: None });
            let mut pass = enc.begin_compute_pass(&Default::default());
            pass.set_pipeline(&p);
            pass.set_bind_group(0, &group(&l), &[]);
            pass.dispatch_workgroups(GRID_TEX.0.div_ceil(8), GRID_TEX.1.div_ceil(8), 1);
        }
        let l = layout(g, wgpu::ShaderStages::FRAGMENT, wgpu::StorageTextureAccess::ReadOnly);
        let pl = d.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &[Some(&l)], immediate_size: 0 });
        let vs = d.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("vs"), source: wgpu::ShaderSource::Wgsl(VS.into()) });
        let fsm = module(g, fs, wgpu::naga::ShaderStage::Fragment);
        let pipeline = d.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: None, layout: Some(&pl),
            vertex: wgpu::VertexState { module: &vs, entry_point: Some("vs"), buffers: &[], compilation_options: Default::default() },
            fragment: Some(wgpu::FragmentState { module: &fsm, entry_point: Some("main"), targets: &[Some(wgpu::ColorTargetState { format: wgpu::TextureFormat::Rgba32Float, blend: None, write_mask: wgpu::ColorWrites::ALL })], compilation_options: Default::default() }),
            primitive: Default::default(), depth_stencil: None, multisample: Default::default(), multiview_mask: None, cache: None,
        });
        let target = d.create_texture(&wgpu::TextureDescriptor {
            label: None, size: wgpu::Extent3d { width: out.0 as u32, height: out.1 as u32, depth_or_array_layers: 1 }, mip_level_count: 1, sample_count: 1,
            dimension: wgpu::TextureDimension::D2, format: wgpu::TextureFormat::Rgba32Float, usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC, view_formats: &[],
        });
        let row = (out.0 * 16).div_ceil(256) * 256;
        let back = d.create_buffer(&wgpu::BufferDescriptor { label: None, size: (row * out.1) as u64, usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ, mapped_at_creation: false });
        {
            let view = target.create_view(&Default::default());
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: None,
                color_attachments: &[Some(wgpu::RenderPassColorAttachment { view: &view, depth_slice: None, resolve_target: None, ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLACK), store: wgpu::StoreOp::Store } })],
                ..Default::default()
            });
            pass.set_pipeline(&pipeline);
            pass.set_bind_group(0, &group(&l), &[]);
            pass.draw(0..3, 0..1);
        }
        enc.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo { texture: &target, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            wgpu::TexelCopyBufferInfo { buffer: &back, layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(row as u32), rows_per_image: Some(out.1 as u32) } },
            wgpu::Extent3d { width: out.0 as u32, height: out.1 as u32, depth_or_array_layers: 1 });
        g.queue.submit([enc.finish()]);
        let slice = back.slice(..);
        slice.map_async(wgpu::MapMode::Read, |_| ());
        d.poll(wgpu::PollType::wait_indefinitely()).unwrap();
        let data = slice.get_mapped_range().unwrap();
        (0..out.1).flat_map(|y| bytemuck::cast_slice::<u8, [f32; 4]>(&data[y * row..y * row + out.0 * 16]).to_vec()).collect()
    }

    #[test]
    fn the_template_parses_with_either_line_end() {
        // A Windows checkout (core.autocrlf) has warp.glsl with \r\n: the same sections either way
        let lf = TEMPLATE.replace("\r\n", "\n");
        let crlf = lf.replace('\n', "\r\n");
        let (head, common, passes) = split_sections(&lf);
        assert!(head.contains("@PASSES@") && !common.is_empty() && !passes.is_empty());
        assert_eq!(template(), lf);
        let normalized = crlf.replace("\r\n", "\n");
        let (head2, common2, passes2) = split_sections(&normalized);
        assert_eq!((head2, common2, passes2.len()), (head, common, passes.len()));
        assert!(!pass_body(passes[0].0).is_empty());
    }

    #[test]
    fn parameter_defaults_and_look_shaders() {
        let t = Table { width: 4, height: 1, data: vec![0.0; 16], block: 4, cols: 1, per_frame: 2 };
        let text = fill_head(&t, "", "PASSES", 1.5, 29.97);
        let text = set_param_default(&text, "gyroflow_dn_radius", 3.0).unwrap();
        let text = set_param_default(&text, "gyroflow_cam_zoom", 1.25).unwrap();
        let params = crate::user_shader::param_values(&text).expect("parses");
        assert!(params.contains(&("gyroflow_dn_radius".to_string(), 3.0)) && params.contains(&("gyroflow_cam_zoom".to_string(), 1.25)), "{params:?}");
        assert!(params.contains(&("gyroflow_time_offset".to_string(), 1.5)) && params.contains(&("gyroflow_fps".to_string(), 29.97)));
        assert!(set_param_default(&text, "nope", 1.0).is_err());
        let dir = std::env::temp_dir().join(format!("afp-look-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let cube = dir.join("t.cube");
        let mut c = String::from("LUT_3D_SIZE 2\n");
        for b in 0..2 { for g in 0..2 { for r in 0..2 { c += &format!("{r} {g} {b}\n"); } } }
        std::fs::write(&cube, c).unwrap();
        let sh = look_shader(&cube).unwrap();
        assert!(sh.contains("//!SIZE 2 2 2") && sh.contains("const float N = 2.0;"));
        // texels 0 and 1 (black, then r = 1), little-endian, alpha 0xffff
        assert!(sh.contains("000000000000ffffffff00000000ffff"), "{}", &sh[..200.min(sh.len())]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn libplacebo_counts_passes_for_pts() {
        // ffmpeg's libplacebo filter feeds no PTS: each pass takes its frame from libplacebo's pass counter
        let t = Table { width: 4, height: 1, data: vec![0.0; 16], block: 4, cols: 1, per_frame: 2 };
        let body = "//!HOOK LUMA\n//!DESC a\n#define SRC_W 1\nx\n//!HOOK CHROMA\n//!DESC b\n#define SRC_W 1\ny\n//!HOOK MAIN\n#define SRC_W 1\n";
        let text = fill_head(&t, "", body, 0.0, 25.0);
        assert_eq!((passes_per_frame(&text, 1), passes_per_frame(&text, 2)), (3, 4));
        let lp = for_libplacebo(&text, 3).unwrap();
        assert!(!lp.contains("//!PARAM PTS"));
        assert_eq!(lp.matches("#define PTS (float((frame - 1) / 3) / FPS)\n#define SRC_W ").count(), 3);
        // Still a file libplacebo's parser takes, its other parameters intact
        let params = crate::user_shader::param_values(&lp).expect("parses");
        assert!(params.iter().any(|(n, _)| n == "gyroflow_time_offset") && !params.iter().any(|(n, _)| n == "PTS"));
        assert!(for_libplacebo("no param", 3).is_err());
    }

    #[test]
    fn moments_differ_only_in_a_parameter() {
        // Two moments of one clip, and of clips of two frame rates: the same code (mpv's pipeline cache hits), only the
        // parameters' values differ
        let t = Table { width: 4, height: 1, data: vec![0.0; 16], block: 4, cols: 1, per_frame: 2 };
        let (a, b) = (fill_head(&t, "", "PASSES", 2.909, 29.97002997), fill_head(&t, "", "PASSES", 38.887, 25.0));
        let diff: Vec<(&str, &str)> = a.lines().zip(b.lines()).filter(|(x, y)| x != y).collect();
        assert_eq!(diff, vec![("2.909000", "38.887000"), ("29.970029970", "25.000000000")]);
        assert!(a.contains("//!PARAM gyroflow_time_offset\n//!TYPE DYNAMIC float\n2.909000\n"));
        assert!(a.contains("//!PARAM gyroflow_fps\n//!TYPE DYNAMIC float\n29.970029970\n"));
        for mark in ["@TABLE_W@", "@TABLE_H@", "@TABLE_HEX@", "@TIME_OFFSET@", "@FPS@", "@PASSES@"] { assert!(!a.contains(mark), "{mark} left"); }
        // Every block's data as libplacebo reads it (a comment between blocks broke a PARAM's value once)
        let params = crate::user_shader::param_values(&a).expect("the head parses");
        assert!(params.contains(&("gyroflow_time_offset".to_string(), 2.909)) && params.contains(&("gyroflow_fps".to_string(), 29.97002997)), "{params:?}");
    }

    #[test]
    fn the_camera_is_a_rotation_after_the_rows() {
        // Crop mode's camera (view_rotation): each row's rotation with it is the row's without it times C, C the view
        // rotation in the matrices' axes (y and z turned: i V i^-1), so the shader turns the output ray by C first;
        // the output camera in the world (the sphere trail's) times C too; the zoom is the FOV's
        let Ok(projects) = std::env::var("AFP_GPU_CLIP") else { eprintln!("AFP_GPU_CLIP not set: skipped"); return; };
        let project = projects.split(';').next().unwrap();
        let clip = Clip::load(project, Some(10.0)).unwrap();
        let cam = crate::Camera { yaw: 12.0, pitch: -7.0, roll: 4.0, zoom: 1.25 };
        let turned = Clip { params: cam.apply(&clip.params), size: clip.size, output_size: clip.output_size, fps: clip.fps, frame_count: clip.frame_count, frame_offset_us: clip.frame_offset_us };
        let c = camera_quat(&cam);
        let q = |m: &[f32; 16]| {
            let mat = Matrix3::new(m[0] as f64, m[1] as f64, m[2] as f64, m[3] as f64, m[4] as f64, m[5] as f64, m[6] as f64, m[7] as f64, m[8] as f64);
            UnitQuaternion::from_rotation_matrix(&Rotation3::from_matrix_unchecked(mat))
        };
        for f in [0usize, clip.frame_count / 2] {
            let (a, b) = (clip.transform(f, clip.output_size), turned.transform(f, turned.output_size));
            assert!((b.kernel_params.fov / a.kernel_params.fov - 1.25).abs() < 1e-4, "fov {} -> {}", a.kernel_params.fov, b.kernel_params.fov);
            for r in [0usize, a.matrices.len() / 2, a.matrices.len() - 1] {
                let err = (q(&a.matrices[r]) * c).angle_to(&q(&b.matrices[r])).to_degrees();
                assert!(err < 0.001, "frame {f} row {r}: {err}°");
            }
            let ts = (f as f64 * 1e6 / clip.fps) as i64 + clip.frame_offset_us;
            let w = |p: &ComputeParams| { let m: Matrix3<f64> = nalgebra::convert(crate::sphere::View::at(p, ts).rotation()); UnitQuaternion::from_rotation_matrix(&Rotation3::from_matrix_unchecked(m)) };
            let err = (w(&clip.params) * c).angle_to(&w(&turned.params)).to_degrees();
            assert!(err < 0.001, "frame {f}: the world's {err}°");
        }
    }

    // Under water with the water's distortion taken out (gyroflow-core's water_out, warp.glsl's WATER_OUT;
    // docs/design/lens-as-recorded.md): a synthetic clip, an equidistant lens and a still camera with a refraction of
    // 1.33, the lens as recorded (0 %) and halfway, with the water in and out. The shader's source coordinate against
    // Stabilization::undistort_coord at every pixel. No clip needed: it runs wherever there's a GPU
    #[test]
    fn the_shader_takes_the_water_out_as_gyroflow_does() {
        use std::collections::BTreeMap;
        let g = gpu();
        let (size, f) = ((1920usize, 1080usize), 1100.0f64);
        let stab = gyroflow_core::StabilizationManager::default();
        stab.init_from_video_data(10_000.0, 30.0, 300, size);
        stab.set_output_size(size.0, size.1);
        stab.load_lens_profile(&serde_json::json!({
            "name": "test", "calibrated_by": "test", "camera_brand": "test", "camera_model": "test",
            "calib_dimension": { "w": size.0, "h": size.1 }, "orig_dimension": { "w": size.0, "h": size.1 },
            "fps": 30.0, "calibrator_version": "---",
            "fisheye_params": { "camera_matrix": [[f, 0.0, 960.0], [0.0, f, 540.0], [0.0, 0.0, 1.0]], "distortion_coeffs": [1e-6, 0.0, 0.0, 0.0] }
        }).to_string()).unwrap();
        {
            let mut gyro = stab.gyro.write();
            gyro.duration_ms = 10_000.0;
            let still: BTreeMap<i64, nalgebra::UnitQuaternion<f64>> = (0..=10_000).map(|ms| (ms * 1000, nalgebra::UnitQuaternion::identity())).collect();
            gyro.quaternions = std::sync::Arc::new(still.clone());
            gyro.smoothed_quaternions = std::sync::Arc::new(still);
        }
        stab.set_light_refraction_coefficient(1.33);
        let base = Options { mode: Mode::Exact, grid_step: 16, grid_linear: false, chroma_bilinear: false, chromatic: false, chromatic_fast: false, edge_fill: None, sphere: false, time_offset: 0.0, denoise: false, knots: 33, interp: 2, shrink: false, range: None };
        for (amount, water_out) in [(0.0, false), (0.0, true), (0.5, true)] {
            stab.set_lens_correction_amount(amount);
            stab.set_water_out(water_out);
            stab.recompute_blocking();
            let clip = Clip { params: ComputeParams::from_manager(&stab), size, output_size: size, fps: 30.0, frame_count: 300, frame_offset_us: 0 };
            assert!(lens_blend(&clip));
            for (label, opts) in [("exact", base), ("grid 16", Options { mode: Mode::Grid, ..base })] {
                let table = Table::build(&clip, &opts).unwrap();
                let (grid, fs) = match opts.mode {
                    Mode::Exact => (None, glsl(&clip, &opts, &table, "exact", true)),
                    _ => (Some(glsl(&clip, &opts, &table, "grid", true)), glsl(&clip, &opts, &table, "sample", true)),
                };
                assert_eq!(fs.contains(&format!("#define WATER_OUT {}", water_out as i32)) || grid.as_deref().is_some_and(|g| g.contains(&format!("#define WATER_OUT {}", water_out as i32))), true);
                let uv = render_uv(&g, grid.as_deref(), &fs, &table, size, size, 5.0, None);
                let tr = clip.transform(150, size);
                let kp = &tr.kernel_params;
                let out_c = Vector2::new(kp.output_width as f32 / 2.0, kp.output_height as f32 / 2.0);
                let fo = gyroflow_core::stabilization::projection::output_focal(kp);
                let out_f = Vector2::new(fo.0, fo.1);
                let (mut worst, mut n, mut mismatched) = (0f32, 0usize, 0usize);
                for y in 0..size.1 {
                    for x in 0..size.0 {
                        let s = uv[y * size.0 + x];
                        let c = Stabilization::undistort_coord(Vector2::new(x as f32, y as f32), kp, &tr.matrices, &clip.params.distortion_model, None, &[], &out_c, &out_f);
                        let inside = |p: Vector2<f32>| p.x >= 0.0 && p.y >= 0.0 && p.x <= size.0 as f32 - 1.0 && p.y <= size.1 as f32 - 1.0;
                        if let Some(c) = c.filter(|c| inside(*c)) {
                            if s[0] < -1000.0 { mismatched += 1; continue; }
                            worst = worst.max((Vector2::new(s[0], s[1]) - c).norm());
                            n += 1;
                        }
                    }
                }
                eprintln!("amount {amount}, water out {water_out}, {label}: {n} pixels, worst {worst:.4} px, {mismatched} the shader left out");
                assert!(n > size.0 * size.1 / 4, "amount {amount}, water out {water_out}, {label}: too few pixels compared ({n})");
                assert!(worst < 0.1, "amount {amount}, water out {water_out}, {label}: the shader is {worst} px off Gyroflow");
                assert!(mismatched < size.0, "amount {amount}, water out {water_out}, {label}: {mismatched} pixels the shader left out");
            }
        }
    }

    #[test]
    fn the_shader_maps_pixels_as_gyroflow_does() {
        let Ok(projects) = std::env::var("AFP_GPU_CLIP") else { eprintln!("AFP_GPU_CLIP not set: skipped"); return; };
        let g = gpu();
        // Clips separated by ';' (a project, or a video with its own motion data)
        for project in projects.split(';') {
        let clip = Clip::load(project, Some(10.0)).unwrap();
        eprintln!("{project}: lens {}{}", clip.params.distortion_model.id(), clip.params.digital_lens.as_ref().map(|d| format!(" + {}", d.id())).unwrap_or_default());
        assert_eq!(unsupported(&clip), None);
        // The player's shader with the sphere: its four passes ahead of the warp's, in order, the buffer declared once
        let po = Options::player(2, false, Some(0.02), true, false, 0.0);
        let text = passes(&clip, &po, &Table::build(&clip, &Options { range: Some((0, 0)), ..po }).unwrap(), None);
        let at = |d: &str| text.find(&format!("//!DESC {d}\n")).unwrap_or_else(|| panic!("no pass {d}"));
        assert!(at("gyroflow sphere edges") < at("gyroflow sphere sectors") && at("gyroflow sphere sectors") < at("gyroflow sphere")
            && at("gyroflow sphere") < at("gyroflow sphere beyond") && at("gyroflow sphere beyond") < at("gyroflow warp"), "the sphere's passes out of order");
        assert!(at("gyroflow fill blur") < at("gyroflow sphere edges"), "the sphere continues the fill: after its passes");
        assert_eq!((text.matches("//!BUFFER GYROFLOW_EDGES").count(), text.matches("//!TEXTURE GYROFLOW_SPHERE\n").count(),
            text.matches("//!TEXTURE GYROFLOW_SPHERE_SLOW\n").count()), (1, 1, 1));
        let out = (1920usize, 1080usize);
        let n = clip.frame_count;
        let mut frames: Vec<usize> = [0usize, 600, 1049, 1181, n / 2, n - 1].into_iter().filter(|f| *f < n).collect();
        frames.dedup();
        let fast = if n > 1049 { 1049 } else { n / 2 };
        let base = Options { mode: Mode::Exact, grid_step: 16, grid_linear: false, chroma_bilinear: false, chromatic: false, chromatic_fast: false, edge_fill: None, sphere: false, time_offset: 0.0, denoise: false, knots: 33, interp: 2, shrink: false, range: None };
        // (label, options, every frame or only the fastest)
        let cam = crate::Camera { yaw: 12.0, pitch: -7.0, roll: 4.0, zoom: 1.25 };
        let turned = Clip { params: cam.apply(&clip.params), size: clip.size, output_size: clip.output_size, fps: clip.fps, frame_count: clip.frame_count, frame_offset_us: clip.frame_offset_us };
        let cases = [
            ("exact, 33 knots", base, true),
            ("exact, every row", Options { knots: 0, range: Some((fast, fast)), ..base }, false),
            ("grid 16, 33 knots", Options { mode: Mode::Grid, ..base }, true),
            ("grid 32, 33 knots", Options { mode: Mode::Grid, grid_step: 32, ..base }, false),
            ("grid 8 bilinear, 33 knots", Options { mode: Mode::Grid, grid_step: 8, grid_linear: true, ..base }, false),
        ];
        // Crop mode's camera, as shader parameters on the table without it, against Gyroflow with it
        let with_camera = [("exact, 33 knots, a camera", base), ("grid 8 bilinear, 33 knots, a camera", Options { mode: Mode::Grid, grid_step: 8, grid_linear: true, ..base })];
        let cases = cases.into_iter().map(|(l, o, a)| (l, o, a, false)).chain(with_camera.into_iter().map(|(l, o)| (l, o, false, true)));
        for (label, opts, all, camera) in cases {
            // The full rows only for the frames compared: the whole clip would be 5 M texels
            let table = Table::build(&clip, &opts).unwrap();
            let reference = if camera { &turned } else { &clip };
            let (grid, fs) = match opts.mode {
                Mode::Exact => (None, glsl(&clip, &opts, &table, "exact", true)),
                _ => (Some(glsl(&clip, &opts, &table, "grid", true)), glsl(&clip, &opts, &table, "sample", true)),
            };
            for &frame in &frames {
                if !all && frame != fast { continue; }
                let pts = (frame as f64 / clip.fps) as f32;
                let uv = render_uv(&g, grid.as_deref(), &fs, &table, clip.size, out, pts, camera.then_some(&cam));
                // Gyroflow at the same pixels, into a buffer of the output's size (the filter's dst)
                let tr = reference.transform(frame, out);
                let kp = &tr.kernel_params;
                let out_c = Vector2::new(kp.output_width as f32 / 2.0, kp.output_height as f32 / 2.0);
                let f = gyroflow_core::stabilization::projection::output_focal(kp);
                let out_f = Vector2::new(f.0, f.1);
                let (mut worst, mut sum, mut n, mut mismatched) = (0f32, 0f64, 0usize, 0usize);
                for y in 0..out.1 {
                    for x in 0..out.0 {
                        let s = uv[y * out.0 + x];
                        let c = Stabilization::undistort_coord(Vector2::new(x as f32, y as f32), kp, &tr.matrices, &clip.params.distortion_model, clip.params.digital_lens.as_ref(), &[], &out_c, &out_f);
                        let inside = |p: Vector2<f32>| p.x >= 0.0 && p.y >= 0.0 && p.x <= clip.size.0 as f32 - 1.0 && p.y <= clip.size.1 as f32 - 1.0;
                        if let Some(c) = c.filter(|c| inside(*c)) {
                            if s[0] < -1000.0 { mismatched += 1; continue; }
                            let e = (Vector2::new(s[0], s[1]) - c).norm();
                            worst = worst.max(e);
                            sum += e as f64;
                            n += 1;
                        }
                    }
                }
                eprintln!("frame {frame}, {label}: {n} pixels, worst {worst:.4} px, mean {:.5} px, {mismatched} the shader left out", sum / n.max(1) as f64);
                // Zoomed out (the camera's 1.25) on a lens left as recorded, less than half of the output is the frame
                assert!(n > out.0 * out.1 / if camera && lens_blend(&clip) { 4 } else { 2 }, "frame {frame}: too few pixels compared");
                // The bilinear grid with a camera zoomed out (wider than the clip, more of the lens's curve): up to 0.2 px
                // A lens correction below 100 % (the lens's own curve, LENS_BLEND) bends the map more between grid points: the
                // 32 px grid (not the player's) up to 0.15 px there
                let bound = if (camera && opts.grid_linear) || (lens_blend(&clip) && opts.mode != Mode::Exact && opts.grid_step >= 32) { 0.25 } else { 0.1 };
                assert!(worst < bound, "frame {frame}, {label}: the shader is {worst} px off Gyroflow");
                assert!(mismatched < out.0, "frame {frame}: {mismatched} pixels the shader left out");
            }
        }
        // Every interpolation compiles in every pass (the picture, not the coordinates)
        let table = Table::build(&clip, &Options { range: Some((0, 0)), ..base }).unwrap();
        for interp in 0..6 {
            for shrink in [false, true] {
                for (mode, name, chromatic, fill, plane) in [(Mode::Exact, "exact", false, None, ""), (Mode::Grid, "sample", false, None, ""), (Mode::Grid, "grid", false, None, ""),
                    (Mode::Exact, "exact", true, Some(0.02), ""), (Mode::Grid, "sample", true, Some(0.02), ""), (Mode::Grid, "grid", true, Some(0.02), ""),
                    (Mode::Planes, "sample", false, Some(0.02), "#define PLANE_LUMA\n"),
                    (Mode::Grid, "sample", true, Some(0.019), "SPHERE"), (Mode::Grid, "sphere_edges", true, Some(0.019), "SPHERE"),
                    (Mode::Grid, "sphere_sectors", true, Some(0.019), "SPHERE"), (Mode::Grid, "sphere_write", true, Some(0.019), "SPHERE"),
                    (Mode::Grid, "sphere_write", false, Some(0.019), "SPHERE"), (Mode::Grid, "sphere_beyond", true, Some(0.019), "SPHERE"), (Mode::Planes, "sample", false, Some(0.02), "#define PLANE_CHROMA\n#define PLANE_OFFSET vec2(0.25, 0.0)\n"),
                    (Mode::Grid, "fill_lo", true, Some(0.02), ""), (Mode::Planes, "fill_lo", false, Some(0.02), "#define PLANE_CHROMA\n#define PLANE_OFFSET vec2(0.25, 0.0)\n"),
                    (Mode::Exact, "fill_lo", false, Some(0.02), ""), (Mode::Grid, "fill_pull", false, Some(0.02), ""), (Mode::Grid, "fill_push", false, Some(0.02), ""),
                    (Mode::Grid, "fill_blur", false, Some(0.02), "")] {
                    let opts = Options { mode, interp, shrink, chromatic, edge_fill: fill, sphere: plane == "SPHERE", grid_linear: interp % 2 == 0, ..base };
                    let plane = if plane == "SPHERE" { "" } else { plane };
                    let src = glsl(&clip, &opts, &table, name, false).replacen("#version 450\n", &format!("#version 450\n{plane}"), 1);
                    let scope = g.device.push_error_scope(wgpu::ErrorFilter::Validation);
                    module(&g, &src, if name == "grid" || name.starts_with("sphere_") { wgpu::naga::ShaderStage::Compute } else { wgpu::naga::ShaderStage::Fragment });
                    let err = pollster::block_on(scope.pop());
                    assert!(err.is_none(), "INTERP {interp}, SHRINK {shrink}, pass {name}: {err:?}");
                }
            }
        }
        }
    }
}
