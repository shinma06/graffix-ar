//! Bounded models of the Swift coordination protocols. Each repository step uses
//! the production transaction on an isolated copy of the previous durable bytes.
use graffix_core::{
    drop_collection::LocationFixF,
    ffi::{CollectorId, CoreError, FinishF, RoleF, SpotId, WorkId},
    repository::{ReactionKind, StreetRepository, StreetStore, StreetStoreSnapshotF},
};
mod common;
use stateright::{Checker, Model, Property};
use std::sync::{Arc, Mutex};

#[derive(Clone)]
struct Disk(Arc<Mutex<StreetStoreSnapshotF>>);

impl StreetStore for Disk {
    fn read(&self) -> Result<StreetStoreSnapshotF, CoreError> {
        Ok(self.0.lock().unwrap().clone())
    }
    fn compare_exchange(&self, revision: u64, data: Vec<u8>) -> Result<bool, CoreError> {
        let mut disk = self.0.lock().unwrap();
        if disk.revision != revision {
            return Ok(false);
        }
        *disk = StreetStoreSnapshotF {
            revision: revision + 1,
            data,
        };
        Ok(true)
    }
}

// Start from an existing installation, so neither the catalog nor its dates depend on the host clock.
// CAS operations are atomic here. Only the persistent content matters between completed transactions.
#[derive(Clone, Debug, Hash, PartialEq, Eq)]
struct Snapshot(Vec<u8>);

impl Snapshot {
    fn installed() -> Self {
        Self(br#"{"first_run_ms":null,"last_observed_ms":0,"collections":{},"reactions":{},"drafts":{}}"#.to_vec())
    }

    fn transaction<T>(&mut self, f: impl FnOnce(&StreetRepository) -> T) -> T {
        let disk = Disk(Arc::new(Mutex::new(StreetStoreSnapshotF {
            revision: 1,
            data: self.0.clone(),
        })));
        let repo = StreetRepository::new(Box::new(disk.clone())).unwrap();
        let result = f(&repo);
        self.0 = disk.read().unwrap().data;
        result
    }

    fn json(&self) -> serde_json::Value {
        serde_json::from_slice(&self.0).unwrap()
    }
}

fn draft() -> WorkId {
    WorkId::try_from("my-work".to_string()).unwrap()
}
fn showcase() -> WorkId {
    WorkId::try_from("tokyo-piece".to_string()).unwrap()
}
fn collector() -> CollectorId {
    CollectorId::try_from("collector".to_string()).unwrap()
}

#[derive(Clone, Copy, Debug, Hash, PartialEq, Eq)]
enum Phase {
    Ready,
    Marked,
    Hidden,
    FileRemoved,
    Unregistered,
    Offline,
    Done,
}

#[derive(Clone, Debug, Hash, PartialEq, Eq)]
struct Deletion {
    phase: Phase,
    bytes: bool,
    marker: bool,
    disk: Snapshot,
    crashes: u8,
    requests: u8,
    collided: bool,
    protected: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum DeleteAction {
    Step,
    Crash(u8),
    Request,
    DeleteShowcase,
}

struct DeletionModel;
impl Model for DeletionModel {
    type State = Deletion;
    type Action = DeleteAction;

    fn init_states(&self) -> Vec<Deletion> {
        let mut disk = Snapshot::installed();
        disk.transaction(|repo| {
            repo.register_draft(
                draft(),
                include_bytes!("fixtures/six-finishes.gfxc").to_vec(),
            )
            .unwrap();
            repo.publish(
                draft(),
                Some(SpotId::try_from("tokyo-wall".to_string()).unwrap()),
            )
            .unwrap();
            repo.react(draft(), collector(), ReactionKind::Heart)
                .unwrap();
        });
        vec![Deletion {
            phase: Phase::Ready,
            bytes: true,
            marker: false,
            disk,
            crashes: 0,
            requests: 0,
            collided: false,
            protected: false,
        }]
    }

    fn actions(&self, s: &Deletion, out: &mut Vec<DeleteAction>) {
        use Phase::*;
        if !matches!(s.phase, Ready | Done) {
            out.push(DeleteAction::Step);
        }
        let crash = match s.phase {
            Marked => 1,
            Hidden => 2,
            FileRemoved => 4,
            Unregistered => 8,
            _ => 0,
        };
        // Permit one crash at each durable boundary, including additional crashes during recovery.
        if crash != 0 && s.crashes & crash == 0 {
            out.push(DeleteAction::Crash(crash));
        }
        if s.requests < 2 && s.phase != Offline {
            out.push(DeleteAction::Request);
        }
        if !s.protected && s.phase != Offline {
            out.push(DeleteAction::DeleteShowcase);
        }
    }

    fn next_state(&self, last: &Deletion, action: DeleteAction) -> Option<Deletion> {
        use Phase::*;
        let mut s = last.clone();
        match action {
            DeleteAction::Step => {
                s.phase = match s.phase {
                    Ready => return None,
                    Marked => {
                        s.disk.transaction(|repo| {
                            if repo
                                .feed(None, 32)
                                .unwrap()
                                .items
                                .iter()
                                .any(|e| e.work_id == draft())
                            {
                                repo.unpublish(draft()).unwrap();
                            }
                        });
                        Hidden
                    }
                    Hidden => {
                        s.bytes = false;
                        FileRemoved
                    }
                    FileRemoved => {
                        s.disk
                            .transaction(|repo| repo.delete_draft(draft()).unwrap());
                        Unregistered
                    }
                    Unregistered => {
                        s.marker = false;
                        Done
                    }
                    Offline if s.marker => Marked,
                    Offline | Done => return None,
                }
            }
            DeleteAction::Crash(bit) => {
                s.crashes |= bit;
                s.phase = Offline;
            }
            DeleteAction::Request => {
                s.requests += 1;
                if s.phase == Ready {
                    s.marker = true;
                    s.phase = Marked;
                } else if s.marker {
                    // changingWorks already owns the ID (or recovery is draining the marker).
                    s.collided = true;
                }
            }
            DeleteAction::DeleteShowcase => {
                let result = s.disk.transaction(|repo| repo.delete_draft(showcase()));
                s.protected = result == Err(CoreError::InvalidInput) && s.disk == last.disk;
                assert!(
                    s.protected,
                    "showcase deletion mutated the store or succeeded"
                );
            }
        }
        assert!(!s.bytes || last.bytes, "deleted source reappeared");
        Some(s)
    }

    fn properties(&self) -> Vec<Property<Self>> {
        vec![
            Property::<Self>::always("no dangling publication or map spot", |_, s| {
                let db = s.disk.json();
                let d = &db["drafts"]["my-work"];
                s.bytes || (d["published"] != true && d["spot"].is_null())
            }),
            Property::<Self>::always(
                "recovery retains the marker until file, registration and reactions are gone",
                |_, s| {
                    let db = s.disk.json();
                    (s.marker || s.phase == Phase::Ready || s.phase == Phase::Done)
                        && (s.phase != Phase::Done
                            || (!s.bytes
                                && !s.marker
                                && db["drafts"]["my-work"].is_null()
                                && db["reactions"]["my-work"].is_null()))
                },
            ),
            Property::<Self>::eventually(
                "every bounded crash schedule finishes deletion",
                |_, s| s.phase == Phase::Done,
            ),
            Property::<Self>::sometimes(
                "restart after all four crash points with a competing request",
                |_, s| s.phase == Phase::Done && s.crashes == 15 && s.collided && s.protected,
            ),
        ]
    }
}

#[test]
fn deletion_recovers_at_every_durable_boundary() {
    let checked = DeletionModel.checker().spawn_bfs().join();
    checked.assert_properties();
    println!("delete: {} reachable states", checked.unique_state_count());
}

// Two ink DROPs with distinct dates and finishes. Clock states cover both sides
// of both window boundaries. Compare the actual persisted receipts and loadout
// with an independent oracle for the greatest date observed so far.
#[derive(Clone, Debug, Hash, PartialEq, Eq)]
struct Collection {
    disk: Snapshot,
    clock: usize,
    high: usize,
    owned: [bool; 2],
    finishes: [bool; 2],
    full: bool,
    can: Option<usize>,
    committed: Option<usize>,
    pending_persist: bool,
    replacement_failed: bool,
    replayed_receipt: bool,
    rejected_with_equipment: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum CollectAction {
    Observe(usize),
    Claim(usize, bool),
    SetFull(bool),
    Load(usize),
    EquipUnowned(usize),
    Persist,
}

struct Edition {
    drop: graffix_core::repository::WallDropF,
    fix: LocationFixF,
    can_add: [bool; 2],
}

struct CollectionModel {
    times: Vec<u64>,
    editions: [Edition; 2],
}

impl CollectionModel {
    fn new() -> Self {
        let editions = ["tokyo-wall", "nyc-wall"].map(|slug| {
            let (drop, position) = Snapshot::installed().transaction(|repo| {
                let spot = repo
                    .spot(SpotId::try_from(slug.to_owned()).unwrap())
                    .unwrap();
                (
                    repo.drop_details(spot.drop_id.unwrap()).unwrap(),
                    spot.position,
                )
            });
            let fix = LocationFixF {
                position,
                authorized: true,
                monotonic_age_ms: 0,
                horizontal_accuracy_m: 0.,
            };
            // These outcomes depend only on the available layer slot. Exercise the production
            // engine once per case, then use its deterministic result on the matching BFS edges.
            let can_add = [31, 32].map(|layers| {
                let engine = common::locked();
                for _ in 1..layers {
                    engine.add_layer(RoleF::Base, FinishF::Matte).unwrap();
                }
                assert!(engine
                    .layers()
                    .iter()
                    .all(|l| l.finish != drop.reward.finish));
                let result = engine.add_layer(RoleF::Accent, drop.reward.finish);
                if layers == 32 {
                    assert_eq!(result, Err(CoreError::CapacityReached));
                    assert_eq!(engine.layers().len(), layers);
                } else {
                    assert!(result.is_ok());
                }
                result.is_ok()
            });
            Edition { drop, fix, can_add }
        });
        assert_ne!(
            editions[0].drop.reward.finish,
            editions[1].drop.reward.finish
        );
        let mut times: Vec<_> = editions
            .iter()
            .flat_map(|e| {
                [
                    e.drop.start_ms - 1,
                    e.drop.start_ms,
                    e.drop.end_ms - 1,
                    e.drop.end_ms,
                ]
            })
            .collect();
        times.sort_unstable();
        times.dedup();
        Self { times, editions }
    }
}

impl Model for CollectionModel {
    type State = Collection;
    type Action = CollectAction;

    fn init_states(&self) -> Vec<Collection> {
        vec![Collection {
            disk: Snapshot::installed(),
            clock: 0,
            high: 0,
            owned: [false; 2],
            replayed_receipt: false,
            full: false,
            finishes: [false; 2],
            can: None,
            committed: None,
            pending_persist: false,
            replacement_failed: false,
            rejected_with_equipment: false,
        }]
    }

    fn actions(&self, s: &Collection, out: &mut Vec<CollectAction>) {
        // Adjacent ticks suffice: clock observations persist their maximum. The direct rollback
        // also exercises a jump over intermediate boundaries without observing those dates.
        if s.clock + 1 < self.times.len() {
            out.push(CollectAction::Observe(s.clock + 1));
        }
        if s.clock > 0 {
            out.push(CollectAction::Observe(s.clock - 1));
            out.push(CollectAction::Observe(0));
        }
        for (i, &owned) in s.owned.iter().enumerate() {
            out.extend([
                CollectAction::Claim(i, true),
                CollectAction::Claim(i, false),
            ]);
            if !owned {
                out.push(CollectAction::EquipUnowned(i));
            } else if !s.pending_persist {
                out.push(CollectAction::Load(i));
            }
        }
        if s.pending_persist {
            out.push(CollectAction::Persist);
        } else {
            out.push(CollectAction::SetFull(!s.full));
        }
    }

    fn next_state(&self, last: &Collection, action: CollectAction) -> Option<Collection> {
        let mut s = last.clone();
        match action {
            CollectAction::Observe(t) => {
                s.clock = t;
                s.high = s.high.max(t);
                let e = &self.editions[0];
                s.disk.transaction(|repo| {
                    repo.drop_status(e.drop.id.clone(), collector(), self.times[t], Some(e.fix))
                        .unwrap()
                });
            }
            CollectAction::Claim(i, near) => {
                let e = &self.editions[i];
                let receipt = s.disk.transaction(|repo| {
                    repo.claim_drop(
                        e.drop.id.clone(),
                        collector(),
                        self.times[s.clock],
                        near.then_some(e.fix),
                    )
                    .unwrap()
                });
                s.owned[i] |=
                    near && (e.drop.start_ms..e.drop.end_ms).contains(&self.times[s.high]);
                assert_eq!(receipt.reward_id, s.owned[i].then_some(e.drop.reward.id));
                if last.owned[i] {
                    assert_eq!(
                        s.disk, last.disk,
                        "repeat changed durable receipt or ownership"
                    );
                    s.replayed_receipt = true;
                }
            }
            CollectAction::SetFull(full) => s.full = full,
            CollectAction::EquipUnowned(i) => {
                let reward = self.editions[i].drop.reward.id;
                let result = s.disk.transaction(|repo| repo.equip(collector(), reward));
                assert_eq!(result.unwrap_err(), CoreError::NotEntitled);
                assert_eq!(s.disk, last.disk, "rejection changed the durable locker");
                s.rejected_with_equipment |= s.committed.is_some();
            }
            CollectAction::Load(i) => {
                if s.finishes[i] || self.editions[i].can_add[usize::from(s.full)] {
                    if !s.finishes[i] {
                        s.full = true;
                    }
                    s.finishes[i] = true;
                    s.can = Some(i);
                    s.pending_persist = true;
                } else if s.can.is_some() {
                    s.replacement_failed = true;
                }
            }
            CollectAction::Persist => {
                let reward = self.editions[s.can.unwrap()].drop.reward.id;
                s.disk
                    .transaction(|repo| repo.equip(collector(), reward).unwrap());
                s.committed = s.can;
                s.pending_persist = false;
            }
        }
        (s != *last).then_some(s)
    }

    fn properties(&self) -> Vec<Property<Self>> {
        vec![
            Property::<Self>::always(
                "receipt count and entitlement agree with the grant oracle",
                |m, s| {
                    let db = s.disk.json();
                    let collection = &db["collections"]["collector"];
                    let receipts = &collection["receipts"];
                    let mut bits = 0u64;
                    for (i, e) in m.editions.iter().enumerate() {
                        let receipt = &receipts[e.drop.id.as_str()];
                        if s.owned[i] {
                            let id = e.drop.reward.id.get();
                            if receipt["reward_id"].as_u64() != Some(u64::from(id)) {
                                return false;
                            }
                            bits |= 1 << id;
                        } else if !receipt.is_null() {
                            return false;
                        }
                    }
                    receipts.as_object().map_or(0, |v| v.len())
                        == s.owned.iter().filter(|&&v| v).count()
                        && collection["owned"].as_u64().unwrap_or(0) == bits
                },
            ),
            Property::<Self>::always(
                "locker commit follows load; rejection preserves the previous ink",
                |m, s| {
                    let db = s.disk.json();
                    let equipped = db["collections"]["collector"]["ink"].as_u64();
                    let expected = s
                        .committed
                        .map(|i| u64::from(m.editions[i].drop.reward.id.get()));
                    equipped == expected && (s.pending_persist || s.can == s.committed)
                },
            ),
            Property::<Self>::sometimes(
                "an unowned reward is rejected while another ink is equipped",
                |_, s| s.rejected_with_equipment,
            ),
            Property::<Self>::sometimes(
                "failed replacement preserves a previously equipped ink",
                |_, s| s.replacement_failed && s.can.is_some() && !s.pending_persist,
            ),
            Property::<Self>::sometimes(
                "both editions equipped after retries across expiry and rollback",
                |m, s| {
                    s.replacement_failed
                        && s.finishes == [true; 2]
                        && !s.pending_persist
                        && s.replayed_receipt
                        && s.high == m.times.len() - 1
                        && s.clock == 0
                },
            ),
        ]
    }
}

#[test]
fn collection_and_equipment_interleave_with_clock_rollback() {
    let checked = CollectionModel::new().checker().spawn_bfs().join();
    checked.assert_properties();
    println!(
        "collection: {} reachable states",
        checked.unique_state_count()
    );
}
