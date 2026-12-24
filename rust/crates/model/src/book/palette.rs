//! The colours of the themes (Swift: EPUBThemePalette in EPUBReadingPreferences.swift).

use super::{BookFont, Theme};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Palette {
    pub background: &'static str,
    pub text: &'static str,
    pub link: &'static str,
    /// Words that the book itself marks.
    pub highlight: &'static str,
    pub highlight_text: &'static str,
    pub selection: &'static str,
    /// On the button that chooses the theme.
    pub swatch: &'static str,
    pub is_dark: bool,
    pub is_bold: bool,
    /// Dims all paragraphs but the one under the pointer.
    pub is_dimmed: bool,
    pub font: BookFont,
}

const ORIGINAL: Palette = Palette {
    background: "#FFFFFF",
    text: "#111111",
    link: "#0066CC",
    highlight: "#FFF08A",
    highlight_text: "#111111",
    selection: "rgba(0, 102, 204, 0.22)",
    swatch: "#FFFFFF",
    is_dark: false,
    is_bold: false,
    is_dimmed: false,
    font: BookFont::Original,
};

const QUIET: Palette = Palette {
    background: "#ECEEEF",
    text: "#2D3339",
    link: "#2F5B7A",
    highlight: "#D6E5C0",
    highlight_text: "#1C2226",
    selection: "rgba(47, 91, 122, 0.22)",
    swatch: "#E6E9EB",
    font: BookFont::System,
    ..ORIGINAL
};

const PAPER: Palette = Palette {
    background: "#FAF6EE",
    text: "#2E2418",
    link: "#7A4824",
    highlight: "#FBE49B",
    highlight_text: "#261D12",
    selection: "rgba(122, 72, 36, 0.20)",
    swatch: "#F7F1E3",
    font: BookFont::NewYork,
    ..ORIGINAL
};

const BOLD: Palette = Palette {
    background: "#FFFFFF",
    text: "#000000",
    link: "#004499",
    highlight: "#FFE042",
    highlight_text: "#000000",
    selection: "rgba(0, 68, 153, 0.24)",
    swatch: "#F7F7FA",
    is_bold: true,
    font: BookFont::System,
    ..ORIGINAL
};

const CALM: Palette = Palette {
    background: "#F3E7CE",
    text: "#3C2F21",
    link: "#754822",
    highlight: "#E5CA78",
    highlight_text: "#241A10",
    selection: "rgba(117, 72, 34, 0.22)",
    swatch: "#EFE0C2",
    font: BookFont::Georgia,
    ..ORIGINAL
};

const FOCUS: Palette = Palette {
    background: "#F7F8FA",
    text: "#1F242B",
    link: "#245C94",
    highlight: "#CCE5FF",
    highlight_text: "#12202E",
    selection: "rgba(36, 92, 148, 0.22)",
    swatch: "#EEF2F7",
    is_dimmed: true,
    font: BookFont::SfPro,
    ..ORIGINAL
};

const NIGHT: Palette = Palette {
    background: "#1E1E1E",
    text: "#E5E5EA",
    link: "#72B8FF",
    highlight: "#4D3D0F",
    highlight_text: "#FFF4C4",
    selection: "rgba(114, 184, 255, 0.28)",
    swatch: "#222223",
    is_dark: true,
    font: BookFont::System,
    ..ORIGINAL
};

const MIDNIGHT: Palette = Palette {
    background: "#0E1A2B",
    text: "#DCE6F5",
    link: "#7DC6FF",
    highlight: "#4C3E14",
    highlight_text: "#FFF3C4",
    selection: "rgba(125, 198, 255, 0.28)",
    swatch: "#13233A",
    is_dark: true,
    font: BookFont::System,
    ..ORIGINAL
};

impl Theme {
    /// `is_dark` is how the app looks, which only "Auto" follows.
    pub const fn palette(self, is_dark: bool) -> Palette {
        match self {
            Self::Original => ORIGINAL,
            Self::Quiet => QUIET,
            Self::Paper => PAPER,
            Self::Bold => BOLD,
            Self::Calm => CALM,
            Self::Focus => FOCUS,
            Self::Night => NIGHT,
            Self::Midnight => MIDNIGHT,
            Self::Auto if is_dark => NIGHT,
            Self::Auto => ORIGINAL,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// How bright a colour is, from 0 to 1 (WCAG 2.1).
    fn brightness(hex: &str) -> f64 {
        let part = |at: usize| {
            let value = f64::from(u8::from_str_radix(&hex[at..at + 2], 16).unwrap()) / 255.0;
            if value <= 0.040_45 { value / 12.92 } else { ((value + 0.055) / 1.055).powf(2.4) }
        };
        0.2126 * part(1) + 0.7152 * part(3) + 0.0722 * part(5)
    }

    #[test]
    fn every_theme_can_be_read() {
        for theme in Theme::ALL {
            let colors = theme.palette(true);
            for (front, back) in [
                (colors.text, colors.background),
                (colors.link, colors.background),
                (colors.highlight_text, colors.highlight),
            ] {
                let (a, b) = (brightness(front), brightness(back));
                let contrast = (a.max(b) + 0.05) / (a.min(b) + 0.05);
                assert!(contrast >= 4.5, "{theme:?}: {front} on {back} has only {contrast:.1}");
            }
        }
    }

    #[test]
    fn auto_follows_the_app() {
        assert!(Theme::Auto.palette(true).is_dark && !Theme::Auto.palette(false).is_dark);
        assert!(!Theme::Paper.palette(true).is_dark);
    }
}
