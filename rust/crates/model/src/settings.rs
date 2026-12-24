//! Preferences that apply to every workspace.

use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub theme: Theme,
    pub editor_font_size: u8,
    pub line_numbers: bool,
    /// Shows the symbols and forms for formulas above notes.
    pub formula_library: bool,
    /// Marks mistakes in formulas.
    pub check_formulas: bool,
    /// New PDF tabs start with dark pages.
    pub dark_pdf_pages: bool,
    /// Lets notes load pictures from the internet. Off keeps rendering fully offline.
    pub remote_images: bool,
    /// Asks GitHub once a day whether there is a newer version of the app.
    pub check_for_updates: bool,
    /// Shows the "Ask" button, which copies text for a chat site.
    pub ask_enabled: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            theme: Theme::System,
            editor_font_size: 15,
            line_numbers: false,
            formula_library: false,
            check_formulas: true,
            dark_pdf_pages: false,
            remote_images: false,
            check_for_updates: true,
            ask_enabled: true,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Theme {
    #[default]
    System,
    Light,
    Dark,
}
