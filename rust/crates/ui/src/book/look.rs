//! How the book looks, and what takes on its colours.

use super::BookDocument;
use crate::state::{App, OpenDocument};
use leptos::prelude::*;
use model::book::{BookLook, Palette};

impl BookDocument {
    /// What was chosen for this book, or for all.
    pub fn look(self) -> BookLook {
        self.own_look.get().unwrap_or_else(|| self.app.settings.with(|settings| settings.book_look.clone()))
    }

    /// The same with the theme that is being tried on.
    pub(super) fn shown_look(self) -> BookLook {
        let mut look = self.look();
        if let Some(theme) = self.tried_theme.get() {
            look.choose_theme(theme);
        }
        look
    }

    /// Changes this book only. A new theme is also the one for books that have none yet.
    pub(super) fn change_look(self, change: impl FnOnce(&mut BookLook)) {
        let mut look = untrack(|| self.look());
        let before = look.theme;
        change(&mut look);
        let theme = look.theme;
        self.own_look.set(Some(look));
        if theme != before {
            self.app.change_settings(|settings| settings.book_look.choose_theme(theme));
        }
        self.save_soon();
    }

    pub fn palette(self) -> Palette {
        self.shown_look().theme.palette(self.app.is_dark.get())
    }
}

impl App {
    /// The colours of the book that has the focus. Its tab and the pills above it have the same.
    pub fn page_colors(self) -> Option<Palette> {
        match self.focused_document()? {
            OpenDocument::Book(book) => Some(book.palette()),
            _ => None,
        }
    }
}

/// The value of `data-theme` for something that lies on a page with these colours.
pub fn theme_name(palette: &Palette) -> &'static str {
    if palette.is_dark { "dark" } else { "light" }
}
