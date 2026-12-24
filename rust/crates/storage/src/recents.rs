use crate::{Result, Store};
use model::{
    document::DocumentKind,
    recent::{BookPlace, Recent},
};
use rusqlite::{Row, params};

/// As many as the macOS app keeps.
const MOST: u32 = 25;

impl Store {
    /// The last one first.
    pub fn recents(&self) -> Result<Vec<Recent>> {
        let connection = self.connection();
        let sql = "SELECT path, kind, title, place, opened FROM recents ORDER BY opened DESC, rowid DESC";
        let mut statement = connection.prepare(sql)?;
        let rows = statement.query_map([], read)?;
        Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?.into_iter().flatten().collect())
    }

    pub fn remember_recent(&self, recent: &Recent) -> Result<()> {
        let connection = self.connection();
        // Written anew instead of updated, so that it counts as the last one even within the same second.
        connection.execute("DELETE FROM recents WHERE path = ?1", [&recent.path])?;
        connection.execute(
            "INSERT INTO recents (path, kind, title, place, opened) VALUES (?1, ?2, ?3, ?4, ?5)",
            params![
                recent.path,
                serde_json::to_string(&recent.kind)?,
                recent.title,
                serde_json::to_string(&recent.place)?,
                recent.opened,
            ],
        )?;
        // Books have a list of their own.
        connection.execute(
            "DELETE FROM recents WHERE (kind = ?1) = ?2 AND rowid NOT IN (
                 SELECT rowid FROM recents WHERE (kind = ?1) = ?2 ORDER BY opened DESC, rowid DESC LIMIT ?3)",
            params![serde_json::to_string(&DocumentKind::Epub)?, recent.kind == DocumentKind::Epub, MOST],
        )?;
        Ok(())
    }

    pub fn forget_recent(&self, path: &str) -> Result<()> {
        self.connection().execute("DELETE FROM recents WHERE path = ?1", [path])?;
        Ok(())
    }
}

/// `None` for a kind of document that only another version of the app knows.
fn read(row: &Row<'_>) -> rusqlite::Result<Option<Recent>> {
    let (kind, place): (String, String) = (row.get(1)?, row.get(3)?);
    let Ok(kind) = serde_json::from_str(&kind) else { return Ok(None) };
    let place: Option<BookPlace> = serde_json::from_str(&place).unwrap_or_default();
    Ok(Some(Recent { path: row.get(0)?, kind, title: row.get(2)?, place, opened: row.get(4)? }))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn recent(path: &str, kind: DocumentKind, opened: i64) -> Recent {
        Recent { path: path.into(), kind, title: path.into(), place: None, opened }
    }

    #[test]
    fn the_last_ones_are_kept_and_books_do_not_push_files_out() {
        let store = Store::in_memory().unwrap();
        store.remember_recent(&recent("/first.pdf", DocumentKind::Pdf, 1)).unwrap();
        for number in 0..30 {
            store.remember_recent(&recent(&format!("/{number}.epub"), DocumentKind::Epub, 2)).unwrap();
        }
        let known = store.recents().unwrap();
        assert_eq!(known.len(), 26, "25 books and the file");
        assert_eq!((known[0].path.as_str(), known[25].path.as_str()), ("/29.epub", "/first.pdf"));

        let place = Some(BookPlace { chapter: 3, ratio: 0.5 });
        store.remember_recent(&Recent { place, ..recent("/7.epub", DocumentKind::Epub, 2) }).unwrap();
        let known = store.recents().unwrap();
        assert_eq!((known.len(), known[0].path.as_str(), known[0].place), (26, "/7.epub", place));
        store.forget_recent("/7.epub").unwrap();
        assert_eq!(store.recents().unwrap().len(), 25);
    }
}
