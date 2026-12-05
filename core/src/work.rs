//! `SavedWork`: read-only view of a saved GFXC work for the works detail
//! screen — scene simulation and timelapse replay, rendered to RGBA images
//! the shell only has to display.

use std::sync::{Arc, Mutex};

use crate::canvas::{local_frame, Drawing};
use crate::export::{Plan, TimelapseExport, TimelapseExportPlanF, TimelapseExportRequestF};
use crate::ffi::{ColorF, CoreError};
use crate::ffi::{MarkKindF, WallReplayFrameF, WorkId};
use crate::live::LiveRaster;
use crate::raster::View;
use crate::scene::{self, Bounds, Framing, Lighting, Material, Scene, WallColor};
use crate::serialize;
use crate::timelapse::Timeline;

/// Largest image side the core renders, pixels.
const MAX_IMAGE_SIDE: u32 = 2048;

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SceneLightingF {
    Day,
    Dusk,
    Night,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum WallMaterialF {
    Concrete,
    MetalShutter,
    Brick,
}

/// Wall recolor (stable identifier; display labels live in the shell).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum WallColorF {
    White,
    Gray,
    Black,
    Beige,
    Navy,
    Mint,
}

/// A supported wall recolor and the paint color it applies.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct WallColorValueF {
    pub id: WallColorF,
    pub rgba: ColorF,
}

/// One simulated situation.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct SceneConfigF {
    pub lighting: SceneLightingF,
    pub material: WallMaterialF,
    /// Wall recolor; `None` keeps the material's own color.
    pub wall_color: Option<WallColorF>,
}

/// Virtual camera framing.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Enum)]
pub enum FramingF {
    /// Fit the whole work with a margin.
    FitWork,
    /// Head-on from this many meters (clamped to the supported range).
    ViewingDistance { meters: f32 },
}

/// Supported head-on viewing distances and the camera they simulate.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct ViewingRangeF {
    pub min_distance_m: f32,
    pub max_distance_m: f32,
    pub default_distance_m: f32,
    /// Horizontal field of view the distance framing simulates.
    pub camera_hfov_deg: f32,
}

/// An opaque RGBA8 image, row-major from the top-left.
#[derive(Clone, Debug, uniffi::Record)]
pub struct RasterImageF {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
    /// Wall area the image covers, meters.
    pub view_width_m: f32,
    pub view_height_m: f32,
}

#[derive(Clone, Copy, Debug, uniffi::Record)]
pub struct SavedWorkInfoF {
    pub created_unix_time: u64,
    pub stroke_count: u32,
    pub dab_count: u32,
    pub drip_count: u32,
    /// Painted area, meters (0 when empty).
    pub width_m: f32,
    pub height_m: f32,
    pub timelapse_duration_ms: u32,
    /// Timelapse uses recorded timing. False = synthesized from order.
    pub has_recorded_timing: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct TimelapseProgressF {
    pub completed_strokes: u32,
    pub active_stroke: Option<u32>,
    pub visible_dabs: u32,
    pub visible_drips: u32,
    /// 0..1 of the replay duration.
    pub fraction: f32,
}

impl From<SceneConfigF> for Scene {
    fn from(c: SceneConfigF) -> Self {
        Scene {
            lighting: match c.lighting {
                SceneLightingF::Day => Lighting::Day,
                SceneLightingF::Dusk => Lighting::Dusk,
                SceneLightingF::Night => Lighting::Night,
            },
            material: match c.material {
                WallMaterialF::Concrete => Material::Concrete,
                WallMaterialF::MetalShutter => Material::MetalShutter,
                WallMaterialF::Brick => Material::Brick,
            },
            wall_color: c.wall_color.map(WallColor::from),
        }
    }
}

impl From<WallColorF> for WallColor {
    fn from(c: WallColorF) -> Self {
        match c {
            WallColorF::White => WallColor::White,
            WallColorF::Gray => WallColor::Gray,
            WallColorF::Black => WallColor::Black,
            WallColorF::Beige => WallColor::Beige,
            WallColorF::Navy => WallColor::Navy,
            WallColorF::Mint => WallColor::Mint,
        }
    }
}

impl From<WallColor> for WallColorF {
    fn from(c: WallColor) -> Self {
        match c {
            WallColor::White => WallColorF::White,
            WallColor::Gray => WallColorF::Gray,
            WallColor::Black => WallColorF::Black,
            WallColor::Beige => WallColorF::Beige,
            WallColor::Navy => WallColorF::Navy,
            WallColor::Mint => WallColorF::Mint,
        }
    }
}

impl From<FramingF> for Framing {
    fn from(f: FramingF) -> Self {
        match f {
            FramingF::FitWork => Framing::FitWork,
            FramingF::ViewingDistance { meters } => Framing::Distance(meters),
        }
    }
}

/// Supported scene lightings.
#[uniffi::export]
pub fn supported_scene_lightings() -> Vec<SceneLightingF> {
    scene::LIGHTINGS
        .iter()
        .map(|l| match l {
            Lighting::Day => SceneLightingF::Day,
            Lighting::Dusk => SceneLightingF::Dusk,
            Lighting::Night => SceneLightingF::Night,
        })
        .collect()
}

/// Supported wall materials.
#[uniffi::export]
pub fn supported_wall_materials() -> Vec<WallMaterialF> {
    scene::MATERIALS
        .iter()
        .map(|m| match m {
            Material::Concrete => WallMaterialF::Concrete,
            Material::MetalShutter => WallMaterialF::MetalShutter,
            Material::Brick => WallMaterialF::Brick,
        })
        .collect()
}

/// Supported wall recolors and their colors. Keeping the material's own
/// color is `SceneConfigF::wall_color == None`, not an entry here.
#[uniffi::export]
pub fn supported_wall_colors() -> Vec<WallColorValueF> {
    scene::WALL_COLORS
        .iter()
        .map(|&c| WallColorValueF {
            id: c.into(),
            rgba: c.rgba(),
        })
        .collect()
}

/// Supported `FramingF::ViewingDistance` range.
#[uniffi::export]
pub fn scene_viewing_range() -> ViewingRangeF {
    ViewingRangeF {
        min_distance_m: scene::MIN_VIEW_DISTANCE_M,
        max_distance_m: scene::MAX_VIEW_DISTANCE_M,
        default_distance_m: scene::DEFAULT_VIEW_DISTANCE_M,
        camera_hfov_deg: scene::CAMERA_HFOV_DEG,
    }
}

/// Incremental timelapse paint layer: replaying forward only stamps the
/// newly revealed marks.
pub(crate) struct ReplayCache {
    raster: LiveRaster,
    marks_drawn: usize,
}
#[derive(uniffi::Object)]
pub struct SavedWork {
    doc: Drawing,
    timeline: Timeline,
    bounds: Option<Bounds>,
}
impl SavedWork {
    fn view(&self, framing: Framing, width: u32, height: u32) -> View {
        let w = width.clamp(1, MAX_IMAGE_SIDE);
        let h = height.clamp(1, MAX_IMAGE_SIDE);
        scene::view_for(self.bounds, framing, w, h)
    }

    fn memory(&self) -> usize {
        self.doc
            .strokes
            .iter()
            .map(|s| s.marks.capacity() * size_of::<crate::ffi::MarkF>() + 128)
            .sum::<usize>()
            + self.doc.strokes.capacity() * size_of::<Arc<crate::ffi::StrokeF>>()
            + self.timeline.memory()
            + self.doc.layers.capacity() * size_of::<crate::ffi::LayerF>()
            + self.doc.title.capacity()
    }
    /// Video export framing: the whole work, so the picture does not move
    /// while it grows.
    pub(crate) fn fit_view(&self, width: u32, height: u32) -> View {
        self.view(Framing::FitWork, width, height)
    }

    /// The replay at `t_ms` in `view`, reusing `cache` when moving forward.
    pub(crate) fn render_replay(
        &self,
        cache: &mut Option<ReplayCache>,
        view: View,
        t_ms: u32,
        scene: Scene,
    ) -> Result<RasterImageF, CoreError> {
        let n = self.timeline.count(t_ms);
        let clock = if n == self.timeline.marks.len() {
            self.doc.canvas_ms
        } else {
            self.timeline.marks[n - 1]
                .time
                .saturating_add(t_ms.saturating_sub(self.timeline.display_time(n - 1)))
        };
        if cache.as_ref().is_some_and(|c| c.marks_drawn > n) {
            *cache = None
        }
        let c = cache.get_or_insert_with(|| ReplayCache {
            raster: LiveRaster::replay_view(&self.doc),
            marks_drawn: 0,
        });
        // RGBA output plus the preview's nine blur rows, wall samples and row scratch.
        let output = view.width as usize * (view.height as usize * 4 + 384);
        c.raster.replay_marks(
            &self.doc,
            &self.timeline.marks[c.marks_drawn..n],
            clock,
            self.memory() + output,
        )?;
        c.marks_drawn = n;
        let raster = &c.raster;
        Ok(RasterImageF {
            width: view.width,
            height: view.height,
            rgba: scene::compose(raster, view, scene, self.bounds, clock),
            view_width_m: view.width_m(),
            view_height_m: view.height_m(),
        })
    }
}
#[uniffi::export]
impl SavedWork {
    #[uniffi::constructor]
    pub fn new(bytes: Vec<u8>) -> Result<Arc<Self>, CoreError> {
        let doc = serialize::decode(&bytes)?;
        let timeline = Timeline::build(&doc);
        let bounds = doc.bounds();
        Ok(Arc::new(Self {
            doc,
            timeline,
            bounds,
        }))
    }
    pub fn info(&self) -> SavedWorkInfoF {
        let count = |kind| {
            self.doc
                .strokes
                .iter()
                .flat_map(|s| &s.marks)
                .filter(|m| m.kind == kind)
                .count() as u32
        };
        SavedWorkInfoF {
            created_unix_time: self.doc.created_at_ms / 1000,
            stroke_count: self.doc.strokes.len() as u32,
            dab_count: count(MarkKindF::Dab),
            drip_count: count(MarkKindF::Drip),
            width_m: self.bounds.map_or(0., |b| b.width()),
            height_m: self.bounds.map_or(0., |b| b.height()),
            timelapse_duration_ms: self.timeline.duration_ms,
            has_recorded_timing: true,
        }
    }
    pub fn render_scene(
        &self,
        scene: SceneConfigF,
        framing: FramingF,
        width: u32,
        height: u32,
    ) -> Result<RasterImageF, CoreError> {
        if matches!(framing,FramingF::ViewingDistance{meters} if !meters.is_finite()) {
            return Err(CoreError::InvalidInput);
        }
        self.render_replay(
            &mut None,
            self.view(framing.into(), width, height),
            self.timeline.duration_ms,
            scene.into(),
        )
    }
    pub fn wall_replay_frame(
        &self,
        work_id: WorkId,
        t_ms: u32,
    ) -> Result<WallReplayFrameF, CoreError> {
        let duration_ms = self.doc.canvas_ms;
        let t_ms = t_ms.min(duration_ms);
        let n = self.timeline.marks.partition_point(|e| e.time <= t_ms);
        let mut raster = LiveRaster::replay_view(&self.doc);
        raster.replay_marks(&self.doc, &self.timeline.marks[..n], t_ms, self.memory())?;
        let surface = raster.snapshot(local_frame().into(), self.memory())?;
        Ok(WallReplayFrameF {
            work_id,
            t_ms,
            duration_ms,
            canvas_ms: t_ms,
            view: surface.view,
            layers: surface.layers,
            patches: surface.patches,
            reset_surface: true,
            complete: t_ms == duration_ms,
        })
    }
    pub fn wall_replay_player(self: Arc<Self>, work_id: WorkId) -> Arc<WallReplayPlayer> {
        let state = WallReplayState {
            raster: LiveRaster::replay_view(&self.doc),
            time: None,
            drawn: 0,
        };
        Arc::new(WallReplayPlayer {
            work_id,
            memory: self.memory(),
            work: self,
            state: Mutex::new(state),
        })
    }
    pub fn timelapse_progress(&self, t_ms: u32) -> TimelapseProgressF {
        self.timeline.progress(t_ms)
    }
    pub fn replay(self: Arc<Self>) -> Arc<TimelapseReplay> {
        Arc::new(TimelapseReplay {
            work: self,
            cache: Mutex::new(None),
        })
    }

    /// What exporting the timelapse as a video would produce (frame count,
    /// length, size, speed-up for long works) — for the UI before exporting.
    pub fn timelapse_export_plan(&self, request: TimelapseExportRequestF) -> TimelapseExportPlanF {
        Plan::new(self.timeline.duration_ms, &request).to_ffi()
    }

    /// An export job rendering the timelapse video frames in `scene`.
    pub fn timelapse_export(
        self: Arc<Self>,
        request: TimelapseExportRequestF,
        scene: SceneConfigF,
    ) -> Arc<TimelapseExport> {
        let plan = Plan::new(self.timeline.duration_ms, &request);
        Arc::new(TimelapseExport::new(self, plan, scene.into()))
    }
}

struct WallReplayState {
    raster: LiveRaster,
    time: Option<u32>,
    drawn: usize,
}

#[derive(uniffi::Object)]
pub struct WallReplayPlayer {
    work_id: WorkId,
    work: Arc<SavedWork>,
    memory: usize,
    state: Mutex<WallReplayState>,
}

fn replay_position(
    events: &[crate::timelapse::Event],
    requested: u32,
    duration: u32,
) -> (u32, usize) {
    let time = requested.min(duration);
    (time, events.partition_point(|e| e.time <= time))
}

#[cfg(kani)]
#[kani::proof]
fn seeks_clamp_and_partition_ordered_marks() {
    let times: [u32; 3] = kani::any();
    kani::assume(times[0] <= times[1] && times[1] <= times[2]);
    let events = times.map(|time| crate::timelapse::Event {
        time,
        stroke: 0,
        mark: 0,
    });
    let (requested, duration): (u32, u32) = (kani::any(), kani::any());
    let (time, end) = replay_position(&events, requested, duration);
    assert_eq!(
        time,
        if requested > duration {
            duration
        } else {
            requested
        }
    );
    assert_eq!(end, times.iter().filter(|&&t| t <= time).count());
}

#[uniffi::export]
impl WallReplayPlayer {
    pub fn advance_to(&self, time_ms: u32) -> Result<WallReplayFrameF, CoreError> {
        let mut state = self.state.lock().unwrap();
        let doc = &self.work.doc;
        let duration_ms = doc.canvas_ms;
        let events = &self.work.timeline.marks;
        let (t_ms, end) = replay_position(events, time_ms, duration_ms);
        if state.time.is_some_and(|last| t_ms < last) {
            // Release the old tiles before allocating the new surface. If allocation
            // fails, the next successful result will still request a full reset.
            state.raster.rewind_replay();
            state.drawn = 0;
            state.time = None;
        }
        let reset_surface = state.time.is_none();
        let patches = if state.time == Some(t_ms) {
            Vec::new()
        } else {
            let start = state.drawn;
            state
                .raster
                .replay_step(doc, &events[start..end], t_ms, self.memory)?
        };
        state.drawn = end;
        state.time = Some(t_ms);
        Ok(WallReplayFrameF {
            work_id: self.work_id.clone(),
            t_ms,
            duration_ms,
            canvas_ms: t_ms,
            view: state.raster.wall_view(local_frame().into()),
            layers: doc.layers.clone(),
            patches,
            reset_surface,
            complete: t_ms == duration_ms,
        })
    }
}

/// One timelapse replay of a `SavedWork`. Rendering forward in time (same
/// framing and size) only stamps the newly revealed marks; anything else
/// re-renders from scratch.
#[derive(uniffi::Object)]
pub struct TimelapseReplay {
    work: Arc<SavedWork>,
    cache: Mutex<Option<ReplayCache>>,
}

#[uniffi::export]
impl TimelapseReplay {
    /// The work as it stood `t_ms` into the replay. A framing that does not
    /// change over the replay (e.g. `FitWork`) keeps the picture still while
    /// it grows.
    pub fn render_frame(
        &self,
        t_ms: u32,
        scene: SceneConfigF,
        framing: FramingF,
        width: u32,
        height: u32,
    ) -> Result<RasterImageF, CoreError> {
        if matches!(framing,FramingF::ViewingDistance{meters} if !meters.is_finite()) {
            return Err(CoreError::InvalidInput);
        }
        let view = self.work.view(framing.into(), width, height);
        let mut cache = self.cache.lock().unwrap();
        self.work
            .render_replay(&mut cache, view, t_ms, scene.into())
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    pub(crate) fn work() -> Arc<SavedWork> {
        use crate::ffi::*;
        let mut doc = Drawing {
            created_at_ms: 1_731_650_000_000,
            canvas_ms: 2220,
            layers: vec![Drawing::base_layer()],
            ..Drawing::default()
        };
        for k in 0..2 {
            let dab = MarkF {
                kind: MarkKindF::Dab,
                offset_ms: 0,
                u_m: 0.,
                v_m: 0.2 * k as f32,
                side_mm: 60,
                up_mm: 60,
                down_mm: 60,
                flow_bps: 9000,
                softness_bps: 4000,
            };
            let mut marks: Vec<_> = (0..12)
                .map(|i| MarkF {
                    u_m: -0.3 + i as f32 * 0.05,
                    offset_ms: i * 20,
                    ..dab
                })
                .collect();
            marks.insert(
                6,
                MarkF {
                    kind: MarkKindF::Drip,
                    offset_ms: 100,
                    side_mm: 3,
                    up_mm: 0,
                    down_mm: 70,
                    softness_bps: 0,
                    ..dab
                },
            );
            doc.strokes.push(Arc::new(StrokeF {
                layer_id: LayerId::BASE,
                start_ms: k * 2000,
                cap: SprayCapF::NYFat,
                color: crate::palette::color(if k == 0 { 3 } else { 8 }),
                marks,
            }));
        }
        SavedWork::new(serialize::encode(&doc).unwrap()).unwrap()
    }
    #[test]
    fn late_forward_frames_stamp_only_new_marks() {
        use crate::ffi::*;
        // Timings are meaningful in release. Exercise the same forward path in debug CI.
        let sizes: &[u32] = if cfg!(debug_assertions) {
            &[3_000]
        } else {
            &[60_000, 1_000_000]
        };
        for &count in sizes {
            let marks = (0..count)
                .map(|i| MarkF {
                    kind: MarkKindF::Dab,
                    offset_ms: i * 4,
                    u_m: (i % 192) as f32 * 0.0195,
                    v_m: (i / 192 % 80) as f32 * 0.021,
                    side_mm: 8,
                    up_mm: 8,
                    down_mm: 8,
                    flow_bps: 8100,
                    softness_bps: 1500,
                })
                .collect();
            let doc = Drawing {
                layers: vec![Drawing::base_layer()],
                canvas_ms: count * 4,
                strokes: vec![Arc::new(StrokeF {
                    start_ms: 0,
                    layer_id: LayerId::BASE,
                    cap: SprayCapF::Skinny,
                    color: crate::palette::color(0),
                    marks,
                })],
                ..Drawing::default()
            };
            let bytes = serialize::encode(&doc).unwrap();
            drop(doc);
            let work = SavedWork::new(bytes).unwrap();
            let id = WorkId::try_from("timing".to_owned()).unwrap();
            let player = work.clone().wall_replay_player(id.clone());
            let start_ms = count * 4 - 100 * 16;
            player.advance_to(start_ms).unwrap();
            let mut times = vec![];
            for frame in 1..=100 {
                let start = std::time::Instant::now();
                let output = player.advance_to(start_ms + 16 * frame).unwrap();
                times.push(start.elapsed());
                assert!(!output.reset_surface && !output.patches.is_empty());
            }
            times.sort();
            let start = std::time::Instant::now();
            let full = work.wall_replay_frame(id, u32::MAX).unwrap();
            eprintln!(
                "{count} marks; final stateless {:?} ({} bytes); late forward median {:?} p95 {:?}",
                start.elapsed(),
                full.patches
                    .iter()
                    .map(|p| p.color_rgba.len() + p.surface_rgba.len())
                    .sum::<usize>(),
                times[50],
                times[95]
            );
            if !cfg!(debug_assertions) {
                assert!(times[95] < std::time::Duration::from_millis(16));
            }
        }
    }
    fn day_concrete() -> SceneConfigF {
        SceneConfigF {
            lighting: SceneLightingF::Day,
            material: WallMaterialF::Concrete,
            wall_color: None,
        }
    }

    #[test]
    fn corrupt_bytes_are_rejected() {
        assert!(matches!(
            SavedWork::new(b"nope".to_vec()),
            Err(CoreError::CorruptData(_))
        ));
    }

    #[test]
    fn info_summarizes_the_work() {
        let i = work().info();
        assert_eq!((i.stroke_count, i.dab_count, i.drip_count), (2, 24, 2));
        assert_eq!(i.created_unix_time, 1_731_650_000);
        assert!(i.has_recorded_timing);
        assert!((i.width_m - (0.55 + 0.12)).abs() < 1e-4);
        // 220 ms stroke, compressed gap, 220 ms stroke.
        assert_eq!(
            i.timelapse_duration_ms,
            220 + crate::timelapse::MAX_PAUSE_MS + 220
        );
    }

    #[test]
    fn supported_values_cover_every_variant() {
        use SceneLightingF::*;
        use WallMaterialF::*;
        assert_eq!(supported_scene_lightings(), [Day, Dusk, Night]);
        assert_eq!(supported_wall_materials(), [Concrete, MetalShutter, Brick]);
        let colors = supported_wall_colors();
        assert_eq!(colors.len(), 6);
        for (c, &internal) in colors.iter().zip(scene::WALL_COLORS) {
            assert_eq!(WallColor::from(c.id), internal);
            assert_eq!(WallColorF::from(internal), c.id);
            assert_eq!(c.rgba, internal.rgba());
        }
        assert_eq!(
            colors[0].rgba,
            ColorF {
                r: 236,
                g: 234,
                b: 228,
                a: 255
            }
        );
        let r = scene_viewing_range();
        assert_eq!(
            (r.min_distance_m, r.default_distance_m, r.max_distance_m),
            (0.5, 3.0, 30.0)
        );
        assert_eq!(r.camera_hfov_deg, 60.0);
    }

    #[test]
    fn wall_color_none_keeps_the_material_color() {
        let w = work();
        let brick = |wall_color| SceneConfigF {
            lighting: SceneLightingF::Day,
            material: WallMaterialF::Brick,
            wall_color,
        };
        let natural = w
            .render_scene(brick(None), FramingF::FitWork, 64, 48)
            .unwrap();
        let navy = w
            .render_scene(brick(Some(WallColorF::Navy)), FramingF::FitWork, 64, 48)
            .unwrap();
        assert_ne!(natural.rgba, navy.rgba);
    }

    #[test]
    fn render_scene_sizes_and_clamps() {
        let w = work();
        let img = w
            .render_scene(
                day_concrete(),
                FramingF::ViewingDistance { meters: 3.0 },
                160,
                120,
            )
            .unwrap();
        assert_eq!(
            (img.width, img.height, img.rgba.len()),
            (160, 120, 160 * 120 * 4)
        );
        assert!((img.view_width_m - 2.0 * 3.0 * 30f32.to_radians().tan()).abs() < 1e-3);
        let tiny = w
            .render_scene(day_concrete(), FramingF::FitWork, 0, 99_999)
            .unwrap();
        assert_eq!((tiny.width, tiny.height), (1, MAX_IMAGE_SIDE));
    }

    #[test]
    fn farther_viewing_shrinks_the_painted_area() {
        let w = work();
        let painted_px = |meters: f32| {
            let f = FramingF::ViewingDistance { meters };
            let a = w.render_scene(day_concrete(), f, 200, 150).unwrap().rgba;
            // Same view geometry for the empty wall: compare pixel by pixel.
            let b = scene::compose(
                &LiveRaster::default(),
                w.view(f.into(), 200, 150),
                day_concrete().into(),
                w.bounds,
                0,
            );
            a.chunks(4).zip(b.chunks(4)).filter(|(p, q)| p != q).count()
        };
        let near = painted_px(1.5);
        let far = painted_px(6.0);
        assert!(near > 0 && far > 0);
        // 4x distance -> ~1/16 the area.
        let ratio = near as f32 / far as f32;
        assert!((10.0..24.0).contains(&ratio), "ratio {ratio}");
    }

    #[test]
    fn timelapse_ends_on_the_finished_work_and_starts_bare() {
        let w = work();
        let d = w.info().timelapse_duration_ms;
        let full = w
            .render_scene(day_concrete(), FramingF::FitWork, 96, 72)
            .unwrap();
        let player = w.clone().replay();
        let frame = |r: &TimelapseReplay, t| {
            r.render_frame(t, day_concrete(), FramingF::FitWork, 96, 72)
                .unwrap()
        };
        // Play forward in steps (incremental path), then compare.
        for t in (0..=d).step_by(37) {
            frame(&player, t);
        }
        let last = frame(&player, d);
        assert_eq!(last.rgba, full.rgba);
        assert_eq!(w.timelapse_progress(d).fraction, 1.0);

        // Scrubbing back re-renders from scratch, matching a fresh render.
        let mid = frame(&player, d / 3);
        let fresh = frame(&work().replay(), d / 3);
        assert_eq!(mid.rgba, fresh.rgba);
        assert_ne!(mid.rgba, full.rgba);

        let first = w.timelapse_progress(0);
        assert_eq!(first.visible_dabs, 1);
        assert_eq!(first.active_stroke, Some(0));
    }

    #[test]
    fn replays_are_independent() {
        let w = work();
        let d = w.info().timelapse_duration_ms;
        let (a, b) = (w.clone().replay(), w.clone().replay());
        let at = |r: &TimelapseReplay, t| {
            r.render_frame(t, day_concrete(), FramingF::FitWork, 80, 60)
                .unwrap()
        };
        // Interleave two players at different times: each must match a
        // replay that only ever rendered its own sequence.
        let (solo_a, solo_b) = (w.clone().replay(), w.clone().replay());
        for k in 0..=8 {
            let ta = d * k / 8;
            let tb = d - ta;
            assert_eq!(at(&a, ta).rgba, at(&solo_a, ta).rgba);
            assert_eq!(at(&b, tb).rgba, at(&solo_b, tb).rgba);
        }
    }

    #[test]
    fn replay_honors_the_framing() {
        let w = work();
        let d = w.info().timelapse_duration_ms;
        let r = w.clone().replay();
        for f in [
            FramingF::FitWork,
            FramingF::ViewingDistance { meters: 2.0 },
            FramingF::ViewingDistance { meters: 8.0 },
        ] {
            let last = r.render_frame(d, day_concrete(), f, 120, 90).unwrap();
            let full = w.render_scene(day_concrete(), f, 120, 90).unwrap();
            assert_eq!(last.rgba, full.rgba, "{f:?}");
            assert_eq!(
                (last.view_width_m, last.view_height_m),
                (full.view_width_m, full.view_height_m)
            );
        }
        let near = r
            .render_frame(
                d,
                day_concrete(),
                FramingF::ViewingDistance { meters: 2.0 },
                120,
                90,
            )
            .unwrap();
        let far = r
            .render_frame(
                d,
                day_concrete(),
                FramingF::ViewingDistance { meters: 8.0 },
                120,
                90,
            )
            .unwrap();
        assert!(far.view_width_m > near.view_width_m);
    }

    #[test]
    fn timelapse_progress_walks_strokes_in_order() {
        let w = work();
        let p = w.timelapse_progress(230);
        assert_eq!(p.completed_strokes, 1);
        assert_eq!(p.active_stroke, None);
        assert_eq!((p.visible_dabs, p.visible_drips), (12, 1));
        let p = w.timelapse_progress(220 + crate::timelapse::MAX_PAUSE_MS + 10);
        assert_eq!(p.active_stroke, Some(1));
    }
}
