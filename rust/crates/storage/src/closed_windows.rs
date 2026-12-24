//! Windows that can come back (Swift: ClosedRestoreEntry).

use crate::{Result, Store};
use model::workspace::WorkspaceKind;
use rusqlite::{OptionalExtension, params};
use uuid::Uuid;

/// As many as the macOS app keeps.
const MOST: u32 = 40;

impl Store {
    /// Remembers what a window showed when it was closed, at `time` in seconds.
    pub fn window_closed(&self, workspace: Uuid, time: i64) -> Result<()> {
        let connection = self.connection();
        connection.execute("DELETE FROM closed_windows WHERE workspace_id = ?1", [workspace.to_string()])?;
        connection.execute(
            "INSERT INTO closed_windows (workspace_id, closed_at) SELECT id, ?2 FROM workspaces WHERE id = ?1",
            params![workspace.to_string(), time],
        )?;
        // Nothing else leads back to a Solo window, so the ones that fall off the list are gone.
        let solo = serde_json::to_string(&WorkspaceKind::Solo)?;
        let old = "SELECT workspace_id FROM closed_windows ORDER BY id DESC LIMIT -1 OFFSET ?1";
        connection
            .execute(&format!("DELETE FROM workspaces WHERE kind = ?2 AND id IN ({old})"), params![MOST, solo])?;
        connection.execute(&format!("DELETE FROM closed_windows WHERE workspace_id IN ({old})"), [MOST])?;
        Ok(())
    }

    /// The one that was closed last, and when.
    pub fn last_closed_window(&self) -> Result<Option<(Uuid, i64)>> {
        let sql = "SELECT workspace_id, closed_at FROM closed_windows ORDER BY id DESC LIMIT 1";
        let last =
            self.connection().query_row(sql, [], |row| Ok((row.get::<_, String>(0)?, row.get(1)?))).optional()?;
        Ok(last.and_then(|(id, time)| Some((id.parse().ok()?, time))))
    }

    pub fn is_window_closed(&self, workspace: Uuid) -> Result<bool> {
        let sql = "SELECT EXISTS (SELECT 1 FROM closed_windows WHERE workspace_id = ?1)";
        Ok(self.connection().query_row(sql, [workspace.to_string()], |row| row.get(0))?)
    }

    /// A window shows it again. Says whether it was on the list.
    pub fn window_reopened(&self, workspace: Uuid) -> Result<bool> {
        let sql = "DELETE FROM closed_windows WHERE workspace_id = ?1";
        Ok(self.connection().execute(sql, [workspace.to_string()])? > 0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::workspace::{Workspace, WorkspaceColor};

    #[test]
    fn the_last_window_comes_back_first() {
        let store = Store::in_memory().unwrap();
        let course = Workspace::folder("Algebra", "/a", WorkspaceColor::Sage);
        let alone = Workspace::solo("", vec!["/b.pdf".into()]);
        for (time, place) in [&course, &alone, &course].into_iter().enumerate() {
            store.save_workspace(place).unwrap();
            store.window_closed(place.id, time as i64).unwrap();
        }
        assert_eq!(store.last_closed_window().unwrap(), Some((course.id, 2)));
        assert!(store.window_reopened(course.id).unwrap());
        assert!(!store.window_reopened(course.id).unwrap());
        assert_eq!(store.last_closed_window().unwrap(), Some((alone.id, 1)));
    }

    #[test]
    fn only_solo_windows_are_forgotten_for_good() {
        let store = Store::in_memory().unwrap();
        let course = Workspace::folder("Algebra", "/a", WorkspaceColor::Sage);
        let mut places = vec![course.clone()];
        places.extend((0..=MOST).map(|_| Workspace::solo("", Vec::new())));
        for (time, place) in places.iter().enumerate() {
            store.save_workspace(place).unwrap();
            store.window_closed(place.id, time as i64).unwrap();
        }
        assert!(store.workspace(course.id).unwrap().is_some(), "a workspace is on the list of workspaces");
        assert!(store.workspace(places[1].id).unwrap().is_none());
        assert!(store.workspace(places[2].id).unwrap().is_some());
        assert_eq!(store.workspaces().unwrap().len(), 1 + MOST as usize);
    }
}
