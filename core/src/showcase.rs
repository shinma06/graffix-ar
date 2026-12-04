//! Original catalog. All anchors are practice examples, without a public-wall permission claim.
use crate::canvas::Drawing;
use crate::ffi::*;
use crate::geo::GeoPointF;
use crate::repository::*;
use std::sync::Arc;

struct Edition {
    city: &'static str,
    place: &'static str,
    title: &'static str,
    artist: &'static str,
    musician: &'static str,
    track: &'static str,
    reward: &'static str,
    location: (f64, f64),
    rgb: [u8; 3],
    accent: [u8; 3],
    finish: FinishF,
    cap: SprayCapF,
    beat: &'static [u16],
    line: &'static [(i16, i16)],
}
const EDITIONS: [Edition; 4] = [
    Edition {
        city: "tokyo",
        place: "東京・明け方の鉄扉",
        title: "始発前の羽根",
        artist: "霧継ミオ",
        musician: "路地拍子九号",
        track: "三拍目の始発",
        reward: "薄明シアン",
        location: (35.664, 139.697),
        rgb: [27, 82, 94],
        accent: [69, 245, 227],
        finish: FinishF::NeonLuminous,
        cap: SprayCapF::NYFat,
        beat: &[125, 125, 250, 375],
        line: &[
            (-420, -130),
            (-130, 250),
            (270, 320),
            (30, 175),
            (360, 205),
            (75, 80),
            (245, 63),
            (-190, -90),
            (-350, -230),
        ],
    },
    Edition {
        city: "london",
        place: "ロンドン・煉瓦の中庭",
        title: "雨粒の階段",
        artist: "格子縫いイラ",
        musician: "水路の四連符",
        track: "濡れた踊り場",
        reward: "煉瓦の平筆",
        location: (51.524, -0.072),
        rgb: [112, 50, 37],
        accent: [248, 156, 93],
        finish: FinishF::Gloss,
        cap: SprayCapF::Calligraphy,
        beat: &[180, 90, 180, 270],
        line: &[
            (-390, -220),
            (-390, 0),
            (-215, 0),
            (-215, 155),
            (-50, 155),
            (-50, 280),
            (300, 280),
            (300, 170),
            (115, 170),
            (115, 40),
            (-55, 40),
            (-55, -110),
            (-235, -110),
            (-235, -220),
        ],
    },
    Edition {
        city: "nyc",
        place: "NYC・高架の銀文字",
        title: "銀の折返し",
        artist: "反射糸オト",
        musician: "継目ドラム室",
        track: "橋脚の裏拍",
        reward: "折返しクローム",
        location: (40.713, -73.948),
        rgb: [54, 65, 103],
        accent: [204, 227, 248],
        finish: FinishF::Chrome,
        cap: SprayCapF::AstroFat,
        beat: &[160, 320, 80, 80, 320],
        line: &[
            (-450, -160),
            (-340, 170),
            (-225, -70),
            (-75, 220),
            (-100, -165),
            (20, -170),
            (150, 210),
            (220, 80),
            (350, 250),
            (270, -165),
        ],
    },
    Edition {
        city: "berlin",
        place: "ベルリン・夜光の回廊",
        title: "夜にほどける結び目",
        artist: "結目ネレ",
        musician: "残響ポケット三人組",
        track: "石畳のあと半歩",
        reward: "紫外線ニードル",
        location: (52.504, 13.451),
        rgb: [55, 37, 86],
        accent: [194, 113, 252],
        finish: FinishF::UvNight,
        cap: SprayCapF::Needle,
        beat: &[210, 105, 105, 420],
        line: &[
            (-410, -65),
            (-180, 205),
            (165, 210),
            (280, 40),
            (90, -140),
            (-135, -80),
            (-195, 85),
            (5, 260),
            (330, 245),
            (290, -185),
        ],
    },
];
fn drawing(e: &Edition, created_at_ms: u64) -> Drawing {
    let accent = LayerId::try_from(2).unwrap();
    let mut doc = Drawing {
        layers: vec![
            Drawing::base_layer(),
            LayerF {
                id: accent,
                role: RoleF::Highlight,
                finish: e.finish,
                visible: true,
            },
        ],
        title: e.title.into(),
        created_at_ms,
        ..Drawing::default()
    };
    for pass in 0..2 {
        let mut marks = vec![];
        let [r, g, b] = if pass == 0 { e.rgb } else { e.accent };
        for pair in e.line.windows(2) {
            let ((a, b), (c, d)) = (pair[0], pair[1]);
            let n = (((c - a) as f32).hypot((d - b) as f32) / 12.).ceil() as usize;
            for i in 0..=n {
                let t = i as f32 / n as f32;
                let side = if pass == 0 { 35 } else { 10 };
                marks.push(MarkF {
                    kind: MarkKindF::Dab,
                    offset_ms: marks.len() as u32 * 16,
                    u_m: (f32::from(a) + f32::from(c - a) * t) / 1000.,
                    v_m: (f32::from(b) + f32::from(d - b) * t + 12. * pass as f32) / 1000.,
                    side_mm: side,
                    up_mm: side * 2,
                    down_mm: side,
                    flow_bps: 8100,
                    softness_bps: 1900,
                });
            }
        }
        let stroke = StrokeF {
            layer_id: if pass == 0 { LayerId::BASE } else { accent },
            start_ms: doc.canvas_ms,
            cap: e.cap,
            color: ColorF { r, g, b, a: 255 },
            marks,
        };
        doc.canvas_ms = stroke.end() + 160;
        doc.strokes.push(Arc::new(stroke));
    }
    doc
}
pub fn catalog(first_run_ms: Option<u64>) -> Vec<Piece> {
    EDITIONS
        .iter()
        .enumerate()
        .map(|(i, e)| {
            let work_id = WorkId::try_from(format!("{}-piece", e.city)).unwrap();
            let creator_id = CreatorId::try_from(format!("{}-studio", e.city)).unwrap();
            let spot_id = SpotId::try_from(format!("{}-wall", e.city)).unwrap();
            let drop_id = DropId::try_from(format!("{}-session", e.city)).unwrap();
            // Stores seeded by older builds retain the published windows and receipts.
            let start_ms = first_run_ms.unwrap_or(1_796_083_200_000 + i as u64 * 86_400_000);
            let created = first_run_ms.unwrap_or_else(|| start_ms.saturating_sub(86_400_000));
            let reward_id = RewardId::try_from([0, 32, 1, 33][i]).unwrap();
            let [r, g, b] = e.accent;
            Piece {
                entry: FeedItemF {
                    work_id: work_id.clone(),
                    replay_id: work_id.clone(),
                    creator_id: creator_id.clone(),
                    title: e.title.into(),
                    kind: [
                        FeedKindF::WallDrop,
                        FeedKindF::Replay,
                        FeedKindF::Piece,
                        FeedKindF::WallDrop,
                    ][i],
                    drop_id: Some(drop_id.clone()),
                    updated_at_ms: created,
                    heart_count: 0,
                    fire_count: 0,
                    reacted_heart: false,
                    reacted_fire: false,
                },
                artist: e.artist.into(),
                drawing: drawing(e, created),
                spot: SpotF {
                    id: spot_id.clone(),
                    title: e.place.into(),
                    position: GeoPointF {
                        lat: e.location.0,
                        lon: e.location.1,
                    },
                    kind: if i == 3 {
                        SpotKindF::NightNeon
                    } else {
                        SpotKindF::LiveDrop
                    },
                    creator_id: creator_id.clone(),
                    work_id: Some(work_id.clone()),
                    drop_id: Some(drop_id.clone()),
                    reward_id: Some(reward_id),
                    practice_only: true,
                },
                drop: WallDropF {
                    id: drop_id,
                    creator_id,
                    work_id,
                    spot_id,
                    start_ms,
                    end_ms: start_ms.saturating_add(28 * 86_400_000),
                    radius_m: 50,
                    reward: RewardF {
                        id: reward_id,
                        kind: reward_id.parts().0,
                        title: e.reward.into(),
                        finish: e.finish,
                        cap: e.cap,
                        color: ColorF { r, g, b, a: 255 },
                    },
                    track_title: e.track.into(),
                    music_creator: e.musician.into(),
                    beat_intervals_ms: e.beat.into(),
                    music_link: None,
                    credit: format!(
                        "{} × {}。線画・打音譜は Graffix AR 同梱用のオリジナル。練習用の架空の壁。",
                        e.artist, e.musician
                    ),
                },
            }
        })
        .collect()
}
