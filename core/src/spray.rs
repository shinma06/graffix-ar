//! Sensor-quantized samples, per-layer pooling and resolved wire marks.
use crate::canvas::Drawing;
use crate::ffi::*;
use crate::math::Vec2;
use graffix_verified::spray_physics::{self, Cone, DripStep, Sensory};
use std::collections::BTreeMap;

pub fn spray_distance_gain(distance_mm: u32) -> u16 {
    spray_physics::distance_gain(distance_mm)
}
pub fn spray_agitation(previous: u16, impulse: u16, dt_ms: u32) -> u16 {
    spray_physics::agitation(previous, impulse, dt_ms)
}
pub fn spray_deposition(
    distance_mm: u32,
    speed_mm_s: u32,
    pressure: u16,
    shake: u16,
    cap: u8,
    assisted: bool,
) -> u16 {
    spray_physics::deposition(distance_mm, speed_mm_s, pressure, shake, cap, assisted)
}
pub fn spray_flare_cone(distance_mm: u32, tilt_mdeg: i32, cap: u8) -> Cone {
    spray_physics::flare_cone(distance_mm, tilt_mdeg, cap)
}
pub fn spray_drip_step(previous: u16, flow: u16, distance_mm: u32, dt_ms: u32) -> DripStep {
    spray_physics::drip_step(previous, flow, distance_mm, dt_ms)
}
pub fn spray_wetness(initial: u8, painted_ms: u32, canvas_ms: u32) -> u8 {
    spray_physics::wetness(initial, painted_ms, canvas_ms)
}
pub fn spray_sensory(
    flow: u16,
    gain: u16,
    impulse: u16,
    cap: u8,
    assisted: bool,
    previous_hiss: u16,
    dt_ms: u32,
) -> Sensory {
    spray_physics::sensory(flow, gain, impulse, cap, assisted, previous_hiss, dt_ms)
}
pub type CellKey = (LayerId, i32, i32);
pub type Cells = BTreeMap<CellKey, (u16, u32)>;

fn cell(layer: LayerId, uv: Vec2) -> CellKey {
    (
        layer,
        (f64::from(uv.x) * 25.).floor() as i32,
        (f64::from(uv.y) * 25.).floor() as i32,
    )
}
pub fn restore_cells(doc: &Drawing, max_cells: usize) -> Result<Cells, CoreError> {
    let mut cells = Cells::new();
    // A file may contain overlapping stroke times. Per-cell events are replayed in wire time order.
    for event in crate::timelapse::ordered(doc) {
        let s = &doc.strokes[event.stroke];
        let m = s.marks[event.mark];
        if m.kind != MarkKindF::Dab {
            continue;
        }
        let key = cell(s.layer_id, Vec2::new(m.u_m, m.v_m));
        let (previous, time) = cells.get(&key).copied().unwrap_or_default();
        let distance = (u32::from(m.softness_bps.saturating_sub(1500)) / 2).clamp(100, 3000);
        let step = spray_drip_step(
            previous,
            m.flow_bps,
            distance,
            event.time.saturating_sub(time),
        );
        if cells.len() >= max_cells && !cells.contains_key(&key) {
            return Err(CoreError::CapacityReached);
        }
        cells.insert(key, (step.remainder, event.time));
    }
    Ok(cells)
}
#[derive(Clone, Copy, Debug)]
pub struct Nozzle {
    pub distance_mm: u32,
    pub tilt_mdeg: i32,
    pub speed_mm_s: u32,
    pub pressure: u16,
    pub shake: u16,
    pub cap: SprayCapF,
    pub assisted: bool,
    pub layer: LayerId,
}
#[derive(Clone, Copy, Debug)]
pub struct Painter {
    pub start_ms: u32,
    pub deposited: bool,
    previous: Vec2,
    last_ms: u32,
    flow_remainder: u32,
    seed: u32,
}
#[derive(Default)]
pub struct Batch {
    pub marks: Vec<MarkF>,
    pub cells: Cells,
    pub dabs: u32,
    pub flow: u16,
    pub gain: u16,
}
// One tick covers at most 100 ms plus the previous fractional interval (<16 ms).
fn sample_steps(first: bool, spatial: bool, distance_steps: u32, elapsed: u32) -> (u32, u32) {
    if first {
        (1, 0)
    } else if spatial {
        (distance_steps.min(64), elapsed)
    } else {
        let steps = elapsed / 16;
        (steps, steps * 16)
    }
}

fn interval_mass(flow: u16, covered_ms: u32, remainder: &mut u32) -> u32 {
    let weighted = u32::from(flow) * covered_ms + *remainder;
    *remainder = weighted % 16;
    weighted / 16
}

// Integer error accumulation produces the same floor(mass * i / steps) prefixes
// without two divisions per dab. The final carry is zero after a full period.
struct Doses {
    steps: u32,
    whole: u16,
    extra: u32,
    carry: u32,
}

impl Doses {
    fn new(mass: u32, steps: u32) -> Self {
        Self {
            steps,
            whole: (mass / steps) as u16,
            extra: mass % steps,
            carry: 0,
        }
    }

    fn next(&mut self) -> u16 {
        self.carry += self.extra;
        if self.carry >= self.steps {
            self.carry -= self.steps;
            self.whole + 1
        } else {
            self.whole
        }
    }
}

fn mist_dose(dose: u16, spatial: bool) -> Option<u16> {
    let mist = dose / 12;
    (mist > 0 && (!spatial || mist >= 7)).then_some(mist)
}

impl Painter {
    pub fn begin(ordinal: u32, uv: Vec2, now: u32) -> Self {
        Self {
            start_ms: now,
            deposited: false,
            previous: uv,
            last_ms: now,
            flow_remainder: 0,
            seed: ordinal,
        }
    }
    fn words(&mut self) -> [u32; 8] {
        std::array::from_fn(|_| {
            self.seed = self.seed.wrapping_mul(1664525).wrapping_add(1013904223);
            self.seed
        })
    }
    pub fn advance(&mut self, uv: Vec2, n: Nozzle, now: u32, first: bool, cells: &Cells) -> Batch {
        let cap = n.cap as u8;
        let shape = spray_flare_cone(n.distance_mm, n.tilt_mdeg, cap);
        let flow = spray_deposition(
            n.distance_mm,
            n.speed_mm_s,
            n.pressure,
            n.shake,
            cap,
            n.assisted,
        );
        let mut batch = Batch::default();
        let elapsed = now - self.last_ms;
        let minor_mm = shape.side_mm.min(shape.up_mm).min(shape.down_mm);
        let spacing_mm = (0.35 * f32::from(minor_mm)).max(3.5);
        let distance_mm = (uv - self.previous).len() * 1000.;
        let time_steps = elapsed / 16;
        let distance_steps = (distance_mm / spacing_mm).ceil() as u32;
        let spatial = distance_mm >= spacing_mm && distance_steps > time_steps;
        if !first && (elapsed == 0 || (!spatial && time_steps == 0)) {
            return batch;
        }
        // Preserve the 16 ms clock when slow. Moving across a footprint can flush a
        // fractional interval; its mass, including the integer remainder, is conserved.
        let (steps, covered_ms) = sample_steps(first, spatial, distance_steps, elapsed);
        let mass = if first {
            u32::from(flow)
        } else {
            interval_mass(flow, covered_ms, &mut self.flow_remainder)
        };
        let start = self.previous;
        let delta = uv - start;
        batch.flow = flow;
        batch.gain = spray_distance_gain(n.distance_mm);
        let mut doses = Doses::new(mass, steps);
        for i in 1..=steps {
            let fraction = if first {
                1.
            } else {
                (covered_ms as f32 / elapsed as f32) * (i as f32 / steps as f32)
            };
            let point = start + delta * fraction;
            let at = self.last_ms + covered_ms * i / steps;
            let dose = doses.next();
            self.sample(point, n, at, (shape, dose, spatial), cells, &mut batch);
            self.previous = point;
        }
        self.last_ms += covered_ms;
        batch
    }
    fn sample(
        &mut self,
        uv: Vec2,
        n: Nozzle,
        now: u32,
        (shape, dose, spatial): (Cone, u16, bool),
        cells: &Cells,
        b: &mut Batch,
    ) {
        if dose == 0 {
            return;
        }
        let words = self.words();
        let dab = MarkF {
            kind: MarkKindF::Dab,
            offset_ms: now - self.start_ms,
            u_m: uv.x,
            v_m: uv.y,
            side_mm: shape.side_mm,
            up_mm: shape.up_mm,
            down_mm: shape.down_mm,
            flow_bps: dose,
            softness_bps: (1500 + 2 * n.distance_mm.clamp(100, 3000)) as u16,
        };
        let key = cell(n.layer, uv);
        let (previous, time) = b
            .cells
            .get(&key)
            .or_else(|| cells.get(&key))
            .copied()
            .unwrap_or_default();
        let step = spray_drip_step(previous, dose, n.distance_mm, now.saturating_sub(time));
        b.cells.insert(key, (step.remainder, now));
        b.marks.push(dab);
        b.dabs += 1;
        for pair in words[..usize::from(step.count) * 2].as_chunks::<2>().0 {
            b.marks.push(MarkF {
                kind: MarkKindF::Drip,
                side_mm: (1 + (pair[1] >> 30)) as u16,
                up_mm: 0,
                down_mm: (10 + pair[0] % 61) as u16,
                softness_bps: 0,
                ..dab
            });
        }
        // A separate 1 mm speck below half an RGBA8 level cannot be seen, even
        // at full coverage with the thin-film gain. Preserve normal spray timing.
        let Some(mist_flow) = mist_dose(dose, spatial) else {
            return;
        };
        for pair in words[4..].as_chunks::<2>().0 {
            let u = (i64::from(pair[0] % 2001) - 1000) * i64::from(dab.side_mm) / 800;
            let t = i64::from(pair[1] % 2001) - 1000;
            let v = t * i64::from(if t < 0 { dab.down_mm } else { dab.up_mm }) / 800;
            let mist = MarkF {
                kind: MarkKindF::Mist,
                u_m: uv.x + u as f32 / 1000.,
                v_m: uv.y + v as f32 / 1000.,
                side_mm: 1,
                up_mm: 1,
                down_mm: 1,
                flow_bps: mist_flow,
                softness_bps: 0,
                ..dab
            };
            if mist.u_m.abs() <= 1000. && mist.v_m.abs() <= 1000. {
                b.marks.push(mist)
            }
        }
    }
}
#[cfg(kani)]
mod proofs {
    use super::*;

    #[kani::proof]
    fn spatial_substeps_are_bounded() {
        let distance_steps: u32 = kani::any();
        let elapsed: u32 = kani::any();
        kani::assume(distance_steps > elapsed / 16);
        let (steps, covered) = sample_steps(false, true, distance_steps, elapsed);
        assert!(steps > 0 && steps <= 64 && steps <= distance_steps);
        assert_eq!(covered, elapsed);
    }

    #[kani::proof]
    fn interval_retains_fractional_mass() {
        let flow: u16 = kani::any();
        let elapsed: u32 = kani::any();
        let previous: u32 = kani::any();
        kani::assume(flow <= 10_000 && elapsed <= 115 && previous < 16);
        let mut remainder = previous;
        let mass = interval_mass(flow, elapsed, &mut remainder);
        assert!(remainder < 16);
        assert_eq!(16 * mass + remainder, u32::from(flow) * elapsed + previous);
    }

    #[kani::proof]
    fn dose_schedule_starts_with_exact_mass() {
        let mass = kani::any::<u32>();
        let steps = u32::from(kani::any::<u8>());
        kani::assume(steps > 0 && steps <= 64 && mass <= 71_875 && mass <= 10_000 * steps);
        let split = Doses::new(mass, steps);
        assert_eq!(split.carry, 0);
        assert!(split.extra < steps && split.whole <= 10_000);
        assert_eq!(u32::from(split.whole) * steps + split.extra, mass);
    }

    #[kani::proof]
    fn substep_doses_conserve_mass() {
        let steps = u32::from(kani::any::<u8>());
        let whole = kani::any::<u16>();
        let extra = u32::from(kani::any::<u8>());
        kani::assume(steps > 0 && steps <= 64 && extra < steps && whole <= 10_000);
        // Each step conserves mass/steps plus its incoming fractional carry.
        // Summing this equality over a period and using carry < steps gives
        // total == mass, since the initial carry is zero and the total is integral.
        let mass = u32::from(whole) * steps + extra;
        let before = u32::from(kani::any::<u8>());
        kani::assume(before < steps);
        let mut split = Doses {
            steps,
            whole,
            extra,
            carry: before,
        };
        let dose = split.next();
        assert!(split.carry < steps);
        assert_eq!(u32::from(dose) * steps + split.carry, mass + before);
    }

    #[kani::proof]
    fn mist_requires_visible_flow() {
        let dose: u16 = kani::any();
        let spatial = kani::any();
        match mist_dose(dose, spatial) {
            Some(mist) => assert!(mist > 0 && mist == dose / 12 && (!spatial || mist >= 7)),
            None => assert!(dose < 12 || (spatial && dose < 84)),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn calibrated_drips_and_remainders() {
        for (speed, distance, count, expected) in [
            (150, 200, 17, (1, 5232)),
            (500, 200, 5, (0, 8607)),
            (500, 120, 5, (1, 26514)),
            (500, 400, 5, (0, 1572)),
        ] {
            let n = Nozzle {
                distance_mm: distance,
                tilt_mdeg: 0,
                speed_mm_s: speed,
                pressure: 10000,
                shake: 10000,
                cap: SprayCapF::NYFat,
                assisted: false,
                layer: LayerId::BASE,
            };
            let mut p = Painter::begin(0, Vec2::new(0., 0.), 0);
            let mut cells = Cells::new();
            let mut drips = 0;
            for i in 0..count {
                let b = p.advance(
                    Vec2::new((speed * i * 16) as f32 * 0.000001, 0.),
                    n,
                    i * 16,
                    i == 0,
                    &cells,
                );
                drips += b.marks.iter().filter(|m| m.kind == MarkKindF::Drip).count();
                cells.extend(b.cells);
            }
            assert_eq!((drips, cells[&(LayerId::BASE, 0, 0)].0), expected);
        }
    }
    #[test]
    fn fractional_spatial_intervals_carry_mass_and_omit_invisible_mist() {
        let nozzle = Nozzle {
            distance_mm: 200,
            tilt_mdeg: 0,
            speed_mm_s: 2300,
            pressure: 9991,
            shake: 10000,
            cap: SprayCapF::Needle,
            assisted: false,
            layer: LayerId::BASE,
        };
        let mut painter = Painter::begin(0, Vec2::new(0., 0.), 0);
        let cells = Cells::new();
        let initial = painter.advance(Vec2::new(0., 0.), nozzle, 0, true, &cells);
        let flow = u32::from(initial.flow);
        assert_ne!(flow % 16, 0);
        let mut total = 0;
        for i in 1..=16 {
            let batch = painter.advance(
                Vec2::new(i as f32 * 0.030, 0.),
                nozzle,
                i * 3,
                false,
                &cells,
            );
            assert_eq!(batch.dabs, 9);
            assert!(batch.marks.iter().all(|m| m.kind != MarkKindF::Mist));
            total += batch
                .marks
                .iter()
                .filter(|m| m.kind == MarkKindF::Dab)
                .map(|m| u32::from(m.flow_bps))
                .sum::<u32>();
            assert_eq!(total, flow * i * 3 / 16);
        }
        let shape = spray_flare_cone(200, 0, nozzle.cap as u8);
        for (dose, spatial, expected) in
            [(11, false, 0), (12, false, 2), (72, true, 0), (84, true, 2)]
        {
            let mut batch = Batch::default();
            painter.sample(
                Vec2::new(0., 0.),
                nozzle,
                50,
                (shape, dose, spatial),
                &cells,
                &mut batch,
            );
            assert_eq!(
                batch
                    .marks
                    .iter()
                    .filter(|m| m.kind == MarkKindF::Mist)
                    .count(),
                expected
            );
        }
    }

    #[test]
    fn fast_strokes_conserve_dose_and_cover_every_centerline_pixel_for_every_cap() {
        use crate::live::{LiveRaster, Update};
        for cap in SprayCapF::ALL {
            for points_per_second in [250., 700., 1500.] {
                let speed = points_per_second * 2000. / 402.;
                let nozzle = Nozzle {
                    distance_mm: 300,
                    tilt_mdeg: 0,
                    speed_mm_s: speed as u32,
                    pressure: 10000,
                    shake: 10000,
                    cap,
                    assisted: false,
                    layer: LayerId::BASE,
                };
                let origin = Vec2::new(-0.6, 0.);
                let mut p = Painter::begin(17, origin, 0);
                let mut cells = Cells::new();
                let mut marks = Vec::new();
                for i in 0..=8 {
                    let x = origin.x + speed * (16 * i) as f32 / 1e6;
                    let batch = p.advance(Vec2::new(x, 0.), nozzle, i * 16, i == 0, &cells);
                    let dose: u32 = batch
                        .marks
                        .iter()
                        .filter(|m| m.kind == MarkKindF::Dab)
                        .map(|m| u32::from(m.flow_bps))
                        .sum();
                    assert_eq!(dose, u32::from(batch.flow));
                    cells.extend(batch.cells);
                    marks.extend(batch.marks);
                }
                let dabs: Vec<_> = marks.iter().filter(|m| m.kind == MarkKindF::Dab).collect();
                for pair in dabs.windows(2) {
                    assert!(
                        (pair[1].u_m - pair[0].u_m) * 1000. <= 0.5 * f32::from(pair[0].side_mm),
                        "{cap:?} at {points_per_second} pt/s"
                    );
                }
                let end = dabs.last().unwrap().u_m;
                let doc = Drawing {
                    layers: vec![Drawing::base_layer()],
                    strokes: vec![std::sync::Arc::new(StrokeF {
                        cap,
                        color: ColorF {
                            r: 255,
                            g: 255,
                            b: 255,
                            a: 255,
                        },
                        layer_id: LayerId::BASE,
                        start_ms: 0,
                        marks,
                    })],
                    canvas_ms: 128,
                    ..Drawing::default()
                };
                let mut raster = LiveRaster::default();
                raster.update(&doc, Update::Rebuild, 0).unwrap();
                for x in 0..=((end - origin.x) * 1000.) as u32 {
                    let pixel = raster.sample(
                        LayerId::BASE,
                        Vec2::new(origin.x + x as f32 / 1000., 0.),
                        128,
                    );
                    assert!(
                        pixel.is_some_and(|(color, _)| color[3] > 0),
                        "{cap:?} {points_per_second} pt/s at {x} mm"
                    );
                }
                assert_eq!(restore_cells(&doc, usize::MAX).unwrap(), cells);
            }
        }
    }

    #[test]
    fn first_two_sprays_consume_eight_words_each_with_fixed_drip_and_mist_offsets() {
        let origin = Vec2::new(0., 0.);
        let nozzle = Nozzle {
            distance_mm: 100,
            tilt_mdeg: 45000,
            speed_mm_s: 0,
            pressure: 10000,
            shake: 10000,
            cap: SprayCapF::NYFat,
            assisted: false,
            layer: LayerId::BASE,
        };
        let mut painter = Painter::begin(0, origin, 0);
        let mut cells = Cells::new();
        for (time, drip_width, offsets) in
            [(0, 2, [(8, -18), (19, -17)]), (16, 3, [(17, -8), (6, -6)])]
        {
            let batch = painter.advance(origin, nozzle, time, time == 0, &cells);
            let [dab, drip, mist_a, mist_b] = batch.marks.as_slice() else {
                panic!("expected four marks")
            };
            assert_eq!(dab.kind, MarkKindF::Dab);
            assert_eq!(
                (drip.kind, drip.side_mm, drip.down_mm),
                (MarkKindF::Drip, drip_width, 53)
            );
            for (mist, (u_mm, v_mm)) in [mist_a, mist_b].into_iter().zip(offsets) {
                assert_eq!(
                    (mist.kind, mist.flow_bps, mist.offset_ms),
                    (MarkKindF::Mist, 833, time)
                );
                assert_eq!(
                    (mist.u_m, mist.v_m),
                    (u_mm as f32 / 1000., v_mm as f32 / 1000.)
                );
            }
            cells.extend(batch.cells);
        }
    }

    #[test]
    fn widths_use_high_bits() {
        let mut counts = [[0u32; 4]; 2];
        for seed in 0..4000 {
            let mut p = Painter::begin(seed, Vec2::new(0., 0.), 0);
            let mut seen = [[false; 4]; 2];
            for _ in 0..200 {
                let w = p.words();
                for (i, word) in [w[1], w[3]].into_iter().enumerate() {
                    let k = (word >> 30) as usize;
                    counts[i][k] += 1;
                    seen[i][k] = true
                }
            }
            assert_eq!(seen, [[true; 4]; 2]);
        }
        assert_eq!(
            counts,
            [
                [199963, 200006, 200121, 199910],
                [200235, 200269, 199903, 199593]
            ]
        );
    }
}
