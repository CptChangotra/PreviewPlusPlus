//! What to do with a text whose file changed or vanished, or could not be written
//! (Swift: `reloadDocument`, `forceSaveDocument` and `saveDocumentAs` in WorkspaceSessionController).

use super::document::{NoteDocument, Status, Trouble};
use crate::state::{Overlay, Question};
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::{ApiError, ErrorCode},
    document::DocumentKind,
    file::{SaveText, file_name},
};
use std::sync::Arc;

impl NoteDocument {
    fn title(self) -> String {
        self.path.with_untracked(|path| file_name(path).to_owned())
    }

    /// Saving did not work.
    pub(super) fn not_saved(self, error: ApiError) {
        if error.code == ErrorCode::NotSignedIn {
            return self.app.report(error);
        }
        let (reason, needs_choice) = match error.code {
            ErrorCode::Conflict => ("The file has changed on disk since it was opened.".to_owned(), true),
            ErrorCode::NotFound => ("The original file was moved or deleted.".to_owned(), true),
            _ => (error.message, false),
        };
        let text = format!("Could not save {}. {reason}", self.title());
        self.app.fail(text.clone());
        self.status.set(Status::Stuck(Trouble { text, needs_choice, is_written: true }));
    }

    /// "Reload"
    pub fn reload(self) {
        if !self.status.with_untracked(Status::is_unsaved) {
            return self.load_anew();
        }
        let question =
            Question::new(format!("Reload “{}” from disk?", self.title()), "Reload", move || self.load_anew());
        self.app.ask(question.text("This discards the unsaved changes in this tab."));
    }

    /// "Overwrite": the user has decided against the version on the disk.
    pub fn overwrite(self) {
        let (path, text) = (self.path.get_untracked(), self.source());
        spawn_local(async move {
            match self.project.save_text(&path, &SaveText { text: text.clone(), base: None }).await {
                Ok(version) => {
                    self.now_saved(version, &text);
                    self.app.tell(format!("Saved {} (overwrote disk changes)", file_name(&path)));
                }
                Err(error) => self.not_saved(error),
            }
        });
    }

    /// "Save As…" and "Recover to New File…"
    pub fn save_as(self) {
        let chosen = Arc::new(move |(folder, name)| spawn_local(self.save_to(folder, name)));
        self.app.show_overlay(Overlay::SaveAs { path: self.path.get_untracked(), text: None, chosen });
    }

    async fn save_to(self, folder: String, name: String) {
        let name = with_kind(name, self.kind, &self.title());
        let text = self.source();
        let parts = js_sys::Array::of1(&text.as_str().into());
        let Ok(file) = web_sys::Blob::new_with_str_sequence(&parts) else { return };
        let saved = async {
            let path = self.project.upload(&folder, &name, &file).await?.path.unwrap_or_default();
            let version = self.project.text(&path).await?.version;
            Ok::<_, ApiError>((path, version))
        };
        match saved.await {
            Ok((path, version)) => {
                self.app.refresh_tree().await;
                let new_name = file_name(&path).to_owned();
                self.app.session.update(|session| {
                    if let Some(pane) = session.pane_mut(self.pane) {
                        pane.path = path;
                    }
                });
                self.now_saved(version, &text);
                self.app.tell(format!("Saved as {new_name}"));
            }
            Err(error) => self.app.fail(format!("Save As failed. {}", error.message)),
        }
    }
}

/// A note stays a note, whatever was typed as its name.
fn with_kind(name: String, kind: DocumentKind, old_name: &str) -> String {
    if DocumentKind::detect(&name) == Some(kind) {
        return name;
    }
    match old_name.rsplit_once('.') {
        Some((_, extension)) => format!("{name}.{extension}"),
        None => name,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_new_name_keeps_the_kind_of_file() {
        let named = |name: &str| with_kind(name.into(), DocumentKind::Markdown, "Old.md");
        assert_eq!(named("New"), "New.md");
        assert_eq!(named("New.markdown"), "New.markdown");
        assert_eq!(named("Version 2.5"), "Version 2.5.md");
    }
}
