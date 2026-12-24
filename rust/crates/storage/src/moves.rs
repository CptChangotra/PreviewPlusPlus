//! Files that are somewhere else now.

use crate::{Result, Store};
use model::file::below;

impl Store {
    /// Follows a renamed or moved file or folder in every workspace, group and list. Both paths
    /// are absolute.
    pub fn follow_move(&self, from: &str, to: &str) -> Result<()> {
        for place in self.workspaces()? {
            let (old, new) = (place.local(from), place.local(to));
            self.move_status_tags(place.id, &old, &new)?;
            if let Some(mut session) = self.session(place.id)? {
                let before = session.clone();
                session.renamed(&old, &new);
                if session != before {
                    self.save_session(place.id, &session)?;
                }
            }
        }
        for table in ["listed_files", "recents", "book_states", "book_marks"] {
            let connection = self.connection();
            let mut statement = connection.prepare(&format!("SELECT DISTINCT path FROM {table}"))?;
            let known = statement.query_map([], |row| row.get(0))?.collect::<rusqlite::Result<Vec<String>>>()?;
            for path in known {
                if let Some(rest) = below(&path, from) {
                    // The new path may be on the list as well. Then the old one is one too many.
                    let sql = format!("UPDATE OR REPLACE {table} SET path = ?2 WHERE path = ?1");
                    connection.execute(&sql, [&path, &format!("{to}{rest}")])?;
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::{
        document::{DocumentKind, StatusTag},
        session::{Pane, Session, Tab},
        workspace::{Workspace, WorkspaceColor},
    };

    #[test]
    fn everyone_who_knows_the_file_follows() {
        let store = Store::in_memory().unwrap();
        let color = WorkspaceColor::Sage;
        let course = Workspace::folder("Algebra", "/study/algebra", color);
        let group = Workspace::group("Exam", None, color, vec!["/study/algebra/old/a.pdf".into()]);
        for (place, path) in [(&course, "old/a.pdf"), (&group, "/study/algebra/old/a.pdf")] {
            store.save_workspace(place).unwrap();
            let tabs = vec![Tab::new(Pane::new(path, DocumentKind::Pdf))];
            store.save_session(place.id, &Session { tabs, ..Default::default() }).unwrap();
            store.set_status_tag(place.id, path, Some(StatusTag::Done)).unwrap();
        }
        store.follow_move("/study/algebra/old", "/study/algebra/new").unwrap();
        for (place, path) in [(&course, "new/a.pdf"), (&group, "/study/algebra/new/a.pdf")] {
            assert_eq!(store.session(place.id).unwrap().unwrap().tabs[0].panes[0].path, path);
            assert_eq!(store.status_tags(place.id).unwrap().into_keys().collect::<Vec<_>>(), [path]);
        }
        assert_eq!(store.workspace(group.id).unwrap().unwrap().files, ["/study/algebra/new/a.pdf"]);
    }
}
