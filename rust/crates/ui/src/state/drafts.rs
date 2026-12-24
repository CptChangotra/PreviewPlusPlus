//! Names that are typed right in the file tree: of new files and folders, and of renamed ones.

use super::{App, Side};
use leptos::prelude::*;
use model::{
    file::{FileOperation, file_name, parent_of},
    session::SidebarPanel,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Draft {
    NewFile { parent: String },
    NewFolder { parent: String },
    Rename { path: String },
}

impl Draft {
    /// The folder the row belongs to.
    pub fn parent(&self) -> &str {
        match self {
            Self::NewFile { parent } | Self::NewFolder { parent } => parent,
            Self::Rename { path } => parent_of(path),
        }
    }
}

impl App {
    /// Shows a field for the name in the file tree.
    pub fn begin(self, draft: Draft) {
        self.show_folder(draft.parent());
        self.draft.set(Some(draft));
    }

    /// Without a name nothing happens.
    pub fn finish_draft(self, name: &str) {
        let Some(draft) = self.draft.try_update(Option::take).flatten() else { return };
        let name = name.trim().to_owned();
        if name.is_empty() {
            return;
        }
        match draft {
            Draft::NewFile { parent } => self.create_document(FileOperation::CreateFile { parent, name }),
            Draft::NewFolder { parent } => {
                let done = move |path: Option<String>| self.show_folder(&path.unwrap_or_default());
                self.operate(FileOperation::CreateFolder { parent, name }, done);
            }
            Draft::Rename { path } if file_name(&path) == name => {}
            Draft::Rename { path } => self.operate(FileOperation::Rename { path, name }, |_| {}),
        }
    }

    pub fn reveal_in_sidebar(self, path: &str) {
        self.show_folder(parent_of(path));
    }

    /// Opens a folder in the file tree, and all folders around it.
    pub(super) fn show_folder(self, folder: &str) {
        self.open_island(Side::Left, true);
        self.session.update(|session| {
            let sidebar = &mut session.sidebar;
            sidebar.panel = SidebarPanel::Files;
            let ends = folder.match_indices('/').map(|(index, _)| index).chain([folder.len()]);
            for part in ends.map(|end| &folder[..end]).filter(|part| !part.is_empty()) {
                if !sidebar.expanded_folders.iter().any(|known| known == part) {
                    sidebar.expanded_folders.push(part.to_owned());
                }
            }
        });
    }

    /// Where a new note goes: next to the open document.
    pub fn note_folder(self) -> String {
        let open = self.session.with_untracked(|session| session.focused().map(|pane| pane.path.clone()));
        // The folder of a file from elsewhere is not part of the workspace.
        let is_inside = |path: &String| untrack(|| self.home()).is_some_and(|home| home.contains(path));
        open.filter(is_inside).map_or_else(|| untrack(|| self.top_folder()), |path| parent_of(&path).to_owned())
    }
}
