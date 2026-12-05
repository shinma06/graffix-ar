//! Scene simulation: how a saved work would look on a different wall, under
//! different light, seen from a given distance. Everything is local and
//! procedural (no bundled photos, no network).
//!
//! Model (linear light): the wall's albedo comes from its material pattern
//! (optionally recolored); paint sits on top with the material's absorption
//! and the texture showing through; the result is lit by an ambient term plus
//! a key light whose falloff depends on the situation; a filmic exposure
//! curve maps it to sRGB.

use crate::ffi::ColorF;
use crate::ffi::{FinishF, LightingMixF, WallFreshnessF};
use crate::live::LiveRaster;
use crate::math::Vec2;
use crate::raster::{linear_to_srgb, srgb_to_linear, View};
use graffix_verified::lighting_visibility;

/// Horizontal field of view of the simulated viewer (an iPhone wide camera
/// in landscape is ~65°; 60° keeps the framing slightly conservative).
pub const CAMERA_HFOV_DEG: f32 = 60.0;
pub const MIN_VIEW_DISTANCE_M: f32 = 0.5;
pub const MAX_VIEW_DISTANCE_M: f32 = 30.0;
pub const DEFAULT_VIEW_DISTANCE_M: f32 = 3.0;
/// Margin around the work for fit-to-work framing, fraction of its size.
const FIT_MARGIN: f32 = 0.15;
/// Smallest framed area, meters (keeps a single dab from filling the view).
const FIT_MIN_SIZE_M: f32 = 0.4;
/// Height of the night street light above the work's top edge, and its
/// distance out from the wall, meters.
const STREETLIGHT_ABOVE_M: f32 = 0.8;
const STREETLIGHT_OUT_M: f32 = 1.4;
const EXPOSURE: f32 = 1.6;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lighting {
    /// 晴れの昼: sun from above plus blue sky fill.
    Day,
    /// 夕方: low warm sun raking from the left, dim violet fill.
    Dusk,
    /// 夜: dark ambient, one street light above the work.
    Night,
}

/// Supported lightings.
pub const LIGHTINGS: &[Lighting] = &[Lighting::Day, Lighting::Dusk, Lighting::Night];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Material {
    /// 打ちっぱなしコンクリート: porous, grainy.
    Concrete,
    /// シャッター: corrugated painted steel, smooth and a little glossy.
    MetalShutter,
    /// レンガ: running-bond bricks with recessed mortar.
    Brick,
}

/// Supported wall materials.
pub const MATERIALS: &[Material] = &[Material::Concrete, Material::MetalShutter, Material::Brick];

/// Wall recolors. "Keep the material's own color" is `Scene::wall_color ==
/// None`, not an entry here.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WallColor {
    White,
    Gray,
    Black,
    Beige,
    Navy,
    Mint,
}

/// Supported wall recolors.
pub const WALL_COLORS: &[WallColor] = &[
    WallColor::White,
    WallColor::Gray,
    WallColor::Black,
    WallColor::Beige,
    WallColor::Navy,
    WallColor::Mint,
];

impl WallColor {
    pub fn rgba(self) -> ColorF {
        let (r, g, b) = match self {
            WallColor::White => (236, 234, 228),
            WallColor::Gray => (128, 128, 126),
            WallColor::Black => (38, 38, 40),
            WallColor::Beige => (206, 190, 160),
            WallColor::Navy => (38, 52, 88),
            WallColor::Mint => (150, 200, 180),
        };
        ColorF { r, g, b, a: 255 }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Scene {
    pub lighting: Lighting,
    pub material: Material,
    /// Wall recolor; `None` keeps the material's own color.
    pub wall_color: Option<WallColor>,
}

/// How the virtual camera frames the wall.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Framing {
    /// Fit the whole work with a margin (timelapse, thumbnails).
    FitWork,
    /// Head-on from `d` meters with `CAMERA_HFOV_DEG`: the work occupies the
    /// share of the view it would in person.
    Distance(f32),
}

/// Wall-local bounding box of a work's paint.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Bounds {
    pub min: Vec2,
    pub max: Vec2,
}

impl Bounds {
    pub fn union(self, b: Self) -> Self {
        Self {
            min: Vec2::new(self.min.x.min(b.min.x), self.min.y.min(b.min.y)),
            max: Vec2::new(self.max.x.max(b.max.x), self.max.y.max(b.max.y)),
        }
    }
    pub fn width(&self) -> f32 {
        self.max.x - self.min.x
    }

    pub fn height(&self) -> f32 {
        self.max.y - self.min.y
    }

    pub fn center(&self) -> Vec2 {
        Vec2::new(
            (self.min.x + self.max.x) * 0.5,
            (self.min.y + self.max.y) * 0.5,
        )
    }
}

/// Clamp a requested viewing distance into the supported range.
pub fn clamp_distance(d: f32) -> f32 {
    if d.is_finite() {
        d.clamp(MIN_VIEW_DISTANCE_M, MAX_VIEW_DISTANCE_M)
    } else {
        DEFAULT_VIEW_DISTANCE_M
    }
}

/// The camera view for a framing. Empty works frame 1 m around the origin.
pub fn view_for(bounds: Option<Bounds>, framing: Framing, width: u32, height: u32) -> View {
    let b = bounds.unwrap_or(Bounds {
        min: Vec2::new(-0.5, -0.5),
        max: Vec2::new(0.5, 0.5),
    });
    let m_per_px = match framing {
        Framing::FitWork => {
            let w = (b.width() * (1.0 + 2.0 * FIT_MARGIN)).max(FIT_MIN_SIZE_M);
            let h = (b.height() * (1.0 + 2.0 * FIT_MARGIN)).max(FIT_MIN_SIZE_M);
            (w / width as f32).max(h / height as f32)
        }
        Framing::Distance(d) => {
            let view_w = 2.0 * clamp_distance(d) * (CAMERA_HFOV_DEG.to_radians() * 0.5).tan();
            view_w / width as f32
        }
    };
    View::centered(b.center(), m_per_px, width, height)
}

/// Per-point wall surface properties.
struct Surface {
    albedo: [f32; 3],
    /// Fraction of sprayed paint that stays visible here (porosity, recesses).

    /// Shading from relief (ribs, mortar joints), multiplies lighting.
    relief: f32,
    /// Specular glare weight (metal).
    sheen: f32,
}

fn hash2(x: i32, y: i32, seed: u32) -> f32 {
    let mut h = (x as u32).wrapping_mul(0x8DA6_B343)
        ^ (y as u32).wrapping_mul(0xD816_3841)
        ^ seed.wrapping_mul(0xCB1A_B31F);
    h ^= h >> 13;
    h = h.wrapping_mul(0x5BD1_E995);
    h ^= h >> 15;
    (h & 0x00FF_FFFF) as f32 / 0x00FF_FFFF as f32
}

/// Smooth value noise in 0..1 at `cell` meters per lattice cell.
fn value_noise(p: Vec2, cell: f32, seed: u32) -> f32 {
    let x = p.x / cell;
    let y = p.y / cell;
    let (xi, yi) = (x.floor() as i32, y.floor() as i32);
    let (fx, fy) = (x - x.floor(), y - y.floor());
    let sx = fx * fx * (3.0 - 2.0 * fx);
    let sy = fy * fy * (3.0 - 2.0 * fy);
    let a = hash2(xi, yi, seed);
    let b = hash2(xi + 1, yi, seed);
    let c = hash2(xi, yi + 1, seed);
    let d = hash2(xi + 1, yi + 1, seed);
    let top = a + (b - a) * sx;
    let bottom = c + (d - c) * sx;
    top + (bottom - top) * sy
}

fn lin(c: ColorF) -> [f32; 3] {
    [
        srgb_to_linear(c.r as f32 / 255.0),
        srgb_to_linear(c.g as f32 / 255.0),
        srgb_to_linear(c.b as f32 / 255.0),
    ]
}

fn scale(c: [f32; 3], k: f32) -> [f32; 3] {
    [c[0] * k, c[1] * k, c[2] * k]
}

impl Material {
    fn natural(self) -> ColorF {
        match self {
            Material::Concrete => ColorF {
                r: 152,
                g: 150,
                b: 145,
                a: 255,
            },
            Material::MetalShutter => ColorF {
                r: 170,
                g: 175,
                b: 180,
                a: 255,
            },
            Material::Brick => ColorF {
                r: 150,
                g: 74,
                b: 52,
                a: 255,
            },
        }
    }

    fn surface(self, p: Vec2, base: [f32; 3]) -> Surface {
        match self {
            Material::Concrete => {
                let grain = value_noise(p, 0.004, 1) * 0.6 + value_noise(p, 0.03, 2) * 0.4;
                let blotch = value_noise(p, 0.35, 3);
                let k = 0.82 + 0.22 * grain + 0.12 * (blotch - 0.5);
                Surface {
                    albedo: scale(base, k),
                    // Paint sinks into the pores; peaks of the grain stay bare-ish.
                    relief: 1.0,
                    sheen: 0.0,
                }
            }
            Material::MetalShutter => {
                const PERIOD_M: f32 = 0.076;
                let phase = (p.y / PERIOD_M).fract();
                let rib = (phase * std::f32::consts::TAU).cos();
                let streak = value_noise(Vec2::new(p.x, p.y * 0.05), 0.2, 4);
                Surface {
                    albedo: scale(base, 0.95 + 0.08 * (streak - 0.5)),

                    relief: 0.84 + 0.16 * rib,
                    sheen: (rib.max(0.0)).powi(8) * 0.35,
                }
            }
            Material::Brick => {
                const BRICK_W: f32 = 0.215;
                const BRICK_H: f32 = 0.065;
                const MORTAR: f32 = 0.01;
                let row_h = BRICK_H + MORTAR;
                let row = (p.y / row_h).floor();
                let offset = if (row as i32).rem_euclid(2) == 1 {
                    (BRICK_W + MORTAR) * 0.5
                } else {
                    0.0
                };
                let col_w = BRICK_W + MORTAR;
                let col = ((p.x + offset) / col_w).floor();
                let in_row = p.y - row * row_h;
                let in_col = p.x + offset - col * col_w;
                let mortar = in_row < MORTAR || in_col < MORTAR;
                let grain = value_noise(p, 0.006, 5);
                if mortar {
                    Surface {
                        albedo: scale(
                            lin(ColorF {
                                r: 172,
                                g: 166,
                                b: 156,
                                a: 255,
                            }),
                            0.9 + 0.15 * grain,
                        ),

                        relief: 0.8,
                        sheen: 0.0,
                    }
                } else {
                    let tone = 0.82 + 0.3 * hash2(col as i32, row as i32, 6);
                    Surface {
                        albedo: scale(base, tone * (0.92 + 0.12 * grain)),

                        relief: 1.0,
                        sheen: 0.0,
                    }
                }
            }
        }
    }
}

/// Illumination (linear RGB irradiance factor) at wall point `p` and the key
/// light's share of it (for glare).
fn illumination(lighting: Lighting, p: Vec2, view: &View, work: Option<Bounds>) -> ([f32; 3], f32) {
    // 0 at the bottom of the view, 1 at the top; 0 left, 1 right.
    let ny = ((p.y - (view.top_v - view.height_m())) / view.height_m()).clamp(0.0, 1.0);
    let nx = ((p.x - view.left_u) / view.width_m()).clamp(0.0, 1.0);
    let (ambient, key, key_amount) = match lighting {
        Lighting::Day => ([0.30, 0.34, 0.40], [1.00, 0.96, 0.88], 0.88 + 0.12 * ny),
        Lighting::Dusk => ([0.16, 0.13, 0.22], [1.00, 0.52, 0.26], 0.75 - 0.45 * nx),
        Lighting::Night => {
            // Point light out from the wall above the work: E ∝ cos³θ / h².
            let anchor = work.map_or(Vec2::new(0.0, 0.5), |b| Vec2::new(b.center().x, b.max.y));
            let light = Vec2::new(anchor.x, anchor.y + STREETLIGHT_ABOVE_M);
            let d = p - light;
            let r2 = d.x * d.x + d.y * d.y;
            let h2 = STREETLIGHT_OUT_M * STREETLIGHT_OUT_M;
            let falloff = (h2 / (h2 + r2)).powf(1.5);
            ([0.018, 0.022, 0.04], [1.00, 0.82, 0.55], 0.22 * falloff)
        }
    };
    let e = [
        ambient[0] + key[0] * key_amount,
        ambient[1] + key[1] * key_amount,
        ambient[2] + key[2] * key_amount,
    ];
    (e, key_amount * (key[0] + key[1] + key[2]) / 3.0)
}

fn tone(c: f32) -> f32 {
    if c <= 0. || c.is_nan() {
        return 0.;
    }
    let mapped = 1.0 - (-c * EXPOSURE).exp();
    linear_to_srgb(mapped)
}

fn opaque_rgba(srgb: [f32; 3]) -> [u8; 4] {
    let [r, g, b] = srgb.map(|c| (c * 255.0 + 0.5) as u8);
    [r, g, b, 255]
}

fn pigment_alpha(coverage: u8, uv_channel: u8, uv_mix: f32) -> f32 {
    let uv = f32::from(uv_channel) / 255.;
    f32::from(coverage) / 255. * (1. - uv + uv * uv_mix)
}

pub fn lighting_for_scene(
    ambient_lux: u32,
    sun_elevation_mdeg: i32,
) -> lighting_visibility::LightingMix {
    lighting_visibility::compute_lighting_state(ambient_lux, sun_elevation_mdeg)
}
pub fn freshness_for_wall(
    created_at_ms: u64,
    heart_count: u32,
    fire_count: u32,
    pinned_drop: bool,
    now_ms: u64,
) -> lighting_visibility::WallFreshness {
    lighting_visibility::compute_wall_freshness(
        created_at_ms,
        heart_count,
        fire_count,
        pinned_drop,
        now_ms,
    )
}
#[uniffi::export]
pub fn compute_lighting_state(ambient_lux: u32, sun_elevation_mdeg: i32) -> LightingMixF {
    let m = lighting_for_scene(ambient_lux, sun_elevation_mdeg);
    LightingMixF {
        ambient_bps: m.ambient_bps,
        bloom_bps: m.bloom_bps,
        uv_bps: m.uv_bps,
    }
}
#[uniffi::export]
pub fn compute_wall_freshness(
    created_at_ms: u64,
    heart_count: u32,
    fire_count: u32,
    pinned_drop: bool,
    now_ms: u64,
) -> WallFreshnessF {
    let f = freshness_for_wall(created_at_ms, heart_count, fire_count, pinned_drop, now_ms);
    WallFreshnessF {
        age_hours: f.age_hours,
        heat_bps: f.heat_bps,
        opacity_bps: f.opacity_bps,
    }
}
#[derive(Clone, Copy)]
struct WallPixel {
    rgb: [f32; 3],
    luma: f32,
}
fn wall_row(
    view: View,
    y: u32,
    scene: Scene,
    work: Option<Bounds>,
    base: [f32; 3],
) -> Vec<WallPixel> {
    (0..view.width)
        .map(|x| {
            let p = view.wall_at(x, y);
            let wall = scene.material.surface(p, base);
            let (light, key) = illumination(scene.lighting, p, &view, work);
            let rgb =
                std::array::from_fn(|i| wall.albedo[i] * light[i] * wall.relief + wall.sheen * key);
            WallPixel {
                rgb,
                luma: rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722,
            }
        })
        .collect()
}
fn grain(wall: &[Vec<WallPixel>; 3], x: usize) -> f32 {
    let left = x.saturating_sub(1);
    let right = (x + 1).min(wall[1].len() - 1);
    let sum: f32 = wall
        .iter()
        .map(|r| r[left].luma + r[x].luma + r[right].luma)
        .sum();
    ((wall[1][x].luma + 0.05) / (sum / 9. + 0.05)).clamp(0.6, 1.4)
}
const BLUR_RADIUS: usize = 4;
const ROWS: usize = 2 * BLUR_RADIUS + 1;
fn gaussian() -> [f32; ROWS] {
    let w = std::array::from_fn(|i| (-((i as f32 - 4.).powi(2)) / 8.).exp());
    let norm: f32 = w.iter().sum();
    w.map(|x| x / norm)
}
/// Keep only the nine rows needed for the two separable Gaussian passes.
struct Bloom {
    weights: [f32; ROWS],
    rows: [Vec<[f32; 3]>; ROWS],
    scene: [Vec<[f32; 3]>; ROWS],
}
impl Bloom {
    fn new(width: usize) -> Self {
        Self {
            weights: gaussian(),
            rows: std::array::from_fn(|_| vec![[0.; 3]; width]),
            scene: std::array::from_fn(|_| vec![[0.; 3]; width]),
        }
    }
    fn push(&mut self, y: usize, lit: &[[f32; 3]], emitted: &[[f32; 3]]) {
        self.scene[y % ROWS].copy_from_slice(lit);
        let row = &mut self.rows[y % ROWS];
        for (x, pixel) in row.iter_mut().enumerate() {
            *pixel = [0.; 3];
            for (i, w) in self.weights.iter().enumerate() {
                let sample = emitted[(x + i).saturating_sub(BLUR_RADIUS).min(emitted.len() - 1)];
                for c in 0..3 {
                    pixel[c] += sample[c] * w
                }
            }
        }
    }
    fn emit(&self, y: usize, height: usize, out: &mut Vec<u8>) {
        for (x, p) in self.scene[y % ROWS].iter().enumerate() {
            let mut rgb = *p;
            for (i, w) in self.weights.iter().enumerate() {
                let row = (y + i).saturating_sub(BLUR_RADIUS).min(height - 1);
                let blurred = self.rows[row % ROWS][x];
                for c in 0..3 {
                    rgb[c] += 0.65 * w * blurred[c]
                }
            }
            out.extend_from_slice(&opaque_rgba(rgb.map(tone)));
        }
    }
}
pub fn compose(
    raster: &LiveRaster,
    view: View,
    scene: Scene,
    work: Option<Bounds>,
    now: u32,
) -> Vec<u8> {
    let (lux, sun, light_z) = match scene.lighting {
        Lighting::Day => (1000, 6000, 0.88_f32),
        Lighting::Dusk => (500, 0, 0.40),
        Lighting::Night => (0, -6000, 0.75),
    };
    let mix = lighting_for_scene(lux, sun);
    let ambient = f32::from(mix.ambient_bps) / 10000.;
    let bloom = f32::from(mix.bloom_bps) / 10000.;
    let uv_mix = f32::from(mix.uv_bps) / 10000.;
    // The preview camera faces the wall. With unit L and V=N, (N·H)^32 = ((1+Lz)/2)^16.
    let spec_lobe = ((1. + light_z) * 0.5).powi(16);
    let base = lin(scene
        .wall_color
        .map_or(scene.material.natural(), WallColor::rgba));
    let layers: Vec<_> = raster.layers.iter().filter(|l| l.visible).collect();
    let (w, h) = (view.width as usize, view.height as usize);
    let mut blur =
        (bloom > 0. && layers.iter().any(|l| l.finish.material()[1] != 0)).then(|| Bloom::new(w));
    let mut out = Vec::with_capacity(w * h * 4);
    let mut wall = std::array::from_fn(|i| {
        wall_row(
            view,
            (i as u32).saturating_sub(1).min(view.height - 1),
            scene,
            work,
            base,
        )
    });
    let mut lit = vec![[0.; 3]; w];
    let mut emission = vec![[0.; 3]; w];
    for y in 0..h {
        for x in 0..w {
            let p = view.wall_at(x as u32, y as u32);
            let mut rgb = wall[1][x].rgb;
            let mut glow = [0.; 3];
            let mut texture = None;
            for l in &layers {
                let Some((color, surface)) = raster.sample(l.id, p, now) else {
                    continue;
                };
                let alpha = pigment_alpha(color[3], surface[3], uv_mix);
                if alpha == 0. {
                    continue;
                }
                let grain = *texture.get_or_insert_with(|| grain(&wall, x));
                let spec = (0.65 * f32::from(surface[1]) + 0.35 * f32::from(surface[0])) / 255.
                    * spec_lobe;
                let pulse = if l.finish == FinishF::Plasma {
                    0.875 + 0.125 * (std::f32::consts::TAU * (now % 2000) as f32 / 2000.).cos()
                } else {
                    1.
                };
                for i in 0..3 {
                    let pigment = f32::from(color[i]) / f32::from(color[3]);
                    rgb[i] = rgb[i] * (1. - alpha) + (pigment * grain * ambient + spec) * alpha;
                    glow[i] = glow[i] * (1. - alpha)
                        + pigment * alpha * f32::from(surface[2]) / 255. * bloom * pulse * 1.65;
                }
            }
            lit[x] = std::array::from_fn(|i| rgb[i] + glow[i]);
            emission[x] = glow;
        }
        if let Some(blur) = &mut blur {
            blur.push(y, &lit, &emission);
            if y >= BLUR_RADIUS {
                blur.emit(y - BLUR_RADIUS, h, &mut out)
            }
        } else {
            for rgb in &lit {
                out.extend_from_slice(&opaque_rgba(rgb.map(tone)));
            }
        }
        if y + 1 < h {
            wall.rotate_left(1);
            wall[2] = wall_row(view, ((y + 2).min(h - 1)) as u32, scene, work, base)
        }
    }
    if let Some(blur) = &blur {
        for y in h.saturating_sub(BLUR_RADIUS)..h {
            blur.emit(y, h, &mut out)
        }
    }
    out
}
#[cfg(kani)]
mod proofs {
    use super::*;
    #[kani::proof]
    fn tonemapped_channels_saturate_and_are_opaque() {
        // exp/pow accuracy is exercised by the scene pixel tests under Miri.
        let radiance: f32 = kani::any();
        if radiance <= 0. || radiance.is_nan() {
            assert_eq!(tone(radiance), 0.);
        }
        let rgb: [f32; 3] = kani::any();
        let pixel = opaque_rgba(rgb);
        assert_eq!(pixel[3], 255);
        for i in 0..3 {
            if rgb[i] <= 0. || rgb[i].is_nan() {
                assert_eq!(pixel[i], 0);
            }
            if rgb[i] >= 1. {
                assert_eq!(pixel[i], 255);
            }
        }
    }

    #[kani::proof]
    fn daylight_hides_uv_for_every_coverage() {
        let lux = kani::any();
        let elevation = kani::any();
        kani::assume(lux >= 1000 && elevation >= 6000);
        let mix = lighting_for_scene(lux, elevation);
        let alpha = pigment_alpha(kani::any(), 255, f32::from(mix.uv_bps) / 10000.);
        assert_eq!(alpha, 0.);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn work_bounds() -> Bounds {
        Bounds {
            min: Vec2::new(-0.5, 0.0),
            max: Vec2::new(0.5, 0.6),
        }
    }

    fn luminance(rgba: &[u8]) -> f32 {
        rgba.chunks(4)
            .map(|p| 0.2126 * p[0] as f32 + 0.7152 * p[1] as f32 + 0.0722 * p[2] as f32)
            .sum::<f32>()
            / (rgba.len() / 4) as f32
    }

    fn blank(view: View, scene: Scene) -> Vec<u8> {
        compose(&LiveRaster::default(), view, scene, Some(work_bounds()), 0)
    }

    fn scene(lighting: Lighting, material: Material) -> Scene {
        Scene {
            lighting,
            material,
            wall_color: None,
        }
    }

    #[test]
    fn distance_framing_follows_the_camera_fov() {
        let near = view_for(Some(work_bounds()), Framing::Distance(2.0), 400, 300);
        let far = view_for(Some(work_bounds()), Framing::Distance(8.0), 400, 300);
        let expected = 2.0 * 2.0 * (30f32).to_radians().tan();
        assert!((near.width_m() - expected).abs() < 1e-4);
        // 4x the distance -> the work spans 1/4 the pixels.
        assert!((far.m_per_px / near.m_per_px - 4.0).abs() < 1e-4);
        // Centered on the work.
        let c = near.wall_at(200, 150);
        assert!(c.x.abs() < near.m_per_px && (c.y - 0.3).abs() < near.m_per_px);
    }

    #[test]
    fn distance_is_clamped() {
        assert_eq!(clamp_distance(0.0), MIN_VIEW_DISTANCE_M);
        assert_eq!(clamp_distance(1e6), MAX_VIEW_DISTANCE_M);
        assert_eq!(clamp_distance(f32::NAN), DEFAULT_VIEW_DISTANCE_M);
    }

    #[test]
    fn fit_framing_contains_the_work_with_margin() {
        let v = view_for(Some(work_bounds()), Framing::FitWork, 300, 300);
        assert!(v.width_m() >= 1.0 * (1.0 + 2.0 * FIT_MARGIN) - 1e-4);
        assert!(v.left_u < -0.5 && v.top_v > 0.6);
        // Empty works still get a sane view.
        let e = view_for(None, Framing::FitWork, 100, 100);
        assert!(e.m_per_px > 0.0 && e.width_m() >= FIT_MIN_SIZE_M);
    }

    #[test]
    fn output_is_opaque_and_deterministic() {
        let view = view_for(Some(work_bounds()), Framing::Distance(3.0), 64, 48);
        let a = blank(view, scene(Lighting::Day, Material::Brick));
        assert_eq!(a.len(), 64 * 48 * 4);
        assert!(a.chunks(4).all(|p| p[3] == 255));
        assert_eq!(a, blank(view, scene(Lighting::Day, Material::Brick)));
    }

    #[test]
    fn studio_light_orders_bare_walls_and_emissive_paint_spills_outside_coverage() {
        use crate::canvas::Drawing;
        use crate::ffi::{LayerId, MarkF, MarkKindF, SprayCapF, StrokeF};
        use crate::live::Update;
        let dab = MarkF {
            kind: MarkKindF::Dab,
            u_m: 0.,
            v_m: 0.,
            side_mm: 70,
            up_mm: 70,
            down_mm: 70,
            flow_bps: 10000,
            softness_bps: 1200,
            offset_ms: 0,
        };
        for finish in [FinishF::UvNight, FinishF::NeonLuminous, FinishF::Plasma] {
            let mut layer = Drawing::base_layer();
            layer.finish = finish;
            let doc = Drawing {
                layers: vec![layer],
                strokes: vec![std::sync::Arc::new(StrokeF {
                    layer_id: LayerId::BASE,
                    cap: SprayCapF::NYFat,
                    color: ColorF {
                        r: 165,
                        g: 80,
                        b: 255,
                        a: 255,
                    },
                    start_ms: 0,
                    marks: vec![dab],
                })],
                ..Drawing::default()
            };
            let mut paint = LiveRaster::default();
            paint.update(&doc, Update::Rebuild, 0).unwrap();
            for framing in [
                Framing::Distance(3.),
                Framing::FitWork,
                Framing::Distance(6.),
            ] {
                let view = view_for(doc.bounds(), framing, 240, 180);
                for material in [Material::Concrete, Material::Brick, Material::MetalShutter] {
                    let render =
                        |r, light| compose(r, view, scene(light, material), doc.bounds(), 0);
                    let empty = LiveRaster::default();
                    let day = render(&empty, Lighting::Day);
                    let dusk = render(&empty, Lighting::Dusk);
                    let night = render(&empty, Lighting::Night);
                    for ((n, e), d) in night
                        .as_chunks::<4>()
                        .0
                        .iter()
                        .zip(dusk.as_chunks::<4>().0)
                        .zip(day.as_chunks::<4>().0)
                    {
                        assert!(luminance(n) < luminance(e) && luminance(e) < luminance(d));
                    }
                    if finish == FinishF::UvNight {
                        assert_eq!(render(&paint, Lighting::Day), day);
                    }
                    let lit = render(&paint, Lighting::Night);
                    let center = (90 * 240 + 120) * 4;
                    if finish == FinishF::UvNight
                        && matches!(framing, Framing::Distance(m) if m == 3.)
                        && material == Material::Concrete
                    {
                        // The paint center and unpainted edge independently exercise emission and spill.
                        for (dx, reference) in [(0, [237u8, 162, 254]), (6, [106, 78, 132])] {
                            let offset = center + dx * 4;
                            for (actual, expected) in lit[offset..offset + 3].iter().zip(reference) {
                                assert!(actual.abs_diff(expected) <= 1, "night UV at x+{dx}: {actual} vs {expected}");
                            }
                        }
                    }
                    assert!(
                        luminance(&lit[center..center + 4])
                            > luminance(&night[center..center + 4]) + 25.
                    );
                    assert!(
                        (121..160).any(|x| {
                            let i = (90 * 240 + x) * 4;
                            paint
                                .sample(LayerId::BASE, view.wall_at(x as u32, 90), 0)
                                .is_none()
                                && lit[i + 2] > night[i + 2].saturating_add(3)
                        }),
                        "missing spill for {finish:?} at {framing:?}"
                    );
                }
            }
        }
    }

    #[test]
    fn night_is_darker_than_day_and_lit_under_the_street_light() {
        let view = view_for(Some(work_bounds()), Framing::Distance(6.0), 120, 90);
        let day = blank(view, scene(Lighting::Day, Material::Concrete));
        let night = blank(view, scene(Lighting::Night, Material::Concrete));
        assert!(luminance(&night) < luminance(&day) * 0.7);
        // Pool of light above the work vs. the dark bottom corner.
        let px = |img: &[u8], x: u32, y: u32| img[((y * 120 + x) * 4) as usize];
        let light_x = ((0.0 - view.left_u) / view.m_per_px) as u32;
        let light_y = ((view.top_v - (0.6 + STREETLIGHT_ABOVE_M)) / view.m_per_px) as u32;
        assert!(px(&night, light_x, light_y) > px(&night, 2, 88).saturating_add(60));
    }

    #[test]
    fn dusk_rakes_from_the_left() {
        let view = view_for(None, Framing::Distance(3.0), 100, 20);
        let img = blank(view, scene(Lighting::Dusk, Material::Concrete));
        let left: f32 = luminance(&img[..(20 * 4)]);
        let right: f32 = luminance(&img[(80 * 4)..(100 * 4)]);
        assert!(left > right);
    }

    #[test]
    fn no_wall_color_keeps_the_material_color() {
        let view = View::centered(Vec2::new(0.0, 0.0), 0.01, 16, 16);
        let layer = LiveRaster::default();
        let s = |wall_color| Scene {
            lighting: Lighting::Day,
            material: Material::Brick,
            wall_color,
        };
        let natural = compose(&layer, view, s(None), None, 0);
        // Brick is red-brown on its own; every recolor replaces that.
        let red_lead = |img: &[u8]| {
            img.chunks(4)
                .map(|p| p[0] as i32 - p[2] as i32)
                .sum::<i32>()
                / 256
        };
        assert!(red_lead(&natural) > 40);
        for &c in WALL_COLORS {
            let recolored = compose(&layer, view, s(Some(c)), None, 0);
            assert_ne!(recolored, natural, "{c:?}");
            assert!(red_lead(&recolored) < red_lead(&natural), "{c:?}");
        }
    }

    #[test]
    fn shutter_has_horizontal_ribs_and_concrete_grain() {
        let view = View::centered(Vec2::new(0.0, 0.0), 0.004, 4, 100);
        let img = blank(view, scene(Lighting::Day, Material::MetalShutter));
        let rows: Vec<i32> = (0..100).map(|y| img[(y * 4 * 4) as usize] as i32).collect();
        let span = rows.iter().max().unwrap() - rows.iter().min().unwrap();
        assert!(span > 20, "rib contrast {span}");
        // Along a rib (same row), the shutter is uniform.
        let row = &img[..16];
        assert!((row[0] as i32 - row[8] as i32).abs() < 8);

        let view = View::centered(Vec2::new(0.0, 0.0), 0.002, 64, 1);
        let img = blank(view, scene(Lighting::Day, Material::Concrete));
        let vals: Vec<i32> = img.chunks(4).map(|p| p[0] as i32).collect();
        assert!(vals.iter().max().unwrap() - vals.iter().min().unwrap() > 8);
    }

    #[test]
    fn mortar_is_recessed_against_brick() {
        let s = Material::Brick;
        let base = lin(s.natural());
        let mortar = s.surface(Vec2::new(0.1, 0.004), base);
        let brick = s.surface(Vec2::new(0.1, 0.04), base);
        assert!(mortar.relief < brick.relief);
    }
}
