use crate::{Result, Store};
use model::session::Session;
use rusqlite::{OptionalExtension, params};
use uuid::Uuid;

impl Store {
    /// The workspace's open tabs, or an empty session when there are none to restore.
    /// `None` for a workspace that has never been open.
    pub fn session(&self, workspace: Uuid) -> Result<Option<Session>> {
        let sql = "SELECT state FROM sessions WHERE workspace_id = ?1";
        let state: Option<String> =
            self.connection().query_row(sql, [workspace.to_string()], |row| row.get(0)).optional()?;
        // Starting with no tabs is better than not starting at all.
        Ok(state.map(|state| serde_json::from_str(&state).unwrap_or_default()))
    }

    pub fn save_session(&self, workspace: Uuid, session: &Session) -> Result<()> {
        self.connection().execute(
            "INSERT INTO sessions (workspace_id, state) VALUES (?1, ?2)
             ON CONFLICT (workspace_id) DO UPDATE SET state = ?2",
            params![workspace.to_string(), serde_json::to_string(session)?],
        )?;
        Ok(())
    }
}
