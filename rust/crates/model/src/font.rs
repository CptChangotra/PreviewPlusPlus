//! Fonts that are installed on the computer the files are on.

use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct InstalledFont {
    /// The PostScript name, which no other font has.
    pub name: String,
    pub family: String,
    /// "Regular", "Bold Italic" …
    pub style: String,
    /// Distance between two baselines, in font sizes.
    pub line: f64,
    /// Where a font with sliders has them, as style sheets write it. Empty for all others.
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub variation: String,
}

impl InstalledFont {
    /// What a list calls it: "Noto Sans — Bold".
    pub fn title(&self) -> String {
        match self.style.as_str() {
            "" | "Regular" => self.family.clone(),
            style => format!("{} — {style}", self.family),
        }
    }
}
