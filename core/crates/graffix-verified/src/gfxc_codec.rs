//! GFXC の読み取り位置と要素列の長さ（byte）。

use vstd::prelude::*;

verus! {

pub open spec fn cursor_result(cursor: u64, limit: u64, len: u64, next: Option<u64>) -> bool {
    match next {
        Some(end) => end == cursor + len && end <= limit,
        None => cursor + len > limit,
    }
}

pub fn take(cursor: u64, limit: u64, len: u64) -> (next: Option<u64>)
    ensures cursor_result(cursor, limit, len, next),
{
    if cursor <= limit && len <= limit - cursor {
        Some(cursor + len)
    } else {
        None
    }
}

pub proof fn lemma_remaining_bytes(cursor: u64, limit: u64, len: u64, end: u64)
    requires cursor_result(cursor, limit, len, Some(end)),
    ensures
        cursor <= end <= limit,
        (limit - end) + len == limit - cursor,
{
}

pub fn block_len(count: u64, stride: u64, remaining: u64) -> (bytes: Option<u64>)
    ensures match bytes {
        Some(n) => n == count * stride && n <= remaining,
        None => count * stride > remaining,
    },
{
    match count.checked_mul(stride) {
        Some(n) if n <= remaining => Some(n),
        _ => None,
    }
}

}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cursor_and_block_cover_u64_boundaries() {
        let max = u64::MAX;
        for (cursor, limit, len, expected) in [
            (0, 0, 0, Some(0)),
            (1, 0, 0, None),
            (0, max, max, Some(max)),
            (max, max, 0, Some(max)),
            (max - 1, max, 1, Some(max)),
            (max, max, 1, None),
        ] {
            assert_eq!(take(cursor, limit, len), expected);
        }
        for (count, stride, limit, expected) in [
            (0, max, 0, Some(0)),
            (max, 0, 0, Some(0)),
            (1, max, max, Some(max)),
            (max, 2, max, None),
            (2, 36, 71, None),
            (2, 36, 72, Some(72)),
            (1, 1, 0, None),
        ] {
            assert_eq!(block_len(count, stride, limit), expected);
        }
    }

    #[test]
    fn empty_v4_framing_and_each_truncation() {
        // 固定ベクトルの v3 は28 B、TLV は12 B ヘッダ×4 ＋ payload 18 B。
        let lengths = [20, 28, 12, 6, 12, 4, 12, 2, 12, 6, 4];
        assert_eq!(block_len(4, 12, 66), Some(48));
        for limit in 0..=118 {
            let end = lengths
                .into_iter()
                .try_fold(0, |cursor, len| take(cursor, limit, len));
            assert_eq!(end, (limit == 118).then_some(118));
        }
    }
}
