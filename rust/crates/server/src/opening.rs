//! Documents, folders and groups on their way into a window (Swift: AppCoordinator+FileOpening.swift).

use crate::{
    App,
    error::{AppError, Result},
};
use library::{Folder, LibraryError};
use model::{
    app::{ApiError, ErrorCode},
    document::DocumentKind,
    event::ServerEvent,
    file::file_stem,
    name::available_name,
    session::Session,
    window::{Start, Wish},
    workspace::{NewGroup, NewSolo, Workspace, WorkspaceColor, WorkspaceKind, named},
};
use std::{path::Path, sync::PoisonError};
use tokio::sync::broadcast;
use uuid::Uuid;

impl App {
    /// Does what was asked for from outside. What does not work is said in a window.
    pub fn fulfil(&self, wishes: Vec<Wish>) {
        for wish in wishes {
            let Err(error) = self.try_to(wish) else { continue };
            let ApiError { message, .. } = error.into();
            tracing::warn!("{message}");
            match self.windows.front() {
                Some(window) => self.config.host.focus_window(window),
                None => self.config.host.open_window(Start::Welcome),
            }
            self.deliver(ServerEvent::Problem { message });
        }
    }

    /// Asks in the window for this folder, or in the last one that was used.
    fn ask_for_pdf(&self, folder: String, name: String) -> Result<()> {
        let folder = self.allowed_folder(Path::new(&folder))?.root().to_string_lossy().into_owned();
        let is_home = |place: &Workspace| place.root == folder && place.kind == WorkspaceKind::Folder;
        let home = self.store.workspaces()?.into_iter().find(is_home);
        let window = home.and_then(|home| self.windows.showing(home.id)).or_else(|| self.windows.last_used());
        match window {
            Some(window) => self.config.host.focus_window(window),
            None => self.config.host.open_window(Start::Welcome),
        }
        self.deliver(ServerEvent::NewPdf { window, folder, name });
        Ok(())
    }

    fn try_to(&self, wish: Wish) -> Result<()> {
        let host = &self.config.host;
        match wish {
            Wish::Window => host.open_window(Start::Welcome),
            Wish::Files { paths } => {
                let solo = self.solo(NewSolo { files: paths, ..Default::default() })?;
                // The files may belong to a workspace, which the user may prefer.
                let has_choice = self.store.settings()?.offer_workspaces && !self.homes_of(&solo.files)?.is_empty();
                host.open_window(if has_choice { Start::Choose(solo.id) } else { Start::Place(solo.id) });
            }
            Wish::Folder { path, temporary: true } => {
                let solo = self.solo(NewSolo { root: path, ..Default::default() })?;
                host.open_window(Start::Place(solo.id));
            }
            Wish::Folder { path, .. } => {
                self.show(self.folder_workspace(Path::new(&path), "", WorkspaceColor::default())?.id);
            }
            Wish::Place { id, new_window } => {
                self.known(id)?;
                if new_window { host.open_window(Start::Place(id)) } else { self.show_in_front(id) }
            }
            Wish::Group { files, workspace, temporary } => {
                let home = workspace.map(|name| self.workspace_named(&name)).transpose()?;
                let group = self.group_of(&files, home.as_ref(), temporary)?;
                if temporary { host.open_window(Start::Place(group.id)) } else { self.show_in_front(group.id) }
            }
            Wish::NewPdf { folder, name } => self.ask_for_pdf(folder, name)?,
        }
        Ok(())
    }

    /// Brings the window with this place to the front, or opens one.
    pub fn show(&self, place: Uuid) {
        match self.windows.showing(place) {
            Some(window) => self.config.host.focus_window(window),
            None => self.config.host.open_window(Start::Place(place)),
        }
    }

    /// Like [`show`](Self::show), but the window in front shows it if no other does.
    fn show_in_front(&self, place: Uuid) {
        match self.windows.front().filter(|_| self.windows.showing(place).is_none()) {
            Some(window) => {
                self.deliver(ServerEvent::Show { window, place });
                self.config.host.focus_window(window);
            }
            None => self.show(place),
        }
    }

    /// A group with a tab for each file, named after the first one.
    fn group_of(&self, files: &[String], home: Option<&Workspace>, temporary: bool) -> Result<Workspace> {
        let files = self.documents(files)?;
        let Some(first) = files.first() else {
            return Err(AppError::new(ErrorCode::Invalid, "A group needs at least one file."));
        };
        let name = match files.len() {
            1 => file_stem(first).to_owned(),
            count => format!("{} +{}", file_stem(first), count - 1),
        };
        let parent = home.map(|home| home.id);
        let color = home.map(|home| home.color);
        if !temporary {
            let color = color.unwrap_or(WorkspaceColor::Lavender);
            let group = self.group(NewGroup { name, parent, color, files: files.clone() })?;
            self.open_tabs(&group, &files)?;
            return Ok(group);
        }
        let name = free_name(&name, &self.store.workspaces()?, None);
        let color = color.unwrap_or(WorkspaceColor::Amber);
        let group = self.add_workspace(Workspace { name, color, ..Workspace::solo("", files.clone()) })?;
        self.open_tabs(&group, &files)?;
        Ok(group)
    }

    fn open_tabs(&self, place: &Workspace, files: &[String]) -> Result<()> {
        let mut session = Session::starting(&self.store.settings()?.views, place.kind);
        for file in files {
            if let Some(kind) = DocumentKind::detect(file) {
                session.open(&place.local(file), kind);
            }
        }
        Ok(self.store.save_session(place.id, &session)?)
    }

    pub(crate) fn known(&self, id: Uuid) -> Result<Workspace> {
        let gone = || AppError::new(ErrorCode::NotFound, "That workspace no longer exists.");
        self.store.workspace(id)?.ok_or_else(gone)
    }

    fn workspace_named(&self, name: &str) -> Result<Workspace> {
        let known = self.store.workspaces()?;
        let not_found = || AppError::new(ErrorCode::NotFound, format!("Workspace '{name}' not found"));
        named(name, &known).cloned().ok_or_else(not_found)
    }

    /// Tells the windows, or the first one that will be there.
    pub(crate) fn deliver(&self, event: ServerEvent) {
        let mut waiting = self.waiting.lock().unwrap_or_else(PoisonError::into_inner);
        if let Err(broadcast::error::SendError(event)) = self.events.send(event) {
            waiting.push(event);
        }
    }

    /// Everything from now on, starting with what was said while nobody was listening.
    pub(crate) fn listen(&self) -> (Vec<ServerEvent>, broadcast::Receiver<ServerEvent>) {
        // Holding the lock while subscribing leaves no gap for an event to fall into.
        let mut waiting = self.waiting.lock().unwrap_or_else(PoisonError::into_inner);
        (std::mem::take(&mut waiting), self.events.subscribe())
    }

    /// The workspace for a folder. Opening a folder twice leads to the same one, tabs included.
    pub(crate) fn folder_workspace(&self, root: &Path, name: &str, color: WorkspaceColor) -> Result<Workspace> {
        let folder = self.allowed_folder(root)?;
        let root = folder.root().to_string_lossy().into_owned();
        let known = self.store.workspaces()?;
        if let Some(existing) = known.iter().find(|w| w.root == root && w.kind == WorkspaceKind::Folder) {
            return Ok(existing.clone());
        }
        let name = match name.trim() {
            "" => {
                folder.root().file_name().map_or_else(|| "Documents".into(), |name| name.to_string_lossy().into_owned())
            }
            name => name.to_owned(),
        };
        let position = self.store.next_workspace_position()?;
        self.add_workspace(Workspace { position, ..Workspace::folder(free_name(&name, &known, None), root, color) })
    }

    pub(crate) fn group(&self, new: NewGroup) -> Result<Workspace> {
        let known = self.store.workspaces()?;
        let name = if new.name.trim().is_empty() { "Group" } else { &new.name };
        let files = self.documents(&new.files)?;
        let position = self.store.next_workspace_position()?;
        let group = Workspace::group(free_name(name, &known, None), new.parent, new.color, files);
        self.add_workspace(Workspace { position, ..group })
    }

    /// A window of its own for some files, with a tab for each of them, or for a folder.
    pub(crate) fn solo(&self, new: NewSolo) -> Result<Workspace> {
        let root = match new.root.as_str() {
            "" => String::new(),
            root => self.allowed_folder(Path::new(root))?.root().to_string_lossy().into_owned(),
        };
        let files = self.documents(&new.files)?;
        let mut solo = Workspace::solo(root, files.clone());
        if let Some(group) = new.group.map(|group| self.known(group)).transpose()? {
            Workspace { name: solo.name, color: solo.color, files: solo.files, .. } = group;
        } else if solo.has_folder() {
            let name = Path::new(&solo.root).file_name();
            solo.name = name.map_or_else(|| solo.root.clone(), |name| name.to_string_lossy().into_owned());
        }
        let solo = self.add_workspace(solo)?;
        self.open_tabs(&solo, &files)?;
        Ok(solo)
    }

    /// The real paths of files the app can show.
    pub(crate) fn documents(&self, paths: &[String]) -> Result<Vec<String>> {
        let document = |path: &String| {
            let real = Path::new(path).canonicalize().map_err(LibraryError::from)?;
            self.allowed_folder(real.parent().unwrap_or(Path::new("/")))?;
            if !real.is_file() || DocumentKind::detect(&real.to_string_lossy()).is_none() {
                return Err(AppError::new(ErrorCode::Unsupported, "The app cannot open that kind of file."));
            }
            Ok(real.to_string_lossy().into_owned())
        };
        paths.iter().map(document).collect()
    }

    /// The workspaces that all of these files belong to.
    fn homes_of(&self, files: &[String]) -> Result<Vec<Workspace>> {
        let mut workspaces = self.store.workspaces()?;
        workspaces.retain(|workspace| workspace.kind == WorkspaceKind::Folder && workspace.has_all(files));
        Ok(workspaces)
    }

    /// Checks a folder that the workspace `id` is to move to.
    pub(crate) fn new_root(&self, id: Uuid, root: &Path) -> Result<String> {
        let root = self.allowed_folder(root)?.root().to_string_lossy().into_owned();
        let is_taken = |other: &Workspace| other.id != id && other.root == root && other.kind == WorkspaceKind::Folder;
        match self.store.workspaces()?.iter().find(|other| is_taken(other)) {
            Some(other) => {
                let message = format!("That folder already belongs to the workspace “{}”.", other.name);
                Err(AppError::new(ErrorCode::Invalid, message))
            }
            None => Ok(root),
        }
    }

    fn add_workspace(&self, workspace: Workspace) -> Result<Workspace> {
        self.store.save_workspace(&workspace)?;
        self.announce(ServerEvent::WorkspacesChanged);
        Ok(workspace)
    }

    /// Opens a folder unless it lies outside what this server may show.
    pub(crate) fn allowed_folder(&self, path: &Path) -> Result<Folder> {
        let folder = Folder::open(path)?;
        if let Some(documents) = &self.config.documents {
            let documents = Folder::open(documents)?;
            if !folder.root().starts_with(documents.root()) {
                return Err(LibraryError::OutsideWorkspace.into());
            }
        }
        Ok(folder)
    }
}

/// The name, with a number if a workspace or group other than `own` has it.
pub(crate) fn free_name(name: &str, known: &[Workspace], own: Option<Uuid>) -> String {
    let others = known.iter().filter(|other| other.kind != WorkspaceKind::Solo && Some(other.id) != own);
    available_name(name, others.map(|other| other.name.as_str()))
}
