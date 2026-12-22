use crate::{Result, Store};
use model::workspace::{Workspace, WorkspaceKind};
use rusqlite::{OptionalExtension, Row, params};
use uuid::Uuid;

const COLUMNS: &str = "id, name, root, color, kind, position";

impl Store {
    pub fn workspaces(&self) -> Result<Vec<Workspace>> {
        let connection = self.connection();
        let mut statement = connection.prepare(&format!("SELECT {COLUMNS} FROM workspaces ORDER BY position, name"))?;
        let rows = statement.query_map([], read)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn workspace(&self, id: Uuid) -> Result<Option<Workspace>> {
        let sql = format!("SELECT {COLUMNS} FROM workspaces WHERE id = ?1");
        Ok(self.connection().query_row(&sql, [id.to_string()], read).optional()?)
    }

    /// Adds the workspace, or replaces the one with the same id.
    pub fn save_workspace(&self, workspace: &Workspace) -> Result<()> {
        self.connection().execute(
            "INSERT INTO workspaces (id, name, root, color, kind, position) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT (id) DO UPDATE SET name = ?2, root = ?3, color = ?4, kind = ?5, position = ?6",
            params![
                workspace.id.to_string(),
                workspace.name,
                workspace.root,
                serde_json::to_string(&workspace.color)?,
                serde_json::to_string(&workspace.kind)?,
                workspace.position,
            ],
        )?;
        Ok(())
    }

    /// Forgets the workspace, its tabs and its tags. The files stay where they are.
    pub fn delete_workspace(&self, id: Uuid) -> Result<()> {
        self.connection().execute("DELETE FROM workspaces WHERE id = ?1", [id.to_string()])?;
        Ok(())
    }

    /// Counts up, so that the workspace with the highest number is the one used last.
    pub fn mark_used(&self, id: Uuid) -> Result<()> {
        let sql = "UPDATE workspaces SET used = (SELECT MAX(used) + 1 FROM workspaces) WHERE id = ?1";
        self.connection().execute(sql, [id.to_string()])?;
        Ok(())
    }

    /// Only folders count. A document opened on its own is not where someone works.
    pub fn last_used_workspace(&self) -> Result<Option<Uuid>> {
        let sql = "SELECT id FROM workspaces WHERE used > 0 AND kind = ?1 ORDER BY used DESC LIMIT 1";
        let kind = serde_json::to_string(&WorkspaceKind::Folder)?;
        let id: Option<String> = self.connection().query_row(sql, [kind], |row| row.get(0)).optional()?;
        Ok(id.and_then(|id| id.parse().ok()))
    }

    pub fn next_workspace_position(&self) -> Result<i64> {
        let sql = "SELECT COALESCE(MAX(position) + 1, 0) FROM workspaces";
        Ok(self.connection().query_row(sql, [], |row| row.get(0))?)
    }
}

fn read(row: &Row<'_>) -> rusqlite::Result<Workspace> {
    let id: String = row.get(0)?;
    let color: String = row.get(3)?;
    let kind: String = row.get(4)?;
    Ok(Workspace {
        id: Uuid::parse_str(&id)
            .map_err(|error| rusqlite::Error::FromSqlConversionFailure(0, rusqlite::types::Type::Text, error.into()))?,
        name: row.get(1)?,
        root: row.get(2)?,
        // A colour this version does not know is no reason to lose the workspace.
        color: serde_json::from_str(&color).unwrap_or_default(),
        kind: serde_json::from_str(&kind).unwrap_or(WorkspaceKind::Folder),
        position: row.get(5)?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::{
        document::{DocumentKind, StatusTag},
        session::{Pane, Session, Tab},
        workspace::WorkspaceColor,
    };

    fn workspace(name: &str) -> Workspace {
        Workspace {
            id: Uuid::new_v4(),
            name: name.into(),
            root: format!("/study/{name}"),
            color: WorkspaceColor::Rose,
            kind: WorkspaceKind::Folder,
            position: 0,
        }
    }

    #[test]
    fn everything_is_still_there_after_reopening() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("nested/app.sqlite");
        let course = workspace("Algebra");
        let tab = Tab::new(Pane::new("slides.pdf", DocumentKind::Pdf));
        let session = Session { active_tab: Some(tab.id), tabs: vec![tab], ..Default::default() };
        {
            let store = Store::open(&path).unwrap();
            store.save_workspace(&course).unwrap();
            store.save_session(course.id, &session).unwrap();
            store.set_status_tag(course.id, "slides.pdf", Some(StatusTag::Doing)).unwrap();
        }
        let store = Store::open(&path).unwrap();
        assert_eq!(store.workspaces().unwrap(), std::slice::from_ref(&course));
        assert_eq!(store.session(course.id).unwrap(), session);
        assert_eq!(store.status_tags(course.id).unwrap()["slides.pdf"], StatusTag::Doing);
    }

    #[test]
    fn deleting_a_workspace_forgets_its_state() {
        let store = Store::in_memory().unwrap();
        let course = workspace("Physics");
        store.save_workspace(&course).unwrap();
        store.set_status_tag(course.id, "a.md", Some(StatusTag::Todo)).unwrap();
        store.delete_workspace(course.id).unwrap();
        assert!(store.workspace(course.id).unwrap().is_none());
        assert!(store.status_tags(course.id).unwrap().is_empty());
    }
}
