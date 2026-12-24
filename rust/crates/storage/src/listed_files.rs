use crate::{Result, Store};
use rusqlite::{Connection, params};
use std::collections::HashMap;
use uuid::Uuid;

impl Store {
    /// Puts files on the list of a group or workspace, unless they are there already.
    pub fn list_files(&self, workspace: Uuid, paths: &[String]) -> Result<()> {
        let id = workspace.to_string();
        let mut connection = self.connection();
        let transaction = connection.transaction()?;
        for path in paths {
            transaction.execute(
                "INSERT OR IGNORE INTO listed_files (workspace_id, path, position)
                 SELECT ?1, ?2, COALESCE(MAX(position) + 1, 0) FROM listed_files WHERE workspace_id = ?1",
                params![id, path],
            )?;
        }
        Ok(transaction.commit()?)
    }

    pub fn unlist_files(&self, workspace: Uuid, paths: &[String]) -> Result<()> {
        let connection = self.connection();
        for path in paths {
            let values = params![workspace.to_string(), path];
            connection.execute("DELETE FROM listed_files WHERE workspace_id = ?1 AND path = ?2", values)?;
        }
        Ok(())
    }
}

/// Every list, by the id of its workspace.
pub(crate) fn read(connection: &Connection) -> rusqlite::Result<HashMap<String, Vec<String>>> {
    let mut statement = connection.prepare("SELECT workspace_id, path FROM listed_files ORDER BY position, path")?;
    let mut lists: HashMap<String, Vec<String>> = HashMap::new();
    let mut rows = statement.query([])?;
    while let Some(row) = rows.next()? {
        lists.entry(row.get(0)?).or_default().push(row.get(1)?);
    }
    Ok(lists)
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::workspace::{Workspace, WorkspaceColor};

    #[test]
    fn a_group_keeps_its_files_in_order_and_once() {
        let store = Store::in_memory().unwrap();
        let group = Workspace::group("Exam", None, WorkspaceColor::Ocean, vec!["/b.pdf".into(), "/a.pdf".into()]);
        store.save_workspace(&group).unwrap();
        store.list_files(group.id, &["/a.pdf".into(), "/c.pdf".into()]).unwrap();
        let files = || store.workspace(group.id).unwrap().unwrap().files;
        assert_eq!(files(), ["/b.pdf", "/a.pdf", "/c.pdf"]);
        store.unlist_files(group.id, &["/a.pdf".into()]).unwrap();
        assert_eq!(files(), ["/b.pdf", "/c.pdf"]);
    }
}
