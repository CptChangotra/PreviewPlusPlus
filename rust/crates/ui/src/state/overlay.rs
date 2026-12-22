//! Things that appear above the window, one at a time.

use super::App;
use leptos::prelude::*;
use model::document::DocumentKind;
use std::sync::Arc;

/// What an overlay does with the answer. A `Callback` would vanish together with the menu
/// that opened the overlay, while this lives as long as the overlay needs it.
pub type Answer<T> = Arc<dyn Fn(T) + Send + Sync>;

#[derive(Clone)]
pub enum Overlay {
    QuickOpen,
    Search,
    Settings,
    Shortcuts,
    NewWorkspace,
    /// Chooses a file of the workspace and hands over its path.
    PickFile {
        kind: DocumentKind,
        chosen: Answer<String>,
    },
    /// Draws a signature, then hands it over as a base64 PNG.
    Signature(Answer<String>),
    Prompt(Prompt),
    Question(Question),
}

/// Asks for a name.
#[derive(Clone)]
pub struct Prompt {
    pub title: String,
    pub value: String,
    pub action: String,
    pub submit: Answer<String>,
}

/// Asks before doing something.
#[derive(Clone)]
pub struct Question {
    pub title: String,
    pub text: String,
    pub action: String,
    pub confirmed: Answer<()>,
}

impl App {
    pub fn show_overlay(self, overlay: Overlay) {
        self.overlay.set(Some(overlay));
    }

    pub fn close_overlay(self) {
        self.overlay.set(None);
    }

    pub fn prompt(self, prompt: Prompt) {
        self.show_overlay(Overlay::Prompt(prompt));
    }

    pub fn ask(self, question: Question) {
        self.show_overlay(Overlay::Question(question));
    }
}
