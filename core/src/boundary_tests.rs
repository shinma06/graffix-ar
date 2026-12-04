//! Each differential test calls the production wrapper and the verified executable.
use crate::{drop_collection as drops, geo, scene, serialize, spray};
use graffix_verified::{
    drop_collection, geo_links, gfxc_codec, lighting_visibility, spray_physics,
};

const DISTANCES: [u32; 13] = [
    0,
    99,
    100,
    120,
    149,
    150,
    200,
    400,
    800,
    2999,
    3000,
    3001,
    u32::MAX,
];
const CAPS: [u8; 7] = [0, 1, 2, 3, 4, 5, u8::MAX];
const ELAPSED: [u32; 14] = [
    0,
    1,
    2,
    15,
    16,
    40,
    3999,
    4000,
    5000,
    15000,
    19999,
    20000,
    20001,
    u32::MAX,
];
const OWNED: [u64; 6] = [0, 1, 1 << 31, 1 << 32, 1 << 63, u64::MAX];
const HEADINGS: [i64; 9] = [
    i64::MIN,
    -36001,
    -18000,
    -1,
    0,
    18000,
    35999,
    36000,
    i64::MAX,
];

#[test]
fn spray_distance_gain() {
    for distance in DISTANCES {
        assert_eq!(
            spray::spray_distance_gain(distance),
            spray_physics::distance_gain(distance)
        );
    }
}

#[test]
fn spray_agitation() {
    for dt in ELAPSED {
        for previous in [0, 1, 9999, 10000, u16::MAX] {
            for impulse in [0, 1, 3400, u16::MAX] {
                assert_eq!(
                    spray::spray_agitation(previous, impulse, dt),
                    spray_physics::agitation(previous, impulse, dt)
                );
            }
        }
    }
}

#[test]
fn spray_deposition() {
    for distance in DISTANCES {
        for cap in CAPS {
            for speed in [0, 150, 500, 1699, 1700, u32::MAX] {
                for (pressure, shake) in [
                    (0, 0),
                    (1, 2499),
                    (4900, 9999),
                    (10000, 1500),
                    (u16::MAX, u16::MAX),
                ] {
                    for assisted in [false, true] {
                        assert_eq!(
                            spray::spray_deposition(
                                distance, speed, pressure, shake, cap, assisted
                            ),
                            spray_physics::deposition(
                                distance, speed, pressure, shake, cap, assisted
                            ),
                        );
                    }
                }
            }
        }
    }
}

#[test]
fn spray_flare_cone() {
    for distance in DISTANCES {
        for cap in CAPS {
            for tilt in [
                i32::MIN,
                -60001,
                -60000,
                -45000,
                0,
                45000,
                60000,
                60001,
                i32::MAX,
            ] {
                assert_eq!(
                    spray::spray_flare_cone(distance, tilt, cap),
                    spray_physics::flare_cone(distance, tilt, cap)
                );
            }
        }
    }
}

#[test]
fn spray_drip_step() {
    for distance in DISTANCES {
        for dt in ELAPSED {
            for previous in [0, 1, 47999, 48000, u16::MAX] {
                for flow in [0, 9000, 9001, 10000, u16::MAX] {
                    assert_eq!(
                        spray::spray_drip_step(previous, flow, distance, dt),
                        spray_physics::drip_step(previous, flow, distance, dt)
                    );
                }
            }
        }
    }
}

#[test]
fn spray_wetness() {
    for now in ELAPSED {
        for initial in [0, 1, 254, u8::MAX] {
            for painted in [0, now, u32::MAX] {
                assert_eq!(
                    spray::spray_wetness(initial, painted, now),
                    spray_physics::wetness(initial, painted, now)
                );
            }
        }
    }
}

#[test]
fn spray_sensory() {
    for dt in ELAPSED {
        for hiss in [0, 10000, u16::MAX] {
            for impulse in [0, 1, 3400, u16::MAX] {
                for (flow, gain) in [
                    (0, 0),
                    (u16::MAX, 0),
                    (0, 44),
                    (142, u16::MAX),
                    (u16::MAX, 271),
                ] {
                    for cap in CAPS {
                        for assisted in [false, true] {
                            assert_eq!(
                                spray::spray_sensory(flow, gain, impulse, cap, assisted, hiss, dt),
                                spray_physics::sensory(
                                    flow, gain, impulse, cap, assisted, hiss, dt
                                ),
                            );
                        }
                    }
                }
            }
        }
    }
}

#[test]
fn take_end() {
    for cursor in [0, 1, 16, 65536, u32::MAX - 1, u32::MAX] {
        for len in [0, 1, 16, 23, 65536, u32::MAX] {
            for limit in [0, cursor, 16, 23, 67_108_864, u32::MAX] {
                assert_eq!(
                    serialize::take_end(cursor, len, limit),
                    gfxc_codec::take(cursor, len, limit)
                );
            }
        }
    }
}

#[test]
fn checked_block_len() {
    for count in [0, 1, 16, 65535, 65536, u32::MAX] {
        for stride in [0, 1, 23, 65536, u32::MAX] {
            for limit in [0, 16, 23, 67_108_864, u32::MAX] {
                assert_eq!(
                    serialize::checked_block_len(count, stride, limit),
                    gfxc_codec::block_len(count, stride, limit)
                );
            }
        }
    }
}

#[test]
fn lighting_for_scene() {
    for lux in [0, 500, 1000, 1001, u32::MAX] {
        for sun in [i32::MIN, -6001, -6000, 0, 6000, 6001, i32::MAX] {
            assert_eq!(
                scene::lighting_for_scene(lux, sun),
                lighting_visibility::compute_lighting_state(lux, sun)
            );
        }
    }
}

#[test]
fn freshness_for_wall() {
    for created in [0, 1, u64::MAX] {
        for now in [0, 1, 84 * 3600000, 168 * 3600000, u64::MAX] {
            for (hearts, fires) in [(0, 0), (1, 0), (0, 80), (u32::MAX, u32::MAX)] {
                for pinned in [false, true] {
                    assert_eq!(
                        scene::freshness_for_wall(created, hearts, fires, pinned, now),
                        lighting_visibility::compute_wall_freshness(
                            created, hearts, fires, pinned, now
                        ),
                    );
                }
            }
        }
    }
}

#[test]
fn claim_decision() {
    for (start, end) in [(0, 0), (100, 199), (u64::MAX, 0), (1, u64::MAX)] {
        for time in [0, 99, 100, 198, 199, u64::MAX] {
            for radius in [0, 1, 500, 501, u32::MAX] {
                for distance in [0, radius, radius.saturating_add(1), u32::MAX] {
                    for claimed in [false, true] {
                        assert_eq!(
                            drops::claim_decision(start, end, time, distance, radius, claimed),
                            drop_collection::can_claim_drop(
                                start, end, time, distance, radius, claimed
                            ),
                        );
                    }
                }
            }
        }
    }
}

#[test]
fn apply_unlock() {
    for owned in OWNED {
        for reward in [0, 31, 32, 63, 64, u8::MAX] {
            assert_eq!(
                drops::apply_unlock(owned, reward),
                drop_collection::unlock_reward(owned, reward)
            );
        }
    }
}

#[test]
fn is_entitled() {
    for owned in OWNED {
        for kind in [drops::RewardKind::Ink, drops::RewardKind::Cap] {
            for raw_slot in [0, 1, 30, 31, 32, u8::MAX] {
                let entitled = drops::RewardSlot::try_from(raw_slot)
                    .is_ok_and(|slot| drops::is_entitled(owned, kind, slot));
                assert_eq!(
                    entitled,
                    drop_collection::has_entitlement(owned, kind as u8, raw_slot)
                );
            }
        }
    }
}

#[test]
fn work_cell_key() {
    for lat in [
        i32::MIN,
        -900000001,
        -900000000,
        0,
        899999999,
        900000000,
        900000001,
        i32::MAX,
    ] {
        for lon in [
            i32::MIN,
            -1800000001,
            -1800000000,
            0,
            1799999999,
            1800000000,
            1800000001,
            i32::MAX,
        ] {
            assert_eq!(geo::work_cell_key(lat, lon), geo_links::cell_key(lat, lon));
        }
    }
}

#[test]
fn normalized_heading() {
    for current in HEADINGS {
        assert_eq!(
            geo::normalized_heading(current),
            geo_links::normalize_heading(current)
        );
    }
}

#[test]
fn signed_heading_delta() {
    for current in HEADINGS {
        for target in HEADINGS {
            assert_eq!(
                geo::signed_heading_delta(current, target),
                geo_links::heading_delta(current, target)
            );
        }
    }
}

#[test]
fn in_map_radius() {
    for distance in [0, 1, u32::MAX - 1, u32::MAX] {
        for radius in [0, 1, distance, u32::MAX] {
            assert_eq!(
                geo::in_map_radius(distance, radius),
                geo_links::within_radius_approx(distance, radius)
            );
        }
    }
}

#[test]
fn validate_external_key() {
    for kind in [0, 1, 2, 3, 4, 5, 17, 18, 19, u8::MAX] {
        for key in [
            b"".as_slice(),
            b"a",
            b"HOME",
            b"home_art",
            b"aa:1",
            b"a:b",
            b"home:track",
            b"artist:tos",
            b"a..b",
            b"abc\n",
            b"abc\0",
            &[0xff; 129],
            &[b'z'; 130],
            &[b'X'; 22],
            &[b'z'; 64],
        ] {
            assert_eq!(
                geo::validate_external_key(kind, key),
                geo_links::is_valid_key(kind, key)
            );
        }
    }
}
