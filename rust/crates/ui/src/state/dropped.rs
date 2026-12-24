//! Files from other programs that are dropped on the window (Swift: WorkspaceDropDelegate,
//! receiveDroppedFile in WorkspaceSessionController+FileOps.swift).
//!
//! The desktop app knows where they lie and opens them there. A browser does not tell, so they
//! are copied into the workspace, which happens anyway to all but PDFs from elsewhere.

use super::App;
use crate::browser;
use leptos::{ev, prelude::*, task::spawn_local};
use model::{
    document::DocumentKind,
    file::{FileOperation, file_name, parent_of},
    workspace::WorkspaceKind,
};
use uuid::Uuid;
use web_sys::File;

const NO_WORKSPACE: &str = "Open a workspace first. The file is copied into it.";

impl App {
    /// Whether the drag brings files. Without this, the browser would open them instead of the app.
    pub fn accept_files(self, event: &ev::DragEvent) {
        let has_files = event.data_transfer().is_some_and(|data| data.types().includes(&"Files".into(), 0));
        if has_files && !event.default_prevented() {
            event.prevent_default();
        }
    }

    /// Opens what was dropped: in the pane under the pointer, elsewhere in tabs of their own.
    pub fn open_dropped(self, event: &ev::DragEvent) {
        if event.default_prevented() {
            return;
        }
        let files = browser::files_of(event.data_transfer().and_then(|data| data.files()));
        if files.is_empty() {
            return;
        }
        event.prevent_default();
        let pane = browser::closest(event.target(), ".pane[data-pane]");
        let pane = pane.and_then(|pane| pane.get_attribute("data-pane")?.parse::<Uuid>().ok());
        match self.places_of(&files) {
            Some(paths) => self.open_from(paths, files, pane),
            None => self.copy_and_open(files, pane),
        }
    }

    /// Files dropped on a folder in the list. They are copied, and never moved out of other
    /// places than this workspace.
    pub fn receive(self, folder: String, files: Vec<File>) {
        let place = untrack(|| self.current_workspace());
        let (Some(paths), Some(place)) = (self.places_of(&files), place) else {
            return self.receive_copies(folder, files);
        };
        if place.kind != WorkspaceKind::Folder {
            return spawn_local(async move {
                self.put_all_on_list(&place, paths).await;
            });
        }
        let (mut here, mut elsewhere) = (Vec::new(), Vec::new());
        for (path, file) in paths.into_iter().zip(files) {
            if place.contains(&place.local(&path)) { here.push(place.local(&path)) } else { elsewhere.push(file) }
        }
        for path in here.into_iter().filter(|path| parent_of(path) != folder) {
            self.operate(FileOperation::Move { path, folder: folder.clone() }, |_| {});
        }
        if !elsewhere.is_empty() {
            self.receive_copies(folder, elsewhere);
        }
    }

    fn receive_copies(self, folder: String, files: Vec<File>) {
        if !untrack(|| self.home()).is_some_and(|home| home.has_folder()) {
            return self.fail(NO_WORKSPACE);
        }
        let group = untrack(|| self.current_group()).map(|group| group.id);
        self.upload(folder, files, move |paths| {
            if let Some(group) = group {
                paths.into_iter().for_each(|path| self.put_on_list(group, path));
            }
        });
    }

    /// Where the files lie, if the desktop app has said so about exactly these.
    fn places_of(self, files: &[File]) -> Option<Vec<String>> {
        let paths = self.carried.get_untracked();
        let is_it = |(path, file): (&String, &File)| file_name(path) == file.name();
        (paths.len() == files.len() && paths.iter().zip(files).all(is_it)).then_some(paths)
    }

    fn open_from(self, paths: Vec<String>, files: Vec<File>, pane: Option<Uuid>) {
        let Some(place) = untrack(|| self.current_workspace()) else { return self.open_files(paths) };
        let (mut here, mut listed, mut copied) = (Vec::new(), Vec::new(), Vec::new());
        for (path, file) in paths.into_iter().zip(files) {
            let is_pdf = DocumentKind::detect(&path) == Some(DocumentKind::Pdf);
            if place.has_all(std::slice::from_ref(&path)) {
                here.push(place.local(&path));
            } else if is_pdf || place.kind != WorkspaceKind::Folder {
                listed.push(path);
            } else {
                copied.push(file);
            }
        }
        self.show_dropped(here, pane);
        if !listed.is_empty() {
            spawn_local(async move { self.list_and_open(&place, listed).await });
        }
        if !copied.is_empty() {
            self.copy_and_open(copied, pane);
        }
    }

    fn copy_and_open(self, files: Vec<File>, pane: Option<Uuid>) {
        if !untrack(|| self.home()).is_some_and(|home| home.has_folder()) {
            return self.fail(NO_WORKSPACE);
        }
        self.upload(untrack(|| self.top_folder()), files, move |paths| self.show_dropped(paths, pane));
    }

    fn show_dropped(self, paths: Vec<String>, mut pane: Option<Uuid>) {
        for path in paths {
            match pane.take().filter(|_| self.takes_place(&path)) {
                Some(pane) => {
                    self.session.update(|session| session.focus(pane));
                    self.open_here(&path);
                }
                None => self.open(&path),
            }
        }
    }

    /// A PDF gets a tab of its own unless there are several panes. Everything else replaces what
    /// is in the pane.
    fn takes_place(self, path: &str) -> bool {
        let is_split = self.session.with_untracked(|session| session.active().is_some_and(|tab| tab.is_split()));
        is_split || DocumentKind::detect(path) != Some(DocumentKind::Pdf)
    }
}
