//! How a text box looks (Swift: TextBoxStyle in TextBoxController.swift).

mod color;
mod settings;

pub use color::Rgba;
pub use settings::{TextBoxPreset, TextBoxSettings};

use serde::{Deserialize, Serialize};

/// Space between the edge of a box and its words: at the sides, above and below, in points.
pub const TEXT_BOX_INSET: (f64, f64) = (4.0, 2.0);

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct TextBoxStyle {
    /// The PostScript name of the font, such as "Helvetica-Bold".
    pub font: String,
    /// In points.
    pub size: f64,
    pub color: Rgba,
    pub fill: Option<Rgba>,
    /// Width of the frame in points. Without one it is 0.
    pub border: f64,
    pub is_dashed: bool,
    pub border_color: Rgba,
    pub align: TextAlign,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TextAlign {
    #[default]
    Left,
    Center,
    Right,
    /// Only read from files. Nothing in the app chooses it.
    Justified,
}

impl TextAlign {
    pub const ALL: [Self; 4] = [Self::Left, Self::Center, Self::Right, Self::Justified];
    /// The choices in the panel.
    pub const CHOICES: [Self; 3] = [Self::Left, Self::Center, Self::Right];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Left => "Left",
            Self::Center => "Center",
            Self::Right => "Right",
            Self::Justified => "Justified",
        }
    }

    pub const fn css(self) -> &'static str {
        match self {
            Self::Left => "left",
            Self::Center => "center",
            Self::Right => "right",
            Self::Justified => "justify",
        }
    }
}

impl Default for TextBoxStyle {
    fn default() -> Self {
        Self {
            font: "Helvetica".into(),
            size: 15.0,
            color: Rgba::BLACK,
            fill: None,
            border: 0.0,
            is_dashed: false,
            border_color: Rgba::BLACK,
            align: TextAlign::Left,
        }
    }
}

impl TextBoxStyle {
    pub const SIZES: (f64, f64) = (4.0, 400.0);
    pub const BORDERS: (f64, f64) = (0.5, 20.0);

    /// Half points are as fine as it gets.
    pub fn valid_size(size: f64) -> f64 {
        ((size * 2.0).round() / 2.0).clamp(Self::SIZES.0, Self::SIZES.1)
    }

    /// Lengths of the dashes and of the gaps between them.
    pub fn dash(&self) -> Option<(f64, f64)> {
        let rounded = |length: f64| (length * 100.0).round() / 100.0;
        let dash = (3.0 * self.border).max(2.0);
        (self.is_dashed && self.border > 0.0).then(|| (rounded(dash), rounded((dash * 2.0 / 3.0).max(1.33))))
    }

    /// A frame gets the colour of the text when it is switched on.
    pub fn set_border(&mut self, width: f64) {
        if self.border <= 0.0 && width > 0.0 {
            self.border_color = self.color;
        }
        self.border = width;
        self.is_dashed &= width > 0.0;
    }

    /// Whether two styles look the same.
    pub fn is_like(&self, other: &Self) -> bool {
        let is_near = |a: f64, b: f64| (a - b).abs() < 0.01;
        let same_fill = match (self.fill, other.fill) {
            (None, None) => true,
            (Some(a), Some(b)) => a.is_like(b, 0.001),
            _ => false,
        };
        self.font == other.font
            && is_near(self.size, other.size)
            && self.color.is_like(other.color, 0.001)
            && self.align == other.align
            && is_near(self.border, other.border)
            && self.is_dashed == other.is_dashed
            && same_fill
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dashes_grow_with_the_frame() {
        let mut style = TextBoxStyle { is_dashed: true, border: 0.5, ..TextBoxStyle::default() };
        assert_eq!(style.dash(), Some((2.0, 1.33)));
        style.border = 2.0;
        assert_eq!(style.dash(), Some((6.0, 4.0)));
        style.set_border(0.0);
        assert_eq!((style.dash(), style.is_dashed), (None, false));
    }

    #[test]
    fn a_new_frame_has_the_colour_of_the_text() {
        let blue = Rgba::rgb(0.0, 0.0, 1.0);
        let mut style = TextBoxStyle { color: blue, ..TextBoxStyle::default() };
        style.set_border(1.0);
        assert_eq!(style.border_color, blue);
        style.color = Rgba::BLACK;
        style.set_border(2.0);
        assert_eq!(style.border_color, blue);
    }

    #[test]
    fn sizes_are_halves_within_limits() {
        assert_eq!([3.0, 12.26, 1000.0].map(TextBoxStyle::valid_size), [4.0, 12.5, 400.0]);
    }
}
