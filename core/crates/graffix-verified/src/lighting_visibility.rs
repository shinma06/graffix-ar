//! Wall Renderer の照明係数と Street の壁の鮮度。割合はすべて万分率。
use vstd::prelude::*;

verus! {

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub struct LightingMix {
    pub ambient_bps: u16,
    pub bloom_bps: u16,
    pub uv_bps: u16,
}

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub struct WallFreshness {
    pub age_hours: u32,
    pub heat_bps: u16,
    pub opacity_bps: u16,
}

pub open spec fn night_level(lux: u32, elevation: i32) -> int {
    let darkness = 10_000 - vstd::math::min(lux as int, 1000) * 10;
    let sun = (6000 - vstd::math::min(6000, vstd::math::max(-6000, elevation as int))) * 10_000
        / 12_000;
    (darkness + sun) / 2
}

pub open spec fn lighting_result(lux: u32, elevation: i32, mix: LightingMix) -> bool {
    let night = night_level(lux, elevation);
    &&& mix.ambient_bps == 10_000 - 6500 * night / 10_000
    &&& mix.bloom_bps == night
    &&& mix.uv_bps == vstd::math::min(10_000, vstd::math::max(0, 2 * night - 5000))
}

pub fn compute_lighting_state(ambient_lux: u32, sun_elevation_mdeg: i32) -> (mix: LightingMix)
    ensures
        lighting_result(ambient_lux, sun_elevation_mdeg, mix),
        3500 <= mix.ambient_bps <= 10_000,
        mix.bloom_bps <= 10_000,
        mix.uv_bps <= 10_000,
{
    let darkness = 10_000 - ambient_lux.min(1000) as u64 * 10;
    let elevation = (sun_elevation_mdeg as i64).clamp(-6000, 6000);
    let sun = (6000 - elevation) as u64 * 10_000 / 12_000;
    let night = (darkness + sun) / 2;
    LightingMix {
        ambient_bps: (10_000 - 6500 * night / 10_000) as u16,
        bloom_bps: night as u16,
        uv_bps: (2 * night).saturating_sub(5000).min(10_000) as u16,
    }
}

pub proof fn lemma_darkening(
    dark_lux: u32,
    dark_sun: i32,
    dark: LightingMix,
    light_lux: u32,
    light_sun: i32,
    light: LightingMix,
)
    requires
        dark_lux <= light_lux,
        dark_sun <= light_sun,
        lighting_result(dark_lux, dark_sun, dark),
        lighting_result(light_lux, light_sun, light),
    ensures
        dark.ambient_bps <= light.ambient_bps,
        dark.bloom_bps >= light.bloom_bps,
        dark.uv_bps >= light.uv_bps,
{
}

pub open spec fn age(created: u64, now: u64) -> int {
    vstd::math::min(u32::MAX as int, vstd::math::max(0, now - created) / 3_600_000)
}

pub open spec fn heat(hearts: u32, fires: u32) -> int {
    vstd::math::min(10_000, 50 * hearts + 125 * fires)
}

pub open spec fn ttl(heat_bps: int) -> int {
    168 + 168 * heat_bps / 10_000
}

pub open spec fn loss(age_hours: int, ttl_hours: int) -> int {
    10_000 * vstd::math::min(age_hours, ttl_hours) / ttl_hours
}

pub open spec fn freshness_result(
    created: u64,
    hearts: u32,
    fires: u32,
    pinned: bool,
    now: u64,
    wall: WallFreshness,
) -> bool {
    &&& wall.age_hours == age(created, now)
    &&& wall.heat_bps == heat(hearts, fires)
    &&& wall.opacity_bps == if pinned {
        10_000int
    } else {
        10_000 - loss(wall.age_hours as int, ttl(wall.heat_bps as int))
    }
}

proof fn lemma_loss_bounds(hours: int, lifetime: int)
    requires
        hours >= 0,
        lifetime > 0,
    ensures
        0 <= loss(hours, lifetime) <= 10_000,
        hours >= lifetime ==> loss(hours, lifetime) == 10_000,
{
    vstd::arithmetic::div_mod::lemma_div_by_multiple(10_000, lifetime);
    vstd::arithmetic::div_mod::lemma_div_is_ordered(
        10_000 * vstd::math::min(hours, lifetime),
        10_000 * lifetime,
        lifetime,
    );
}

pub fn compute_wall_freshness(
    created_at_ms: u64,
    heart_count: u32,
    fire_count: u32,
    pinned_drop: bool,
    now_ms: u64,
) -> (wall: WallFreshness)
    ensures
        freshness_result(created_at_ms, heart_count, fire_count, pinned_drop, now_ms, wall),
        wall.heat_bps <= 10_000,
        wall.opacity_bps <= 10_000,
{
    let hours = (now_ms.saturating_sub(created_at_ms) / 3_600_000).min(u32::MAX as u64);
    let heat_bps = (50 * heart_count as u64 + 125 * fire_count as u64).min(10_000);
    let lifetime = 168 + 168 * heat_bps / 10_000;
    let opacity = if pinned_drop {
        10_000
    } else {
        proof {
            lemma_loss_bounds(hours as int, lifetime as int);
        }
        10_000 - 10_000 * hours.min(lifetime) / lifetime
    };
    WallFreshness {
        age_hours: hours as u32,
        heat_bps: heat_bps as u16,
        opacity_bps: opacity as u16,
    }
}

pub proof fn lemma_wall_limits(
    created: u64,
    now: u64,
    hearts: u32,
    fires: u32,
    pinned: bool,
    wall: WallFreshness,
)
    requires
        freshness_result(created, hearts, fires, pinned, now, wall),
    ensures
        now <= created ==> wall.age_hours == 0 && wall.opacity_bps == 10_000,
        pinned ==> wall.opacity_bps == 10_000,
        !pinned && wall.age_hours >= ttl(wall.heat_bps as int) ==> wall.opacity_bps == 0,
        50 * hearts + 125 * fires >= 10_000 ==> wall.heat_bps == 10_000,
{
    let lifetime = ttl(wall.heat_bps as int);
    lemma_loss_bounds(wall.age_hours as int, lifetime);
    if now <= created {
        vstd::arithmetic::div_mod::lemma_div_basics_2(lifetime);
    }
}

// 時間を進める場合と反応を増やす場合を一つの順序で扱う。
// 両辺の時刻を等しくすると反応の単調性、反応を等しくすると経過の単調性。
pub proof fn lemma_freshness_order(
    created: u64,
    pinned: bool,
    later: u64,
    earlier: u64,
    fewer_hearts: u32,
    more_hearts: u32,
    fewer_fires: u32,
    more_fires: u32,
    faded: WallFreshness,
    fresh: WallFreshness,
)
    requires
        earlier <= later,
        fewer_hearts <= more_hearts,
        fewer_fires <= more_fires,
        freshness_result(created, fewer_hearts, fewer_fires, pinned, later, faded),
        freshness_result(created, more_hearts, more_fires, pinned, earlier, fresh),
    ensures
        fresh.age_hours <= faded.age_hours,
        fresh.heat_bps >= faded.heat_bps,
        fresh.opacity_bps >= faded.opacity_bps,
{
    let short = ttl(faded.heat_bps as int);
    let long = ttl(fresh.heat_bps as int);
    let younger = fresh.age_hours as int;
    let older = faded.age_hours as int;
    if older >= short {
        lemma_loss_bounds(older, short);
        lemma_loss_bounds(younger, long);
    } else {
        vstd::arithmetic::div_mod::lemma_div_is_ordered_by_denominator(
            10_000 * younger,
            short,
            long,
        );
        vstd::arithmetic::div_mod::lemma_div_is_ordered(10_000 * younger, 10_000 * older, short);
    }
}

} // verus!

#[cfg(test)]
mod tests {
    use super::{LightingMix, compute_lighting_state, compute_wall_freshness};

    #[test]
    fn fixed_day_dusk_and_night_match_renderer_coefficients() {
        for (lux, elevation, expected) in [
            (1000, 6000, (10000, 0, 0)),
            (500, 0, (6750, 5000, 5000)),
            (0, -6000, (3500, 10000, 10000)),
            (u32::MAX, i32::MAX, (10000, 0, 0)),
            (0, i32::MIN, (3500, 10000, 10000)),
            (0, 6000, (6750, 5000, 5000)),
            (1000, -6000, (6750, 5000, 5000)),
        ] {
            let mix = compute_lighting_state(lux, elevation);
            assert_eq!((mix.ambient_bps, mix.bloom_bps, mix.uv_bps), expected);
        }
    }

    #[test]
    fn each_light_input_preserves_order_through_rounding_and_uv_clamps() {
        fn brighter(light: LightingMix, dark: LightingMix) {
            assert!(light.ambient_bps >= dark.ambient_bps);
            assert!(light.bloom_bps <= dark.bloom_bps);
            assert!(light.uv_bps <= dark.uv_bps);
        }
        for sun in [-6001, -6000, -1, 0, 1, 5999, 6000, 6001] {
            for lux in 0..=1000 {
                brighter(
                    compute_lighting_state(lux + 1, sun),
                    compute_lighting_state(lux, sun),
                );
            }
        }
        for lux in [0, 250, 500, 750, 1000, u32::MAX] {
            for sun in -6001..=6000 {
                brighter(
                    compute_lighting_state(lux, sun + 1),
                    compute_lighting_state(lux, sun),
                );
            }
        }
    }

    #[test]
    fn age_heat_lifetime_and_pin_reproduce_the_wall_lifecycle() {
        const HOUR: u64 = 3_600_000;
        for (created, now, hearts, fires, pin, expected) in [
            (1, 0, 0, 0, false, (0, 0, 10000)),
            (0, HOUR - 1, 0, 0, false, (0, 0, 10000)),
            (0, HOUR, 0, 0, false, (1, 0, 9941)),
            (0, 84 * HOUR, 0, 0, false, (84, 0, 5000)),
            (0, 168 * HOUR, 0, 0, false, (168, 0, 0)),
            (0, 168 * HOUR, 0, 0, true, (168, 0, 10000)),
            (0, 168 * HOUR, 0, 80, false, (168, 10000, 5000)),
            (0, 336 * HOUR, 200, 0, false, (336, 10000, 0)),
            (u64::MAX, 0, 1, 1, false, (0, 175, 10000)),
            (0, u64::MAX, u32::MAX, u32::MAX, false, (u32::MAX, 10000, 0)),
            (
                0,
                u64::MAX,
                u32::MAX,
                u32::MAX,
                true,
                (u32::MAX, 10000, 10000),
            ),
        ] {
            let wall = compute_wall_freshness(created, hearts, fires, pin, now);
            assert_eq!((wall.age_hours, wall.heat_bps, wall.opacity_bps), expected);
        }
        let max_age_ms = u64::from(u32::MAX) * HOUR;
        assert_eq!(
            compute_wall_freshness(0, 0, 0, false, max_age_ms - 1).age_hours,
            u32::MAX - 1
        );
        assert_eq!(
            compute_wall_freshness(0, 0, 0, false, max_age_ms + HOUR).age_hours,
            u32::MAX
        );
    }
}
