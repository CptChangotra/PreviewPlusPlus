//! What letters and paragraphs can look like.

use std::sync::Arc;

/// Of letters. Every letter also knows its paragraph, so that taking letters away or putting them
/// somewhere else does the right thing with both.
#[derive(Clone, Debug, PartialEq)]
pub struct Style {
    /// The name of a family, without "Bold" or "Italic".
    pub font: Arc<str>,
    /// In half points.
    pub size: u16,
    pub bold: bool,
    pub italic: bool,
    pub underline: bool,
    pub strike: bool,
    /// `None` is black on a light page and white on a dark one.
    pub color: Option<Color>,
    pub background: Option<Color>,
    pub shift: Shift,
    /// The address that a click leads to.
    pub link: Option<Arc<str>>,
    pub paragraph: Arc<Paragraph>,
}

impl Style {
    pub const DEFAULT_FONT: &str = "Helvetica";

    /// What AppKit writes with in an empty document.
    pub fn new() -> Self {
        Self {
            font: Self::DEFAULT_FONT.into(),
            size: 28,
            bold: false,
            italic: false,
            underline: false,
            strike: false,
            color: None,
            background: None,
            shift: Shift::None,
            link: None,
            paragraph: Arc::default(),
        }
    }
}

impl Default for Style {
    fn default() -> Self {
        Self::new()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Color(pub u8, pub u8, pub u8);

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Shift {
    #[default]
    None,
    Superscript,
    Subscript,
}

/// Lengths are in twentieths of a point.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Paragraph {
    pub align: Align,
    /// The space beside all lines, and what the first one has on top of that.
    pub left: i32,
    pub right: i32,
    pub first: i32,
    /// The space above and below.
    pub before: i32,
    pub after: i32,
    pub line: LineHeight,
    pub tabs: Vec<i32>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Align {
    #[default]
    Left,
    Center,
    Right,
    Justified,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum LineHeight {
    #[default]
    Normal,
    /// So many 240ths of the normal height.
    Times(i32),
    AtLeast(i32),
    Exactly(i32),
}
