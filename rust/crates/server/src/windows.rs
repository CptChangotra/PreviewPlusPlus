//! Which windows there are and what they show.
//!
//! A window is a window of the desktop app, or a tab of a browser. It listens to the server's
//! events for as long as it is there, so the end of that connection is the end of the window.

use crate::{App, error::Result};
use model::{
    event::ServerEvent,
    window::ClosedWindow,
    workspace::{Workspace, WorkspaceKind},
};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::{Duration, SystemTime, UNIX_EPOCH},
};
use uuid::Uuid;

/// A connection that breaks comes back within this time, unless the window is gone.
const PATIENCE: Duration = Duration::from_secs(15);

#[derive(Default)]
pub struct Windows {
    open: Mutex<HashMap<Uuid, Window>>,
}

#[derive(Default)]
struct Window {
    place: Option<Uuid>,
    /// Without a place, or with one that comes back whenever it is needed.
    is_free: bool,
    connections: usize,
    /// Higher than that of all windows that were in front earlier.
    used: u64,
}

impl Windows {
    fn open(&self) -> MutexGuard<'_, HashMap<Uuid, Window>> {
        self.open.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Some window that shows this place.
    pub fn showing(&self, place: Uuid) -> Option<Uuid> {
        self.open().iter().find(|(_, window)| window.place == Some(place)).map(|(id, _)| *id)
    }

    pub fn place(&self, window: Uuid) -> Option<Uuid> {
        self.open().get(&window)?.place
    }

    /// The last used window that can show something else without losing what it shows now.
    pub fn front(&self) -> Option<Uuid> {
        let open = self.open();
        open.iter().filter(|(_, window)| window.is_free).max_by_key(|(_, window)| window.used).map(|(id, _)| *id)
    }

    pub fn last_used(&self) -> Option<Uuid> {
        self.open().iter().max_by_key(|(_, window)| window.used).map(|(id, _)| *id)
    }

    /// Writes down what a window shows, and returns what it was before.
    fn show(&self, id: Uuid, place: Option<Uuid>, is_free: bool) -> Option<Uuid> {
        let mut open = self.open();
        let used = open.values().map(|window| window.used).max().unwrap_or_default() + 1;
        let window = open.entry(id).or_default();
        (window.used, window.is_free) = (used, is_free);
        std::mem::replace(&mut window.place, place)
    }
}

/// Seconds since 1970.
pub fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64)
}

/// Kept for as long as a window listens.
pub struct Connection {
    app: Arc<App>,
    window: Uuid,
}

impl Connection {
    pub fn new(app: Arc<App>, window: Uuid) -> Self {
        app.windows.open().entry(window).or_default().connections += 1;
        Self { app, window }
    }
}

impl Drop for Connection {
    fn drop(&mut self) {
        let is_last = self.app.windows.open().get_mut(&self.window).is_some_and(|window| {
            window.connections = window.connections.saturating_sub(1);
            window.connections == 0
        });
        // While the server stops there is nothing left to run this, and nothing to do either.
        if let (true, Ok(runtime)) = (is_last, tokio::runtime::Handle::try_current()) {
            let (app, window) = (self.app.clone(), self.window);
            runtime.spawn(async move {
                tokio::time::sleep(PATIENCE).await;
                let is_gone = app.windows.open().get(&window).is_some_and(|window| window.connections == 0);
                if is_gone {
                    let _ = tokio::task::spawn_blocking(move || app.window_closed(window)).await;
                }
            });
        }
    }
}

impl App {
    /// A window says what it shows, whenever that changes and when it comes to the front.
    pub(crate) fn window_shows(&self, window: Uuid, place: Option<Uuid>) -> Result<()> {
        let workspace = place.map(|place| self.store.workspace(place)).transpose()?.flatten();
        let is_free = workspace.is_none_or(|workspace| workspace.kind != WorkspaceKind::Solo);
        let before = self.windows.show(window, place, is_free);
        if let Some(place) = place
            && self.store.window_reopened(place)?
        {
            self.announce(ServerEvent::ClosedWindowsChanged);
        }
        // Nothing leads back to a Solo window that has turned into something else.
        if let Some(before) = before.filter(|before| Some(*before) != place && self.windows.showing(*before).is_none())
            && self.store.workspace(before)?.is_some_and(|before| before.kind == WorkspaceKind::Solo)
        {
            self.forget(before)?;
        }
        Ok(())
    }

    /// What a window shows. The desktop remembers its size with it.
    pub fn place_in(&self, window: Uuid) -> Option<Uuid> {
        self.windows.place(window)
    }

    /// Remembers what was in a window that is gone.
    pub fn window_closed(&self, window: Uuid) {
        self.floating_gone(window);
        self.close_floating_of(window);
        let Some(place) = self.windows.open().remove(&window).and_then(|window| window.place) else { return };
        if self.windows.showing(place).is_some() {
            return;
        }
        if let Err(error) = self.remember_closed(place) {
            tracing::warn!("The closed window will not come back: {error}");
        }
    }

    fn remember_closed(&self, place: Uuid) -> storage::Result<()> {
        let Some(workspace) = self.store.workspace(place)? else { return Ok(()) };
        let has_tabs = self.store.session(place)?.is_some_and(|session| !session.tabs.is_empty());
        if workspace.kind == WorkspaceKind::Solo && !has_tabs && !workspace.has_folder() {
            return self.store.delete_workspace(place);
        }
        self.projects.close(place);
        self.store.window_closed(place, now())?;
        self.announce(ServerEvent::ClosedWindowsChanged);
        Ok(())
    }

    /// The Solo windows of the last time. Nobody shows them now, but they can be reopened.
    pub(crate) fn put_away_solo_windows(&self) -> storage::Result<()> {
        for solo in self.store.workspaces()?.iter().filter(|workspace| workspace.kind == WorkspaceKind::Solo) {
            if !self.store.is_window_closed(solo.id)? {
                self.remember_closed(solo.id)?;
            }
        }
        Ok(())
    }

    /// The window that was closed last and still has something to show.
    pub(crate) fn last_closed_window(&self) -> Result<Option<ClosedWindow>> {
        while let Some((place, closed)) = self.store.last_closed_window()? {
            if let Some(workspace) = self.store.workspace(place)?
                && self.has_content(&workspace)?
            {
                return Ok(Some(ClosedWindow { place, title: self.title(&workspace)?, closed }));
            }
            self.store.window_reopened(place)?;
        }
        Ok(None)
    }

    fn has_content(&self, workspace: &Workspace) -> Result<bool> {
        let has_folder = workspace.has_folder() && std::path::Path::new(&workspace.root).is_dir();
        if has_folder || workspace.kind != WorkspaceKind::Solo {
            return Ok(true);
        }
        let session = self.store.session(workspace.id)?.unwrap_or_default();
        let mut panes = session.tabs.iter().flat_map(|tab| &tab.panes);
        Ok(panes.any(|pane| std::path::Path::new(&workspace.absolute(&pane.path)).is_file()))
    }

    fn title(&self, workspace: &Workspace) -> Result<String> {
        let parent = workspace.parent.map(|parent| self.store.workspace(parent)).transpose()?.flatten();
        Ok(workspace.header_title(parent.as_ref().map(|parent| parent.name.as_str())))
    }

    /// Takes a workspace, group or Solo window off every list.
    pub(crate) fn forget(&self, id: Uuid) -> Result<()> {
        for group in self.store.workspaces()?.iter().filter(|group| group.parent == Some(id)) {
            self.projects.close(group.id);
        }
        self.projects.close(id);
        self.store.delete_workspace(id)?;
        self.announce(ServerEvent::WorkspacesChanged);
        Ok(())
    }
}
