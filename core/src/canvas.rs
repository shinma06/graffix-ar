//! The canonical, wall-local drawing. Stroke order in memory is its wire ordinal.
use crate::ffi::*;
use crate::math::{PlaneFrame, Vec2, Vec3};
use crate::scene::Bounds;
use std::sync::Arc;

pub const MAX_LAYERS: usize = 32;
pub const MAX_STROKES: usize = 4096;
pub const MAX_MARKS: usize = 1 << 20;

pub struct StrokeTiming {
    pub start_ms: u32,
    pub last_offset_ms: u32,
}
impl StrokeTiming {
    pub fn end_ms(&self) -> u32 {
        let last = self.last_offset_ms;
        graffix_verified::smoke::bounded_u32_add(self.start_ms, last)
    }
}
impl StrokeF {
    pub fn at(&self, offset: u32) -> u32 {
        StrokeTiming {
            start_ms: self.start_ms,
            last_offset_ms: offset,
        }
        .end_ms()
    }
    pub fn end(&self) -> u32 {
        self.at(self.marks.last().map_or(0, |m| m.offset_ms))
    }
}
impl MarkF {
    pub fn bounds(&self) -> Bounds {
        let side = f32::from(self.side_mm)
            * if self.kind == MarkKindF::Drip {
                0.0005
            } else {
                0.001
            };
        Bounds {
            min: Vec2::new(self.u_m - side, self.v_m - f32::from(self.down_mm) * 0.001),
            max: Vec2::new(self.u_m + side, self.v_m + f32::from(self.up_mm) * 0.001),
        }
    }
}
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Drawing {
    pub layers: Vec<LayerF>,
    pub strokes: Vec<Arc<StrokeF>>,
    pub created_at_ms: u64,
    pub canvas_ms: u32,
    pub title: String,
}
impl Drawing {
    pub fn base_layer() -> LayerF {
        LayerF {
            id: LayerId::BASE,
            role: RoleF::Base,
            finish: FinishF::Matte,
            visible: true,
        }
    }
    pub fn bounds(&self) -> Option<Bounds> {
        self.strokes
            .iter()
            .flat_map(|s| s.marks.iter().map(MarkF::bounds))
            .reduce(Bounds::union)
    }
    pub fn mark_count(&self) -> usize {
        self.strokes.iter().map(|s| s.marks.len()).sum()
    }
    pub fn layer(&self, id: LayerId) -> Result<&LayerF, CoreError> {
        self.layers
            .iter()
            .find(|l| l.id == id)
            .ok_or(CoreError::InvalidInput)
    }
}
pub fn local_frame() -> PlaneFrame {
    PlaneFrame::new(Vec3::ZERO, Vec3::new(0., 0., 1.), Vec3::new(1., 0., 0.))
}
impl From<PlaneFrame> for CanvasFrameF {
    fn from(f: PlaneFrame) -> Self {
        Self {
            origin: f.origin.into(),
            axis_u: f.u.into(),
            axis_v: f.v.into(),
            normal: f.normal.into(),
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn timestamp_matches_verified_add_at_boundaries() {
        for start_ms in [0, 1, u32::MAX - 1, u32::MAX] {
            for last_offset_ms in [0, 1, 2, u32::MAX] {
                assert_eq!(
                    StrokeTiming {
                        start_ms,
                        last_offset_ms
                    }
                    .end_ms(),
                    graffix_verified::smoke::bounded_u32_add(start_ms, last_offset_ms)
                );
            }
        }
    }
}
