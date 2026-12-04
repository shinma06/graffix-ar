//! 公開作品の寿命（Unix ms）と不透明度（bps）。

// Cargo ビルドでは証明用の項目が消去される。
use vstd::prelude::*;
#[allow(unused_imports)]
use vstd::{arithmetic::div_mod::*, math::*};

verus! {

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase { Visible, Buffed }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct VisibilityState {
    pub phase: Phase,
    pub remaining_ms: u64,
    pub weathering_bps: u16,
    pub opacity_bps: u16,
}

pub open spec fn life(hearts: u32, fires: u32) -> int {
    (168 + 6 * min(hearts as int, 28) + 12 * min(fires as int, 28)) * 3_600_000
}

pub open spec fn visible_at(age: int, lifespan: int, v: VisibilityState) -> bool {
    let elapsed = min(age, lifespan);
    &&& v.remaining_ms == lifespan - elapsed
    &&& v.weathering_bps == elapsed * 10_000 / lifespan
    &&& v.opacity_bps == 10_000 - v.weathering_bps
    &&& (v.phase == Phase::Buffed) == (v.remaining_ms == 0)
}

pub fn compute_visibility(created_at_ms: u64, heart_count: u32, fire_count: u32, now_ms: u64)
    -> (v: VisibilityState)
    ensures
        visible_at(max(0, now_ms - created_at_ms), life(heart_count, fire_count), v),
        (v.phase == Phase::Buffed) == (v.opacity_bps == 0),
{
    let hearts = heart_count.min(28) as u64;
    let fires = fire_count.min(28) as u64;
    let lifespan = (168 + 6 * hearts + 12 * fires) * 3_600_000;
    let age = now_ms.saturating_sub(created_at_ms);
    let elapsed = age.min(lifespan);
    let remaining_ms = lifespan - elapsed;
    proof {
        assert(604_800_000 <= lifespan <= 2_419_200_000);
        assert(elapsed * 10_000 <= 24_192_000_000_000int);
        lemma_div_by_multiple(10_000, lifespan as int);
        if elapsed < lifespan {
            lemma_div_by_multiple_is_strongly_ordered(elapsed * 10_000, lifespan * 10_000, 10_000, lifespan as int);
        }
    }
    let weathering_bps = (elapsed * 10_000 / lifespan) as u16;
    VisibilityState {
        phase: if remaining_ms == 0 { Phase::Buffed } else { Phase::Visible },
        remaining_ms,
        weathering_bps,
        opacity_bps: 10_000 - weathering_bps,
    }
}

// 比較の対象は同じ公開契約から得た2個の結果。時刻・反応を任意に選べる。
pub proof fn lemma_time_order(created: u64, h: u32, f: u32, t1: u64, t2: u64,
    a: VisibilityState, b: VisibilityState)
    requires
        t1 <= t2,
        visible_at(max(0, t1 - created), life(h, f), a),
        visible_at(max(0, t2 - created), life(h, f), b),
    ensures a.remaining_ms >= b.remaining_ms, a.opacity_bps >= b.opacity_bps,
{
    let l = life(h, f);
    lemma_div_is_ordered(min(max(0, t1 - created), l) * 10_000,
                         min(max(0, t2 - created), l) * 10_000, l);
}

pub proof fn lemma_reaction_order(created: u64, now: u64, h1: u32, f1: u32, h2: u32, f2: u32,
    a: VisibilityState, b: VisibilityState)
    requires
        h1 <= h2, f1 <= f2,
        visible_at(max(0, now - created), life(h1, f1), a),
        visible_at(max(0, now - created), life(h2, f2), b),
    ensures a.remaining_ms <= b.remaining_ms, a.opacity_bps <= b.opacity_bps,
{
    let age = max(0, now - created);
    let l1 = life(h1, f1);
    let l2 = life(h2, f2);
    if age <= l1 {
        lemma_div_is_ordered_by_denominator(age * 10_000, l1, l2);
    } else {
        lemma_div_by_multiple(10_000, l1);
        lemma_div_by_multiple(10_000, l2);
        lemma_div_is_ordered(min(age, l2) * 10_000, l2 * 10_000, l2);
    }
}

}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_six_visibility_rows() {
        use Phase::{Buffed, Visible};
        for (hearts, fires, now, phase, remaining_ms, weathering_bps, opacity_bps) in [
            (0, 0, 0, Visible, 604_800_000, 0, 10_000),
            (0, 0, 302_400_000, Visible, 302_400_000, 5000, 5000),
            (0, 0, 604_799_999, Visible, 1, 9999, 1),
            (0, 0, 604_800_000, Buffed, 0, 10_000, 0),
            (1, 0, 604_800_000, Visible, 21_600_000, 9655, 345),
            (u32::MAX, u32::MAX, 0, Visible, 2_419_200_000, 0, 10_000),
        ] {
            assert_eq!(
                compute_visibility(0, hearts, fires, now),
                VisibilityState {
                    phase,
                    remaining_ms,
                    weathering_bps,
                    opacity_bps
                }
            );
        }
    }

    #[test]
    fn creation_near_clock_limit_and_independent_reaction_caps() {
        let max = u64::MAX;
        assert_eq!(
            compute_visibility(max, 0, 0, 0),
            compute_visibility(0, 0, 0, 0)
        );
        assert_eq!(
            compute_visibility(max - 1, 0, 0, max).remaining_ms,
            604_799_999
        );
        assert_eq!(
            compute_visibility(max - 604_800_000, 0, 0, max).phase,
            Phase::Buffed
        );
        assert_eq!(
            compute_visibility(0, 29, 0, 0),
            compute_visibility(0, 28, 0, 0)
        );
        assert_eq!(
            compute_visibility(0, 0, u32::MAX, 0),
            compute_visibility(0, 0, 28, 0)
        );
        assert_eq!(compute_visibility(0, 0, 1, 0).remaining_ms, 648_000_000);
    }
}
