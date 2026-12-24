//! Switching between workspaces, and remembering what is open in each.

use super::{App, Overlay, Question, chosen::Chosen};
use crate::{api, api::Project};
use leptos::{prelude::*, task::spawn_local};
use model::{
    session::{Pane, Session, ViewState},
    workspace::{NewWorkspace, Workspace, WorkspaceColor, WorkspaceKind, WorkspaceUpdate},
};
use uuid::Uuid;

/// "Delete Workspace…"
pub fn delete_workspace_question(app: App, workspace: &Workspace) -> Question {
    let id = workspace.id;
    let groups = match untrack(|| app.groups_in(id)).len() {
        0 => String::new(),
        1 => " This will also remove its 1 workspace group.".to_owned(),
        count => format!(" This will also remove its {count} workspace groups."),
    };
    Question::new(format!("Delete workspace “{}”?", workspace.name), "Delete Workspace", move || {
        app.remove_workspace(id)
    })
    .text(format!("Your files and folders on disk will not be deleted.{groups}"))
}

impl App {
    pub fn current_workspace(self) -> Option<Workspace> {
        let id = self.workspace.get()?;
        self.workspaces.with(|all| all.iter().find(|workspace| workspace.id == id).cloned())
    }

    pub fn switch_to(self, id: Uuid) {
        spawn_local(self.enter(id));
    }

    pub(super) async fn enter(self, id: Uuid) {
        self.stop_countdown();
        if self.workspace.get_untracked() == Some(id) || !self.may_move_on() {
            return;
        }
        self.leave_place();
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

    /// Forgets what was open, once it is saved.
    pub(super) fn leave_place(self) {
        self.save_session_now();
        self.saved_session.set_value(None);
        self.session.set(Session::default());
        self.tree.set(Vec::new());
        self.draft.set(None);
        self.chosen.set(Chosen::default());
        self.workspace.set(None);
    }

    /// "Close Workspace": the window stays, as a Solo window.
    pub fn close_workspace(self) {
        if self.may_move_on() {
            self.become_solo();
        }
    }

    /// Whether this is a Solo window, with or without documents.
    pub fn is_solo(self) -> bool {
        self.current_workspace().is_none_or(|place| place.kind == WorkspaceKind::Solo)
    }

    pub fn create_workspace(self, new: NewWorkspace) {
        spawn_local(self.add_workspace(new));
    }

    /// "Open Workspace Folder…"
    pub fn pick_workspace(self) {
        if !self.capabilities.with_untracked(|capabilities| capabilities.native_dialogs) {
            return self.show_overlay(Overlay::NewWorkspace);
        }
        spawn_local(async move {
            match api::pick_folder(untrack(|| self.dialog_folder()).as_deref()).await {
                Ok(Some(root)) => {
                    let color = self.next_color();
                    self.add_workspace(NewWorkspace { name: String::new(), root, color }).await;
                }
                Ok(None) => {}
                Err(error) => self.report(error),
            }
        });
    }

    /// Neighbouring workspaces should not look alike.
    pub fn next_color(self) -> WorkspaceColor {
        WorkspaceColor::ALL[untrack(|| self.folder_workspaces()).len() % WorkspaceColor::ALL.len()]
    }

    /// The workspaces with a folder, in the order of their numbers.
    pub fn folder_workspaces(self) -> Vec<Workspace> {
        self.workspaces
            .with(|all| all.iter().filter(|workspace| workspace.kind == WorkspaceKind::Folder).cloned().collect())
    }

    /// Changes the name, the colour or the folder. A group can also change its workspace.
    pub fn change_workspace(self, id: Uuid, change: WorkspaceUpdate) {
        spawn_local(async move {
            if let Err(error) = api::update_workspace(id, &change).await {
                return self.report(error);
            }
            self.refresh_workspaces().await;
            if change.root.is_some() && self.workspace.get_untracked() == Some(id) {
                // The tabs stay, the files are others.
                self.save_session_now();
                self.workspace.set(None);
                self.enter(id).await;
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

    /// Takes a workspace or group off the list. Its files stay where they are.
    pub fn remove_workspace(self, id: Uuid) {
        spawn_local(async move {
            if let Err(error) = api::remove_workspace(id).await {
                return self.report(error);
            }
            let place = untrack(|| self.current_workspace());
            if let Some(place) = place.filter(|place| place.id == id || place.parent == Some(id)) {
                // There is nothing left to save the tabs for.
                self.saved_session.set_value(None);
                match place.parent.filter(|parent| *parent != id) {
                    Some(parent) => self.enter(parent).await,
                    None => self.become_solo(),
                }
            }
            self.refresh_workspaces().await;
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
