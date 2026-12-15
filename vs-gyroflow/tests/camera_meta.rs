// SPDX-License-Identifier: GPL-3.0-or-later
//
// An iPhone's clip named and given a lens as the player's --lens and the Library's lens_info take it (probe::lens_info,
// camera_meta.rs, lens_pick::phone_pick and missing): read from the moov boxes of real clips (tests/camera_meta/, their
// places blanked), written after an ftyp as an iPhone writes them. telemetry-parser reads none of them
// ("Unsupported file format"): before, the camera was "" and the lens unknown, with nothing said of why.
//   iphone5s-front.moov      IMG_0608.MOV, 2013: iPhone 5s, iOS 7.0.3, front camera ("Front"), 1280x720, readout 24.056 ms
//   iphone14pro-wide.moov    IMG_5891.MOV, 2026: iPhone 14 Pro, its main camera ("back camera 6.86mm f/1.78", 24 mm), 3840x2160
//   iphone14pro-1080p.moov   IMG_5886.MOV, 2026: iPhone 14 Pro, 1920x1080, no lens named at all

use std::path::PathBuf;
use vs_gyroflow::{ camera_meta::CameraMeta, lens_pick, probe };

/// A clip of `moov` (a fixture) in a folder of its own, the user's lens lists in it (none): Anton's own aren't read
fn clip(moov: &str, name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("afp-camera-meta-it-{}-{name}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    // SAFETY: every test here sets it the same; no other reads it
    unsafe { std::env::set_var("AFP_CURATED_LENSES", std::env::temp_dir().join(format!("afp-camera-meta-it-{}-lists/curated_lenses.json", std::process::id()))); }
    let fixture = std::fs::read(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("tests/camera_meta").join(moov)).unwrap();
    let ftyp = [&20u32.to_be_bytes()[..], b"ftypqt  \0\0\0\0qt  "].concat();
    let path = dir.join(name);
    std::fs::write(&path, [ftyp, fixture].concat()).unwrap();
    path
}

#[test]
fn an_iphone_5s_front_camera_is_named_and_says_why_it_has_no_lens() {
    let path = clip("iphone5s-front.moov", "IMG_0608.MOV");
    let p = path.to_string_lossy();
    let info = probe::lens_info(&p).expect("read");
    assert_eq!(info.camera, "Apple iPhone 5s");
    let m = info.meta.clone().expect("its tags");
    assert_eq!((m.make.as_str(), m.model.as_str(), m.software.as_str(), m.lens.as_deref(), m.readout_ms),
               ("Apple", "iPhone 5s", "7.0.3", Some("front"), Some(24.056)));
    // Gyroflow's database has no iPhone 5s: said plainly
    assert_eq!((info.lens.as_str(), info.from.as_str()), ("", ""));
    assert_eq!(info.missing, "Gyroflow's lens database has nothing for the iPhone 5s");
    // Its mode, as a lens the user finds or estimates for it is kept: the front camera's, at its size
    assert!(info.mode_key.starts_with("Apple iPhone 5s · front · 1280x720"), "{}", info.mode_key);
    // A photo saved from it says its camera in its Exif
    assert_eq!(probe::camera(&p), Some(("Apple".into(), Some("iPhone 5s".into()))));
    let _ = std::fs::remove_dir_all(path.parent().unwrap());
}

#[test]
fn an_iphone_14_pro_main_camera_takes_the_files_focal_length_times_the_crop() {
    let path = clip("iphone14pro-wide.moov", "IMG_5891.MOV");
    let info = probe::lens_info(&path.to_string_lossy()).expect("read");
    assert_eq!(info.camera, "Apple iPhone 14 Pro");
    let m = info.meta.clone().unwrap();
    assert_eq!((m.lens_model.as_str(), m.focal_35mm, m.lens.as_deref()), ("iPhone 14 Pro back camera 6.86mm f/1.78", Some(24.0), Some("wide")));
    // The phone straightens its video itself: the curated list's type for every iPhone, a focal length only, the file's
    // 24 mm times its main camera's stabilization crop (1.21, measured: PR #417)
    assert_eq!((info.from.as_str(), info.focal_only), ("list", true), "{info:?}");
    assert!(info.lens.contains("24 mm from the file × 1.21 = 29 mm"), "{}", info.lens);
    assert!(info.missing.is_empty());
    // Its mode stays its own camera's: a lens kept for its main camera isn't its telephoto's
    assert!(info.mode_key.starts_with("Apple iPhone 14 Pro · wide · 3840x2160"), "{}", info.mode_key);
    // The lens is a pinhole's with that focal length: 29.04 mm on 3840x2160 is 2958 px
    let pick = lens_pick::for_clip(&path.to_string_lossy(), &lens_pick::Clip { camera: m.name(), lens_mode: "wide".into(), width: 3840, height: 2160, fps: 30.0, meta: Some(m.clone()), ..Default::default() }, false).unwrap();
    let fx = pick.profile.fisheye_params.camera_matrix[0][0];
    assert!((fx - 29.04 * (3840f64.hypot(2160.0)) / 43.2666).abs() < 1.0, "{fx}");
    assert!(pick.profile.fisheye_params.distortion_coeffs.iter().all(|c| *c == 0.0));
    // Gyroflow's database profiles of its main camera stay to choose from
    let choices = lens_pick::candidates(&path.to_string_lossy(), &lens_pick::Clip { camera: m.name(), lens_mode: "wide".into(), width: 3840, height: 2160, fps: 30.0, meta: Some(m.clone()), ..Default::default() }, 20);
    assert!(choices.iter().any(|(c, _)| c.label.contains("iPhone 14 Pro")), "{:?}", choices.iter().map(|(c, _)| &c.label).collect::<Vec<_>>());
    assert!(!info.print.is_empty(), "a render's recipe takes the lens");
    let _ = std::fs::remove_dir_all(path.parent().unwrap());
}

#[test]
fn an_iphone_14_pro_clip_without_a_lens_model_says_so() {
    let path = clip("iphone14pro-1080p.moov", "IMG_5886.MOV");
    let info = probe::lens_info(&path.to_string_lossy()).expect("read");
    assert_eq!((info.camera.as_str(), info.from.as_str()), ("Apple iPhone 14 Pro", ""));
    assert_eq!(info.meta.as_ref().and_then(|m| m.lens.clone()), None);
    assert_eq!(info.missing, "The file doesn't say which of the iPhone 14 Pro's cameras recorded it");
    let _ = std::fs::remove_dir_all(path.parent().unwrap());
}

/// What the database has of a model, said when it hasn't the camera or the size
#[test]
fn what_the_database_has_of_a_phone() {
    let meta = |lens: &str, model: &str| CameraMeta { make: "Apple".into(), model: model.into(), lens: Some(lens.into()), from: "QuickTime keys".into(), ..Default::default() };
    let at = |m: CameraMeta, w: usize, h: usize| lens_pick::Clip { camera: m.name(), width: w, height: h, fps: 30.0, meta: Some(m), ..Default::default() };
    // The 14 Pro's front camera: none in the database
    let front = lens_pick::missing(&at(meta("front", "iPhone 14 Pro"), 1920, 1080), "");
    assert!(front.starts_with("Gyroflow's lens database has the iPhone 14 Pro's ") && front.ends_with(", not its front camera"), "{front}");
    assert!(front.contains("wide") && front.contains("telephoto"), "{front}");
    // Its main camera at 720p: the sizes it has
    let small = lens_pick::missing(&at(meta("wide", "iPhone 14 Pro"), 1280, 720), "");
    assert!(small.starts_with("Gyroflow's lens database has the iPhone 14 Pro's wide camera at 3840×2160") && small.ends_with(", not at 1280×720"), "{small}");
    assert!(lens_pick::phone_pick(&meta("wide", "iPhone 14 Pro"), 1280, 720, 30.0).is_none());
    // Turned (a phone held upright): the same size
    assert!(lens_pick::phone_pick(&meta("wide", "iPhone 14 Pro"), 2160, 3840, 30.0).is_some());
    // An add-on lens is never a phone's own ("Wide + Magnet")
    let pick = lens_pick::phone_pick(&meta("wide", "iPhone 14 Pro"), 3840, 2160, 25.0).unwrap();
    assert!(!pick.name.contains("Wide + Magnet"), "{}", pick.name);
    // Another camera with no lens ready: the mode none is made for
    let gopro = lens_pick::Clip { camera: "GoPro HERO7 Black".into(), width: 2704, height: 1520, fps: 59.94, ..Default::default() };
    assert_eq!(lens_pick::missing(&gopro, "GoPro HERO7 Black · wide · 2704x1520 · 59.94 fps"),
               "Gyroflow's lens database has none made for exactly this mode (GoPro HERO7 Black · wide · 2704×1520 · 59.94 fps)");
}
