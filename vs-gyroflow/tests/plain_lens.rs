// SPDX-License-Identifier: GPL-3.0-or-later
//
// The warp's "plain" lens mode (LensMode::Plain: a clip the camera steadied, played as recorded with only the temporal
// denoise after the warp; docs/design/simple-panel.md) leaves each pixel where it was: Gyroflow's kernel (the one the
// GPU table is checked against, Stabilization::undistort_coord) reads each output pixel from the same place in the
// source, at several frames and across the picture, within a tenth of a pixel. On a real clip with a lens profile:
// AFP_TEST_CLIP (e.g. an Osmo Action 6 clip with RockSteady, or a GoPro HERO12 with HyperSmooth); skipped without it.
// AFP_TEST_UNDERWATER=yes plays it under water (the lens bent by the port: undone and done again the same).

use gyroflow_core::stabilization::Stabilization;
use nalgebra::Vector2;
use vs_gyroflow::gpu_table::PlayerClip;

#[test]
fn plain_leaves_each_pixel_where_it_was() {
    let Some(clip) = std::env::var_os("AFP_TEST_CLIP") else { eprintln!("AFP_TEST_CLIP not set: skipped"); return };
    let clip = clip.to_string_lossy().to_string();
    let underwater = std::env::var("AFP_TEST_UNDERWATER").unwrap_or_else(|_| "no".into());
    let j = serde_json::json!({ "project": clip, "lens": "plain", "underwater": underwater, "input_width": 3840, "input_height": 2160, "start": 0.0 });
    let loaded = PlayerClip::load(&j).unwrap();
    let c = loaded.clip(&j);
    assert_eq!(c.size, c.output_size, "the output's size is the input's");
    let (w, h) = (c.size.0 as f32, c.size.1 as f32);
    let show = std::env::var_os("AFP_SHOW").is_some();
    if show { eprintln!("centre offset {:?}", c.params.adaptive_zoom_center_offset); }
    let mut worst = 0.0f32;
    for frame in [0, c.frame_count / 3, c.frame_count / 2, c.frame_count.saturating_sub(2)] {
        let tr = c.transform(frame, c.output_size);
        let kp = &tr.kernel_params;
        let out_c = Vector2::new(kp.output_width as f32 / 2.0, kp.output_height as f32 / 2.0);
        let f = gyroflow_core::stabilization::projection::output_focal(kp);
        let out_f = Vector2::new(f.0, f.1);
        for &(u, v) in &[(0.5f32, 0.5f32), (0.05, 0.05), (0.95, 0.08), (0.3, 0.7), (0.9, 0.9), (0.02, 0.6)] {
            let out = Vector2::new(u * w, v * h);
            let src = Stabilization::undistort_coord(out, kp, &tr.matrices, &c.params.distortion_model, c.params.digital_lens.as_ref(), &[], &out_c, &out_f)
                .unwrap_or_else(|| panic!("frame {frame}, ({u}, {v}): read from nowhere"));
            let d = (src - out).norm();
            worst = worst.max(d);
            if show { eprintln!("frame {frame} ({u}, {v}): {:+.3} {:+.3}", src.x - out.x, src.y - out.y); continue; }
            assert!(d < 0.1, "frame {frame}, ({u}, {v}): {out:?} read from {src:?}, {d:.3} px away");
        }
    }
    eprintln!("{clip}: plain, under water {underwater}: at most {worst:.4} px from where it was");
}

// A clip with no lens profile and no motion data (a phone's, a camera Gyroflow doesn't know), played as recorded for
// the denoise (Anton 2026-12-14: "sometimes the camera is mechanically still"): through a neutral lens, each pixel
// where it was. A clip made by ffmpeg here; skipped without ffmpeg
#[test]
fn plain_without_a_lens_leaves_each_pixel_where_it_was() {
    let dir = std::env::temp_dir().join(format!("afp-plain-nolens-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let clip = dir.join("no-lens.mp4");
    let made = std::process::Command::new("ffmpeg").args(["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30:duration=1",
        "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "ultrafast"]).arg(&clip).status();
    if !made.is_ok_and(|s| s.success()) { eprintln!("no ffmpeg: skipped"); return; }
    let j = serde_json::json!({ "project": clip.to_string_lossy(), "lens": "plain", "input_width": 640, "input_height": 360, "start": 0.0 });
    let loaded = PlayerClip::load(&j).unwrap_or_else(|e| panic!("a clip with no lens, plain: {e}"));
    let c = loaded.clip(&j);
    assert_eq!(c.size, c.output_size, "the output's size is the input's");
    let (w, h) = (c.size.0 as f32, c.size.1 as f32);
    let mut worst = 0.0f32;
    for frame in [0, c.frame_count / 2, c.frame_count.saturating_sub(2)] {
        let tr = c.transform(frame, c.output_size);
        let kp = &tr.kernel_params;
        let out_c = Vector2::new(kp.output_width as f32 / 2.0, kp.output_height as f32 / 2.0);
        let f = gyroflow_core::stabilization::projection::output_focal(kp);
        let out_f = Vector2::new(f.0, f.1);
        for &(u, v) in &[(0.5f32, 0.5f32), (0.05, 0.05), (0.95, 0.08), (0.3, 0.7), (0.9, 0.9), (0.02, 0.6)] {
            let out = Vector2::new(u * w, v * h);
            let src = Stabilization::undistort_coord(out, kp, &tr.matrices, &c.params.distortion_model, c.params.digital_lens.as_ref(), &[], &out_c, &out_f)
                .unwrap_or_else(|| panic!("frame {frame}, ({u}, {v}): read from nowhere"));
            let d = (src - out).norm();
            worst = worst.max(d);
            assert!(d < 0.1, "frame {frame}, ({u}, {v}): {out:?} read from {src:?}, {d:.3} px away");
        }
    }
    let _ = std::fs::remove_dir_all(&dir);
    eprintln!("no lens, plain: at most {worst:.4} px from where it was");
}

// A turned clip (a phone held upside down: its file says to show it turned 180°, IMG_0608, Anton 2026-12-14) played
// as recorded for the denoise, exported: upright as players show the clip, through the pipes (the plain warp copied
// each frame through as decoded, unturned, since a 180° turn keeps the frame's size) and on the GPU path where there's
// one (AFP_GPU_FFMPEG: the warp turned the frame and the file's own turn went with it, turned twice). A clip made by
// ffmpeg here; skipped without ffmpeg
#[test]
fn a_turned_clip_plain_is_exported_as_players_show_it() {
    let dir = std::env::temp_dir().join(format!("afp-plain-turned-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let flat = dir.join("flat.mp4");
    let ffmpeg = |args: &[&str]| std::process::Command::new("ffmpeg").args(["-v", "error", "-y"]).args(args).status().is_ok_and(|s| s.success());
    if !ffmpeg(&["-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30:duration=1", "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "ultrafast", &flat.to_string_lossy()]) {
        eprintln!("no ffmpeg: skipped");
        return;
    }
    // A frame as players show it (turned as its file says), and as decoded (-noautorotate), luma at `size`
    let frame = |video: &std::path::Path, t: f64, raw: bool, size: &str| -> Vec<u8> {
        let mut c = std::process::Command::new("ffmpeg");
        c.args(["-v", "error", "-ss", &format!("{t}")]);
        if raw { c.arg("-noautorotate"); }
        c.arg("-i").arg(video).args(["-frames:v", "1", "-vf", &format!("scale={size},format=gray"), "-f", "rawvideo", "-"]);
        c.output().unwrap().stdout
    };
    let mse = |a: &[u8], b: &[u8]| a.iter().zip(b).map(|(x, y)| (*x as f64 - *y as f64).powi(2)).sum::<f64>() / a.len().max(1) as f64;
    let mut paths = vec![("pipes", "off")];
    if std::env::var_os("AFP_GPU_FFMPEG").is_some() { paths.push(("GPU path", "on")); } else { eprintln!("AFP_GPU_FFMPEG not set: the GPU path skipped"); }
    // Upside down (IMG_0608), held upright either way (IMG_0609: the picture shrank to 0.56 with edge fill round it)
    let mut failed = Vec::new();
    for ccw in [90, 180, 270] {
        let clip = dir.join(format!("turned{ccw}.mp4"));
        assert!(ffmpeg(&["-display_rotation", &ccw.to_string(), "-i", &flat.to_string_lossy(), "-c", "copy", &clip.to_string_lossy()]), "ffmpeg didn't tag the clip");
        let size = if ccw == 180 { "32:18" } else { "18:32" };
        let (shown, decoded) = (frame(&clip, 0.5, false, size), frame(&clip, 0.5, true, size));
        assert!(mse(&shown, &decoded) > 500.0, "the clip made isn't turned");
        for (name, gpu) in &paths {
            let out = dir.join(format!("{gpu}{ccw}"));
            let status = std::process::Command::new(env!("CARGO_BIN_EXE_gyroflow-export"))
                .args(["--gpu", gpu, "--lens-plain", "--denoise", "off", "--prores", "--force", "--out"]).arg(&out).arg(&clip).status().unwrap();
            assert!(status.success(), "{name}: gyroflow-export failed");
            let video = std::fs::read_dir(&out).unwrap().map(|e| e.unwrap().path()).find(|p| p.extension().is_some_and(|x| x == "mov")).unwrap();
            let got = frame(&video, 0.5, false, size);
            let (upright, turned) = (mse(&got, &shown), mse(&got, &decoded));
            eprintln!("tagged {ccw}, {name}: against the clip as shown {upright:.1}, as decoded {turned:.1}");
            // As shown, at its own scale: the encoder's and the pipes' frame-early difference on a moving picture (up
            // to ~250); the picture shrunk with edge fill round it (IMG_0609) is ~13600 away
            if !(upright * 10.0 < turned && upright < 1000.0) {
                failed.push(format!("tagged {ccw}, {name}: {upright:.1} from the clip as players show it, {turned:.1} from it unturned"));
            }
        }
    }
    let _ = std::fs::remove_dir_all(&dir);
    assert!(failed.is_empty(), "{}", failed.join("; "));
}

// A turned clip with no lens played as recorded for the denoise (IMG_0609, an iPhone held upright: its file says to
// show it turned 90°; Anton 2026-12-14: "turning denoise on makes the picture shrink about 2x, the margins edge fill"):
// the warp makes the file's turn, and each pixel of its output is read from the place it comes from in the frame as
// stored, at the frame's own scale (not fitted into the unturned frame's width), for 90, 180 and 270. A clip made by
// ffmpeg here, tagged with a turn; skipped without ffmpeg
#[test]
fn plain_turned_reads_each_pixel_from_where_it_was() {
    let dir = std::env::temp_dir().join(format!("afp-plain-turned-px-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let flat = dir.join("flat.mp4");
    let made = std::process::Command::new("ffmpeg").args(["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30:duration=1",
        "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "ultrafast"]).arg(&flat).status();
    if !made.is_ok_and(|s| s.success()) { eprintln!("no ffmpeg: skipped"); return; }
    let (iw, ih) = (640.0f32, 360.0f32);
    let mut failed = Vec::new();
    // ffmpeg's -display_rotation is counterclockwise; a player turns it clockwise by 360 minus it
    for ccw in [90, 180, 270] {
        let clip = dir.join(format!("turned{ccw}.mp4"));
        let ok = std::process::Command::new("ffmpeg").args(["-v", "error", "-y", "-display_rotation", &ccw.to_string(), "-i"]).arg(&flat)
            .args(["-c", "copy"]).arg(&clip).status().is_ok_and(|s| s.success());
        assert!(ok, "ffmpeg didn't tag the clip");
        let turn = (360 - ccw) % 360;
        let j = serde_json::json!({ "project": clip.to_string_lossy(), "lens": "plain", "input_width": 640, "input_height": 360, "start": 0.0 });
        let loaded = PlayerClip::load(&j).unwrap_or_else(|e| panic!("turned {turn}: {e}"));
        let c = loaded.clip(&j);
        let want_size = if turn == 180 { (640, 360) } else { (360, 640) };
        if c.output_size != want_size { failed.push(format!("turned {turn}: output {:?}, want {want_size:?}", c.output_size)); continue; }
        let (ow, oh) = (c.output_size.0 as f32, c.output_size.1 as f32);
        let tr = c.transform(c.frame_count / 2, c.output_size);
        let kp = &tr.kernel_params;
        let out_c = Vector2::new(kp.output_width as f32 / 2.0, kp.output_height as f32 / 2.0);
        let f = gyroflow_core::stabilization::projection::output_focal(kp);
        let out_f = Vector2::new(f.0, f.1);
        let mut worst = 0.0f32;
        for &(u, v) in &[(0.5f32, 0.5f32), (0.05, 0.05), (0.95, 0.08), (0.3, 0.7), (0.9, 0.9), (0.02, 0.6)] {
            let (x, y) = (u * ow, v * oh);
            // Where the output's (x, y) is in the frame as stored: the clockwise turn undone
            let want = match turn { 90 => Vector2::new(y, ih - x), 180 => Vector2::new(iw - x, ih - y), _ => Vector2::new(iw - y, x) };
            let src = Stabilization::undistort_coord(Vector2::new(x, y), kp, &tr.matrices, &c.params.distortion_model, c.params.digital_lens.as_ref(), &[], &out_c, &out_f);
            let d = src.map_or(f32::INFINITY, |s| (s - want).norm());
            worst = worst.max(d);
        }
        eprintln!("turned {turn}: at most {worst:.3} px from where it was");
        if worst > 1.0 { failed.push(format!("turned {turn}: {worst:.1} px from where it was")); }
    }
    let _ = std::fs::remove_dir_all(&dir);
    assert!(failed.is_empty(), "{}", failed.join("; "));
}
