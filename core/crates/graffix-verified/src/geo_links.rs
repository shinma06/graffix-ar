//! E7 セル・方位と外部 key の全体文法。生のバイト列を検証する。
use vstd::prelude::*;

verus! {

pub open spec fn valid_e7(lat: i32, lon: i32) -> bool {
    -900_000_000 <= lat <= 900_000_000 && -1_800_000_000 <= lon <= 1_800_000_000
}

pub open spec fn map_cell(lat: i32, lon: i32) -> int {
    if !valid_e7(lat, lon) {
        u32::MAX as int
    } else {
        let row = vstd::math::min(17_999, (lat + 900_000_000) / 100_000);
        let canonical = if lat == -900_000_000 || lat == 900_000_000 {
            0int
        } else {
            lon as int
        };
        let col = (canonical + 1_800_000_000) % 3_600_000_000 / 100_000;
        row * 36_000 + col
    }
}

pub fn cell_key(lat_e7: i32, lon_e7: i32) -> (key: u32)
    ensures
        key == map_cell(lat_e7, lon_e7),
        valid_e7(lat_e7, lon_e7) ==> key <= 647_999_999,
{
    if !(-900_000_000..=900_000_000).contains(&lat_e7) || !(
    -1_800_000_000..=1_800_000_000).contains(&lon_e7) {
        return u32::MAX;
    }
    let row = ((lat_e7 as i64 + 900_000_000) / 100_000).min(17_999);
    let lon = if lat_e7 == -900_000_000 || lat_e7 == 900_000_000 {
        0
    } else {
        lon_e7 as i64
    };
    let col = (lon + 1_800_000_000) % 3_600_000_000 / 100_000;
    (row * 36_000 + col) as u32
}

pub proof fn lemma_map_seams(lat: i32, lon: i32)
    requires
        valid_e7(lat, lon),
    ensures
        map_cell(lat, (-1_800_000_000) as i32) == map_cell(lat, 1_800_000_000),
        map_cell(900_000_000, lon) == 647_982_000,
        map_cell((-900_000_000) as i32, lon) == 18_000,
{
}

pub fn normalize_heading(input_cdeg: i64) -> (heading: u16)
    ensures
        heading == input_cdeg % 36_000,
        heading < 36_000,
{
    let remainder = input_cdeg % 36_000;
    (if remainder < 0 {
        remainder + 36_000
    } else {
        remainder
    }) as u16
}

pub open spec fn turn(current: i64, target: i64) -> int {
    (target - current + 18_000) % 36_000 - 18_000
}

pub fn heading_delta(current_cdeg: i64, target_cdeg: i64) -> (delta: i16)
    ensures
        delta == turn(current_cdeg, target_cdeg),
        -18_000 <= delta < 18_000,
{
    let current = normalize_heading(current_cdeg) as i64;
    let target = normalize_heading(target_cdeg) as i64;
    proof {
        use vstd::arithmetic::div_mod::{lemma_add_mod_noop, lemma_sub_mod_noop};
        lemma_sub_mod_noop(target_cdeg as int, current_cdeg as int, 36_000);
        lemma_add_mod_noop(target_cdeg - current_cdeg, 18_000, 36_000);
        lemma_add_mod_noop(target - current, 18_000, 36_000);
    }
    (normalize_heading(target - current + 18_000) as i64 - 18_000) as i16
}

pub proof fn lemma_heading_destination(current: i64, target: i64)
    ensures
        (current + turn(current, target)) % 36_000 == target % 36_000,
        (target - current) % 36_000 == 18_000 ==> turn(current, target) == -18_000,
{
    use vstd::arithmetic::div_mod::{
        lemma_add_mod_noop, lemma_fundamental_div_mod, lemma_mod_multiples_vanish,
    };
    let x = target - current + 18_000;
    lemma_fundamental_div_mod(x, 36_000);
    lemma_mod_multiples_vanish(-(x / 36_000), target as int, 36_000);
    lemma_add_mod_noop(target - current, 18_000, 36_000);
}

pub open spec fn in_radius(distance: u32, radius: u32) -> bool {
    distance != u32::MAX && distance <= radius
}

pub fn within_radius_approx(distance_m: u32, radius_m: u32) -> (inside: bool)
    ensures
        inside == in_radius(distance_m, radius_m),
{
    distance_m != u32::MAX && distance_m <= radius_m
}

pub proof fn lemma_radius_edge(radius: u32)
    ensures
        in_radius(radius, radius) <==> radius != u32::MAX,
        !in_radius(u32::MAX, radius),
{
}

// SPEC-05 の小文字の予約名。照合はパス成分全体に対して一度だけ行う。
pub const RESERVED_PATHS: [&str; 27] = [
    "home",
    "settings",
    "logout",
    "login",
    "explore",
    "accounts",
    "search",
    "share",
    "help",
    "i",
    "intent",
    "p",
    "reel",
    "reels",
    "stories",
    "discover",
    "upload",
    "feed",
    "watch",
    "direct",
    "messages",
    "notifications",
    "signup",
    "compose",
    "about",
    "privacy",
    "tos",
];

pub open spec fn lower(b: u8) -> bool {
    b'a' <= b <= b'z'
}

pub open spec fn upper(b: u8) -> bool {
    b'A' <= b <= b'Z'
}

pub open spec fn digit(b: u8) -> bool {
    b'0' <= b <= b'9'
}

pub open spec fn alnum(b: u8) -> bool {
    lower(b) || upper(b) || digit(b)
}

pub open spec fn fold(b: u8) -> int {
    if upper(b) {
        b + 32
    } else {
        b as int
    }
}

pub open spec fn folded_eq(key: Seq<u8>, word: Seq<u8>) -> bool {
    key.len() == word.len() && forall|i: int|
        0 <= i < key.len() ==> fold(key[i]) == #[trigger] word[i]
}

fn matches_word(key: &[u8], word: &[u8]) -> (result: bool)
    ensures
        result == folded_eq(key@, word@),
{
    if key.len() != word.len() {
        return false;
    }
    let mut i = 0;
    while i < key.len()
        invariant
            i <= key.len() == word.len(),
            forall|j: int| 0 <= j < i ==> fold(key@[j]) == #[trigger] word@[j],
        decreases key.len() - i,
    {
        let b = key[i];
        let folded = if (b as char).is_ascii_uppercase() {
            b + 32
        } else {
            b
        };
        if folded != word[i] {
            return false;
        }
        i += 1;
    }
    true
}

pub open spec fn reserved_word(index: int) -> Seq<u8> {
    vstd::string::StringSliceAdditionalSpecFns::spec_bytes(RESERVED_PATHS@[index])
}

pub open spec fn reserved(key: Seq<u8>) -> bool {
    exists|i: int| 0 <= i < RESERVED_PATHS.len() && #[trigger] folded_eq(key, reserved_word(i))
}

fn is_reserved(key: &[u8]) -> (result: bool)
    ensures
        result == reserved(key@),
{
    let mut i = 0;
    while i < RESERVED_PATHS.len()
        invariant
            i <= RESERVED_PATHS.len(),
            forall|j: int| 0 <= j < i ==> !#[trigger] folded_eq(key@, reserved_word(j)),
        decreases RESERVED_PATHS.len() - i,
    {
        let matched = matches_word(key, RESERVED_PATHS[i].as_bytes());
        assert(matched == folded_eq(key@, reserved_word(i as int)));
        if matched {
            return true;
        }
        i += 1;
    }
    false
}

// kind 19 の token は SoundCloud の片方の slug。区切りは後段で独立に検査する。
pub open spec fn token_length(kind: u8, n: int) -> bool {
    match kind {
        1 => 1 <= n <= 30,
        2 => 2 <= n <= 24,
        3 => 1 <= n <= 15,
        4 => 3 <= n <= 30,
        17 => 4 <= n <= 22,
        18 => n == 22,
        19 => 1 <= n <= 64,
        _ => false,
    }
}

pub open spec fn token_byte(kind: u8, key: Seq<u8>, i: int) -> bool {
    let b = key[i];
    match kind {
        1..=4 => alnum(b) || b == b'_' || (kind == 4 && b == b'-') || (kind != 3 && b == b'.' && i
            > 0 && i + 1 < key.len() && key[i - 1] != b'.'),
        17 => if i < 2 {
            lower(b)
        } else if i == 2 {
            b == b':'
        } else {
            digit(b) && (i != 3 || b != b'0')
        },
        18 => alnum(b),
        19 => lower(b) || digit(b) || (i > 0 && (b == b'_' || b == b'-')),
        _ => false,
    }
}

pub open spec fn token(kind: u8, key: Seq<u8>) -> bool {
    token_length(kind, key.len() as int) && forall|i: int|
        0 <= i < key.len() ==> #[trigger] token_byte(kind, key, i)
}

fn valid_token(kind: u8, key: &[u8]) -> (result: bool)
    ensures
        result == token(kind, key@),
{
    let n = key.len();
    let length_ok = match kind {
        1 => (1..=30).contains(&n),
        2 => (2..=24).contains(&n),
        3 => (1..=15).contains(&n),
        4 => (3..=30).contains(&n),
        17 => (4..=22).contains(&n),
        18 => n == 22,
        19 => (1..=64).contains(&n),
        _ => false,
    };
    if !length_ok {
        return false;
    }
    let mut i = 0;
    while i < n
        invariant
            i <= n == key.len(),
            token_length(kind, n as int),
            forall|j: int| 0 <= j < i ==> #[trigger] token_byte(kind, key@, j),
        decreases n - i,
    {
        let b = key[i];
        let lower = (b as char).is_ascii_lowercase();
        let digit = (b as char).is_ascii_digit();
        let alnum = lower || digit || ((b as char).is_ascii_uppercase());
        let allowed = match kind {
            1..=4 => alnum || b == b'_' || (kind == 4 && b == b'-') || (kind != 3 && b == b'.' && i
                > 0 && i + 1 < n && key[i - 1] != b'.'),
            17 => if i < 2 {
                lower
            } else if i == 2 {
                b == b':'
            } else {
                digit && (i != 3 || b != b'0')
            },
            18 => alnum,
            19 => lower || digit || (i > 0 && (b == b'_' || b == b'-')),
            _ => false,
        };
        assert(allowed == token_byte(kind, key@, i as int));
        if !allowed {
            return false;
        }
        i += 1;
    }
    true
}

pub open spec fn soundcloud_pair(key: Seq<u8>, sep: int) -> bool {
    &&& 0 <= sep < key.len()
    &&& key[sep] == b':'
    &&& token(19, key.take(sep))
    &&& !reserved(key.take(sep))
    &&& token(19, key.skip(sep + 1))
}

pub open spec fn key_language(kind: u8, key: Seq<u8>) -> bool {
    if kind == 19 {
        exists|sep: int| #[trigger] soundcloud_pair(key, sep)
    } else {
        token(kind, key) && (!(1 <= kind <= 4) || !reserved(key))
    }
}

// 両側の slug にコロンは含まれないため、先頭のコロンだけが候補になる。
proof fn lemma_pair_separator(key: Seq<u8>, sep: int, i: int)
    requires
        soundcloud_pair(key, sep),
        0 <= i < key.len(),
        key[i] == b':',
    ensures
        i == sep,
{
    if i < sep {
        assert(token_byte(19, key.take(sep), i));
    } else if i > sep {
        assert(token_byte(19, key.skip(sep + 1), i - sep - 1));
    }
}

fn soundcloud_key(key: &[u8]) -> (result: bool)
    ensures
        result == key_language(19, key@),
{
    if key.len() > 129 {
        assert forall|s: int| !#[trigger] soundcloud_pair(key@, s) by {};
        return false;
    }
    let mut i = 0;
    while i < key.len()
        invariant
            i <= key.len() <= 129,
            forall|j: int| 0 <= j < i ==> key@[j] != b':',
        decreases key.len() - i,
    {
        if key[i] == b':' {
            let artist = &key[..i];
            let track = &key[i + 1..];
            let ok = valid_token(19, artist) && valid_token(19, track) && !is_reserved(artist);
            assert(ok == soundcloud_pair(key@, i as int));
            assert forall|s: int| #[trigger] soundcloud_pair(key@, s) implies s == i by {
                lemma_pair_separator(key@, s, i as int);
            }
            return ok;
        }
        i += 1;
    }
    assert forall|s: int| !#[trigger] soundcloud_pair(key@, s) by {};
    false
}

pub open spec fn key_result(kind: u8, key: Seq<u8>, accepted: bool) -> bool {
    accepted == key_language(kind, key)
}

pub fn is_valid_key(kind: u8, key: &[u8]) -> (result: bool)
    ensures
        key_result(kind, key@, result),
{
    if kind == 19 {
        soundcloud_key(key)
    } else {
        valid_token(kind, key) && (kind > 4 || !is_reserved(key))
    }
}

pub open spec fn safe_byte(b: u8) -> bool {
    alnum(b) || b == b'_' || b == b'-' || b == b'.' || b == b':'
}

// 任意長の入力の任意のバイトについて証明する。検査の前後で trim や復号は行わない。
pub proof fn lemma_key_alphabet(kind: u8, key: Seq<u8>, i: int)
    requires
        key_result(kind, key, true),
        0 <= i < key.len(),
    ensures
        1 <= key.len() <= 129,
        safe_byte(key[i]),
        kind != 17 && kind != 19 ==> key[i] != b':',
        1 <= kind <= 4 ==> !reserved(key),
{
    if kind == 19 {
        let s = choose|s: int| soundcloud_pair(key, s);
        if i < s {
            assert(token_byte(19, key.take(s), i));
        } else if i > s {
            assert(token_byte(19, key.skip(s + 1), i - s - 1));
        }
    } else {
        assert(token_byte(kind, key, i));
    }
}

pub proof fn lemma_key_kinds(kind: u8, key: Seq<u8>, sep: int)
    requires
        key_result(kind, key, true),
    ensures
        kind == 1 || kind == 2 || kind == 3 || kind == 4 || kind == 17 || kind == 18 || kind == 19,
        kind == 19 && 0 <= sep < key.len() && key[sep] == b':' ==> token(19, key.take(sep))
            && !reserved(key.take(sep)) && token(19, key.skip(sep + 1)),
{
    if kind == 19 {
        let s = choose|s: int| soundcloud_pair(key, s);
        if 0 <= sep < key.len() && key[sep] == b':' {
            lemma_pair_separator(key, s, sep);
        }
    }
}

} // verus!

#[cfg(test)]
mod tests {
    use super::{cell_key, heading_delta, is_valid_key, normalize_heading, within_radius_approx};

    #[test]
    fn cell_keys_cover_dateline_poles_grid_edges_and_invalid_e7() {
        for (lat, lon, expected) in [
            (0, 0, 324018000),
            (0, -1, 324017999),
            (-1, 0, 323982000),
            (0, -1_800_000_000, 324000000),
            (0, 1_800_000_000, 324000000),
            (-899_999_999, -1_800_000_000, 0),
            (899_999_999, 1_799_999_999, 647999999),
            (-900_000_001, 0, u32::MAX),
            (900_000_001, 0, u32::MAX),
            (0, -1_800_000_001, u32::MAX),
            (0, 1_800_000_001, u32::MAX),
            (900_000_000, i32::MAX, u32::MAX),
            (i32::MIN, i32::MIN, u32::MAX),
        ] {
            assert_eq!(cell_key(lat, lon), expected);
        }
        for lon in [-1_800_000_000, -1, 0, 1, 1_800_000_000] {
            assert_eq!(cell_key(900_000_000, lon), 647982000);
            assert_eq!(cell_key(-900_000_000, lon), 18000);
        }
    }

    #[test]
    fn heading_normalizes_before_subtracting_even_at_opposite_i64_limits() {
        for (input, expected) in [
            (i64::MIN, 16192),
            (-36001, 35999),
            (-36000, 0),
            (-1, 35999),
            (0, 0),
            (35999, 35999),
            (36000, 0),
            (36001, 1),
            (i64::MAX, 19807),
        ] {
            assert_eq!(normalize_heading(input), expected);
        }
        for (current, target, delta) in [
            (35999, 0, 1),
            (0, 35999, -1),
            (0, 17999, 17999),
            (0, 18000, -18000),
            (18000, 0, -18000),
            (0, 18001, -17999),
            (i64::MIN, i64::MAX, 3615),
            (i64::MAX, i64::MIN, -3615),
            (i64::MIN, i64::MIN, 0),
        ] {
            assert_eq!(heading_delta(current, target), delta);
        }
    }

    #[test]
    fn radius_accepts_exact_zero_and_rejects_missing_distance_under_any_radius() {
        for (distance, radius, expected) in [
            (0, 0, true),
            (1, 0, false),
            (500, 500, true),
            (501, 500, false),
            (20_015_087, 20_015_086, false),
            (20_015_087, 20_015_087, true),
            (u32::MAX - 1, u32::MAX, true),
            (u32::MAX, 500, false),
            (u32::MAX, u32::MAX, false),
        ] {
            assert_eq!(within_radius_approx(distance, radius), expected);
        }
    }

    #[test]
    fn social_profiles_preserve_case_and_enforce_lengths_dots_and_hyphens() {
        for (kind, min, max) in [(1, 1, 30), (2, 2, 24), (3, 1, 15), (4, 3, 30)] {
            for n in 0..=130 {
                assert_eq!(is_valid_key(kind, &vec![b'g'; n]), (min..=max).contains(&n));
            }
            for key in [b".abc".as_slice(), b"abc.", b"ab..cd"] {
                assert!(!is_valid_key(kind, key));
            }
            assert!(is_valid_key(kind, b"GrAf_0"));
            assert_eq!(is_valid_key(kind, b"GrAf.0"), kind != 3);
            assert_eq!(is_valid_key(kind, b"GrAf-0"), kind == 4);
        }
        for kind in 0..=255 {
            if !matches!(kind, 1..=4 | 17..=19) {
                assert!(!is_valid_key(kind, b"artist"));
            }
        }
    }

    #[test]
    fn music_keys_consume_every_byte_of_the_service_grammar() {
        for n in 0..=20 {
            let apple = format!("gb:{}", "9".repeat(n));
            assert_eq!(is_valid_key(17, apple.as_bytes()), (1..=19).contains(&n));
        }
        for invalid in [
            b"JP:1".as_slice(),
            b"j:1",
            b"jpp:1",
            b"jp:0",
            b"jp:01",
            b"jp:1:2",
            b"jp:1A",
        ] {
            assert!(!is_valid_key(17, invalid));
        }
        assert!(is_valid_key(17, b"jp:1"));
        assert!(is_valid_key(18, b"0123456789abcdefghijkl"));
        assert!(is_valid_key(18, b"ABCDEFGHIJKLMNOPQRSTUV"));
        for key in [
            b"0123456789abcdefghijk".as_slice(),
            b"0123456789abcdefghijklm",
            b"0123456789abcdefghijk_",
        ] {
            assert!(!is_valid_key(18, key));
        }
        for key in [b"0:0".as_slice(), b"a-b_0:x_9-", b"artist:home"] {
            assert!(is_valid_key(19, key));
        }
        for key in [
            b":".as_slice(),
            b":b",
            b"a:",
            b"ab",
            b"a::b",
            b"a:b:c",
            b"a:-b",
            b"_a:b",
            b"A:b",
            b"a:B",
            b"a:b.c",
        ] {
            assert!(!is_valid_key(19, key));
        }
        for (artist_len, track_len, valid) in [
            (64, 64, true),
            (65, 64, false),
            (64, 65, false),
            (1, 65, false),
            (65, 1, false),
        ] {
            let key = format!("{}:{}", "a".repeat(artist_len), "b".repeat(track_len));
            assert_eq!(is_valid_key(19, key.as_bytes()), valid);
        }
    }

    #[test]
    fn reserved_names_match_whole_profile_or_artist_case_insensitively() {
        // 期待値は SPEC-05 の独立したリスト。実装のリストから列挙しない。
        let names = "home settings logout login explore accounts search share help i intent p reel reels stories discover upload feed watch direct messages notifications signup compose about privacy tos";
        for path in names.split_ascii_whitespace() {
            for kind in 1..=4 {
                assert!(!is_valid_key(kind, path.as_bytes()), "{kind} {path}");
                assert!(!is_valid_key(kind, path.to_ascii_uppercase().as_bytes()));
            }
            assert!(!is_valid_key(19, format!("{path}:track").as_bytes()));
            assert!(is_valid_key(19, format!("artist:{path}").as_bytes()));
        }
        assert!(!is_valid_key(3, b"hOmE"));
        assert!(is_valid_key(3, b"home_art"));
        assert!(is_valid_key(19, b"home-art:track"));
    }

    #[test]
    fn every_position_rejects_controls_url_delimiters_and_non_ascii() {
        let keys: &[(u8, &[u8])] = &[
            (1, b"graff"),
            (2, b"graff"),
            (3, b"graff"),
            (4, b"graff"),
            (17, b"jp:123"),
            (18, b"0123456789abcdefghijkl"),
            (19, b"artist:track"),
        ];
        for &(kind, good) in keys {
            assert!(is_valid_key(kind, good));
            for byte in (0..=32).chain(127..=255).chain(b"/\\?#%@&".iter().copied()) {
                for i in 0..=good.len() {
                    let mut key = good.to_vec();
                    key.insert(i, byte);
                    assert!(!is_valid_key(kind, &key), "kind {kind}, byte {byte} at {i}");
                    if i < good.len() {
                        key.remove(i + 1);
                        assert!(
                            !is_valid_key(kind, &key),
                            "kind {kind}, replacement {byte} at {i}"
                        );
                    }
                }
            }
            for suffix in [b"\n".as_slice(), b"\r\n", b"\0", "絵".as_bytes()] {
                assert!(!is_valid_key(kind, &[good, suffix].concat()));
            }
        }
    }
}
