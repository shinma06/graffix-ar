//! Offline Street catalog and optimistic, serializable store transitions.
use crate::drop_collection::{self as drops, LocationFixF, RewardKind};
use crate::ffi::*;
use crate::geo::{distance_m, proximity_cell, GeoPointF};
use crate::{scene, serialize, showcase};
use graffix_verified::drop_collection::{ClaimDecision, UnlockStatus};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

#[derive(Clone, Debug, uniffi::Record)]
pub struct StreetStoreSnapshotF {
    pub revision: u64,
    pub data: Vec<u8>,
}
/// The host must durably commit bytes iff the expected revision matches,
/// atomically advancing it by one. Store errors abort the operation.
#[uniffi::export(callback_interface)]
pub trait StreetStore: Send + Sync {
    fn read(&self) -> Result<StreetStoreSnapshotF, CoreError>;
    fn compare_exchange(&self, expected_revision: u64, data: Vec<u8>) -> Result<bool, CoreError>;
}
#[derive(
    Clone, Copy, Debug, Eq, PartialEq, Ord, PartialOrd, Serialize, Deserialize, uniffi::Enum,
)]
pub enum ReactionKind {
    Heart,
    Fire,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, uniffi::Record)]
pub struct ReactionF {
    pub hearts: u32,
    pub fires: u32,
    pub already_set: bool,
}
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, uniffi::Record)]
pub struct ReactionSummaryF {
    pub heart_count: u32,
    pub fire_count: u32,
    pub reacted_heart: bool,
    pub reacted_fire: bool,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize, uniffi::Enum)]
pub enum ClaimDecisionF {
    InvalidDrop,
    AlreadyClaimed,
    Upcoming,
    Ended,
    TooFar,
    Eligible,
}
impl From<ClaimDecision> for ClaimDecisionF {
    fn from(d: ClaimDecision) -> Self {
        match d {
            ClaimDecision::InvalidDrop => Self::InvalidDrop,
            ClaimDecision::AlreadyClaimed => Self::AlreadyClaimed,
            ClaimDecision::Upcoming => Self::Upcoming,
            ClaimDecision::Ended => Self::Ended,
            ClaimDecision::TooFar => Self::TooFar,
            ClaimDecision::Eligible => Self::Eligible,
        }
    }
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct ClaimReceiptF {
    pub drop_id: DropId,
    pub decision: ClaimDecisionF,
    pub reward_id: Option<RewardId>,
    pub unlocked: bool,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SpotKindF {
    LiveDrop,
    NightNeon,
    LegalWall,
    MyPieces,
}
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct SpotF {
    pub id: SpotId,
    pub position: GeoPointF,
    pub kind: SpotKindF,
    pub title: String,
    pub creator_id: CreatorId,
    pub work_id: Option<WorkId>,
    pub drop_id: Option<DropId>,
    pub reward_id: Option<RewardId>,
    pub practice_only: bool,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum FeedKindF {
    Piece,
    Replay,
    WallDrop,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct FeedItemF {
    pub work_id: WorkId,
    pub kind: FeedKindF,
    pub title: String,
    pub creator_id: CreatorId,
    pub replay_id: WorkId,
    pub drop_id: Option<DropId>,
    pub updated_at_ms: u64,
    pub heart_count: u32,
    pub fire_count: u32,
    pub reacted_heart: bool,
    pub reacted_fire: bool,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct FeedPageF {
    pub items: Vec<FeedItemF>,
    pub next: Option<WorkId>,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct VerifiedLinkF {
    pub kind: u8,
    pub key: Vec<u8>,
    pub url: String,
    pub verification_record: String,
}
/// Evidence IDs identify an ownership / rights check in the trusted catalog.
#[derive(Clone, Debug, uniffi::Record)]
pub struct CatalogLinkF {
    pub creator_id: CreatorId,
    pub drop_id: Option<DropId>,
    pub kind: u8,
    pub key: Vec<u8>,
    pub verification_record: String,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct ProfileF {
    pub id: CreatorId,
    pub name: String,
    pub verified_links: Vec<VerifiedLinkF>,
    pub works: Vec<WorkId>,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct RewardF {
    pub id: RewardId,
    pub kind: RewardKind,
    pub title: String,
    pub finish: FinishF,
    pub cap: SprayCapF,
    pub color: ColorF,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct LockerItemF {
    pub reward: RewardF,
    pub source: DropId,
    pub equipped: bool,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct LockerF {
    pub collector_id: CollectorId,
    pub items: Vec<LockerItemF>,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct WallDropF {
    pub id: DropId,
    pub creator_id: CreatorId,
    pub work_id: WorkId,
    pub spot_id: SpotId,
    pub start_ms: u64,
    pub end_ms: u64,
    pub radius_m: u32,
    pub reward: RewardF,
    pub track_title: String,
    pub music_creator: String,
    pub beat_intervals_ms: Vec<u16>,
    pub music_link: Option<VerifiedLinkF>,
    pub credit: String,
}

pub(crate) struct Piece {
    pub entry: FeedItemF,
    pub spot: SpotF,
    pub drop: WallDropF,
    pub artist: String,
    pub drawing: crate::canvas::Drawing,
}
#[derive(Default, Serialize, Deserialize)]
struct Collection {
    owned: u64,
    receipts: BTreeMap<DropId, ClaimReceiptF>,
    ink: Option<RewardId>,
    cap: Option<RewardId>,
    notified: BTreeSet<DropId>,
}
#[derive(Clone, Serialize, Deserialize)]
struct Draft {
    title: String,
    updated_at_ms: u64,
    spot: Option<SpotId>,
    published: bool,
}
#[derive(Default, Serialize, Deserialize)]
struct Store {
    #[serde(default)]
    first_run_ms: Option<u64>,
    last_observed_ms: u64,
    collections: BTreeMap<CollectorId, Collection>,
    reactions: BTreeMap<WorkId, BTreeSet<(CollectorId, ReactionKind)>>,
    drafts: BTreeMap<WorkId, Draft>,
}
/// Authorize the target before touching the persistent store.
struct DeleteDraft<'a>(&'a WorkId);

impl<'a> DeleteDraft<'a> {
    fn new(id: &'a WorkId, showcase: bool) -> Result<Self, CoreError> {
        if showcase {
            Err(CoreError::InvalidInput)
        } else {
            Ok(Self(id))
        }
    }

    fn apply(
        &self,
        remove_draft: impl FnOnce(&WorkId) -> bool,
        remove_reactions: impl FnOnce(&WorkId) -> bool,
    ) -> bool {
        let draft = remove_draft(self.0);
        let reactions = remove_reactions(self.0);
        draft || reactions
    }
}

impl Store {
    fn observe(&mut self, now: u64) -> u64 {
        self.last_observed_ms = self.last_observed_ms.max(now);
        self.last_observed_ms
    }
    fn summary(&self, id: &WorkId, collector: Option<&CollectorId>) -> ReactionSummaryF {
        let (heart_count, fire_count) = self.counts(id);
        let reacted = |kind| {
            collector.is_some_and(|c| {
                self.reactions
                    .get(id)
                    .is_some_and(|set| set.contains(&(c.clone(), kind)))
            })
        };
        ReactionSummaryF {
            heart_count,
            fire_count,
            reacted_heart: reacted(ReactionKind::Heart),
            reacted_fire: reacted(ReactionKind::Fire),
        }
    }
    fn counts(&self, id: &WorkId) -> (u32, u32) {
        let Some(set) = self.reactions.get(id) else {
            return (0, 0);
        };
        let hearts = set
            .iter()
            .filter(|(_, r)| *r == ReactionKind::Heart)
            .count();
        (hearts as u32, (set.len() - hearts) as u32)
    }
}
#[derive(uniffi::Object)]
pub struct StreetRepository {
    store: Box<dyn StreetStore>,
    catalog: Vec<Piece>,
    profile_links: BTreeMap<CreatorId, Vec<VerifiedLinkF>>,
}
impl StreetRepository {
    fn read(&self) -> Result<(u64, Store), CoreError> {
        Self::read_store(self.store.as_ref())
    }
    fn read_store(store: &dyn StreetStore) -> Result<(u64, Store), CoreError> {
        let s = store.read()?;
        let data = if s.data.is_empty() && s.revision == 0 {
            Store::default()
        } else {
            serde_json::from_slice(&s.data).map_err(|e| CoreError::CorruptData(e.to_string()))?
        };
        Ok((s.revision, data))
    }
    fn transact<T>(&self, f: impl Fn(&mut Store) -> Result<T, CoreError>) -> Result<T, CoreError> {
        self.transact_if_changed(|s| f(s).map(|result| (result, true)))
    }
    fn observe<T>(
        &self,
        now: u64,
        query: impl Fn(&Store, u64) -> Result<T, CoreError>,
    ) -> Result<T, CoreError> {
        self.transact_if_changed(|s| {
            let changed = now > s.last_observed_ms;
            let effective_now = s.observe(now);
            Ok((query(s, effective_now)?, changed))
        })
    }
    fn transact_if_changed<T>(
        &self,
        f: impl Fn(&mut Store) -> Result<(T, bool), CoreError>,
    ) -> Result<T, CoreError> {
        for _ in 0..64 {
            let (rev, mut state) = self.read()?;
            let (result, changed) = f(&mut state)?;
            if !changed {
                return Ok(result);
            }
            rev.checked_add(1).ok_or(CoreError::Conflict)?;
            let bytes =
                serde_json::to_vec(&state).map_err(|e| CoreError::CorruptData(e.to_string()))?;
            if self.store.compare_exchange(rev, bytes)? {
                return Ok(result);
            }
        }
        Err(CoreError::Conflict)
    }
    fn open_at(store: Box<dyn StreetStore>, now: u64) -> Result<Self, CoreError> {
        for _ in 0..64 {
            let (revision, mut data) = Self::read_store(store.as_ref())?;
            if revision == 0 && data.first_run_ms.is_none() {
                data.first_run_ms = Some(now);
                data.observe(now);
                let bytes =
                    serde_json::to_vec(&data).map_err(|e| CoreError::CorruptData(e.to_string()))?;
                if !store.compare_exchange(revision, bytes)? {
                    continue;
                }
            }
            return Ok(Self {
                store,
                catalog: showcase::catalog(data.first_run_ms),
                profile_links: BTreeMap::new(),
            });
        }
        Err(CoreError::Conflict)
    }
    fn piece(&self, id: &WorkId) -> Option<&Piece> {
        self.catalog.iter().find(|p| p.entry.work_id == *id)
    }
    fn drop_piece(&self, id: &DropId) -> Result<&Piece, CoreError> {
        self.catalog
            .iter()
            .find(|p| p.drop.id == *id)
            .ok_or(CoreError::InvalidInput)
    }
    fn all_spots(&self, s: &Store) -> Vec<SpotF> {
        let mut spots: Vec<_> = self.catalog.iter().map(|p| p.spot.clone()).collect();
        for (id, d) in &s.drafts {
            if let Some(spot) = d
                .spot
                .as_ref()
                .and_then(|id| self.catalog.iter().find(|p| p.spot.id == *id))
            {
                let mut sp = spot.spot.clone();
                sp.id = SpotId::try_from(id.as_str().to_string()).expect("validated work slug");
                sp.work_id = Some(id.clone());
                sp.kind = SpotKindF::MyPieces;
                sp.creator_id = local_creator();
                sp.drop_id = None;
                sp.reward_id = None;
                sp.title = d.title.clone();
                spots.push(sp)
            }
        }
        spots
    }
    fn entries(&self, s: &Store) -> Vec<FeedItemF> {
        let mut entries: Vec<_> = self.catalog.iter().map(|p| p.entry.clone()).collect();
        entries.extend(
            s.drafts
                .iter()
                .filter(|(_, d)| d.published)
                .map(|(id, d)| FeedItemF {
                    work_id: id.clone(),
                    kind: FeedKindF::Piece,
                    title: d.title.clone(),
                    creator_id: local_creator(),
                    replay_id: id.clone(),
                    drop_id: None,
                    updated_at_ms: d.updated_at_ms,
                    heart_count: 0,
                    fire_count: 0,
                    reacted_heart: false,
                    reacted_fire: false,
                }),
        );
        entries.sort_by(|a, b| {
            b.updated_at_ms
                .cmp(&a.updated_at_ms)
                .then_with(|| a.work_id.cmp(&b.work_id))
        });
        entries
    }
}
fn local_creator() -> CreatorId {
    CreatorId::try_from("local".to_string()).unwrap()
}
fn decision(p: &Piece, now: u64, claimed: bool, fix: Option<LocationFixF>) -> ClaimDecisionF {
    let d = &p.drop;
    drops::claim_decision(
        d.start_ms,
        d.end_ms,
        now,
        drops::observed_distance(fix, p.spot.position, d.radius_m),
        d.radius_m,
        claimed,
    )
    .into()
}
#[uniffi::export]
impl StreetRepository {
    #[uniffi::constructor]
    pub fn new(store: Box<dyn StreetStore>) -> Result<Arc<Self>, CoreError> {
        Self::with_catalog_links(store, vec![])
    }
    /// The trusted catalog loader supplies ownership records. Fictional profiles have no external account by default.
    #[uniffi::constructor]
    pub fn with_catalog_links(
        store: Box<dyn StreetStore>,
        links: Vec<CatalogLinkF>,
    ) -> Result<Arc<Self>, CoreError> {
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_err(|_| CoreError::InvalidInput)?
            .as_millis() as u64;
        let mut repo = Self::open_at(store, now)?;
        let mut seen = BTreeSet::new();
        for l in links {
            if !repo
                .catalog
                .iter()
                .any(|p| p.entry.creator_id == l.creator_id)
                || l.verification_record.trim().is_empty()
                || l.verification_record.len() > 256
                || l.verification_record.chars().any(char::is_control)
                || !seen.insert((l.creator_id.clone(), l.drop_id.clone(), l.kind))
            {
                return Err(CoreError::InvalidInput);
            }
            let url = crate::geo::external_url(l.kind, l.key.clone())?;
            let reference = VerifiedLinkF {
                kind: l.kind,
                key: l.key,
                url,
                verification_record: l.verification_record,
            };
            if let Some(drop_id) = l.drop_id {
                let p = repo
                    .catalog
                    .iter_mut()
                    .find(|p| p.drop.id == drop_id && p.entry.creator_id == l.creator_id)
                    .ok_or(CoreError::InvalidInput)?;
                if !(17..=19).contains(&l.kind) || p.drop.music_link.is_some() {
                    return Err(CoreError::InvalidInput);
                }
                p.drop.music_link = Some(reference);
            } else {
                repo.profile_links
                    .entry(l.creator_id)
                    .or_default()
                    .push(reference)
            }
        }
        Ok(Arc::new(repo))
    }
    pub fn feed(&self, after: Option<WorkId>, limit: u16) -> Result<FeedPageF, CoreError> {
        self.feed_for_collector(after, limit, None)
    }
    pub fn feed_for_collector(
        &self,
        after: Option<WorkId>,
        limit: u16,
        collector_id: Option<CollectorId>,
    ) -> Result<FeedPageF, CoreError> {
        if !(1..=100).contains(&limit) {
            return Err(CoreError::InvalidInput);
        }
        let (_, s) = self.read()?;
        let entries = self.entries(&s);
        let start = match after {
            None => 0,
            Some(id) => {
                entries
                    .iter()
                    .position(|e| e.work_id == id)
                    .ok_or(CoreError::InvalidInput)?
                    + 1
            }
        };
        let end = (start + usize::from(limit)).min(entries.len());
        let mut items = entries[start..end].to_vec();
        for item in &mut items {
            let reaction = s.summary(&item.work_id, collector_id.as_ref());
            item.heart_count = reaction.heart_count;
            item.fire_count = reaction.fire_count;
            item.reacted_heart = reaction.reacted_heart;
            item.reacted_fire = reaction.reacted_fire;
        }
        let next = if end < entries.len() {
            items.last().map(|e| e.work_id.clone())
        } else {
            None
        };
        Ok(FeedPageF { items, next })
    }
    pub fn profile(&self, id: CreatorId) -> Result<ProfileF, CoreError> {
        let (_, s) = self.read()?;
        let name = if id == local_creator() {
            "自分".to_owned()
        } else {
            self.catalog
                .iter()
                .find(|p| p.entry.creator_id == id)
                .ok_or(CoreError::InvalidInput)?
                .artist
                .clone()
        };
        Ok(ProfileF {
            works: self
                .entries(&s)
                .into_iter()
                .filter(|e| e.creator_id == id)
                .map(|e| e.work_id)
                .collect(),
            verified_links: self.profile_links.get(&id).cloned().unwrap_or_default(),
            id,
            name,
        })
    }
    pub fn spots(
        &self,
        filter: Vec<SpotKindF>,
        center: Option<GeoPointF>,
    ) -> Result<Vec<SpotF>, CoreError> {
        let center = center.map(GeoPointF::normalized).transpose()?;
        let mut spots = self.all_spots(&self.read()?.1);
        spots.retain(|s| filter.contains(&s.kind));
        spots.sort_by_cached_key(|s| (center.map(|c| distance_m(c, s.position)), s.id.clone()));
        Ok(spots)
    }
    pub fn spot(&self, id: SpotId) -> Result<SpotF, CoreError> {
        self.all_spots(&self.read()?.1)
            .into_iter()
            .find(|s| s.id == id)
            .ok_or(CoreError::InvalidInput)
    }
    pub fn nearby_cells(
        &self,
        center: GeoPointF,
        subscribed: bool,
        available_slots: u8,
    ) -> Result<Vec<u32>, CoreError> {
        if !subscribed {
            return Ok(vec![]);
        }
        let spots = self.spots(
            vec![
                SpotKindF::LiveDrop,
                SpotKindF::NightNeon,
                SpotKindF::LegalWall,
            ],
            Some(center),
        )?;
        let mut used = BTreeSet::new();
        Ok(spots
            .into_iter()
            .map(|s| proximity_cell(s.position))
            .collect::<Result<Vec<_>, _>>()?
            .into_iter()
            .filter(|c| used.insert(*c))
            .take(usize::from(available_slots.min(20)))
            .collect())
    }
    pub fn drop_details(&self, id: DropId) -> Result<WallDropF, CoreError> {
        Ok(self.drop_piece(&id)?.drop.clone())
    }
    pub fn showcase_canvas(&self, work_id: WorkId) -> Result<Vec<u8>, CoreError> {
        serialize::encode(&self.piece(&work_id).ok_or(CoreError::InvalidInput)?.drawing)
    }
    pub fn reaction_summary(
        &self,
        work_id: WorkId,
        collector_id: CollectorId,
    ) -> Result<ReactionSummaryF, CoreError> {
        let (_, s) = self.read()?;
        if self.piece(&work_id).is_none() && !s.drafts.contains_key(&work_id) {
            return Err(CoreError::InvalidInput);
        }
        Ok(s.summary(&work_id, Some(&collector_id)))
    }
    pub fn react(
        &self,
        work_id: WorkId,
        collector_id: CollectorId,
        kind: ReactionKind,
    ) -> Result<ReactionF, CoreError> {
        self.transact(|s| {
            if self.piece(&work_id).is_none() && !s.drafts.contains_key(&work_id) {
                return Err(CoreError::InvalidInput);
            }
            let already_set = !s
                .reactions
                .entry(work_id.clone())
                .or_default()
                .insert((collector_id.clone(), kind));
            let (hearts, fires) = s.counts(&work_id);
            Ok(ReactionF {
                hearts,
                fires,
                already_set,
            })
        })
    }
    pub fn wall_freshness(
        &self,
        work_id: WorkId,
        now_ms: u64,
    ) -> Result<WallFreshnessF, CoreError> {
        self.observe(now_ms, |s, now| {
            let (created, pinned) = if let Some(p) = self.piece(&work_id) {
                (
                    p.drawing.created_at_ms,
                    (p.drop.start_ms..p.drop.end_ms).contains(&now),
                )
            } else {
                (
                    s.drafts
                        .get(&work_id)
                        .ok_or(CoreError::InvalidInput)?
                        .updated_at_ms,
                    false,
                )
            };
            let (h, f) = s.counts(&work_id);
            Ok(scene::compute_wall_freshness(created, h, f, pinned, now))
        })
    }
    pub fn drop_status(
        &self,
        drop_id: DropId,
        collector_id: CollectorId,
        now_ms: u64,
        fix: Option<LocationFixF>,
    ) -> Result<ClaimDecisionF, CoreError> {
        let p = self.drop_piece(&drop_id)?;
        self.observe(now_ms, |s, now| {
            let claimed = s
                .collections
                .get(&collector_id)
                .is_some_and(|c| c.receipts.contains_key(&drop_id));
            Ok(decision(p, now, claimed, fix))
        })
    }
    pub fn claim_drop(
        &self,
        drop_id: DropId,
        collector_id: CollectorId,
        now_ms: u64,
        fix: Option<LocationFixF>,
    ) -> Result<ClaimReceiptF, CoreError> {
        let p = self.drop_piece(&drop_id)?;
        self.transact(|s| {
            let now = s.observe(now_ms);
            if let Some(prev) = s
                .collections
                .get(&collector_id)
                .and_then(|c| c.receipts.get(&drop_id))
            {
                return Ok(prev.clone());
            }
            let result = decision(p, now, false, fix);
            let mut receipt = ClaimReceiptF {
                drop_id: drop_id.clone(),
                decision: result,
                reward_id: None,
                unlocked: false,
            };
            if result == ClaimDecisionF::Eligible {
                let c = s.collections.entry(collector_id.clone()).or_default();
                let reward = p.drop.reward.id;
                let unlock = drops::apply_unlock(c.owned, reward.get());
                receipt.unlocked = match unlock.status {
                    UnlockStatus::Granted => true,
                    UnlockStatus::AlreadyOwned => false,
                    UnlockStatus::InvalidReward => return Err(CoreError::InvalidInput),
                };
                c.owned = unlock.owned;
                receipt.reward_id = Some(reward);
                c.receipts.insert(drop_id.clone(), receipt.clone());
            }
            Ok(receipt)
        })
    }
    pub fn notify_entry(
        &self,
        drop_id: DropId,
        collector_id: CollectorId,
        now_ms: u64,
        fix: Option<LocationFixF>,
        subscribed: bool,
    ) -> Result<bool, CoreError> {
        let p = self.drop_piece(&drop_id)?;
        self.transact(|s| {
            let now = s.observe(now_ms);
            if !subscribed || decision(p, now, false, fix) != ClaimDecisionF::Eligible {
                return Ok(false);
            }
            let c = s.collections.entry(collector_id.clone()).or_default();
            Ok(!c.receipts.contains_key(&drop_id) && c.notified.insert(drop_id.clone()))
        })
    }
    pub fn locker(&self, id: CollectorId) -> Result<LockerF, CoreError> {
        let (_, s) = self.read()?;
        let mut items = vec![];
        if let Some(c) = s.collections.get(&id) {
            for receipt in c.receipts.values().filter(|r| r.unlocked) {
                let reward = self.drop_piece(&receipt.drop_id)?.drop.reward.clone();
                let (kind, slot) = reward.id.parts();
                if !drops::is_entitled(c.owned, kind, slot) {
                    return Err(serialize::corrupt("entitlement"));
                }
                items.push(LockerItemF {
                    equipped: c.ink == Some(reward.id) || c.cap == Some(reward.id),
                    reward,
                    source: receipt.drop_id.clone(),
                })
            }
        }
        Ok(LockerF {
            collector_id: id,
            items,
        })
    }
    pub fn equip(
        &self,
        collector_id: CollectorId,
        reward_id: RewardId,
    ) -> Result<RewardF, CoreError> {
        let reward = self
            .catalog
            .iter()
            .map(|p| &p.drop.reward)
            .find(|r| r.id == reward_id)
            .ok_or(CoreError::InvalidInput)?;
        self.transact(|s| {
            let c = s.collections.entry(collector_id.clone()).or_default();
            let (kind, slot) = reward_id.parts();
            if !drops::is_entitled(c.owned, kind, slot) {
                return Err(CoreError::NotEntitled);
            }
            match kind {
                RewardKind::Ink => c.ink = Some(reward_id),
                RewardKind::Cap => c.cap = Some(reward_id),
            }
            Ok(reward.clone())
        })
    }
    pub fn register_draft(&self, work_id: WorkId, bytes: Vec<u8>) -> Result<(), CoreError> {
        if self.piece(&work_id).is_some()
            || self
                .catalog
                .iter()
                .any(|p| p.spot.id.as_str() == work_id.as_str())
        {
            return Err(CoreError::Conflict);
        }
        let d = serialize::decode(&bytes)?;
        self.transact(|s| {
            let draft = s.drafts.entry(work_id.clone()).or_insert(Draft {
                title: String::new(),
                updated_at_ms: 0,
                spot: None,
                published: false,
            });
            draft.title.clone_from(&d.title);
            draft.updated_at_ms = d.created_at_ms;
            Ok(())
        })
    }
    pub fn publish(&self, work_id: WorkId, spot_id: Option<SpotId>) -> Result<(), CoreError> {
        if spot_id
            .as_ref()
            .is_some_and(|id| !self.catalog.iter().any(|p| p.spot.id == *id))
        {
            return Err(CoreError::InvalidInput);
        }
        self.transact(|s| {
            let d = s.drafts.get_mut(&work_id).ok_or(CoreError::InvalidInput)?;
            d.published = true;
            d.spot.clone_from(&spot_id);
            Ok(())
        })
    }
    pub fn unpublish(&self, work_id: WorkId) -> Result<(), CoreError> {
        self.transact(|s| {
            let d = s.drafts.get_mut(&work_id).ok_or(CoreError::InvalidInput)?;
            d.published = false;
            d.spot = None;
            Ok(())
        })
    }

    pub fn delete_draft(&self, work_id: WorkId) -> Result<(), CoreError> {
        let delete = DeleteDraft::new(&work_id, self.piece(&work_id).is_some())?;
        self.transact_if_changed(|s| {
            Ok((
                (),
                delete.apply(
                    |id| s.drafts.remove(id).is_some(),
                    |id| s.reactions.remove(id).is_some(),
                ),
            ))
        })
    }
}

#[cfg(kani)]
mod proofs {
    use super::*;

    #[kani::proof]
    fn observed_time_never_rolls_back() {
        let before = kani::any();
        let mut store = Store {
            last_observed_ms: before,
            ..Store::default()
        };
        let now = kani::any();
        let high = store.observe(now);
        assert!(high >= before && high >= now && store.last_observed_ms == high);
        assert_eq!(store.observe(before), high);
    }

    #[kani::proof]
    #[kani::unwind(16)]
    fn deletion_is_idempotent_and_rejects_showcase() {
        let id = WorkId::try_from("a".to_owned()).unwrap();
        let (mut draft, mut reacted, showcase): (bool, bool, bool) = kani::any();
        let existed = draft || reacted;
        match DeleteDraft::new(&id, showcase) {
            Ok(delete) => {
                assert!(!showcase);
                let mut apply = || {
                    delete.apply(
                        |target| {
                            assert_eq!(target, &id);
                            std::mem::take(&mut draft)
                        },
                        |target| {
                            assert_eq!(target, &id);
                            std::mem::take(&mut reacted)
                        },
                    )
                };
                assert_eq!(apply(), existed);
                assert!(!apply());
                assert!(!draft && !reacted);
            }
            Err(e) => assert!(showcase && e == CoreError::InvalidInput),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;
    use std::sync::{
        atomic::{AtomicBool, Ordering},
        Mutex,
    };
    #[derive(Default)]
    struct Shared {
        value: Mutex<(u64, Vec<u8>)>,
        fail: AtomicBool,
    }
    struct StoreAdapter(Arc<Shared>);
    impl StreetStore for StoreAdapter {
        fn read(&self) -> Result<StreetStoreSnapshotF, CoreError> {
            let s = self.0.value.lock().unwrap();
            Ok(StreetStoreSnapshotF {
                revision: s.0,
                data: s.1.clone(),
            })
        }
        fn compare_exchange(
            &self,
            expected_revision: u64,
            data: Vec<u8>,
        ) -> Result<bool, CoreError> {
            if self.0.fail.load(Ordering::SeqCst) {
                return Err(CoreError::Conflict);
            }
            let mut s = self.0.value.lock().unwrap();
            if s.0 != expected_revision {
                return Ok(false);
            }
            *s = (expected_revision + 1, data);
            Ok(true)
        }
    }
    fn open(store: &Arc<Shared>) -> Arc<StreetRepository> {
        Arc::new(
            StreetRepository::open_at(Box::new(StoreAdapter(Arc::clone(store))), 1_830_297_600_000)
                .unwrap(),
        )
    }
    fn user() -> CollectorId {
        CollectorId::try_from("local-collector".to_owned()).unwrap()
    }
    fn fix(p: &Piece) -> Option<LocationFixF> {
        Some(LocationFixF {
            position: p.spot.position,
            authorized: true,
            monotonic_age_ms: 30000,
            horizontal_accuracy_m: 50.,
        })
    }
    #[test]
    fn fresh_2028_install_seeds_once_and_keeps_four_drops_bright_and_eligible() {
        const JAN_1_2028: u64 = 1_830_297_600_000;
        let disk = Arc::new(Shared::default());
        let open_at = |now| {
            StreetRepository::open_at(Box::new(StoreAdapter(Arc::clone(&disk))), now).unwrap()
        };
        let repo = open_at(JAN_1_2028);
        let reopened = open_at(JAN_1_2028 + 40 * 86_400_000);
        assert_eq!(repo.catalog.len(), 4);
        for p in &reopened.catalog {
            assert_eq!(p.drawing.created_at_ms, JAN_1_2028);
            assert_eq!(
                (p.drop.start_ms, p.drop.end_ms),
                (JAN_1_2028, JAN_1_2028 + 28 * 86_400_000)
            );
            assert_eq!(
                repo.drop_status(p.drop.id.clone(), user(), JAN_1_2028, fix(p))
                    .unwrap(),
                ClaimDecisionF::Eligible
            );
            assert_eq!(
                repo.wall_freshness(p.entry.work_id.clone(), JAN_1_2028)
                    .unwrap()
                    .opacity_bps,
                10000
            );
        }
        assert_eq!(disk.value.lock().unwrap().0, 1);
        let p = &repo.catalog[0];
        repo.drop_status(p.drop.id.clone(), user(), p.drop.end_ms, None)
            .unwrap();
        disk.fail.store(true, Ordering::SeqCst);
        assert_eq!(
            repo.drop_status(p.drop.id.clone(), user(), JAN_1_2028, fix(p))
                .unwrap(),
            ClaimDecisionF::Ended
        );
        assert_eq!(
            repo.wall_freshness(p.entry.work_id.clone(), p.drop.end_ms)
                .unwrap()
                .opacity_bps,
            0
        );
        assert_eq!(
            repo.wall_freshness(p.entry.work_id.clone(), p.drop.end_ms + 1),
            Err(CoreError::Conflict)
        );
        assert_eq!(disk.value.lock().unwrap().0, 2);
    }

    #[test]
    fn legacy_store_reopens_without_shifting_existing_windows() {
        let disk = Arc::new(Shared::default());
        *disk.value.lock().unwrap() = (
            7,
            br#"{"collections":{},"drafts":{},"reactions":{},"last_observed_ms":1830297600000}"#
                .to_vec(),
        );
        let repo = open(&disk);
        let p = &repo.catalog[3];
        assert_eq!(p.drop.start_ms, 1_796_342_400_000);
        assert_eq!(
            repo.drop_status(p.drop.id.clone(), user(), p.drop.start_ms, fix(p))
                .unwrap(),
            ClaimDecisionF::Ended
        );
        assert_eq!(disk.value.lock().unwrap().0, 7);
    }

    #[test]
    fn feed_and_summary_show_each_collectors_reactions_without_writing() {
        let disk = Arc::new(Shared::default());
        let repo = open(&disk);
        let id = repo.catalog[0].entry.work_id.clone();
        let other = CollectorId::try_from("other".to_owned()).unwrap();
        repo.react(id.clone(), user(), ReactionKind::Heart).unwrap();
        repo.react(id.clone(), other.clone(), ReactionKind::Fire)
            .unwrap();
        let revision = disk.value.lock().unwrap().0;
        for (who, heart, fire) in [
            (Some(user()), true, false),
            (Some(other), false, true),
            (None, false, false),
        ] {
            let page = repo.feed_for_collector(None, 10, who.clone()).unwrap();
            let row = page.items.iter().find(|e| e.work_id == id).unwrap();
            assert_eq!(
                (
                    row.heart_count,
                    row.fire_count,
                    row.reacted_heart,
                    row.reacted_fire
                ),
                (1, 1, heart, fire)
            );
            if let Some(c) = who {
                let summary = repo.reaction_summary(id.clone(), c).unwrap();
                assert_eq!(
                    (
                        summary.heart_count,
                        summary.fire_count,
                        summary.reacted_heart,
                        summary.reacted_fire
                    ),
                    (1, 1, heart, fire)
                );
            }
        }
        assert_eq!(disk.value.lock().unwrap().0, revision);
    }

    #[test]
    fn unusable_fixes_cannot_grant_rewards_even_when_the_catalog_wall_is_at_the_fix() {
        let disk = Arc::new(Shared::default());
        let repo = open(&disk);
        let piece = &repo.catalog[0];
        let good = fix(piece).unwrap();
        let now = piece.drop.start_ms;
        let drop = piece.drop.id.clone();
        for location in [
            None,
            Some(LocationFixF {
                authorized: false,
                ..good
            }),
            Some(LocationFixF {
                monotonic_age_ms: 30001,
                ..good
            }),
            Some(LocationFixF {
                horizontal_accuracy_m: -1.,
                ..good
            }),
            Some(LocationFixF {
                horizontal_accuracy_m: f64::NAN,
                ..good
            }),
            Some(LocationFixF {
                horizontal_accuracy_m: f64::from(piece.drop.radius_m) + 1.,
                ..good
            }),
            Some(LocationFixF {
                position: GeoPointF { lat: 91., lon: 0. },
                ..good
            }),
        ] {
            assert_eq!(
                drops::observed_distance(location, piece.spot.position, piece.drop.radius_m),
                u32::MAX
            );
            let receipt = repo
                .claim_drop(drop.clone(), user(), now, location)
                .unwrap();
            assert_eq!(receipt.decision, ClaimDecisionF::TooFar);
            assert!(!receipt.unlocked);
        }
        let exact = LocationFixF {
            monotonic_age_ms: 30000,
            horizontal_accuracy_m: f64::from(piece.drop.radius_m),
            ..good
        };
        assert!(
            repo.claim_drop(drop, user(), now, Some(exact))
                .unwrap()
                .unlocked
        );
    }

    #[test]
    fn independent_repositories_claim_once_and_abort_on_failed_write() {
        let shared = Arc::new(Shared::default());
        let first = open(&shared);
        let other = open(&shared);
        let p = &first.catalog[0];
        let args = (p.drop.id.clone(), p.drop.start_ms, fix(p));
        shared.fail.store(true, Ordering::SeqCst);
        assert_eq!(
            first.claim_drop(args.0.clone(), user(), args.1, args.2),
            Err(CoreError::Conflict)
        );
        assert_eq!(shared.value.lock().unwrap().0, 1);
        shared.fail.store(false, Ordering::SeqCst);
        let call = |repo: &StreetRepository| {
            repo.claim_drop(args.0.clone(), user(), args.1, args.2)
                .unwrap()
        };
        std::thread::scope(|s| {
            let a = s.spawn(|| call(&first));
            let b = s.spawn(|| call(&other));
            assert_eq!(a.join().unwrap(), b.join().unwrap())
        });
        let reopened = open(&shared);
        let locker = reopened.locker(user()).unwrap();
        assert_eq!(locker.items.len(), 1);
        assert_eq!(
            reopened
                .drop_status(args.0, user(), u64::MAX, None)
                .unwrap(),
            ClaimDecisionF::AlreadyClaimed
        );
    }
    #[test]
    fn catalog_links_require_evidence_and_the_correct_owner() {
        let shared = Arc::new(Shared::default());
        let repo = open(&shared);
        let p = &repo.catalog[0];
        let link = CatalogLinkF {
            creator_id: p.entry.creator_id.clone(),
            drop_id: None,
            kind: 1,
            key: b"wall_letters".to_vec(),
            verification_record: "review-2026-12".into(),
        };
        let make = |links| {
            StreetRepository::with_catalog_links(Box::new(StoreAdapter(Arc::clone(&shared))), links)
        };
        let linked = make(vec![link.clone()]).unwrap();
        assert_eq!(
            linked
                .profile(link.creator_id.clone())
                .unwrap()
                .verified_links[0]
                .url,
            "https://www.instagram.com/wall_letters/"
        );
        let track = CatalogLinkF {
            drop_id: Some(p.drop.id.clone()),
            kind: 19,
            key: b"wall:letters".to_vec(),
            ..link.clone()
        };
        let allowed = make(vec![track.clone()]).unwrap();
        assert!(allowed
            .drop_details(p.drop.id.clone())
            .unwrap()
            .music_link
            .is_some());
        assert!(make(vec![CatalogLinkF {
            verification_record: "".into(),
            ..link.clone()
        }])
        .is_err());
        assert!(make(vec![link.clone(), link]).is_err());
        assert!(make(vec![CatalogLinkF {
            creator_id: repo.catalog[1].entry.creator_id.clone(),
            ..track
        }])
        .is_err());
    }
    #[test]
    fn seed_reaction_publish_and_equipment() {
        let repo = open(&Arc::new(Shared::default()));
        let entries = repo.feed(None, 2).unwrap();
        assert_eq!(entries.items.len(), 2);
        assert!(repo.feed(entries.next, 2).unwrap().next.is_none());
        for p in &repo.catalog {
            let id = &p.entry.work_id;
            let d = p.drop.id.clone();
            let end = p.drop.end_ms;
            let art = repo.showcase_canvas(id.clone()).unwrap();
            assert_eq!(serialize::decode(&art).unwrap().layers.len(), 2);
            assert!(p.spot.practice_only);
            assert!(repo
                .profile(p.entry.creator_id.clone())
                .unwrap()
                .works
                .contains(id));
            assert!(
                !repo
                    .react(id.clone(), user(), ReactionKind::Heart)
                    .unwrap()
                    .already_set
            );
            assert!(
                repo.react(id.clone(), user(), ReactionKind::Heart)
                    .unwrap()
                    .already_set
            );
            let r = repo.react(id.clone(), user(), ReactionKind::Fire).unwrap();
            assert_eq!((r.hearts, r.fires), (1, 1));
            let clean = open(&Arc::new(Shared::default()));
            assert_eq!(
                clean.equip(user(), p.drop.reward.id).unwrap_err(),
                CoreError::NotEntitled
            );
            assert_eq!(
                clean
                    .wall_freshness(id.clone(), end - 1)
                    .unwrap()
                    .opacity_bps,
                10000
            );
            let receipt = clean.claim_drop(d, user(), end - 1, fix(p)).unwrap();
            assert!(receipt.unlocked);
            assert_eq!(
                clean.equip(user(), receipt.reward_id.unwrap()).unwrap().id,
                p.drop.reward.id
            );
            assert_eq!(
                clean.wall_freshness(id.clone(), end).unwrap().opacity_bps,
                0
            );
        }
        let local = WorkId::try_from("my-draft".to_string()).unwrap();
        let spot = repo.catalog[0].spot.id.clone();
        repo.register_draft(
            local.clone(),
            serialize::encode(&repo.catalog[0].drawing).unwrap(),
        )
        .unwrap();
        repo.publish(local.clone(), Some(spot)).unwrap();
        assert_eq!(
            repo.profile(local_creator()).unwrap().works,
            vec![local.clone()]
        );
        repo.unpublish(local.clone()).unwrap();
        assert!(repo.profile(local_creator()).unwrap().works.is_empty());
        repo.publish(local, None).unwrap();
    }
    #[test]
    fn deleting_a_published_draft_commits_visibility_and_reactions_together() {
        let disk = Arc::new(Shared::default());
        let repo = open(&disk);
        let piece = &repo.catalog[0];
        let local = WorkId::try_from("my-draft".to_owned()).unwrap();
        let bytes = serialize::encode(&piece.drawing).unwrap();
        repo.register_draft(local.clone(), bytes.clone()).unwrap();
        repo.publish(local.clone(), Some(piece.spot.id.clone()))
            .unwrap();
        repo.react(local.clone(), user(), ReactionKind::Heart)
            .unwrap();

        let before = disk.value.lock().unwrap().clone();
        assert_eq!(
            repo.delete_draft(piece.entry.work_id.clone()),
            Err(CoreError::InvalidInput)
        );
        disk.fail.store(true, Ordering::SeqCst);
        assert_eq!(repo.delete_draft(local.clone()), Err(CoreError::Conflict));
        assert_eq!(*disk.value.lock().unwrap(), before);

        disk.fail.store(false, Ordering::SeqCst);
        repo.delete_draft(local.clone()).unwrap();
        let reopened = open(&disk);
        assert!(reopened.profile(local_creator()).unwrap().works.is_empty());
        assert!(reopened
            .spots(vec![SpotKindF::MyPieces], None)
            .unwrap()
            .is_empty());
        assert!(reopened
            .feed(None, 100)
            .unwrap()
            .items
            .iter()
            .all(|e| e.work_id != local));
        assert_eq!(
            reopened.publish(local.clone(), None),
            Err(CoreError::InvalidInput)
        );
        reopened.delete_draft(local.clone()).unwrap();
        assert_eq!(disk.value.lock().unwrap().0, before.0 + 1);
        reopened.register_draft(local.clone(), bytes).unwrap();
        assert_eq!(
            reopened.reaction_summary(local, user()).unwrap(),
            ReactionSummaryF::default()
        );
    }
    proptest! {
        #![proptest_config(ProptestConfig::with_cases(32))]

        #[test]
        fn repeated_claims_and_clock_rollback(
            index in 0..4usize, delta in 0..2_000_000_000u64, retries in 1..8usize
        ) {
            let disk = Arc::new(Shared::default());
            let repo = open(&disk);
            let piece = &repo.catalog[index];
            let drop = piece.drop.id.clone();
            let eligible = piece.drop.start_ms + delta;
            let receipt = repo.claim_drop(drop.clone(), user(), eligible, fix(piece)).unwrap();
            prop_assert!(receipt.unlocked);
            for _ in 0..retries {
                let retry = open(&disk).claim_drop(drop.clone(), user(), 0, None).unwrap();
                prop_assert_eq!(&retry, &receipt);
            }
            prop_assert_eq!(repo.locker(user()).unwrap().items.len(), 1);
            let second = CollectorId::try_from("later".to_string()).unwrap();
            let status = repo.drop_status(drop.clone(), second.clone(), piece.drop.end_ms, None).unwrap();
            prop_assert_eq!(status, ClaimDecisionF::Ended);
            let rolled_back = open(&disk).claim_drop(drop, second, eligible, fix(piece)).unwrap();
            prop_assert_eq!(rolled_back.decision, ClaimDecisionF::Ended);
        }
    }
}
