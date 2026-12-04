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
    remainder_ms: u32,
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
impl Painter {
    pub fn begin(ordinal: u32, uv: Vec2, now: u32) -> Self {
        Self {
            start_ms: now,
            deposited: false,
            previous: uv,
            remainder_ms: 0,
            seed: ordinal,
        }
    }
    fn words(&mut self) -> [u32; 8] {
        std::array::from_fn(|_| {
            self.seed = self.seed.wrapping_mul(1664525).wrapping_add(1013904223);
            self.seed
        })
    }
    pub fn advance(
        &mut self,
        uv: Vec2,
        n: Nozzle,
        now: u32,
        dt: u32,
        first: bool,
        cells: &Cells,
    ) -> Batch {
        let mut batch = Batch::default();
        if first {
            self.sample(uv, n, now, cells, &mut batch)
        } else {
            let mut elapsed = 16 - self.remainder_ms;
            while elapsed <= dt {
                let point = self.previous + (uv - self.previous) * (elapsed as f32 / dt as f32);
                self.sample(point, n, now - dt + elapsed, cells, &mut batch);
                elapsed += 16;
            }
            self.remainder_ms = (self.remainder_ms + dt) % 16;
        }
        self.previous = uv;
        batch
    }
    fn sample(&mut self, uv: Vec2, n: Nozzle, now: u32, cells: &Cells, b: &mut Batch) {
        let cap = n.cap as u8;
        b.flow = spray_deposition(
            n.distance_mm,
            n.speed_mm_s,
            n.pressure,
            n.shake,
            cap,
            n.assisted,
        );
        b.gain = spray_distance_gain(n.distance_mm);
        if b.flow == 0 {
            return;
        }
        let words = self.words();
        let shape = spray_flare_cone(n.distance_mm, n.tilt_mdeg, cap);
        let dab = MarkF {
            kind: MarkKindF::Dab,
            offset_ms: now - self.start_ms,
            u_m: uv.x,
            v_m: uv.y,
            side_mm: shape.side_mm,
            up_mm: shape.up_mm,
            down_mm: shape.down_mm,
            flow_bps: b.flow,
            softness_bps: (1500 + 2 * n.distance_mm.clamp(100, 3000)) as u16,
        };
        let key = cell(n.layer, uv);
        let (previous, time) = b
            .cells
            .get(&key)
            .or_else(|| cells.get(&key))
            .copied()
            .unwrap_or_default();
        let step = spray_drip_step(previous, b.flow, n.distance_mm, now.saturating_sub(time));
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
                flow_bps: b.flow / 12,
                softness_bps: 0,
                ..dab
            };
            if mist.u_m.abs() <= 1000. && mist.v_m.abs() <= 1000. {
                b.marks.push(mist)
            }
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
            (500, 120, 5, (1, 26522)),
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
                let mut b = Batch::default();
                p.sample(
                    Vec2::new((speed * i * 16) as f32 * 0.000001, 0.),
                    n,
                    i * 16,
                    &cells,
                    &mut b,
                );
                drips += b.marks.iter().filter(|m| m.kind == MarkKindF::Drip).count();
                cells.extend(b.cells);
            }
            assert_eq!((drips, cells[&(LayerId::BASE, 0, 0)].0), expected);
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
            let batch = painter.advance(origin, nozzle, time, 16, time == 0, &cells);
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
