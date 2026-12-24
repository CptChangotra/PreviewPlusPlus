//! Reads single tables of a font file. Fonts for Chinese are so large that reading hundreds of files whole takes long.

use crate::embed::assemble;
use std::{
    fs::File,
    io::{Read, Seek, SeekFrom},
    path::Path,
};

/// How many fonts a file has.
pub fn font_count(file: &mut File) -> Option<u32> {
    let mut start = [0; 12];
    read_at(file, 0, &mut start)?;
    if &start[..4] == b"ttcf" { Some(u32::from_be_bytes(start[8..].try_into().ok()?)) } else { Some(1) }
}

/// A font with only some of its tables. `wanted` decides by their names.
pub fn part_of(file: &mut File, index: u32, wanted: impl Fn(&[u8; 4]) -> bool) -> Option<Vec<u8>> {
    /// No honest table is larger.
    const LARGEST: usize = 64 << 20;
    let mut start = [0; 4];
    read_at(file, 0, &mut start)?;
    let offset = if &start == b"ttcf" {
        read_at(file, 12 + 4 * u64::from(index), &mut start)?;
        u64::from(u32::from_be_bytes(start))
    } else {
        0
    };
    let mut header = [0; 12];
    read_at(file, offset, &mut header)?;
    let count = u16::from_be_bytes([header[4], header[5]]);
    let mut directory = vec![0; usize::from(count) * 16];
    read_at(file, offset + 12, &mut directory)?;
    let mut tables = Vec::new();
    for record in directory.as_chunks::<16>().0 {
        let number = |at: usize| u32::from_be_bytes([record[at], record[at + 1], record[at + 2], record[at + 3]]);
        let tag: [u8; 4] = record[..4].try_into().ok()?;
        if !wanted(&tag) || number(12) as usize > LARGEST {
            continue;
        }
        let mut table = vec![0; number(12) as usize];
        read_at(file, number(8).into(), &mut table)?;
        tables.push((tag, table));
    }
    Some(assemble(header[..4].try_into().ok()?, tables))
}

/// One font of a collection as a file of its own. Browsers cannot pick one out of a collection.
pub fn single(path: &Path, index: u32) -> Option<Vec<u8>> {
    let mut file = File::open(path).ok()?;
    if font_count(&mut file)? == 1 { std::fs::read(path).ok() } else { part_of(&mut file, index, |_| true) }
}

fn read_at(file: &mut File, offset: u64, into: &mut [u8]) -> Option<()> {
    file.seek(SeekFrom::Start(offset)).ok()?;
    file.read_exact(into).ok()
}
