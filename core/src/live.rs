//! Transactional sparse RGBA8 tile pairs and their last published wetness.
use crate::canvas::Drawing;
use crate::ffi::*;
use crate::raster::{self, Paint, View};
use crate::scene::Bounds;
use crate::spray::spray_wetness;
use crate::timelapse::{ordered, Event};
use std::collections::BTreeMap;
use std::ops::Bound::{self, Excluded, Included, Unbounded};

const SIDE: u32 = 64;
const PIXELS: usize = 64 * 64;
const PIXELS_PER_METER: f32 = 256.;
const MAX_SIDE: u32 = 2048;
const PAD_M: f32 = 0.10;
const EXTENT_STEP_M: f32 = 0.25;
pub const CPU_LIMIT: usize = 128 << 20;
const MAX_TILES: usize = 1024;
const DRY_TILES: usize = 128;
// Four pixel arrays plus tile indices, allocator headers and dirty rectangles.
const TILE_STORAGE: usize = PIXELS * (8 + 4 + 1 + 4) + 512;
const PATCH_STORAGE: usize = PIXELS * 8 + 128;
pub(crate) type Key = (LayerId, u32, u32);
pub(crate) type Regions = BTreeMap<Key, DirtyRect>;
// Conservative per-entry allowance including B-tree nodes.
pub(crate) const REGION_STORAGE: usize = 96;
type Tiles = BTreeMap<Key, Tile>;

#[derive(Clone)]
struct Tile {
    color: Box<[[u16; 4]]>,
    surface: Box<[[u8; 4]]>,
    initial: Box<[u8]>,
    painted: Box<[u32]>,
    wet: bool,
}
impl Default for Tile {
    fn default() -> Self {
        Self {
            color: vec![[0; 4]; PIXELS].into_boxed_slice(),
            surface: vec![[0; 4]; PIXELS].into_boxed_slice(),
            initial: vec![0; PIXELS].into_boxed_slice(),
            painted: vec![0; PIXELS].into_boxed_slice(),
            wet: false,
        }
    }
}
impl Tile {
    fn stamp(
        &mut self,
        i: usize,
        paint: Paint,
        material: [u8; 3],
        alpha: f32,
        at: u32,
        publish_ms: u32,
    ) {
        let next = raster::over(self.color[i], paint, alpha);
        self.color[i] = next;
        if raster::rgba8(next)[3] == 0 {
            return;
        }
        let wet = spray_wetness(self.initial[i], self.painted[i], at).max((255. * alpha) as u8);
        self.initial[i] = wet;
        self.painted[i] = at;
        let shown = spray_wetness(wet, at, publish_ms);
        self.surface[i] = [shown, material[0], material[1], material[2]];
        self.wet |= shown != 0;
    }
    fn dry(&mut self, now: u32) {
        if !self.wet {
            return;
        }
        self.wet = false;
        for (i, p) in self.surface.iter_mut().enumerate() {
            p[0] = spray_wetness(self.initial[i], self.painted[i], now);
            self.wet |= p[0] != 0;
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DirtyRect {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}
impl DirtyRect {
    pub fn clip(self, w: u32, h: u32) -> Option<Self> {
        let width = self.width.min(w.saturating_sub(self.x));
        let height = self.height.min(h.saturating_sub(self.y));
        (width > 0 && height > 0).then_some(Self {
            width,
            height,
            ..self
        })
    }
    fn union(self, other: Self) -> Self {
        let x = self.x.min(other.x);
        let y = self.y.min(other.y);
        Self {
            x,
            y,
            width: (self.x + self.width).max(other.x + other.width) - x,
            height: (self.y + self.height).max(other.y + other.height) - y,
        }
    }
    fn whole(key: Key, view: View) -> Self {
        Self {
            x: key.2 * SIDE,
            y: key.1 * SIDE,
            width: SIDE,
            height: SIDE,
        }
        .clip(view.width, view.height)
        .expect("resident tile intersects view")
    }
}
fn difference(key: Key, view: View, a: Option<&Tile>, b: Option<&Tile>) -> Option<DirtyRect> {
    let full = DirtyRect::whole(key, view);
    let (mut left, mut top, mut right, mut bottom) = (full.width, full.height, 0, 0);
    for y in 0..full.height {
        for x in 0..full.width {
            let i = (y * SIDE + x) as usize;
            let pixel = |t: Option<&Tile>| {
                t.map_or(([0; 4], [0; 4]), |t| {
                    (raster::rgba8(t.color[i]), t.surface[i])
                })
            };
            if pixel(a) != pixel(b) {
                left = left.min(x);
                top = top.min(y);
                right = right.max(x + 1);
                bottom = bottom.max(y + 1);
            }
        }
    }
    if right == 0 {
        return None;
    }
    Some(DirtyRect {
        x: full.x + left,
        y: full.y + top,
        width: right - left,
        height: bottom - top,
    })
}
fn patch(key: Key, tile: Option<&Tile>, rect: DirtyRect, revision: u64) -> DirtyPatchF {
    let bytes = rect.width as usize * rect.height as usize * 4;
    let (mut color_rgba, mut surface_rgba) = (Vec::with_capacity(bytes), Vec::with_capacity(bytes));
    if let Some(tile) = tile {
        for y in rect.y..rect.y + rect.height {
            let start = ((y % SIDE) * SIDE + rect.x % SIDE) as usize;
            let range = start..start + rect.width as usize;
            color_rgba.extend(
                tile.color[range.clone()]
                    .iter()
                    .flat_map(|&p| raster::rgba8(p)),
            );
            surface_rgba.extend_from_slice(tile.surface[range].as_flattened());
        }
    } else {
        color_rgba.resize(bytes, 0);
        surface_rgba.resize(bytes, 0);
    }
    DirtyPatchF {
        layer_id: key.0,
        revision,
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
        color_rgba,
        surface_rgba,
    }
}

fn view_for(b: Bounds) -> Option<View> {
    let snap_down = |x: f32| (x / EXTENT_STEP_M).floor() * EXTENT_STEP_M;
    let snap_up = |x: f32| (x / EXTENT_STEP_M).ceil() * EXTENT_STEP_M;
    let (min_u, max_u) = (snap_down(b.min.x - PAD_M), snap_up(b.max.x + PAD_M));
    let (min_v, max_v) = (snap_down(b.min.y - PAD_M), snap_up(b.max.y + PAD_M));
    let (w_m, h_m) = (max_u - min_u, max_v - min_v);
    if !(w_m.is_finite() && h_m.is_finite() && w_m > 0.0 && h_m > 0.0) {
        return None;
    }
    let m_per_px = (1.0 / PIXELS_PER_METER).max(w_m.max(h_m) / MAX_SIDE as f32);
    let side = |m: f32| ((m / m_per_px).round() as u32).clamp(1, MAX_SIDE);
    Some(View {
        width: side(w_m),
        height: side(h_m),
        left_u: min_u,
        top_v: max_v,
        m_per_px,
    })
}

#[derive(Clone, Copy)]
pub enum Update {
    Append { stroke: usize, from: usize },
    Rebuild,
    Layout,
    Idle,
}
#[derive(Default)]
pub struct LiveRaster {
    tiles: Tiles,
    pub view: Option<View>,
    bounds: Option<Bounds>,
    pub revision: u64,
    pub layers: Vec<LayerF>,
    last_dry: u32,
    cursor: Option<Key>,
}
fn tile_fits(resident: usize, staging: usize, external: usize) -> bool {
    let Some(available) = CPU_LIMIT.checked_sub(external) else {
        return false;
    };
    resident <= MAX_TILES
        && staging <= available / TILE_STORAGE
        && resident <= available / (TILE_STORAGE + PATCH_STORAGE)
}

// Start after the last processed key; wrap once, even if that key was evicted.
fn drying_ranges<K: Copy>(cursor: Option<K>) -> impl Iterator<Item = (Bound<K>, Bound<K>)> {
    std::iter::once((cursor.map_or(Unbounded, Excluded), Unbounded))
        .chain(cursor.map(|k| (Unbounded, Included(k))))
}

/// The candidate owns only touched tiles until all capacity checks pass.
struct Staging<'a> {
    old: &'a Tiles,
    changed: Tiles,
    rebuild: bool,
    count: usize,
    external: usize,
    now: u32,
}
impl<'a> Staging<'a> {
    fn new(old: &'a Tiles, rebuild: bool, external: usize, now: u32) -> Self {
        Self {
            old,
            changed: Tiles::new(),
            rebuild,
            count: if rebuild { 0 } else { old.len() },
            external,
            now,
        }
    }
    fn tile(&mut self, k: Key) -> Result<&mut Tile, CoreError> {
        let n = self.changed.len();
        if let std::collections::btree_map::Entry::Vacant(e) = self.changed.entry(k) {
            let original = if self.rebuild { None } else { self.old.get(&k) };
            self.count += usize::from(original.is_none());
            if !tile_fits(self.count, self.old.len() + n + 1, self.external) {
                return Err(CoreError::CapacityReached);
            }
            e.insert(original.cloned().unwrap_or_default());
        }
        Ok(self.changed.get_mut(&k).unwrap())
    }
    fn stamp(
        &mut self,
        view: View,
        layer: LayerF,
        stroke: &StrokeF,
        m: &MarkF,
    ) -> Result<(), CoreError> {
        let now = self.now;
        let at = stroke.at(m.offset_ms);
        let paint = Paint::from(stroke.color);
        raster::visit_mark(view, m, |x, y, alpha| {
            let k = (layer.id, y / SIDE, x / SIDE);
            if (alpha * 65535.).round() == 0.
                && !self.changed.contains_key(&k)
                && (self.rebuild || !self.old.contains_key(&k))
            {
                return Ok(());
            }
            self.tile(k)?.stamp(
                ((y % SIDE) * SIDE + x % SIDE) as usize,
                paint,
                layer.finish.material(),
                alpha,
                at,
                now,
            );
            Ok(())
        })
    }
}
impl LiveRaster {
    pub fn with_layers(layers: Vec<LayerF>) -> Self {
        Self {
            layers,
            ..Self::default()
        }
    }
    pub fn storage(&self) -> usize {
        self.tiles.len() * TILE_STORAGE
    }
    pub fn snapshot_storage(&self) -> usize {
        self.tiles.len() * (TILE_STORAGE + PATCH_STORAGE)
    }
    #[cfg(test)]
    pub fn update(
        &mut self,
        doc: &Drawing,
        action: Update,
        external: usize,
    ) -> Result<Vec<DirtyPatchF>, CoreError> {
        let dirty = self.update_regions(doc, action, external, &Regions::new())?;
        Ok(self.patches(&dirty))
    }
    pub fn patches(&self, dirty: &Regions) -> Vec<DirtyPatchF> {
        dirty
            .iter()
            .filter(|(k, _)| self.layers.iter().any(|l| l.id == k.0))
            .map(|(&k, &r)| patch(k, self.tiles.get(&k), r, self.revision))
            .collect()
    }
    pub fn update_regions(
        &mut self,
        doc: &Drawing,
        action: Update,
        external: usize,
        pending: &Regions,
    ) -> Result<Regions, CoreError> {
        let bounds = match action {
            Update::Rebuild => doc.bounds(),
            Update::Append { stroke, from } => doc.strokes[stroke].marks[from..]
                .iter()
                .map(MarkF::bounds)
                .fold(self.bounds, |b, m| Some(b.map_or(m, |v| v.union(m)))),
            _ => self.bounds,
        };
        let view = bounds.and_then(view_for);
        let rebuild = matches!(action, Update::Rebuild) || view != self.view;
        let scratch = if rebuild {
            doc.strokes.len() * size_of::<Event>()
        } else {
            0
        };
        if external + scratch + self.tiles.len() * TILE_STORAGE > CPU_LIMIT {
            return Err(CoreError::CapacityReached);
        }
        let mut stage = Staging::new(&self.tiles, rebuild, external + scratch, doc.canvas_ms);
        if let Some(v) = view {
            if rebuild {
                for e in ordered(doc) {
                    let s = &doc.strokes[e.stroke];
                    stage.stamp(v, *doc.layer(s.layer_id)?, s, &s.marks[e.mark])?;
                }
            } else if let Update::Append { stroke, from } = action {
                let s = &doc.strokes[stroke];
                let layer = *doc.layer(s.layer_id)?;
                for m in &s.marks[from..] {
                    stage.stamp(v, layer, s, m)?
                }
            }
        }
        let due = doc.canvas_ms.saturating_sub(self.last_dry) >= 100;
        let mut cursor = self.cursor;
        if rebuild {
            for tile in stage.changed.values_mut() {
                tile.dry(doc.canvas_ms);
            }
            cursor = None;
        } else if due {
            let keys: Vec<_> = drying_ranges(self.cursor)
                .flat_map(|bounds| self.tiles.range(bounds))
                .filter(|(_, t)| t.wet)
                .take(DRY_TILES)
                .map(|(&k, _)| k)
                .collect();
            for k in keys {
                stage.tile(k)?.dry(doc.canvas_ms);
                cursor = Some(k)
            }
        }
        let mut dirty = Regions::new();
        if let Some(v) = view {
            let resized = self.view != view;
            for (&k, t) in &stage.changed {
                let r = if resized {
                    difference(k, v, None, Some(t))
                } else {
                    difference(k, v, self.tiles.get(&k), Some(t))
                };
                if let Some(r) = r {
                    dirty.insert(k, r);
                }
            }
            if rebuild && !resized {
                for (&k, t) in &self.tiles {
                    if !stage.changed.contains_key(&k) {
                        if let Some(r) = difference(k, v, Some(t), None) {
                            dirty.insert(k, r);
                        }
                    }
                }
            }
        }
        let revision = if !dirty.is_empty() || view != self.view || self.layers != doc.layers {
            self.revision.checked_add(1).ok_or(CoreError::Conflict)?
        } else {
            self.revision
        };
        if view == self.view {
            for (&key, &rect) in pending {
                dirty
                    .entry(key)
                    .and_modify(|r| *r = r.union(rect))
                    .or_insert(rect);
            }
        }
        let patch_bytes: usize = dirty
            .values()
            .map(|r| r.width as usize * r.height as usize * 8 + 128)
            .sum();
        let output_bytes = patch_bytes.max(stage.count * PATCH_STORAGE);
        if external + stage.count * TILE_STORAGE + output_bytes + dirty.len() * REGION_STORAGE
            > CPU_LIMIT
        {
            return Err(CoreError::CapacityReached);
        }
        let mut changed = stage.changed;
        if rebuild {
            self.tiles = changed
        } else {
            self.tiles.append(&mut changed)
        }
        self.layers.clone_from(&doc.layers);
        self.view = view;
        self.bounds = bounds;
        self.revision = revision;
        self.cursor = cursor;
        if due || rebuild {
            self.last_dry = doc.canvas_ms
        }
        Ok(dirty)
    }
    /// Replay uses the completed work's view so seeking never moves the artwork.
    #[cfg(test)]
    pub fn replay(doc: &Drawing, order: &[Event], now: u32) -> Result<Self, CoreError> {
        let mut raster = Self::replay_view(doc);
        let external =
            doc.mark_count() * (size_of::<MarkF>() + size_of::<Event>()) + doc.strokes.len() * 128;
        raster.replay_marks(doc, order, now, external)?;
        Ok(raster)
    }
    pub fn replay_view(doc: &Drawing) -> Self {
        let bounds = doc.bounds();
        Self {
            view: bounds.and_then(view_for),
            bounds,
            layers: doc.layers.clone(),
            revision: 1,
            ..Self::default()
        }
    }
    fn stage_replay(
        &self,
        doc: &Drawing,
        order: &[Event],
        now: u32,
        external: usize,
    ) -> Result<Staging<'_>, CoreError> {
        if external + self.storage() > CPU_LIMIT {
            return Err(CoreError::CapacityReached);
        }
        let mut stage = Staging::new(&self.tiles, false, external, now);
        if let Some(view) = self.view {
            for e in order {
                let s = &doc.strokes[e.stroke];
                stage.stamp(view, *doc.layer(s.layer_id)?, s, &s.marks[e.mark])?;
            }
        }
        Ok(stage)
    }
    pub fn replay_marks(
        &mut self,
        doc: &Drawing,
        order: &[Event],
        now: u32,
        external: usize,
    ) -> Result<(), CoreError> {
        let changed = self.stage_replay(doc, order, now, external)?.changed;
        self.tiles.extend(changed);
        Ok(())
    }
    pub fn rewind_replay(&mut self) {
        self.tiles.clear();
    }
    /// Forward wall replay updates both planes at the requested canvas time.
    /// Only touched tiles and previously wet tiles can differ from the last frame.
    pub fn replay_step(
        &mut self,
        doc: &Drawing,
        events: &[Event],
        now: u32,
        external: usize,
    ) -> Result<Vec<DirtyPatchF>, CoreError> {
        let Some(view) = self.view else {
            return Ok(vec![]);
        };
        let mut stage = self.stage_replay(doc, events, now, external)?;
        for (&key, tile) in &self.tiles {
            if tile.wet {
                stage.tile(key)?.dry(now);
            }
        }
        let mut dirty = Regions::new();
        for (&key, tile) in &stage.changed {
            if let Some(r) = difference(key, view, self.tiles.get(&key), Some(tile)) {
                dirty.insert(key, r);
            }
        }
        let changed = stage.changed;
        self.tiles.extend(changed);
        Ok(self.patches(&dirty))
    }
    pub fn sample(
        &self,
        layer: LayerId,
        p: crate::math::Vec2,
        now: u32,
    ) -> Option<([u8; 4], [u8; 4])> {
        let v = self.view?;
        let x = ((p.x - v.left_u) / v.m_per_px).floor() as i32;
        let y = ((v.top_v - p.y) / v.m_per_px).floor() as i32;
        if x < 0 || y < 0 || x >= v.width as i32 || y >= v.height as i32 {
            return None;
        }
        let (x, y) = (x as u32, y as u32);
        let t = self.tiles.get(&(layer, y / SIDE, x / SIDE))?;
        let i = ((y % SIDE) * SIDE + x % SIDE) as usize;
        let color = raster::rgba8(t.color[i]);
        if color[3] == 0 {
            return None;
        }
        let mut surface = t.surface[i];
        surface[0] = spray_wetness(t.initial[i], t.painted[i], now);
        Some((color, surface))
    }
    pub fn wall_view(&self, frame: CanvasFrameF) -> Option<WallViewF> {
        self.view.map(|v| WallViewF {
            frame,
            min_u_m: v.left_u,
            min_v_m: v.top_v - v.height_m(),
            width_m: v.width_m(),
            height_m: v.height_m(),
            width_px: v.width,
            height_px: v.height,
        })
    }
    pub fn snapshot(
        &self,
        frame: CanvasFrameF,
        external: usize,
    ) -> Result<CanvasSurfaceF, CoreError> {
        if self.snapshot_storage() + external > CPU_LIMIT {
            return Err(CoreError::CapacityReached);
        }
        let patches = self.view.map_or_else(Vec::new, |v| {
            self.tiles
                .iter()
                .map(|(&k, t)| patch(k, Some(t), DirtyRect::whole(k, v), self.revision))
                .collect()
        });
        Ok(CanvasSurfaceF {
            revision: self.revision,
            view: self.wall_view(frame),
            layers: self.layers.clone(),
            patches,
        })
    }
    pub fn image(
        &self,
        frame: CanvasFrameF,
        external: usize,
    ) -> Result<Option<LiveCanvasImageF>, CoreError> {
        let Some(v) = self.view else { return Ok(None) };
        let size = v.width as usize * v.height as usize * 4;
        if external + self.tiles.len() * TILE_STORAGE + size > CPU_LIMIT {
            return Err(CoreError::CapacityReached);
        }
        let mut rgba = vec![0u8; size];
        for l in self.layers.iter().filter(|l| l.visible) {
            for (&k, t) in self.tiles.range((l.id, 0, 0)..=(l.id, u32::MAX, u32::MAX)) {
                let rect = DirtyRect::whole(k, v);
                for y in 0..rect.height {
                    for x in 0..rect.width {
                        let p = raster::rgba8(t.color[(y * SIDE + x) as usize]);
                        let a = u16::from(p[3]);
                        let i = (((rect.y + y) * v.width + rect.x + x) * 4) as usize;
                        for c in 0..4 {
                            rgba[i + c] = (u16::from(p[c])
                                + (u16::from(rgba[i + c]) * (255 - a) + 127) / 255)
                                as u8;
                        }
                    }
                }
            }
        }
        for p in rgba.as_chunks_mut::<4>().0 {
            let a = f32::from(p[3]);
            if a > 0. {
                for c in &mut p[..3] {
                    *c = (raster::linear_to_srgb(f32::from(*c) / a) * a).round() as u8
                }
            }
        }
        Ok(Some(LiveCanvasImageF {
            frame,
            width: v.width,
            height: v.height,
            rgba,
            min_u: v.left_u,
            min_v: v.top_v - v.height_m(),
            width_m: v.width_m(),
            height_m: v.height_m(),
            pixels_per_meter: 1. / v.m_per_px,
        }))
    }
}
#[cfg(kani)]
mod proofs {
    use super::*;
    #[kani::proof]
    fn union_of_clipped_rects_contains_both() {
        let (w, h) = (kani::any(), kani::any());
        let clipped = || {
            DirtyRect {
                x: kani::any(),
                y: kani::any(),
                width: kani::any(),
                height: kani::any(),
            }
            .clip(w, h)
        };
        if let (Some(a), Some(b)) = (clipped(), clipped()) {
            let u = a.union(b);
            assert_eq!(u.clip(w, h), Some(u));
            for r in [a, b] {
                assert!(u.x <= r.x && u.y <= r.y);
                assert!(u.x + u.width >= r.x + r.width && u.y + u.height >= r.y + r.height);
            }
        }
    }

    #[kani::proof]
    fn resident_and_staged_tiles_fit_both_budgets() {
        let (resident, staging, external) = (kani::any(), kani::any(), kani::any());
        if tile_fits(resident, staging, external) {
            assert!(resident <= MAX_TILES);
            assert!(resident * (TILE_STORAGE + PATCH_STORAGE) + external <= CPU_LIMIT);
            assert!(staging * TILE_STORAGE + external <= CPU_LIMIT);
        }
    }

    #[kani::proof]
    fn wet_tiles_rotate_without_repetition() {
        use std::ops::RangeBounds;
        let cursor: Option<u32> = kani::any();
        let key: u32 = kani::any();
        let mut order = drying_ranges(cursor);
        let first = order.next().unwrap().contains(&key);
        let wrapped = order.next().is_some_and(|range| range.contains(&key));
        assert!(order.next().is_none());
        assert_ne!(first, wrapped);
        assert_eq!(first, cursor.is_none_or(|last| key > last));
    }

    #[kani::proof]
    fn clipped_rect_stays_in_bounds() {
        let r = DirtyRect {
            x: kani::any(),
            y: kani::any(),
            width: kani::any(),
            height: kani::any(),
        };
        let (w, h) = (kani::any(), kani::any());
        if let Some(c) = r.clip(w, h) {
            assert!(c.width > 0 && c.height > 0 && c.x + c.width <= w && c.y + c.height <= h);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::Vec2;
    #[test]
    fn two_wet_tiles_publish_final_zero_and_quiesce() {
        let layer = Drawing::base_layer();
        let mut doc = Drawing {
            layers: vec![layer],
            ..Drawing::default()
        };
        let bounds = Bounds {
            min: Vec2::new(-1., 0.),
            max: Vec2::new(1., 0.),
        };
        let mut live = LiveRaster {
            view: view_for(bounds),
            bounds: Some(bounds),
            layers: doc.layers.clone(),
            ..LiveRaster::default()
        };
        for x in [0, 8] {
            let mut t = Tile::default();
            t.color[0] = [32, 16, 8, 32].map(|v| v * 257);
            t.surface[0] = [5, 0, 0, 0];
            t.initial[0] = 5;
            t.wet = true;
            live.tiles.insert((layer.id, 0, x), t);
        }
        let before = live
            .snapshot(crate::canvas::local_frame().into(), 0)
            .unwrap();
        doc.canvas_ms = 99;
        assert!(live.update(&doc, Update::Idle, 0).unwrap().is_empty());
        assert_eq!(
            before,
            live.snapshot(crate::canvas::local_frame().into(), 0)
                .unwrap()
        );
        doc.canvas_ms = 100;
        let dry = live.update(&doc, Update::Idle, 0).unwrap();
        assert_eq!(dry.len(), 2);
        for p in dry {
            assert_eq!((p.width, p.height), (1, 1));
            assert_eq!(p.color_rgba, [32, 16, 8, 32]);
            assert_eq!(p.surface_rgba, [0; 4]);
        }
        doc.canvas_ms = 200;
        assert!(live.update(&doc, Update::Idle, 0).unwrap().is_empty());
    }
    #[test]
    fn full_wall_rotates_wet_tiles_within_capacity() {
        let bounds = Bounds {
            min: Vec2::new(-3.89, -3.89),
            max: Vec2::new(3.89, 3.89),
        };
        let mut doc = Drawing {
            layers: vec![Drawing::base_layer()],
            ..Drawing::default()
        };
        let mut live = LiveRaster {
            view: view_for(bounds),
            bounds: Some(bounds),
            layers: doc.layers.clone(),
            ..LiveRaster::default()
        };
        assert_eq!(live.view.unwrap().width, 2048);
        let mut wet = Tile::default();
        wet.color.fill([8, 4, 2, 255].map(|v| v * 257));
        wet.initial.fill(255);
        wet.surface.fill([255, 0, 0, 0]);
        wet.wet = true;
        for y in 0..32 {
            for x in 0..32 {
                live.tiles.insert((LayerId::BASE, y, x), wet.clone());
            }
        }
        let mut seen = std::collections::BTreeSet::new();
        for i in 1..=8 {
            doc.canvas_ms = i * 100;
            let p = live.update(&doc, Update::Idle, 0).unwrap();
            assert_eq!(p.len(), 128);
            assert_eq!(
                p.iter()
                    .map(|p| p.color_rgba.len() + p.surface_rgba.len())
                    .sum::<usize>(),
                4 << 20
            );
            for tile in p {
                assert!(seen.insert((tile.x, tile.y)))
            }
        }
        assert_eq!(seen.len(), 1024);
        assert!(live
            .snapshot(crate::canvas::local_frame().into(), 0)
            .is_ok());
        assert_eq!(
            live.snapshot(crate::canvas::local_frame().into(), CPU_LIMIT),
            Err(CoreError::CapacityReached)
        );
        let revision = live.revision;
        let other = LayerF {
            id: LayerId::try_from(2).unwrap(),
            ..Drawing::base_layer()
        };
        doc.layers.push(other);
        doc.strokes.push(std::sync::Arc::new(StrokeF {
            layer_id: other.id,
            start_ms: 0,
            color: crate::palette::color(0),
            cap: SprayCapF::NYFat,
            marks: vec![MarkF {
                kind: MarkKindF::Dab,
                u_m: 0.,
                v_m: 0.,
                side_mm: 20,
                up_mm: 20,
                down_mm: 20,
                flow_bps: 10000,
                softness_bps: 0,
                offset_ms: 0,
            }],
        }));
        assert_eq!(
            live.update(&doc, Update::Append { stroke: 0, from: 0 }, 0),
            Err(CoreError::CapacityReached)
        );
        assert_eq!(live.revision, revision);
        assert_eq!(live.tiles.len(), 1024);
        assert_eq!(live.layers.len(), 1);
    }
}
