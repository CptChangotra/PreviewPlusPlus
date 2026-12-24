//! What new text boxes look like, and the styles and colours to choose from (Swift: TextBoxPreferences.swift).

use super::{Rgba, TextBoxStyle};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TextBoxPreset {
    pub id: Uuid,
    pub name: String,
    pub style: TextBoxStyle,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct TextBoxSettings {
    /// What the next new box looks like.
    pub style: TextBoxStyle,
    pub presets: Vec<TextBoxPreset>,
    /// The preset that `style` came from.
    pub default_preset: Option<Uuid>,
    /// PostScript names, the latest first.
    pub recent_fonts: Vec<String>,
    pub text_colors: Vec<Rgba>,
    pub fill_colors: Vec<Rgba>,
    /// The frame has this width when it is switched on again.
    pub last_border: f64,
}

/// More colours do not fit into the panel.
const MOST_COLORS: usize = 12;
const MOST_RECENT_FONTS: usize = 6;

pub const TEXT_COLORS: [Rgba; 9] = [
    Rgba::BLACK,
    Rgba::rgb(0.13, 0.33, 0.70),
    Rgba::rgb(0.72, 0.14, 0.18),
    Rgba::rgb(0.10, 0.42, 0.24),
    Rgba::rgb(0.41, 0.22, 0.65),
    Rgba::rgb(0.76, 0.35, 0.06),
    Rgba::rgb(0.12, 0.47, 0.50),
    Rgba::rgb(0.36, 0.38, 0.42),
    Rgba::WHITE,
];
pub const FILL_COLORS: [Rgba; 8] = [
    Rgba::rgb(1.0, 0.96, 0.78),
    Rgba::rgb(0.87, 0.95, 0.89),
    Rgba::rgb(0.86, 0.93, 1.0),
    Rgba::rgb(0.99, 0.89, 0.90),
    Rgba::rgb(0.93, 0.89, 0.98),
    Rgba::rgb(0.94, 0.95, 0.96),
    Rgba::rgb(0.15, 0.17, 0.20),
    Rgba::rgb(0.98, 0.85, 0.55),
];

impl Default for TextBoxSettings {
    fn default() -> Self {
        let presets = built_in();
        Self {
            style: TextBoxStyle::default(),
            default_preset: presets.first().map(|preset| preset.id),
            presets,
            recent_fonts: Vec::new(),
            text_colors: TEXT_COLORS.to_vec(),
            fill_colors: FILL_COLORS.to_vec(),
            last_border: 1.0,
        }
    }
}

fn built_in() -> Vec<TextBoxPreset> {
    let style = |font: &str, size, fill| TextBoxStyle { font: font.into(), size, fill, ..TextBoxStyle::default() };
    [
        ("Standard", TextBoxStyle::default()),
        ("Heading", style("Helvetica-Bold", 22.0, None)),
        ("Note", style("Georgia", 14.0, Some(Rgba::rgb(1.0, 0.96, 0.80)))),
    ]
    .into_iter()
    .zip(1..)
    .map(|((name, style), id)| TextBoxPreset { id: Uuid::from_u128(id), name: name.into(), style })
    .collect()
}

impl TextBoxSettings {
    pub fn preset_of(&self, style: &TextBoxStyle) -> Option<&TextBoxPreset> {
        self.presets.iter().find(|preset| preset.style.is_like(style))
    }

    pub fn is_default(&self, style: &TextBoxStyle) -> bool {
        let preset = self.presets.iter().find(|preset| Some(preset.id) == self.default_preset);
        preset.map_or(&self.style, |preset| &preset.style).is_like(style)
    }

    /// Keeps words readable. Whichever colour was not chosen just now gives way. Returns what to tell about it.
    pub fn untangle(&self, style: &mut TextBoxStyle, keeps_fill: bool, chance: usize) -> Option<&'static str> {
        let fill = style.fill.filter(|fill| style.color.vanishes_on(*fill))?;
        if keeps_fill {
            style.color = fill.partner(&self.text_colors, chance);
            return Some("Text color changed to avoid matching fill");
        }
        style.fill = Some(style.color.partner(&self.fill_colors, chance));
        Some("Fill color changed to avoid matching text")
    }

    /// New boxes look like this from now on. A style that has no name yet becomes "Custom 1".
    pub fn set_default(&mut self, style: &TextBoxStyle, new_id: Uuid) {
        let known = self.preset_of(style).map(|preset| preset.id);
        let id = known.unwrap_or_else(|| {
            let name = self.next_name();
            self.presets.push(TextBoxPreset { id: new_id, name, style: style.clone() });
            new_id
        });
        self.default_preset = Some(id);
        self.style = style.clone();
    }

    fn next_name(&self) -> String {
        let names = (1..).map(|number| format!("Custom {number}"));
        names.into_iter().find(|name| !self.has_name(name, None)).unwrap_or_default()
    }

    fn has_name(&self, name: &str, except: Option<Uuid>) -> bool {
        self.presets.iter().any(|preset| Some(preset.id) != except && preset.name.to_lowercase() == name.to_lowercase())
    }

    /// Fails for a name that is empty or taken.
    pub fn rename(&mut self, id: Uuid, name: &str) -> bool {
        let name = name.trim();
        if name.is_empty() || self.has_name(name, Some(id)) {
            return false;
        }
        let preset = self.presets.iter_mut().find(|preset| preset.id == id);
        preset.map(|preset| preset.name = name.to_owned()).is_some()
    }

    /// The last one stays.
    pub fn delete(&mut self, id: Uuid) {
        if self.presets.len() < 2 {
            return;
        }
        self.presets.retain(|preset| preset.id != id);
        if self.default_preset == Some(id)
            && let Some(first) = self.presets.first()
        {
            (self.default_preset, self.style) = (Some(first.id), first.style.clone());
        }
    }

    pub fn reset_presets(&mut self) {
        let Self { style, presets, default_preset, .. } = Self::default();
        (self.style, self.presets, self.default_preset) = (style, presets, default_preset);
    }

    pub fn used_font(&mut self, font: &str) {
        self.recent_fonts.retain(|known| known != font);
        self.recent_fonts.insert(0, font.to_owned());
        self.recent_fonts.truncate(MOST_RECENT_FONTS);
    }

    pub fn has_room(palette: &[Rgba]) -> bool {
        palette.len() < MOST_COLORS
    }

    /// Adds a colour to a palette that has room for it.
    pub fn add_color(palette: &mut Vec<Rgba>, color: Rgba) {
        if Self::has_room(palette) && !palette.iter().any(|known| known.is_like(color, 0.005)) {
            palette.push(color);
        }
    }

    /// The next colour of the text, or the one before.
    pub fn step_color(&self, color: Rgba, by: isize) -> Rgba {
        let count = self.text_colors.len() as isize;
        let Some(first) = self.text_colors.first() else { return color };
        let at = self.text_colors.iter().position(|known| known.is_like(color, 0.005));
        at.map_or(*first, |at| self.text_colors[(at as isize + by).rem_euclid(count) as usize])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const NEW: Uuid = Uuid::from_u128(99);

    fn big() -> TextBoxStyle {
        TextBoxStyle { size: 40.0, ..TextBoxStyle::default() }
    }

    #[test]
    fn a_new_default_gets_a_name() {
        let mut settings = TextBoxSettings::default();
        assert!(settings.is_default(&TextBoxStyle::default()) && !settings.is_default(&big()));
        settings.set_default(&big(), NEW);
        assert_eq!(settings.presets.last().unwrap().name, "Custom 1");
        assert!(settings.is_default(&big()));
        // It is known now.
        settings.set_default(&big(), Uuid::from_u128(100));
        assert_eq!(settings.presets.len(), 4);
        assert_eq!(settings.next_name(), "Custom 2");
    }

    #[test]
    fn names_are_unique() {
        let mut settings = TextBoxSettings::default();
        let note = settings.presets[2].id;
        assert!(!settings.rename(note, " heading ") && !settings.rename(note, "  "));
        assert!(settings.rename(note, "Remark"));
        assert_eq!(settings.presets[2].name, "Remark");
    }

    #[test]
    fn something_is_always_left() {
        let mut settings = TextBoxSettings::default();
        settings.set_default(&big(), NEW);
        settings.delete(NEW);
        assert_eq!(settings.style, TextBoxStyle::default());
        for id in 1..=3 {
            settings.delete(Uuid::from_u128(id));
        }
        assert_eq!(settings.presets.len(), 1);
        settings.reset_presets();
        assert_eq!(settings, TextBoxSettings::default());
    }

    #[test]
    fn the_colour_chosen_last_stays() {
        let settings = TextBoxSettings::default();
        let dark = FILL_COLORS[6];
        let mut style = TextBoxStyle { fill: Some(dark), color: dark, ..TextBoxStyle::default() };
        assert!(settings.untangle(&mut style, true, 3).is_some());
        assert_eq!(style.fill, Some(dark));
        assert!(!style.color.vanishes_on(dark));

        let mut style = TextBoxStyle { fill: Some(dark), color: dark, ..TextBoxStyle::default() };
        settings.untangle(&mut style, false, 3);
        assert_eq!(style.color, dark);
        assert_eq!(settings.untangle(&mut style, false, 3), None);
    }

    #[test]
    fn fonts_and_colours_are_remembered() {
        let mut settings = TextBoxSettings::default();
        for font in ["A", "B", "A", "C", "D", "E", "F", "G"] {
            settings.used_font(font);
        }
        assert_eq!(settings.recent_fonts, ["G", "F", "E", "D", "C", "A"]);
        assert_eq!(settings.step_color(Rgba::BLACK, -1), Rgba::WHITE);
        assert_eq!(settings.step_color(Rgba::rgb(0.5, 0.0, 0.0), 1), Rgba::BLACK);
        let mut colors = TEXT_COLORS.to_vec();
        for step in 0..9 {
            TextBoxSettings::add_color(&mut colors, Rgba::rgb(0.9, 0.0, f64::from(step) / 10.0));
        }
        assert_eq!((colors.len(), colors[8]), (12, Rgba::WHITE));
    }
}
