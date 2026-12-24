use super::Color;

/// One character position. Text is stored as a character, or as an index into the emulator's table
/// of longer clusters, so a full scrollback stays a flat block of memory.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Cell {
    pub(crate) code: u32,
    pub style: Style,
    /// 1 for normal text, 2 for a wide character, 0 for the second half of one.
    pub width: u8,
}

const CLUSTER: u32 = 0x8000_0000;

impl Cell {
    pub(crate) const fn new(character: char, style: Style, width: u8) -> Self {
        Self { code: character as u32, style, width }
    }

    pub(crate) const fn blank(style: Style) -> Self {
        Self { code: 0, style, width: 1 }
    }

    pub(crate) const fn cluster_code(index: usize) -> u32 {
        CLUSTER | index as u32
    }

    pub(crate) const fn cluster(self) -> Option<usize> {
        if self.code & CLUSTER == 0 { None } else { Some((self.code & !CLUSTER) as usize) }
    }

    /// The character, unless it is a cluster of several.
    pub fn character(self) -> Option<char> {
        char::from_u32(self.code)
    }

    pub const fn is_blank(self) -> bool {
        matches!(self.code, 0 | 32)
    }
}

impl Default for Cell {
    fn default() -> Self {
        Self::blank(Style::default())
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Style {
    pub foreground: Color,
    pub background: Color,
    pub flags: Flags,
}

bitflags::bitflags! {
    #[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
    pub struct Flags: u8 {
        const BOLD = 1;
        const FAINT = 2;
        const ITALIC = 4;
        const UNDERLINE = 8;
        const INVERSE = 16;
        const HIDDEN = 32;
        const STRIKE = 64;
    }
}
