//! Shared wall-space rasterizer for live, virtual, scene and replay.
use crate::ffi::{ColorF, MarkF, MarkKindF};
use crate::math::Vec2;

/// Maps output pixels to wall-local meters (u right, v up).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct View {
    pub width: u32,
    pub height: u32,
    /// Wall coordinates of the image's top-left corner.
    pub left_u: f32,
    pub top_v: f32,
    /// Wall meters per pixel (square pixels).
    pub m_per_px: f32,
}

impl View {
    /// A view of `width` x `height` pixels centered on `center` covering
    /// `m_per_px` meters per pixel.
    pub fn centered(center: Vec2, m_per_px: f32, width: u32, height: u32) -> Self {
        Self {
            width,
            height,
            left_u: center.x - m_per_px * width as f32 * 0.5,
            top_v: center.y + m_per_px * height as f32 * 0.5,
            m_per_px,
        }
    }

    /// Wall position of a pixel center.
    pub fn wall_at(&self, x: u32, y: u32) -> Vec2 {
        Vec2::new(
            self.left_u + (x as f32 + 0.5) * self.m_per_px,
            self.top_v - (y as f32 + 0.5) * self.m_per_px,
        )
    }

    pub fn width_m(&self) -> f32 {
        self.width as f32 * self.m_per_px
    }

    pub fn height_m(&self) -> f32 {
        self.height as f32 * self.m_per_px
    }

    /// Pixel rectangle (x0..x1, y0..y1, exclusive ends) covering a wall
    /// rectangle, clipped to the image. `None` when fully outside.
    pub(crate) fn pixel_box(
        &self,
        min_u: f32,
        max_u: f32,
        min_v: f32,
        max_v: f32,
    ) -> Option<(u32, u32, u32, u32)> {
        let fx0 = ((min_u - self.left_u) / self.m_per_px).floor() - 1.0;
        let fx1 = ((max_u - self.left_u) / self.m_per_px).ceil() + 1.0;
        let fy0 = ((self.top_v - max_v) / self.m_per_px).floor() - 1.0;
        let fy1 = ((self.top_v - min_v) / self.m_per_px).ceil() + 1.0;
        let (w, h) = (self.width as f32, self.height as f32);
        if !(fx1 > 0.0 && fy1 > 0.0 && fx0 < w && fy0 < h) {
            return None;
        }
        Some((
            fx0.max(0.0) as u32,
            fx1.min(w) as u32,
            fy0.max(0.0) as u32,
            fy1.min(h) as u32,
        ))
    }
}
/// sRGB-encoded 0..1 -> linear light.
pub fn srgb_to_linear(c: f32) -> f32 {
    if c <= 0.04045 {
        c / 12.92
    } else {
        ((c + 0.055) / 1.055).powf(2.4)
    }
}

/// Linear light -> sRGB-encoded 0..1.
pub fn linear_to_srgb(c: f32) -> f32 {
    let c = c.clamp(0.0, 1.0);
    if c <= 0.003_130_8 {
        c * 12.92
    } else {
        1.055 * c.powf(1.0 / 2.4) - 0.055
    }
}

/// Paint color in linear light plus its straight alpha.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Paint {
    pub rgb: [f32; 3],
    pub alpha: f32,
}

impl From<ColorF> for Paint {
    fn from(c: ColorF) -> Self {
        Self {
            rgb: [
                srgb_to_linear(c.r as f32 / 255.0),
                srgb_to_linear(c.g as f32 / 255.0),
                srgb_to_linear(c.b as f32 / 255.0),
            ],
            alpha: c.a as f32 / 255.0,
        }
    }
}

/// Applies the same physical mark at pixel centers, regardless of target or tile.
pub fn visit_mark<E>(
    view: View,
    m: &MarkF,
    mut visit: impl FnMut(u32, u32, f32) -> Result<(), E>,
) -> Result<(), E> {
    let bounds = m.bounds();
    let Some((x0, x1, y0, y1)) =
        view.pixel_box(bounds.min.x, bounds.max.x, bounds.min.y, bounds.max.y)
    else {
        return Ok(());
    };
    for y in y0..y1 {
        for x in x0..x1 {
            let p = view.wall_at(x, y);
            let u = (p.x - m.u_m) * 1000.;
            let v = (p.y - m.v_m) * 1000.;
            let coverage = if m.kind == MarkKindF::Drip {
                f32::from(
                    u.abs() <= f32::from(m.side_mm) * 0.5 && v <= 0. && v >= -f32::from(m.down_mm),
                )
            } else {
                let side = u / f32::from(m.side_mm);
                let height = v / f32::from(if v >= 0. { m.up_mm } else { m.down_mm });
                let r = (side * side + height * height).sqrt();
                if m.softness_bps == 0 {
                    f32::from(r <= 1.)
                } else {
                    ((1. - r) * 10000. / f32::from(m.softness_bps)).clamp(0., 1.)
                }
            };
            let alpha = coverage * f32::from(m.flow_bps) / 10000.;
            if alpha > 0. {
                visit(x, y, alpha)?
            }
        }
    }
    Ok(())
}
pub fn clamp_premultiplied(rgb: [u8; 3], alpha: u8) -> [u8; 4] {
    [
        rgb[0].min(alpha),
        rgb[1].min(alpha),
        rgb[2].min(alpha),
        alpha,
    ]
}
/// Subpixel deposits may be individually smaller than one RGBA8 level.
pub fn over(dst: [u16; 4], paint: Paint, alpha: f32) -> [u16; 4] {
    let a = (alpha * paint.alpha).clamp(0., 1.);
    std::array::from_fn(|i| {
        let source = if i == 3 { 1. } else { paint.rgb[i] };
        (source * 65535. * a + f32::from(dst[i]) * (1. - a)).round() as u16
    })
}
pub fn rgba8(color: [u16; 4]) -> [u8; 4] {
    // A thin pigment film has visible optical coverage even when its deposited mass
    // is below one output level. Apply the monotone toe once, after all deposits.
    let a = f32::from(color[3]) / 65535.;
    let thin = (1. - a / 0.08).max(0.);
    let gain = 1. + 2. * thin * thin;
    let [r, g, b, a] = color.map(|v| (f32::from(v) * gain / 257.).round() as u8);
    clamp_premultiplied([r, g, b], a)
}
#[cfg(test)]
#[test]
fn thin_film_coverage_is_applied_after_accumulation() {
    assert_eq!(rgba8([100, 75, 25, 100]), [1, 1, 0, 1]);
    assert_eq!(rgba8([2621, 1311, 0, 2621]), [15, 8, 0, 15]);
    assert_eq!(rgba8([6554, 3277, 0, 6554]), [26, 13, 0, 26]);
}

#[cfg(kani)]
mod proofs {
    #[kani::proof]
    fn premultiplied_channels_are_bounded() {
        let a = kani::any();
        let p = super::clamp_premultiplied(kani::any(), a);
        assert!(p[0] <= a && p[1] <= a && p[2] <= a && p[3] == a);
    }
}
