//! Serial engine boundary for real and virtual walls.
use crate::canvas::{local_frame, Drawing, MAX_LAYERS, MAX_MARKS, MAX_STROKES};
use crate::distance::{DistanceFilter, Tracking};
use crate::ffi::*;
use crate::live::{LiveRaster, Update};
use crate::math::{v3, PlaneFrame, Ray, Vec2, Vec3};
use crate::spray::{self, Batch, Cells, Nozzle, Painter};
use crate::wall::WallRegistry;
use crate::{palette, scene, serialize};
use std::sync::{Arc, Mutex, MutexGuard};

#[uniffi::export]
pub fn supported_brush_presets() -> Vec<BrushPresetF> {
    vec![
        BrushPresetF::Broad,
        BrushPresetF::FinePen,
        BrushPresetF::Marker,
        BrushPresetF::Soft,
    ]
}
#[uniffi::export]
pub fn supported_spray_caps() -> Vec<SprayCapF> {
    SprayCapF::ALL.to_vec()
}
#[uniffi::export]
pub fn supported_spray_colors() -> Vec<SprayColorValueF> {
    palette::values()
}

#[uniffi::export]
/// Number of drips from one stationary, full-flow sample on a fresh cell.
/// The distance indicator previews the same cell update that emits the marks.
pub fn preview_full_flow_drips(distance_mm: u32) -> u8 {
    spray::spray_drip_step(0, 10_000, distance_mm, 0).count
}

#[uniffi::export]
pub fn preview_flare_cone(cap: SprayCapF, distance_mm: u32, tilt_mdeg: i32) -> FlareConeF {
    let c = spray::spray_flare_cone(distance_mm, tilt_mdeg, cap as u8);
    FlareConeF {
        side_mm: c.side_mm,
        up_mm: c.up_mm,
        down_mm: c.down_mm,
    }
}

fn stroke_bytes(stroke: &StrokeF) -> usize {
    128 + stroke.marks.capacity() * size_of::<MarkF>()
}

fn drawing_buffers(d: &Drawing) -> usize {
    d.layers.capacity() * size_of::<LayerF>()
        + d.strokes.capacity() * size_of::<Arc<StrokeF>>()
        + d.title.capacity()
}

// Preflight vector growth as well as its eventual capacity. A rejected edit
// must leave enough headroom to resynchronize the previously committed wall.
fn reserve_one<T>(slots: &mut Vec<T>, available: usize) -> Result<(), CoreError> {
    if slots.len() < slots.capacity() {
        return Ok(());
    }
    let extra = slots.len().max(4).min(available / size_of::<T>());
    if extra == 0 {
        return Err(CoreError::CapacityReached);
    }
    slots
        .try_reserve_exact(extra)
        .map_err(|_| CoreError::CapacityReached)
}

// Stroke allocations belong to exactly one of the drawing, undo or redo.
// A layer-list edit only stores the previous list, regardless of stroke count.
enum StrokeChange {
    Keep,
    Remove(Option<LayerId>),
    Restore {
        layer: Option<LayerId>,
        removed: Vec<(usize, Arc<StrokeF>)>,
        bytes: usize,
        marks: usize,
    },
}
impl StrokeChange {
    fn apply(&self, d: &mut Drawing) -> Self {
        match self {
            Self::Keep => Self::Keep,
            Self::Remove(layer) => {
                let mut removed = Vec::new();
                let mut bytes = 0;
                let mut marks = 0;
                let mut index = 0;
                d.strokes.retain(|s| {
                    let keep = layer.is_some_and(|id| s.layer_id != id);
                    if !keep {
                        removed.push((index, Arc::clone(s)));
                        bytes += stroke_bytes(s);
                        marks += s.marks.len();
                    }
                    index += 1;
                    keep
                });
                Self::Restore {
                    layer: *layer,
                    removed,
                    bytes,
                    marks,
                }
            }
            Self::Restore { layer, removed, .. } => {
                let mut kept = std::mem::take(&mut d.strokes).into_iter();
                let count = kept.len() + removed.len();
                let mut restored = removed.iter().peekable();
                d.strokes = (0..count)
                    .map(|index| {
                        if restored.peek().is_some_and(|(i, _)| *i == index) {
                            Arc::clone(&restored.next().unwrap().1)
                        } else {
                            kept.next().expect("retained stroke")
                        }
                    })
                    .collect();
                Self::Remove(*layer)
            }
        }
    }
}

enum Edit {
    RemoveStroke,
    RestoreStroke(Arc<StrokeF>),
    Layout {
        layers: Vec<LayerF>,
        selected: Option<LayerId>,
        strokes: StrokeChange,
    },
}
impl Edit {
    fn stored_strokes(&self) -> (usize, usize) {
        match self {
            Self::RestoreStroke(s) => (stroke_bytes(s), s.marks.len()),
            Self::Layout {
                strokes: StrokeChange::Restore { bytes, marks, .. },
                ..
            } => (*bytes, *marks),
            _ => (0, 0),
        }
    }
    fn buffer_bytes(&self) -> usize {
        match self {
            Self::Layout {
                layers, strokes, ..
            } => {
                layers.capacity() * size_of::<LayerF>()
                    + match strokes {
                        StrokeChange::Restore { removed, .. } => {
                            removed.capacity() * size_of::<(usize, Arc<StrokeF>)>()
                        }
                        _ => 0,
                    }
            }
            _ => 0,
        }
    }
    fn bytes(&self) -> usize {
        self.buffer_bytes() + self.stored_strokes().0
    }
    fn apply(&self, d: &mut Drawing, selected: &mut Option<LayerId>) -> Self {
        match self {
            Self::RemoveStroke => Self::RestoreStroke(d.strokes.pop().expect("undo paint entry")),
            Self::RestoreStroke(stroke) => {
                d.strokes.push(stroke.clone());
                Self::RemoveStroke
            }
            Self::Layout {
                layers,
                selected: id,
                strokes,
            } => Self::Layout {
                layers: std::mem::replace(&mut d.layers, layers.clone()),
                selected: std::mem::replace(selected, *id),
                strokes: strokes.apply(d),
            },
        }
    }
}

#[derive(Default)]
struct History {
    entries: Vec<Edit>,
    bytes: usize,
}
impl History {
    fn push(&mut self, edit: Edit) {
        self.bytes += edit.bytes();
        self.entries.push(edit);
    }
    fn clear(&mut self) {
        self.entries.clear();
        self.bytes = 0;
    }
    fn memory(&self) -> usize {
        self.bytes + self.entries.capacity() * size_of::<Edit>()
    }
}
struct EngineState {
    registry: WallRegistry,
    distance: DistanceFilter,
    aimed: Option<u64>,
    locked: Option<u64>,
    frame: Option<PlaneFrame>,
    last_camera: Vec3,
    doc: Drawing,
    live: LiveRaster,
    undo: History,
    redo: History,
    stroke_bytes: usize,
    selected: Option<LayerId>,
    pending: crate::live::Regions,
    base_revision: u64,
    reset_surface: bool,
    painter: Option<Painter>,
    last_uv: Option<Vec2>,
    cells: Cells,
    marks: usize,
    seen: u64,
    cap: SprayCapF,
    preset: BrushPresetF,
    mode: SprayModeF,
    color: SprayColorF,
    custom_color: Option<ColorF>,
    last_sample: (u16, u16),
    shake: u16,
    impulse: u16,
    carry: u32,
    fraction_ms: f64,
    hiss: u16,
    lux: Option<u32>,
    sun: Option<i32>,
    frame_id: u64,
}
impl EngineState {
    fn local_frame(&self) -> CanvasFrameF {
        self.frame.unwrap_or_else(local_frame).into()
    }
    fn stop(&mut self) {
        self.painter = None;
        self.last_uv = None
    }
    fn interrupt(&mut self) {
        self.stop();
        self.hiss = 0;
        self.impulse = 0;
    }
    fn memory(&self) -> usize {
        drawing_buffers(&self.doc)
            + self.stroke_bytes
            + self.undo.memory()
            + self.redo.memory()
            + self.cells.len() * 80
            + self.pending.len() * crate::live::REGION_STORAGE
    }
    fn headroom(&self) -> usize {
        crate::live::CPU_LIMIT.saturating_sub(self.memory() + self.live.snapshot_storage())
    }
    fn rebuild(
        &mut self,
        d: Drawing,
        selected: Option<LayerId>,
        scratch: usize,
    ) -> Result<(), CoreError> {
        let memory = self.memory() + drawing_buffers(&d) + scratch;
        let remaining = crate::live::CPU_LIMIT
            .checked_sub(
                memory
                    + self.live.storage()
                    + d.strokes.len() * size_of::<crate::timelapse::Event>(),
            )
            .ok_or(CoreError::CapacityReached)?;
        let cells = spray::restore_cells(&d, remaining / 80)?;
        let view = self.live.view;
        self.pending = self.live.update_regions(
            &d,
            Update::Rebuild,
            memory + cells.len() * 80,
            &self.pending,
        )?;
        self.reset_surface |= self.live.view != view;
        self.cells = cells;
        self.doc = d;
        self.selected = selected;
        self.stop();
        Ok(())
    }
    fn edit(
        &mut self,
        apply: impl FnOnce(&mut Vec<LayerF>, &mut Option<LayerId>) -> Result<(), CoreError>,
        strokes: StrokeChange,
    ) -> Result<(), CoreError> {
        if self.locked.is_none() {
            return Err(CoreError::NoWallLocked);
        }
        let mut layers = self.doc.layers.clone();
        let mut selected = self.selected;
        apply(&mut layers, &mut selected)?;
        let edit = Edit::Layout {
            layers,
            selected,
            strokes,
        };
        let available = self.headroom();
        reserve_one(&mut self.undo.entries, available)?;
        let inverse = self.apply_edit(&edit)?;
        self.undo.push(inverse);
        self.redo.clear();
        Ok(())
    }
    fn apply_edit(&mut self, edit: &Edit) -> Result<Edit, CoreError> {
        if let Edit::Layout {
            layers,
            selected,
            strokes: StrokeChange::Keep,
        } = edit
        {
            let previous = std::mem::replace(&mut self.doc.layers, layers.clone());
            let memory = self.memory() + previous.capacity() * size_of::<LayerF>();
            match self
                .live
                .update_regions(&self.doc, Update::Layout, memory, &self.pending)
            {
                Ok(pending) => self.pending = pending,
                Err(e) => {
                    self.doc.layers = previous;
                    return Err(e);
                }
            }
            self.stop();
            return Ok(Edit::Layout {
                layers: previous,
                selected: std::mem::replace(&mut self.selected, *selected),
                strokes: StrokeChange::Keep,
            });
        }
        let mut d = self.doc.clone();
        let mut selected = self.selected;
        let inverse = edit.apply(&mut d, &mut selected);
        // Both drawings share the stroke allocations until the transaction commits.
        self.rebuild(d, selected, inverse.buffer_bytes())?;
        let (added_bytes, added_marks) = edit.stored_strokes();
        let (removed_bytes, removed_marks) = inverse.stored_strokes();
        self.stroke_bytes = self.stroke_bytes - removed_bytes + added_bytes;
        self.marks = self.marks - removed_marks + added_marks;
        Ok(inverse)
    }
    fn history_stacks(&mut self, forward: bool) -> (&mut History, &mut History) {
        if forward {
            (&mut self.redo, &mut self.undo)
        } else {
            (&mut self.undo, &mut self.redo)
        }
    }
    fn history(&mut self, forward: bool) -> Result<bool, CoreError> {
        let available = self.headroom();
        let (source, dest) = self.history_stacks(forward);
        if source.entries.is_empty() {
            return Ok(false);
        }
        reserve_one(&mut dest.entries, available)?;
        // Keep the entry charged to the source while validating the candidate.
        let edit = source.entries.pop().unwrap();
        let result = self.apply_edit(&edit);
        let (source, dest) = self.history_stacks(forward);
        match result {
            Ok(inverse) => {
                source.bytes -= edit.bytes();
                dest.push(inverse);
                Ok(true)
            }
            Err(e) => {
                source.entries.push(edit);
                Err(e)
            }
        }
    }
    fn id_in_history(&self, id: LayerId) -> bool {
        self.undo
            .entries
            .iter()
            .chain(&self.redo.entries)
            .any(|e| match e {
                Edit::Layout { layers, .. } => layers.iter().any(|l| l.id == id),
                Edit::RestoreStroke(s) => s.layer_id == id,
                Edit::RemoveStroke => false,
            })
    }
    fn lock(&mut self, id: u64) -> Option<u64> {
        let wall = self.registry.get(id)?;
        let frame = PlaneFrame::facing(wall.plane(), self.last_camera, Vec3::UP);
        if self.locked != Some(id) {
            self.frame = Some(frame);
            self.interrupt();
            self.distance.reset();
        }
        self.locked = Some(id);
        Some(id)
    }
}
#[derive(uniffi::Object)]
pub struct Engine {
    state: Mutex<EngineState>,
}
impl Engine {
    fn state(&self) -> MutexGuard<'_, EngineState> {
        self.state.lock().unwrap()
    }
}
#[uniffi::export]
impl Engine {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        let created_at_ms = std::time::UNIX_EPOCH
            .elapsed()
            .unwrap_or_default()
            .as_millis() as u64;
        Arc::new(Self {
            state: Mutex::new(EngineState {
                registry: WallRegistry::new(),
                distance: DistanceFilter::default(),
                aimed: None,
                locked: None,
                frame: None,
                last_camera: Vec3::ZERO,
                doc: Drawing {
                    layers: vec![Drawing::base_layer()],
                    created_at_ms,
                    ..Drawing::default()
                },
                live: LiveRaster::with_layers(vec![Drawing::base_layer()]),
                undo: History::default(),
                redo: History::default(),
                stroke_bytes: 0,
                selected: Some(LayerId::BASE),
                pending: Default::default(),
                base_revision: 0,
                reset_surface: false,
                painter: None,
                last_uv: None,
                cells: Cells::new(),
                marks: 0,
                seen: 0,
                cap: SprayCapF::NYFat,
                preset: BrushPresetF::Broad,
                mode: SprayModeF::Casual,
                color: SprayColorF::White,
                custom_color: None,
                last_sample: (0, 0),
                shake: 0,
                impulse: 0,
                carry: 0,
                fraction_ms: 0.,
                hiss: 0,
                lux: None,
                sun: None,
                frame_id: 0,
            }),
        })
    }
    pub fn tick(&self, input: FrameInputF) -> Result<FrameOutputF, CoreError> {
        self.state().tick(input)
    }
    pub fn lock_aimed(&self) -> Option<u64> {
        let mut s = self.state();
        let id = s.aimed?;
        s.lock(id)
    }
    pub fn lock_wall(&self, id: u64) -> Option<u64> {
        self.state().lock(id)
    }
    pub fn unlock(&self) {
        let mut s = self.state();
        s.interrupt();
        s.locked = None;
        s.distance.reset()
    }
    pub fn stop_sensory(&self) {
        self.state().interrupt()
    }
    pub fn set_mode(&self, mode: SprayModeF) {
        let mut s = self.state();
        s.stop();
        s.mode = mode
    }
    pub fn mode(&self) -> SprayModeF {
        self.state().mode
    }
    pub fn set_color(&self, color: SprayColorF) {
        let mut s = self.state();
        s.stop();
        s.custom_color = None;
        s.color = color
    }
    pub fn set_spray_color_rgb(&self, color: ColorF) -> Result<(), CoreError> {
        if color.a != 255 {
            return Err(CoreError::InvalidInput);
        }
        let mut s = self.state();
        s.stop();
        s.custom_color = Some(color);
        Ok(())
    }
    pub fn selected_layer(&self) -> Option<LayerId> {
        self.state().selected
    }
    pub fn color(&self) -> SprayColorF {
        self.state().color
    }
    pub fn set_preset(&self, preset: BrushPresetF) {
        let mut s = self.state();
        s.stop();
        s.preset = preset;
        s.cap = match preset {
            BrushPresetF::Broad => SprayCapF::NYFat,
            BrushPresetF::FinePen => SprayCapF::Needle,
            BrushPresetF::Marker => SprayCapF::Calligraphy,
            BrushPresetF::Soft => SprayCapF::AstroFat,
        };
    }
    pub fn preset(&self) -> BrushPresetF {
        self.state().preset
    }
    pub fn set_cap(&self, cap: SprayCapF) {
        let mut s = self.state();
        s.stop();
        s.cap = cap
    }
    pub fn cap(&self) -> SprayCapF {
        self.state().cap
    }
    pub fn shake(&self) {
        self.shake_with_impulse(3400)
    }
    pub fn shake_with_impulse(&self, impulse_bps: u16) {
        let mut s = self.state();
        s.impulse = s.impulse.saturating_add(impulse_bps).min(10000)
    }
    pub fn shake_level(&self) -> f32 {
        f32::from(self.state().shake) / 10000.
    }
    pub fn undo(&self) -> Result<bool, CoreError> {
        self.state().history(false)
    }
    pub fn redo(&self) -> Result<bool, CoreError> {
        self.state().history(true)
    }
    pub fn clear(&self) -> Result<(), CoreError> {
        let mut s = self.state();
        if s.doc.strokes.is_empty() {
            return Ok(());
        }
        s.edit(|_, _| Ok(()), StrokeChange::Remove(None))
    }
    pub fn can_undo(&self) -> bool {
        !self.state().undo.entries.is_empty()
    }
    pub fn can_redo(&self) -> bool {
        !self.state().redo.entries.is_empty()
    }
    pub fn wall_count(&self) -> u32 {
        self.state().registry.len() as u32
    }
    pub fn layers(&self) -> Vec<LayerF> {
        self.state().doc.layers.clone()
    }
    pub fn add_layer(&self, role: RoleF, finish: FinishF) -> Result<LayerId, CoreError> {
        let mut s = self.state();
        if s.doc.layers.len() >= MAX_LAYERS {
            return Err(CoreError::CapacityReached);
        }
        let id = (1..=255)
            .filter_map(|v| LayerId::try_from(v).ok())
            .find(|&id| s.doc.layer(id).is_err() && !s.id_in_history(id))
            .ok_or(CoreError::CapacityReached)?;
        s.edit(
            |d, selected| {
                d.push(LayerF {
                    id,
                    role,
                    finish,
                    visible: true,
                });
                *selected = Some(id);
                Ok(())
            },
            StrokeChange::Keep,
        )?;
        Ok(id)
    }
    pub fn select_layer(&self, id: LayerId) -> Result<(), CoreError> {
        let mut s = self.state();
        s.doc.layer(id)?;
        s.stop();
        s.selected = Some(id);
        Ok(())
    }
    pub fn remove_layer(&self, id: LayerId) -> Result<(), CoreError> {
        self.state().edit(
            |d, selected| {
                if !d.iter().any(|l| l.id == id) {
                    return Err(CoreError::InvalidInput);
                }
                d.retain(|l| l.id != id);
                if *selected == Some(id) {
                    *selected = d.last().map(|l| l.id)
                }
                Ok(())
            },
            StrokeChange::Remove(Some(id)),
        )
    }
    pub fn move_layer(&self, id: LayerId, index: u8) -> Result<(), CoreError> {
        self.state().edit(
            |d, _| {
                let i = d
                    .iter()
                    .position(|l| l.id == id)
                    .ok_or(CoreError::InvalidInput)?;
                if index as usize >= d.len() {
                    return Err(CoreError::InvalidInput);
                }
                let l = d.remove(i);
                d.insert(index as usize, l);
                Ok(())
            },
            StrokeChange::Keep,
        )
    }
    pub fn set_layer_visible(&self, id: LayerId, visible: bool) -> Result<(), CoreError> {
        self.state().edit(
            |d, _| {
                d.iter_mut()
                    .find(|l| l.id == id)
                    .ok_or(CoreError::InvalidInput)?
                    .visible = visible;
                Ok(())
            },
            StrokeChange::Keep,
        )
    }
    pub fn full_patches(&self) -> Result<CanvasSurfaceF, CoreError> {
        let s = self.state();
        s.live.snapshot(s.local_frame(), s.memory())
    }
    pub fn render_live_canvas(&self) -> Result<Option<LiveCanvasImageF>, CoreError> {
        let mut s = self.state();
        let image = s.live.image(s.local_frame(), s.memory())?;
        s.seen = s.live.revision;
        Ok(image)
    }
    pub fn canvas_snapshot(&self) -> CanvasSnapshotF {
        let s = self.state();
        CanvasSnapshotF {
            frame: s.frame.map(Into::into),
            strokes: s.doc.strokes.iter().map(|s| s.as_ref().clone()).collect(),
            dab_count: s
                .doc
                .strokes
                .iter()
                .flat_map(|s| &s.marks)
                .filter(|m| m.kind == MarkKindF::Dab)
                .count() as u32,
        }
    }
    pub fn set_title(&self, title: String) -> Result<(), CoreError> {
        if !serialize::valid_title(&title) {
            return Err(CoreError::InvalidInput);
        }
        self.state().doc.title = title;
        Ok(())
    }
    pub fn serialize_canvas(&self) -> Result<Vec<u8>, CoreError> {
        let s = self.state();
        if s.locked.is_none() {
            return Err(CoreError::NoWallLocked);
        }
        serialize::encode(&s.doc)
    }
    pub fn load_canvas(&self, bytes: Vec<u8>) -> Result<(), CoreError> {
        let doc = serialize::decode(&bytes)?;
        let selected = doc.layers.first().map(|l| l.id);
        let mut s = self.state();
        let bytes = doc.strokes.iter().map(|s| stroke_bytes(s)).sum();
        let marks = doc.mark_count();
        s.rebuild(doc, selected, bytes)?;
        s.stroke_bytes = bytes;
        s.marks = marks;
        s.undo.clear();
        s.redo.clear();
        s.fraction_ms = 0.;
        s.carry = 0;
        s.interrupt();
        Ok(())
    }
}
impl EngineState {
    fn tick(&mut self, input: FrameInputF) -> Result<FrameOutputF, CoreError> {
        let id = self.frame_id.checked_add(1).ok_or(CoreError::Conflict)?;
        let camera = v3(input.camera_position);
        let origin = v3(input.ray_origin);
        let direction = v3(input.ray_dir);
        if !input.dt_seconds.is_finite()
            || input.dt_seconds < 0.
            || !camera.is_finite()
            || !origin.is_finite()
            || !direction.is_finite()
            || input.plane_upserts.iter().any(|o| {
                !v3(o.center).is_finite()
                    || !v3(o.normal).is_finite()
                    || !v3(o.axis_u).is_finite()
                    || !o.half_extent_u.is_finite()
                    || !o.half_extent_v.is_finite()
            })
            || input
                .lidar_center_depth_m
                .is_some_and(|d| !d.is_finite() || d < 0.)
        {
            self.interrupt();
            return Err(CoreError::InvalidInput);
        }
        if input.spraying && self.locked.is_some() && !self.doc.layers.is_empty() {
            let layer = self.doc.layer(input.layer_id)?;
            if self.selected != Some(layer.id) {
                return Err(CoreError::InvalidInput);
            }
        }
        for o in &input.plane_upserts {
            self.registry.upsert(o)
        }
        for &r in &input.plane_removals {
            self.registry.remove(r);
            if self.locked == Some(r) {
                self.locked = None;
                self.interrupt();
                self.distance.reset()
            }
        }
        let ray = Ray {
            origin,
            dir: direction.normalized(),
        };
        let aim = self.registry.aim(ray);
        self.aimed = aim.map(|h| h.wall_id);
        let hit = match self.locked {
            Some(id) => self.registry.hit_wall(id, ray),
            None => aim,
        };
        let tracking = match input.tracking {
            TrackingStateF::Normal => Tracking::Normal,
            TrackingStateF::Limited => Tracking::Limited,
            TrackingStateF::NotAvailable => Tracking::NotAvailable,
        };
        let estimate = self
            .distance
            .update(hit.map(|h| h.t), input.lidar_center_depth_m, tracking);
        let uv = hit
            .zip(self.frame)
            .filter(|_| self.locked.is_some() && input.tracking == TrackingStateF::Normal)
            .map(|(h, f)| f.to_local(ray.at(h.t)))
            .filter(|p| p.x.abs() <= 1000. && p.y.abs() <= 1000.);
        let delta = f64::from(input.dt_seconds.min(0.1)) * 1000. + self.fraction_ms;
        let elapsed = delta.round() as u32;
        let now = self.doc.canvas_ms.saturating_add(elapsed);
        let dt = now - self.doc.canvas_ms;
        let even = dt + self.carry;
        let shake = spray::spray_agitation(self.shake, self.impulse, even / 2 * 2);
        let assisted = self.mode == SprayModeF::Casual;
        let layer = self.doc.layers.iter().find(|l| l.id == input.layer_id);
        let wants = input.spraying
            && input.pressure_bps > 0
            && layer.is_some_and(|l| Some(l.id) == self.selected && l.finish == input.finish);
        let mut next = None;
        let mut batch = Batch::default();
        let mut first = false;
        if let (Some(p), Some(dist)) = (uv.filter(|_| wants), estimate.distance) {
            let current = self.painter.filter(|_| self.cap == input.cap);
            let pressed = current.is_none();
            let speed = if !pressed && dt > 0 {
                self.last_uv.map_or(0, |prev| {
                    ((p - prev).len() * 1e6 / dt as f32).round() as u32
                })
            } else {
                0
            };
            let n = Nozzle {
                distance_mm: (dist * 1000.).round() as u32,
                tilt_mdeg: input.tilt_mdeg,
                speed_mm_s: speed,
                pressure: input.pressure_bps,
                shake,
                cap: input.cap,
                assisted,
                layer: input.layer_id,
            };
            let mut painter =
                current.unwrap_or_else(|| Painter::begin(self.doc.strokes.len() as u32, p, now));
            first = !painter.deposited;
            batch = painter.advance(p, n, now, pressed, &self.cells);
            painter.deposited |= !batch.marks.is_empty();
            next = Some(painter)
        }
        let old_clock = self.doc.canvas_ms;
        self.doc.canvas_ms = now;
        let prior_view = self.live.view;
        let published = self.paint(&input, &batch, first, next.map_or(now, |p| p.start_ms));
        let regions = match published {
            Ok(p) => p,
            Err(e) => {
                self.doc.canvas_ms = old_clock;
                return Err(e);
            }
        };
        self.reset_surface |= prior_view != self.live.view;
        let patches = self.live.patches(&regions);
        self.pending.clear();
        let base_revision = std::mem::replace(&mut self.base_revision, self.live.revision);
        let reset_surface = std::mem::take(&mut self.reset_surface);
        if next.is_some() && batch.gain == 0 && dt < 16 {
            (batch.flow, batch.gain) = self.last_sample;
        }
        self.last_sample = (batch.flow, batch.gain);
        self.marks += batch.marks.len();
        self.cells.extend(batch.cells);
        self.painter = next;
        self.cap = input.cap;
        self.last_uv = uv;
        self.last_camera = camera;
        self.frame_id = id;
        self.fraction_ms = delta - f64::from(elapsed);
        self.carry = even % 2;
        self.shake = shake;
        let impulse = std::mem::take(&mut self.impulse);
        if input.tracking != TrackingStateF::Normal {
            self.hiss = 0
        }
        let a = spray::spray_sensory(
            batch.flow,
            batch.gain,
            impulse,
            input.cap as u8,
            assisted,
            self.hiss,
            dt,
        );
        self.hiss = a.hiss_bps;
        let audio = AudioSensoryF {
            frame_id: id,
            canvas_ms: now,
            rattle_bps: a.rattle_bps,
            hiss_bps: a.hiss_bps,
            pitch_hz: a.pitch_hz,
            haptic_bps: a.haptic_bps,
        };
        let lux = input.ambient_lux.or(self.lux).unwrap_or(500);
        let sun = input
            .sun_elevation_mdeg
            .or_else(|| {
                if input.ambient_lux.is_none() {
                    self.sun
                } else {
                    None
                }
            })
            .unwrap_or_else(|| 6000 - ((10000 - lux.min(1000) * 10) * 12000 / 10000) as i32);
        self.lux = Some(lux);
        self.sun = Some(sun);
        let flow = f32::from(batch.flow) / 10000.;
        Ok(FrameOutputF {
            frame_id: id,
            canvas_ms: now,
            base_revision,
            reset_surface,
            selected_layer_id: self.selected,
            material: input.material,
            flare_cone: estimate.distance.map(|d| {
                preview_flare_cone(input.cap, (d * 1000.).round() as u32, input.tilt_mdeg)
            }),
            revision: self.live.revision,
            patches,
            view: self.live.wall_view(self.local_frame()),
            layers: self.doc.layers.clone(),
            audio,
            lighting: scene::compute_lighting_state(lux, sun),
            aimed_wall_id: self.aimed,
            locked_wall_id: self.locked,
            distance_m: estimate.distance,
            distance_reliability: estimate.reliability,
            distance_lidar_fused: estimate.fused_lidar,
            spray_uv: uv.map(Into::into),
            dabs_added: batch.dabs,
            stroke_active: self.painter.is_some(),
            canvas_dirty: self.seen != self.live.revision,
            spray: SprayStateF {
                spraying: batch.flow > 0,
                mode: self.mode,
                flow,
                density: flow,
                shake_level: f32::from(shake) / 10000.,
            },
        })
    }
    fn paint(
        &mut self,
        input: &FrameInputF,
        b: &Batch,
        first: bool,
        start_ms: u32,
    ) -> Result<crate::live::Regions, CoreError> {
        let count = b.marks.len();
        if count == 0 {
            return self
                .live
                .update_regions(&self.doc, Update::Idle, self.memory(), &self.pending);
        }
        if (first && self.doc.strokes.len() >= MAX_STROKES) || count > MAX_MARKS - self.marks {
            return Err(CoreError::CapacityReached);
        }
        // The incoming batch, both mark buffers during growth, and the rollback
        // state all coexist with the tiles. Budget the peak before allocating.
        let scratch = b.cells.len() * 160 + b.marks.capacity() * size_of::<MarkF>();
        let (from, capacity) = if first {
            (0, 0)
        } else {
            let stroke = self.doc.strokes.last().ok_or(CoreError::Conflict)?;
            if Arc::strong_count(stroke) != 1 {
                return Err(CoreError::Conflict);
            }
            (stroke.marks.len(), stroke.marks.capacity())
        };
        let needed = from + count;
        let available =
            crate::live::CPU_LIMIT.saturating_sub(self.memory() + self.live.storage() + scratch);
        let replacement = if needed > capacity {
            let limit = available / size_of::<MarkF>();
            if needed > limit {
                return Err(CoreError::CapacityReached);
            }
            let requested = needed.max(capacity.saturating_mul(2).min(MAX_MARKS).min(limit));
            let mut marks = Vec::new();
            marks
                .try_reserve_exact(requested)
                .map_err(|_| CoreError::CapacityReached)?;
            if !first {
                marks.extend_from_slice(&self.doc.strokes.last().ok_or(CoreError::Conflict)?.marks);
            }
            Some(marks)
        } else {
            None
        };
        if first {
            let available = self.headroom();
            reserve_one(&mut self.doc.strokes, available)?;
            let available = self.headroom();
            reserve_one(&mut self.undo.entries, available)?;
            let color = self
                .custom_color
                .unwrap_or_else(|| palette::color(palette::index_of(self.color)));
            self.doc.strokes.push(Arc::new(StrokeF {
                start_ms,
                layer_id: input.layer_id,
                cap: input.cap,
                color,
                marks: vec![],
            }))
        }
        let index = self.doc.strokes.len() - 1;
        let s = Arc::get_mut(&mut self.doc.strokes[index]).ok_or(CoreError::Conflict)?;
        let saved = replacement.map(|marks| std::mem::replace(&mut s.marks, marks));
        s.marks.extend_from_slice(&b.marks);
        let rollback_bytes = saved
            .as_ref()
            .map_or(0, |old| old.capacity() * size_of::<MarkF>());
        let growth =
            usize::from(first) * 128 + (s.marks.capacity() - capacity) * size_of::<MarkF>();
        match self.live.update_regions(
            &self.doc,
            Update::Append {
                stroke: index,
                from,
            },
            self.memory() + growth + scratch + rollback_bytes,
            &self.pending,
        ) {
            Ok(patches) => {
                self.stroke_bytes += growth;
                if first {
                    self.undo.push(Edit::RemoveStroke);
                    self.redo.clear()
                }
                Ok(patches)
            }
            Err(e) => {
                if first {
                    self.doc.strokes.pop();
                } else {
                    let stroke =
                        Arc::get_mut(&mut self.doc.strokes[index]).ok_or(CoreError::Conflict)?;
                    if let Some(original) = saved {
                        stroke.marks = original;
                    } else {
                        stroke.marks.truncate(from);
                    }
                }
                Err(e)
            }
        }
    }
}
