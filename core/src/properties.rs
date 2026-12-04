use crate::{
    canvas::*,
    ffi::*,
    live::{LiveRaster, Update},
    serialize,
    timelapse::events,
};
use proptest::prelude::*;
use std::{collections::BTreeMap, sync::Arc};
type Pixels = BTreeMap<(LayerId, u32, u32), ([u8; 4], [u8; 4])>;
fn apply(target: &mut Pixels, patches: &[DirtyPatchF]) {
    for p in patches {
        assert_eq!(p.color_rgba.len(), (p.width * p.height * 4) as usize);
        assert_eq!(p.color_rgba.len(), p.surface_rgba.len());
        for y in 0..p.height {
            for x in 0..p.width {
                let i = ((y * p.width + x) * 4) as usize;
                let key = (p.layer_id, p.x + x, p.y + y);
                let c: [u8; 4] = p.color_rgba[i..i + 4].try_into().unwrap();
                let aux: [u8; 4] = p.surface_rgba[i..i + 4].try_into().unwrap();
                assert!(c[..3].iter().all(|v| v <= &c[3]));
                if c[3] == 0 {
                    assert_eq!(aux, [0; 4]);
                    target.remove(&key);
                } else {
                    target.insert(key, (c, aux));
                }
            }
        }
    }
}
fn encoded(samples: &[(u8, u8, i8, i8, u16)]) -> Drawing {
    let mut doc = Drawing::default();
    for (i, &(layer, cap, x, y, flow)) in samples.iter().enumerate() {
        let id = LayerId::try_from(u32::from(layer) + 1).unwrap();
        if doc.layer(id).is_err() {
            doc.layers.push(LayerF {
                id,
                role: RoleF::ALL[layer as usize],
                finish: FinishF::ALL[layer as usize],
                visible: true,
            })
        }
        let n = crate::spray::Nozzle {
            distance_mm: 100 + u32::from(cap) * 30,
            tilt_mdeg: i32::from(y) * 1000,
            speed_mm_s: 0,
            pressure: flow,
            shake: 10000,
            cap: SprayCapF::ALL[cap as usize],
            assisted: false,
            layer: id,
        };
        let p = crate::math::Vec2::new(f32::from(x) / 400., f32::from(y) / 400.);
        let mut painter = crate::spray::Painter::begin(i as u32, p, i as u32 * 16);
        let b = painter.advance(
            p,
            n,
            i as u32 * 16,
            0,
            true,
            &crate::spray::restore_cells(&doc, usize::MAX).unwrap(),
        );
        let color = crate::palette::color(layer + 3);
        doc.strokes.push(Arc::new(StrokeF {
            layer_id: id,
            start_ms: i as u32 * 16,
            cap: n.cap,
            color,
            marks: b.marks,
        }));
        doc.canvas_ms = i as u32 * 16;
    }
    doc
}
fn samples() -> impl Strategy<Value = Vec<(u8, u8, i8, i8, u16)>> {
    prop::collection::vec(
        (0..6u8, 0..5u8, -70..70i8, -70..70i8, 1000..=10000u16),
        1..10,
    )
}
fn snapshot_pixels(live: &LiveRaster) -> Pixels {
    let snapshot = live.snapshot(local_frame().into(), 0).unwrap();
    let mut pixels = Pixels::new();
    apply(&mut pixels, &snapshot.patches);
    pixels
}

fn replay_pixels(doc: &Drawing) -> Pixels {
    let replay = LiveRaster::replay(doc, &events(doc), doc.canvas_ms).unwrap();
    snapshot_pixels(&replay)
}

#[test]
fn forward_wall_replay_and_backward_seeks_match_the_stateless_two_planes() {
    let work = crate::work::tests::work();
    let id = WorkId::try_from("replay".to_owned()).unwrap();
    let player = work.clone().wall_replay_player(id.clone());
    let mut pixels = Pixels::new();
    let mut last = None;
    for t in [
        0,
        1,
        17,
        42,
        100,
        105,
        221,
        400,
        1000,
        2080,
        2080,
        2078,
        8,
        6,
        0,
        u32::MAX,
    ] {
        let f = player.advance_to(t).unwrap();
        let reference = work.wall_replay_frame(id.clone(), t).unwrap();
        assert_eq!(
            (f.view, &f.layers, f.complete, f.canvas_ms),
            (
                reference.view,
                &reference.layers,
                reference.complete,
                reference.canvas_ms
            )
        );
        assert_eq!(f.reset_surface, last.is_none_or(|ms| f.t_ms < ms));
        if last == Some(f.t_ms) {
            assert!(f.patches.is_empty());
        }
        if f.reset_surface {
            pixels.clear();
        }
        apply(&mut pixels, &f.patches);
        let mut full = Pixels::new();
        apply(&mut full, &reference.patches);
        assert!(pixels == full, "wall replay at {t}");
        last = Some(f.t_ms);
    }
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(64))]

    #[test]
    fn patches_equal_full_render(mut input in samples()) {
        // Start with a close, high-pressure flare that drips on the first sample.
        input.insert(0, (5, 0, 0, 45, 10_000));
        let full = encoded(&input);
        let mut doc = Drawing { layers: full.layers.clone(), ..Drawing::default() };
        let mut live = LiveRaster::default();
        let mut pixels = Pixels::new();

        for (index, stroke) in full.strokes.into_iter().enumerate() {
            let mut stroke = (*stroke).clone();
            stroke.start_ms = doc.canvas_ms + index as u32 * 7;
            doc.canvas_ms = stroke.start_ms;
            doc.strokes.push(Arc::new(stroke));
            let old_view = live.view;
            let patches = live.update(&doc, Update::Append { stroke: index, from: 0 }, 0).unwrap();
            if live.view != old_view {
                pixels.clear();
            }
            apply(&mut pixels, &patches);
            prop_assert_eq!(&pixels, &snapshot_pixels(&live));

            // The small fixture fits in one sweep. All pixels now share one drying time.
            doc.canvas_ms += 100;
            apply(&mut pixels, &live.update(&doc, Update::Idle, 0).unwrap());
            prop_assert_eq!(&pixels, &replay_pixels(&doc));
        }

        doc.canvas_ms += 400;
        apply(&mut pixels, &live.update(&doc, Update::Idle, 0).unwrap());
        prop_assert_eq!(pixels, replay_pixels(&doc));
    }

    #[test]
    fn gfxc_round_trip(input in samples()) {
        let drawing = encoded(&input);
        let bytes = serialize::encode(&drawing).unwrap();
        let decoded = serialize::decode(&bytes).unwrap();
        prop_assert_eq!(&decoded, &drawing);
        prop_assert_eq!(serialize::encode(&decoded).unwrap(), bytes);
    }

    #[test]
    fn arbitrary_input_is_total(data in prop::collection::vec(any::<u8>(), 0..2048)) {
        if let Ok(drawing) = serialize::decode(&data) {
            prop_assert_eq!(serialize::encode(&drawing).unwrap(), data);
        }
    }

    #[test]
    fn arbitrary_content_with_matching_crc(
        input in samples(), offset in any::<usize>(), replacement in any::<u8>()
    ) {
        let mut data = serialize::encode(&encoded(&input)).unwrap();
        let end = data.len() - 4;
        let payload_index = 12 + offset % (end - 12);
        data[payload_index] = replacement;
        let crc = serialize::crc32(&data[..end]);
        data[end..].copy_from_slice(&crc.to_le_bytes());
        if let Ok(drawing) = serialize::decode(&data) {
            prop_assert_eq!(serialize::encode(&drawing).unwrap(), data);
        }
    }

    #[test]
    fn monotonic_light_and_age(
        a in 0..=1000u32, b in 0..=1000u32, elevation in -12000..12000i32,
        age in any::<u32>(), later in any::<u32>(), hearts in 0..200u32, fires in 0..80u32
    ) {
        let dark = crate::scene::compute_lighting_state(a.min(b), elevation);
        let bright = crate::scene::compute_lighting_state(a.max(b), elevation);
        prop_assert!(dark.ambient_bps <= bright.ambient_bps);
        prop_assert!(dark.bloom_bps >= bright.bloom_bps);
        prop_assert!(dark.uv_bps >= bright.uv_bps);
        let age = u64::from(age);
        let before = crate::scene::compute_wall_freshness(0, hearts, fires, false, age);
        let after = crate::scene::compute_wall_freshness(0, hearts, fires, false, age + u64::from(later));
        prop_assert!(after.opacity_bps <= before.opacity_bps);
    }

    #[test]
    fn injected_link_is_rejected(
        kind in prop::sample::select(vec![1, 2, 3, 4, 17, 18, 19]),
        mut raw in prop::collection::vec(any::<u8>(), 0..132),
        bad in prop::sample::select(vec![b'\n', b'\r', 0, 255, b'/', b'\\', b'%', b'?', b'#', b' '])
    ) {
        raw.push(bad);
        prop_assert!(crate::geo::external_url(kind, raw).is_err());
    }
}
