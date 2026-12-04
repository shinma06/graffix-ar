//! GFXC の読み取り境界。和と積は数学的な値で契約する。
use vstd::prelude::*;

verus! {

pub open spec fn take_result(cursor: u32, len: u32, limit: u32, result: Option<u32>) -> bool {
    match result {
        Some(end) => end == cursor + len && end <= limit,
        None => cursor + len > limit,
    }
}

pub fn take(cursor: u32, len: u32, limit: u32) -> (result: Option<u32>)
    ensures
        take_result(cursor, len, limit, result),
{
    if cursor <= limit && len <= limit - cursor {
        Some(cursor + len)
    } else {
        None
    }
}

pub proof fn lemma_remaining_bytes(cursor: u32, len: u32, limit: u32, result: Option<u32>)
    requires
        take_result(cursor, len, limit, result),
    ensures
        result.is_some() <==> cursor <= limit && len <= limit - cursor,
        result matches Some(end) ==> 0 <= limit - end == (limit - cursor) - len,
{
}

pub open spec fn block_result(count: u32, stride: u32, limit: u32, result: Option<u32>) -> bool {
    match result {
        Some(bytes) => bytes == count * stride && bytes <= limit,
        None => count * stride > limit,
    }
}

pub fn block_len(count: u32, stride: u32, limit: u32) -> (result: Option<u32>)
    ensures
        block_result(count, stride, limit, result),
{
    assert(count * stride <= u64::MAX) by (nonlinear_arith)
        requires
            count <= u32::MAX,
            stride <= u32::MAX,
    ;
    let bytes = count as u64 * stride as u64;
    if bytes <= limit as u64 {
        Some(bytes as u32)
    } else {
        None
    }
}

pub proof fn lemma_block_budget(count: u32, stride: u32, limit: u32, result: Option<u32>)
    requires
        block_result(count, stride, limit, result),
    ensures
        result.is_some() <==> count * stride <= limit,
        count == 0 || stride == 0 ==> result == Some(0u32),
{
    if count == 0 || stride == 0 {
        assert(count * stride == 0) by (nonlinear_arith)
            requires
                count == 0 || stride == 0,
        ;
    }
}

} // verus!

#[cfg(test)]
mod tests {
    use super::{block_len, take};
    use crate::smoke::bounded_u32_add;

    #[test]
    fn takes_account_for_every_byte_of_the_empty_gfxc_and_reject_every_prefix() {
        // SPEC-02 の独立した空作品の各区間。header、各 TLV の header/value、CRC。
        let segments = [12, 5, 1, 5, 1, 5, 14, 4];
        let read = |limit| {
            segments
                .into_iter()
                .try_fold(0, |cursor, len| take(cursor, len, limit))
        };
        assert_eq!(read(47), Some(47));
        for prefix in 0..47 {
            assert_eq!(read(prefix), None, "prefix {prefix}");
        }
    }

    #[test]
    fn take_distinguishes_an_empty_end_from_an_invalid_cursor_or_overflow() {
        for (cursor, len, limit, expected) in [
            (0, 0, 0, Some(0)),
            (4, 0, 3, None),
            (4, 3, 7, Some(7)),
            (4, 4, 7, None),
            (u32::MAX, 0, u32::MAX, Some(u32::MAX)),
            (u32::MAX, 1, u32::MAX, None),
            (1, u32::MAX, u32::MAX, None),
            (0, u32::MAX, u32::MAX, Some(u32::MAX)),
        ] {
            assert_eq!(take(cursor, len, limit), expected);
        }
        assert_eq!(bounded_u32_add(u32::MAX - 1, 2), u32::MAX);
    }

    #[test]
    fn block_length_checks_the_mathematical_product_before_narrowing() {
        for (count, stride, limit, expected) in [
            (0, u32::MAX, 0, Some(0)),
            (u32::MAX, 0, 0, Some(0)),
            (4096, 16, 65536, Some(65536)),
            (4096, 16, 65535, None),
            (1_048_576, 23, 67_108_864, Some(24_117_248)),
            (65536, 65536, u32::MAX, None),
            (u32::MAX, u32::MAX, u32::MAX, None),
            (u32::MAX, 1, u32::MAX, Some(u32::MAX)),
            (1, u32::MAX, 0, None),
        ] {
            assert_eq!(block_len(count, stride, limit), expected);
        }
    }
}
