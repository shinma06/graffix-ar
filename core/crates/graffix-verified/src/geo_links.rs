//! E7 地理セル、cdeg 方位、サービス別 ASCII key の全体一致。

// Cargo ビルドでは証明用の項目が消去される。
#[allow(unused_imports)]
use vstd::math::*;
use vstd::prelude::*;

verus! {

pub open spec fn valid_coordinates(lat: i32, lon: i32) -> bool {
    -900_000_000 <= lat <= 900_000_000 && -1_800_000_000 <= lon <= 1_800_000_000
}

pub open spec fn grid_index(lat: i32, lon: i32) -> int {
    let row = min(17_999, (lat + 900_000_000) / 100_000);
    let longitude = if lat == -900_000_000 || lat == 900_000_000 { 0int }
                    else if lon == 1_800_000_000 { -1_800_000_000int } else { lon as int };
    row * 36_000 + (longitude + 1_800_000_000) / 100_000
}

pub fn cell_key(lat_e7: i32, lon_e7: i32) -> (key: u32)
    ensures
        valid_coordinates(lat_e7, lon_e7) ==> key == grid_index(lat_e7, lon_e7) && key <= 647_999_999,
        !valid_coordinates(lat_e7, lon_e7) ==> key == u32::MAX,
{
    if !(-900_000_000..=900_000_000).contains(&lat_e7)
        || !(-1_800_000_000..=1_800_000_000).contains(&lon_e7) {
        return u32::MAX;
    }
    let lon = if lat_e7 == -900_000_000 || lat_e7 == 900_000_000 { 0 }
              else if lon_e7 == 1_800_000_000 { -1_800_000_000 } else { lon_e7 };
    let row = ((lat_e7 as i64 + 900_000_000) / 100_000).min(17_999);
    let col = (lon as i64 + 1_800_000_000) / 100_000;
    (row * 36_000 + col) as u32
}

pub fn normalize_heading(input_cdeg: i64) -> (angle: u16)
    ensures angle == (input_cdeg as int) % 36_000,
{
    input_cdeg.checked_rem_euclid(36_000).unwrap() as u16
}

pub proof fn lemma_heading_range(input: i64, angle: u16)
    requires angle == (input as int) % 36_000,
    ensures angle < 36_000,
{
}

pub fn heading_delta(current_cdeg: i64, target_cdeg: i64) -> (delta: i16)
    ensures
        delta == (((target_cdeg as int) % 36_000 - (current_cdeg as int) % 36_000 + 18_000) % 36_000) - 18_000,
        -18_000 <= delta < 18_000,
{
    let current = normalize_heading(current_cdeg) as i64;
    let target = normalize_heading(target_cdeg) as i64;
    (normalize_heading(target - current + 18_000) as i32 - 18_000) as i16
}

pub open spec fn folded(b: u8) -> int {
    if b'A' <= b <= b'Z' { b + 32 } else { b as int }
}

pub open spec fn same_name(key: Seq<u8>, name: Seq<u8>) -> bool {
    key.len() == name.len() && forall|i: int| 0 <= i < key.len() ==> folded(key[i]) == #[trigger] name[i]
}

#[allow(clippy::manual_is_ascii_check)] // 固定 vstd は u8 の ASCII 判定を仕様化していない。
fn matches_name(key: &[u8], name: &[u8]) -> (yes: bool)
    ensures yes == same_name(key@, name@),
{
    if key.len() != name.len() { return false; }
    let mut i = 0;
    while i < key.len()
        invariant
            i <= key.len() == name.len(),
            forall|j: int| 0 <= j < i ==> folded(key@[j]) == #[trigger] name@[j],
        decreases key.len() - i,
    {
        let b = key[i];
        let lower = if (b'A'..=b'Z').contains(&b) { b + 32 } else { b };
        if lower != name[i] { return false; }
        i += 1;
    }
    true
}

pub open spec fn reserved(s: Seq<u8>) -> bool {
    same_name(s, b"home"@) || same_name(s, b"settings"@) || same_name(s, b"logout"@) ||
    same_name(s, b"explore"@) || same_name(s, b"accounts"@)
}

pub open spec fn key_length(kind: u8, n: int) -> bool {
    match kind {
        1 => 1 <= n <= 15,
        2 => 1 <= n <= 30,
        3 => 2 <= n <= 24,
        4 => 3 <= n <= 30,
        0x11 => 4 <= n <= 22,
        0x12 => n == 22,
        0x13 => 3 <= n <= 129,
        _ => false,
    }
}

fn length_ok(kind: u8, n: usize) -> (ok: bool)
    ensures ok == key_length(kind, n as int),
{
    match kind {
        1 => (1..=15).contains(&n),
        2 => (1..=30).contains(&n),
        3 => (2..=24).contains(&n),
        4 => (3..=30).contains(&n),
        0x11 => (4..=22).contains(&n),
        0x12 => n == 22,
        0x13 => (3..=129).contains(&n),
        _ => false,
    }
}

pub open spec fn allowed_at(kind: u8, s: Seq<u8>, i: int, separator: int) -> bool {
    let b = s[i];
    let digit = b'0' <= b <= b'9';
    let lower = b'a' <= b <= b'z';
    let alnum = digit || lower || b'A' <= b <= b'Z';
    match kind {
        1..=4 => alnum || b == b'_' || (kind == 4 && b == b'-') ||
            (kind != 1 && b == b'.' && 0 < i && i + 1 < s.len() && s[i - 1] != b'.'),
        0x11 => if i < 2 { lower } else if i == 2 { b == b':' }
                else { digit && (i != 3 || b != b'0') },
        0x12 => alnum,
        0x13 => if i == separator { b == b':' }
                else { lower || digit || ((i != 0 && i != separator + 1) && (b == b'_' || b == b'-')) },
        _ => false,
    }
}

#[allow(clippy::manual_is_ascii_check)]
fn byte_ok(kind: u8, key: &[u8], i: usize, separator: usize) -> (ok: bool)
    requires i < key.len() <= 129, separator <= key.len(),
    ensures ok == allowed_at(kind, key@, i as int, separator as int),
{
    let b = key[i];
    let lower = (b'a'..=b'z').contains(&b);
    let digit = (b'0'..=b'9').contains(&b);
    let alnum = lower || digit || (b'A'..=b'Z').contains(&b);
    match kind {
        1..=4 => alnum || b == b'_' || (kind == 4 && b == b'-') ||
            (kind != 1 && b == b'.' && i > 0 && i + 1 < key.len() && key[i - 1] != b'.'),
        0x11 => if i < 2 { lower } else if i == 2 { b == b':' }
                else { digit && (i != 3 || b != b'0') },
        0x12 => alnum,
        0x13 => if i == separator { b == b':' }
                else { lower || digit ||
                       (i != 0 && i != separator + 1 && (b == b'_' || b == b'-')) },
        _ => false,
    }
}

// SoundCloud の2個の slug は各1〜64 byte。区切り以外はコロンを許さない。
pub open spec fn grammar_at(kind: u8, s: Seq<u8>, separator: int) -> bool {
    &&& (if kind == 0x13 {
        1 <= separator <= 64 && 1 <= s.len() - separator - 1 <= 64 && s[separator] == b':'
    } else { separator == 0 })
    &&& forall|i: int| 0 <= i < s.len() ==> #[trigger] allowed_at(kind, s, i, separator)
}

pub open spec fn valid_key(kind: u8, s: Seq<u8>) -> bool {
    &&& key_length(kind, s.len() as int)
    &&& (1 <= kind <= 4 ==> !reserved(s))
    &&& exists|sep: int| grammar_at(kind, s, sep)
}

fn first_colon(key: &[u8]) -> (sep: usize)
    ensures
        sep <= key.len(),
        sep < key.len() ==> key@[sep as int] == b':',
        forall|i: int| 0 <= i < sep ==> key@[i] != b':',
{
    let mut i = 0;
    while i < key.len()
        invariant i <= key.len(), forall|j: int| 0 <= j < i ==> key@[j] != b':',
        decreases key.len() - i,
    {
        if key[i] == b':' { return i; }
        i += 1;
    }
    i
}

fn all_bytes(kind: u8, key: &[u8], sep: usize) -> (ok: bool)
    requires key.len() <= 129, sep <= key.len(),
    ensures ok == (forall|j: int| 0 <= j < key.len() ==> #[trigger] allowed_at(kind, key@, j, sep as int)),
{
    let mut i = 0;
    while i < key.len()
        invariant
            i <= key.len() <= 129, sep <= key.len(),
            forall|j: int| 0 <= j < i ==> #[trigger] allowed_at(kind, key@, j, sep as int),
        decreases key.len() - i,
    {
        if !byte_ok(kind, key, i, sep) { return false; }
        i += 1;
    }
    true
}

pub fn is_valid_key(kind: u8, key: &[u8]) -> (ok: bool)
    ensures ok == valid_key(kind, key@),
{
    if !length_ok(kind, key.len()) { return false; }
    if kind <= 4 && (matches_name(key, b"home") || matches_name(key, b"settings") ||
        matches_name(key, b"logout") || matches_name(key, b"explore") || matches_name(key, b"accounts")) {
        return false;
    }
    let sep = if kind == 0x13 { first_colon(key) } else { 0 };
    proof {
        assert forall|s: int| #[trigger] grammar_at(kind, key@, s) implies s == sep by {
            if kind == 0x13 && sep < s {
                assert(allowed_at(kind, key@, sep as int, s));
            }
        }
    }
    if kind == 0x13 && (sep == 0 || sep > 64 || sep + 1 >= key.len() || key.len() - sep - 1 > 64) {
        return false;
    }
    if !all_bytes(kind, key, sep) { return false; }
    assert(grammar_at(kind, key@, sep as int));
    true
}

pub proof fn lemma_key_bytes(kind: u8, key: Seq<u8>, i: int)
    requires valid_key(kind, key), 0 <= i < key.len(),
    ensures
        33 <= key[i] <= 126,
        key[i] != b'/' && key[i] != b'?' && key[i] != b'#' && key[i] != b'%' &&
        key[i] != b'@' && key[i] != 92,
        1 <= kind <= 4 ==> !reserved(key),
{
    let sep = choose|sep: int| grammar_at(kind, key, sep);
    assert(allowed_at(kind, key, i, sep));
}

}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn grid_poles_dateline_cell_edges_and_sentinel() {
        for (lat, lon, row, col) in [
            (0, 0, 9000, 18000),
            (0, 1_800_000_000, 9000, 0),
            (0, -1_800_000_000, 9000, 0),
            (900_000_000, 1_800_000_000, 17999, 18000),
            (-900_000_000, -1_800_000_000, 0, 18000),
            (-1, -1, 8999, 17999),
            (99_999, 99_999, 9000, 18000),
            (100_000, 100_000, 9001, 18001),
            (899_999_999, 1_799_999_999, 17999, 35999),
            (-899_999_999, -1_800_000_000, 0, 0),
        ] {
            assert_eq!(cell_key(lat, lon), row * 36_000 + col);
        }
        for (lat, lon) in [
            (-900_000_001, 0),
            (900_000_001, 0),
            (0, -1_800_000_001),
            (0, 1_800_000_001),
            (i32::MIN, i32::MAX),
            (900_000_000, i32::MIN),
        ] {
            assert_eq!(cell_key(lat, lon), u32::MAX);
        }
    }

    #[test]
    fn circular_headings_never_subtract_raw_i64_inputs() {
        let angles = [
            i64::MIN,
            -72_001,
            -36_000,
            -18_000,
            -1,
            0,
            1,
            17_999,
            18_000,
            35_999,
            36_000,
            i64::MAX,
        ];
        for current in angles {
            assert_eq!(
                normalize_heading(current),
                current.rem_euclid(36_000) as u16
            );
            for target in angles {
                let diff = (target as i128 - current as i128 + 18_000).rem_euclid(36_000) - 18_000;
                assert_eq!(heading_delta(current, target), diff as i16);
            }
        }
    }

    #[test]
    fn every_service_accepts_only_its_full_length_range() {
        for (kind, min, max) in [
            (1, 1, 15),
            (2, 1, 30),
            (3, 2, 24),
            (4, 3, 30),
            (0x12, 22, 22),
        ] {
            for n in [min - 1, min, max, max + 1] {
                assert_eq!(is_valid_key(kind, &vec![b'A'; n]), (min..=max).contains(&n));
            }
        }
        for (kind, key) in [
            (1, "home_art"),
            (1, "_"),
            (2, "a.b"),
            (3, "A_"),
            (4, "A-b"),
            (0x11, "us:1"),
            (0x11, "jp:1234567890123456789"),
            (0x13, "a:0"),
            (0x13, "a_0:0-x"),
        ] {
            assert!(is_valid_key(kind, key.as_bytes()), "{kind} {key}");
        }
        for left in [0, 1, 64, 65] {
            for right in [0, 1, 64, 65] {
                let pair = format!("{}:{}", "a".repeat(left), "0".repeat(right));
                assert_eq!(
                    is_valid_key(0x13, pair.as_bytes()),
                    (1..=64).contains(&left) && (1..=64).contains(&right)
                );
            }
        }
        for (kind, key) in [
            (0, "a"),
            (5, "abc"),
            (0x10, "us:1"),
            (0x14, "a:b"),
            (0xff, "abc"),
            (1, "a.b"),
            (2, "a-b"),
            (3, "a-b"),
            (0x11, "u:1"),
            (0x11, "US:1"),
            (0x11, "us:"),
            (0x11, "us:01"),
            (0x11, "us:0"),
            (0x11, "us:1:2"),
            (0x11, "us:12345678901234567890"),
            (0x12, "abcdefghijklmnopqrstu_"),
            (0x13, "A:b"),
            (0x13, "a:B"),
            (0x13, "a::b"),
            (0x13, ":a"),
            (0x13, "a:"),
            (0x13, "_a:b"),
            (0x13, "a:-b"),
            (0x13, "a.b:c"),
            (0x13, "ab"),
        ] {
            assert!(!is_valid_key(kind, key.as_bytes()), "{kind} {key}");
        }
    }

    #[test]
    fn reserved_paths_dots_and_disallowed_bytes() {
        for kind in 1..=4 {
            for key in [
                "HOME", "home", "SeTTings", "LOGOUT", "Explore", "acCounts", ".", "..", "...",
                "a..b", ".abc", "abc.",
            ] {
                assert!(!is_valid_key(kind, key.as_bytes()), "{kind} {key}");
            }
            assert!(is_valid_key(kind, b"homes"));
        }
        for (kind, good) in [
            (1, "abc"),
            (2, "abc"),
            (3, "abc"),
            (4, "abc"),
            (0x11, "us:1"),
            (0x12, "0123456789abcdefghijkl"),
            (0x13, "a:b"),
        ] {
            assert!(is_valid_key(kind, good.as_bytes()));
            for bad in [
                0, b'\n', b'\r', b'\t', b' ', b'/', b'?', b'#', b'%', b'@', b'\\', 0x7f, 0x80, 0xff,
            ] {
                let mut bytes = good.as_bytes().to_vec();
                bytes.push(bad);
                assert!(!is_valid_key(kind, &bytes));
                for i in 0..good.len() {
                    let mut bytes = good.as_bytes().to_vec();
                    bytes[i] = bad;
                    assert!(!is_valid_key(kind, &bytes));
                }
            }
            for key in ["a%2fb", "https://x.com/abc", "字", " a", "a "] {
                assert!(!is_valid_key(kind, key.as_bytes()));
            }
        }
    }
}
