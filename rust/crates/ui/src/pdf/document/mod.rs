//! A PDF as the server knows it, and the changes to it.

mod changes;
mod pictures;
mod queue;

use super::geometry::selection::Texts;
use crate::{
    api::{Project, Result},
    browser,
    state::App,
};
use changes::Change;
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::ErrorCode,
    document::FileVersion,
    pdf::{Annotation, PageLink, PdfInfo},
};
use queue::Queue;
use std::{
    collections::{HashMap, HashSet},
    time::Duration,
};

#[derive(Clone, Copy)]
pub struct PdfDocument {
    app: App,
    pub project: Project,
    pub path: Memo<String>,
    /// `None` while loading.
    pub info: RwSignal<Option<PdfInfo>>,
    pub problem: RwSignal<Option<String>>,
    /// What is on the pages, with the changes that are still on their way.
    pub annotations: Memo<Vec<Annotation>>,
    /// The annotations that the file has.
    saved: RwSignal<Vec<Annotation>>,
    /// What the pictures of the pages do not show yet.
    changes: RwSignal<Vec<Change>>,
    pub texts: RwSignal<Texts>,
    pub links: RwSignal<Vec<PageLink>>,
    requested: StoredValue<HashSet<usize>>,
    queue: StoredValue<Queue>,
    /// Pictures that were just added, as addresses that contain them.
    added_pictures: StoredValue<HashMap<String, String>>,
}

impl PdfDocument {
    pub fn open(app: App, project: Project, path: Memo<String>) -> Self {
        let saved = RwSignal::new(Vec::new());
        let changes = RwSignal::new(Vec::new());
        let document = Self {
            app,
            project,
            path,
            info: RwSignal::new(None),
            problem: RwSignal::new(None),
            annotations: Memo::new(move |_| saved.with(|saved| changes.with(|new| changes::apply(saved, new)))),
            saved,
            changes,
            texts: RwSignal::new(Texts::new()),
            links: RwSignal::new(Vec::new()),
            requested: StoredValue::new(HashSet::new()),
            queue: StoredValue::new(Queue::default()),
            added_pictures: StoredValue::new(HashMap::new()),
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

    /// Whether something new has not reached the file yet.
    pub fn is_saving(self) -> bool {
        self.changes.with_untracked(|changes| changes.iter().any(|change| !change.is_saved))
    }

    pub fn page_count(self) -> usize {
        self.info.with(|info| info.as_ref().map_or(0, |info| info.pages.len()))
    }

    /// What the document itself calls a page, such as "iv".
    pub fn page_label(self, page: usize) -> Option<String> {
        self.info.with(|info| info.as_ref()?.labels.get(page).filter(|label| !label.is_empty()).cloned())
    }

    /// Width and height of a page, in points.
    pub fn page_size(self, page: usize) -> Option<(f64, f64)> {
        self.info.with(|info| info.as_ref()?.pages.get(page).map(|page| (page.width, page.height)))
    }

    pub fn is_read_only(self) -> bool {
        self.info.with(|info| info.as_ref().is_some_and(|info| info.read_only))
    }

    /// Like `is_read_only`, for code that does not have to hear of changes.
    pub fn is_locked(self) -> bool {
        untrack(|| self.is_read_only())
    }

    /// Waits until the file has all changes, then returns its path and version.
    pub async fn settled(self) -> Option<(String, FileVersion)> {
        while self.queue.try_with_value(Queue::is_working)? {
            browser::pause(Duration::from_millis(40)).await;
        }
        Some((self.path.try_get_untracked()?, self.info.try_get_untracked()??.version))
    }

    pub fn annotation(self, id: &str) -> Option<Annotation> {
        self.annotations.with(|all| all.iter().find(|annotation| annotation.id == id).cloned())
    }

    /// Fetches the file's state and, if it is a new version, everything that depends on it.
    pub fn refresh(self) {
        let path = self.path.get_untracked();
        spawn_local(async move {
            match self.project.pdf_info(&path).await {
                Ok(info) => {
                    let known = self.info.try_get_untracked().flatten().map(|known| known.version);
                    if known.as_ref() != Some(&info.version) {
                        let annotations = self.project.annotations(&path).await;
                        self.accept(info, annotations, false);
                        self.read_links(&path).await;
                    }
                }
                Err(error) if error.code == ErrorCode::NotSignedIn => self.app.report(error),
                Err(error) => drop(self.problem.try_set(Some(error.message))),
            }
        });
    }

    /// Fetches a page's words, once.
    pub fn read_page(self, page: usize) {
        let is_new = self.requested.try_update_value(|requested| requested.insert(page));
        if is_new != Some(true) {
            return;
        }
        let path = self.path.get_untracked();
        spawn_local(async move {
            let lines = self.project.pdf_text(&path, page).await.unwrap_or_default();
            self.texts.try_update(|texts| drop(texts.insert(page, lines)));
        });
    }

    /// Shows a new version of the file.
    fn accept(self, info: PdfInfo, annotations: Result<Vec<Annotation>>, keeps_pages: bool) {
        self.problem.try_set(None);
        if !keeps_pages {
            self.requested.try_update_value(HashSet::clear);
            self.texts.try_update(HashMap::clear);
        }
        self.info.try_set(Some(info));
        match annotations {
            Ok(annotations) => drop(self.saved.try_set(annotations)),
            Err(error) => self.app.report(error),
        }
    }

    async fn read_links(self, path: &str) {
        let links = self.project.pdf_links(path).await.unwrap_or_default();
        self.links.try_set(links);
    }
}
