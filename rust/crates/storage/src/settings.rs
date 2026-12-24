use crate::{Result, Store};
use model::settings::Settings;
use rusqlite::OptionalExtension;
use serde_json::{Value, json};

impl Store {
    pub fn settings(&self) -> Result<Settings> {
        let state: Option<String> =
            self.connection().query_row("SELECT state FROM settings", [], |row| row.get(0)).optional()?;
        let state = state.and_then(|state| serde_json::from_str(&state).ok()).map(modernize);
        Ok(state.and_then(|state| serde_json::from_value(state).ok()).unwrap_or_default())
    }

    pub fn save_settings(&self, settings: &Settings) -> Result<()> {
        self.connection().execute(
            "INSERT INTO settings (id, state) VALUES (1, ?1) ON CONFLICT (id) DO UPDATE SET state = ?1",
            [serde_json::to_string(settings)?],
        )?;
        Ok(())
    }
}

/// Up to version 0.2 all settings were in one list. What was chosen there still holds.
fn modernize(mut state: Value) -> Value {
    if state.get("notes").is_some() {
        return state;
    }
    let mut take = |name: &str| state.as_object_mut().and_then(|state| state.remove(name));
    let (mut notes, mut views) = (json!({}), json!({}));
    let moved = [
        ("editor_font_size", "size"),
        ("remote_images", "remote_images"),
        ("formula_library", "formula_library"),
        ("check_formulas", "check_formulas"),
    ];
    for (old, new) in moved {
        if let Some(value) = take(old) {
            notes[new] = value;
        }
    }
    if take("line_numbers") == Some(Value::Bool(true)) {
        notes["line_numbers"] = json!("absolute");
    }
    if take("dark_pdf_pages") == Some(Value::Bool(true)) {
        views["pdf_pages"] = json!("always_dark");
    }
    // Ask had no site to open yet, so it has to be chosen once more.
    take("ask_enabled");
    state["notes"] = notes;
    state["views"] = views;
    state
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::settings::{LineNumbers, PageAppearance, Theme};

    #[test]
    fn settings_start_with_defaults_and_stick() {
        let store = Store::in_memory().unwrap();
        assert_eq!(store.settings().unwrap(), Settings::default());
        let dark = Settings { theme: Theme::Dark, ..Default::default() };
        store.save_settings(&dark).unwrap();
        assert_eq!(store.settings().unwrap(), dark);
    }

    #[test]
    fn settings_of_version_0_2_still_hold() {
        let store = Store::in_memory().unwrap();
        let old = r#"{"theme":"dark","editor_font_size":19,"line_numbers":true,"formula_library":true,
            "check_formulas":false,"dark_pdf_pages":true,"remote_images":true,"ask_enabled":true,"brush_size":4.0}"#;
        store.connection().execute("INSERT INTO settings (id, state) VALUES (1, ?1)", [old]).unwrap();
        let settings = store.settings().unwrap();
        assert_eq!((settings.theme, settings.brush_size), (Theme::Dark, 4.0));
        assert_eq!((settings.notes.size, settings.notes.line_numbers), (19, LineNumbers::Absolute));
        assert!(settings.notes.formula_library && settings.notes.remote_images && !settings.notes.check_formulas);
        assert_eq!(settings.views.pdf_pages, PageAppearance::AlwaysDark);
        assert!(settings.shows_ask());
    }
}
