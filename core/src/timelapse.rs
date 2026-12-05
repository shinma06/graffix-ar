//! Stable ordering of resolved marks. Wall replay uses absolute canvas time.
//! The video player compresses the unpainted gaps between input events.
use crate::canvas::Drawing;
use crate::ffi::MarkKindF;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Event {
    pub time: u32,
    pub stroke: usize,
    pub mark: usize,
}
/// K-way merge retains one cursor per stroke, including on million-mark imports.
pub fn ordered(doc: &Drawing) -> impl Iterator<Item = Event> + '_ {
    use std::cmp::Reverse;
    let mut heap = std::collections::BinaryHeap::with_capacity(doc.strokes.len());
    for (i, s) in doc.strokes.iter().enumerate() {
        if let Some(m) = s.marks.first() {
            heap.push(Reverse((s.at(m.offset_ms), i, 0usize)))
        }
    }
    std::iter::from_fn(move || {
        let Reverse((time, stroke, mark)) = heap.pop()?;
        let s = &doc.strokes[stroke];
        if let Some(next) = s.marks.get(mark + 1) {
            heap.push(Reverse((s.at(next.offset_ms), stroke, mark + 1)))
        }
        Some(Event { time, stroke, mark })
    })
}
pub fn events(doc: &Drawing) -> Vec<Event> {
    let mut out = Vec::with_capacity(doc.mark_count());
    out.extend(ordered(doc));
    out
}
pub const MAX_PAUSE_MS: u32 = 400;
pub struct Timeline {
    pub marks: Vec<Event>,
    times: Vec<u32>,
    spans: Vec<(u32, u32)>,
    pub duration_ms: u32,
    counts: Vec<(u32, u32)>,
}
fn progress_fraction(t: u32, duration: u32) -> f32 {
    if duration == 0 {
        1.
    } else {
        t.min(duration) as f32 / duration as f32
    }
}

#[cfg(kani)]
#[kani::proof]
fn progress_is_bounded_and_monotone() {
    // Adjacent seeks include fractional progress, a saturated seek, and zero duration.
    let t = u32::from(kani::any::<u8>());
    let duration = u32::from(kani::any::<u8>());
    let a = progress_fraction(t, duration) * 10_000.;
    let b = progress_fraction(t + 1, duration) * 10_000.;
    assert!(0. <= a && a <= b && b <= 10_000.);
    if t >= duration {
        assert_eq!(a, 10_000.);
    }
}

impl Timeline {
    pub fn build(doc: &Drawing) -> Self {
        let marks = events(doc);
        let mut times = Vec::with_capacity(marks.len());
        let mut counts = Vec::with_capacity(marks.len());
        let mut spans = vec![(u32::MAX, 0); doc.strokes.len()];
        let mut previous = marks.first().map_or(0, |e| e.time);
        let mut t = 0u32;
        let (mut dabs, mut drips) = (0, 0);
        for e in &marks {
            t = t.saturating_add((e.time - previous).min(MAX_PAUSE_MS));
            previous = e.time;
            times.push(t);
            let span = &mut spans[e.stroke];
            span.0 = span.0.min(t);
            span.1 = t;
            match doc.strokes[e.stroke].marks[e.mark].kind {
                MarkKindF::Dab => dabs += 1,
                MarkKindF::Drip => drips += 1,
                MarkKindF::Mist => {}
            }
            counts.push((dabs, drips));
        }
        Self {
            marks,
            times,
            spans,
            duration_ms: t,
            counts,
        }
    }
    pub fn memory(&self) -> usize {
        self.marks.capacity() * size_of::<Event>()
            + self.times.capacity() * 4
            + self.spans.capacity() * 8
            + self.counts.capacity() * 8
    }
    pub fn display_time(&self, i: usize) -> u32 {
        self.times[i]
    }
    pub fn count(&self, t: u32) -> usize {
        self.times.partition_point(|&time| time <= t)
    }
    pub fn progress(&self, t: u32) -> crate::work::TimelapseProgressF {
        let (visible_dabs, visible_drips) = self
            .count(t)
            .checked_sub(1)
            .map_or((0, 0), |i| self.counts[i]);
        crate::work::TimelapseProgressF {
            completed_strokes: self.spans.iter().filter(|s| s.1 <= t).count() as u32,
            active_stroke: self
                .spans
                .iter()
                .position(|s| s.0 <= t && t < s.1)
                .map(|i| i as u32),
            visible_dabs,
            visible_drips,
            fraction: progress_fraction(t, self.duration_ms),
        }
    }
}
