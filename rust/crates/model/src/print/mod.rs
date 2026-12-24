//! How a note looks on paper (Swift: MarkdownPDFExportOptions.swift).

mod title;

pub use title::{Title, base_name, first_heading, title_for};

use serde::{Deserialize, Serialize};

/// Points per inch.
const INCH: f64 = 72.0;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct PrintOptions {
    pub paper: PaperSize,
    pub is_landscape: bool,
    pub margins: MarginPreset,
    /// In inches, for `MarginPreset::Custom`.
    pub custom_margins: Sides,
    pub include_title: bool,
    pub title_source: TitleSource,
    pub scale_tables: bool,
    /// In percent, for tables that are not made to fit.
    pub table_scale: f64,
    pub wrap_code: bool,
    pub font_size: PrintSize,
    pub theme: PrintTheme,
    pub page_numbers: bool,
    /// The title above every page.
    pub header: bool,
    pub footnotes: bool,
    /// What the file is called inside, if not like the note.
    pub title: String,
}

impl Default for PrintOptions {
    fn default() -> Self {
        Self {
            paper: PaperSize::Letter,
            is_landscape: false,
            margins: MarginPreset::Normal,
            custom_margins: Sides { top: 1.0, bottom: 1.0, left: 1.0, right: 1.0 },
            include_title: true,
            title_source: TitleSource::FileName,
            scale_tables: true,
            table_scale: 100.0,
            wrap_code: true,
            font_size: PrintSize::Normal,
            theme: PrintTheme::Light,
            page_numbers: true,
            header: false,
            footnotes: false,
            title: String::new(),
        }
    }
}

impl PrintOptions {
    /// Width and height of the paper in points.
    pub fn sheet(&self) -> (f64, f64) {
        let (width, height) = self.paper.portrait();
        if self.is_landscape { (height, width) } else { (width, height) }
    }

    /// The margins in points.
    pub fn sides(&self) -> Sides {
        let points = |inches: f64| {
            let inches = if inches.is_finite() { inches } else { 1.0 };
            (inches * INCH).clamp(18.0, 216.0)
        };
        let Sides { top, bottom, left, right } = match self.margins.inches() {
            Some(all) => Sides { top: all, bottom: all, left: all, right: all },
            None => self.custom_margins,
        };
        Sides { top: points(top), bottom: points(bottom), left: points(left), right: points(right) }
    }

    /// Width and height of what is inside of the margins.
    pub fn printable(&self) -> (f64, f64) {
        let ((width, height), sides) = (self.sheet(), self.sides());
        ((width - sides.left - sides.right).max(160.0), (height - sides.top - sides.bottom).max(200.0))
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Sides {
    pub top: f64,
    pub bottom: f64,
    pub left: f64,
    pub right: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PaperSize {
    Letter,
    A4,
    Legal,
    A5,
    Tabloid,
}

impl PaperSize {
    pub const ALL: [(Self, &str); 5] = [
        (Self::Letter, "Letter"),
        (Self::A4, "A4"),
        (Self::Legal, "Legal"),
        (Self::A5, "A5"),
        (Self::Tabloid, "Tabloid"),
    ];

    /// In points.
    const fn portrait(self) -> (f64, f64) {
        match self {
            Self::Letter => (612.0, 792.0),
            Self::A4 => (595.28, 841.89),
            Self::Legal => (612.0, 1008.0),
            Self::A5 => (419.53, 595.28),
            Self::Tabloid => (792.0, 1224.0),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MarginPreset {
    Narrow,
    Normal,
    Wide,
    Custom,
}

impl MarginPreset {
    pub const ALL: [(Self, &str); 4] = [
        (Self::Narrow, "Narrow (0.5 in)"),
        (Self::Normal, "Normal (1 in)"),
        (Self::Wide, "Wide (1.5 in)"),
        (Self::Custom, "Custom"),
    ];

    const fn inches(self) -> Option<f64> {
        match self {
            Self::Narrow => Some(0.5),
            Self::Normal => Some(1.0),
            Self::Wide => Some(1.5),
            Self::Custom => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TitleSource {
    FileName,
    FirstHeading,
}

impl TitleSource {
    pub const ALL: [(Self, &str); 2] = [(Self::FileName, "File name"), (Self::FirstHeading, "First heading")];
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PrintSize {
    Small,
    Normal,
    Large,
}

impl PrintSize {
    pub const ALL: [(Self, &str); 3] = [(Self::Small, "Small"), (Self::Normal, "Normal"), (Self::Large, "Large")];

    /// The size of the text in points.
    pub const fn points(self) -> f64 {
        match self {
            Self::Small => 10.0,
            Self::Normal => 11.5,
            Self::Large => 14.0,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PrintTheme {
    Light,
    MatchApp,
    PrintFriendly,
}

impl PrintTheme {
    pub const ALL: [(Self, &str); 3] =
        [(Self::Light, "Light"), (Self::MatchApp, "Match app"), (Self::PrintFriendly, "Print-friendly")];
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn margins_are_taken_off_the_paper() {
        let options = PrintOptions::default();
        assert_eq!(options.printable(), (468.0, 648.0));
        let lying = PrintOptions { is_landscape: true, margins: MarginPreset::Narrow, ..options };
        assert_eq!((lying.sheet(), lying.printable()), ((792.0, 612.0), (720.0, 540.0)));
    }

    #[test]
    fn strange_margins_leave_room_for_text() {
        let custom_margins = Sides { top: f64::NAN, bottom: 0.0, left: 100.0, right: 100.0 };
        let options = PrintOptions { margins: MarginPreset::Custom, custom_margins, ..PrintOptions::default() };
        assert_eq!(options.sides(), Sides { top: 72.0, bottom: 18.0, left: 216.0, right: 216.0 });
        assert_eq!(options.printable().0, 180.0);
    }
}
