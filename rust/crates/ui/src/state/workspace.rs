//! Switching between workspaces, and remembering what is open in each.

use super::App;
use crate::{api, api::Project};
use leptos::{prelude::*, task::spawn_local};
use model::{
    session::{Pane, Session, ViewState},
    workspace::{NewWorkspace, Workspace, WorkspaceColor, WorkspaceKind},
};
use uuid::Uuid;

impl App {
    pub fn current_workspace(self) -> Option<Workspace> {
        let id = self.workspace.get()?;
        self.workspaces.with(|all| all.iter().find(|workspace| workspace.id == id).cloned())
    }

    pub fn switch_to(self, id: Uuid) {
        spawn_local(self.enter(id));
    }

    pub(super) async fn enter(self, id: Uuid) {
        if self.workspace.get_untracked() == Some(id) {
            return;
        }
        self.save_session_now();
        self.saved_session.set_value(None);
        self.session.set(Session::default());
        self.tree.set(Vec::new());
        self.tag.set(None);
        self.workspace.set(Some(id));

        let project = Project(id);
        let (session, tree) = futures_util::join!(project.session(), project.tree());
        // The user may have moved on in the meantime.
        if self.workspace.get_untracked() != Some(id) {
            return;
        }
        match session {
            Ok(session) => {
                self.saved_session.set_value(Some(session.clone()));
                self.session.set(session);
            }
            Err(error) => self.report(error),
        }
        match tree {
            Ok(tree) => self.tree.set(tree),
            Err(error) => self.report(error),
        }
    }

    /// Whether a file was opened without its folder.
    pub fn is_solo(self) -> bool {
        self.current_workspace().is_some_and(|workspace| workspace.kind == WorkspaceKind::Solo)
    }

    pub fn create_workspace(self, new: NewWorkspace) {
        spawn_local(self.add_workspace(new));
    }

    /// Goes from a file that was opened on its own to the folder it lies in, and stays at the file.
    pub fn open_whole_folder(self) {
        let Some(solo) = untrack(|| self.current_workspace()) else { return };
        let path = self.session.with_untracked(|session| session.focused().map(|pane| pane.path.clone()));
        let folder = NewWorkspace { name: String::new(), root: solo.root, color: WorkspaceColor::default() };
        spawn_local(async move {
            self.add_workspace(folder).await;
            if let Some(path) = path.filter(|_| !untrack(|| self.is_solo())) {
                self.open(&path);
            }
        });
    }

    async fn add_workspace(self, new: NewWorkspace) {
        match api::create_workspace(&new).await {
            Ok(workspace) => {
                let id = workspace.id;
                self.workspaces.update(|all| {
                    if all.iter().all(|known| known.id != id) {
                        all.push(workspace);
                    }
                });
                self.enter(id).await;
            }
            Err(error) => self.report(error),
        }
    }

    /// Takes a workspace off the list. Its files stay where they are.
    pub fn remove_workspace(self, id: Uuid) {
        spawn_local(async move {
            if let Err(error) = api::remove_workspace(id).await {
                return self.report(error);
            }
            self.workspaces.update(|all| all.retain(|workspace| workspace.id != id));
            if self.workspace.get_untracked() == Some(id) {
                self.saved_session.set_value(None);
                self.session.set(Session::default());
                self.tree.set(Vec::new());
                self.workspace.set(None);
                if let Some(next) = self.workspaces.with_untracked(|all| all.first().map(|workspace| workspace.id)) {
                    self.enter(next).await;
                }
            }
        });
    }

    /// The pane as it is now. Views use it for their path, which changes when a file is renamed.
    pub fn pane(self, id: Uuid) -> Option<Pane> {
        self.session.with(|session| session.pane(id).cloned())
    }

    /// Remembers where the reader is in a document.
    pub fn update_view(self, pane: Uuid, change: impl FnOnce(&mut ViewState)) {
        self.session.update(|session| {
            if let Some(pane) = session.pane_mut(pane) {
                change(&mut pane.view);
            }
        });
    }

    pub fn is_focused(self, pane: Uuid) -> bool {
        self.session.with(|session| session.focused().is_some_and(|focused| focused.id == pane))
    }

    pub(super) fn keep_session_saved(self) {
        Effect::new(move || {
            self.session.track();
            self.session_save.run(move || self.save_session_now());
        });
    }

    pub(super) fn save_session_now(self) {
        let Some(project) = self.project() else { return };
        let session = self.session.get_untracked();
        if self.saved_session.with_value(|saved| saved.as_ref().is_none_or(|saved| *saved == session)) {
            return;
        }
        self.saved_session.set_value(Some(session.clone()));
        spawn_local(async move {
            if let Err(error) = project.save_session(&session).await {
                self.report(error);
            }
        });
    }
}
