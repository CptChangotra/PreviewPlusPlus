//! The text of a note, and its way to the disk and back.

use crate::{
    api::Project,
    browser::{Debounce, on_leave},
    state::App,
};
use latex::generate::with_boxes;
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::{ApiError, ErrorCode},
    document::{DocumentKind, FileVersion},
    file::{SaveText, file_name},
    markdown::{RenderRequest, RenderedNote},
};
use std::sync::{Arc, Mutex, PoisonError};
use uuid::Uuid;

#[derive(Clone, Copy)]
pub struct NoteDocument {
    pub app: App,
    pub pane: Uuid,
    pub kind: DocumentKind,
    pub project: Project,
    pub path: Memo<String>,
    pub text: RwSignal<String>,
    /// Where the user is writing. `None` while they are not.
    pub cursor: RwSignal<Option<usize>>,
    /// Counts how often the text was replaced from outside the editor.
    pub replaced: RwSignal<u32>,
    pub status: RwSignal<Status>,
    pub rendered: RwSignal<RenderedNote>,
    save_pause: Debounce,
    render_pause: Debounce,
    /// Shared with the task that saves, which may outlive the view.
    outbox: StoredValue<Arc<Mutex<Outbox>>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Status {
    Loading,
    Saved,
    Unsaved,
    /// The file on disk is neither what was loaded nor what is being written.
    Conflict,
    Unreadable(String),
}

#[derive(Default)]
struct Outbox {
    /// The version the next save replaces. `None` until the file has been loaded.
    base: Option<FileVersion>,
    /// The newest text that has not been sent.
    waiting: Option<String>,
    is_working: bool,
}

impl NoteDocument {
    pub fn open(app: App, project: Project, pane: Uuid, kind: DocumentKind, path: Memo<String>) -> Self {
        let document = Self {
            app,
            pane,
            kind,
            project,
            path,
            text: RwSignal::new(String::new()),
            cursor: RwSignal::new(None),
            replaced: RwSignal::new(0),
            status: RwSignal::new(Status::Loading),
            rendered: RwSignal::new(RenderedNote::default()),
            save_pause: Debounce::new(500),
            render_pause: Debounce::new(120),
            outbox: StoredValue::new(Arc::default()),
        };
        document.load();
        document.keep_rendered();
        Effect::new(move || {
            let is_changed = app.changed.with(|paths| path.with_untracked(|path| paths.contains(path)));
            if is_changed && document.status.get_untracked() == Status::Saved {
                document.load();
            }
        });
        let save_the_rest = move || {
            if document.status.get_untracked() == Status::Unsaved {
                document.save();
            }
        };
        on_leave(move || {
            save_the_rest();
            matches!(document.status.get_untracked(), Status::Unsaved | Status::Conflict)
        });
        on_cleanup(save_the_rest);
        app.hold_while(move || {
            let name = path.with(|path| file_name(path).to_owned());
            match document.status.get() {
                Status::Conflict => Some(format!("There are two versions of “{name}”. Choose one first.")),
                Status::Unsaved => Some(format!("“{name}” is not saved yet.")),
                _ => None,
            }
        });
        document
    }

    /// Takes the text from the disk, unless it is what the editor already has.
    pub fn load(self) {
        let path = self.path.get_untracked();
        spawn_local(async move {
            let result = self.project.text(&path).await;
            let Some(outbox) = self.outbox.try_get_value() else { return };
            match result {
                Ok(file) => {
                    let mut outbox = outbox.lock().unwrap_or_else(PoisonError::into_inner);
                    if outbox.base.replace(file.version.clone()) != Some(file.version) {
                        outbox.waiting = None;
                        self.text.set(file.text);
                        self.replaced.update(|count| *count += 1);
                    }
                    self.status.set(Status::Saved);
                }
                Err(error) if error.code == ErrorCode::NotSignedIn => self.app.report(error),
                Err(error) => self.status.set(Status::Unreadable(error.message)),
            }
        });
    }

    /// Called with every keystroke.
    pub fn typed(self, text: String) {
        self.text.set(text);
        if self.status.get_untracked() != Status::Conflict {
            self.status.set(Status::Unsaved);
            self.save_pause.run(move || self.save());
        }
    }

    /// Overwrites the other program's version, which the user has decided against.
    pub fn keep_mine(self) {
        let path = self.path.get_untracked();
        spawn_local(async move {
            match self.project.text(&path).await {
                Ok(theirs) => {
                    let Some(outbox) = self.outbox.try_get_value() else { return };
                    outbox.lock().unwrap_or_else(PoisonError::into_inner).base = Some(theirs.version);
                    self.status.set(Status::Unsaved);
                    self.save();
                }
                Err(error) => self.app.report(error),
            }
        });
    }

    /// Hands the current text to the task that saves, starting it if needed.
    fn save(self) {
        let outbox = self.outbox.get_value();
        let mut waiting = outbox.lock().unwrap_or_else(PoisonError::into_inner);
        waiting.waiting = Some(self.text.get_untracked());
        if !waiting.is_working {
            waiting.is_working = true;
            drop(waiting);
            spawn_local(self.work(outbox, self.path.get_untracked()));
        }
    }

    async fn work(self, outbox: Arc<Mutex<Outbox>>, path: String) {
        let _hold = self.app.hold(format!("“{}” is still being saved.", file_name(&path)));
        let next = || {
            let mut outbox = outbox.lock().unwrap_or_else(PoisonError::into_inner);
            let job = outbox.base.clone().zip(outbox.waiting.take());
            outbox.is_working = job.is_some();
            job
        };
        while let Some((base, text)) = next() {
            match self.project.save_text(&path, &SaveText { text: text.clone(), base }).await {
                Ok(version) => {
                    outbox.lock().unwrap_or_else(PoisonError::into_inner).base = Some(version);
                    // More may have been typed while this was on its way.
                    if self.text.try_with_untracked(|now| *now == text) == Some(true) {
                        self.status.set(Status::Saved);
                    }
                }
                Err(error) => {
                    outbox.lock().unwrap_or_else(PoisonError::into_inner).is_working = false;
                    return self.saving_failed(error);
                }
            }
        }
    }

    fn saving_failed(self, error: ApiError) {
        if error.code == ErrorCode::Conflict {
            self.status.set(Status::Conflict);
        } else {
            // The text stays marked as unsaved and is sent again with the next keystroke.
            self.app.report(error);
        }
    }

    fn keep_rendered(self) {
        if self.kind != DocumentKind::Markdown {
            return;
        }
        // The formula that is being written shows what is still empty.
        let shown = Memo::new(move |_| {
            let cursor = self.cursor.get();
            self.text
                .with(|text| cursor.and_then(|at| with_boxes(text, at.min(text.len()))).unwrap_or_else(|| text.clone()))
        });
        Effect::new(move || {
            let request = RenderRequest { path: self.path.get(), text: shown.get() };
            // Links may lead somewhere now, or no longer.
            self.app.tree.track();
            self.render_pause.run(move || {
                spawn_local(async move {
                    let result = self.project.render(&request).await;
                    if shown.try_with_untracked(|text| *text == request.text) != Some(true) {
                        return;
                    }
                    match result {
                        Ok(rendered) => self.rendered.set(rendered),
                        Err(error) => self.app.report(error),
                    }
                });
            });
        });
    }
}
