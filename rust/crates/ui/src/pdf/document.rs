//! A PDF as the server knows it, and the queue of changes to it.

use super::selection::Texts;
use crate::{
    api::{Project, Result},
    state::App,
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::ErrorCode,
    document::FileVersion,
    file::file_name,
    pdf::{Annotation, AnnotationShape, InkColor, PageLink, PdfEdit, PdfEditRequest, PdfInfo},
};
use std::{
    collections::{HashMap, HashSet, VecDeque},
    sync::{Arc, Mutex, PoisonError},
};

#[derive(Clone, Copy)]
pub struct PdfDocument {
    app: App,
    pub project: Project,
    pub path: Memo<String>,
    /// `None` while loading.
    pub info: RwSignal<Option<PdfInfo>>,
    pub problem: RwSignal<Option<String>>,
    pub annotations: RwSignal<Vec<Annotation>>,
    pub texts: RwSignal<Texts>,
    pub links: RwSignal<HashMap<usize, Vec<PageLink>>>,
    /// Drawn on top of the page until the picture of the page contains them.
    pub pending: RwSignal<Vec<Pending>>,
    requested: StoredValue<HashSet<usize>>,
    /// Shared with the task that works through it, which may outlive the view.
    queue: StoredValue<Arc<Mutex<Queue>>>,
}

#[derive(Clone, PartialEq)]
pub struct Pending {
    pub page: usize,
    pub color: InkColor,
    pub shape: AnnotationShape,
    is_saved: bool,
}

enum Job {
    Edit(PdfEdit),
    Undo,
    Redo,
}

#[derive(Default)]
struct Queue {
    jobs: VecDeque<Job>,
    is_working: bool,
}

impl PdfDocument {
    /// Whether something new has not reached the file yet.
    pub fn is_saving(self) -> bool {
        self.pending.with_untracked(|pending| pending.iter().any(|item| !item.is_saved))
    }

    pub fn open(app: App, project: Project, path: Memo<String>) -> Self {
        let document = Self {
            app,
            project,
            path,
            info: RwSignal::new(None),
            problem: RwSignal::new(None),
            annotations: RwSignal::new(Vec::new()),
            texts: RwSignal::new(Texts::new()),
            links: RwSignal::new(HashMap::new()),
            pending: RwSignal::new(Vec::new()),
            requested: StoredValue::new(HashSet::new()),
            queue: StoredValue::new(Arc::default()),
        };
        document.refresh();
        // Another program, or another window, may change the file.
        Effect::new(move || {
            let is_changed = app.changed.with(|paths| document.path.with_untracked(|path| paths.contains(path)));
            if is_changed && !document.is_working() {
                document.refresh();
            }
        });
        document
    }

    pub fn page_count(self) -> usize {
        self.info.with(|info| info.as_ref().map_or(0, |info| info.pages.len()))
    }

    pub fn is_read_only(self) -> bool {
        self.info.with(|info| info.as_ref().is_some_and(|info| info.read_only))
    }

    /// Fetches the file's state and, if it is a new version, everything that depends on it.
    pub fn refresh(self) {
        let path = self.path.get_untracked();
        spawn_local(async move {
            match self.project.pdf_info(&path).await {
                Ok(info) => {
                    let known = self.info.try_get_untracked().flatten().map(|known| known.version);
                    if known.as_ref() != Some(&info.version) {
                        self.accept(info, &path, false).await;
                    }
                }
                Err(error) if error.code == ErrorCode::NotSignedIn => self.app.report(error),
                Err(error) => self.problem.set(Some(error.message)),
            }
        });
    }

    /// Fetches a page's words and links, once.
    pub fn read_page(self, page: usize) {
        let is_new = self.requested.try_update_value(|requested| requested.insert(page));
        if is_new != Some(true) {
            return;
        }
        let path = self.path.get_untracked();
        spawn_local(async move {
            let (lines, links) =
                futures_util::join!(self.project.pdf_text(&path, page), self.project.pdf_links(&path, page));
            self.texts.update(|texts| drop(texts.insert(page, lines.unwrap_or_default())));
            self.links.update(|all| drop(all.insert(page, links.unwrap_or_default())));
        });
    }

    pub fn edit(self, edit: PdfEdit) {
        if let PdfEdit::AddAnnotation { page, color, shape } = &edit {
            let added = Pending { page: *page, color: *color, shape: shape.clone(), is_saved: false };
            self.pending.update(|pending| pending.push(added));
        }
        self.enqueue(Job::Edit(edit));
    }

    pub fn undo(self) {
        if self.info.with_untracked(|info| info.as_ref().is_some_and(|info| info.can_undo)) || self.is_working() {
            self.enqueue(Job::Undo);
        }
    }

    pub fn redo(self) {
        if self.info.with_untracked(|info| info.as_ref().is_some_and(|info| info.can_redo)) || self.is_working() {
            self.enqueue(Job::Redo);
        }
    }

    /// The picture of a page has arrived, with everything saved so far in it.
    pub fn page_drawn(self, page: usize) {
        self.pending.update(|pending| pending.retain(|item| item.page != page || !item.is_saved));
    }

    fn is_working(self) -> bool {
        self.queue.with_value(|queue| queue.lock().unwrap_or_else(PoisonError::into_inner).is_working)
    }

    /// Every change names the version it is based on, so changes must happen one after the other.
    fn enqueue(self, job: Job) {
        let Some(Some(info)) = self.info.try_get_untracked() else { return };
        let (Some(queue), Some(path)) = (self.queue.try_get_value(), self.path.try_get_untracked()) else { return };
        let mut waiting = queue.lock().unwrap_or_else(PoisonError::into_inner);
        waiting.jobs.push_back(job);
        if !waiting.is_working {
            waiting.is_working = true;
            drop(waiting);
            spawn_local(self.work(queue, path, info.version));
        }
    }

    /// Goes on after the view has been closed, so that the last stroke is not lost.
    async fn work(self, queue: Arc<Mutex<Queue>>, path: String, mut version: FileVersion) {
        let _hold = self.app.hold(format!("“{}” is still being saved.", file_name(&path)));
        let next = || {
            let mut queue = queue.lock().unwrap_or_else(PoisonError::into_inner);
            let job = queue.jobs.pop_front();
            queue.is_working = job.is_some();
            job
        };
        while let Some(job) = next() {
            let keeps_pages = matches!(
                &job,
                Job::Edit(
                    PdfEdit::AddAnnotation { .. }
                        | PdfEdit::UpdateAnnotation { .. }
                        | PdfEdit::RemoveAnnotations { .. }
                )
            );
            let is_addition = matches!(&job, Job::Edit(PdfEdit::AddAnnotation { .. }));
            match self.run(job, &path, &version).await {
                Ok(info) => {
                    version = info.version.clone();
                    if is_addition {
                        // Additions are saved in the order they were made, so it is the oldest unsaved one.
                        self.pending.update(|pending| {
                            if let Some(oldest) = pending.iter_mut().find(|item| !item.is_saved) {
                                oldest.is_saved = true;
                            }
                        });
                    }
                    self.accept(info, &path, keeps_pages).await;
                }
                Err(error) => {
                    // Later changes build on this one, so they go as well.
                    let mut queue = queue.lock().unwrap_or_else(PoisonError::into_inner);
                    queue.jobs.clear();
                    queue.is_working = false;
                    self.pending.update(Vec::clear);
                    let is_conflict = error.code == ErrorCode::Conflict;
                    self.app.report(error);
                    if is_conflict {
                        self.app.tell("The new version has been loaded. Please repeat your last change.");
                    }
                    if self.path.try_get_untracked().is_some() {
                        self.refresh();
                    }
                    return;
                }
            }
        }
    }

    async fn run(self, job: Job, path: &str, base: &FileVersion) -> Result<PdfInfo> {
        match job {
            Job::Edit(edit) => self.project.edit_pdf(path, &PdfEditRequest { base: base.clone(), edit }).await,
            Job::Undo => self.project.undo_pdf(path, base).await,
            Job::Redo => self.project.redo_pdf(path, base).await,
        }
    }

    /// Shows a new version of the file.
    async fn accept(self, info: PdfInfo, path: &str, keeps_pages: bool) {
        let annotations = self.project.annotations(path).await;
        self.problem.set(None);
        if !keeps_pages {
            self.requested.try_update_value(HashSet::clear);
            self.links.update(HashMap::clear);
            self.texts.update(HashMap::clear);
        }
        self.info.set(Some(info));
        match annotations {
            Ok(annotations) => self.annotations.set(annotations),
            Err(error) => self.app.report(error),
        }
    }
}
