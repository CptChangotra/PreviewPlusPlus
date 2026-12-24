//! Puts the tables of a font into one file.

/// Numbers in the byte order of fonts.
#[derive(Default)]
pub struct Writer(pub Vec<u8>);

impl Writer {
    pub fn u16(&mut self, value: u16) -> &mut Self {
        self.0.extend(value.to_be_bytes());
        self
    }

    pub fn i16(&mut self, value: i16) -> &mut Self {
        self.0.extend(value.to_be_bytes());
        self
    }

    pub fn i16s(&mut self, values: &[i16]) -> &mut Self {
        self.0.extend(values.iter().flat_map(|value| value.to_be_bytes()));
        self
    }

    pub fn u32(&mut self, value: u32) -> &mut Self {
        self.0.extend(value.to_be_bytes());
        self
    }
}

/// `version` says what kind of outlines the font has.
pub fn assemble(version: [u8; 4], mut tables: Vec<([u8; 4], Vec<u8>)>) -> Vec<u8> {
    tables.sort_by_key(|(tag, _)| *tag);
    let count = tables.len() as u16;
    let steps = count.max(1).ilog2() as u16;
    let range = 16 << steps;
    let mut directory = Writer(version.to_vec());
    directory.u16(count).u16(range).u16(steps).u16((count * 16).saturating_sub(range));
    let mut offset = 12 + 16 * tables.len();
    let mut body = Vec::new();
    for (tag, table) in &tables {
        directory.0.extend(tag);
        directory.u32(sum(table)).u32(offset as u32).u32(table.len() as u32);
        body.extend(table);
        let padding = table.len().next_multiple_of(4) - table.len();
        body.resize(body.len() + padding, 0);
        offset += table.len() + padding;
    }
    directory.0.extend(body);
    let mut file = directory.0;
    // The whole file has to add up to a fixed number.
    if let Some(at) = position_of_head(&file) {
        file[at + 8..at + 12].fill(0);
        let rest = 0xB1B0_AFBA_u32.wrapping_sub(sum(&file));
        file[at + 8..at + 12].copy_from_slice(&rest.to_be_bytes());
    }
    file
}

fn position_of_head(file: &[u8]) -> Option<usize> {
    let count = usize::from(u16::from_be_bytes([file[4], file[5]]));
    let record = (0..count).map(|index| &file[12 + 16 * index..][..16]).find(|record| &record[..4] == b"head")?;
    let at = u32::from_be_bytes([record[8], record[9], record[10], record[11]]) as usize;
    (at + 12 <= file.len()).then_some(at)
}

fn sum(bytes: &[u8]) -> u32 {
    bytes.chunks(4).fold(0, |sum: u32, part| {
        let mut word = [0; 4];
        word[..part.len()].copy_from_slice(part);
        sum.wrapping_add(u32::from_be_bytes(word))
    })
}
