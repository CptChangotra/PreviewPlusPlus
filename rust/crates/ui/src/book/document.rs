//! One view of a book.

use super::{marks::History, script::OpenPage};
use crate::{api::Project, browser::Debounce, find::Find, pdf::Tool, state::App};
use leptos::{html, prelude::*, task::spawn_local};
use model::{
    book::{Book, BookLook, BookMark, BookMatch, BookState, Theme},
    file::file_name,
    recent::BookPlace,
    session::Zoom,
};
use uuid::Uuid;

/// What a chapter shows as soon as it is there.
#[derive(Clone, Debug, PartialEq)]
pub enum Goal {
    /// Where the reader was the last time.
    Resume,
    /// The part of the chapter that a link names.
    Fragment(String),
    /// Words that were searched for, and which of the places that have them.
    Words(String, usize),
    Mark(Uuid),
}

#[derive(Clone, Copy)]
pub struct BookDocument {
    pub app: App,
    pub project: Project,
    pub pane: Uuid,
    pub path: Memo<String>,
    pub book: RwSignal<Option<Book>>,
    pub chapter: Memo<usize>,

    pub(super) frame: NodeRef<html::Iframe>,
    pub(super) page: StoredValue<Option<OpenPage>, LocalStorage>,
    pub(super) goal: StoredValue<Option<Goal>>,
    /// A link has led to a page of the book that is in no chapter. Nothing can be kept about it.
    pub is_outside: RwSignal<bool>,
    /// A page is only visible once it has its look.
    pub(super) is_shown: RwSignal<bool>,

    pub find: Find,
    pub(super) matches: RwSignal<Vec<BookMatch>>,

    /// As the server knows it, and a little newer.
    pub(super) state: StoredValue<BookState>,
    pub(super) save_pause: Debounce,
    /// Where the reader has come to rest.
    pub(super) place: RwSignal<BookPlace>,
    /// `None` looks as all books do.
    pub(super) own_look: RwSignal<Option<BookLook>>,
    /// The theme under the pointer is tried on.
    pub(super) tried_theme: RwSignal<Option<Theme>>,

    pub marks: RwSignal<Vec<BookMark>>,
    pub(super) history: RwSignal<History>,
    /// Highlighting, underlining, striking through or writing a note.
    pub tool: RwSignal<Option<Tool>>,
    /// The mark that is open in the card.
    pub editing: RwSignal<Option<Uuid>>,
}

impl BookDocument {
    pub(super) fn open(app: App, project: Project, pane: Uuid, path: Memo<String>) -> Self {
        let document = Self {
            app,
            project,
            pane,
            path,
            book: RwSignal::new(None),
            chapter: Memo::new(move |_| app.pane(pane).map_or(0, |pane| pane.view.page)),
            frame: NodeRef::new(),
            page: StoredValue::new_local(None),
            goal: StoredValue::new(Some(Goal::Resume)),
            is_outside: RwSignal::new(false),
            is_shown: RwSignal::new(false),
            find: Find::new(app),
            matches: RwSignal::new(Vec::new()),
            state: StoredValue::new(BookState::default()),
            save_pause: Debounce::new(350),
            place: RwSignal::new(BookPlace::default()),
            own_look: RwSignal::new(None),
            tried_theme: RwSignal::new(None),
            marks: RwSignal::new(Vec::new()),
            history: RwSignal::new(History::default()),
            tool: RwSignal::new(None),
            editing: RwSignal::new(None),
        };
        spawn_local(async move {
            let path = path.get_untracked();
            let (book, memory) = futures_util::join!(project.book(&path), project.book_memory(&path));
            match memory {
                Ok(memory) => document.remember(memory),
                Err(error) => app.fail(format!(
                    "Could not load the notes and highlights for {}. {}",
                    file_name(&path),
                    error.message
                )),
            }
            match book {
                Ok(book) => drop(document.book.try_set(Some(book))),
                Err(error) => app.report(error),
            }
        });
        document.follow_jumps();
        document.keep_finding();
        document
    }

    pub fn chapter_count(self) -> usize {
        self.book.with(|book| book.as_ref().map_or(0, |book| book.chapters.len()))
    }

    /// The title of the open chapter.
    pub fn chapter_title(self) -> String {
        let chapter = self.chapter.get();
        self.book
            .with(|book| book.as_ref().and_then(|book| book.chapters.get(chapter)).map(|chapter| chapter.title.clone()))
            .unwrap_or_default()
    }

    pub fn title(self) -> Option<String> {
        self.book.with(|book| book.as_ref().map(|book| book.title.trim().to_owned())).filter(|title| !title.is_empty())
    }

    /// Where the reader is.
    pub fn place(self) -> BookPlace {
        self.place.get()
    }

    /// 1 is the normal size.
    pub fn factor(self) -> f64 {
        match self.app.pane(self.pane).and_then(|pane| pane.view.zoom) {
            Some(Zoom::Scale(factor)) => factor,
            _ => 1.0,
        }
    }

    /// `None` goes back to the normal size.
    pub fn zoom_by(self, by: Option<f64>) {
        let factor = by.map_or(1.0, |by| (untrack(|| self.factor()) + by).clamp(0.5, 3.0));
        self.app.update_view(self.pane, |view| view.zoom = Some(Zoom::Scale(factor)));
        self.state.update_value(|state| state.zoom = Some(factor));
        self.save_soon();
    }
}
