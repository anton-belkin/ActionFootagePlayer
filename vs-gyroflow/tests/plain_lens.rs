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
