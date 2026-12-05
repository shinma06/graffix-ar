//! Single GFXC container. All reads stay inside a bounded TLV cursor.
use crate::canvas::{Drawing, MAX_LAYERS, MAX_MARKS, MAX_STROKES};
use crate::ffi::*;
use graffix_verified::gfxc_codec;
use std::sync::Arc;

const MAGIC: [u8; 4] = 0x47465843_u32.to_le_bytes();
pub const FILE_LIMIT: usize = 64 << 20;
pub fn take_end(cursor: u32, len: u32, limit: u32) -> Option<u32> {
    gfxc_codec::take(cursor, len, limit)
}
pub fn checked_block_len(count: u32, stride: u32, limit: u32) -> Option<u32> {
    gfxc_codec::block_len(count, stride, limit)
}

pub(crate) fn corrupt(reason: &str) -> CoreError {
    CoreError::CorruptData(reason.to_owned())
}
type Result<T> = std::result::Result<T, CoreError>;

pub(crate) struct Reader<'a> {
    data: &'a [u8],
    pos: u32,
}
impl<'a> Reader<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self { data, pos: 0 }
    }
    fn limit(&self) -> u32 {
        self.data.len() as u32
    }
    pub fn remaining(&self) -> u32 {
        self.limit() - self.pos
    }
    pub fn require(&self, count: u32, stride: u32) -> Result<u32> {
        checked_block_len(count, stride, self.remaining()).ok_or_else(|| corrupt("block length"))
    }
    pub fn bytes(&mut self, len: u32) -> Result<&'a [u8]> {
        let end =
            take_end(self.pos, len, self.limit()).ok_or_else(|| corrupt("truncated block"))?;
        let bytes = &self.data[self.pos as usize..end as usize];
        self.pos = end;
        Ok(bytes)
    }
    pub fn u8(&mut self) -> Result<u8> {
        Ok(self.bytes(1)?[0])
    }
    pub fn u16(&mut self) -> Result<u16> {
        Ok(u16::from_le_bytes(self.bytes(2)?.try_into().unwrap()))
    }
    pub fn u32(&mut self) -> Result<u32> {
        Ok(u32::from_le_bytes(self.bytes(4)?.try_into().unwrap()))
    }
    pub fn u64(&mut self) -> Result<u64> {
        Ok(u64::from_le_bytes(self.bytes(8)?.try_into().unwrap()))
    }
    pub fn f32(&mut self) -> Result<f32> {
        Ok(f32::from_bits(self.u32()?))
    }
    fn chunk(&mut self, tag: u8) -> Result<Self> {
        if self.u8()? != tag {
            return Err(corrupt("chunk order"));
        }
        let len = self.u32()?;
        Ok(Self::new(self.bytes(len)?))
    }
    fn finish(self) -> Result<()> {
        if self.remaining() == 0 {
            Ok(())
        } else {
            Err(corrupt("trailing bytes"))
        }
    }
}
pub fn valid_title(s: &str) -> bool {
    s.len() <= 256 && !s.bytes().any(|c| c < 32 || c == 127)
}
pub fn valid_mark(m: &MarkF) -> bool {
    let width = 1..=4096;
    let shape = match m.kind {
        MarkKindF::Dab => {
            width.contains(&m.side_mm) && width.contains(&m.up_mm) && width.contains(&m.down_mm)
        }
        MarkKindF::Drip => {
            (1..=4).contains(&m.side_mm)
                && m.up_mm == 0
                && (1..=70).contains(&m.down_mm)
                && m.softness_bps == 0
        }
        MarkKindF::Mist => (m.side_mm, m.up_mm, m.down_mm, m.softness_bps) == (1, 1, 1, 0),
    };
    shape
        && m.flow_bps <= 10000
        && m.softness_bps <= 10000
        && m.u_m.abs() <= 1000.
        && m.v_m.abs() <= 1000.
}
fn read_mark(r: &mut Reader) -> Result<MarkF> {
    let kind = match r.u8()? {
        0 => MarkKindF::Dab,
        1 => MarkKindF::Drip,
        2 => MarkKindF::Mist,
        _ => return Err(corrupt("mark kind")),
    };
    let m = MarkF {
        kind,
        offset_ms: r.u32()?,
        u_m: r.f32()?,
        v_m: r.f32()?,
        side_mm: r.u16()?,
        up_mm: r.u16()?,
        down_mm: r.u16()?,
        flow_bps: r.u16()?,
        softness_bps: r.u16()?,
    };
    if !valid_mark(&m)
        || [m.u_m, m.v_m]
            .iter()
            .any(|v| v.to_bits() == (-0.0f32).to_bits())
    {
        return Err(corrupt("mark shape/coordinate"));
    }
    Ok(m)
}
fn checksum_offset(len: usize) -> Option<usize> {
    (16..=FILE_LIMIT).contains(&len).then(|| len - 4)
}

pub fn decode(bytes: &[u8]) -> Result<Drawing> {
    let end = checksum_offset(bytes.len()).ok_or_else(|| corrupt("file length"))?;
    let (body, checksum) = bytes.split_at(end);
    let mut r = Reader::new(body);
    if r.bytes(4)? != MAGIC {
        return Err(corrupt("magic"));
    }
    let schema = r.u8()?;
    if r.u8()? != 0xa5 {
        return Err(corrupt("container"));
    }
    if schema != 1 {
        return Err(CoreError::UnsupportedSchema);
    }
    if r.u16()? != 0 || r.u32()? != r.remaining() {
        return Err(corrupt("header length"));
    }
    if crc32(body).to_le_bytes() != checksum {
        return Err(corrupt("CRC"));
    }
    let mut layers = r.chunk(1)?;
    let mut finishes = r.chunk(2)?;
    let mut meta = r.chunk(3)?;
    r.finish()?;
    let created_at_ms = meta.u64()?;
    let canvas_ms = meta.u32()?;
    let n = meta.u16()?;
    let title = std::str::from_utf8(meta.bytes(n.into())?).map_err(|_| corrupt("UTF-8"))?;
    if !valid_title(title) {
        return Err(corrupt("title"));
    }
    meta.finish()?;
    let mut doc = Drawing {
        created_at_ms,
        canvas_ms,
        title: title.to_string(),
        ..Drawing::default()
    };
    let count = layers.u8()? as usize;
    if count > MAX_LAYERS {
        return Err(corrupt("layer count"));
    }
    layers.require(count as u32, 8)?;
    let mut used = [false; 6];
    let mut strokes = Vec::new();
    let mut mark_total = 0usize;
    for _ in 0..count {
        let id = LayerId::try_from(u32::from(layers.u8()?)).map_err(|_| corrupt("layer id"))?;
        if doc.layers.iter().any(|l| l.id == id) {
            return Err(corrupt("duplicate layer"));
        }
        let role = *RoleF::ALL
            .get(layers.u8()? as usize)
            .ok_or_else(|| corrupt("role"))?;
        let visible = match layers.u8()? {
            0 => false,
            1 => true,
            _ => return Err(corrupt("visibility")),
        };
        let finish = *FinishF::ALL
            .get(layers.u8()? as usize)
            .ok_or_else(|| corrupt("finish"))?;
        used[finish as usize] = true;
        doc.layers.push(LayerF {
            id,
            role,
            visible,
            finish,
        });
        let n = layers.u32()?;
        layers.require(n, 39)?;
        if n as usize > MAX_STROKES - strokes.len() {
            return Err(corrupt("stroke count"));
        }
        let mut prev = None;
        for _ in 0..n {
            let ordinal = layers.u32()?;
            if prev.is_some_and(|p| ordinal <= p) {
                return Err(corrupt("layer ordinal order"));
            }
            prev = Some(ordinal);
            let start_ms = layers.u32()?;
            let cap = *SprayCapF::ALL
                .get(layers.u8()? as usize)
                .ok_or_else(|| corrupt("cap"))?;
            let color = ColorF {
                r: layers.u8()?,
                g: layers.u8()?,
                b: layers.u8()?,
                a: 255,
            };
            let count = layers.u32()?;
            layers.require(count, 23)?;
            if count == 0 || count as usize > MAX_MARKS - mark_total {
                return Err(corrupt("mark count"));
            }
            mark_total += count as usize;
            let mut marks = Vec::with_capacity(count as usize);
            let mut previous = 0;
            for _ in 0..count {
                let m = read_mark(&mut layers)?;
                if m.offset_ms < previous {
                    return Err(corrupt("mark time"));
                }
                previous = m.offset_ms;
                marks.push(m);
            }
            let stroke = StrokeF {
                layer_id: id,
                start_ms,
                cap,
                color,
                marks,
            };
            if stroke.end() > canvas_ms {
                return Err(corrupt("canvas clock"));
            }
            strokes.push((ordinal, Arc::new(stroke)));
        }
    }
    layers.finish()?;
    let n = finishes.u8()?;
    let ids = finishes.bytes(n.into())?;
    if !ids
        .iter()
        .copied()
        .eq((0_u8..6).filter(|&i| used[i as usize]))
    {
        return Err(corrupt("finish set"));
    }
    finishes.finish()?;
    strokes.sort_unstable_by_key(|s| s.0);
    let mut previous = 0;
    for (index, (ordinal, stroke)) in strokes.into_iter().enumerate() {
        if index != ordinal as usize || stroke.start_ms < previous {
            return Err(corrupt("stroke order"));
        }
        previous = stroke.start_ms;
        doc.strokes.push(stroke);
    }
    Ok(doc)
}
fn chunk(out: &mut Vec<u8>, tag: u8, value: &[u8]) {
    out.push(tag);
    out.extend_from_slice(&(value.len() as u32).to_le_bytes());
    out.extend_from_slice(value);
}
pub fn encode(doc: &Drawing) -> Result<Vec<u8>> {
    if doc.layers.len() > MAX_LAYERS
        || doc.strokes.len() > MAX_STROKES
        || doc.mark_count() > MAX_MARKS
    {
        return Err(CoreError::CapacityReached);
    }
    if !valid_title(&doc.title) {
        return Err(CoreError::InvalidInput);
    }
    let mut used = [false; 6];
    let mut ids = [false; 256];
    let mut layers = vec![doc.layers.len() as u8];
    for l in &doc.layers {
        let id = l.id.get() as usize;
        if ids[id] {
            return Err(CoreError::InvalidInput);
        }
        ids[id] = true;
        used[l.finish as usize] = true;
        layers.extend_from_slice(&[id as u8, l.role as u8, u8::from(l.visible), l.finish as u8]);
        let strokes = doc
            .strokes
            .iter()
            .enumerate()
            .filter(|(_, s)| s.layer_id == l.id);
        layers.extend_from_slice(&(strokes.clone().count() as u32).to_le_bytes());
        for (ordinal, s) in strokes {
            if s.marks.is_empty() || s.color.a != 255 || s.end() > doc.canvas_ms {
                return Err(CoreError::InvalidInput);
            }
            layers.extend_from_slice(&(ordinal as u32).to_le_bytes());
            layers.extend_from_slice(&s.start_ms.to_le_bytes());
            layers.extend_from_slice(&[s.cap as u8, s.color.r, s.color.g, s.color.b]);
            layers.extend_from_slice(&(s.marks.len() as u32).to_le_bytes());
            let mut previous = 0;
            for m in &s.marks {
                if !valid_mark(m) || m.offset_ms < previous {
                    return Err(CoreError::InvalidInput);
                }
                previous = m.offset_ms;
                layers.push(m.kind as u8);
                layers.extend_from_slice(&m.offset_ms.to_le_bytes());
                for v in [m.u_m, m.v_m] {
                    layers.extend_from_slice(&(if v == 0. { 0.0 } else { v }).to_le_bytes())
                }
                for v in [m.side_mm, m.up_mm, m.down_mm, m.flow_bps, m.softness_bps] {
                    layers.extend_from_slice(&v.to_le_bytes())
                }
            }
        }
    }
    if doc.strokes.iter().any(|s| !ids[s.layer_id.get() as usize])
        || doc
            .strokes
            .windows(2)
            .any(|s| s[0].start_ms > s[1].start_ms)
    {
        return Err(CoreError::InvalidInput);
    }
    let mut finishes = vec![used.iter().filter(|x| **x).count() as u8];
    finishes.extend((0..6).filter(|&i| used[i as usize]));
    let mut meta = doc.created_at_ms.to_le_bytes().to_vec();
    meta.extend_from_slice(&doc.canvas_ms.to_le_bytes());
    meta.extend_from_slice(&(doc.title.len() as u16).to_le_bytes());
    meta.extend_from_slice(doc.title.as_bytes());
    let payload = 15 + layers.len() + finishes.len() + meta.len();
    let mut out = Vec::with_capacity(16 + payload);
    out.extend_from_slice(&MAGIC);
    out.extend_from_slice(&[1, 0xa5, 0, 0]);
    out.extend_from_slice(&(payload as u32).to_le_bytes());
    chunk(&mut out, 1, &layers);
    chunk(&mut out, 2, &finishes);
    chunk(&mut out, 3, &meta);
    out.extend_from_slice(&crc32(&out).to_le_bytes());
    Ok(out)
}
const fn crc_table() -> [u32; 256] {
    let mut table = [0u32; 256];
    let mut i = 0;
    while i < 256 {
        let mut c = i as u32;
        let mut k = 0;
        while k < 8 {
            c = if c & 1 != 0 {
                0xEDB8_8320 ^ (c >> 1)
            } else {
                c >> 1
            };
            k += 1;
        }
        table[i] = c;
        i += 1;
    }
    table
}

pub(crate) fn crc32(bytes: &[u8]) -> u32 {
    const TABLE: [u32; 256] = crc_table();
    let mut crc = 0xFFFF_FFFFu32;
    for &b in bytes {
        crc = TABLE[((crc ^ b as u32) & 0xFF) as usize] ^ (crc >> 8);
    }
    crc ^ 0xFFFF_FFFF
}

#[cfg(kani)]
mod proofs {
    #[kani::proof]
    fn frame_and_header_reads_are_bounded() {
        let len: usize = kani::any();
        if let Some(end) = super::checksum_offset(len) {
            assert!(end >= 12 && end + 4 == len && len <= super::FILE_LIMIT);
        } else {
            assert!(len < 16 || len > super::FILE_LIMIT);
        }
        let word: [u8; 4] = kani::any();
        let n = usize::from(kani::any::<u8>()).min(4);
        let mut r = super::Reader::new(&word[..n]);
        match r.u32() {
            Ok(v) => assert!(n == 4 && v == u32::from_le_bytes(word) && r.remaining() == 0),
            Err(_) => assert!(n < 4 && r.remaining() as usize == n),
        }
    }

    #[kani::proof]
    #[kani::unwind(9)]
    fn crc_matches_bitwise_polynomial() {
        let bytes: [u8; 3] = kani::any();
        let len = usize::from(kani::any::<u8>()).min(bytes.len());
        let mut reference = u32::MAX;
        for &byte in &bytes[..len] {
            reference ^= u32::from(byte);
            for _ in 0..8 {
                reference = (reference >> 1) ^ if reference & 1 == 1 { 0xedb88320 } else { 0 };
            }
        }
        assert_eq!(super::crc32(&bytes[..len]), !reference);
    }

    #[kani::proof]
    fn codec_bounds() {
        let (a, b, limit): (u32, u32, u32) = (kani::any(), kani::any(), kani::any());
        let sum = u64::from(a) + u64::from(b);
        let product = u64::from(a) * u64::from(b);
        assert_eq!(
            super::take_end(a, b, limit),
            (sum <= u64::from(limit)).then_some(sum as u32)
        );
        assert_eq!(
            super::checked_block_len(a, b, limit),
            (product <= u64::from(limit)).then_some(product as u32)
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const EMPTY: [u8; 47] = [
        0x43, 0x58, 0x46, 0x47, 1, 0xa5, 0, 0, 31, 0, 0, 0, 1, 1, 0, 0, 0, 0, 2, 1, 0, 0, 0, 0, 3,
        14, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x0d, 0xe2, 0x07, 0x0a,
    ];
    const FINISHES: &[u8] = include_bytes!("../tests/fixtures/six-finishes.gfxc");
    #[test]
    fn independent_wire_golden() {
        assert_eq!(encode(&Drawing::default()).unwrap(), EMPTY);
        let doc = decode(FINISHES).unwrap();
        assert_eq!(doc.title, "六つの塗膜");
        assert_eq!(doc.created_at_ms, 1234567890123);
        assert_eq!(doc.strokes[0].layer_id.get(), 6);
        assert_eq!(doc.mark_count(), 12);
        for (i, l) in doc.layers.iter().enumerate() {
            assert_eq!(l.finish as usize, i);
            assert_eq!(l.role as usize, 5 - i)
        }
        assert_eq!(encode(&doc).unwrap(), FINISHES);
        for data in [&EMPTY[..], FINISHES] {
            for n in 0..data.len() {
                assert!(decode(&data[..n]).is_err())
            }
        }
    }
    fn corrupt_field(data: &[u8], at: usize, replacement: &[u8]) -> Vec<u8> {
        let mut v = data.to_vec();
        v[at..at + replacement.len()].copy_from_slice(replacement);
        let end = v.len() - 4;
        let crc = crc32(&v[..end]);
        v[end..].copy_from_slice(&crc.to_le_bytes());
        v
    }
    #[test]
    fn valid_crc_cannot_hide_invalid_wire_fields() {
        let mark = 42;
        for x in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, -0.0, 1000.1] {
            assert!(decode(&corrupt_field(FINISHES, mark + 5, &x.to_le_bytes())).is_err());
        }
        for (i, bytes) in [
            (17, &[33][..]),
            (18, &[0]),
            (20, &[2]),
            (21, &[6]),
            (22, &u32::MAX.to_le_bytes()),
            (26, &0_u32.to_le_bytes()),
            (30, &111_u32.to_le_bytes()),
            (34, &[5]),
            (38, &0_u32.to_le_bytes()),
            (38, &u32::MAX.to_le_bytes()),
            (mark + 1, &11_u32.to_le_bytes()),
            (mark + 13, &0_u16.to_le_bytes()),
            (mark + 19, &10001_u16.to_le_bytes()),
        ] {
            assert!(
                decode(&corrupt_field(FINISHES, i, bytes)).is_err(),
                "offset {i}"
            );
        }
        let mut bad = EMPTY;
        bad[4] = 9;
        assert_eq!(decode(&bad), Err(CoreError::UnsupportedSchema));
        bad[5] = 0;
        assert!(matches!(decode(&bad), Err(CoreError::CorruptData(_))));
        assert!(decode(&corrupt_field(&EMPTY, 12, &[2])).is_err());
        assert!(decode(&corrupt_field(&EMPTY, 18, &[1])).is_err());
    }
    #[test]
    fn writer_canonicalizes_zero_and_rejects_non_finite() {
        let mut d = decode(FINISHES).unwrap();
        let m = &mut Arc::make_mut(&mut d.strokes[0]).marks[0];
        m.u_m = -0.;
        assert_eq!(
            decode(&encode(&d).unwrap()).unwrap().strokes[0].marks[0]
                .u_m
                .to_bits(),
            0
        );
        Arc::make_mut(&mut d.strokes[0]).marks[0].u_m = f32::NAN;
        assert!(encode(&d).is_err());
    }
}
