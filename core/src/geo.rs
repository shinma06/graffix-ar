//! Map-layer geography: coordinates, pin models and the ordering/filtering
//! the map screen relies on. Region-agnostic — nothing here assumes any
//! particular city; the shell supplies positions and a reference point
//! (usually the user's location, when granted).
//!
//! These types cross the FFI unchanged, so they are defined as UniFFI
//! records/enums directly.

use crate::ffi::{CoreError, SpotId};
use graffix_verified::geo_links;
pub fn work_cell_key(lat_e7: i32, lon_e7: i32) -> u32 {
    geo_links::cell_key(lat_e7, lon_e7)
}
#[uniffi::export]
pub fn normalized_heading(input_cdeg: i64) -> u16 {
    geo_links::normalize_heading(input_cdeg)
}
#[uniffi::export]
pub fn signed_heading_delta(current_cdeg: i64, target_cdeg: i64) -> i16 {
    geo_links::heading_delta(current_cdeg, target_cdeg)
}
#[uniffi::export]
pub fn in_map_radius(distance_m: u32, radius_m: u32) -> bool {
    geo_links::within_radius_approx(distance_m, radius_m)
}
pub fn validate_external_key(kind: u8, key: &[u8]) -> bool {
    geo_links::is_valid_key(kind, key)
}
#[uniffi::export]
pub fn external_url(kind: u8, key: Vec<u8>) -> Result<String, CoreError> {
    if !validate_external_key(kind, &key) {
        return Err(CoreError::InvalidInput);
    }
    let key = std::str::from_utf8(&key).map_err(|_| CoreError::InvalidInput)?;
    Ok(match kind {
        1 => format!("https://www.instagram.com/{key}/"),
        2 => format!("https://www.tiktok.com/@{key}"),
        3 => format!("https://x.com/{key}"),
        4 => format!("https://www.youtube.com/@{key}"),
        18 => format!("https://open.spotify.com/track/{key}"),
        17 | 19 => {
            let (a, b) = key.split_once(':').ok_or(CoreError::InvalidInput)?;
            if kind == 17 {
                format!("https://music.apple.com/{a}/song/{b}")
            } else {
                format!("https://soundcloud.com/{a}/{b}")
            }
        }
        _ => return Err(CoreError::InvalidInput),
    })
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum AnchorTierF {
    Manual,
    Geo,
}
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct WallAnchorF {
    pub spot_id: SpotId,
    pub lat_e7: i32,
    pub lon_e7: i32,
    pub altitude_mm: Option<i32>,
    pub heading_cdeg: Option<u16>,
    pub offset_u_mm: i32,
    pub offset_v_mm: i32,
    pub rotation_cdeg: u16,
}
#[uniffi::export]
pub fn wall_anchor(
    spot_id: SpotId,
    point: GeoPointF,
    altitude_mm: Option<i32>,
    heading_cdeg: Option<i64>,
    offset_u_mm: i32,
    offset_v_mm: i32,
    rotation_cdeg: i64,
) -> Result<WallAnchorF, CoreError> {
    let (lat_e7, lon_e7) = point.e7()?;
    Ok(WallAnchorF {
        spot_id,
        lat_e7,
        lon_e7,
        altitude_mm,
        heading_cdeg: heading_cdeg.map(normalized_heading),
        offset_u_mm,
        offset_v_mm,
        rotation_cdeg: normalized_heading(rotation_cdeg),
    })
}
#[uniffi::export]
pub fn anchor_tier(
    supported: bool,
    available: bool,
    authorized: bool,
    outdoors: bool,
    localized: bool,
    medium_or_high_accuracy: bool,
) -> AnchorTierF {
    if supported && available && authorized && outdoors && localized && medium_or_high_accuracy {
        AnchorTierF::Geo
    } else {
        AnchorTierF::Manual
    }
}
#[uniffi::export]
pub fn proximity_cell(point: GeoPointF) -> Result<u32, CoreError> {
    let (lat, lon) = point.e7()?;
    Ok(work_cell_key(lat, lon))
}
/// Mean Earth radius used by [`haversine_m`], meters.
const EARTH_RADIUS_M: f64 = 6_371_000.0;

/// A WGS84 geographic coordinate, degrees.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct GeoPointF {
    /// Latitude in degrees, -90..90.
    pub lat: f64,
    /// Longitude in degrees, -180..180.
    pub lon: f64,
}

impl GeoPointF {
    fn e7(self) -> Result<(i32, i32), CoreError> {
        let p = self.normalized()?;
        let lat = (p.lat * 1e7).round() as i32;
        let lon = (p.lon * 1e7).round() as i32;
        let lon = match (lat.abs(), lon) {
            (900_000_000, _) => 0,
            (_, 1_800_000_000) => -1_800_000_000,
            _ => lon,
        };
        Ok((lat, lon))
    }

    pub fn normalized(self) -> Result<Self, CoreError> {
        if !(-90.0..=90.0).contains(&self.lat) || !(-180.0..=180.0).contains(&self.lon) {
            return Err(CoreError::InvalidCoordinate);
        }
        Ok(Self {
            lat: self.lat,
            lon: if self.lat.abs() == 90. {
                0.
            } else if self.lon == 180. {
                -180.
            } else {
                self.lon
            },
        })
    }
}
/// What a pin on the map represents.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum MapSpotKindF {
    /// 公認ウォール — a spot where painting is permitted.
    LegalWall,
    /// One of the user's own saved works.
    WorkMine,
    /// Another user's work.
    WorkOther,
}

/// One pin on the map. The shell builds these from the bundled legal-wall
/// seed, the work-pin provider (other users' works) and the local works
/// store (own works); the core decides which of them show and in what order.
#[derive(Clone, Debug, uniffi::Record)]
pub struct MapSpotF {
    /// Stable identifier (seed id, provider id, or local work id).
    pub id: String,
    pub kind: MapSpotKindF,
    pub position: GeoPointF,
    /// Display name — spot name or work title.
    pub title: String,
    /// Secondary line — author name, spot description, date, …
    pub subtitle: Option<String>,
    /// The catalog's ownership-checked reference for this artist.
    pub author_link: Option<crate::repository::VerifiedLinkF>,
}

/// Great-circle distance between two coordinates in meters (haversine).
#[uniffi::export]
pub fn haversine_m(a: GeoPointF, b: GeoPointF) -> Result<f64, CoreError> {
    let (a, b) = (a.normalized()?, b.normalized()?);
    if a == b {
        return Ok(0.);
    }
    let lat1 = a.lat.to_radians();
    let lat2 = b.lat.to_radians();
    let dlat = lat2 - lat1;
    let delta = (b.lon - a.lon).abs();
    let dlon = delta.min(360. - delta).to_radians();

    let sin_dlat = (dlat / 2.0).sin();
    let sin_dlon = (dlon / 2.0).sin();
    let h = sin_dlat * sin_dlat + lat1.cos() * lat2.cos() * sin_dlon * sin_dlon;
    Ok(2.0 * EARTH_RADIUS_M * h.clamp(0., 1.).sqrt().asin())
}

pub fn distance_m(a: GeoPointF, b: GeoPointF) -> u32 {
    haversine_m(a, b).map_or(u32::MAX, |d| d.ceil() as u32)
}
/// A radius query needs a measured distance. Browsing without a radius or
/// location still orders the selected kinds by their stable IDs.
#[uniffi::export]
pub fn visible_map_spots(
    spots: Vec<MapSpotF>,
    kinds: Vec<MapSpotKindF>,
    center: Option<GeoPointF>,
    radius_m: Option<f64>,
) -> Vec<MapSpotF> {
    let mut out: Vec<_> = spots
        .into_iter()
        .filter(|s| kinds.contains(&s.kind) && s.position.normalized().is_ok())
        .filter(|s| {
            radius_m.is_none_or(|r| {
                let distance = center.map_or(u32::MAX, |c| distance_m(c, s.position));
                r.is_finite() && r >= 0. && in_map_radius(distance, r.floor() as u32)
            })
        })
        .collect();
    out.sort_by_cached_key(|s| (center.map(|c| distance_m(c, s.position)), s.id.clone()));
    out
}

#[cfg(kani)]
#[kani::proof]
fn radius_and_heading_accept_boundary_inputs() {
    let (meters, radius): (u32, u32) = (kani::any(), kani::any());
    assert_eq!(
        in_map_radius(meters, radius),
        meters != u32::MAX && meters <= radius
    );
    let heading: i64 = kani::any();
    assert!(normalized_heading(heading) < 36_000);
    let delta = signed_heading_delta(heading, 0);
    assert!((-18_000..18_000).contains(&delta));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pt(lat: f64, lon: f64) -> GeoPointF {
        GeoPointF { lat, lon }
    }

    fn spot(id: &str, kind: MapSpotKindF, lat: f64, lon: f64) -> MapSpotF {
        MapSpotF {
            id: id.to_string(),
            kind,
            position: pt(lat, lon),
            title: id.to_string(),
            subtitle: None,
            author_link: None,
        }
    }

    // City pair with a well-known distance: Shibuya (Tokyo) to Osaka Station
    // is ~396 km by great circle.
    const SHIBUYA: GeoPointF = GeoPointF {
        lat: 35.6580,
        lon: 139.7016,
    };
    const OSAKA: GeoPointF = GeoPointF {
        lat: 34.7024,
        lon: 135.4959,
    };

    #[test]
    fn dateline_poles_and_antipodes() {
        for (a, b, expected) in [
            (pt(90., 179.), pt(90., -160.), 0),
            (pt(-90., -180.), pt(-90., 60.), 0),
            (pt(0., 180.), pt(0., -180.), 0),
            (pt(0., 0.), pt(0., 180.), 20015087),
            (pt(0., 179.999), pt(0., -179.999), 223),
        ] {
            assert_eq!(distance_m(a, b), expected);
            assert!((haversine_m(a, b).unwrap() - haversine_m(b, a).unwrap()).abs() < 1e-6);
        }
        assert_eq!(pt(-89.99999999, 125.).e7().unwrap(), (-900_000_000, 0));
        assert_eq!(pt(0., 179.99999999).e7().unwrap(), (0, -1_800_000_000));
        assert_eq!(proximity_cell(pt(90., 180.)).unwrap(), 647982000);
        assert_eq!(proximity_cell(pt(0., 180.)), proximity_cell(pt(0., -180.)));
        assert_eq!(
            haversine_m(pt(f64::NAN, 0.), pt(0., 0.)),
            Err(CoreError::InvalidCoordinate)
        );
    }
    #[test]
    fn permitted_destinations_and_reserved_paths() {
        for (kind, key, expected) in [
            (1, "A.b", "https://www.instagram.com/A.b/"),
            (2, "Ab", "https://www.tiktok.com/@Ab"),
            (3, "home_art", "https://x.com/home_art"),
            (4, "a-b", "https://www.youtube.com/@a-b"),
            (17, "us:123", "https://music.apple.com/us/song/123"),
            (
                18,
                "0123456789abcdefghijkl",
                "https://open.spotify.com/track/0123456789abcdefghijkl",
            ),
            (19, "brick:wave-1", "https://soundcloud.com/brick/wave-1"),
        ] {
            assert_eq!(external_url(kind, key.as_bytes().into()).unwrap(), expected);
        }
        for path in "home settings logout login explore accounts search share help i intent p reel reels stories discover upload feed watch direct messages notifications signup compose about privacy tos".split_whitespace(){
            for kind in 1..=4{assert!(external_url(kind,path.to_uppercase().into_bytes()).is_err())}
            assert!(external_url(19,format!("{path}:song").into_bytes()).is_err())
        }
    }
    #[test]
    fn haversine_zero_for_same_point() {
        assert_eq!(haversine_m(SHIBUYA, SHIBUYA).unwrap(), 0.0);
    }

    #[test]
    fn haversine_known_city_pair() {
        let d = haversine_m(SHIBUYA, OSAKA).unwrap();
        assert!(
            (d - 396_000.0).abs() < 10_000.0,
            "expected ~396 km, got {d} m"
        );
    }

    #[test]
    fn haversine_is_symmetric_and_scales() {
        let ab = haversine_m(SHIBUYA, OSAKA).unwrap();
        let ba = haversine_m(OSAKA, SHIBUYA).unwrap();
        assert!((ab - ba).abs() < 1e-6);
        // ~1 degree of latitude ≈ 111 km anywhere on the globe.
        let deg = haversine_m(pt(0.0, 0.0), pt(1.0, 0.0)).unwrap();
        assert!((deg - 111_195.0).abs() < 500.0);
    }

    #[test]
    fn filters_by_kind() {
        let spots = vec![
            spot("wall", MapSpotKindF::LegalWall, 35.0, 139.0),
            spot("mine", MapSpotKindF::WorkMine, 35.0, 139.1),
            spot("other", MapSpotKindF::WorkOther, 35.0, 139.2),
        ];
        let out = visible_map_spots(
            spots,
            vec![MapSpotKindF::LegalWall, MapSpotKindF::WorkOther],
            None,
            None,
        );
        assert_eq!(out.len(), 2);
        assert!(out.iter().all(|s| s.kind != MapSpotKindF::WorkMine));
    }

    #[test]
    fn radius_filters_around_center() {
        let near = spot("near", MapSpotKindF::LegalWall, 35.6581, 139.7017);
        let far = spot("far", MapSpotKindF::LegalWall, 35.7, 139.8);
        let out = visible_map_spots(
            vec![near, far],
            vec![MapSpotKindF::LegalWall],
            Some(SHIBUYA),
            Some(200.0),
        );
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].id, "near");
    }

    #[test]
    fn sorts_nearest_first() {
        // Input is deliberately unordered; output must be distance-ranked.
        let a = spot("far", MapSpotKindF::WorkMine, 36.0, 140.0);
        let b = spot("near", MapSpotKindF::WorkMine, 35.6581, 139.7017);
        let c = spot("mid", MapSpotKindF::WorkMine, 35.75, 139.75);
        let out = visible_map_spots(
            vec![a, b, c],
            vec![MapSpotKindF::WorkMine],
            Some(SHIBUYA),
            None,
        );
        let ids: Vec<&str> = out.iter().map(|s| s.id.as_str()).collect();
        assert_eq!(ids, ["near", "mid", "far"]);
    }

    #[test]
    fn absent_or_invalid_location_cannot_satisfy_a_radius_query() {
        for center in [None, Some(pt(f64::NAN, 0.))] {
            let nearby = visible_map_spots(
                vec![spot("wall", MapSpotKindF::LegalWall, 40., 140.)],
                vec![MapSpotKindF::LegalWall],
                center,
                Some(f64::from(u32::MAX)),
            );
            assert!(nearby.is_empty());
        }
    }

    #[test]
    fn browsing_without_location_sorts_by_id() {
        let a = spot("a", MapSpotKindF::LegalWall, 40.0, 140.0);
        let b = spot("b", MapSpotKindF::LegalWall, 35.0, 139.0);
        let out = visible_map_spots(vec![b, a], vec![MapSpotKindF::LegalWall], None, None);
        let ids: Vec<&str> = out.iter().map(|s| s.id.as_str()).collect();
        assert_eq!(ids, ["a", "b"]);
    }
}
