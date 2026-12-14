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
    let clip = dir.join("turned.mp4");
    let ffmpeg = |args: &[&str]| std::process::Command::new("ffmpeg").args(["-v", "error", "-y"]).args(args).status().is_ok_and(|s| s.success());
    if !ffmpeg(&["-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30:duration=1", "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "ultrafast", &flat.to_string_lossy()])
        || !ffmpeg(&["-display_rotation", "180", "-i", &flat.to_string_lossy(), "-c", "copy", &clip.to_string_lossy()]) {
        eprintln!("no ffmpeg: skipped");
        return;
    }
    // A frame as players show it (turned as its file says), and as decoded (-noautorotate), 32x18 luma
    let frame = |video: &std::path::Path, t: f64, raw: bool| -> Vec<u8> {
        let mut c = std::process::Command::new("ffmpeg");
        c.args(["-v", "error", "-ss", &format!("{t}")]);
        if raw { c.arg("-noautorotate"); }
        c.arg("-i").arg(video).args(["-frames:v", "1", "-vf", "scale=32:18,format=gray", "-f", "rawvideo", "-"]);
        c.output().unwrap().stdout
    };
    let mse = |a: &[u8], b: &[u8]| a.iter().zip(b).map(|(x, y)| (*x as f64 - *y as f64).powi(2)).sum::<f64>() / a.len().max(1) as f64;
    let (shown, decoded) = (frame(&clip, 0.5, false), frame(&clip, 0.5, true));
    assert!(mse(&shown, &decoded) > 500.0, "the clip made isn't turned");
    let mut paths = vec![("pipes", "off")];
    if std::env::var_os("AFP_GPU_FFMPEG").is_some() { paths.push(("GPU path", "on")); } else { eprintln!("AFP_GPU_FFMPEG not set: the GPU path skipped"); }
    for (name, gpu) in paths {
        let out = dir.join(gpu);
        let status = std::process::Command::new(env!("CARGO_BIN_EXE_gyroflow-export"))
            .args(["--gpu", gpu, "--lens-plain", "--denoise", "off", "--prores", "--force", "--out"]).arg(&out).arg(&clip).status().unwrap();
        assert!(status.success(), "{name}: gyroflow-export failed");
        let video = std::fs::read_dir(&out).unwrap().map(|e| e.unwrap().path()).find(|p| p.extension().is_some_and(|x| x == "mov")).unwrap();
        let got = frame(&video, 0.5, false);
        let (upright, turned) = (mse(&got, &shown), mse(&got, &decoded));
        eprintln!("{name}: against the clip as shown {upright:.1}, as decoded {turned:.1}");
        assert!(upright * 10.0 < turned, "{name}: exported turned ({upright:.1} from the clip as players show it, {turned:.1} from it unturned)");
    }
    let _ = std::fs::remove_dir_all(&dir);
}
