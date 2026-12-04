//! 1指紋または1柄についての台帳遷移。時計は取引側が確定した Unix ms。

// Cargo ビルドでは証明用の項目が消去される。
use vstd::prelude::*;
#[allow(unused_imports)]
use vstd::{arithmetic::div_mod::*, math::*};

verus! {

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stock {
    pub available: u16,
    pub anchor_ms: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Refilled {
    pub stock: Stock,
    pub next_in_ms: Option<u64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StockError { InvalidState, OutOfStock(u64) }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FingerError { InvalidLocation, Conflict }

pub open spec fn valid_stock(s: Stock, capacity: u16, period: u64, now: u64) -> bool {
    1 <= capacity <= 255 && 1 <= period <= 604_800_000 &&
    s.available <= capacity && s.anchor_ms <= now
}

pub open spec fn recovered(s: Stock, capacity: u16, period: u64, now: u64) -> int {
    min(capacity - s.available, (now - s.anchor_ms) / (period as int))
}

pub open spec fn refill_result(s: Stock, capacity: u16, period: u64, now: u64, r: Refilled) -> bool {
    let added = recovered(s, capacity, period, now);
    &&& r.stock.available == s.available + added
    &&& r.stock.anchor_ms == (if r.stock.available == capacity { now as int }
                              else { s.anchor_ms + added * period })
    &&& r.next_in_ms == (if r.stock.available == capacity { None }
                        else { Some((period - (now - r.stock.anchor_ms)) as u64) })
    &&& valid_stock(r.stock, capacity, period, now)
    &&& now - r.stock.anchor_ms < period
}

pub proof fn lemma_recovery_time(s: Stock, capacity: u16, period: u64, now: u64)
    requires valid_stock(s, capacity, period, now),
    ensures 0 <= recovered(s, capacity, period, now) * period <= now - s.anchor_ms,
{
    let elapsed = now - s.anchor_ms;
    let added = recovered(s, capacity, period, now);
    lemma_remainder(elapsed, period as int);
    vstd::arithmetic::mul::lemma_mul_inequality(0, added, period as int);
    vstd::arithmetic::mul::lemma_mul_inequality(added, elapsed / (period as int), period as int);
}

pub fn refill(s: Stock, capacity: u16, period_ms: u64, now_ms: u64)
    -> (out: Result<Refilled, StockError>)
    ensures match out {
        Ok(r) => valid_stock(s, capacity, period_ms, now_ms)
              && refill_result(s, capacity, period_ms, now_ms, r),
        Err(e) => !valid_stock(s, capacity, period_ms, now_ms) && e == StockError::InvalidState,
    },
{
    if capacity == 0 || capacity > 255 || period_ms == 0 || period_ms > 604_800_000
        || s.available > capacity || s.anchor_ms > now_ms {
        return Err(StockError::InvalidState);
    }
    let elapsed = now_ms - s.anchor_ms;
    let ticks = elapsed / period_ms;
    let space = capacity - s.available;
    if ticks >= space as u64 {
        Ok(Refilled { stock: Stock { available: capacity, anchor_ms: now_ms }, next_in_ms: None })
    } else {
        proof { lemma_remainder(elapsed as int, period_ms as int); }
        let anchor_ms = s.anchor_ms + ticks * period_ms;
        let available = s.available + ticks as u16;
        Ok(Refilled {
            stock: Stock { available, anchor_ms },
            next_in_ms: Some(period_ms - (now_ms - anchor_ms)),
        })
    }
}

pub proof fn lemma_refill_idempotent(s: Stock, capacity: u16, period: u64, now: u64,
    first: Refilled, second: Refilled)
    requires
        valid_stock(s, capacity, period, now),
        refill_result(s, capacity, period, now, first),
        refill_result(first.stock, capacity, period, now, second),
    ensures first == second,
{
    lemma_basic_div(now - first.stock.anchor_ms, period as int);
    assert(recovered(first.stock, capacity, period, now) == 0);
    assert(second.stock.available == first.stock.available);
    assert(second.stock.anchor_ms == first.stock.anchor_ms);
    assert(second.next_in_ms == first.next_in_ms);
}

pub open spec fn debit_result(s: Stock, capacity: u16, period: u64, now: u64,
    out: Result<Stock, StockError>) -> bool {
    if !valid_stock(s, capacity, period, now) {
        out == Err(StockError::InvalidState)
    } else {
        let added = recovered(s, capacity, period, now);
        let available = s.available + added;
        let anchor = if available == capacity { now as int } else { s.anchor_ms + added * period };
        match out {
            Ok(next) => available > 0 && next.available + 1 == available &&
                        next.anchor_ms == anchor && valid_stock(next, capacity, period, now),
            Err(StockError::OutOfStock(wait)) => available == 0 &&
                        wait == period - (now - anchor) && 1 <= wait <= period,
            Err(StockError::InvalidState) => false,
        }
    }
}

pub fn use_one(s: Stock, capacity: u16, period_ms: u64, now_ms: u64) -> (out: Result<Stock, StockError>)
    ensures debit_result(s, capacity, period_ms, now_ms, out),
{
    match refill(s, capacity, period_ms, now_ms) {
        Err(e) => Err(e),
        Ok(r) => {
            if r.stock.available == 0 {
                Err(StockError::OutOfStock(r.next_in_ms.unwrap()))
            } else {
                Ok(Stock { available: r.stock.available - 1, anchor_ms: r.stock.anchor_ms })
            }
        },
    }
}

// 初期残数 C からの任意の履歴に1回分の回復・消費を足しても保存則が成り立つ。
pub proof fn lemma_stock_conservation(s: Stock, capacity: u16, period: u64, now: u64,
    prior_recovered: nat, prior_uses: nat, next: Stock)
    requires
        s.available == capacity + prior_recovered - prior_uses,
        debit_result(s, capacity, period, now, Ok(next)),
    ensures
        next.available == capacity + (prior_recovered + recovered(s, capacity, period, now)) - (prior_uses + 1),
        recovered(s, capacity, period, now) * period <= now - s.anchor_ms,
{
    lemma_recovery_time(s, capacity, period, now);
}

pub open spec fn active_count(active: Option<u64>) -> int {
    if active.is_some() { 1 } else { 0 }
}

pub fn place(active: Option<u64>, to: u64) -> (out: Result<Option<u64>, FingerError>)
    ensures out == (if active == Some(0) || to == 0 { Err(FingerError::InvalidLocation) }
                    else if active.is_some() { Err(FingerError::Conflict) } else { Ok(Some(to)) }),
            out matches Ok(next) ==> active_count(next) == active_count(active) + 1 && active_count(next) <= 1,
{
    if to == 0 || matches!(active, Some(0)) { Err(FingerError::InvalidLocation) }
    else if active.is_some() { Err(FingerError::Conflict) }
    else { Ok(Some(to)) }
}

pub fn move_(active: Option<u64>, from: u64, to: u64) -> (out: Result<Option<u64>, FingerError>)
    ensures out == (if active == Some(0) || from == 0 || to == 0 { Err(FingerError::InvalidLocation) }
                    else if active == Some(from) { Ok(Some(to)) } else { Err(FingerError::Conflict) }),
            out matches Ok(next) ==> active_count(next) == active_count(active) == 1,
{
    if from == 0 || to == 0 || matches!(active, Some(0)) { Err(FingerError::InvalidLocation) }
    else if matches!(active, Some(loc) if loc == from) { Ok(Some(to)) }
    else { Err(FingerError::Conflict) }
}

pub fn peel(active: Option<u64>, from: u64) -> (out: Result<Option<u64>, FingerError>)
    ensures out == (if active == Some(0) || from == 0 { Err(FingerError::InvalidLocation) }
                    else if active == Some(from) { Ok(None) } else { Err(FingerError::Conflict) }),
            out matches Ok(next) ==> active_count(next) + 1 == active_count(active) == 1,
{
    if from == 0 || matches!(active, Some(0)) { Err(FingerError::InvalidLocation) }
    else if matches!(active, Some(loc) if loc == from) { Ok(None) }
    else { Err(FingerError::Conflict) }
}

}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finger_transitions_check_identity_and_location_priority() {
        assert_eq!(place(None, 1), Ok(Some(1)));
        assert_eq!(place(Some(1), 2), Err(FingerError::Conflict));
        assert_eq!(move_(Some(1), 1, 1), Ok(Some(1)));
        assert_eq!(move_(Some(1), 1, 2), Ok(Some(2)));
        assert_eq!(move_(Some(2), 1, 2), Err(FingerError::Conflict));
        assert_eq!(move_(None, 1, 2), Err(FingerError::Conflict));
        assert_eq!(peel(Some(2), 1), Err(FingerError::Conflict));
        assert_eq!(peel(Some(2), 2), Ok(None));
        assert_eq!(peel(None, 2), Err(FingerError::Conflict));
        assert_eq!(place(None, u64::MAX), Ok(Some(u64::MAX)));
        for active in [None, Some(0), Some(1)] {
            assert_eq!(place(active, 0), Err(FingerError::InvalidLocation));
            assert_eq!(move_(active, 1, 0), Err(FingerError::InvalidLocation));
            assert_eq!(move_(active, 0, 1), Err(FingerError::InvalidLocation));
            assert_eq!(peel(active, 0), Err(FingerError::InvalidLocation));
        }
        assert_eq!(place(Some(0), 1), Err(FingerError::InvalidLocation));
        assert_eq!(move_(Some(0), 1, 1), Err(FingerError::InvalidLocation));
        assert_eq!(peel(Some(0), 1), Err(FingerError::InvalidLocation));
    }

    #[test]
    fn five_debits_refill_partial_period_and_same_time_recheck() {
        const DAY: u64 = 86_400_000;
        let mut stock = Stock {
            available: 5,
            anchor_ms: 10,
        };
        for left in (0..5).rev() {
            stock = use_one(stock, 5, DAY, 20).unwrap();
            assert_eq!(
                stock,
                Stock {
                    available: left,
                    anchor_ms: 20
                }
            );
        }
        assert_eq!(use_one(stock, 5, DAY, 20), Err(StockError::OutOfStock(DAY)));
        for (elapsed, a, anchor, wait) in [
            (DAY - 1, 0, 20, Some(1)),
            (DAY, 1, 20 + DAY, Some(DAY)),
            (2 * DAY + 1, 2, 20 + 2 * DAY, Some(DAY - 1)),
            (8 * DAY, 5, 20 + 8 * DAY, None),
        ] {
            let r = refill(stock, 5, DAY, 20 + elapsed).unwrap();
            assert_eq!(
                r,
                Refilled {
                    stock: Stock {
                        available: a,
                        anchor_ms: anchor
                    },
                    next_in_ms: wait
                }
            );
            assert_eq!(refill(r.stock, 5, DAY, 20 + elapsed), Ok(r));
        }
        assert_eq!(
            use_one(stock, 5, DAY, 20 + DAY).unwrap(),
            Stock {
                available: 0,
                anchor_ms: 20 + DAY
            }
        );
    }

    #[test]
    fn sticker_undo_keeps_stock_and_redo_spends_again() {
        let full = Stock {
            available: 5,
            anchor_ms: 0,
        };
        let placed = use_one(full, 5, 86_400_000, 123).unwrap();
        assert_eq!(placed.available, 4);
        let after_peel = refill(placed, 5, 86_400_000, 123).unwrap().stock;
        assert_eq!(after_peel, placed);
        assert_eq!(
            use_one(after_peel, 5, 86_400_000, 123).unwrap().available,
            3
        );
    }

    #[test]
    fn invalid_stock_and_clock_extremes() {
        let s = Stock {
            available: 1,
            anchor_ms: 2,
        };
        for (capacity, period, now) in [
            (0, 1, 2),
            (256, 1, 2),
            (1, 0, 2),
            (1, 604_800_001, 2),
            (1, u64::MAX, 2),
            (1, 1, 1),
        ] {
            assert_eq!(
                refill(s, capacity, period, now),
                Err(StockError::InvalidState)
            );
            assert_eq!(
                use_one(s, capacity, period, now),
                Err(StockError::InvalidState)
            );
        }
        assert_eq!(
            refill(Stock { available: 2, ..s }, 1, 1, 2),
            Err(StockError::InvalidState)
        );
        let empty = Stock {
            available: 0,
            anchor_ms: 0,
        };
        assert_eq!(
            refill(empty, 255, 1, u64::MAX).unwrap().stock,
            Stock {
                available: 255,
                anchor_ms: u64::MAX
            }
        );
        let near_max = Stock {
            available: 253,
            anchor_ms: u64::MAX - 604_800_000,
        };
        assert_eq!(
            refill(near_max, 255, 604_800_000, u64::MAX).unwrap(),
            Refilled {
                stock: Stock {
                    available: 254,
                    anchor_ms: u64::MAX
                },
                next_in_ms: Some(604_800_000)
            }
        );
    }
}
