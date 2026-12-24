//! Changing the files of the workspace.

use super::{App, Prompt, Question};
use leptos::{prelude::*, task::spawn_local};
use model::{
    document::StatusTag,
    file::{FileOperation, file_name, file_stem},
};
use std::sync::Arc;

impl App {
    pub async fn refresh_tree(self) {
        let Some(project) = self.project() else { return };
        match project.tree().await {
            Ok(tree) if self.project() == Some(project) => {
                if self.tree.with_untracked(|known| *known != tree) {
                    self.tree.set(tree);
                }
            }
            Ok(_) => {}
            Err(error) => self.report(error),
        }
    }

    /// Runs an operation, then `done` with the path the file has now.
    pub fn operate(self, operation: FileOperation, done: impl FnOnce(Option<String>) + 'static) {
        let Some(project) = self.project() else { return };
        spawn_local(async move {
            match project.operate(&operation).await {
                Ok(result) => {
                    match &operation {
                        FileOperation::Rename { path, .. } | FileOperation::Move { path, .. } => {
                            let to = result.path.as_deref().unwrap_or(path);
                            self.session.update(|session| session.renamed(path, to));
                        }
                        FileOperation::Trash { path } => self.session.update(|session| session.removed(path)),
                        _ => {}
                    }
                    self.refresh_tree().await;
                    done(result.path);
                }
                Err(error) => self.report(error),
            }
        });
    }

    pub fn ask_new_note(self, parent: String) {
        self.ask_name("New note", "Untitled", "Create", move |name| {
            let operation = FileOperation::CreateNote { parent: parent.clone(), name };
            self.operate(operation, move |path| self.open(&path.unwrap_or_default()));
        });
    }

    pub fn ask_new_pdf(self, parent: String) {
        self.ask_name("New PDF", "Untitled", "Create", move |name| {
            let operation = FileOperation::CreatePdf { parent: parent.clone(), name };
            self.operate(operation, move |path| self.open(&path.unwrap_or_default()));
        });
    }

    pub fn ask_new_folder(self, parent: String) {
        self.ask_name("New folder", "New folder", "Create", move |name| {
            self.operate(FileOperation::CreateFolder { parent: parent.clone(), name }, |_| {});
        });
    }

    pub fn ask_rename(self, path: String) {
        let known = file_stem(&path).to_owned();
        self.ask_name("Rename", &known, "Rename", move |name| {
            self.operate(FileOperation::Rename { path: path.clone(), name }, |_| {});
        });
    }

    pub fn ask_trash(self, path: String) {
        let has_desktop = self.capabilities.with_untracked(|capabilities| capabilities.native_dialogs);
        let trash = if has_desktop { "the system's trash" } else { "the hidden folder “.trash” in your documents" };
        self.ask(Question {
            title: format!("Move “{}” to the trash?", file_name(&path)),
            text: format!("You can get it back from {trash}."),
            action: "Move to trash".into(),
            confirmed: Arc::new(move |()| self.operate(FileOperation::Trash { path: path.clone() }, |_| {})),
        });
    }

    fn ask_name(self, title: &str, value: &str, action: &str, submit: impl Fn(String) + Send + Sync + 'static) {
        self.prompt(Prompt {
            title: title.into(),
            value: value.into(),
            action: action.into(),
            submit: Arc::new(submit),
        });
    }

    pub fn set_tag(self, path: String, tag: Option<StatusTag>) {
        let Some(project) = self.project() else { return };
        spawn_local(async move {
            match project.set_tag(&path, tag).await {
                Ok(()) => self.refresh_tree().await,
                Err(error) => self.report(error),
            }
        });
    }

    /// Copies files from the user's computer into the workspace, then runs `done` with their paths.
    pub fn upload(self, folder: String, files: Vec<web_sys::File>, done: impl FnOnce(Vec<String>) + 'static) {
        let Some(project) = self.project() else { return };
        let hold = self.hold("Files are still being copied.");
        spawn_local(async move {
            let _hold = hold;
            let mut paths = Vec::new();
            for file in files {
                match project.upload(&folder, &file.name(), &file).await {
                    Ok(result) => paths.extend(result.path),
                    Err(error) => self.report(error),
                }
            }
            self.refresh_tree().await;
            done(paths);
        });
    }
}
