//! Documents that may lie anywhere (Swift: WorkspaceSessionController+Documents.swift).

use super::{App, Question};
use crate::{api, browser};
use leptos::{prelude::*, task::spawn_local};
use model::{
    file::{file_name, parent_of},
    window::{Start, Wish},
    workspace::{NewSolo, Workspace, WorkspaceKind},
};
use std::sync::Arc;

impl App {
    /// "Open File…". In a browser the file lies on the user's computer, so it is copied to the
    /// server first.
    pub fn pick_document(self) {
        if self.capabilities.with_untracked(|capabilities| capabilities.native_dialogs) {
            return spawn_local(async move {
                let start = untrack(|| self.dialog_folder());
                match api::pick_documents(start.as_deref()).await {
                    Ok(files) if files.is_empty() => {}
                    Ok(files) if untrack(|| self.may_belong_elsewhere(&files)) => {
                        // The new window offers the workspaces, as if the files came from another program.
                        if let Err(error) = api::open(&[Wish::Files { paths: files }]).await {
                            self.report(error);
                        }
                    }
                    Ok(files) => self.open_files(files),
                    Err(error) => self.report(error),
                }
            });
        }
        if !untrack(|| self.home()).is_some_and(|home| home.has_folder()) {
            return self.fail("Open a workspace first. The file is copied into it.");
        }
        browser::choose_files(
            ".pdf,.md,.markdown,.txt,.rtf,.json,.epub,.heic,.heif,.tif,.tiff,image/*",
            move |files| {
                let folder = untrack(|| self.top_folder());
                self.upload(folder, files, move |paths| paths.iter().for_each(|path| self.open(path)));
            },
        );
    }

    /// Whether these files are from a workspace other than the one in this window.
    fn may_belong_elsewhere(self, files: &[String]) -> bool {
        let here = self.workspace.get();
        let mut homes = self.workspaces.get();
        homes.retain(|place| place.kind == WorkspaceKind::Folder && place.has_all(files));
        !homes.is_empty() && !homes.iter().any(|home| Some(home.id) == here)
    }

    /// Where dialogs begin.
    pub fn dialog_folder(self) -> Option<String> {
        if let Some(home) = self.home() {
            return Some(home.root);
        }
        let first = self.open_files_here().into_iter().next()?;
        Some(parent_of(&first).to_owned())
    }

    /// Opens documents by their absolute paths. What does not belong here needs a decision.
    pub fn open_files(self, files: Vec<String>) {
        self.stop_countdown();
        let place = untrack(|| self.current_workspace());
        spawn_local(async move {
            let Some(place) = place else {
                return self.open_solo(NewSolo { files, ..Default::default() }).await;
            };
            let is_here = |file: &String| place.has_all(std::slice::from_ref(file));
            let (here, outside): (Vec<_>, Vec<_>) = files.into_iter().partition(is_here);
            // The first one takes the tab in front, as a click on it would.
            for (index, file) in here.iter().enumerate() {
                if index == 0 { self.open_here(&place.local(file)) } else { self.open(&place.local(file)) }
            }
            if outside.is_empty() {
                return;
            }
            if place.kind == WorkspaceKind::Folder {
                self.ask_about_outside(&place, outside);
            } else {
                self.list_and_open(&place, outside).await;
            }
        });
    }

    fn ask_about_outside(self, workspace: &Workspace, files: Vec<String>) {
        let subject = match files.as_slice() {
            [file] => format!("“{}” is outside “{}”", file_name(file), workspace.name),
            files => format!("{} files are outside “{}”", files.len(), workspace.name),
        };
        let text = format!(
            "This file is outside the current workspace folder:\n{}\n\nWould you like to leave this workspace and \
             open it in a Solo window, or add it persistently to “{}”?",
            files.join("\n"),
            workspace.name
        );
        let (solo, workspace) = (files.clone(), workspace.clone());
        let add = move |()| {
            let (workspace, files) = (workspace.clone(), files.clone());
            spawn_local(async move { self.list_and_open(&workspace, files).await });
        };
        self.ask(Question {
            text,
            other: Some(("Add this persistently to workspace".into(), Arc::new(add))),
            ..Question::new(subject, "Leave workspace and open this Solo", move || {
                self.open_in_solo_window(NewSolo { files: solo.clone(), ..Default::default() });
            })
        });
    }

    /// Puts files on the list of a place, which lets it show them, then opens them.
    pub(super) async fn list_and_open(self, place: &Workspace, files: Vec<String>) {
        if self.put_all_on_list(place, files.clone()).await {
            files.iter().for_each(|file| self.open(&place.local(file)));
        }
    }

    /// Returns whether that worked and the place is still the one on screen.
    pub(super) async fn put_all_on_list(self, place: &Workspace, files: Vec<String>) -> bool {
        match api::list_files(place.id, files).await {
            Ok(changed) => {
                self.workspaces.update(|all| {
                    all.iter_mut().filter(|known| known.id == changed.id).for_each(|known| *known = changed.clone());
                });
                let is_shown = self.workspace.get_untracked() == Some(place.id);
                if is_shown {
                    self.refresh_tree().await;
                }
                is_shown
            }
            Err(error) => {
                self.report(error);
                false
            }
        }
    }

    /// Turns this empty window into a Solo window with these documents.
    async fn open_solo(self, new: NewSolo) {
        let sidebar = self.session.with_untracked(|session| session.sidebar.clone());
        match api::create_solo(&new).await {
            Ok(solo) => {
                self.workspaces.update(|all| all.push(solo.clone()));
                self.enter(solo.id).await;
                // The islands stay as they were.
                self.session.update(|session| session.sidebar = sidebar);
            }
            Err(error) => self.report(error),
        }
    }

    /// "Open in New Window (Solo)"
    pub fn open_in_solo_window(self, new: NewSolo) {
        spawn_local(async move {
            match api::create_solo(&new).await {
                Ok(solo) => self.open_window(Start::Place(solo.id)),
                Err(error) => self.report(error),
            }
        });
    }
}
