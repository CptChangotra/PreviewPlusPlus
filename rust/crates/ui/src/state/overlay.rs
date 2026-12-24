//! Things that appear above the window, one at a time.

use super::App;
use leptos::prelude::*;
use model::{document::DocumentKind, pdf::NewSignature};
use std::sync::Arc;

/// What an overlay does with the answer. A `Callback` would vanish together with the menu
/// that opened the overlay, while this lives as long as the overlay needs it.
pub type Answer<T> = Arc<dyn Fn(T) + Send + Sync>;

#[derive(Clone)]
pub enum Overlay {
    /// Finds files by their names, for a start only those in `folder`.
    QuickOpen {
        folder: Option<String>,
    },
    /// Looks through the text of all files, for `query` to begin with.
    Search {
        query: String,
    },
    Settings,
    Shortcuts,
    NewWorkspace,
    NewGroup,
    /// A folder of the server, by its absolute path.
    PickFolder {
        title: String,
        chosen: Answer<String>,
    },
    /// `ppp -n pdf` asks for a PDF in some folder, with a name it may have been given.
    NewDocument {
        pdf_in: Option<(String, String)>,
    },
    /// Chooses pages of another PDF: its path, the pages, and whether they go after the current one.
    SlideIn(Answer<(String, Vec<usize>, bool)>),
    /// Chooses a file of the workspace and hands over its path.
    PickFile {
        kind: DocumentKind,
        chosen: Answer<String>,
    },
    /// Where a copy of the document at `path` goes: a folder of the workspace, and a name.
    SaveAs {
        path: String,
        /// What there is to know about the copy.
        text: Option<&'static str>,
        chosen: Answer<(String, String)>,
    },
    /// Options and preview for printing the note that has the focus.
    Print,
    /// Draws a signature, or reads one from a picture, then hands it over.
    Signature(Answer<NewSignature>),
    Question(Question),
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum SettingsTab {
    #[default]
    Workspaces,
    Views,
    Markdown,
    Search,
    Updates,
    About,
}

/// Asks before doing something.
#[derive(Clone)]
pub struct Question {
    pub title: String,
    pub text: String,
    pub action: String,
    pub confirmed: Answer<()>,
    /// A second thing that could be done instead.
    pub other: Option<(String, Answer<()>)>,
    pub cancelled: Option<Answer<()>>,
    /// Whether there is nothing to decide, only to read.
    pub is_notice: bool,
}

impl Question {
    pub fn new(
        title: impl Into<String>,
        action: impl Into<String>,
        confirmed: impl Fn() + Send + Sync + 'static,
    ) -> Self {
        Self {
            title: title.into(),
            text: String::new(),
            action: action.into(),
            confirmed: Arc::new(move |()| confirmed()),
            other: None,
            cancelled: None,
            is_notice: false,
        }
    }

    pub fn text(self, text: impl Into<String>) -> Self {
        Self { text: text.into(), ..self }
    }
}

impl App {
    pub fn show_overlay(self, overlay: Overlay) {
        // What is asked while the settings are open leads back to them.
        let is_step = matches!(overlay, Overlay::Question(_) | Overlay::NewWorkspace);
        let has_settings = matches!(self.overlay.get_untracked(), Some(Overlay::Settings));
        self.back_to_settings.set_value(is_step && has_settings);
        self.overlay.set(Some(overlay));
    }

    pub fn close_overlay(self) {
        let back = self.back_to_settings.with_value(|back| back.then_some(Overlay::Settings));
        self.back_to_settings.set_value(false);
        self.overlay.set(back);
    }

    pub fn ask(self, question: Question) {
        self.show_overlay(Overlay::Question(question));
    }

    /// Says what went wrong in a dialog that waits until it was read.
    pub fn explain(self, title: String, text: String) {
        let shown = self.overlay.with_untracked(|overlay| match overlay {
            Some(Overlay::Question(question)) if question.is_notice => Some(question.clone()),
            _ => None,
        });
        // More than one thing can go wrong at once.
        self.ask(match shown {
            Some(before) => Question { text: format!("{}\n\n{title}\n{text}", before.text), ..before },
            None => Question { is_notice: true, ..Question::new(title, "OK", || {}).text(text) },
        });
    }
}
