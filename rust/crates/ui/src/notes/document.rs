//! The text of a note, and its way to the disk and back.

use super::{json::Json, rich::Rich};
use crate::{
    api::Project,
    browser::{Debounce, on_leave},
    state::{App, Stake},
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::ErrorCode,
    document::{DocumentKind, FileVersion},
    file::{SaveText, file_name},
    markdown::{RenderRequest, RenderedNote},
    session::MarkdownMode,
};
use rtf::Runs;
use std::sync::{Arc, Mutex, PoisonError};
use uuid::Uuid;

const NOT_RICH: &str = "The file is damaged, or it is not rich text.";

#[derive(Clone, Copy)]
pub struct NoteDocument {
    pub app: App,
    pub pane: Uuid,
    pub kind: DocumentKind,
    pub project: Project,
    pub path: Memo<String>,
    /// What the editor shows. Not all files are that and nothing else, see [`Self::source`].
    pub text: RwSignal<String>,
    /// How rich text looks.
    pub rich: Rich,
    /// The file behind indented JSON.
    pub json: Json,
    /// Where the user is writing. `None` while they are not.
    pub cursor: RwSignal<Option<usize>>,
    /// Counts how often the text was replaced from outside the editor.
    pub replaced: RwSignal<u32>,
    /// What was there before that, if it can be undone.
    before: StoredValue<Option<(String, Runs)>>,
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
    /// The text cannot go where it belongs.
    Stuck(Trouble),
    Unreadable(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Trouble {
    /// A sentence for the user.
    pub text: String,
    /// The file on disk is gone, or neither what was loaded nor what is being written.
    pub needs_choice: bool,
    /// Whether the user wrote something that is in no file.
    pub is_written: bool,
}

impl Status {
    /// Whether the user wrote something that is in no file.
    pub fn is_unsaved(&self) -> bool {
        matches!(self, Self::Unsaved | Self::Stuck(Trouble { is_written: true, .. }))
    }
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
            rich: Rich::new(),
            json: Json::new(kind),
            cursor: RwSignal::new(None),
            replaced: RwSignal::new(0),
            before: StoredValue::new(None),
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
            document.status.with_untracked(Status::is_unsaved)
        });
        on_cleanup(save_the_rest);
        app.hold_while(move || {
            let name = path.with(|path| file_name(path).to_owned());
            match document.status.get() {
                Status::Stuck(Trouble { text, is_written: true, .. }) => Some((Stake::Decision, text)),
                Status::Unsaved => Some((Stake::Words, format!("“{name}” is not saved yet."))),
                _ => None,
            }
        });
        document
    }

    pub fn mode(self) -> MarkdownMode {
        self.app
            .pane(self.pane)
            .filter(|_| self.kind == DocumentKind::Markdown)
            .map(|pane| pane.view.markdown_mode)
            .unwrap_or_default()
    }

    /// Whether the disk does not have the latest words yet.
    pub fn is_unsaved(self) -> bool {
        self.status.with(Status::is_unsaved)
    }

    /// Whether the text can be changed right now.
    pub fn is_writable(self) -> bool {
        self.mode() == MarkdownMode::Edit
            && !self.app.is_floating()
            && self.rich.lock.with(Option::is_none)
            && !self.json.is_spread()
    }

    /// Takes the text from the disk, unless it is what the editor already has.
    pub fn load(self) {
        self.read(false);
    }

    /// Takes the text from the disk, whatever the editor has.
    pub(super) fn load_anew(self) {
        self.read(true);
    }

    fn read(self, is_forced: bool) {
        let path = self.path.get_untracked();
        spawn_local(async move {
            let result = self.project.text(&path).await;
            let Some(outbox) = self.outbox.try_get_value() else { return };
            match result {
                Ok(file) => {
                    let mut outbox = outbox.lock().unwrap_or_else(PoisonError::into_inner);
                    if outbox.base.replace(file.version.clone()) != Some(file.version) || is_forced {
                        let before = (self.written(), self.rich.runs.get_untracked());
                        let Some(text) = self.take_in(file.text) else {
                            outbox.base = None;
                            return self.status.set(Status::Unreadable(NOT_RICH.to_owned()));
                        };
                        outbox.waiting = None;
                        self.before.set_value(Some(before));
                        self.text.set(text);
                        self.replaced.update(|count| *count += 1);
                    }
                    self.status.set(Status::Saved);
                }
                Err(error) if error.code == ErrorCode::NotSignedIn => self.app.report(error),
                // What was read before is still there.
                Err(error) if error.code == ErrorCode::NotFound && self.is_loaded() => {
                    let text = "The original file was moved or deleted.".to_owned();
                    let is_written = self.status.with_untracked(Status::is_unsaved);
                    self.status.set(Status::Stuck(Trouble { text, needs_choice: true, is_written }));
                }
                Err(error) => self.status.set(Status::Unreadable(error.message)),
            }
        });
    }

    /// What there is to see of a file.
    fn take_in(self, file: String) -> Option<String> {
        match self.kind {
            DocumentKind::Rtf => self.rich.read(&file).ok(),
            DocumentKind::Json => Some(self.json.read(file)),
            _ => Some(file),
        }
    }

    /// What belongs into the file. `None` if the view is gone.
    fn try_source(self) -> Option<String> {
        match self.kind {
            DocumentKind::Rtf => self.text.try_with_untracked(|text| self.rich.source(text)),
            DocumentKind::Json => self.json.raw.try_get_untracked(),
            _ => self.text.try_get_untracked(),
        }
    }

    pub(super) fn source(self) -> String {
        self.try_source().unwrap_or_default()
    }

    /// What can be edited. Of JSON that is the file, however it is shown.
    pub fn written(self) -> String {
        if self.kind == DocumentKind::Json { self.json.raw.get_untracked() } else { self.text.get_untracked() }
    }

    /// The same before the file was read again.
    pub fn take_before(self) -> Option<(String, Runs)> {
        self.before.try_update_value(Option::take).flatten()
    }

    /// Called with every keystroke.
    pub fn typed(self, text: String) {
        if self.kind == DocumentKind::Json {
            self.json.raw.set(text.clone());
        }
        self.text.set(text);
        self.changed();
    }

    /// There is something to save.
    pub(super) fn changed(self) {
        match self.status.get_untracked() {
            Status::Stuck(trouble) if trouble.needs_choice => {
                self.status.set(Status::Stuck(Trouble { is_written: true, ..trouble }));
            }
            _ => {
                self.status.set(Status::Unsaved);
                self.save_pause.run(move || self.save());
            }
        }
    }

    fn is_loaded(self) -> bool {
        let outbox = self.outbox.try_get_value();
        outbox.is_some_and(|outbox| outbox.lock().unwrap_or_else(PoisonError::into_inner).base.is_some())
    }

    /// The disk has this text now. More may have been typed in the meantime.
    pub(super) fn now_saved(self, version: FileVersion, text: &str) {
        let Some(outbox) = self.outbox.try_get_value() else { return };
        outbox.lock().unwrap_or_else(PoisonError::into_inner).base = Some(version);
        if self.source() == text {
            self.status.set(Status::Saved);
        } else {
            self.status.set(Status::Unsaved);
            self.save();
        }
    }

    /// Hands the current text to the task that saves, starting it if needed.
    pub fn save(self) {
        let outbox = self.outbox.get_value();
        let mut waiting = outbox.lock().unwrap_or_else(PoisonError::into_inner);
        waiting.waiting = Some(self.source());
        if !waiting.is_working {
            waiting.is_working = true;
            drop(waiting);
            spawn_local(self.work(outbox, self.path.get_untracked()));
        }
    }

    async fn work(self, outbox: Arc<Mutex<Outbox>>, path: String) {
        let _hold = self.app.hold(Stake::Words, format!("“{}” is still being saved.", file_name(&path)));
        let next = || {
            let mut outbox = outbox.lock().unwrap_or_else(PoisonError::into_inner);
            let job = outbox.base.clone().zip(outbox.waiting.take());
            outbox.is_working = job.is_some();
            job
        };
        while let Some((base, text)) = next() {
            match self.project.save_text(&path, &SaveText { text: text.clone(), base: Some(base) }).await {
                Ok(version) => {
                    outbox.lock().unwrap_or_else(PoisonError::into_inner).base = Some(version);
                    // More may have been typed while this was on its way.
                    if self.try_source() == Some(text) {
                        self.status.set(Status::Saved);
                    }
                }
                Err(error) => {
                    outbox.lock().unwrap_or_else(PoisonError::into_inner).is_working = false;
                    // The view may be gone by now.
                    if self.status.try_get_untracked().is_some() {
                        self.not_saved(error);
                    } else {
                        self.app.report(error);
                    }
                    return;
                }
            }
        }
    }

    fn keep_rendered(self) {
        if self.kind != DocumentKind::Markdown {
            return;
        }
        Effect::new(move || {
            let request = RenderRequest { path: self.path.get(), text: self.text.get() };
            // Links may lead somewhere now, or no longer.
            self.app.tree.track();
            // So may line breaks and HTML mean something else.
            self.app.settings_saved.track();
            self.render_pause.run(move || {
                spawn_local(async move {
                    let result = self.project.render(&request).await;
                    if self.text.try_with_untracked(|text| *text == request.text) != Some(true) {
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
