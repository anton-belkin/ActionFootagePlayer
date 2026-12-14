// SPDX-License-Identifier: GPL-3.0-or-later
//
// The camera and lens a file says it was made with, from the tags any camera or phone writes, for cameras Gyroflow's
// telemetry-parser doesn't read (an iPhone's clips: "Unsupported file format", so no camera, no lens, no filter).
// Both apps take it from here: the player through gyroflow-probe (--lens, the plain answer's "camera"), the Library
// through gyroflow-probe --library, and a photo saved from a clip in its Exif (gyroflow-export's photo.rs).
//
// Read, in this order (the first that says wins, field by field):
// - QuickTime's mdta keys (`keys` + `ilst` in a `meta` box), in the video track (`trak/meta`), the movie (`moov/meta`)
//   and its user data (`moov/udta/meta`): an iPhone's `com.apple.quicktime.make`, `.model`, `.software`,
//   `.camera.lens_model` ("iPhone 14 Pro back camera 6.86mm f/1.78"), `.camera.focal_length.35mm_equivalent` (24),
//   `.camera.identifier` ("Back", "Front": iOS 7's, where there's no lens model) and
//   `.camera.framereadouttimeinmicroseconds` (the rolling shutter's readout: an iPhone 5s writes 24056); an Android
//   phone's `com.android.manufacturer`, `.model`, `.version`. Values of any type: text, integers, floats;
// - QuickTime's user data texts `moov/udta/©mak`, `©mod`, `©swr` (an iPhone's, a drone's, many cameras');
// - Exif in a JPEG (APP1) or a HEIC/HEIF (its `Exif` item): Make, Model, Software, LensModel, FocalLengthIn35mmFilm.
// A camera maker's own tags (GoPro's GPMF, DJI's protobuf, Insta360's trailer) are telemetry-parser's and geotag.rs's.
//
// A phone's lens, which of its cameras recorded it (`lens`: "wide", "ultra wide", "telephoto", "front"): "front" in its
// lens model or identifier; else its 35 mm equivalent focal length (under 20 mm the ultra wide, under 35 the wide (the
// main camera), else a telephoto); else a phone with one camera at the back (an iPhone up to the 6s) saying "Back".
// Not said otherwise: a 1080p iPhone 14 Pro clip may carry no lens model at all.

use std::io::{ Read, Seek, SeekFrom };
use std::path::Path;

/// What a file says of the camera and lens it was made with
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize)]
pub struct CameraMeta {
    /// "Apple", "samsung", "DJI"
    pub make: String,
    /// "iPhone 14 Pro"
    pub model: String,
    /// The camera's firmware or the phone's system ("26.1")
    #[serde(skip_serializing_if = "String::is_empty")]
    pub software: String,
    /// The lens as the file names it ("iPhone 14 Pro back camera 6.86mm f/1.78"), "" when it doesn't
    #[serde(skip_serializing_if = "String::is_empty")]
    pub lens_model: String,
    /// Which of a phone's cameras: "wide", "ultra wide", "telephoto", "front"; None when it isn't a phone or not said
    pub lens: Option<String>,
    /// The lens's focal length as on 35 mm film (mm)
    pub focal_35mm: Option<f64>,
    /// The rolling shutter's readout as the camera wrote it (ms)
    pub readout_ms: Option<f64>,
    /// Where it was read: "QuickTime keys", "QuickTime user data", "Exif"
    pub from: String,
}

impl CameraMeta {
    /// The camera as the player names it: "Apple iPhone 14 Pro" (the maker before the model, once; a maker written all
    /// lowercase, Android's "samsung", capitalized); "" when the file names no model
    pub fn name(&self) -> String {
        let (make, model) = (self.make.trim(), self.model.trim());
        if model.is_empty() { return String::new(); }
        if make.is_empty() || model.to_lowercase().starts_with(&make.to_lowercase()) { return model.to_string(); }
        let make = if make.chars().all(|c| !c.is_uppercase()) {
            let mut c = make.chars();
            c.next().map(|f| f.to_uppercase().chain(c).collect()).unwrap_or_default()
        } else { make.to_string() };
        format!("{make} {model}")
    }

    /// A phone's: an Apple's, or one whose lens model names a front or back camera (an Android phone is told by its
    /// com.android keys, `phone_lens`)
    pub fn is_phone(&self) -> bool {
        let l = self.lens_model.to_lowercase();
        self.make.eq_ignore_ascii_case("apple") || l.contains("front camera") || l.contains("back camera")
            || l.contains("back dual") || l.contains("back triple")
    }

    /// Its lens as the panel and the Library say it: "front camera", "telephoto camera, 77 mm"; "" when not known
    pub fn lens_label(&self) -> String {
        let Some(kind) = &self.lens else { return String::new() };
        match (kind.as_str(), self.focal_35mm) {
            ("telephoto", Some(f)) => format!("telephoto camera, {} mm", f.round()),
            (k, _) => format!("{k} camera"),
        }
    }
}

/// What the file at `path` says of its camera: None when it names neither a maker nor a model
pub fn read(path: &Path) -> Option<CameraMeta> {
    let mut f = std::fs::File::open(path).ok()?;
    let len = f.metadata().ok()?.len();
    let mut head = [0u8; 12];
    f.read_exact(&mut head).ok()?;
    let meta = if head[..2] == [0xFF, 0xD8] {
        // A JPEG's Exif is in its first segments: the first 256 KiB hold it
        let mut b = vec![0u8; len.min(256 * 1024) as usize];
        f.seek(SeekFrom::Start(0)).ok()?;
        f.read_exact(&mut b).ok()?;
        jpeg_exif(&b).map(|t| exif(&t))?
    } else if &head[4..8] == b"ftyp" {
        let top = top_level(&mut f, len)?;
        let brand = &head[8..12];
        if [b"heic", b"heix", b"mif1", b"msf1", b"avif", b"heim", b"heis"].iter().any(|b| &brand == b) {
            let &(at, size, _) = top.iter().find(|b| &b.2 == b"meta")?;
            let body = read_at(&mut f, at, size, 4 << 20)?;
            let (off, n) = heif_exif_at(&body)?;
            let item = read_at(&mut f, off, n, 1 << 20)?;
            // Its first 4 bytes: where the TIFF header starts after them (past "Exif\0\0")
            let skip = 4 + u32::from_be_bytes(item.get(..4)?.try_into().ok()?) as usize;
            exif(item.get(skip..)?)
        } else {
            let &(at, size, _) = top.iter().find(|b| &b.2 == b"moov")?;
            let moov = read_at(&mut f, at, size, 64 << 20)?;
            from_moov(&moov)
        }
    } else { return None };
    (!meta.make.is_empty() || !meta.model.is_empty()).then_some(meta)
}

fn read_at(f: &mut std::fs::File, at: u64, size: u64, most: u64) -> Option<Vec<u8>> {
    if size > most { return None; }
    let mut b = vec![0u8; size as usize];
    f.seek(SeekFrom::Start(at)).ok()?;
    f.read_exact(&mut b).ok()?;
    Some(b)
}

/// The top-level boxes, by their headers: (start, size, type)
fn top_level(f: &mut std::fs::File, len: u64) -> Option<Vec<(u64, u64, [u8; 4])>> {
    let mut out = Vec::new();
    let mut pos = 0u64;
    while pos + 8 <= len {
        let mut h = [0u8; 16];
        f.seek(SeekFrom::Start(pos)).ok()?;
        f.read_exact(&mut h[..8]).ok()?;
        let mut size = u32::from_be_bytes(h[..4].try_into().ok()?) as u64;
        if size == 1 { f.read_exact(&mut h[8..]).ok()?; size = u64::from_be_bytes(h[8..].try_into().ok()?); }
        else if size == 0 { size = len - pos; }
        if size < 8 || pos + size > len { break; }
        out.push((pos, size, h[4..8].try_into().ok()?));
        pos += size;
    }
    Some(out)
}

// ---- ISO boxes in a buffer ----

#[derive(Clone, Copy)]
struct Bx { body: (usize, usize), kind: [u8; 4] }

fn be(b: &[u8], at: usize, n: usize) -> Option<u64> {
    b.get(at..at + n).map(|s| s.iter().fold(0u64, |a, &x| a << 8 | x as u64))
}

/// The boxes in b[from..to], their bodies' ranges
fn boxes(b: &[u8], from: usize, to: usize) -> Vec<Bx> {
    let mut out = Vec::new();
    let mut at = from;
    while at + 8 <= to {
        let (mut size, mut header) = (be(b, at, 4).unwrap_or(0) as usize, 8);
        if size == 1 { size = be(b, at + 8, 8).unwrap_or(0) as usize; header = 16; } else if size == 0 { size = to - at; }
        if size < header || at + size > to { break; }
        out.push(Bx { body: (at + header, at + size), kind: b[at + 4..at + 8].try_into().unwrap() });
        at += size;
    }
    out
}

fn kids(b: &[u8], of: Bx) -> Vec<Bx> { boxes(b, of.body.0, of.body.1) }

fn kid(b: &[u8], of: Bx, kind: &[u8; 4]) -> Option<Bx> { kids(b, of).into_iter().find(|k| &k.kind == kind) }

/// A tag's value
#[derive(Clone, Debug, PartialEq)]
enum Val { Text(String), Num(f64) }

impl Val {
    fn text(&self) -> String { match self { Val::Text(t) => t.trim().to_string(), Val::Num(n) => n.to_string() } }
    fn num(&self) -> Option<f64> {
        match self { Val::Num(n) => Some(*n), Val::Text(t) => t.trim().trim_start_matches(['F', 'f']).parse().ok() }
    }
}

/// The keys and values of an mdta `meta` box (with version and flags before its boxes, as QuickTime writes it, or
/// without, as some muxers do)
fn mdta(b: &[u8], meta: Bx) -> Vec<(String, Val)> {
    let (s, e) = meta.body;
    let skip = if e - s >= 8 && &b[s + 4..s + 8] == b"hdlr" { 0 } else { 4 };
    let list = boxes(b, (s + skip).min(e), e);
    let is_mdta = list.iter().find(|k| &k.kind == b"hdlr").is_some_and(|h| b.get(h.body.0 + 8..h.body.0 + 12) == Some(b"mdta"));
    let (Some(keys), Some(ilst)) = (list.iter().find(|k| &k.kind == b"keys"), list.iter().find(|k| &k.kind == b"ilst")) else { return vec![] };
    if !is_mdta { return vec![]; }
    let mut names = Vec::new();
    let mut at = keys.body.0 + 8;
    for _ in 0..be(b, keys.body.0 + 4, 4).unwrap_or(0) {
        let Some(size) = be(b, at, 4).map(|s| s as usize) else { break };
        if size < 8 || at + size > keys.body.1 { break; }
        names.push(String::from_utf8_lossy(&b[at + 8..at + size]).to_string());
        at += size;
    }
    let mut out = Vec::new();
    for item in kids(b, *ilst) {
        let Some(name) = (u32::from_be_bytes(item.kind) as usize).checked_sub(1).and_then(|i| names.get(i)) else { continue };
        if let Some(v) = kids(b, item).into_iter().filter(|d| &d.kind == b"data").find_map(|d| data_value(b, d)) {
            out.push((name.clone(), v));
        }
    }
    out
}

/// A `data` box's value: its type (UTF-8 1, signed 21, unsigned 22, float 23, double 24), its locale, then the value
fn data_value(b: &[u8], d: Bx) -> Option<Val> {
    let (s, e) = d.body;
    if e < s + 8 { return None; }
    let v = &b[s + 8..e];
    let int = |signed: bool| -> Option<f64> {
        if v.is_empty() || v.len() > 8 { return None; }
        let u = v.iter().fold(0u64, |a, &x| a << 8 | x as u64);
        Some(if signed { let sh = 64 - 8 * v.len() as u32; (((u << sh) as i64) >> sh) as f64 } else { u as f64 })
    };
    match be(b, s, 4)? & 0x00FF_FFFF {
        1 => Some(Val::Text(String::from_utf8_lossy(v).trim_end_matches('\0').to_string())),
        21 => int(true).map(Val::Num),
        22 => int(false).map(Val::Num),
        23 if v.len() == 4 => Some(Val::Num(f32::from_be_bytes(v.try_into().ok()?) as f64)),
        24 if v.len() == 8 => Some(Val::Num(f64::from_be_bytes(v.try_into().ok()?))),
        _ => None,
    }
}

/// A QuickTime user data text (©mak): its first entry, 2 bytes of length and 2 of language before the text; or the
/// text alone
fn udta_text(b: &[u8], t: Bx) -> Option<String> {
    let (s, e) = t.body;
    let n = be(b, s, 2)? as usize;
    let text = if n > 0 && s + 4 + n <= e { &b[s + 4..s + 4 + n] } else { &b[s..e] };
    let t = String::from_utf8_lossy(text).trim_end_matches('\0').trim().to_string();
    (!t.is_empty()).then_some(t)
}

/// What a movie's `moov` (the box, its header included) says of its camera
fn from_moov(moov: &[u8]) -> CameraMeta {
    let Some(&m) = boxes(moov, 0, moov.len()).first() else { return CameraMeta::default() };
    let top = kids(moov, m);
    // The video track's keys first (its lens), then the movie's, then its user data's
    let mut keys: Vec<(String, Val)> = Vec::new();
    for trak in top.iter().filter(|k| &k.kind == b"trak") {
        let video = kid(moov, *trak, b"mdia").and_then(|md| kid(moov, md, b"hdlr")).is_some_and(|h| moov.get(h.body.0 + 8..h.body.0 + 12) == Some(b"vide"));
        if !video { continue; }
        if let Some(meta) = kid(moov, *trak, b"meta") { keys.extend(mdta(moov, meta)); }
        break;
    }
    for meta in top.iter().filter(|k| &k.kind == b"meta") { keys.extend(mdta(moov, *meta)); }
    let udta = top.iter().find(|k| &k.kind == b"udta").copied();
    if let Some(u) = udta { for meta in kids(moov, u).into_iter().filter(|k| &k.kind == b"meta") { keys.extend(mdta(moov, meta)); } }
    let key = |name: &str| keys.iter().find(|(k, _)| k == name).map(|(_, v)| v.clone());
    let text = |name: &str| key(name).map(|v| v.text()).filter(|t| !t.is_empty());
    let user = |tag: &[u8; 4]| udta.and_then(|u| kid(moov, u, tag)).and_then(|t| udta_text(moov, t));

    let apple = |k: &str| text(&format!("com.apple.quicktime.{k}"));
    let android = |k: &str| text(&format!("com.android.{k}"));
    let from_keys = apple("make").or(apple("model")).or(android("manufacturer")).or(android("model")).is_some();
    let mut m = CameraMeta {
        make: apple("make").or_else(|| android("manufacturer")).or_else(|| user(b"\xa9mak")).unwrap_or_default(),
        model: apple("model").or_else(|| android("model")).or_else(|| user(b"\xa9mod")).unwrap_or_default(),
        software: apple("software").or_else(|| android("version")).or_else(|| user(b"\xa9swr")).unwrap_or_default(),
        lens_model: apple("camera.lens_model").unwrap_or_default(),
        focal_35mm: key("com.apple.quicktime.camera.focal_length.35mm_equivalent").and_then(|v| v.num()).filter(|f| *f > 0.0),
        readout_ms: key("com.apple.quicktime.camera.framereadouttimeinmicroseconds").and_then(|v| v.num()).filter(|r| *r > 0.0).map(|us| us / 1000.0),
        from: if from_keys { "QuickTime keys" } else { "QuickTime user data" }.into(),
        ..Default::default()
    };
    let identifier = apple("camera.identifier").unwrap_or_default();
    let android_phone = android("manufacturer").is_some() || android("model").is_some();
    m.lens = phone_lens(&m, &identifier, android_phone);
    m
}

/// Which of a phone's cameras recorded it (see the head of this file)
fn phone_lens(m: &CameraMeta, identifier: &str, android: bool) -> Option<String> {
    if !(m.is_phone() || android) { return None; }
    let lens = m.lens_model.to_lowercase();
    if lens.contains("front") || identifier.eq_ignore_ascii_case("front") { return Some("front".into()); }
    if let Some(f) = m.focal_35mm {
        return Some(if f < 20.0 { "ultra wide" } else if f < 35.0 { "wide" } else { "telephoto" }.into());
    }
    if identifier.eq_ignore_ascii_case("back") && one_back_camera(&m.model) { return Some("wide".into()); }
    None
}

/// An iPhone with one camera at the back (up to the 6s and the first SE): the ones of the years that wrote no lens model
fn one_back_camera(model: &str) -> bool {
    const ONE: &[&str] = &["iphone", "iphone3g", "iphone3gs", "iphone4", "iphone4s", "iphone5", "iphone5c", "iphone5s", "iphone6",
                           "iphone6plus", "iphone6s", "iphone6splus", "iphonese"];
    ONE.contains(&normalized_model(model).as_str())
}

/// A model as profiles and files are compared: "iPhone 13 Pro (v1.1)" and "iphone 13pro" are "iphone13pro"; a lens or
/// zoom written after it ("iPhone 15 Pro 24mm", "iPhone 13 3x", "iPhone xs 2x zoom") left out
pub fn normalized_model(model: &str) -> String {
    let mut s = model.to_lowercase();
    while let (Some(a), Some(b)) = (s.find('('), s.find(')')) { if b < a { break; } s.replace_range(a..=b, " "); }
    s.split_whitespace().filter(|w| !(w == &"zoom" || lens_word(w))).collect::<Vec<_>>().join("")
        .chars().filter(|c| c.is_ascii_alphanumeric()).collect()
}

/// "24mm", "3x", "0.5x", "0,5x": a focal length or a zoom
fn lens_word(w: &str) -> bool {
    let n = w.trim_end_matches("mm").trim_end_matches('x');
    n.len() < w.len() && !n.is_empty() && n.chars().all(|c| c.is_ascii_digit() || c == '.' || c == ',')
}

/// Which of a phone's cameras a lens profile is for, from what its author wrote (its lens model and camera setting:
/// "Wide 26mm 1x", "Ultra Wide: ƒ/2.4 aperture and 120° FOV", "3x", "0,5 Wide", "Telephoto", "main cam"). "other" for an
/// add-on lens (a Moment lens, "Wide + Magnet", an anamorphic or fisheye adapter): never a phone's own. None when it
/// doesn't say ("pro max", "4k", "")
pub fn profile_lens(text: &str) -> Option<&'static str> {
    let t = text.to_lowercase();
    if ["+", "magnet", "moment", "anamorph", "fisheye", "fish eye", "adapter", "attachment", "macro lens", "add-on", "clip-on"].iter().any(|w| t.contains(w)) {
        return Some("other");
    }
    if ["front", "selfie", "truedepth", "facetime"].iter().any(|w| t.contains(w)) { return Some("front"); }
    if t.contains("ultra") || t.split(|c: char| !c.is_ascii_alphanumeric()).any(|w| w == "uw") { return Some("ultra wide"); }
    if t.contains("tele") { return Some("telephoto"); }
    // A zoom ("0.5x", "1x", "3x", "0,5 Wide") or a 35 mm equivalent ("13mm", "24 mm", "77mm") said
    let words: Vec<&str> = t.split(|c: char| c.is_whitespace() || c == ':' || c == '/' || c == '(' || c == ')').filter(|w| !w.is_empty()).collect();
    for (i, w) in words.iter().enumerate() {
        let num = |s: &str| s.replace(',', ".").parse::<f64>().ok();
        let zoom = w.strip_suffix('x').and_then(num).or_else(|| (num(w).is_some() && words.get(i + 1).is_some_and(|n| *n == "x")).then(|| num(w)).flatten());
        if let Some(z) = zoom.filter(|z| *z > 0.0) { return Some(if z < 0.9 { "ultra wide" } else if z < 1.5 { "wide" } else { "telephoto" }); }
        let mm = w.strip_suffix("mm").and_then(num).or_else(|| words.get(i + 1).filter(|n| **n == "mm").and(num(w)));
        if let Some(f) = mm.filter(|f| *f >= 10.0) { return Some(if f < 20.0 { "ultra wide" } else if f < 35.0 { "wide" } else { "telephoto" }); }
        if w.starts_with("0,5") || w.starts_with("0.5") { return Some("ultra wide"); }
    }
    if t.contains("wide") || t.contains("main") || t.contains("1x") { return Some("wide"); }
    None
}

// ---- Exif ----

/// A JPEG's Exif: the TIFF data of its APP1 "Exif\0\0" segment
fn jpeg_exif(b: &[u8]) -> Option<Vec<u8>> {
    let mut at = 2;
    while at + 4 <= b.len() && b[at] == 0xFF {
        let marker = b[at + 1];
        if marker == 0xDA || marker == 0xD9 { break; }
        let n = be(b, at + 2, 2)? as usize;
        if marker == 0xE1 && b.get(at + 4..at + 10) == Some(b"Exif\0\0") {
            return b.get(at + 10..(at + 2 + n).min(b.len())).map(<[u8]>::to_vec);
        }
        at += 2 + n;
    }
    None
}

/// Where a HEIF's Exif item is in the file: (offset, length), from its `meta`'s iinf and iloc
fn heif_exif_at(meta: &[u8]) -> Option<(u64, u64)> {
    // The top-level meta box: a full box, its boxes after version and flags
    let m = *boxes(meta, 0, meta.len()).first()?;
    let list = boxes(meta, m.body.0 + 4, m.body.1);
    let iinf = list.iter().find(|k| &k.kind == b"iinf")?;
    let v = meta[iinf.body.0];
    let first = iinf.body.0 + 4 + if v == 0 { 2 } else { 4 };
    let id = boxes(meta, first, iinf.body.1).into_iter().filter(|k| &k.kind == b"infe").find_map(|e| {
        let ev = meta[e.body.0];
        if ev < 2 { return None; }
        let (id, at) = if ev == 2 { (be(meta, e.body.0 + 4, 2)?, e.body.0 + 6) } else { (be(meta, e.body.0 + 4, 4)?, e.body.0 + 8) };
        (meta.get(at + 2..at + 6) == Some(b"Exif")).then_some(id)
    })?;
    let iloc = list.iter().find(|k| &k.kind == b"iloc")?;
    let s = iloc.body.0;
    let v = meta[s];
    let (os, ls) = ((meta[s + 4] >> 4) as usize, (meta[s + 4] & 15) as usize);
    let (bs, is) = ((meta[s + 5] >> 4) as usize, if v == 1 || v == 2 { (meta[s + 5] & 15) as usize } else { 0 });
    let (count, mut at) = if v < 2 { (be(meta, s + 6, 2)?, s + 8) } else { (be(meta, s + 6, 4)?, s + 10) };
    for _ in 0..count {
        let item = if v < 2 { let x = be(meta, at, 2)?; at += 2; x } else { let x = be(meta, at, 4)?; at += 4; x };
        let method = if v == 1 || v == 2 { let x = be(meta, at, 2)? & 15; at += 2; x } else { 0 };
        at += 2; // data_reference_index
        let base = if bs > 0 { be(meta, at, bs)? } else { 0 };
        at += bs;
        let extents = be(meta, at, 2)?;
        at += 2;
        let mut first = None;
        for _ in 0..extents {
            at += is;
            let off = if os > 0 { be(meta, at, os)? } else { 0 };
            at += os;
            let len = if ls > 0 { be(meta, at, ls)? } else { 0 };
            at += ls;
            if first.is_none() { first = Some((base + off, len)); }
        }
        if item == id { return if method == 0 { first } else { None }; }
    }
    None
}

/// What Exif (its TIFF data) says of the camera
fn exif(t: &[u8]) -> CameraMeta {
    let le = match t.get(..2) { Some(b"II") => true, Some(b"MM") => false, _ => return CameraMeta::default() };
    let n = |at: usize, len: usize| -> Option<u64> {
        let s = t.get(at..at + len)?;
        Some(if le { s.iter().rev().fold(0u64, |a, &x| a << 8 | x as u64) } else { s.iter().fold(0u64, |a, &x| a << 8 | x as u64) })
    };
    // An IFD's entries: tag -> (type, count, the value's bytes' place)
    let ifd = |at: usize| -> Vec<(u16, u16, u32, usize)> {
        let Some(count) = n(at, 2) else { return vec![] };
        (0..count as usize).filter_map(|i| {
            let e = at + 2 + 12 * i;
            let (tag, ty, cnt) = (n(e, 2)? as u16, n(e + 2, 2)? as u16, n(e + 4, 4)? as u32);
            let size = cnt as usize * match ty { 3 => 2, 4 | 9 => 4, 5 | 10 => 8, _ => 1 };
            let place = if size <= 4 { e + 8 } else { n(e + 8, 4)? as usize };
            Some((tag, ty, cnt, place))
        }).collect()
    };
    let text = |e: Option<&(u16, u16, u32, usize)>| -> String {
        e.filter(|e| e.1 == 2).and_then(|e| t.get(e.3..e.3 + e.2 as usize))
            .map(|s| String::from_utf8_lossy(s).trim_end_matches('\0').trim().to_string()).unwrap_or_default()
    };
    let num = |e: Option<&(u16, u16, u32, usize)>| -> Option<f64> {
        let e = e?;
        match e.1 { 3 => n(e.3, 2).map(|x| x as f64), 4 => n(e.3, 4).map(|x| x as f64),
                    5 => { let (a, b) = (n(e.3, 4)?, n(e.3 + 4, 4)?); (b > 0).then(|| a as f64 / b as f64) }, _ => None }
    };
    let Some(first) = n(4, 4) else { return CameraMeta::default() };
    let ifd0 = ifd(first as usize);
    let find = |list: &[(u16, u16, u32, usize)], tag: u16| list.iter().find(|e| e.0 == tag).copied();
    let sub = find(&ifd0, 0x8769).and_then(|e| n(e.3, 4)).map(|at| ifd(at as usize)).unwrap_or_default();
    let mut m = CameraMeta {
        make: text(find(&ifd0, 0x010F).as_ref()),
        model: text(find(&ifd0, 0x0110).as_ref()),
        software: text(find(&ifd0, 0x0131).as_ref()),
        lens_model: text(find(&sub, 0xA434).as_ref()),
        focal_35mm: num(find(&sub, 0xA405).as_ref()).filter(|f| *f > 0.0),
        from: "Exif".into(),
        ..Default::default()
    };
    m.lens = phone_lens(&m, "", false);
    m
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bx(kind: &[u8; 4], body: &[u8]) -> Vec<u8> { [&((body.len() + 8) as u32).to_be_bytes()[..], kind, body].concat() }

    /// An mdta `meta` box, as an iPhone writes it (version and flags first), of these keys and values (type, bytes)
    fn mdta_meta(items: &[(&str, u32, Vec<u8>)]) -> Vec<u8> {
        let hdlr = bx(b"hdlr", &[&[0u8; 8][..], b"mdta", &[0u8; 13]].concat());
        let keys: Vec<u8> = items.iter().map(|(k, _, _)| bx(b"mdta", k.as_bytes())).collect::<Vec<_>>().concat();
        let keys = bx(b"keys", &[&[0u8; 4][..], &(items.len() as u32).to_be_bytes(), &keys].concat());
        let ilst: Vec<u8> = items.iter().enumerate().map(|(i, (_, ty, v))| {
            // the locale as an iPhone's "und-US" item has it: not 0
            bx(&((i + 1) as u32).to_be_bytes(), &bx(b"data", &[&ty.to_be_bytes()[..], &[0x15, 0xC7, 0, 0], v].concat()))
        }).collect::<Vec<_>>().concat();
        bx(b"meta", &[&[0u8; 4][..], &hdlr, &keys, &bx(b"ilst", &ilst)].concat())
    }

    fn text(k: &str, v: &str) -> (&'static str, u32, Vec<u8>) { (Box::leak(k.to_string().into_boxed_str()), 1, v.as_bytes().to_vec()) }

    fn trak(kind: &[u8; 4], meta: Vec<u8>) -> Vec<u8> {
        let hdlr = bx(b"hdlr", &[&[0u8; 8][..], kind, &[0u8; 13]].concat());
        bx(b"trak", &[bx(b"tkhd", &[0u8; 84]), bx(b"mdia", &hdlr), meta].concat())
    }

    fn udta_text(tag: &[u8; 4], v: &str) -> Vec<u8> { bx(tag, &[&(v.len() as u16).to_be_bytes()[..], &[0x15, 0xC7], v.as_bytes()].concat()) }

    // An iPhone 5s clip of 2013 (IMG_0608.MOV): the movie's keys name the phone, the video track's say "Front" and
    // the readout, the user data has ©mak/©mod too; the audio track has keys of its own, not read
    fn iphone_5s(identifier: &str) -> Vec<u8> {
        let movie = mdta_meta(&[text("com.apple.quicktime.make", "Apple"), text("com.apple.quicktime.model", "iPhone 5s"),
                                text("com.apple.quicktime.software", "7.0.3"), text("com.apple.quicktime.location.ISO6709", "+55.7358+037.4969+149.770/")]);
        let video = mdta_meta(&[text("com.apple.quicktime.camera.identifier", identifier),
                                ("com.apple.quicktime.camera.framereadouttimeinmicroseconds", 21, 24056u32.to_be_bytes().to_vec())]);
        let audio = mdta_meta(&[text("com.apple.quicktime.camera.identifier", "Back")]);
        let udta = bx(b"udta", &[udta_text(b"\xa9swr", "7.0.3"), udta_text(b"\xa9mak", "Apple"), udta_text(b"\xa9mod", "iPhone 5s")].concat());
        bx(b"moov", &[bx(b"mvhd", &[0u8; 100]), trak(b"soun", audio), trak(b"vide", video), movie, udta].concat())
    }

    #[test]
    fn an_iphone_5s_front_camera() {
        let m = from_moov(&iphone_5s("Front"));
        assert_eq!((m.name().as_str(), m.software.as_str(), m.lens.as_deref(), m.readout_ms, m.from.as_str()),
                   ("Apple iPhone 5s", "7.0.3", Some("front"), Some(24.056), "QuickTime keys"));
        assert_eq!(m.lens_label(), "front camera");
        // Its one camera at the back
        assert_eq!(from_moov(&iphone_5s("Back")).lens.as_deref(), Some("wide"));
    }

    // An iPhone 14 Pro clip of 2025 (IMG_5891.MOV): the lens model and its 35 mm equivalent, an integer, in the video
    // track and the movie; a 1080p one (IMG_5886.MOV) names no lens
    #[test]
    fn an_iphone_14_pro_lens() {
        let lens = [text("com.apple.quicktime.camera.lens_model", "iPhone 14 Pro back camera 6.86mm f/1.78"),
                    ("com.apple.quicktime.camera.focal_length.35mm_equivalent", 21, vec![24]), text("com.apple.quicktime.camera.lens_irisfnumber", "F1.78")];
        let movie = mdta_meta(&[text("com.apple.quicktime.make", "Apple"), text("com.apple.quicktime.model", "iPhone 14 Pro"),
                                text("com.apple.quicktime.software", "26.1")]);
        let moov = bx(b"moov", &[trak(b"vide", mdta_meta(&lens)), movie.clone()].concat());
        let m = from_moov(&moov);
        assert_eq!((m.name().as_str(), m.lens_model.as_str(), m.focal_35mm, m.lens.as_deref(), m.readout_ms),
                   ("Apple iPhone 14 Pro", "iPhone 14 Pro back camera 6.86mm f/1.78", Some(24.0), Some("wide"), None));
        let none = from_moov(&bx(b"moov", &movie));
        assert_eq!((none.name().as_str(), none.lens.as_deref()), ("Apple iPhone 14 Pro", None));
        // The ultra wide, a telephoto (a float), the front camera
        for (focal, ty, lens_model, want) in [(vec![13u8], 21, "iPhone 14 Pro back triple camera 2.22mm f/2.2", "ultra wide"),
                                              (77f32.to_be_bytes().to_vec(), 23, "iPhone 14 Pro back triple camera 9mm f/2.8", "telephoto"),
                                              (vec![30], 22, "iPhone 14 Pro front camera 2.69mm f/1.9", "front")] {
            let keys = [text("com.apple.quicktime.camera.lens_model", lens_model), ("com.apple.quicktime.camera.focal_length.35mm_equivalent", ty, focal)];
            let m = from_moov(&bx(b"moov", &[trak(b"vide", mdta_meta(&keys)), movie.clone()].concat()));
            assert_eq!(m.lens.as_deref(), Some(want), "{lens_model}");
        }
        let tele = from_moov(&bx(b"moov", &[trak(b"vide", mdta_meta(&[("com.apple.quicktime.camera.focal_length.35mm_equivalent", 21, vec![77])])), movie].concat()));
        assert_eq!(tele.lens_label(), "telephoto camera, 77 mm");
    }

    // ffmpeg's use_metadata_tags (udta/meta), an Android phone's keys, a camera's ©mak/©mod alone (a drone's, ©mdl
    // isn't one of them)
    #[test]
    fn other_phones_and_cameras() {
        let android = bx(b"moov", &bx(b"udta", &mdta_meta(&[text("com.android.manufacturer", "samsung"), text("com.android.model", "SM-S918B"),
                                                              text("com.android.version", "14")])));
        let m = from_moov(&android);
        assert_eq!((m.name().as_str(), m.software.as_str(), m.lens.as_deref()), ("Samsung SM-S918B", "14", None));
        let cam = from_moov(&bx(b"moov", &bx(b"udta", &[udta_text(b"\xa9mak", "Panasonic"), udta_text(b"\xa9mod", "DC-GH5")].concat())));
        assert_eq!((cam.name().as_str(), cam.from.as_str(), cam.lens), ("Panasonic DC-GH5", "QuickTime user data", None));
        // A model that says its maker: once
        let canon = from_moov(&bx(b"moov", &bx(b"udta", &[udta_text(b"\xa9mak", "Canon"), udta_text(b"\xa9mod", "Canon EOS R5")].concat())));
        assert_eq!(canon.name(), "Canon EOS R5");
        assert_eq!(from_moov(&bx(b"moov", &bx(b"udta", &udta_text(b"\xa9mdl", "FC220")))).name(), "");
    }

    /// Exif's TIFF data, big- or little-endian, with Make, Model, Software and the Exif IFD's LensModel and
    /// FocalLengthIn35mmFilm, as an iPhone's HEIC has them
    fn tiff(le: bool) -> Vec<u8> {
        let (u16b, u32b): (fn(u16) -> [u8; 2], fn(u32) -> [u8; 4]) = if le { (u16::to_le_bytes, u32::to_le_bytes) } else { (u16::to_be_bytes, u32::to_be_bytes) };
        let strings = ["Apple\0", "iPhone 15 Pro\0", "17.1\0", "iPhone 15 Pro back triple camera 2.22mm f/2.2\0"];
        // IFD0 at 8: 4 entries; the Exif IFD after it: 2 entries; then the strings
        let ifd0_at = 8u32;
        let exif_at = ifd0_at + 2 + 4 * 12 + 4;
        let mut data_at = exif_at + 2 + 2 * 12 + 4;
        let mut data = Vec::new();
        let mut place = |s: &str| { let at = data_at; data.extend_from_slice(s.as_bytes()); data_at += s.len() as u32; at };
        let (make, model, sw, lens) = (place(strings[0]), place(strings[1]), place(strings[2]), place(strings[3]));
        let entry = |tag: u16, ty: u16, count: u32, value: [u8; 4]| [&u16b(tag)[..], &u16b(ty), &u32b(count), &value].concat();
        let mut out = [if le { b"II".to_vec() } else { b"MM".to_vec() }, u16b(42).to_vec(), u32b(ifd0_at).to_vec()].concat();
        out.extend(u16b(4));
        out.extend(entry(0x010F, 2, 6, u32b(make)));
        out.extend(entry(0x0110, 2, 14, u32b(model)));
        out.extend(entry(0x0131, 2, 5, u32b(sw)));
        out.extend(entry(0x8769, 4, 1, u32b(exif_at)));
        out.extend(u32b(0));
        out.extend(u16b(2));
        let mut short = [0u8; 4];
        short[..2].copy_from_slice(&u16b(13));
        out.extend(entry(0xA405, 3, 1, short));
        out.extend(entry(0xA434, 2, strings[3].len() as u32, u32b(lens)));
        out.extend(u32b(0));
        out.extend(data);
        out
    }

    #[test]
    fn exif_in_a_jpeg_and_a_heic() {
        let dir = std::env::temp_dir().join(format!("afp-camera-meta-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        for le in [true, false] {
            let m = exif(&tiff(le));
            assert_eq!((m.name().as_str(), m.software.as_str(), m.focal_35mm, m.lens.as_deref(), m.from.as_str()),
                       ("Apple iPhone 15 Pro", "17.1", Some(13.0), Some("ultra wide"), "Exif"));
        }
        // A JPEG: SOI, APP0, APP1 Exif
        let app1 = [&b"Exif\0\0"[..], &tiff(false)].concat();
        let jpeg = [&[0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, 0xE1][..], &((app1.len() + 2) as u16).to_be_bytes(), &app1, &[0xFF, 0xDA, 0, 2, 0xFF, 0xD9]].concat();
        std::fs::write(dir.join("a.jpg"), &jpeg).unwrap();
        assert_eq!(read(&dir.join("a.jpg")).unwrap().model, "iPhone 15 Pro");
        // A HEIC: ftyp, meta (iinf with an Exif item, iloc v1 with its place in the file), then the item in mdat
        let item = [&6u32.to_be_bytes()[..], b"Exif\0\0", &tiff(true)].concat();
        let infe = |id: u16, ty: &[u8; 4]| bx(b"infe", &[&[2u8, 0, 0, 0][..], &id.to_be_bytes(), &[0, 0], ty, b"\0"].concat());
        let iinf = bx(b"iinf", &[&[0u8, 0, 0, 0, 0, 2][..], &infe(1, b"hvc1"), &infe(2, b"Exif")].concat());
        let ftyp = bx(b"ftyp", b"heic\0\0\0\0mif1heic");
        let meta_len = |iloc: &[u8]| bx(b"meta", &[&[0u8; 4][..], &iinf, iloc].concat()).len();
        let iloc_of = |at: u32| bx(b"iloc", &[&[1u8, 0, 0, 0, 0x44, 0x00, 0, 2][..],
            &[0, 1, 0, 0, 0, 0, 0, 1][..], &100u32.to_be_bytes(), &10u32.to_be_bytes(),
            &[0, 2, 0, 0, 0, 0, 0, 1][..], &at.to_be_bytes(), &(item.len() as u32).to_be_bytes()].concat());
        let at = (ftyp.len() + meta_len(&iloc_of(0)) + 8) as u32;
        let heic = [ftyp, bx(b"meta", &[&[0u8; 4][..], &iinf, &iloc_of(at)].concat()), bx(b"mdat", &item)].concat();
        std::fs::write(dir.join("a.heic"), &heic).unwrap();
        let m = read(&dir.join("a.heic")).unwrap();
        assert_eq!((m.name().as_str(), m.lens.as_deref()), ("Apple iPhone 15 Pro", Some("ultra wide")));
        // A movie: moov after mdat, as an iPhone writes it
        let mov = [bx(b"ftyp", b"qt  \0\0\0\0qt  "), bx(b"mdat", &[0u8; 64]), iphone_5s("Front")].concat();
        std::fs::write(dir.join("a.mov"), &mov).unwrap();
        assert_eq!(read(&dir.join("a.mov")).unwrap().name(), "Apple iPhone 5s");
        // Nothing named: none
        std::fs::write(dir.join("b.mov"), [bx(b"ftyp", b"isom\0\0\0\0isom"), bx(b"moov", &bx(b"mvhd", &[0u8; 100]))].concat()).unwrap();
        assert!(read(&dir.join("b.mov")).is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn models_and_profile_lenses() {
        for (a, b) in [("iPhone 13 Pro (v1.1)", "iphone13pro"), ("iphone 13pro", "iphone13pro"), ("iPhone 15 Pro 24mm", "iphone15pro"),
                       ("iPhone 13 3x", "iphone13"), ("iPhone xs 2x zoom", "iphonexs"), ("iPhone 14 Pro Max", "iphone14promax"), ("iPhone SE", "iphonese")] {
            assert_eq!(normalized_model(a), b, "{a}");
        }
        for (text, want) in [("Wide 26mm 1x", Some("wide")), ("Ultra Wide 13mm 0.5x", Some("ultra wide")), ("Ultra Wide: ƒ/2.4 aperture and 120° FOV Ultra Wide", Some("ultra wide")),
                             ("3x", Some("telephoto")), ("Telephoto", Some("telephoto")), (" 0,5 Wide", Some("ultra wide")), ("24MM F1.78", Some("wide")),
                             ("Main 24mm", Some("wide")), ("main cam", Some("wide")), ("1x 60 FPS", Some("wide")), ("Wide + Magnet", Some("other")),
                             ("Wide ProRes7070 logv3 filmic", Some("wide")), ("pro max", None), (" 4k", None), ("", None), ("Front camera", Some("front")),
                             ("77 mm", Some("telephoto")), ("Zoom 1", None)] {
            assert_eq!(profile_lens(text), want, "{text}");
        }
    }
}
