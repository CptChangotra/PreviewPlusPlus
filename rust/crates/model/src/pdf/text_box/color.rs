//! Colours, and which of them can be read on which others (Swift: TextBoxColorMath.swift).

use crate::pdf::{InkColor, on_dark_page};
use serde::{Deserialize, Serialize};

/// Red, green, blue and opacity in sRGB, each from 0 to 1.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Rgba {
    pub r: f64,
    pub g: f64,
    pub b: f64,
    pub a: f64,
}

/// Colours nearer than this to each other look the same at a glance.
const TOO_NEAR: f64 = 10.0;
/// Colours at least this far apart are easy to tell from each other.
const FAR: f64 = 30.0;
/// What the guidelines for accessible web pages ask for.
const READABLE: f64 = 4.5;

impl From<InkColor> for Rgba {
    fn from(color: InkColor) -> Self {
        let [r, g, b] = color.rgb().map(f64::from);
        Self::rgb(r, g, b)
    }
}

impl Rgba {
    pub const BLACK: Self = Self::rgb(0.0, 0.0, 0.0);
    pub const WHITE: Self = Self::rgb(1.0, 1.0, 1.0);

    pub const fn rgb(r: f64, g: f64, b: f64) -> Self {
        Self { r, g, b, a: 1.0 }
    }

    pub fn on_dark_page(self) -> Self {
        let [r, g, b] = on_dark_page([self.r, self.g, self.b]);
        Self { r, g, b, a: self.a }
    }

    pub fn css(self) -> String {
        let [r, g, b] = self.bytes();
        format!("rgb({r} {g} {b} / {:.3})", self.a)
    }

    /// As the colour field of a browser writes it: "#1f2a44". Without opacity.
    pub fn hex(self) -> String {
        let [r, g, b] = self.bytes();
        format!("#{r:02x}{g:02x}{b:02x}")
    }

    pub fn from_hex(hex: &str) -> Option<Self> {
        let digits = hex.strip_prefix('#').filter(|digits| digits.len() == 6 && digits.is_ascii())?;
        let part = |at: usize| u8::from_str_radix(&digits[at..at + 2], 16).ok().map(|part| f64::from(part) / 255.0);
        Some(Self::rgb(part(0)?, part(2)?, part(4)?))
    }

    fn bytes(self) -> [u8; 3] {
        [self.r, self.g, self.b].map(|part| (part.clamp(0.0, 1.0) * 255.0).round() as u8)
    }

    pub fn is_like(self, other: Self, tolerance: f64) -> bool {
        let pairs = [(self.r, other.r), (self.g, other.g), (self.b, other.b), (self.a, other.a)];
        pairs.iter().all(|(a, b)| (a - b).abs() <= tolerance)
    }

    pub fn is_visible(self) -> bool {
        self.a > 0.01
    }

    /// Whether words in this colour vanish on `fill`.
    pub fn vanishes_on(self, fill: Self) -> bool {
        fill.is_visible() && (self.is_like(fill, 0.005) || self.distance(fill) < TOO_NEAR)
    }

    /// A colour of the palette that can be told from this one. `chance` picks among those that are equally good.
    pub fn partner(self, palette: &[Self], chance: usize) -> Self {
        let pick = |is_good: &dyn Fn(Self) -> bool| {
            let good: Vec<Self> =
                palette.iter().copied().filter(|color| color.is_visible() && is_good(*color)).collect();
            (!good.is_empty()).then(|| good[chance % good.len()])
        };
        let is_far = |color: Self| color.distance(self) >= FAR;
        pick(&|color| is_far(color) && color.contrast(self) >= READABLE)
            .or_else(|| pick(&is_far))
            .or_else(|| pick(&|color| !color.is_like(self, 0.01)))
            .unwrap_or(if self.luminance() > 0.45 { Self::BLACK } else { Self::WHITE })
    }

    /// How different two colours look (CIE76).
    fn distance(self, other: Self) -> f64 {
        let (a, b) = (self.lab(), other.lab());
        a.iter().zip(b).map(|(a, b)| (a - b).powi(2)).sum::<f64>().sqrt()
    }

    /// From 1 to 21 (WCAG 2.1).
    pub fn contrast(self, other: Self) -> f64 {
        let (a, b) = (self.luminance(), other.luminance());
        (a.max(b) + 0.05) / (a.min(b) + 0.05)
    }

    fn luminance(self) -> f64 {
        let [r, g, b] = self.linear();
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    fn linear(self) -> [f64; 3] {
        [self.r, self.g, self.b].map(|part| {
            let part = part.clamp(0.0, 1.0);
            if part <= 0.04045 { part / 12.92 } else { ((part + 0.055) / 1.055).powf(2.4) }
        })
    }

    /// CIE Lab with daylight (D65) as white.
    fn lab(self) -> [f64; 3] {
        let [r, g, b] = self.linear();
        let x = 0.412_456_4 * r + 0.357_576_1 * g + 0.180_437_5 * b;
        let y = 0.212_672_9 * r + 0.715_152_2 * g + 0.072_175 * b;
        let z = 0.019_333_9 * r + 0.119_192 * g + 0.950_304_1 * b;
        let curve = |t: f64| if t > 0.008856 { t.cbrt() } else { 7.787 * t + 16.0 / 116.0 };
        let (x, y, z) = (curve(x / 0.95047), curve(y), curve(z / 1.08883));
        [116.0 * y - 16.0, 500.0 * (x - y), 200.0 * (y - z)]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_must_not_vanish() {
        let cream = Rgba::rgb(1.0, 0.96, 0.78);
        assert!(Rgba::BLACK.vanishes_on(Rgba::rgb(0.05, 0.05, 0.05)));
        assert!(!Rgba::BLACK.vanishes_on(cream));
        assert!(!Rgba::BLACK.vanishes_on(Rgba { a: 0.0, ..Rgba::BLACK }));
    }

    #[test]
    fn partners_can_be_read() {
        let palette = [Rgba::BLACK, Rgba::rgb(0.1, 0.1, 0.1), Rgba::WHITE];
        for chance in 0..5 {
            assert_eq!(Rgba::BLACK.partner(&palette, chance), Rgba::WHITE);
        }
        assert_eq!(Rgba::WHITE.partner(&[Rgba::WHITE], 0), Rgba::BLACK);
        assert!((Rgba::BLACK.contrast(Rgba::WHITE) - 21.0).abs() < 1e-9);
    }

    #[test]
    fn hex_there_and_back() {
        assert_eq!(Rgba::rgb(1.0, 0.0, 0.2).hex(), "#ff0033");
        assert_eq!(Rgba::from_hex("#ff0033"), Some(Rgba::rgb(1.0, 0.0, 0.2)));
        assert_eq!(Rgba::from_hex("ff0033"), None);
    }
}
