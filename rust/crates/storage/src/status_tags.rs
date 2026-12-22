use crate::{Result, Store};
use model::document::StatusTag;
use rusqlite::params;
use std::collections::HashMap;
use uuid::Uuid;

impl Store {
    /// Tags by relative path.
    pub fn status_tags(&self, workspace: Uuid) -> Result<HashMap<String, StatusTag>> {
        let connection = self.connection();
        let mut statement = connection.prepare("SELECT path, tag FROM status_tags WHERE workspace_id = ?1")?;
        let rows = statement
            .query_map([workspace.to_string()], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows.into_iter().filter_map(|(path, tag)| Some((path, serde_json::from_str(&tag).ok()?))).collect())
    }

    pub fn set_status_tag(&self, workspace: Uuid, path: &str, tag: Option<StatusTag>) -> Result<()> {
        let id = workspace.to_string();
        match tag {
            Some(tag) => self.connection().execute(
                "INSERT INTO status_tags (workspace_id, path, tag) VALUES (?1, ?2, ?3)
                 ON CONFLICT (workspace_id, path) DO UPDATE SET tag = ?3",
                params![id, path, serde_json::to_string(&tag)?],
            )?,
            None => self
                .connection()
                .execute("DELETE FROM status_tags WHERE workspace_id = ?1 AND path = ?2", params![id, path])?,
        };
        Ok(())
    }

    /// Follows a file or folder to its new path, so renaming never loses a tag.
    pub fn move_status_tags(&self, workspace: Uuid, from: &str, to: &str) -> Result<()> {
        for (path, tag) in self.status_tags(workspace)? {
            let Some(rest) = path.strip_prefix(from).filter(|rest| rest.is_empty() || rest.starts_with('/')) else {
                continue;
            };
            self.set_status_tag(workspace, &path, None)?;
            self.set_status_tag(workspace, &format!("{to}{rest}"), Some(tag))?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::workspace::{Workspace, WorkspaceColor, WorkspaceKind};

    #[test]
    fn tags_follow_a_renamed_folder_but_not_its_namesakes() {
        let store = Store::in_memory().unwrap();
        let id = Uuid::new_v4();
        store
            .save_workspace(&Workspace {
                id,
                name: "W".into(),
                root: "/w".into(),
                color: WorkspaceColor::Sage,
                kind: WorkspaceKind::Folder,
                position: 0,
            })
            .unwrap();
        for path in ["week1/a.pdf", "week10/b.pdf"] {
            store.set_status_tag(id, path, Some(StatusTag::Done)).unwrap();
        }
        store.move_status_tags(id, "week1", "Week One").unwrap();
        let mut paths: Vec<_> = store.status_tags(id).unwrap().into_keys().collect();
        paths.sort();
        assert_eq!(paths, ["Week One/a.pdf", "week10/b.pdf"]);
    }
}
