//! How a book looks (Swift: EPUBReadingPreferences.swift).

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Theme {
    Original,
    Quiet,
    Paper,
    Bold,
    Calm,
    Focus,
    Night,
    Midnight,
    /// Follows the app.
    #[default]
    Auto,
}

impl Theme {
    pub const ALL: [Self; 9] = [
        Self::Original,
        Self::Quiet,
        Self::Paper,
        Self::Bold,
        Self::Calm,
        Self::Focus,
        Self::Night,
        Self::Midnight,
        Self::Auto,
    ];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Original => "Original",
            Self::Quiet => "Quiet",
            Self::Paper => "Paper",
            Self::Bold => "Bold",
            Self::Calm => "Calm",
            Self::Focus => "Focus",
            Self::Night => "Night",
            Self::Midnight => "Midnight",
            Self::Auto => "Auto",
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BookFont {
    /// What the theme brings along.
    #[default]
    Original,
    System,
    NewYork,
    SfPro,
    Georgia,
    Palatino,
    Athelas,
}

impl BookFont {
    pub const ALL: [Self; 7] =
        [Self::Original, Self::System, Self::NewYork, Self::SfPro, Self::Georgia, Self::Palatino, Self::Athelas];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Original => "Original",
            Self::System => "System",
            Self::NewYork => "New York",
            Self::SfPro => "SF Pro",
            Self::Georgia => "Georgia",
            Self::Palatino => "Palatino",
            Self::Athelas => "Athelas",
        }
    }

    /// Apple's fonts first, then what comes close to them on other systems.
    pub const fn css(self) -> Option<&'static str> {
        match self {
            Self::Original => None,
            Self::System => Some("-apple-system, BlinkMacSystemFont, system-ui, \"Adwaita Sans\", sans-serif"),
            Self::NewYork => Some("ui-serif, \"New York\", \"Source Serif 4\", \"Noto Serif\", Georgia, serif"),
            Self::SfPro => Some("\"SF Pro Text\", -apple-system, \"Adwaita Sans\", Inter, sans-serif"),
            Self::Georgia => Some("Georgia, Gelasio, ui-serif, serif"),
            Self::Palatino => Some("Palatino, \"Palatino Linotype\", \"TeX Gyre Pagella\", \"P052\", ui-serif, serif"),
            Self::Athelas => Some("Athelas, \"EB Garamond\", Georgia, ui-serif, serif"),
        }
    }
}

/// The three buttons above the slider.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineSpacing {
    Tight,
    Normal,
    Loose,
}

impl LineSpacing {
    pub const ALL: [Self; 3] = [Self::Tight, Self::Normal, Self::Loose];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Tight => "Tight",
            Self::Normal => "Normal",
            Self::Loose => "Loose",
        }
    }

    pub const fn value(self) -> f64 {
        match self {
            Self::Tight => 1.3,
            Self::Normal => 1.6,
            Self::Loose => 1.95,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Margins {
    Narrow,
    #[default]
    Normal,
    Wide,
}

impl Margins {
    pub const ALL: [Self; 3] = [Self::Narrow, Self::Normal, Self::Wide];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Narrow => "Narrow",
            Self::Normal => "Normal",
            Self::Wide => "Wide",
        }
    }

    /// On each side, in pixels.
    pub const fn width(self) -> f64 {
        match self {
            Self::Narrow => 20.0,
            Self::Normal => 36.0,
            Self::Wide => 56.0,
        }
    }
}

/// How one book looks, or every book that has no look of its own.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct BookLook {
    pub theme: Theme,
    pub font: BookFont,
    pub font_size: f64,
    pub line_spacing: f64,
    pub margins: Margins,
    pub is_justified: bool,
    pub hyphenates: bool,
    /// Leaves fonts, colours and spacing to the book itself.
    pub uses_own_styles: bool,
}

impl Default for BookLook {
    fn default() -> Self {
        Self {
            theme: Theme::default(),
            font: BookFont::default(),
            font_size: 16.0,
            line_spacing: 1.6,
            margins: Margins::default(),
            is_justified: false,
            hyphenates: true,
            uses_own_styles: false,
        }
    }
}

impl BookLook {
    pub const FONT_SIZES: (f64, f64) = (9.0, 36.0);
    pub const LINE_SPACINGS: (f64, f64) = (1.15, 2.4);

    /// "Original" also gives the book its own design back.
    pub const fn choose_theme(&mut self, theme: Theme) {
        self.theme = theme;
        self.uses_own_styles = matches!(theme, Theme::Original);
    }

    /// The font size on the screen, with the zoom.
    pub fn font_pixels(&self, zoom: f64) -> f64 {
        (self.font_size * zoom).clamp(8.0, 72.0)
    }

    /// The font the text is set in, unless the book decides.
    pub fn font_family(&self, is_dark: bool) -> Option<&'static str> {
        if self.uses_own_styles {
            return None;
        }
        match self.font {
            BookFont::Original => self.theme.palette(is_dark).font.css(),
            font => font.css(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_original_theme_leaves_the_design_to_the_book() {
        let mut look = BookLook::default();
        look.choose_theme(Theme::Original);
        assert_eq!((look.uses_own_styles, look.font_family(false)), (true, None));
        look.choose_theme(Theme::Paper);
        assert_eq!(look.font_family(false), BookFont::NewYork.css());
        look.font = BookFont::Georgia;
        assert_eq!(look.font_family(false), BookFont::Georgia.css());
    }

    #[test]
    fn text_stays_readable_at_any_zoom() {
        let look = BookLook::default();
        assert_eq!([1.0, 0.1, 9.0].map(|zoom| look.font_pixels(zoom)), [16.0, 8.0, 72.0]);
    }
}
