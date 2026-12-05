use graffix_core::{
    engine::Engine,
    ffi::*,
    work::{SavedWork, WallMaterialF},
};
use proptest::prelude::*;
use std::sync::Arc;
fn v(x: f32, y: f32, z: f32) -> Vec3F {
    Vec3F { x, y, z }
}
fn input(spraying: bool, ms: u32) -> FrameInputF {
    FrameInputF {
        camera_position: v(0., 0., 0.),
        ray_origin: v(0., 0., 0.),
        ray_dir: v(0., 0., 1.),
        plane_upserts: vec![],
        plane_removals: vec![],
        lidar_center_depth_m: None,
        tracking: TrackingStateF::Normal,
        spraying,
        dt_seconds: ms as f32 / 1000.,
        pressure_bps: 10000,
        tilt_mdeg: 0,
        material: WallMaterialF::Concrete,
        cap: SprayCapF::NYFat,
        finish: FinishF::Matte,
        layer_id: LayerId::BASE,
        ambient_lux: None,
        sun_elevation_mdeg: None,
    }
}
fn locked() -> Arc<Engine> {
    locked_at(0.2)
}
fn locked_at(distance_m: f32) -> Arc<Engine> {
    let e = Engine::new();
    let mut i = input(false, 0);
    i.plane_upserts.push(PlaneObservationF {
        id: 1,
        center: v(0., 0., distance_m),
        normal: v(0., 0., -1.),
        axis_u: v(1., 0., 0.),
        half_extent_u: 1.,
        half_extent_v: 1.,
    });
    assert_eq!(e.tick(i).unwrap().aimed_wall_id, Some(1));
    assert_eq!(e.lock_aimed(), Some(1));
    e
}
#[test]
fn wall_tracking_and_atomic_corrupt_load() {
    let e = Engine::new();
    assert_eq!(e.serialize_canvas(), Err(CoreError::NoWallLocked));
    assert_eq!(e.tick(input(true, 16)).unwrap().dabs_added, 0);
    let e = locked();
    e.tick(input(true, 16)).unwrap();
    let before = e.serialize_canvas().unwrap();
    let mut unknown = input(true, 16);
    unknown.layer_id = LayerId::try_from(99).unwrap();
    assert!(matches!(e.tick(unknown), Err(CoreError::InvalidInput)));
    assert_eq!(e.serialize_canvas().unwrap(), before);
    assert!(e.load_canvas(before[..22].to_vec()).is_err());
    assert_eq!(e.serialize_canvas().unwrap(), before);
    let mut i = input(true, 16);
    i.tracking = TrackingStateF::Limited;
    let o = e.tick(i).unwrap();
    assert!(!o.stroke_active);
    assert_eq!((o.dabs_added, o.audio.hiss_bps), (0, 0));
    let mut i = input(true, 0);
    i.plane_removals.push(1);
    assert!(e.tick(i).unwrap().locked_wall_id.is_none());
}
#[test]
fn a_new_press_at_a_distant_wall_point_starts_at_zero_speed() {
    let e = locked_at(0.3);
    e.set_mode(SprayModeF::Real);
    let mut released = input(false, 16);
    released.ray_origin.x = -0.6;
    e.tick(released).unwrap();
    e.shake_with_impulse(10_000);
    let mut frame = input(true, 16);
    frame.ray_origin.x = 0.6;
    e.tick(frame).unwrap();
    let first = e.canvas_snapshot().strokes[0].marks[0];
    assert_eq!(first.flow_bps, 4444);
}

#[test]
fn controlled_passes_produce_calibrated_drips_through_the_engine() {
    for (speed_mm_s, distance_m, samples, expected) in [
        (500, 0.2, 5, 0),
        (150, 0.2, 17, 1),
        (500, 0.12, 5, 1),
        (500, 0.4, 5, 0),
    ] {
        let e = locked_at(distance_m);
        e.set_mode(SprayModeF::Real);
        e.shake_with_impulse(10_000);
        let step_m = speed_mm_s as f32 * 0.000016;
        let mut approach = input(false, 0);
        approach.ray_origin.y = -step_m;
        e.tick(approach).unwrap();
        for i in 0..samples {
            e.shake_with_impulse(8);
            let mut frame = input(true, 16);
            frame.ray_origin.y = i as f32 * step_m;
            let dabs = e.tick(frame).unwrap().dabs_added;
            assert_eq!(dabs, if i > 0 && distance_m == 0.12 { 2 } else { 1 });
        }
        let snapshot = e.canvas_snapshot();
        let drips = snapshot.strokes[0]
            .marks
            .iter()
            .filter(|m| m.kind == MarkKindF::Drip)
            .count();
        assert_eq!(drips, expected, "{speed_mm_s} mm/s at {distance_m} m");
    }
}
#[test]
fn pressure_tilt_idle_sensory_and_shake_clock() {
    let e = locked();
    e.set_mode(SprayModeF::Real);
    e.shake_with_impulse(10000);
    let mut i = input(true, 0);
    i.tilt_mdeg = 45000;
    let o = e.tick(i.clone()).unwrap();
    assert_eq!(o.dabs_added, 1);
    assert_eq!(
        (o.audio.rattle_bps, o.audio.hiss_bps, o.audio.pitch_hz),
        (10000, 10000, 1800)
    );
    assert_eq!(
        (o.audio.frame_id, o.audio.canvas_ms),
        (o.frame_id, o.canvas_ms)
    );
    let m = e.canvas_snapshot().strokes[0].marks[0];
    assert_eq!((m.side_mm, m.up_mm, m.down_mm), (36, 90, 36));
    let held = e.tick(input(true, 8)).unwrap();
    assert_eq!(held.dabs_added, 0);
    assert_eq!(
        (
            held.audio.hiss_bps,
            held.audio.pitch_hz,
            held.audio.haptic_bps
        ),
        (o.audio.hiss_bps, o.audio.pitch_hz, o.audio.haptic_bps)
    );
    assert_eq!(held.audio.rattle_bps, 0);
    assert!(held.spray.spraying);
    let release = e.tick(input(false, 8)).unwrap();
    assert_eq!(
        (release.audio.hiss_bps, release.audio.haptic_bps),
        (8000, 0)
    );
    assert_eq!(release.spray.shake_level, 0.9992);
    let o = e.tick(input(false, 100)).unwrap();
    assert_eq!(o.audio.hiss_bps, 0);
    for _ in 0..199 {
        e.tick(input(false, 100)).unwrap();
    }
    assert_eq!(e.shake_level(), 0.);
    i.pressure_bps = 0;
    assert_eq!(e.tick(i).unwrap().dabs_added, 0);
}
#[test]
fn zero_flow_sample_keeps_its_distance_and_is_distinct_from_an_idle_frame() {
    let engine = locked();
    engine.set_mode(SprayModeF::Real);
    assert!(engine.tick(input(true, 0)).unwrap().audio.hiss_bps > 0);
    let mut low_pressure = input(true, 16);
    low_pressure.pressure_bps = 1;
    let sampled = engine.tick(low_pressure).unwrap();
    assert_eq!(
        (
            sampled.dabs_added,
            sampled.audio.hiss_bps,
            sampled.audio.pitch_hz
        ),
        (0, 0, 1800)
    );
    let idle = engine.tick(input(false, 0)).unwrap();
    assert_eq!((idle.audio.hiss_bps, idle.audio.pitch_hz), (0, 0));
}

#[test]
fn missing_sun_uses_lux_and_missing_observations_retain_the_last_light() {
    let engine = Engine::new();
    let first = engine.tick(input(false, 0)).unwrap().lighting;
    assert_eq!(
        (first.ambient_bps, first.bloom_bps, first.uv_bps),
        (6750, 5000, 5000)
    );
    for lux in (0..=1001).chain([u32::MAX]) {
        let mut frame = input(false, 0);
        frame.ambient_lux = Some(lux);
        let actual = engine.tick(frame).unwrap().lighting;
        assert_eq!(u32::from(actual.bloom_bps), 10000 - 10 * lux.min(1000));
        assert_eq!(engine.tick(input(false, 0)).unwrap().lighting, actual);
    }
}

#[test]
fn sparse_drying_clock_and_final_zero() {
    let e = locked();
    let a = e.tick(input(true, 0)).unwrap();
    assert!(!a.patches.is_empty());
    let b = e.tick(input(false, 99)).unwrap();
    assert_eq!(a.revision, b.revision);
    assert!(b.patches.is_empty());
    let dry = e.tick(input(false, 1)).unwrap();
    assert!(dry.revision > a.revision);
    assert_ne!(dry.patches.len(), 0);
    let orig = e.render_live_canvas().unwrap().unwrap();
    for _ in 0..45 {
        e.tick(input(false, 100)).unwrap();
    }
    let full = e.full_patches().unwrap();
    for p in &full.patches {
        assert!(p
            .surface_rgba
            .as_chunks::<4>()
            .0
            .iter()
            .all(|px| *px == [0, 0, 0, 0]))
    }
    assert_eq!(e.render_live_canvas().unwrap().unwrap().rgba, orig.rgba);
    assert!(e.tick(input(false, 100)).unwrap().patches.is_empty());
}
#[test]
fn layer_capacity_and_timed_wall_replay() {
    let e = locked();
    for _ in 1..32 {
        e.add_layer(RoleF::Tag, FinishF::Chrome).unwrap();
    }
    let before = e.full_patches().unwrap();
    assert_eq!(
        e.add_layer(RoleF::Tag, FinishF::Gloss),
        Err(CoreError::CapacityReached)
    );
    assert_eq!(e.full_patches().unwrap(), before);
    e.select_layer(LayerId::BASE).unwrap();
    let start = e.tick(input(true, 0)).unwrap();
    let mut i = input(true, 100);
    i.ray_origin.x = 0.08;
    let end = e.tick(i).unwrap();
    assert_eq!(end.dabs_added, 7);
    let id = WorkId::try_from("piece".to_string()).unwrap();
    let w = SavedWork::new(e.serialize_canvas().unwrap()).unwrap();
    let last = w.wall_replay_frame(id.clone(), u32::MAX).unwrap();
    assert!(last.complete);
    assert_eq!(last.t_ms, end.canvas_ms);
    let first = w.wall_replay_frame(id.clone(), start.canvas_ms).unwrap();
    assert!(!first.complete);
    assert_ne!(last.patches, first.patches);
    assert_eq!(last, w.wall_replay_frame(id, end.canvas_ms).unwrap());
    assert_eq!(e.full_patches().unwrap().revision, end.revision);
}
proptest! {
    #![proptest_config(ProptestConfig::with_cases(48))]

    #[test]
    fn undo_redo_returns_identical_drawing_and_surfaces(
        points in prop::collection::vec((-12..12i8, 0..6usize), 1..9)
    ) {
        let engine = locked();
        let mut snapshots = vec![];
        for (x, finish_index) in points {
            let finish = FinishF::ALL[finish_index];
            let mut frame = input(true, 0);
            frame.layer_id = engine.add_layer(RoleF::Tag, finish).unwrap();
            frame.ray_origin.x = f32::from(x) * 0.01;
            frame.finish = finish;
            engine.tick(frame).unwrap();
            engine.tick(input(false, 0)).unwrap();
            snapshots.push(engine.serialize_canvas().unwrap());
        }
        let original = engine.full_patches().unwrap();
        let end = engine.serialize_canvas().unwrap();
        for bytes in snapshots.iter().rev() {
            prop_assert_eq!(engine.serialize_canvas().unwrap(), bytes.clone());
            prop_assert!(engine.undo().unwrap());
            prop_assert!(engine.undo().unwrap());
        }
        for bytes in snapshots {
            prop_assert!(engine.redo().unwrap());
            prop_assert!(engine.redo().unwrap());
            prop_assert_eq!(engine.serialize_canvas().unwrap(), bytes);
        }
        let mut restored = engine.full_patches().unwrap();
        for patch in &mut restored.patches {
            patch.revision = original.revision;
        }
        prop_assert_eq!(restored.patches, original.patches);
        prop_assert_eq!(end, engine.serialize_canvas().unwrap());
    }
}

#[test]
fn reward_ink_reticle_selection_and_title_survive_layout_history() {
    let engine = locked();
    let accent = engine.add_layer(RoleF::Accent, FinishF::Chrome).unwrap();
    assert_eq!(engine.selected_layer(), Some(accent));
    let rgb = ColorF {
        r: 79,
        g: 145,
        b: 168,
        a: 255,
    };
    engine.set_spray_color_rgb(rgb).unwrap();
    assert_eq!(
        engine.set_spray_color_rgb(ColorF { a: 12, ..rgb }),
        Err(CoreError::InvalidInput)
    );
    assert!(matches!(
        engine.tick(input(true, 16)),
        Err(CoreError::InvalidInput)
    ));
    let mut i = input(true, 16);
    i.layer_id = accent;
    i.finish = FinishF::Chrome;
    i.cap = SprayCapF::Needle;
    i.tilt_mdeg = 18000;
    i.material = WallMaterialF::MetalShutter;
    let frame = engine.tick(i.clone()).unwrap();
    let cone = graffix_core::engine::preview_flare_cone(i.cap, 200, i.tilt_mdeg);
    assert_eq!(frame.flare_cone, Some(cone));
    assert_eq!(
        (frame.selected_layer_id, frame.material),
        (Some(accent), i.material)
    );
    let stroke = &engine.canvas_snapshot().strokes[0];
    assert_eq!(
        (stroke.color, stroke.layer_id, stroke.cap),
        (rgb, accent, i.cap)
    );
    let m = stroke.marks[0];
    assert_eq!(
        (m.side_mm, m.up_mm, m.down_mm),
        (cone.side_mm, cone.up_mm, cone.down_mm)
    );
    engine.remove_layer(accent).unwrap();
    engine.set_title("雨の鉄扉".into()).unwrap();
    assert!(engine.undo().unwrap());
    assert_eq!(engine.selected_layer(), Some(accent));
    let title = "雨の鉄扉".as_bytes();
    assert!(engine
        .serialize_canvas()
        .unwrap()
        .windows(title.len())
        .any(|w| w == title));
    assert!(engine.redo().unwrap());
    assert_eq!(engine.selected_layer(), Some(LayerId::BASE));
    assert!(engine
        .serialize_canvas()
        .unwrap()
        .windows(title.len())
        .any(|w| w == title));
    engine.remove_layer(LayerId::BASE).unwrap();
    assert_eq!(
        engine.tick(input(false, 0)).unwrap().selected_layer_id,
        None
    );
}

type Planes = std::collections::BTreeMap<LayerId, Vec<[u8; 8]>>;

fn apply_patches(pixels: &mut Planes, surface: &CanvasSurfaceF) {
    pixels.retain(|id, _| surface.layers.iter().any(|layer| layer.id == *id));
    let Some(view) = &surface.view else {
        pixels.clear();
        return;
    };
    for layer in &surface.layers {
        pixels
            .entry(layer.id)
            .or_insert_with(|| vec![[0; 8]; (view.width_px * view.height_px) as usize]);
    }
    for p in &surface.patches {
        assert_eq!(p.revision, surface.revision);
        let plane = pixels.get_mut(&p.layer_id).unwrap();
        for row in 0..p.height {
            let start = ((p.y + row) * view.width_px + p.x) as usize;
            for (col, pixel) in plane[start..start + p.width as usize]
                .iter_mut()
                .enumerate()
            {
                let i = ((row * p.width) as usize + col) * 4;
                pixel[..4].copy_from_slice(&p.color_rgba[i..i + 4]);
                pixel[4..].copy_from_slice(&p.surface_rgba[i..i + 4]);
            }
        }
    }
}

#[test]
fn coalesced_wet_edits_match_snapshot_even_after_dropped_frames() {
    let mut merged = 0;
    let mut gaps = 0;
    for seed in 1..=4u32 {
        let engine = locked();
        let mut state = seed;
        let mut draw = || {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            state >> 8
        };
        let mut pixels = Planes::new();
        let mut seen = 0;
        let mut previous_view = None;
        for step in 0..160 {
            for _ in 0..draw() % 4 {
                let layers = engine.layers();
                let id = layers
                    .get(draw() as usize % layers.len().max(1))
                    .map(|l| l.id);
                match (draw() % 8, id) {
                    (0 | 1, _) => {
                        engine.undo().unwrap();
                    }
                    (2, _) => {
                        engine.redo().unwrap();
                    }
                    (3, Some(id)) => {
                        engine.set_layer_visible(id, draw() % 2 == 0).unwrap();
                    }
                    (4, _) if layers.len() < 3 => {
                        engine.add_layer(RoleF::Tag, FinishF::Matte).unwrap();
                    }
                    (5, Some(id)) => {
                        engine.remove_layer(id).unwrap();
                    }
                    (6, Some(id)) => {
                        engine.move_layer(id, 0).unwrap();
                    }
                    _ => {}
                }
            }
            let mut i = input(draw() % 3 != 0, [0, 8, 16, 100][draw() as usize % 4]);
            i.ray_origin.x = (draw() % 9) as f32 * 0.024;
            if let Some(id) = engine.selected_layer() {
                i.layer_id = id;
            }
            let frame = engine.tick(i).unwrap();
            if step % 23 == 13 {
                continue;
            }
            let snapshot = engine.full_patches().unwrap();
            if frame.base_revision != seen || frame.view != previous_view || frame.reset_surface {
                gaps += u32::from(frame.base_revision != seen);
                pixels.clear();
                apply_patches(&mut pixels, &snapshot);
            } else {
                merged += u32::from(frame.revision > seen + 1);
                let delta = CanvasSurfaceF {
                    revision: frame.revision,
                    view: frame.view,
                    layers: frame.layers.clone(),
                    patches: frame.patches,
                };
                apply_patches(&mut pixels, &delta);
            }
            seen = frame.revision;
            previous_view = frame.view;
            let mut reference = Planes::new();
            apply_patches(&mut reference, &snapshot);
            assert!(pixels == reference, "seed {seed} step {step}");
            assert_eq!(
                (snapshot.revision, snapshot.view, snapshot.layers),
                (seen, previous_view, frame.layers)
            );
        }
    }
    assert!(merged > 0 && gaps > 0);
    eprintln!("640 ticks, {merged} multi-revision deltas, {gaps} genuine gaps");
}

#[test]
fn idle_tick_cost_after_strokes_and_layout_edits() {
    let engine = locked();
    let mut press = input(true, 0);
    press.cap = SprayCapF::Needle;
    let idle = input(false, 0);
    for _ in 0..4000 {
        engine.tick(press.clone()).unwrap();
        engine.tick(idle.clone()).unwrap();
    }
    for i in 0..2000 {
        engine.set_layer_visible(LayerId::BASE, i % 2 == 0).unwrap();
    }
    engine.tick(idle.clone()).unwrap();
    // Let the wall dry, then run at display cadence including the periodic drying sweep.
    for _ in 0..50 {
        engine.tick(input(false, 100)).unwrap();
    }
    let idle = input(false, 8);
    let mut times = Vec::new();
    for _ in 0..101 {
        let start = std::time::Instant::now();
        std::hint::black_box(engine.tick(idle.clone()).unwrap());
        times.push(start.elapsed());
    }
    times.sort();
    eprintln!(
        "4,000 strokes + 2,000 layout edits, idle tick median {:?}, p95 {:?}",
        times[50], times[95]
    );
    assert!(times[95] < std::time::Duration::from_millis(1));
}
