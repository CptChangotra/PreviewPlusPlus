use crate::{Result, Store};
use model::settings::Settings;
use rusqlite::OptionalExtension;

impl Store {
    pub fn settings(&self) -> Result<Settings> {
        let state: Option<String> =
            self.connection().query_row("SELECT state FROM settings", [], |row| row.get(0)).optional()?;
        Ok(state.and_then(|state| serde_json::from_str(&state).ok()).unwrap_or_default())
    }

    pub fn save_settings(&self, settings: &Settings) -> Result<()> {
        self.connection().execute(
            "INSERT INTO settings (id, state) VALUES (1, ?1) ON CONFLICT (id) DO UPDATE SET state = ?1",
            [serde_json::to_string(settings)?],
        )?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::settings::Theme;

    #[test]
    fn settings_start_with_defaults_and_stick() {
        let store = Store::in_memory().unwrap();
        assert_eq!(store.settings().unwrap(), Settings::default());
        let dark = Settings { theme: Theme::Dark, ..Default::default() };
        store.save_settings(&dark).unwrap();
        assert_eq!(store.settings().unwrap(), dark);
    }
}
