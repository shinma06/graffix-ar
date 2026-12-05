//! Saturating addition of canvas timestamps (milliseconds).

use vstd::prelude::*;

verus! {

pub open spec fn bounded_sum(start: u32, offset: u32, end: u32) -> bool {
    end == if start + offset <= u32::MAX { start + offset } else { u32::MAX as int }
}

pub fn bounded_u32_add(start: u32, offset: u32) -> (end: u32)
    ensures bounded_sum(start, offset, end),
{
    if offset > u32::MAX - start {
        u32::MAX
    } else {
        start + offset
    }
}

pub proof fn lemma_bounded_u32_add_result(start: u32, offset: u32, end: u32)
    requires bounded_sum(start, offset, end),
    ensures
        start <= end,
        start + offset <= u32::MAX ==> end == start + offset,
        start + offset > u32::MAX ==> end == u32::MAX,
{
}

} // verus!

#[cfg(test)]
mod tests {
    use super::bounded_u32_add;

    #[test]
    fn canvas_clock_saturates_in_the_cargo_build() {
        for (start, offset) in [(0, 0), (17, 5), (u32::MAX - 1, 1), (1, u32::MAX)] {
            assert_eq!(bounded_u32_add(start, offset), start.saturating_add(offset));
        }
    }
}
