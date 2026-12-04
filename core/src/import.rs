//! Read-only import of installed drawings. The canonical reader never calls this path.
use crate::canvas::{Drawing, MAX_MARKS, MAX_STROKES};
use crate::ffi::*;
use crate::math::Vec3;
use crate::serialize::{self, corrupt, Reader, FILE_LIMIT};
use std::sync::Arc;

#[derive(Clone, Debug, uniffi::Record)]
pub struct ImportedCanvasF {
    pub canonical: Vec<u8>,
    pub has_recorded_timing: bool,
    pub source_frame: Option<CanvasFrameF>,
}
fn coord(r: &mut Reader) -> Result<f32, CoreError> {
    let v = r.f32()?;
    if v.abs() <= 1000. {
        Ok(v)
    } else {
        Err(corrupt("coordinate"))
    }
}
fn unit(v: f32) -> Result<u16, CoreError> {
    if (0.0..=1.).contains(&v) {
        Ok((v * 10000.).round() as u16)
    } else {
        Err(corrupt("paint coefficient"))
    }
}
fn mm(v: f32, limit: u16) -> Result<u16, CoreError> {
    let m = (v * 1000.).round();
    if (1.0..=f32::from(limit)).contains(&m) {
        Ok(m as u16)
    } else {
        Err(CoreError::UnsupportedSchema)
    }
}
fn vector(r: &mut Reader) -> Result<Vec3, CoreError> {
    let v = Vec3::new(r.f32()?, r.f32()?, r.f32()?);
    if v.is_finite() {
        Ok(v)
    } else {
        Err(corrupt("frame"))
    }
}
#[uniffi::export]
pub fn import_installed_canvas(
    bytes: Vec<u8>,
    title: String,
) -> Result<ImportedCanvasF, CoreError> {
    if !(28..=FILE_LIMIT).contains(&bytes.len()) {
        return Err(corrupt("source length"));
    }
    let (body, crc) = bytes.split_at(bytes.len() - 4);
    if serialize::crc32(body).to_le_bytes() != crc {
        return Err(corrupt("source CRC"));
    }
    let mut r = Reader::new(body);
    if r.u32()? != 0x47465843 {
        return Err(corrupt("source magic"));
    }
    let layout = r.u16()?;
    if !(1..=3).contains(&layout) {
        return Err(CoreError::UnsupportedSchema);
    }
    let header = r.u16()?;
    if header < 20 {
        return Err(corrupt("source header"));
    }
    let created_at_ms = r.u64()?.checked_mul(1000).ok_or(CoreError::InvalidInput)?;
    let frame_flag = r.u8()?;
    r.bytes(3)?;
    r.bytes(u32::from(header - 20))?;
    let source_frame = match frame_flag {
        0 => None,
        1 => {
            let origin = vector(&mut r)?;
            let u = vector(&mut r)?;
            let v = vector(&mut r)?;
            const TOLERANCE: f32 = 0.001;
            if (u.len() - 1.).abs() > TOLERANCE
                || (v.len() - 1.).abs() > TOLERANCE
                || u.dot(v).abs() > TOLERANCE
            {
                return Err(corrupt("source axes"));
            }
            let n = u.cross(v).normalized();
            Some(CanvasFrameF {
                origin: origin.into(),
                axis_u: u.into(),
                axis_v: v.into(),
                normal: n.into(),
            })
        }
        _ => return Err(corrupt("source frame flag")),
    };
    let count = r.u32()? as usize;
    if count > MAX_STROKES {
        return Err(corrupt("source stroke count"));
    }
    let mut d = Drawing {
        title,
        created_at_ms,
        ..Drawing::default()
    };
    let mut total = 0;
    let mut recorded = true;
    for _ in 0..count {
        let palette = r.u8()?;
        let flags = r.u8()?;
        r.bytes(2)?;
        if palette as usize >= crate::palette::PALETTE.len() || flags > 1 {
            return Err(corrupt("source stroke"));
        }
        let n = r.u32()?;
        r.require(n, if layout == 1 { 16 } else { 36 })?;
        if n as usize > MAX_MARKS - total {
            return Err(corrupt("source mark count"));
        }
        total += n as usize;
        let mut marks = Vec::with_capacity(n as usize);
        for _ in 0..n {
            let u_m = coord(&mut r)?;
            let v_m = coord(&mut r)?;
            let side_mm = mm(r.f32()?, 4096)?;
            let (up_mm, flow_bps, softness_bps) = if layout == 1 {
                (side_mm, unit(r.f32()?)?, 5000)
            } else {
                let up = mm(r.f32()?, 4096)?;
                let rotation = r.f32()?;
                let gradient = (r.f32()?, r.f32()?);
                if !rotation.is_finite()
                    || gradient != (0., 0.)
                    || (rotation != 0. && side_mm != up)
                {
                    return Err(CoreError::UnsupportedSchema);
                }
                (up, unit(r.f32()?)?, unit(r.f32()?)?)
            };
            marks.push(MarkF {
                kind: MarkKindF::Dab,
                offset_ms: 0,
                u_m,
                v_m,
                side_mm,
                up_mm,
                down_mm: up_mm,
                flow_bps,
                softness_bps,
            });
        }
        if layout >= 2 {
            let drips = r.u32()?;
            r.require(drips, 20)?;
            if drips as usize > MAX_MARKS - total {
                return Err(corrupt("source drip count"));
            }
            total += drips as usize;
            for _ in 0..drips {
                marks.push(MarkF {
                    kind: MarkKindF::Drip,
                    offset_ms: 0,
                    u_m: coord(&mut r)?,
                    v_m: coord(&mut r)?,
                    down_mm: mm(r.f32()?, 70)?,
                    side_mm: mm(r.f32()?, 4)?,
                    up_mm: 0,
                    flow_bps: unit(r.f32()?)?,
                    softness_bps: 0,
                });
            }
        }
        let mut start = d.canvas_ms;
        if layout == 3 && flags == 1 {
            start = r.u32()?;
            {
                let (dabs, drips) = marks.split_at_mut(n as usize);
                for seq in [dabs, drips] {
                    let mut prev = 0;
                    for mark in seq {
                        let offset = r.u32()?;
                        if offset < prev {
                            return Err(corrupt("source time order"));
                        }
                        mark.offset_ms = offset;
                        prev = offset;
                    }
                }
            }
            marks.sort_by_key(|m| m.offset_ms);
        } else {
            recorded = false;
            if !d.strokes.is_empty() {
                start = start.saturating_add(250)
            }
            for (i, m) in marks.iter_mut().enumerate() {
                m.offset_ms = (i.min(n.saturating_sub(1) as usize) * 16) as u32;
            }
        }
        if marks.is_empty() {
            continue;
        }
        let s = StrokeF {
            layer_id: LayerId::BASE,
            start_ms: start,
            cap: SprayCapF::NYFat,
            color: crate::palette::color(palette),
            marks,
        };
        d.canvas_ms = d.canvas_ms.max(s.end());
        d.strokes.push(Arc::new(s));
    }
    if r.remaining() != 0 {
        return Err(corrupt("source trailing bytes"));
    }
    if !d.strokes.is_empty() {
        d.layers.push(Drawing::base_layer())
    }
    let canonical = serialize::encode(&d)?;
    serialize::decode(&canonical)?;
    Ok(ImportedCanvasF {
        canonical,
        has_recorded_timing: recorded,
        source_frame,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    // Historical test bytes are assembled separately from both readers. Keep the source buffer for retry.
    fn installed(layout: u16, rotation: f32) -> Vec<u8> {
        let mut bytes = vec![0x43, 0x58, 0x46, 0x47];
        bytes.extend(layout.to_le_bytes());
        bytes.extend(20_u16.to_le_bytes());
        bytes.extend(42_u64.to_le_bytes());
        bytes.extend([0; 4]);
        bytes.extend(1_u32.to_le_bytes());
        bytes.extend([3, u8::from(layout == 3), 0, 0]);
        bytes.extend(2_u32.to_le_bytes());
        for u in [0.125_f32, 0.25] {
            for v in [u, 0.0625, 0.02] {
                bytes.extend(v.to_le_bytes())
            }
            if layout >= 2 {
                for v in [0.025, rotation, 0., 0.] {
                    bytes.extend(v.to_le_bytes())
                }
            }
            bytes.extend(0.75_f32.to_le_bytes());
            if layout >= 2 {
                bytes.extend(0.5_f32.to_le_bytes())
            }
        }
        if layout >= 2 {
            bytes.extend(0_u32.to_le_bytes())
        }
        if layout == 3 {
            for t in [123_u32, 0, 250] {
                bytes.extend(t.to_le_bytes())
            }
        }
        bytes.extend(serialize::crc32(&bytes).to_le_bytes());
        bytes
    }
    #[test]
    fn legacy_frame_requires_orthonormal_finite_axes() {
        for (u, v, valid) in [
            ([1., 0., 0.], [0., 0.9999, 0.], true),
            ([1e30, 0., 0.], [0., 1e30, 0.], false),
            ([3., 0., 0.], [1., 0.001, 0.], false),
            ([1., 0., 0.], [0.6, 0.8, 0.], false),
            ([f32::NAN, 0., 0.], [0., 1., 0.], false),
        ] {
            let mut bytes = installed(3, 0.);
            bytes.truncate(bytes.len() - 4);
            bytes[16] = 1;
            bytes.splice(
                20..20,
                [0.; 3]
                    .into_iter()
                    .chain(u)
                    .chain(v)
                    .flat_map(f32::to_le_bytes),
            );
            bytes.extend(serialize::crc32(&bytes).to_le_bytes());
            assert_eq!(import_installed_canvas(bytes, String::new()).is_ok(), valid);
        }
    }
    #[test]
    fn imported_dab_preserves_the_installed_footprint_and_center_opacity() {
        let view =
            crate::raster::View::centered(crate::math::Vec2::new(0.125, 0.0625), 0.002, 35, 35);
        for layout in 1..=3 {
            let result = import_installed_canvas(installed(layout, 0.), String::new()).unwrap();
            let drawing = serialize::decode(&result.canonical).unwrap();
            let mut alpha = vec![0.; (view.width * view.height) as usize];
            crate::raster::visit_mark(view, &drawing.strokes[0].marks[0], |x, y, value| {
                alpha[(y * view.width + x) as usize] = value;
                Ok::<_, ()>(())
            })
            .unwrap();
            let radius_v = if layout == 1 { 0.020 } else { 0.025 };
            for y in 0..view.height {
                for x in 0..view.width {
                    let point = view.wall_at(x, y);
                    let radius = ((point.x - 0.125) / 0.020).powi(2)
                        + ((point.y - 0.0625) / radius_v).powi(2);
                    // The original gradient went to zero at this ellipse. Ignore
                    // samples exactly on its floating-point boundary.
                    if (radius - 1.).abs() > 1e-5 {
                        assert_eq!(alpha[(y * view.width + x) as usize] > 0., radius < 1.);
                    }
                }
            }
            assert!((alpha[(17 * view.width + 17) as usize] - 0.75).abs() < 1e-5);
        }
    }
    #[test]
    fn source_preserved_and_import_is_repeatable() {
        for layout in 1..=3 {
            let source = installed(layout, 0.);
            assert!(serialize::decode(&source).is_err());
            let a = import_installed_canvas(source.clone(), "保存作品".into()).unwrap();
            let b = import_installed_canvas(source.clone(), "保存作品".into()).unwrap();
            assert_eq!(a.canonical, b.canonical);
            assert_eq!(a.has_recorded_timing, layout == 3);
            let d = serialize::decode(&a.canonical).unwrap();
            assert_eq!(d.created_at_ms, 42000);
            let s = &d.strokes[0];
            assert_eq!(s.color, crate::palette::color(3));
            assert_eq!(s.marks.len(), 2);
            for (i, m) in s.marks.iter().enumerate() {
                assert_eq!(
                    (m.u_m, m.v_m, m.side_mm, m.flow_bps),
                    ([0.125, 0.25][i], 0.0625, 20, 7500)
                )
            }
            assert_eq!(d.canvas_ms, if layout == 3 { 373 } else { 16 });
            assert!(
                import_installed_canvas(source[..source.len() - 1].to_vec(), "".into()).is_err()
            );
        }
        assert!(matches!(
            import_installed_canvas(installed(2, 0.5), "".into()),
            Err(CoreError::UnsupportedSchema)
        ));
    }
}
