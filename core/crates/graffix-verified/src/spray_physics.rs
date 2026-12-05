//! Spray Engine の整数契約。圧・利得・塗料量・感覚出力の単位は万分率。
use vstd::prelude::*;

verus! {

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub struct Cone {
    pub side_mm: u16,
    pub up_mm: u16,
    pub down_mm: u16,
}

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub struct DripStep {
    pub count: u8,
    pub remainder: u16,
}

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub struct Sensory {
    pub rattle_bps: u16,
    pub hiss_bps: u16,
    pub pitch_hz: u16,
    pub haptic_bps: u16,
}

pub open spec fn distance(mm: u32) -> int {
    vstd::math::min(3000, vstd::math::max(100, mm as int))
}

pub open spec fn bps(x: u16) -> int {
    vstd::math::min(10_000, x as int)
}

pub open spec fn gain_at(mm: u32) -> int {
    let d = distance(mm);
    vstd::math::min(10_000, 400_000_000int / (d * d))
}

pub fn distance_gain(distance_mm: u32) -> (gain: u16)
    ensures
        gain == gain_at(distance_mm),
        44 <= gain <= 10_000,
{
    let d = distance_mm.clamp(100, 3000) as u64;
    assert(10_000 <= d * d <= 9_000_000) by (nonlinear_arith)
        requires
            100 <= d <= 3000,
    ;
    let square = d * d;
    proof {
        vstd::arithmetic::div_mod::lemma_div_is_ordered_by_denominator(
            400_000_000,
            square as int,
            9_000_000,
        );
    }
    (400_000_000 / square).min(10_000) as u16
}

pub proof fn lemma_gain_falls_with_distance(near: u32, far: u32)
    requires
        near <= far,
    ensures
        gain_at(near) >= gain_at(far),
{
    let a = distance(near);
    let b = distance(far);
    assert(1 <= a * a <= b * b) by (nonlinear_arith)
        requires
            1 <= a <= b,
    ;
    vstd::arithmetic::div_mod::lemma_div_is_ordered_by_denominator(400_000_000, a * a, b * b);
}

pub open spec fn shake_after(previous: u16, impulse: u16, dt_ms: u32) -> int {
    vstd::math::min(10_000, vstd::math::max(0, bps(previous) - dt_ms / 2) + bps(impulse))
}

pub fn agitation(previous: u16, impulse: u16, dt_ms: u32) -> (shake: u16)
    ensures
        shake == shake_after(previous, impulse, dt_ms),
{
    let remaining = (previous.min(10_000) as u64).saturating_sub(dt_ms as u64 / 2);
    (remaining + impulse.min(10_000) as u64).min(10_000) as u16
}

pub proof fn lemma_shake_decay(previous: u16, earlier: u32, later: u32)
    requires
        earlier <= later,
    ensures
        shake_after(previous, 0, earlier) >= shake_after(previous, 0, later),
        later >= 20_000 ==> shake_after(previous, 0, later) == 0,
{
}

pub open spec fn mul_bps(a: int, b: int) -> int {
    a * b / 10_000
}

fn scaled(a: u64, b: u64) -> (r: u64)
    requires
        a <= 10_000,
        b <= 10_000,
    ensures
        r == mul_bps(a as int, b as int),
        r <= a,
        r <= b,
{
    assert(a * b <= 10_000 * a && a * b <= 10_000 * b) by (nonlinear_arith)
        requires
            0 <= a <= 10_000,
            0 <= b <= 10_000,
    ;
    a * b / 10_000
}

pub open spec fn supply(cap: u8) -> int {
    match cap {
        0 | 1 => 10_000,
        2 => 8000,
        3 => 6500,
        4 => 9000,
        _ => 0,
    }
}

pub open spec fn velocity(speed: u32) -> int {
    10_000 - 5 * vstd::math::min(1700, speed as int)
}

pub open spec fn flow_at(
    mm: u32,
    speed: u32,
    pressure: u16,
    shake: u16,
    cap: u8,
    assisted: bool,
) -> int {
    if pressure == 0 || cap > 4 {
        0
    } else {
        let p = vstd::math::max(
            if assisted {
                5000
            } else {
                0
            },
            bps(pressure),
        );
        let a = vstd::math::max(
            if assisted {
                7500
            } else {
                2500
            },
            bps(shake),
        );
        mul_bps(mul_bps(mul_bps(mul_bps(gain_at(mm), velocity(speed)), p), a), supply(cap))
    }
}

pub fn deposition(
    distance_mm: u32,
    speed_mm_s: u32,
    pressure: u16,
    shake: u16,
    cap: u8,
    assisted: bool,
) -> (flow: u16)
    ensures
        flow == flow_at(distance_mm, speed_mm_s, pressure, shake, cap, assisted),
        flow <= velocity(speed_mm_s),
        flow <= 10_000,
{
    if pressure == 0 || cap > 4 {
        return 0;
    }
    let speed_gain = 10_000 - 5 * speed_mm_s.min(1700) as u64;
    let p = pressure.min(10_000).max(
        if assisted {
            5000
        } else {
            0
        },
    );
    let a = shake.min(10_000).max(
        if assisted {
            7500
        } else {
            2500
        },
    );
    let supply = match cap {
        0 | 1 => 10_000,
        2 => 8000,
        3 => 6500,
        _ => 9000,
    };
    let moving = scaled(distance_gain(distance_mm) as u64, speed_gain);
    let pressed = scaled(moving, p as u64);
    scaled(scaled(pressed, a as u64), supply) as u16
}

pub proof fn lemma_deposition_stops(
    mm: u32,
    speed: u32,
    pressure: u16,
    shake: u16,
    cap: u8,
    assisted: bool,
)
    ensures
        pressure == 0 || cap > 4 ==> flow_at(mm, speed, pressure, shake, cap, assisted) == 0,
{
}

pub open spec fn base_width(cap: u8) -> int {
    match cap {
        0 => 36,
        1 => 48,
        2 => 12,
        3 => 5,
        4 => 18,
        _ => 0,
    }
}

pub open spec fn cone_result(mm: u32, tilt: i32, cap: u8, cone: Cone) -> bool {
    if cap > 4 {
        cone.side_mm == 0 && cone.up_mm == 0 && cone.down_mm == 0
    } else {
        let q = vstd::math::max(1, base_width(cap) * distance(mm) / 200);
        let t = vstd::math::min(60_000, vstd::math::max(-60_000, tilt as int));
        let extra = q * vstd::math::abs(t) / 30_000;
        &&& cone.side_mm == if cap == 4 {
            vstd::math::max(1, q / 3)
        } else {
            q
        }
        &&& cone.up_mm == q + (if t > 0 {
            extra
        } else {
            0
        })
        &&& cone.down_mm == q + (if t < 0 {
            extra
        } else {
            0
        })
    }
}

pub fn flare_cone(distance_mm: u32, tilt_mdeg: i32, cap: u8) -> (cone: Cone)
    ensures
        cone_result(distance_mm, tilt_mdeg, cap, cone),
        cone.side_mm <= 720,
        cone.up_mm <= 2160,
        cone.down_mm <= 2160,
{
    let base: u64 = match cap {
        0 => 36,
        1 => 48,
        2 => 12,
        3 => 5,
        4 => 18,
        _ => return Cone { side_mm: 0, up_mm: 0, down_mm: 0 },
    };
    let d = distance_mm.clamp(100, 3000) as u64;
    assert(base * d <= 144_000) by (nonlinear_arith)
        requires
            base <= 48,
            d <= 3000,
    ;
    let q = (base * d / 200).max(1);
    let tilt = (tilt_mdeg as i64).clamp(-60_000, 60_000);
    let magnitude = if tilt < 0 {
        (-tilt) as u64
    } else {
        tilt as u64
    };
    assert(q * magnitude <= 43_200_000) by (nonlinear_arith)
        requires
            q <= 720,
            magnitude <= 60_000,
    ;
    let extra = q * magnitude / 30_000;
    Cone {
        side_mm: (if cap == 4 {
            (q / 3).max(1)
        } else {
            q
        }) as u16,
        up_mm: (q + if tilt > 0 {
            extra
        } else {
            0
        }) as u16,
        down_mm: (q + if tilt < 0 {
            extra
        } else {
            0
        }) as u16,
    }
}

pub proof fn lemma_flare_direction(mm: u32, tilt: i32, cap: u8, cone: Cone)
    requires
        cone_result(mm, tilt, cap, cone),
    ensures
        tilt >= 0 ==> cone.up_mm >= cone.down_mm,
        tilt <= 0 ==> cone.down_mm >= cone.up_mm,
        cap <= 4 ==> cone.up_mm > 0 && cone.down_mm > 0 && cone.side_mm > 0,
{
    let q = vstd::math::max(1, base_width(cap) * distance(mm) / 200);
    let t = vstd::math::min(60_000, vstd::math::max(-60_000, tilt as int));
    assert(q * vstd::math::abs(t) >= 0) by (nonlinear_arith)
        requires
            q >= 1,
            vstd::math::abs(t) >= 0,
    ;
}

pub open spec fn cell_load(flow: u16, mm: u32) -> int {
    let f = bps(flow);
    let near = vstd::math::max(0, 150 - distance(mm));
    f / 4 + 4 * vstd::math::max(0, f - 9000) + f * (near * near) / 512
}

pub open spec fn accumulated(previous: u16, flow: u16, mm: u32, dt: u32) -> int {
    vstd::math::max(0, vstd::math::min(47_999, previous as int) - 12 * dt) + cell_load(flow, mm)
}

pub open spec fn drip_result(previous: u16, flow: u16, mm: u32, dt: u32, step: DripStep) -> bool {
    let s = accumulated(previous, flow, mm, dt);
    step.count == s / 48_000 && step.remainder == s % 48_000
}

pub fn drip_step(previous: u16, flow: u16, distance_mm: u32, dt_ms: u32) -> (step: DripStep)
    ensures
        drip_result(previous, flow, distance_mm, dt_ms, step),
        step.count <= 2,
        step.remainder < 48_000,
{
    let f = flow.min(10_000) as u64;
    let d = distance_mm.clamp(100, 3000) as u64;
    let near = 150u64.saturating_sub(d);
    assert(near * near <= 2500) by (nonlinear_arith)
        requires
            near <= 50,
    ;
    let square = near * near;
    assert(f * square <= 25_000_000) by (nonlinear_arith)
        requires
            f <= 10_000,
            square <= 2500,
    ;
    let load = f / 4 + 4 * f.saturating_sub(9000) + f * square / 512;
    let residue = (previous.min(47_999) as u64).saturating_sub(12 * dt_ms as u64);
    let total = residue + load;
    assert(load <= 55_328 && total <= 103_327);
    DripStep { count: (total / 48_000) as u8, remainder: (total % 48_000) as u16 }
}

pub proof fn lemma_drip_conservation(previous: u16, flow: u16, mm: u32, dt: u32, step: DripStep)
    requires
        drip_result(previous, flow, mm, dt, step),
    ensures
        48_000 * step.count + step.remainder == accumulated(previous, flow, mm, dt),
        dt >= 4000 ==> 48_000 * step.count + step.remainder == cell_load(flow, mm),
        step.remainder < 48_000,
{
}

// 乾いた40 mmセルを通常速度で横断する最大18点についての帰納ステップ。
pub proof fn lemma_ordinary_pass(
    n: nat,
    speed: u32,
    mm: u32,
    previous: u16,
    flow: u16,
    dt: u32,
    step: DripStep,
)
    requires
        n < 18,
        speed > 200,
        mm > 150,
        previous <= n * 2248,
        flow <= velocity(speed),
        drip_result(previous, flow, mm, dt, step),
    ensures
        step.count == 0,
        step.remainder <= (n + 1) * 2248,
{
    assert(flow <= 8995);
    let near = vstd::math::max(0, 150 - distance(mm));
    assert(bps(flow) * (near * near) == 0) by (nonlinear_arith)
        requires
            near == 0,
    ;
    assert(cell_load(flow, mm) == bps(flow) / 4);
}

pub open spec fn wet_at(initial: u8, painted: u32, now: u32) -> int {
    vstd::math::max(0, initial - vstd::math::max(0, now - painted) / 16)
}

pub fn wetness(initial: u8, painted_ms: u32, canvas_ms: u32) -> (wet: u8)
    ensures
        wet == wet_at(initial, painted_ms, canvas_ms),
{
    let elapsed = canvas_ms.saturating_sub(painted_ms);
    (initial as u32).saturating_sub(elapsed / 16) as u8
}

pub proof fn lemma_wetness_clock(initial: u8, painted: u32, earlier: u32, later: u32)
    requires
        earlier <= later,
    ensures
        0 <= wet_at(initial, painted, later) <= wet_at(initial, painted, earlier) <= initial,
        later <= painted ==> wet_at(initial, painted, later) == initial,
{
}

pub open spec fn base_hz(cap: u8) -> int {
    match cap {
        0 => 1800,
        1 => 1600,
        2 => 2600,
        3 => 3200,
        4 => 2100,
        _ => 0,
    }
}

pub open spec fn sensory_result(
    flow: u16,
    gain: u16,
    impulse: u16,
    cap: u8,
    assisted: bool,
    previous: u16,
    dt: u32,
    frame: Sensory,
) -> bool {
    let rattle = bps(impulse);
    let g = bps(gain);
    let hz = base_hz(cap);
    &&& frame.rattle_bps == rattle
    &&& if gain == 0 {
        let tail = vstd::math::max(0, bps(previous) - 250 * dt);
        &&& frame.hiss_bps == tail
        &&& frame.pitch_hz == if tail > 0 {
            hz
        } else {
            0
        }
        &&& frame.haptic_bps == 0
    } else if cap > 4 {
        frame.hiss_bps == 0 && frame.pitch_hz == 0 && frame.haptic_bps == rattle / 2
    } else {
        let hiss = mul_bps(bps(flow), 5000 + g / 2);
        &&& frame.hiss_bps == hiss
        &&& frame.pitch_hz == hz + (10_000 - g) / 10
        &&& frame.haptic_bps == vstd::math::max(
            rattle / 2,
            mul_bps(
                hiss,
                if assisted {
                    6500
                } else {
                    10_000
                },
            ),
        )
    }
}

pub fn sensory(
    flow: u16,
    gain: u16,
    impulse: u16,
    cap: u8,
    assisted: bool,
    previous_hiss: u16,
    dt_ms: u32,
) -> (frame: Sensory)
    ensures
        sensory_result(flow, gain, impulse, cap, assisted, previous_hiss, dt_ms, frame),
        frame.rattle_bps <= 10_000,
        frame.hiss_bps <= 10_000,
        frame.pitch_hz <= 4200,
        frame.haptic_bps <= 10_000,
{
    let rattle = impulse.min(10_000);
    let hz = match cap {
        0 => 1800,
        1 => 1600,
        2 => 2600,
        3 => 3200,
        4 => 2100,
        _ => 0,
    };
    if gain == 0 {
        let tail = (previous_hiss.min(10_000) as u64).saturating_sub(250 * dt_ms as u64);
        return Sensory {
            rattle_bps: rattle,
            hiss_bps: tail as u16,
            pitch_hz: if tail > 0 {
                hz
            } else {
                0
            },
            haptic_bps: 0,
        };
    }
    if cap > 4 {
        return Sensory { rattle_bps: rattle, hiss_bps: 0, pitch_hz: 0, haptic_bps: rattle / 2 };
    }
    let g = gain.min(10_000);
    let hiss = scaled(flow.min(10_000) as u64, 5000 + g as u64 / 2);
    let pulse = scaled(
        hiss,
        if assisted {
            6500
        } else {
            10_000
        },
    );
    Sensory {
        rattle_bps: rattle,
        hiss_bps: hiss as u16,
        pitch_hz: hz + (10_000 - g) / 10,
        haptic_bps: (rattle / 2).max(pulse as u16),
    }
}

pub proof fn lemma_idle_frame(
    impulse: u16,
    cap: u8,
    assisted: bool,
    previous: u16,
    dt: u32,
    frame: Sensory,
)
    requires
        sensory_result(0, 0, impulse, cap, assisted, previous, dt, frame),
    ensures
        frame.haptic_bps == 0,
        frame.hiss_bps <= previous,
        dt >= 40 ==> frame.hiss_bps == 0 && frame.pitch_hz == 0,
{
}

// B が mark に記録する値の数学的境界。符号付き座標の除算はゼロ向き。
pub open spec fn mist_offset(word: u32, positive_extent: u16, negative_extent: u16) -> int {
    let delta = word % 2001 - 1000;
    if delta < 0 {
        -((-delta) * negative_extent / 800)
    } else {
        delta * positive_extent / 800
    }
}

pub proof fn lemma_mark_geometry(
    even: u32,
    odd: u32,
    positive_extent: u16,
    negative_extent: u16,
    mm: u32,
    flow: u16,
)
    ensures
        1 <= 1 + (odd >> 30) <= 4,
        10 <= 10 + even % 61 <= 70,
        0 <= bps(flow) / 12 <= 833,
        -(1000 * negative_extent / 800) <= mist_offset(odd, positive_extent, negative_extent)
            <= 1000 * positive_extent / 800,
        1700 <= 1500 + 2 * distance(mm) <= 7500,
        (1500 + 2 * distance(mm) - 1500) / 2 == distance(mm),
{
    assert((odd >> 30) <= 3) by (bit_vector);
    let delta = odd % 2001 - 1000;
    assert(delta >= 0 ==> 0 <= delta * positive_extent <= 1000 * positive_extent)
        by (nonlinear_arith)
        requires
            -1000 <= delta <= 1000,
            positive_extent >= 0,
    ;
    assert(delta < 0 ==> 0 <= -delta * negative_extent <= 1000 * negative_extent)
        by (nonlinear_arith)
        requires
            -1000 <= delta <= 1000,
            negative_extent >= 0,
    ;
}

} // verus!

#[cfg(test)]
mod tests {
    use super::{
        Sensory, agitation, deposition, distance_gain, drip_step, flare_cone, sensory, wetness,
    };

    #[test]
    fn distance_and_cap_flow_follow_the_wire_table() {
        for (mm, expected) in [
            (0, 10000),
            (100, 10000),
            (200, 10000),
            (201, 9900),
            (400, 2500),
            (800, 625),
            (3000, 44),
            (u32::MAX, 44),
        ] {
            assert_eq!(distance_gain(mm), expected, "{mm} mm");
            assert_eq!(deposition(mm, 0, 10000, 10000, 0, false), expected);
        }
        for (cap, supply) in [10000, 10000, 8000, 6500, 9000].into_iter().enumerate() {
            assert_eq!(
                deposition(200, 0, u16::MAX, u16::MAX, cap as u8, false),
                supply
            );
        }
        for assisted in [false, true] {
            assert_eq!(deposition(200, 0, 0, u16::MAX, 0, assisted), 0);
            for cap in [5, 255] {
                assert_eq!(deposition(200, 0, 10000, 10000, cap, assisted), 0);
            }
        }
        assert_eq!(deposition(200, u32::MAX, 10000, 10000, 0, false), 1500);
        assert_eq!(deposition(200, 0, 10000, 0, 0, false), 2500);
        assert_eq!(deposition(200, 0, 1, 0, 0, true), 3750);
        // 各積で丸めた値。最後に一度だけ割る実装を区別する。
        assert_eq!(deposition(314, 321, 6789, 4567, 3, false), 685);
        assert_eq!(deposition(314, 321, 1, 0, 4, true), 1148);
    }

    #[test]
    fn rest_time_decays_shake_before_adding_the_new_impulse() {
        for (elapsed, expected) in [
            (0, 10000),
            (1, 10000),
            (2, 9999),
            (5000, 7500),
            (15000, 2500),
            (19999, 1),
            (20000, 0),
            (u32::MAX, 0),
        ] {
            assert_eq!(agitation(10000, 0, elapsed), expected);
            assert_eq!(
                deposition(200, 0, 10000, expected, 0, false),
                expected.max(2500)
            );
        }
        assert_eq!(agitation(2, 10, 100), 10);
        assert_eq!(agitation(u16::MAX, 1, 4), 9999);
        assert_eq!(agitation(10000, u16::MAX, u32::MAX), 10000);
    }

    #[test]
    fn tilt_opens_only_one_side_and_calligraphy_narrows_the_footprint() {
        for (cap, half) in [36, 48, 12, 5, 18].into_iter().enumerate() {
            let cone = flare_cone(200, 0, cap as u8);
            assert_eq!(
                (cone.side_mm, cone.up_mm, cone.down_mm),
                (if cap == 4 { 6 } else { half }, half, half)
            );
        }
        for (mm, tilt, cap, expected) in [
            (200, 45000, 0, (36, 90, 36)),
            (200, -45000, 0, (36, 36, 90)),
            (0, 0, 3, (2, 2, 2)),
            (u32::MAX, i32::MAX, 1, (720, 2160, 720)),
            (3000, i32::MIN, 1, (720, 720, 2160)),
            (200, 45000, 4, (6, 45, 18)),
            (0, i32::MAX, 255, (0, 0, 0)),
        ] {
            let cone = flare_cone(mm, tilt, cap);
            assert_eq!((cone.side_mm, cone.up_mm, cone.down_mm), expected);
        }
    }

    #[test]
    fn straight_passes_use_the_real_can_calibration_at_both_speeds() {
        // 速度 mm/s・距離 mm・サンプル数・flow・1回の負荷・総本数・最後の余り。
        let cases = [
            (150, 120, 17, 9250, 19571, 6, 41635),
            (150, 200, 17, 9250, 3312, 1, 5232),
            (150, 400, 17, 2312, 578, 0, 6754),
            (500, 120, 5, 7500, 15058, 1, 26522),
            (500, 200, 5, 7500, 1875, 0, 8607),
            (500, 400, 5, 1875, 468, 0, 1572),
        ];
        for (speed, mm, samples, flow, load, total, rem) in cases {
            let actual_flow = deposition(mm, speed, 10000, 10000, 0, false);
            assert_eq!(actual_flow, flow);
            let mut residue = 0;
            let mut drips = 0;
            for i in 0..samples {
                let step = drip_step(residue, actual_flow, mm, if i == 0 { 0 } else { 16 });
                if i == 0 {
                    assert_eq!(step.remainder, load);
                }
                drips += step.count;
                residue = step.remainder;
            }
            assert_eq!((drips, residue), (total, rem), "{speed} mm/s at {mm} mm");
        }
        let flow = deposition(151, 201, 10000, 10000, 0, false);
        assert_eq!(flow, 8995);
        let mut residue = 0;
        for _ in 0..18 {
            let step = drip_step(residue, flow, 151, 16);
            assert_eq!(step.count, 0);
            residue = step.remainder;
        }
    }

    #[test]
    fn drip_threshold_and_drying_are_exact_at_clock_and_input_limits() {
        for (prev, flow, mm, dt, expected) in [
            (0, 0, 0, 0, (0, 0)),
            (47999, 0, 200, 0, (0, 47999)),
            (47999, 4, 200, 0, (1, 0)),
            (47000, 7500, 200, 16, (1, 683)),
            (47000, 7500, 200, 4000, (0, 1875)),
            (0, 10000, 100, 0, (1, 7328)),
            (u16::MAX, u16::MAX, 0, 0, (2, 7327)),
            (u16::MAX, 0, 150, 3999, (0, 11)),
            (u16::MAX, 0, 150, 4000, (0, 0)),
            (u16::MAX, u16::MAX, 0, u32::MAX, (1, 7328)),
        ] {
            let step = drip_step(prev, flow, mm, dt);
            assert_eq!((step.count, step.remainder), expected);
        }
    }

    #[test]
    fn wetness_uses_the_original_paint_time_and_saturated_clock() {
        for (initial, painted, now, expected) in [
            (255, 0, 15, 255),
            (255, 0, 16, 254),
            (255, 0, 4079, 1),
            (255, 0, 4080, 0),
            (20, 500, 499, 20),
            (255, 0, u32::MAX, 0),
            (7, u32::MAX, u32::MAX, 7),
            (7, u32::MAX - 16, u32::MAX, 6),
            (0, 0, u32::MAX, 0),
        ] {
            assert_eq!(wetness(initial, painted, now), expected);
        }
    }

    #[test]
    fn sampled_sensory_uses_the_cap_pitch_gain_and_mode() {
        for (cap, hz) in [1800, 1600, 2600, 3200, 2100].into_iter().enumerate() {
            let real = sensory(8000, 2500, 2000, cap as u8, false, 10000, 0);
            assert_eq!(
                real,
                Sensory {
                    rattle_bps: 2000,
                    hiss_bps: 5000,
                    pitch_hz: hz + 750,
                    haptic_bps: 5000
                }
            );
            let casual = sensory(8000, 2500, 2000, cap as u8, true, 0, u32::MAX);
            assert_eq!(
                casual,
                Sensory {
                    haptic_bps: 3250,
                    ..real
                }
            );
        }
        let silent = sensory(0, 10000, u16::MAX, 0, true, 10000, 0);
        assert_eq!(
            silent,
            Sensory {
                rattle_bps: 10000,
                hiss_bps: 0,
                pitch_hz: 1800,
                haptic_bps: 5000
            }
        );
        assert_eq!(
            sensory(u16::MAX, u16::MAX, 1, 1, false, 0, 0).hiss_bps,
            10000
        );
        assert_eq!(
            sensory(10000, 10000, 15, 255, true, 0, 0),
            Sensory {
                rattle_bps: 15,
                hiss_bps: 0,
                pitch_hz: 0,
                haptic_bps: 7
            }
        );
    }

    #[test]
    fn no_sample_frame_has_only_rattle_and_timed_residual_hiss() {
        for assisted in [false, true] {
            for (dt, tail) in [(0, 10000), (1, 9750), (39, 250), (40, 0), (u32::MAX, 0)] {
                let frame = sensory(0, 0, 50, 3, assisted, u16::MAX, dt);
                assert_eq!(
                    frame,
                    Sensory {
                        rattle_bps: 50,
                        hiss_bps: tail,
                        pitch_hz: if tail > 0 { 3200 } else { 0 },
                        haptic_bps: 0
                    }
                );
            }
            assert_eq!(sensory(0, 0, 0, 0, assisted, 0, 0).pitch_hz, 0);
            assert_eq!(
                sensory(0, 0, 0, 255, assisted, 500, 1),
                Sensory {
                    rattle_bps: 0,
                    hiss_bps: 250,
                    pitch_hz: 0,
                    haptic_bps: 0
                }
            );
        }
    }

    // SPEC-01 が B に割り当てる8語の固定ベクトル。A の公開 API には乱数状態を加えない。
    fn sample_words(state: &mut u32) -> [u32; 8] {
        let mut words = [0; 8];
        let mut index = 0;
        while index < words.len() {
            *state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            words[index] = *state;
            index += 1;
        }
        words
    }

    #[test]
    fn both_drip_slots_use_all_four_high_bit_widths_for_every_seed() {
        let mut histogram = [[0u32; 4]; 2];
        for seed in 0..4000 {
            let mut state = seed;
            let mut used = [[false; 4]; 2];
            for _ in 0..200 {
                let words = sample_words(&mut state);
                let first = (words[1] >> 30) as usize;
                let second = (words[3] >> 30) as usize;
                histogram[0][first] += 1;
                histogram[1][second] += 1;
                used[0][first] = true;
                used[1][second] = true;
            }
            assert_eq!(used, [[true; 4]; 2], "seed {seed}");
        }
        assert_eq!(
            histogram,
            [
                [199963, 200006, 200121, 199910],
                [200235, 200269, 199903, 199593]
            ]
        );
    }

    #[test]
    fn seed_zero_reserves_both_drip_pairs_before_the_two_mist_points() {
        let mut state = 0;
        let words = sample_words(&mut state);
        let drips = [0, 2].map(|i| (10 + words[i] % 61, 1 + (words[i + 1] >> 30)));
        assert_eq!(drips, [(53, 2), (29, 3)]);
        let mist = |tilt| {
            let cone = flare_cone(200, tilt, 0);
            [4, 6].map(|i| {
                let du = i64::from(words[i] % 2001) - 1000;
                let dv = i64::from(words[i + 1] % 2001) - 1000;
                let vertical = if dv < 0 { cone.down_mm } else { cone.up_mm };
                (
                    du * i64::from(cone.side_mm) / 800,
                    dv * i64::from(vertical) / 800,
                )
            })
        };
        assert_eq!(mist(45000), [(16, -37), (38, -34)]);
        assert_eq!(mist(-45000), [(16, -93), (38, -86)]);
        assert_eq!(deposition(200, 0, 10000, 10000, 0, false) / 12, 833);
    }
}
