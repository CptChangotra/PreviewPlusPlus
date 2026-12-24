//! Moving files to the trash, and getting them back.
//!
//! Swift: trashSidebarItems and undoLastFileOperation in WorkspaceSessionController+FileOps.swift

use super::{App, Question};
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::ErrorCode,
    file::{FileEntry, FileNode, FileOperation, below, file_name},
    session::LostTab,
};
use uuid::Uuid;

/// What went to the trash together.
#[derive(Clone)]
pub struct Trashing {
    /// Where it was.
    place: Uuid,
    /// The names, and what to restore.
    items: Vec<(String, Uuid)>,
    /// The tabs that were closed with each of them.
    tabs: Vec<Vec<LostTab>>,
}

impl App {
    /// Asks first if it is more than a single file or an empty folder.
    pub fn trash_files(self, paths: Vec<String>) {
        // What is in a folder goes with it.
        let is_inner = |path: &String| paths.iter().any(|outer| outer != path && below(path, outer).is_some());
        let paths: Vec<String> = paths.iter().filter(|path| !is_inner(path)).cloned().collect();
        let title = match paths.as_slice() {
            [] => return,
            [path] if !self.tree.with_untracked(|tree| has_content(tree, path)) => return self.trash(paths),
            [path] => format!("Move “{}” and its contents to the Trash?", file_name(path)),
            paths => format!("Move {} items to the Trash?", paths.len()),
        };
        let has_desktop = self.capabilities.with_untracked(|capabilities| capabilities.native_dialogs);
        let trash = if has_desktop { "the Trash" } else { "the hidden folder “.trash” in your documents" };
        let question = Question::new(title, "Move to Trash", move || self.trash(paths.clone()));
        self.ask(question.text(format!("You can recover them from {trash} or press Ctrl+Z to undo.")));
    }

    fn trash(self, paths: Vec<String>) {
        let Some(project) = self.project() else { return };
        spawn_local(async move {
            // What was typed last comes back as well.
            if !self.save_documents_in(&paths).await {
                return;
            }
            let mut trashing = Trashing { place: project.0, items: Vec::new(), tabs: Vec::new() };
            for path in paths {
                match project.operate(&FileOperation::Trash { path: path.clone() }).await {
                    Ok(result) => {
                        trashing.items.extend(result.trashed.map(|id| (file_name(&path).to_owned(), id)));
                        let lost = self.session.try_update(|session| session.removed(&path));
                        trashing.tabs.extend(lost);
                        self.chosen_removed(&path);
                    }
                    Err(error) => {
                        self.explain(format!("Could Not Move “{}” to Trash", file_name(&path)), error.message);
                    }
                }
            }
            match trashing.items.as_slice() {
                [] => return,
                [(name, _)] => self.tell(format!("Moved “{name}” to Trash (Ctrl+Z to Undo)")),
                items => self.tell(format!("Moved {} items to Trash (Ctrl+Z to Undo)", items.len())),
            }
            self.trashings.update(|all| all.push(trashing));
            self.refresh_tree().await;
        });
    }

    /// Whether files of the open workspace can be brought back.
    pub fn can_restore(self) -> bool {
        let place = self.workspace.get();
        self.trashings.with(|all| all.iter().any(|trashing| Some(trashing.place) == place))
    }

    /// Undoes the last time that something was moved to the trash.
    pub fn restore_trashed(self) {
        let Some(project) = self.project() else { return };
        let last = self.trashings.try_update(|all| {
            let last = all.iter().rposition(|trashing| trashing.place == project.0)?;
            Some(all.remove(last))
        });
        let Some(trashing) = last.flatten() else { return };
        spawn_local(async move {
            let mut has_restored = false;
            // Backwards, so that every tab finds the place it had.
            for ((name, trashed), tabs) in trashing.items.into_iter().zip(trashing.tabs).rev() {
                match project.operate(&FileOperation::Restore { trashed }).await {
                    Ok(_) => {
                        has_restored = true;
                        self.session.update(|session| session.found_again(tabs));
                    }
                    Err(error) => {
                        let reason = match error.code {
                            ErrorCode::NotFound => "The item no longer exists on disk.".to_owned(),
                            _ => error.message,
                        };
                        self.explain(format!("Could Not Restore “{name}”"), reason);
                    }
                }
            }
            if has_restored {
                self.refresh_tree().await;
                self.tell("Restored from Trash");
            }
        });
    }
}

/// Whether `path` is a folder with something in it.
fn has_content(tree: &[FileNode], path: &str) -> bool {
    tree.iter().any(|node| match &node.entry {
        FileEntry::Folder { children } if node.path == path => !children.is_empty(),
        FileEntry::Folder { children } => has_content(children, path),
        _ => false,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_folders_with_something_in_them_are_asked_about() {
        let folder = |path: &str, children| FileNode {
            name: file_name(path).into(),
            path: path.into(),
            entry: FileEntry::Folder { children },
        };
        let tree = [folder("a", vec![folder("a/empty", vec![])])];
        assert!(has_content(&tree, "a"));
        assert!(!has_content(&tree, "a/empty") && !has_content(&tree, "b"));
    }
}
