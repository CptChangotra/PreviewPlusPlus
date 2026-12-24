//! Picture in Picture (Swift: WorkspaceSessionController+PictureInPicture.swift).
//!
//! A document floats in a window of its own, which shows the same interface with nothing but the
//! document. Such a window belongs to the one it was lifted out of.

use super::{App, Jump, OpenDocument, Overlay};
use crate::{api, browser, notes};
use leptos::{prelude::*, task::spawn_local};
use model::{
    document::DocumentKind,
    floating::{Floating, FloatingSize, Followed},
    session::ViewState,
    window::Start,
};
use std::collections::HashMap;
use uuid::Uuid;

#[derive(Clone, Copy)]
pub struct FloatingDocuments {
    /// Those of all windows.
    all: RwSignal<Vec<Floating>>,
    /// The windows that this page has opened for them. The desktop app does that by itself.
    windows: StoredValue<HashMap<Uuid, web_sys::Window>, LocalStorage>,
}

impl FloatingDocuments {
    pub fn new() -> Self {
        Self { all: RwSignal::default(), windows: StoredValue::new_local(HashMap::new()) }
    }
}

impl App {
    // The window that a document was lifted out of.

    /// Whether the document floats, and this is the window it goes back to.
    pub fn is_afloat(self, path: &str) -> bool {
        self.afloat(path).is_some()
    }

    /// Whether any document of this window floats.
    pub fn has_floating(self) -> bool {
        self.floating.all.with(|all| all.iter().any(|floating| floating.owner == self.window))
    }

    fn afloat(self, path: &str) -> Option<Uuid> {
        let place = self.workspace.get()?;
        let is_it = |floating: &&Floating| floating.owner == self.window && floating.shows(place, path);
        self.floating.all.with(|all| all.iter().find(is_it).map(|floating| floating.id))
    }

    /// Whether there is something to see in the document. The graph cannot leave its window.
    pub fn can_float(self, path: &str) -> bool {
        let pane = self.session.with(|session| {
            session.tabs.iter().flat_map(|tab| &tab.panes).find(|pane| pane.path == path).map(|pane| pane.id)
        });
        let is_broken = match pane.and_then(|pane| self.document(pane)) {
            Some(OpenDocument::Pdf(viewer)) => viewer.document.problem.with(Option::is_some),
            Some(OpenDocument::Note(note)) => {
                note.document.status.with(|status| matches!(status, notes::Status::Unreadable(_)))
            }
            _ => false,
        };
        DocumentKind::detect(path).is_some() && !is_broken
    }

    pub fn toggle_floating_focused(self) {
        if let Some(pane) = self.session.with_untracked(|session| session.focused().cloned()) {
            self.toggle_floating(&pane.path);
        }
    }

    /// Lifts a document into a floating window, or closes that.
    pub fn toggle_floating(self, path: &str) {
        if let Some(id) = untrack(|| self.afloat(path)) {
            return spawn_local(self.sink(id));
        }
        let (Some(kind), true) = (DocumentKind::detect(path), untrack(|| self.can_float(path))) else { return };
        self.open_behind(path);
        spawn_local(self.float(path.to_owned(), kind));
    }

    async fn float(self, path: String, kind: DocumentKind) {
        let Some(place) = self.workspace.get_untracked() else { return };
        let pane = self.session.with_untracked(|session| {
            session.tabs.iter().flat_map(|tab| &tab.panes).find(|pane| pane.path == path).cloned()
        });
        let view = pane.as_ref().map_or_else(ViewState::default, |pane| pane.view.clone());
        let line = match pane.and_then(|pane| untrack(|| self.document(pane.id))) {
            Some(OpenDocument::Note(editor)) => notes::top_line(editor),
            _ => None,
        };
        let ratio = self.ratio_of(&path, kind, view.page).await;
        let known = self.settings.with_untracked(|settings| settings.floating.get(&kind).copied());
        let size = FloatingSize::starting(kind, known, ratio, browser::screen_size());
        let floating = Floating { line, size, ..Floating::new(self.window, place, &path, kind, &view) };
        if let Err(error) = api::open_floating(&floating).await {
            return self.report(error);
        }
        if !untrack(|| self.is_desktop()) {
            self.open_floating_window(&floating).await;
        }
    }

    /// The height of the page or picture for a width of one.
    async fn ratio_of(self, path: &str, kind: DocumentKind, page: usize) -> Option<f64> {
        let project = self.project()?;
        let (width, height) = match kind {
            DocumentKind::Pdf => {
                let info = project.pdf_info(path).await.ok()?;
                info.pages.get(page).map(|page| (page.width, page.height))?
            }
            DocumentKind::Image => browser::picture_size(&project.file_url(path)).await?,
            _ => return None,
        };
        (width > 0.0).then(|| height / width)
    }

    async fn open_floating_window(self, floating: &Floating) {
        let id = floating.id;
        let address = format!("/?{}", Start::Floating(id).query());
        let size = (floating.size.width, floating.size.height);
        match browser::float(&address, size, move || spawn_local(self.sink(id))).await {
            Some(window) => self.floating.windows.update_value(|all| drop(all.insert(id, window))),
            None => {
                self.fail("The browser did not allow a window for the document.");
                self.sink(id).await;
            }
        }
    }

    async fn sink(self, id: Uuid) {
        // It is closed already if the server does not know it any more.
        let _ = api::close_floating(id).await;
    }

    pub(super) fn floating_changed(self, all: Vec<Floating>) {
        let is_there = |id: Uuid| all.iter().any(|floating| floating.id == id);
        self.floating.windows.update_value(|windows| {
            windows.retain(|id, window| is_there(*id) || window.close().is_err());
        });
        if let Start::Floating(id) = self.start
            && !is_there(id)
        {
            browser::close_tab();
        }
        self.floating.all.set(all);
    }

    /// Something was clicked in a floating window that belongs to this one.
    pub(super) async fn follow_floating(self, place: Uuid, followed: Followed) {
        if self.workspace.get_untracked() != Some(place) {
            self.enter(place).await;
        }
        browser::come_to_front();
        match followed {
            Followed::Document { path, anchor } => self.open_at(&path, anchor.map(Jump::to_anchor)),
            Followed::Search(query) => self.show_overlay(Overlay::Search { query }),
            Followed::Return(path) => self.open(&path),
        }
    }

    // The floating window itself.

    /// Whether this window shows only a document, which floats.
    pub fn is_floating(self) -> bool {
        matches!(self.start, Start::Floating(_))
    }

    /// Fetches the document that this window is there for.
    pub(super) async fn begin_floating(self, id: Uuid) {
        match api::floating(id).await {
            Ok(floating) => {
                self.workspace.set(Some(floating.place));
                self.session.set(floating.session());
                self.jump.set(floating.line.map(|line| (floating.pane.id, Jump::Top(line))));
                self.floating.all.set(vec![floating]);
            }
            Err(error) => self.report(error),
        }
    }

    /// What this window floats with.
    fn own_floating(self) -> Option<Floating> {
        let Start::Floating(id) = self.start else { return None };
        self.floating.all.with_untracked(|all| all.iter().find(|floating| floating.id == id).cloned())
    }

    pub fn close_floating(self) {
        if let Start::Floating(id) = self.start {
            spawn_local(self.sink(id));
        }
    }

    pub fn return_to_tab(self) {
        if let Some(pane) = self.session.with_untracked(|session| session.focused().cloned()) {
            self.leads_outside(Followed::Return(pane.path));
        }
    }

    /// Whatever is opened in a floating window opens in the one it belongs to. Returns whether
    /// this is one.
    pub fn leads_outside(self, followed: Followed) -> bool {
        let Start::Floating(id) = self.start else { return false };
        spawn_local(async move {
            if let Err(error) = api::follow_from_floating(id, &followed).await {
                self.report(error);
            }
        });
        true
    }

    /// The next document of this kind floats in a window of the same size.
    pub fn keep_floating_size(self, width: f64, height: f64) {
        let Some(floating) = self.own_floating() else { return };
        let size = FloatingSize { width, height };
        let has_moved = |now: f64, before: f64| (now - before).abs() > 2.0;
        if has_moved(width, floating.size.width) || has_moved(height, floating.size.height) {
            self.change_settings(|settings| {
                settings.floating.insert(floating.pane.kind, size);
            });
        }
    }
}
