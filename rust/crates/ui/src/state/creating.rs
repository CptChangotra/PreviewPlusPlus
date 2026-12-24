//! New documents and groups (Swift: WorkspaceSessionController+Documents.swift).

use super::{App, Overlay};
use crate::api;
use leptos::{prelude::*, task::spawn_local};
use model::{file::FileOperation, workspace::NewSolo};
use std::sync::Arc;

/// As the macOS app says it.
pub const GROUP_NEEDS_TABS: &str = "Tabs require atleast 1 tab";

impl App {
    /// "New Document…"
    pub fn new_document(self) {
        self.leave_countdown();
        self.show_overlay(Overlay::NewDocument { pdf_in: None });
    }

    pub fn new_untitled_note(self) {
        self.leave_countdown();
        self.create_document(FileOperation::CreateNote { parent: self.note_folder(), name: "Untitled".into() });
    }

    /// Creates a note or PDF and opens it. Without a workspace it asks for the folder.
    pub fn create_document(self, operation: FileOperation) {
        if untrack(|| self.home()).is_some_and(|home| home.has_folder()) {
            return self.operate(operation, move |path| path.into_iter().for_each(|path| self.open(&path)));
        }
        let title = match operation {
            FileOperation::CreatePdf { .. } => "Choose a folder to save your new PDF",
            _ => "Choose a folder to save your new Markdown note",
        };
        self.choose_folder(title, move |folder| {
            let mut operation = operation.clone();
            if let FileOperation::CreateNote { parent, .. } | FileOperation::CreatePdf { parent, .. } = &mut operation {
                *parent = folder;
            }
            self.create_in_folder(operation);
        });
    }

    /// Like [`create_document`](Self::create_document), in the folder with the absolute path `parent`.
    pub fn create_in_folder(self, operation: FileOperation) {
        spawn_local(async move {
            match api::create_anywhere(&operation).await {
                Ok(path) => self.open_files(vec![path]),
                Err(error) => self.report(error),
            }
        });
    }

    /// Asks for any folder, and runs `chosen` with its absolute path.
    pub fn choose_folder(self, title: &str, chosen: impl Fn(String) + Send + Sync + 'static) {
        if !self.capabilities.with_untracked(|capabilities| capabilities.native_dialogs) {
            return self.show_overlay(Overlay::PickFolder { title: title.to_owned(), chosen: Arc::new(chosen) });
        }
        spawn_local(async move {
            match api::pick_folder(untrack(|| self.dialog_folder()).as_deref()).await {
                Ok(Some(folder)) => chosen(folder),
                Ok(None) => {}
                Err(error) => self.report(error),
            }
        });
    }

    /// "New Group…"
    pub fn new_group(self) {
        if untrack(|| self.open_files_here().is_empty()) {
            return self.tell(GROUP_NEEDS_TABS);
        }
        self.show_overlay(Overlay::NewGroup);
    }

    /// A folder or file of this place, in a window of its own.
    pub fn open_path_in_window(self, path: &str, is_folder: bool) {
        let Some(path) = untrack(|| self.current_workspace()).map(|place| place.absolute(path)) else { return };
        self.open_in_solo_window(if is_folder {
            NewSolo { root: path, ..Default::default() }
        } else {
            NewSolo { files: vec![path], ..Default::default() }
        });
    }
}
