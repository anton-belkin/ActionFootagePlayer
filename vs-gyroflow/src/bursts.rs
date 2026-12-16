// SPDX-License-Identifier: GPL-3.0-or-later
//
// Frames of a clip decoded in short runs, quickly: each keyframe and the few frames after it, or the whole of a small
// file (a camera's low-resolution copy), gray and small, for a scan of the clip's motion (stretches.rs).
//
// ffmpeg can't seek a camera's MP4 many times in one process (its concat demuxer loses DJI's tracks: "timescale not
// set"), and a process for each keyframe costs about half a second to start. So the MP4's own sample tables are read
// here (cut.rs's boxes), and only the runs' samples are sent to one ffmpeg as an elementary stream (Annex B, the
// parameter sets before each run): it decodes nothing else. Measured on an Osmo Action 6 clip of 4:31 (4K 60p HEVC
// 10-bit, a keyframe a second, 2026-12-16): each keyframe and 4 frames after it, 480 px wide, 8.5 s with VideoToolbox
// (80 s on the CPU: always the hardware for HEVC); its LRF (720p H.264) the same way 1.7 s, every frame of it 8.4 s.
//
// The frames come out of the decoder in display order, one for each sample sent: their times are the samples' own.
// A run is cut in decode order, so with B-frames each frame sent is decodable; a frame before its run's keyframe in
// display order (a leading picture, which may lean on the run before) isn't sent.

use std::fs::File;
use std::io::{ Read, Seek, SeekFrom, Write };
use std::path::Path;
use std::process::{ Command, Stdio };
use crate::cut::{ be32, be64, full, read_moov, timescale_of, Node };

/// A sample of the video track: where it is in the file, when it's shown (ms of the clip), and whether it's a keyframe
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Sample { pub off: u64, pub size: u32, pub ms: f64, pub key: bool }

/// The video track of an MP4, as it's coded
#[derive(Clone, Debug)]
pub struct Coded {
    /// "hevc" or "h264", as ffmpeg names the elementary stream
    pub codec: &'static str,
    pub size: (u32, u32),
    /// Bytes of each NAL unit's length in a sample, and the parameter sets (VPS, SPS, PPS) from its configuration
    nal_len: usize,
    params: Vec<Vec<u8>>,
    /// In decode order
    pub samples: Vec<Sample>,
}

impl Coded {
    /// The samples that are keyframes, in decode order
    pub fn keys(&self) -> Vec<usize> { (0..self.samples.len()).filter(|i| self.samples[*i].key).collect() }

    /// The frame rate, from the samples' times
    pub fn fps(&self) -> f64 {
        let (n, a, b) = (self.samples.len(), self.samples.first().map(|s| s.ms), self.samples.iter().map(|s| s.ms).reduce(f64::max));
        match (a, b) { (Some(a), Some(b)) if n > 1 && b > a => (n - 1) as f64 * 1000.0 / (b - a), _ => 0.0 }
    }
}

/// The NAL units of a sample with start codes in front, as an elementary stream has them
fn annex_b(sample: &[u8], nal_len: usize, out: &mut Vec<u8>) {
    let mut at = 0;
    while at + nal_len <= sample.len() {
        let len = sample[at..at + nal_len].iter().fold(0usize, |n, b| (n << 8) | *b as usize);
        at += nal_len;
        let end = (at + len).min(sample.len());
        out.extend_from_slice(&[0, 0, 0, 1]);
        out.extend_from_slice(&sample[at..end]);
        at = end;
    }
}

/// The parameter sets and NAL length of an hvcC or avcC box's body
fn configuration(codec: &str, c: &[u8]) -> Result<(usize, Vec<Vec<u8>>), String> {
    let mut params = Vec::new();
    let get = |at: usize, n: usize| c.get(at..at + n).ok_or_else(|| format!("a broken {codec} configuration"));
    let u16_at = |at: usize| -> Result<usize, String> { let b = get(at, 2)?; Ok(((b[0] as usize) << 8) | b[1] as usize) };
    if codec == "hevc" {
        let nal_len = (get(21, 1)?[0] & 3) as usize + 1;
        let arrays = get(22, 1)?[0] as usize;
        let mut at = 23;
        for _ in 0..arrays {
            let count = u16_at(at + 1)?;
            at += 3;
            for _ in 0..count {
                let len = u16_at(at)?;
                params.push(get(at + 2, len)?.to_vec());
                at += 2 + len;
            }
        }
        Ok((nal_len, params))
    } else {
        let nal_len = (get(4, 1)?[0] & 3) as usize + 1;
        let mut at = 5;
        for mask in [31u8, 255] {
            let count = (get(at, 1)?[0] & mask) as usize;
            at += 1;
            for _ in 0..count {
                let len = u16_at(at)?;
                params.push(get(at + 2, len)?.to_vec());
                at += 2 + len;
            }
        }
        Ok((nal_len, params))
    }
}

fn read_trak(trak: &Node) -> Result<Option<Coded>, String> {
    let Some(mdia) = trak.child(b"mdia") else { return Ok(None) };
    let Some(hdlr) = mdia.child(b"hdlr") else { return Ok(None) };
    if hdlr.body.get(8..12) != Some(b"vide".as_slice()) { return Ok(None); }
    let timescale = timescale_of(&mdia.child(b"mdhd").ok_or("a track without mdhd")?.body) as f64;
    let stbl = trak.path(&[b"mdia", b"minf", b"stbl"]).ok_or("a track without sample tables")?;
    let stsd = &stbl.child(b"stsd").ok_or("no stsd")?.body;
    if stsd.len() < 16 + 78 { return Ok(None); }
    let entry_size = be32(stsd, 8) as usize;
    let codec = match &stsd[12..16] { b"hvc1" | b"hev1" => "hevc", b"avc1" | b"avc3" => "h264", _ => return Ok(None) };
    let entry = stsd.get(8..8 + entry_size).ok_or("a broken stsd")?;
    let size = (u16::from_be_bytes([entry[32], entry[33]]) as u32, u16::from_be_bytes([entry[34], entry[35]]) as u32);
    // The configuration among the entry's boxes, after its 78 bytes of fields
    let mut at = 8 + 78;
    let mut config = None;
    while at + 8 <= entry.len() {
        let len = be32(entry, at) as usize;
        if len < 8 || at + len > entry.len() { break; }
        if &entry[at + 4..at + 8] == if codec == "hevc" { b"hvcC" } else { b"avcC" } { config = Some(&entry[at + 8..at + len]); }
        at += len;
    }
    let (nal_len, params) = configuration(codec, config.ok_or_else(|| format!("no {codec} configuration"))?)?;

    let p = &stbl.child(b"stts").ok_or("no stts")?.body;
    let mut dts = Vec::new();
    let mut t = 0u64;
    for i in 0..be32(p, 4) as usize {
        let (n, d) = (be32(p, 8 + 8 * i), be32(p, 12 + 8 * i));
        for _ in 0..n { dts.push(t); t += d as u64; }
    }
    let p = &stbl.child(b"stsz").ok_or("no stsz")?.body;
    let (fixed, n) = (be32(p, 4), be32(p, 8) as usize);
    let sizes: Vec<u32> = if fixed != 0 { vec![fixed; n] } else { (0..n).map(|i| be32(p, 12 + 4 * i)).collect() };
    let chunks: Vec<u64> = if let Some(c) = stbl.child(b"stco") {
        (0..be32(&c.body, 4) as usize).map(|i| be32(&c.body, 8 + 4 * i) as u64).collect()
    } else {
        let c = stbl.child(b"co64").ok_or("no chunk offsets")?;
        (0..be32(&c.body, 4) as usize).map(|i| be64(&c.body, 8 + 8 * i)).collect()
    };
    let p = &stbl.child(b"stsc").ok_or("no stsc")?.body;
    let entries: Vec<(u32, u32)> = (0..be32(p, 4) as usize).map(|i| (be32(p, 8 + 12 * i), be32(p, 12 + 12 * i))).collect();
    let mut offs = Vec::with_capacity(n);
    for (e, &(first, per)) in entries.iter().enumerate() {
        let last = entries.get(e + 1).map(|x| x.0 - 1).unwrap_or(chunks.len() as u32);
        for ch in first..=last {
            let mut off = *chunks.get((ch as usize).wrapping_sub(1)).ok_or("a chunk past the offsets")?;
            for _ in 0..per {
                if offs.len() == n { break; }
                offs.push(off);
                off += sizes[offs.len() - 1] as u64;
            }
        }
    }
    if dts.len() != n || offs.len() != n { return Err("sample tables that don't add up".into()); }
    // Composition offsets (B-frames): signed in version 1, and read so in version 0 too, as ffmpeg does
    let mut ctts = vec![0i64; n];
    if let Some(c) = stbl.child(b"ctts") {
        let mut i = 0;
        for e in 0..be32(&c.body, 4) as usize {
            let (count, off) = (be32(&c.body, 8 + 8 * e), be32(&c.body, 12 + 8 * e) as i32 as i64);
            for _ in 0..count { if i < n { ctts[i] = off; i += 1; } }
        }
    }
    let sync: Option<std::collections::HashSet<u32>> = stbl.child(b"stss").map(|s| (0..be32(&s.body, 4) as usize).map(|i| be32(&s.body, 8 + 4 * i) - 1).collect());
    // The edit list's start: the clip's time 0
    let mut media_time = 0i64;
    if let Some(el) = trak.path(&[b"edts", b"elst"]) {
        let (v, p) = full(&el.body);
        if be32(p, 0) >= 1 { media_time = if v == 1 { be64(p, 12) as i64 } else { be32(p, 8) as i32 as i64 }; }
        if media_time < 0 { media_time = 0; }
    }
    let samples = (0..n).map(|i| Sample {
        off: offs[i], size: sizes[i], key: sync.as_ref().is_none_or(|s| s.contains(&(i as u32))),
        ms: (dts[i] as i64 + ctts[i] - media_time) as f64 * 1000.0 / timescale,
    }).collect();
    Ok(Some(Coded { codec, size, nal_len, params, samples }))
}

/// The video track of an MP4 or MOV (H.264 or HEVC; the one with the most samples)
pub fn coded(path: &Path) -> Result<Coded, String> {
    let mut f = File::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let (_, moov) = read_moov(&mut f)?;
    let mut best: Option<Coded> = None;
    for trak in moov.children().iter().filter(|k| &k.kind == b"trak") {
        if let Some(c) = read_trak(trak)? {
            if best.as_ref().is_none_or(|b| c.samples.len() > b.samples.len()) { best = Some(c); }
        }
    }
    best.ok_or_else(|| "no H.264/HEVC video track".into())
}

/// A run of samples decoded: `first` in decode order and the `count` after it
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Run { pub first: usize, pub count: usize }

/// Each keyframe and the `after` samples after it (in decode order), as runs; `every`: one keyframe in so many
pub fn key_runs(c: &Coded, after: usize, every: usize) -> Vec<Run> {
    c.keys().into_iter().step_by(every.max(1)).map(|k| Run { first: k, count: (after + 1).min(c.samples.len() - k) }).collect()
}

/// The samples of a run that are sent: those not shown before its keyframe (leading pictures), in decode order
fn sent(c: &Coded, r: &Run) -> Vec<usize> {
    let key_ms = c.samples[r.first].ms;
    (r.first..r.first + r.count).filter(|i| *i == r.first || c.samples[*i].ms > key_ms).collect()
}

/// Decodes the runs of the clip at `path` (its sample tables `c`), each frame `width` px wide (the height to scale,
/// even), gray. `frame(run, ms, pixels)` gets each in display order within its run; false stops. `hardware`: decoded
/// with the computer's video decoder (VideoToolbox on a Mac), for large frames. The frames' size
pub fn decode(path: &Path, c: &Coded, runs: &[Run], width: u32, hardware: bool, frame: &mut dyn FnMut(usize, f64, &[u8]) -> bool) -> Result<(u32, u32), String> {
    let w = width.min(c.size.0).max(16) & !1;
    let h = ((c.size.1 as f64 * w as f64 / c.size.0.max(1) as f64 / 2.0).round() as u32 * 2).max(2);
    // What comes out, in order: each run's samples by their time
    let mut expected: Vec<(usize, f64)> = Vec::new();
    let plan: Vec<Vec<usize>> = runs.iter().map(|r| sent(c, r)).collect();
    for (i, s) in plan.iter().enumerate() {
        let mut t: Vec<f64> = s.iter().map(|k| c.samples[*k].ms).collect();
        t.sort_by(f64::total_cmp);
        expected.extend(t.into_iter().map(|t| (i, t)));
    }
    let mut cmd = Command::new(crate::tools::tool("ffmpeg"));
    cmd.args(["-nostdin", "-v", "error"]);
    if hardware { cmd.args(["-hwaccel", if cfg!(target_os = "macos") { "videotoolbox" } else { "auto" }]); }
    cmd.args(["-f", c.codec, "-i", "-", "-vf", &format!("scale={w}:{h}:flags=area"), "-fps_mode", "passthrough", "-pix_fmt", "gray", "-f", "rawvideo", "-"])
        .stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
    #[cfg(windows)]
    { use std::os::windows::process::CommandExt; cmd.creation_flags(0x0800_0000); }
    let mut ff = cmd.spawn().map_err(|e| format!("ffmpeg: {e}"))?;
    let mut stdin = ff.stdin.take().ok_or("ffmpeg: no input")?;
    let mut out = ff.stdout.take().ok_or("ffmpeg: no output")?;
    let mut file = File::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let (samples, params, nal_len) = (c.samples.clone(), c.params.clone(), c.nal_len);
    let stop = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let stopped = stop.clone();
    // The samples go in from a thread of their own while the frames come out here
    let writer = std::thread::spawn(move || -> Result<(), String> {
        let mut buf = Vec::new();
        let mut es = Vec::new();
        for run in plan {
            es.clear();
            for p in &params { es.extend_from_slice(&[0, 0, 0, 1]); es.extend_from_slice(p); }
            for k in run {
                if stopped.load(std::sync::atomic::Ordering::Relaxed) { return Ok(()); }
                let s = samples[k];
                buf.resize(s.size as usize, 0);
                file.seek(SeekFrom::Start(s.off)).and_then(|_| file.read_exact(&mut buf)).map_err(|e| format!("the clip: {e}"))?;
                annex_b(&buf, nal_len, &mut es);
            }
            // A closed pipe: ffmpeg has stopped, and says why itself
            if stdin.write_all(&es).is_err() { return Ok(()); }
        }
        Ok(())
    });
    let mut pixels = vec![0u8; (w * h) as usize];
    let mut n = 0;
    let mut cut_short = false;
    while out.read_exact(&mut pixels).is_ok() {
        let Some(&(run, ms)) = expected.get(n) else { n += 1; continue };
        n += 1;
        if !frame(run, ms, &pixels) { cut_short = true; break; }
    }
    stop.store(true, std::sync::atomic::Ordering::Relaxed);
    drop(out);
    let _ = ff.kill();
    let _ = ff.wait();
    writer.join().map_err(|_| "the clip's reader failed")??;
    if !cut_short && n != expected.len() { return Err(format!("{n} frames decoded of {} sent", expected.len())); }
    Ok((w, h))
}

#[cfg(test)]
mod tests {
    #[test]
    fn nal_units_get_start_codes() {
        let mut out = Vec::new();
        super::annex_b(&[0, 0, 0, 2, 0x40, 0x01, 0, 0, 0, 1, 0x26], 4, &mut out);
        assert_eq!(out, vec![0, 0, 0, 1, 0x40, 0x01, 0, 0, 0, 1, 0x26]);
    }

    #[test]
    fn an_avcc_gives_its_parameter_sets() {
        // version 1, profile, compat, level, 0xFF (4-byte lengths), 1 SPS of 3 bytes, 1 PPS of 2 bytes
        let c = [1, 100, 0, 40, 0xFF, 0xE1, 0, 3, 0x67, 1, 2, 1, 0, 2, 0x68, 9];
        let (len, params) = super::configuration("h264", &c).unwrap();
        assert_eq!(len, 4);
        assert_eq!(params, vec![vec![0x67, 1, 2], vec![0x68, 9]]);
    }

    /// A file ffmpeg makes (H.264 with B-frames, a keyframe every 30 frames): each keyframe and 3 frames after it,
    /// decoded at their own times. Skipped without ffmpeg
    #[test]
    fn key_runs_decode_at_their_times() {
        let dir = std::env::temp_dir().join(format!("afp-bursts-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let clip = dir.join("clip.mp4");
        let made = std::process::Command::new(crate::tools::tool("ffmpeg")).args(["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=30:duration=4",
            "-c:v", "libx264", "-g", "30", "-bf", "2", "-pix_fmt", "yuv420p"]).arg(&clip).status();
        if !made.is_ok_and(|s| s.success()) { eprintln!("no ffmpeg with libx264: skipped"); return; }
        let c = super::coded(&clip).unwrap();
        assert_eq!((c.codec, c.size, c.samples.len()), ("h264", (320, 240), 120));
        assert!((c.fps() - 30.0).abs() < 0.1, "{}", c.fps());
        let runs = super::key_runs(&c, 3, 1);
        assert_eq!(runs.len(), 4);
        let mut got = Vec::new();
        let size = super::decode(&clip, &c, &runs, 160, false, &mut |run, ms, px| { got.push((run, (ms / (1000.0 / 30.0)).round() as i64, px.len())); true }).unwrap();
        assert_eq!(size, (160, 120));
        assert!(got.iter().all(|g| g.2 == 160 * 120));
        // Each run starts at its keyframe, in display order, its frames after it
        for r in 0..4 {
            let frames: Vec<i64> = got.iter().filter(|g| g.0 == r).map(|g| g.1).collect();
            assert_eq!(frames.first(), Some(&(30 * r as i64)), "{got:?}");
            assert!(frames.windows(2).all(|w| w[1] > w[0]), "{got:?}");
        }
        let _ = std::fs::remove_dir_all(&dir);
    }
}
