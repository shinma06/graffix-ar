use crate::ffi::{CoreError, RewardId};
use crate::geo::{distance_m, GeoPointF};
use graffix_verified::drop_collection::{self, ClaimDecision, UnlockResult};

pub fn claim_decision(
    drop_start_ms: u64,
    drop_end_ms: u64,
    now_ms: u64,
    distance_m: u32,
    radius_m: u32,
    already_claimed: bool,
) -> ClaimDecision {
    drop_collection::can_claim_drop(
        drop_start_ms,
        drop_end_ms,
        now_ms,
        distance_m,
        radius_m,
        already_claimed,
    )
}
pub fn apply_unlock(owned: u64, reward_id: u8) -> UnlockResult {
    drop_collection::unlock_reward(owned, reward_id)
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum RewardKind {
    Ink,
    Cap,
}
#[derive(Clone, Copy, Debug)]
pub struct RewardSlot(u8);
impl TryFrom<u8> for RewardSlot {
    type Error = CoreError;
    fn try_from(n: u8) -> Result<Self, CoreError> {
        if n < 32 {
            Ok(Self(n))
        } else {
            Err(CoreError::InvalidInput)
        }
    }
}
pub fn is_entitled(owned: u64, kind: RewardKind, slot: RewardSlot) -> bool {
    drop_collection::has_entitlement(owned, kind as u8, slot.0)
}
impl RewardId {
    pub fn parts(self) -> (RewardKind, RewardSlot) {
        let id = self.get();
        (
            if id < 32 {
                RewardKind::Ink
            } else {
                RewardKind::Cap
            },
            RewardSlot(id % 32),
        )
    }
}
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct LocationFixF {
    pub position: GeoPointF,
    pub authorized: bool,
    pub monotonic_age_ms: u64,
    pub horizontal_accuracy_m: f64,
}
pub fn observed_distance(fix: Option<LocationFixF>, spot: GeoPointF, radius_m: u32) -> u32 {
    fix.filter(|f| {
        f.authorized
            && f.monotonic_age_ms <= 30000
            && (0.0..=f64::from(radius_m)).contains(&f.horizontal_accuracy_m)
    })
    .map_or(u32::MAX, |f| distance_m(f.position, spot))
}
