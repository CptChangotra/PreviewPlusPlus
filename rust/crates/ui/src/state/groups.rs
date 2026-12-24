//! Groups: a few files with tabs of their own (Swift: WorkspaceSessionController+Workspaces.swift).

use super::App;
use crate::api;
use leptos::{prelude::*, task::spawn_local};
use model::{
    file::file_name,
    workspace::{NewGroup, Workspace, WorkspaceKind, WorkspaceUpdate},
};
use uuid::Uuid;

impl App {
    /// The group in this window.
    pub fn current_group(self) -> Option<Workspace> {
        self.current_workspace().filter(|place| place.kind == WorkspaceKind::Group)
    }

    /// The workspace of this window, also while it shows one of its groups.
    pub fn home(self) -> Option<Workspace> {
        let place = self.current_workspace()?;
        match place.kind {
            WorkspaceKind::Folder => Some(place),
            WorkspaceKind::Group => self.place(place.parent?),
            WorkspaceKind::Solo => None,
        }
    }

    pub fn place(self, id: Uuid) -> Option<Workspace> {
        self.workspaces.with(|all| all.iter().find(|place| place.id == id).cloned())
    }

    pub fn groups(self) -> Vec<Workspace> {
        self.workspaces.with(|all| all.iter().filter(|place| place.kind == WorkspaceKind::Group).cloned().collect())
    }

    pub fn groups_by_name(self) -> Vec<Workspace> {
        let mut groups = self.groups();
        groups.sort_by_key(|group| group.name.to_lowercase());
        groups
    }

    pub fn groups_in(self, workspace: Uuid) -> Vec<Workspace> {
        self.groups().into_iter().filter(|group| group.parent == Some(workspace)).collect()
    }

    /// The groups that belong to no workspace.
    pub fn solo_groups(self) -> Vec<Workspace> {
        self.groups().into_iter().filter(|group| group.parent.is_none()).collect()
    }

    /// "Algebra >> Midterm"
    pub fn header_title(self, place: &Workspace) -> String {
        let parent = place.parent.and_then(|parent| self.place(parent));
        place.header_title(parent.as_ref().map(|parent| parent.name.as_str()))
    }

    /// The absolute paths of everything that is open.
    pub fn open_files_here(self) -> Vec<String> {
        let Some(place) = self.current_workspace() else { return Vec::new() };
        self.session.with(|session| {
            let mut files: Vec<String> = Vec::new();
            for pane in session.tabs.iter().flat_map(|tab| &tab.panes).filter(|pane| pane.is_file()) {
                let path = place.absolute(&pane.path);
                if !files.contains(&path) {
                    files.push(path);
                }
            }
            files
        })
    }

    pub fn create_group(self, new: NewGroup) {
        spawn_local(async move {
            match api::create_group(&new).await {
                Ok(group) => {
                    self.refresh_workspaces().await;
                    self.enter(group.id).await;
                }
                Err(error) => self.report(error),
            }
        });
    }

    /// Back to the workspace. A group without one leaves an empty Solo window.
    pub fn exit_group(self) {
        let Some(group) = untrack(|| self.current_group()) else { return };
        match group.parent {
            Some(parent) => self.switch_to(parent),
            None if self.may_move_on() => self.become_solo(),
            None => {}
        }
    }

    /// `paths` are as the open place knows them.
    pub fn add_to_group(self, group: Uuid, path: &str) {
        let Some(path) = untrack(|| self.current_workspace()).map(|place| place.absolute(path)) else { return };
        let name = untrack(|| self.place(group)).map(|group| group.name).unwrap_or_default();
        spawn_local(async move {
            let said = format!("Added {} to {name}", file_name(&path));
            match api::list_files(group, vec![path]).await {
                Ok(_) => self.tell(said),
                Err(error) => self.report(error),
            }
        });
    }

    /// Without a word, for files that were opened in the group.
    pub(super) fn put_on_list(self, group: Uuid, path: String) {
        spawn_local(async move {
            match api::list_files(group, vec![path]).await {
                Ok(_) => {
                    self.refresh_workspaces().await;
                    self.refresh_tree().await;
                }
                Err(error) => self.report(error),
            }
        });
    }

    /// Takes a file off the list of the group or workspace. The file itself stays.
    pub fn unlist(self, path: String) {
        let Some(place) = self.workspace.get_untracked() else { return };
        spawn_local(async move {
            if let Err(error) = api::unlist_files(place, vec![path]).await {
                return self.report(error);
            }
            self.refresh_workspaces().await;
            self.refresh_tree().await;
        });
    }

    pub fn assign_group(self, group: Uuid, workspace: Uuid) {
        self.change_workspace(group, WorkspaceUpdate { parent: Some(workspace), ..Default::default() });
    }
}
