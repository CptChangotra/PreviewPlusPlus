//! The palette for highlighting and drawing.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum InkColor {
    #[default]
    Yellow,
    Green,
    Blue,
    Pink,
    Black,
}

impl InkColor {
    pub const ALL: [Self; 5] = [Self::Yellow, Self::Green, Self::Blue, Self::Pink, Self::Black];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Yellow => "Yellow",
            Self::Green => "Green",
            Self::Blue => "Blue",
            Self::Pink => "Pink",
            Self::Black => "Black",
        }
    }

    /// The colour itself, 0 to 1. Highlights are drawn through a multiply blend.
    pub const fn rgb(self) -> [f32; 3] {
        match self {
            Self::Yellow => [0.96, 0.82, 0.16],
            Self::Green => [0.25, 0.76, 0.40],
            Self::Blue => [0.22, 0.58, 0.96],
            Self::Pink => [0.92, 0.34, 0.56],
            Self::Black => [0.10, 0.10, 0.12],
        }
    }

    pub fn css(self) -> String {
        let [r, g, b] = self.rgb().map(|part| (part * 255.0).round() as u8);
        format!("rgb({r} {g} {b})")
    }

    /// The palette colour closest to one found in a file.
    pub fn nearest(rgb: [f32; 3]) -> Self {
        let distance = |color: Self| -> f32 { color.rgb().iter().zip(rgb).map(|(a, b)| (a - b).powi(2)).sum() };
        Self::ALL.into_iter().min_by(|a, b| distance(*a).total_cmp(&distance(*b))).unwrap_or_default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nearest_colour_recovers_the_palette() {
        for color in InkColor::ALL {
            assert_eq!(InkColor::nearest(color.rgb()), color);
        }
    }
}
