//! Copies of files, and other apps that open them.
//!
//! Swift: FileOperationHelpers.swift, WorkspaceSessionController+FileOps.swift

use super::{App, Draft};
use crate::{api, browser};
use leptos::{prelude::*, task::spawn_local};
use model::file::{FileOperation, file_name};

impl App {
    /// Makes copies beside the originals. A single one gets its name right away.
    pub fn duplicate_files(self, paths: Vec<String>) {
        let Some(project) = self.project() else { return };
        spawn_local(async move {
            let mut copies = Vec::new();
            for path in paths {
                match project.operate(&FileOperation::Duplicate { path: path.clone() }).await {
                    Ok(result) => copies.extend(result.path),
                    Err(error) => {
                        self.explain(format!("Could Not Duplicate “{}”", file_name(&path)), error.message);
                    }
                }
            }
            self.refresh_tree().await;
            if copies.is_empty() {
                return;
            }
            self.choose_files(copies.clone());
            if let [copy] = copies.as_slice() {
                self.begin(Draft::Rename { path: copy.clone() });
            }
        });
    }

    /// Puts files on the clipboard. File managers can paste them as well.
    pub fn copy_files(self, paths: Vec<String>) {
        self.with_project(async move |project| project.copy_files(&paths).await);
    }

    /// Puts copies of the files on the clipboard into a folder.
    pub fn paste_files(self, folder: String) {
        let Some(project) = self.project() else { return };
        spawn_local(async move {
            match project.paste_files(&folder).await {
                Ok(pasted) => {
                    for (name, reason) in pasted.failures {
                        self.explain(format!("Could Not Paste “{name}”"), reason);
                    }
                    self.refresh_tree().await;
                    if !pasted.paths.is_empty() {
                        self.show_folder(&folder);
                        self.choose_files(pasted.paths);
                    }
                }
                Err(error) => self.report(error),
            }
        });
    }

    /// Whether there are files to paste. Known a moment after the menu has opened.
    pub fn has_copied_files(self) -> ReadSignal<bool> {
        let (has_files, found) = signal(false);
        spawn_local(async move {
            let _ = found.try_set(api::has_copied_files().await.unwrap_or(false));
        });
        has_files
    }

    pub fn copy_paths(self, paths: &[String], is_relative: bool) {
        let Some(place) = untrack(|| self.current_workspace()) else { return };
        // Seen from a group, files are still part of the workspace.
        let home = untrack(|| self.home()).unwrap_or_else(|| place.clone());
        let write = |path: &String| {
            let absolute = place.absolute(path);
            if is_relative { home.local(&absolute) } else { absolute }
        };
        browser::copy_text(&paths.iter().map(write).collect::<Vec<_>>().join("\n"));
    }
}
