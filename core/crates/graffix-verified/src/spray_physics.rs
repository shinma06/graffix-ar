//! 噴射の整数モデル。軸・距離は mm、速度は mm/s、比率は bps。

// Cargo ビルドでは証明用の項目が消去される。
use vstd::prelude::*;
#[allow(unused_imports)]
use vstd::{arithmetic::div_mod::*, arithmetic::mul::*, math::*};

verus! {

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Cap { Fat, Standard, Skinny, Needle }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Material { Matte, Chrome, Fluo, MopInk }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Mode { Casual, Real }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Preset { Broad, FinePen, Marker, Soft }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DripState {
    pub remainder_bps: u16,
    pub total_bps: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Drip {
    pub length_mm: u16,
    pub width_mm: u8,
    pub u_jitter_mm: i8,
    pub opacity_bps: u16,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Sensory {
    pub hiss_gain_bps: u16,
    pub center_hz: u16,
    pub q_milli: u16,
    pub rattle_gain_bps: u16,
    pub haptic_intensity_bps: u16,
    pub haptic_sharpness_bps: u16,
}

// SPEC-01 の表順に (接射半径, 傾き, 上限, 流量, 帯域基準)。
pub open spec fn profile(cap: Cap) -> (u64, u64, u64, u64, u64) {
    match cap {
        Cap::Fat => (30, 3800, 550, 16000, 1400),
        Cap::Standard => (15, 2300, 350, 10000, 2200),
        Cap::Skinny => (8, 1200, 200, 6000, 3200),
        Cap::Needle => (4, 500, 100, 3000, 4200),
    }
}

fn cap_profile(cap: Cap) -> (p: (u64, u64, u64, u64, u64))
    ensures p == profile(cap), p.1 <= 3800, p.2 <= 550, p.3 <= 16000, 1400 <= p.4 <= 4200,
{
    match cap {
        Cap::Fat => (30, 3800, 550, 16000, 1400),
        Cap::Standard => (15, 2300, 350, 10000, 2200),
        Cap::Skinny => (8, 1200, 200, 6000, 3200),
        Cap::Needle => (4, 500, 100, 3000, 4200),
    }
}

pub open spec fn clamp(x: int, low: int, high: int) -> int {
    min(high, max(low, x))
}

pub open spec fn minor_axis(cap: Cap, d: u16) -> int {
    let p = profile(cap);
    min(p.2 as int, p.0 + p.1 * min(d as int, 10_000) / 10_000)
}

pub open spec fn major_axis(minor: int, cos: u16) -> int {
    min(900, minor * 10_000 / clamp(cos as int, 2000, 10_000))
}

pub fn footprint(cap: Cap, d_mm: u16, cos_bps: u16) -> (axes: (u16, u16))
    ensures
        axes.0 == minor_axis(cap, d_mm), axes.1 == major_axis(axes.0 as int, cos_bps),
        0 < axes.0 <= 550, axes.0 <= axes.1 <= 900,
{
    let (near, slope, limit, _, _) = cap_profile(cap);
    let minor = limit.min(near + slope * d_mm.min(10_000) as u64 / 10_000);
    let cosine = cos_bps.clamp(2000, 10_000) as u64;
    proof { lemma_div_is_ordered_by_denominator(minor * 10_000, cosine as int, 10_000); }
    let major = (minor * 10_000 / cosine).min(900);
    (minor as u16, major as u16)
}

pub proof fn lemma_incidence_order(minor: u16, shallow: u16, steep: u16)
    requires shallow <= steep,
    ensures major_axis(minor as int, shallow) >= major_axis(minor as int, steep),
{
    lemma_div_is_ordered_by_denominator(minor * 10_000, clamp(shallow as int, 2000, 10_000),
                                        clamp(steep as int, 2000, 10_000));
}

pub open spec fn distance_denominator(d: u16) -> int {
    let effective = clamp(d as int, 350, 10_000);
    10_000 * (effective * effective)
}

pub open spec fn base_density(cap: Cap, d: u16) -> int {
    clamp((8500 * profile(cap).3 * 350 * 350) / distance_denominator(d), 400, 8500)
}

pub open spec fn speed_factor(s: u32) -> int {
    clamp(2_500_000int / clamp(s as int, 250, 100_000), 2000, 10_000)
}

pub open spec fn shake_factor(q: u16, word: u64) -> int {
    let jitter = 1000 + word % 5001;
    jitter + (10_000 - jitter) * min(q as int, 10_000) / 10_000
}

pub open spec fn scale(a: int, b: int) -> int { a * b / 10_000 }

fn scaled(a: u64, b: u64) -> (out: u64)
    requires a <= 10_000, b <= 10_000,
    ensures out == scale(a as int, b as int), out <= a,
{
    proof { lemma_mul_inequality(b as int, 10_000, a as int); }
    a * b / 10_000
}

pub open spec fn alpha(cap: Cap, d: u16, s: u32, q: u16, p: u16, word: u64) -> int {
    scale(scale(scale(base_density(cap, d), speed_factor(s)), shake_factor(q, word)), min(p as int, 10_000))
}

fn shake(q: u16, word: u64) -> (out: u64)
    ensures out == shake_factor(q, word), out <= 10_000,
{
    let jitter = 1000 + word % 5001;
    jitter + scaled(10_000 - jitter, q.min(10_000) as u64)
}

fn denominator(d: u16) -> (out: u64)
    ensures out == distance_denominator(d), out > 0,
{
    let effective = d.clamp(350, 10_000) as u64;
    proof {
        lemma_mul_upper_bound(effective as int, 10_000, effective as int, 10_000);
        assert(effective * effective > 0) by(nonlinear_arith) requires effective >= 350;
    }
    10_000 * (effective * effective)
}

pub fn deposit(cap: Cap, d_mm: u16, s_mm_per_s: u32, q_bps: u16, p_bps: u16, word1: u64)
    -> (out: (u16, u16, u16, u16))
    ensures
        out.0 == alpha(cap, d_mm, s_mm_per_s, q_bps, p_bps, word1),
        out.1 == base_density(cap, d_mm),
        out.2 == min(10_000, profile(cap).3 * min(p_bps as int, 10_000) / 16_000),
        out.3 == min(9000, 2000 + 3 * min(d_mm as int, 10_000)),
        out.0 <= out.1 <= 8500, out.2 <= 10_000, 2000 <= out.3 <= 9000,
{
    let (_, _, _, rate, _) = cap_profile(cap);
    let base = (8500 * rate * 350 * 350 / denominator(d_mm)).clamp(400, 8500);
    let speed = (2_500_000 / s_mm_per_s.clamp(250, 100_000) as u64).clamp(2000, 10_000);
    let pressure = p_bps.min(10_000) as u64;
    let alpha = scaled(scaled(scaled(base, speed), shake(q_bps, word1)), pressure);
    proof { lemma_mul_upper_bound(rate as int, 16_000, pressure as int, 10_000); }
    let flow = (rate * pressure / 16_000).min(10_000);
    let softness = (2000 + 3 * d_mm.min(10_000) as u64).min(9000);
    (alpha as u16, base as u16, flow as u16, softness as u16)
}

proof fn lemma_scale_order(a: int, b: int, c: int, d: int)
    requires 0 <= a <= b, 0 <= c <= d,
    ensures scale(a, c) <= scale(b, d),
{
    lemma_mul_upper_bound(a, b, c, d);
    lemma_div_is_ordered(a * c, b * d, 10_000);
}

pub proof fn lemma_deposit_order(cap: Cap, near: u16, far: u16, slow: u32, fast: u32,
    q: u16, p: u16, word: u64)
    requires near <= far, slow <= fast,
    ensures alpha(cap, far, fast, q, p, word) <= alpha(cap, near, slow, q, p, word),
{
    let d1 = clamp(near as int, 350, 10_000);
    let d2 = clamp(far as int, 350, 10_000);
    lemma_mul_upper_bound(d1, d2, d1, d2);
    lemma_mul_upper_bound(350, d1, 350, d1);
    lemma_div_is_ordered_by_denominator(8500 * profile(cap).3 * 350 * 350,
        distance_denominator(near), distance_denominator(far));
    lemma_div_is_ordered_by_denominator(2_500_000, clamp(slow as int, 250, 100_000),
                                                   clamp(fast as int, 250, 100_000));
    let low = scale(base_density(cap, far), speed_factor(fast));
    let high = scale(base_density(cap, near), speed_factor(slow));
    let shake = shake_factor(q, word);
    lemma_scale_order(base_density(cap, far), base_density(cap, near), speed_factor(fast), speed_factor(slow));
    lemma_scale_order(0, base_density(cap, far), 0, speed_factor(fast));
    lemma_mul_inequality(0, min(q as int, 10_000), 10_000 - (1000 + word % 5001));
    lemma_scale_order(low, high, shake, shake);
    lemma_scale_order(0, low, 0, shake);
    lemma_scale_order(scale(low, shake), scale(high, shake), min(p as int, 10_000), min(p as int, 10_000));
}

pub proof fn lemma_standard_dab(word: u64)
    ensures
        minor_axis(Cap::Standard, 350) == 95, major_axis(95, 10_000) == 95,
        alpha(Cap::Standard, 350, 0, 10_000, 10_000, word) == 8500,
        alpha(Cap::Standard, 700, 0, 10_000, 10_000, word) == 2125,
{
    assert(minor_axis(Cap::Standard, 350) == 95 && major_axis(95, 10_000) == 95) by(compute);
    assert(base_density(Cap::Standard, 350) == 8500 && base_density(Cap::Standard, 700) == 2125) by(compute);
    assert(speed_factor(0) == 10_000) by(compute);
    assert(shake_factor(10_000, word) == 10_000);
}

pub fn spacing_mm(minor_mm: u16) -> (spacing: u16)
    ensures spacing == max(3, 33 * min(550, minor_mm as int) / 100), 3 <= spacing <= 181,
{
    (33 * minor_mm.min(550) / 100).max(3)
}

pub open spec fn drip_limit(material: Material) -> int {
    if material == Material::MopInk { 20_000 } else { 40_000 }
}

pub open spec fn drip_result(state: DripState, material: Material, alpha: u16, w2: u64, w3: u64,
    next: DripState, drip: Option<Drip>) -> bool {
    let threshold = drip_limit(material);
    let dose = min(alpha as int, 10_000);
    let sum = min(state.remainder_bps as int, threshold - 1) + dose;
    let total = min(110_000, min(state.total_bps as int, 110_000) + dose);
    &&& next.remainder_bps == sum % threshold
    &&& next.total_bps == total
    &&& match drip {
        None => sum < threshold,
        Some(d) => sum >= threshold
            && d.length_mm == min(450, 80 + (total - min(total, threshold)) * 60 / 10_000)
            && d.width_mm == 5 + w3 % 5 && d.u_jitter_mm == (w2 % 21) - 10
            && d.opacity_bps == 9000,
    }
}

pub fn drip_step(state: DripState, material: Material, alpha_bps: u16, word2: u64, word3: u64)
    -> (r: (DripState, Option<Drip>))
    ensures drip_result(state, material, alpha_bps, word2, word3, r.0, r.1),
{
    let threshold = if matches!(material, Material::MopInk) { 20_000u32 } else { 40_000 };
    let dose = alpha_bps.min(10_000) as u32;
    let sum = (state.remainder_bps as u32).min(threshold - 1) + dose;
    let total_bps = (state.total_bps.min(110_000) + dose).min(110_000);
    let next = DripState { remainder_bps: (sum % threshold) as u16, total_bps };
    if sum < threshold {
        (next, None)
    } else {
        let over = total_bps.saturating_sub(threshold);
        (next, Some(Drip {
            length_mm: (80 + over * 60 / 10_000).min(450) as u16,
            width_mm: 5 + (word3 % 5) as u8,
            u_jitter_mm: (word2 % 21) as i8 - 10,
            opacity_bps: 9000,
        }))
    }
}

// 4、8、12回目の直前には、剰余はどれも30000で累積量だけが異なる。
pub proof fn lemma_drip_milestones(total: u32, next: DripState, drip: Option<Drip>, w2: u64, w3: u64)
    requires
        total == 30_000 || total == 70_000 || total == 110_000,
        drip_result(DripState { remainder_bps: 30_000, total_bps: total }, Material::Matte,
                    10_000, w2, w3, next, drip),
    ensures
        next.remainder_bps == 0,
        match drip {
            Some(d) => d.length_mm == (if total == 30_000 { 80u16 } else if total == 70_000 { 320 } else { 450 }),
            None => false,
        },
{
}

pub open spec fn drying_ms(material: Material) -> int {
    match material { Material::Matte => 4000, Material::Chrome => 6000,
                     Material::Fluo => 3000, Material::MopInk => 9000 }
}

pub open spec fn wet_at(material: Material, painted: u32, canvas: u32) -> int {
    let duration = drying_ms(material);
    10_000 * (duration - clamp(canvas - painted, 0, duration)) / duration
}

pub proof fn lemma_drying_order(material: Material, painted: u32, earlier: u32, later: u32)
    requires earlier <= later,
    ensures wet_at(material, painted, earlier) >= wet_at(material, painted, later),
{
    let t = drying_ms(material);
    lemma_div_is_ordered(10_000 * (t - clamp(later - painted, 0, t)),
                         10_000 * (t - clamp(earlier - painted, 0, t)), t);
}

pub fn wetness(material: Material, painted_ms: u32, canvas_ms: u32) -> (wet: u16)
    ensures
        wet == wet_at(material, painted_ms, canvas_ms),
        wet <= 10_000,
        canvas_ms <= painted_ms ==> wet == 10_000,
        canvas_ms - painted_ms >= drying_ms(material) ==> wet == 0,
{
    let duration = match material { Material::Matte => 4000, Material::Chrome => 6000,
                                    Material::Fluo => 3000, Material::MopInk => 9000 };
    let age = canvas_ms.saturating_sub(painted_ms).min(duration);
    proof {
        lemma_div_by_multiple(10_000, duration as int);
        lemma_div_is_ordered(10_000 * (duration - age), 10_000 * duration, duration as int);
    }
    (10_000 * (duration as u64 - age as u64) / duration as u64) as u16
}

pub fn splatter_count(minor_mm: u16, major_mm: u16) -> (n: u8)
    ensures n == min(16, min(550, minor_mm as int) / 20 + min(900, major_mm as int) / 80), n <= 16,
{
    (minor_mm.min(550) / 20 + major_mm.min(900) / 80).min(16) as u8
}

pub fn splatter_offset(minor_mm: u16, major_mm: u16, word: u64) -> (offset: i16)
    ensures ({
        let radius = min(550, minor_mm as int) + min(900, major_mm as int);
        offset == (word as int) % (2 * radius + 1) - radius && -radius <= offset <= radius
    }),
{
    let radius = minor_mm.min(550) as u64 + major_mm.min(900) as u64;
    (word % (2 * radius + 1)) as i16 - radius as i16
}

pub open spec fn preset_opacity(preset: Preset) -> int {
    match preset { Preset::Broad => 9000, Preset::FinePen => 9500, Preset::Marker => 10_000,
                   Preset::Soft => 3500 }
}

pub open spec fn sensory_result(mode: Mode, cap: Cap, preset: Preset, spraying: bool, d: u16,
    p: u16, base: u16, flow: u16, impulse: u16, s: Sensory) -> bool {
    let casual = mode == Mode::Casual;
    let gain = if !spraying { 0int } else if casual { preset_opacity(preset) } else { min(10_000, flow as int) };
    let hz = if casual { 2200int + 1000 } else { profile(cap).4 + min(10_000, p as int) / 10 };
    &&& s.center_hz == clamp(hz - min(d as int, 2000) / 2, 300, 6000)
    &&& s.hiss_gain_bps == gain && s.haptic_intensity_bps == gain
    &&& s.haptic_sharpness_bps == (if !spraying { 0int } else if casual { gain } else { min(10_000, base as int) })
    &&& s.q_milli == 700 + gain / 5
    &&& s.rattle_gain_bps == min(10_000, impulse as int)
}

#[allow(clippy::too_many_arguments)]
pub fn sensory(mode: Mode, cap: Cap, preset: Preset, spraying: bool, d_mm: u16, p_bps: u16,
    base_bps: u16, flow_bps: u16, impulse_bps: u16) -> (s: Sensory)
    ensures
        sensory_result(mode, cap, preset, spraying, d_mm, p_bps, base_bps, flow_bps, impulse_bps, s),
        300 <= s.center_hz <= 6000, 700 <= s.q_milli <= 2700,
        s.hiss_gain_bps <= 10_000, s.haptic_intensity_bps <= 10_000,
        s.haptic_sharpness_bps <= 10_000, s.rattle_gain_bps <= 10_000,
{
    let (hz, gain, sharpness) = match mode {
        Mode::Casual => {
            let opacity = match preset { Preset::Broad => 9000, Preset::FinePen => 9500,
                                         Preset::Marker => 10_000, Preset::Soft => 3500 };
            (3200i32, opacity, opacity)
        },
        Mode::Real => {
            let (_, _, _, _, center) = cap_profile(cap);
            (center as i32 + (p_bps.min(10_000) / 10) as i32, flow_bps.min(10_000), base_bps.min(10_000))
        },
    };
    let continuous = if spraying { gain } else { 0 };
    Sensory {
        hiss_gain_bps: continuous,
        center_hz: (hz - (d_mm.min(2000) / 2) as i32).clamp(300, 6000) as u16,
        q_milli: 700 + continuous / 5,
        rattle_gain_bps: impulse_bps.min(10_000),
        haptic_intensity_bps: continuous,
        haptic_sharpness_bps: if spraying { sharpness } else { 0 },
    }
}

pub proof fn lemma_drip_geometry(state: DripState, material: Material, alpha: u16, w2: u64, w3: u64,
    next: DripState, d: Drip)
    requires drip_result(state, material, alpha, w2, w3, next, Some(d)),
    ensures 80 <= d.length_mm <= 450, 5 <= d.width_mm <= 9, -10 <= d.u_jitter_mm <= 10,
            next.total_bps <= 110_000, next.remainder_bps < drip_limit(material),
{
}

}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cap_table_and_input_clamps() {
        for (cap, near, limit, rate, hz) in [
            (Cap::Fat, 30, 550, 16000u64, 1400),
            (Cap::Standard, 15, 350, 10000, 2200),
            (Cap::Skinny, 8, 200, 6000, 3200),
            (Cap::Needle, 4, 100, 3000, 4200),
        ] {
            assert_eq!(footprint(cap, 0, 10_000), (near, near));
            assert_eq!(footprint(cap, 0, 2000), (near, near * 5));
            assert_eq!(footprint(cap, u16::MAX, 0), (limit, (limit * 5).min(900)));
            assert_eq!(footprint(cap, 10_000, u16::MAX), (limit, limit));
            let base = (8500 * rate / 10_000).min(8500) as u16;
            let flow = (rate * 10_000 / 16_000) as u16;
            assert_eq!(
                deposit(cap, 0, 0, 10_000, u16::MAX, 0),
                (base, base, flow, 2000)
            );
            assert_eq!(deposit(cap, 0, 0, 0, 0, 0), (0, base, 0, 2000));
            assert_eq!(
                deposit(cap, u16::MAX, u32::MAX, u16::MAX, u16::MAX, 0),
                (80, 400, flow, 9000)
            );
            assert_eq!(
                sensory(Mode::Real, cap, Preset::Soft, true, 0, 0, base, flow, 0).center_hz,
                hz
            );
        }
    }

    #[test]
    fn standard_deposition_and_spacing() {
        assert_eq!(footprint(Cap::Standard, 350, 10_000), (95, 95));
        assert_eq!(
            deposit(Cap::Standard, 350, 0, 10_000, 10_000, 0),
            (8500, 8500, 6250, 3050)
        );
        assert_eq!(
            deposit(Cap::Standard, 700, 0, 10_000, 10_000, u64::MAX),
            (2125, 2125, 6250, 4100)
        );
        assert_eq!(deposit(Cap::Standard, 350, 0, 0, 10_000, 0).0, 850);
        assert_eq!(deposit(Cap::Standard, 350, 0, 0, 10_000, 5000).0, 5100);
        assert_eq!(deposit(Cap::Standard, 350, 500, 0, 5000, 5001).0, 212);
        assert_eq!(
            (spacing_mm(0), spacing_mm(95), spacing_mm(u16::MAX)),
            (3, 31, 181)
        );
    }

    #[test]
    fn drips_cross_thresholds_even_after_total_saturates() {
        let mut state = DripState {
            remainder_bps: 0,
            total_bps: 0,
        };
        for dab in 1..=16 {
            let (next, drip) = drip_step(state, Material::Matte, 10_000, 20, 4);
            assert_eq!(next.remainder_bps, (dab % 4 * 10_000) as u16);
            assert_eq!(next.total_bps, (dab * 10_000).min(110_000));
            let length = match dab {
                4 => Some(80),
                8 => Some(320),
                12 | 16 => Some(450),
                _ => None,
            };
            assert_eq!(
                drip,
                length.map(|length_mm| Drip {
                    length_mm,
                    width_mm: 9,
                    u_jitter_mm: 10,
                    opacity_bps: 9000
                })
            );
            state = next;
        }
        let corrupt = DripState {
            remainder_bps: u16::MAX,
            total_bps: u32::MAX,
        };
        for (material, limit) in [
            (Material::Matte, 40_000),
            (Material::Chrome, 40_000),
            (Material::Fluo, 40_000),
            (Material::MopInk, 20_000),
        ] {
            assert_eq!(
                drip_step(corrupt, material, 0, 0, 0),
                (
                    DripState {
                        remainder_bps: limit - 1,
                        total_bps: 110_000
                    },
                    None
                )
            );
            let (next, drip) = drip_step(corrupt, material, u16::MAX, 0, 0);
            assert_eq!(
                next,
                DripState {
                    remainder_bps: 9999,
                    total_bps: 110_000
                }
            );
            assert_eq!(
                drip,
                Some(Drip {
                    length_mm: 450,
                    width_mm: 5,
                    u_jitter_mm: -10,
                    opacity_bps: 9000
                })
            );
        }
        let ink = DripState {
            remainder_bps: 10_000,
            total_bps: 10_000,
        };
        assert_eq!(
            drip_step(ink, Material::MopInk, 10_000, 21, 5)
                .1
                .unwrap()
                .length_mm,
            80
        );
    }

    #[test]
    fn drying_boundaries_use_canvas_time() {
        for (material, duration) in [
            (Material::Matte, 4000),
            (Material::Chrome, 6000),
            (Material::Fluo, 3000),
            (Material::MopInk, 9000),
        ] {
            for (age, wet) in [
                (0, 10_000),
                (duration / 2, 5000),
                (duration - 1, 10_000 / duration),
                (duration, 0),
                (duration + 1, 0),
            ] {
                assert_eq!(wetness(material, 123, 123 + age), wet as u16);
            }
            assert_eq!(wetness(material, u32::MAX, 0), 10_000);
            assert_eq!(wetness(material, 0, u32::MAX), 0);
        }
    }

    #[test]
    fn particles_use_signed_offsets_and_clamped_axes() {
        assert_eq!(
            (
                splatter_count(0, 0),
                splatter_count(95, 95),
                splatter_count(u16::MAX, u16::MAX)
            ),
            (0, 5, 16)
        );
        assert_eq!(splatter_offset(0, 0, u64::MAX), 0);
        for (word, expected) in [(0, -1450), (1450, 0), (2900, 1450), (2901, -1450)] {
            assert_eq!(splatter_offset(u16::MAX, u16::MAX, word), expected);
        }
    }

    #[test]
    fn sensory_presets_real_and_stop() {
        for (preset, opacity) in [
            (Preset::Broad, 9000),
            (Preset::FinePen, 9500),
            (Preset::Marker, 10_000),
            (Preset::Soft, 3500),
        ] {
            let s = sensory(
                Mode::Casual,
                Cap::Needle,
                preset,
                true,
                350,
                0,
                0,
                0,
                u16::MAX,
            );
            assert_eq!(
                s,
                Sensory {
                    hiss_gain_bps: opacity,
                    center_hz: 3025,
                    q_milli: 700 + opacity / 5,
                    rattle_gain_bps: 10_000,
                    haptic_intensity_bps: opacity,
                    haptic_sharpness_bps: opacity
                }
            );
        }
        let s = sensory(
            Mode::Real,
            Cap::Fat,
            Preset::Soft,
            true,
            u16::MAX,
            0,
            u16::MAX,
            u16::MAX,
            17,
        );
        assert_eq!(
            s,
            Sensory {
                hiss_gain_bps: 10_000,
                center_hz: 400,
                q_milli: 2700,
                rattle_gain_bps: 17,
                haptic_intensity_bps: 10_000,
                haptic_sharpness_bps: 10_000
            }
        );
        for (mode, hz) in [(Mode::Real, 5200), (Mode::Casual, 3200)] {
            let stop = sensory(
                mode,
                Cap::Needle,
                Preset::Broad,
                false,
                0,
                u16::MAX,
                10_000,
                10_000,
                65_535,
            );
            assert_eq!(
                stop,
                Sensory {
                    hiss_gain_bps: 0,
                    center_hz: hz,
                    q_milli: 700,
                    rattle_gain_bps: 10_000,
                    haptic_intensity_bps: 0,
                    haptic_sharpness_bps: 0
                }
            );
        }
    }
}
