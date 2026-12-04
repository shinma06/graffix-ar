//! WALL DROP の現地判定と、Locker の64枠に対する権利更新。
use vstd::prelude::*;

verus! {

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub enum ClaimDecision {
    InvalidDrop,
    AlreadyClaimed,
    Upcoming,
    Ended,
    TooFar,
    Eligible,
}

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub enum UnlockStatus {
    Granted,
    AlreadyOwned,
    InvalidReward,
}

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub struct UnlockResult {
    pub owned: u64,
    pub status: UnlockStatus,
}

// 各行は、前の条件に該当しなかった場合だけ候補に入る。
pub open spec fn claim_result(
    start: u64,
    end: u64,
    now: u64,
    distance: u32,
    radius: u32,
    claimed: bool,
    decision: ClaimDecision,
) -> bool {
    let valid = start < end && 1 <= radius <= 500;
    match decision {
        ClaimDecision::InvalidDrop => !valid,
        ClaimDecision::AlreadyClaimed => valid && claimed,
        ClaimDecision::Upcoming => valid && !claimed && now < start,
        ClaimDecision::Ended => valid && !claimed && now >= end,
        ClaimDecision::TooFar => valid && !claimed && start <= now < end && distance > radius,
        ClaimDecision::Eligible => valid && !claimed && start <= now < end && distance <= radius,
    }
}

pub fn can_claim_drop(
    drop_start_ms: u64,
    drop_end_ms: u64,
    now_ms: u64,
    distance_m: u32,
    radius_m: u32,
    already_claimed: bool,
) -> (result: ClaimDecision)
    ensures
        claim_result(
            drop_start_ms,
            drop_end_ms,
            now_ms,
            distance_m,
            radius_m,
            already_claimed,
            result,
        ),
{
    if drop_start_ms >= drop_end_ms || radius_m == 0 || radius_m > 500 {
        ClaimDecision::InvalidDrop
    } else if already_claimed {
        ClaimDecision::AlreadyClaimed
    } else if now_ms < drop_start_ms {
        ClaimDecision::Upcoming
    } else if now_ms >= drop_end_ms {
        ClaimDecision::Ended
    } else if distance_m > radius_m {
        ClaimDecision::TooFar
    } else {
        ClaimDecision::Eligible
    }
}

pub proof fn lemma_eligible_window(
    start: u64,
    end: u64,
    now: u64,
    distance: u32,
    radius: u32,
    claimed: bool,
    result: ClaimDecision,
)
    requires
        claim_result(start, end, now, distance, radius, claimed, result),
    ensures
        result == ClaimDecision::Eligible <==> start <= now < end && 1 <= radius <= 500 && distance
            <= radius && !claimed,
{
}

pub proof fn lemma_claim_precedence(
    start: u64,
    end: u64,
    now: u64,
    distance: u32,
    radius: u32,
    claimed: bool,
    result: ClaimDecision,
)
    requires
        claim_result(start, end, now, distance, radius, claimed, result),
    ensures
        result == ClaimDecision::InvalidDrop <==> !(start < end && 1 <= radius <= 500),
        result == ClaimDecision::AlreadyClaimed <==> start < end && 1 <= radius <= 500 && claimed,
        result == ClaimDecision::Upcoming ==> now < start,
        result == ClaimDecision::Ended ==> now >= end,
        distance == u32::MAX ==> result != ClaimDecision::Eligible,
{
}

pub open spec fn unlock_result(owned: u64, id: u8, result: UnlockResult) -> bool {
    if id >= 64 {
        result.owned == owned && result.status == UnlockStatus::InvalidReward
    } else {
        let mask = 1u64 << id;
        &&& result.owned == owned | mask
        &&& result.status == if owned & mask == 0 {
            UnlockStatus::Granted
        } else {
            UnlockStatus::AlreadyOwned
        }
    }
}

pub fn unlock_reward(owned: u64, reward_id: u8) -> (result: UnlockResult)
    ensures
        unlock_result(owned, reward_id, result),
{
    if reward_id >= 64 {
        return UnlockResult { owned, status: UnlockStatus::InvalidReward };
    }
    let mask = 1u64 << reward_id;
    let status = if owned & mask == 0 {
        UnlockStatus::Granted
    } else {
        UnlockStatus::AlreadyOwned
    };
    UnlockResult { owned: owned | mask, status }
}

pub proof fn lemma_unlock_idempotent(owned: u64, id: u8, first: UnlockResult, second: UnlockResult)
    requires
        unlock_result(owned, id, first),
        unlock_result(first.owned, id, second),
    ensures
        second.owned == first.owned,
        id < 64 ==> second.status == UnlockStatus::AlreadyOwned,
        first.status != UnlockStatus::Granted ==> first.owned == owned,
        // 任意の別の有効枠について、前後の所持 bit は一致する。
        forall|other: u8|
            #![trigger 1u64 << other]
            other < 64 && other != id ==> (first.owned & (1u64 << other)) == (owned & (1u64
                << other)),
{
    if id < 64 {
        assert((owned | (1u64 << id)) & (1u64 << id) != 0) by (bit_vector)
            requires
                id < 64,
        ;
        assert((owned | (1u64 << id)) | (1u64 << id) == owned | (1u64 << id)) by (bit_vector);
        assert(owned & (1u64 << id) != 0 ==> owned | (1u64 << id) == owned) by (bit_vector);
        assert forall|other: u8| #![trigger 1u64 << other] other < 64 && other != id implies (
        first.owned & (1u64 << other)) == (owned & (1u64 << other)) by {
            assert((owned | (1u64 << id)) & (1u64 << other) == owned & (1u64 << other))
                by (bit_vector)
                requires
                    other != id,
            ;
        }
    }
}

pub open spec fn entitlement(owned: u64, kind: u8, slot: u8) -> bool {
    kind <= 1 && slot < 32 && (owned & (1u64 << (32 * kind + slot) as u8)) != 0
}

pub fn has_entitlement(owned: u64, kind: u8, slot: u8) -> (result: bool)
    ensures
        result == entitlement(owned, kind, slot),
{
    kind <= 1 && slot < 32 && (owned & (1u64 << (32 * kind + slot))) != 0
}

pub proof fn lemma_entitled_after_unlock(owned: u64, kind: u8, slot: u8, reward: UnlockResult)
    requires
        kind <= 1,
        slot < 32,
        unlock_result(owned, (32 * kind + slot) as u8, reward),
    ensures
        entitlement(reward.owned, kind, slot),
{
    let id = (32 * kind + slot) as u8;
    assert((owned | (1u64 << id)) & (1u64 << id) != 0) by (bit_vector)
        requires
            id < 64,
    ;
}

} // verus!

#[cfg(test)]
mod tests {
    use super::{
        ClaimDecision, UnlockResult, UnlockStatus, can_claim_drop, has_entitlement, unlock_reward,
    };

    #[test]
    fn claim_uses_the_first_matching_row_including_overlapping_failures() {
        use ClaimDecision::*;
        for (start, end, now, distance, radius, claimed, expected) in [
            (1000, 1000, 999, 501, 500, true, InvalidDrop),
            (2000, 1000, 1500, 0, 1, false, InvalidDrop),
            (1000, 2000, 1500, 0, 0, true, InvalidDrop),
            (1000, 2000, 1500, 0, 501, true, InvalidDrop),
            (1000, 2000, 999, u32::MAX, 500, true, AlreadyClaimed),
            (1000, 2000, u64::MAX, u32::MAX, 500, true, AlreadyClaimed),
            (1000, 2000, 999, u32::MAX, 500, false, Upcoming),
            (1000, 2000, 1000, 500, 500, false, Eligible),
            (1000, 2000, 1999, 0, 1, false, Eligible),
            (1000, 2000, 1999, 501, 500, false, TooFar),
            (1000, 2000, 1999, u32::MAX, 500, false, TooFar),
            (1000, 2000, 2000, u32::MAX, 500, false, Ended),
            (0, u64::MAX, u64::MAX - 1, 0, 1, false, Eligible),
            (0, u64::MAX, u64::MAX, 0, 1, false, Ended),
        ] {
            assert_eq!(
                can_claim_drop(start, end, now, distance, radius, claimed),
                expected
            );
        }
        // SPEC-04 の保存済み高水位を caller が渡したときの判定。
        let persisted_time = 2000;
        let observed_after_restart = 1500;
        assert_eq!(
            can_claim_drop(
                1000,
                2000,
                persisted_time.max(observed_after_restart),
                0,
                1,
                false
            ),
            Ended
        );
    }

    #[test]
    fn unlock_sets_only_the_requested_bit_and_repeats_without_changing_ownership() {
        use UnlockStatus::*;
        for (id, mask) in [
            (0, 1),
            (31, 0x8000_0000),
            (32, 0x1_0000_0000),
            (63, 0x8000_0000_0000_0000),
        ] {
            assert_eq!(
                unlock_reward(0, id),
                UnlockResult {
                    owned: mask,
                    status: Granted
                }
            );
        }
        for id in 0u8..64 {
            let other = 1u64 << ((id + 1) % 64);
            let owned = other | 1u64 << id;
            assert_eq!(
                unlock_reward(other, id),
                UnlockResult {
                    owned,
                    status: Granted
                }
            );
            assert_eq!(
                unlock_reward(owned, id),
                UnlockResult {
                    owned,
                    status: AlreadyOwned
                }
            );
            assert_eq!(
                unlock_reward(u64::MAX, id),
                UnlockResult {
                    owned: u64::MAX,
                    status: AlreadyOwned
                }
            );
            for bit in 0u8..64 {
                assert_eq!(has_entitlement(1u64 << id, bit / 32, bit % 32), bit == id);
            }
        }
        for id in 64..=255 {
            for owned in [0, 1, 0x8000_0000_0000_0000, u64::MAX] {
                assert_eq!(
                    unlock_reward(owned, id),
                    UnlockResult {
                        owned,
                        status: InvalidReward
                    }
                );
            }
        }
    }

    #[test]
    fn entitlement_rejects_out_of_catalog_slots_and_kinds_even_if_full() {
        for (kind, slot) in [(0, 32), (1, 32), (2, 0), (255, 31), (1, 255), (255, 255)] {
            assert!(!has_entitlement(u64::MAX, kind, slot));
        }
        assert!(has_entitlement(0x8000_0000_0000_0000, 1, 31));
        assert!(!has_entitlement(0x8000_0000_0000_0000, 0, 31));
    }
}
