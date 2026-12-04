//! UniFFI boundary types. Everything crossing into Swift is a plain record or
//! enum defined here; the internal math types convert to/from these.

pub use crate::id::{CollectorId, CreatorId, DropId, LayerId, RewardId, SpotId, WorkId};
use crate::work::WallMaterialF;

/// 2D vector (meters in wall-local space unless noted otherwise).
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct Vec2F {
    pub x: f32,
    pub y: f32,
}

/// 3D vector in world space, meters.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct Vec3F {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

/// Straight RGBA color.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ColorF {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

/// One AR plane observation, delivered by the shell on add/update.
///
/// `center` is a point on the plane, `normal` its facing direction, `axis_u`
/// the wall's local right direction (used to orient local coordinates), and
/// the half extents bound the detected rectangle along (u, v).
#[derive(Clone, Debug, uniffi::Record)]
pub struct PlaneObservationF {
    pub id: u64,
    pub center: Vec3F,
    pub normal: Vec3F,
    pub axis_u: Vec3F,
    pub half_extent_u: f32,
    pub half_extent_v: f32,
}

/// Camera tracking quality, mapped from ARKit's tracking state.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TrackingStateF {
    Normal,
    Limited,
    NotAvailable,
}

/// Spray mode: カジュアルライト (forgiving presets) or リアルライト
/// (physical spray simulation).
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SprayModeF {
    Casual,
    Real,
}

/// Casual-mode brush preset (stable identifier; display labels live in the
/// shell).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum BrushPresetF {
    /// Wide, fairly opaque soft disc.
    Broad,
    /// Thin, crisp line.
    FinePen,
    /// Medium, fully opaque, hard edge.
    Marker,
    /// Very wide, faint, very soft.
    Soft,
}

/// Street caps in canonical wire order.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum SprayCapF {
    NYFat,
    AstroFat,
    Skinny,
    Needle,
    Calligraphy,
}

/// Palette selection. Saved strokes carry the resolved straight sRGB color.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum SprayColorF {
    White,
    Black,
    Silver,
    Red,
    Orange,
    Yellow,
    Green,
    Teal,
    Blue,
    Purple,
    Pink,
    Brown,
}

/// Everything the engine needs for one frame. The shell collects plane
/// add/update/remove events, the camera pose, and the spray-button state and
/// calls `Engine::tick` once per rendered frame.
#[derive(Clone, Debug, uniffi::Record)]
pub struct FrameInputF {
    /// Camera world position.
    pub camera_position: Vec3F,
    /// Center-of-view ray (the "spray nozzle"): origin + unit direction.
    /// Normally the camera position and forward vector.
    pub ray_origin: Vec3F,
    pub ray_dir: Vec3F,
    /// Plane anchors added or updated since the last tick.
    pub plane_upserts: Vec<PlaneObservationF>,
    /// Plane anchor ids removed since the last tick.
    pub plane_removals: Vec<u64>,
    /// Scene-depth sample at screen center in meters (LiDAR devices only).
    pub lidar_center_depth_m: Option<f32>,
    pub tracking: TrackingStateF,
    /// True while the user holds the spray button.
    pub spraying: bool,
    /// Frame delta time, seconds. Drives hand-speed thinning, dwell
    /// sampling and can agitation. Zero leaves the canvas clock unchanged.
    pub dt_seconds: f32,
    pub pressure_bps: u16,
    pub tilt_mdeg: i32,
    pub material: WallMaterialF,
    pub cap: SprayCapF,
    pub finish: FinishF,
    pub layer_id: LayerId,
    pub ambient_lux: Option<u32>,
    pub sun_elevation_mdeg: Option<i32>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, uniffi::Record)]
pub struct FlareConeF {
    pub side_mm: u16,
    pub up_mm: u16,
    pub down_mm: u16,
}

/// What the engine decided during one tick.
#[derive(Clone, Debug, uniffi::Record)]
pub struct FrameOutputF {
    /// Wall currently under the center ray (lock candidate).
    pub aimed_wall_id: Option<u64>,
    /// Locked wall id, if any.
    pub locked_wall_id: Option<u64>,
    /// Smoothed camera->wall distance along the view ray.
    pub distance_m: Option<f32>,
    /// 0..1 reliability of `distance_m`.
    pub distance_reliability: f32,
    /// Distance estimate fused a LiDAR depth sample this frame.
    pub distance_lidar_fused: bool,
    /// Spray point in the locked wall's local coordinates this frame.
    pub spray_uv: Option<Vec2F>,
    /// Number of dabs appended during this tick.
    pub dabs_added: u32,
    /// Canvas changed since the last `canvas_snapshot` worth re-rendering.
    pub canvas_dirty: bool,
    /// A stroke is currently being painted.
    pub stroke_active: bool,
    /// Core spray truth for haptics/UI, every frame.
    pub spray: SprayStateF,
    pub frame_id: u64,
    pub canvas_ms: u32,
    pub base_revision: u64,
    pub reset_surface: bool,
    pub selected_layer_id: Option<LayerId>,
    pub flare_cone: Option<FlareConeF>,
    pub material: WallMaterialF,
    pub revision: u64,
    pub view: Option<WallViewF>,
    pub layers: Vec<LayerF>,
    pub patches: Vec<DirtyPatchF>,
    pub audio: AudioSensoryF,
    pub lighting: LightingMixF,
}

/// What the spray engine is doing this frame — the shell drives haptics
/// (and the shake hint) purely from this, never from its own guesses.
#[derive(Clone, Copy, Debug, uniffi::Record)]
pub struct SprayStateF {
    /// Paint is actually leaving the nozzle right now.
    pub spraying: bool,
    /// Active spray mode.
    pub mode: SprayModeF,
    /// Normalized paint flow 0..1 — haptics intensity.
    pub flow: f32,
    /// Base per-dab alpha 0..1 — haptics sharpness.
    pub density: f32,
    /// Can-shake level 0..1 (1 = freshly shaken). Low in Real mode = かすれ.
    pub shake_level: f32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum MarkKindF {
    Dab,
    Drip,
    Mist,
}
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct MarkF {
    pub kind: MarkKindF,
    pub offset_ms: u32,
    pub u_m: f32,
    pub v_m: f32,
    pub side_mm: u16,
    pub up_mm: u16,
    pub down_mm: u16,
    pub flow_bps: u16,
    pub softness_bps: u16,
}
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct StrokeF {
    pub layer_id: LayerId,
    pub start_ms: u32,
    pub cap: SprayCapF,
    pub color: ColorF,
    pub marks: Vec<MarkF>,
}

/// Orthonormal frame the canvas coordinates live in. Strokes are stored
/// relative to this frame so a saved work can be re-anchored later
/// by supplying a new world pose for the same wall.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct CanvasFrameF {
    pub origin: Vec3F,
    pub axis_u: Vec3F,
    pub axis_v: Vec3F,
    pub normal: Vec3F,
}

/// Raw canvas contents (strokes with resolved colors). The live wall texture
/// comes from `Engine::render_live_canvas` instead.
#[derive(Clone, Debug, uniffi::Record)]
pub struct CanvasSnapshotF {
    pub frame: Option<CanvasFrameF>,
    pub strokes: Vec<StrokeF>,
    pub dab_count: u32,
}

/// The live wall texture from `Engine::render_live_canvas`: transparent where
/// unpainted, laid on the wall plane at `frame`.
#[derive(Clone, Debug, uniffi::Record)]
pub struct LiveCanvasImageF {
    /// Frozen canvas frame the image lies in.
    pub frame: CanvasFrameF,
    pub width: u32,
    pub height: u32,
    /// Premultiplied-alpha sRGB RGBA8, row-major from the top-left. Rows run
    /// from the +v (top) edge down, columns along +u.
    pub rgba: Vec<u8>,
    /// Wall-local rectangle the image covers, meters: left edge, bottom edge
    /// and size.
    pub min_u: f32,
    pub min_v: f32,
    pub width_m: f32,
    pub height_m: f32,
    /// Image density chosen by the core.
    pub pixels_per_meter: f32,
}

/// A supported spray color and the paint color it lays down.
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct SprayColorValueF {
    pub id: SprayColorF,
    pub rgba: ColorF,
}

/// Engine errors surfaced across the FFI.
#[derive(Debug, PartialEq, Eq, uniffi::Error)]
pub enum CoreError {
    CorruptData(String),
    NoWallLocked,
    UnsupportedSchema,
    InvalidInput,
    InvalidCoordinate,
    CapacityReached,
    Conflict,
    NotEntitled,
}

impl std::fmt::Display for CoreError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            CoreError::CorruptData(msg) => write!(f, "canvas data is corrupt: {msg}"),
            other => write!(f, "{other:?}"),
        }
    }
}

impl std::error::Error for CoreError {}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum FinishF {
    Matte,
    Chrome,
    Gloss,
    NeonLuminous,
    UvNight,
    Plasma,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum RoleF {
    Base,
    Fill,
    Outline,
    Highlight,
    Tag,
    Accent,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LayerF {
    pub id: LayerId,
    pub role: RoleF,
    pub finish: FinishF,
    pub visible: bool,
}
#[derive(Clone, Copy, Debug, PartialEq, uniffi::Record)]
pub struct WallViewF {
    pub frame: CanvasFrameF,
    pub min_u_m: f32,
    pub min_v_m: f32,
    pub width_m: f32,
    pub height_m: f32,
    pub width_px: u32,
    pub height_px: u32,
}
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DirtyPatchF {
    pub layer_id: LayerId,
    pub revision: u64,
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
    pub color_rgba: Vec<u8>,
    pub surface_rgba: Vec<u8>,
}
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct CanvasSurfaceF {
    pub revision: u64,
    pub view: Option<WallViewF>,
    pub layers: Vec<LayerF>,
    pub patches: Vec<DirtyPatchF>,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct AudioSensoryF {
    pub frame_id: u64,
    pub canvas_ms: u32,
    pub rattle_bps: u16,
    pub hiss_bps: u16,
    pub pitch_hz: u16,
    pub haptic_bps: u16,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LightingMixF {
    pub ambient_bps: u16,
    pub bloom_bps: u16,
    pub uv_bps: u16,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct WallFreshnessF {
    pub age_hours: u32,
    pub heat_bps: u16,
    pub opacity_bps: u16,
}
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct WallReplayFrameF {
    pub work_id: WorkId,
    pub t_ms: u32,
    pub duration_ms: u32,
    pub canvas_ms: u32,
    pub view: Option<WallViewF>,
    pub layers: Vec<LayerF>,
    pub patches: Vec<DirtyPatchF>,
    pub reset_surface: bool,
    pub complete: bool,
}

impl FinishF {
    pub const ALL: [Self; 6] = [
        Self::Matte,
        Self::Chrome,
        Self::Gloss,
        Self::NeonLuminous,
        Self::UvNight,
        Self::Plasma,
    ];
    pub fn material(self) -> [u8; 3] {
        match self {
            Self::Matte => [0, 0, 0],
            Self::Chrome => [255, 0, 0],
            Self::Gloss => [128, 0, 0],
            Self::NeonLuminous => [0, 200, 0],
            Self::UvNight => [0, 255, 255],
            Self::Plasma => [32, 255, 0],
        }
    }
}
impl SprayCapF {
    pub const ALL: [Self; 5] = [
        Self::NYFat,
        Self::AstroFat,
        Self::Skinny,
        Self::Needle,
        Self::Calligraphy,
    ];
}
impl RoleF {
    pub const ALL: [Self; 6] = [
        Self::Base,
        Self::Fill,
        Self::Outline,
        Self::Highlight,
        Self::Tag,
        Self::Accent,
    ];
}
