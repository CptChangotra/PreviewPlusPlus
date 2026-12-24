//! What is remembered about books (Swift: WorkspaceStore+EPUBAnnotations.swift, +Settings.swift).

use crate::{Result, Store};
use model::book::{BookMark, BookMemory, BookState};
use rusqlite::{OptionalExtension, params};
use uuid::Uuid;

impl Store {
    /// `path` is absolute. The marks are in reading order.
    pub fn book(&self, path: &str) -> Result<BookMemory> {
        let connection = self.connection();
        let state = connection
            .query_row("SELECT state FROM book_states WHERE path = ?1", [path], |row| row.get::<_, String>(0))
            .optional()?;
        let mut statement = connection.prepare("SELECT mark FROM book_marks WHERE path = ?1")?;
        let marks = statement.query_map([path], |row| row.get::<_, String>(0))?;
        let mut marks = marks
            .collect::<rusqlite::Result<Vec<_>>>()?
            .iter()
            // One that only another version of the app understands stays where it is.
            .filter_map(|mark| serde_json::from_str::<BookMark>(mark).ok())
            .collect::<Vec<_>>();
        marks.sort_by_key(|mark| (mark.chapter, mark.created));
        Ok(BookMemory { state: state.and_then(|state| serde_json::from_str(&state).ok()), marks })
    }

    pub fn save_book_state(&self, path: &str, state: &BookState) -> Result<()> {
        self.connection().execute(
            "INSERT INTO book_states (path, state) VALUES (?1, ?2)
             ON CONFLICT (path) DO UPDATE SET state = excluded.state",
            params![path, serde_json::to_string(state)?],
        )?;
        Ok(())
    }

    /// Adds a mark, or changes the one with the same id.
    pub fn save_book_mark(&self, path: &str, mark: &BookMark) -> Result<()> {
        self.connection().execute(
            "INSERT INTO book_marks (id, path, mark) VALUES (?1, ?2, ?3)
             ON CONFLICT (id) DO UPDATE SET path = excluded.path, mark = excluded.mark",
            params![mark.id.to_string(), path, serde_json::to_string(mark)?],
        )?;
        Ok(())
    }

    pub fn delete_book_mark(&self, id: Uuid) -> Result<()> {
        self.connection().execute("DELETE FROM book_marks WHERE id = ?1", [id.to_string()])?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::{
        book::{BookLook, MarkKind, Theme},
        pdf::InkColor,
        recent::BookPlace,
    };

    fn mark(chapter: usize, created: i64) -> BookMark {
        BookMark {
            id: Uuid::new_v4(),
            chapter,
            start: "epubcfi(/4!0:1)".into(),
            end: "epubcfi(/4!0:5)".into(),
            quote: "word".into(),
            kind: MarkKind::Highlight,
            color: InkColor::Blue,
            note: None,
            created,
        }
    }

    #[test]
    fn a_book_is_found_as_it_was_left() {
        let store = Store::in_memory().unwrap();
        assert_eq!(store.book("/a.epub").unwrap(), BookMemory::default());
        let state = BookState {
            place: BookPlace { chapter: 3, ratio: 0.5 },
            look: Some(BookLook { theme: Theme::Paper, ..Default::default() }),
            ..Default::default()
        };
        store.save_book_state("/a.epub", &state).unwrap();
        let (late, early, mut first) = (mark(1, 9), mark(1, 5), mark(0, 7));
        for mark in [&late, &early, &first] {
            store.save_book_mark("/a.epub", mark).unwrap();
        }
        first.note = Some("Look".into());
        store.save_book_mark("/a.epub", &first).unwrap();
        store.delete_book_mark(late.id).unwrap();
        assert_eq!(store.book("/a.epub").unwrap(), BookMemory { state: Some(state), marks: vec![first, early] });
        assert_eq!(store.book("/b.epub").unwrap(), BookMemory::default());
    }

    #[test]
    fn it_follows_the_file() {
        let store = Store::in_memory().unwrap();
        store.save_book_state("/shelf/a.epub", &BookState::default()).unwrap();
        store.save_book_mark("/shelf/a.epub", &mark(0, 1)).unwrap();
        store.follow_move("/shelf", "/books").unwrap();
        let moved = store.book("/books/a.epub").unwrap();
        assert_eq!((moved.state.is_some(), moved.marks.len()), (true, 1));
        assert_eq!(store.book("/shelf/a.epub").unwrap(), BookMemory::default());
    }
}
