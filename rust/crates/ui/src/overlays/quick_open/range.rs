//! Where quick open looks for files, and what it calls that.

use crate::{overlays::palette::Scope, state::App, widgets::Glyph};
use leptos::prelude::*;
use model::{
    file::{FileNode, below, file_name},
    quick_open::FoundFile,
    workspace::WorkspaceKind,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Range {
    Folder(String),
    /// The workspace, group or Solo window.
    Place,
    Computer,
}

impl Range {
    /// Where Backspace and a click on the capsule lead.
    pub const fn next(&self) -> Self {
        match self {
            Self::Folder(_) | Self::Computer => Self::Place,
            Self::Place => Self::Computer,
        }
    }

    pub fn scope(&self, app: App) -> Scope {
        let place = untrack(|| app.current_workspace());
        match self {
            Self::Folder(path) => Scope {
                glyph: Glyph::Folder,
                name: file_name(path).to_owned(),
                has_cross: true,
                hint: "Click or press Backspace in the empty field to search the whole workspace",
                ..Default::default()
            },
            Self::Place => Scope {
                glyph: match place.as_ref().map(|place| place.kind) {
                    Some(WorkspaceKind::Group) => Glyph::Group,
                    _ => Glyph::Books,
                },
                name: title(app),
                hint: "Click or press Backspace in the empty field to search files on this computer",
                ..Default::default()
            },
            Self::Computer => Scope {
                glyph: Glyph::Laptop,
                name: "Computer".into(),
                is_everything: true,
                hint: "Click or press Backspace in the empty field to return to workspace search",
                ..Default::default()
            },
        }
    }

    pub fn placeholder(&self, app: App) -> String {
        match self {
            Self::Folder(path) => format!("Search in {} (⌫ for Workspace)…", file_name(path)),
            Self::Place => format!("Search files in {} (⌫ for Computer)…", title(app)),
            Self::Computer => "Search files on this computer…".into(),
        }
    }

    pub fn nothing_found(&self, app: App) -> String {
        match self {
            Self::Folder(path) => format!("No matching files in {}", file_name(path)),
            Self::Place if files_here(app).is_empty() && !has_place(app) => {
                "Open files or link a workspace folder (Ctrl+Shift+O) to search.".into()
            }
            Self::Place => format!("No matching files in {}", title(app)),
            Self::Computer => "No matching files on this computer.".into(),
        }
    }

    /// What Backspace does, for the lower edge.
    pub fn next_label(&self, app: App) -> &'static str {
        match self {
            Self::Folder(_) => "Workspace",
            Self::Place => "Search Computer",
            Self::Computer if has_place(app) => "Workspace",
            Self::Computer => "Open Tabs",
        }
    }

    /// Everything that can be found here, except on the whole computer.
    pub fn files(&self, app: App) -> Vec<FoundFile> {
        let folder = match self {
            Self::Folder(path) => path,
            Self::Place => return files_here(app),
            Self::Computer => return Vec::new(),
        };
        let inside = |file: FoundFile| {
            let location = below(&file.path, folder)?.trim_start_matches('/').to_owned();
            Some(FoundFile { location, ..file })
        };
        files_here(app).into_iter().filter_map(inside).collect()
    }
}

fn title(app: App) -> String {
    untrack(|| app.current_workspace().map(|place| app.header_title(&place))).unwrap_or_else(|| "Solo".into())
}

/// Whether there is more to search than the open tabs.
pub fn has_place(app: App) -> bool {
    untrack(|| app.current_workspace()).is_some_and(|place| place.has_folder() || !place.files.is_empty())
}

/// The files in the list, and those of the tabs.
fn files_here(app: App) -> Vec<FoundFile> {
    let place = untrack(|| app.current_workspace());
    let is_group = place.as_ref().is_some_and(|place| place.kind == WorkspaceKind::Group);
    let mut found = app.tree.with_untracked(|tree| {
        let files = tree.iter().flat_map(FileNode::files);
        let found = files.filter_map(|file| {
            Some(FoundFile {
                path: file.path.clone(),
                name: file.name.clone(),
                // The files of a group lie wherever they are.
                location: if is_group { file.name.clone() } else { file.path.clone() },
                kind: file.kind()?,
            })
        });
        found.collect::<Vec<_>>()
    });
    app.session.with_untracked(|session| {
        for pane in session.panes().filter(|pane| pane.is_file()) {
            if found.iter().all(|file| file.path != pane.path) {
                let name = file_name(&pane.path).to_owned();
                found.push(FoundFile { path: pane.path.clone(), location: name.clone(), name, kind: pane.kind });
            }
        }
    });
    let is_wanted = |file: &FoundFile| app.settings.with_untracked(|settings| settings.searches(file.kind));
    found.retain(is_wanted);
    found
}
