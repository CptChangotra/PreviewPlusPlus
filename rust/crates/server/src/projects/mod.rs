//! Workspaces that are in use.

mod project;

pub use project::Project;

use crate::error::{AppError, Result};
use model::{app::ErrorCode, event::ServerEvent, workspace::Workspace};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex, PoisonError},
};
use storage::Store;
use tokio::sync::broadcast;
use uuid::Uuid;

pub struct Projects {
    open: Mutex<HashMap<Uuid, Arc<Project>>>,
    events: broadcast::Sender<ServerEvent>,
}

impl Projects {
    pub fn new(events: broadcast::Sender<ServerEvent>) -> Self {
        Self { open: Mutex::default(), events }
    }

    /// The workspace's project, opened on first use.
    pub fn get(&self, store: &Store, id: Uuid) -> Result<Arc<Project>> {
        let mut open = self.open.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(project) = open.get(&id) {
            return Ok(project.clone());
        }
        let workspace: Workspace = store
            .workspace(id)?
            .ok_or_else(|| AppError::new(ErrorCode::NotFound, "That workspace no longer exists."))?;
        let parent = workspace.parent.map(|parent| store.workspace(parent)).transpose()?.flatten();
        let project = Arc::new(Project::open(&workspace, parent.as_ref(), self.events.clone())?);
        open.insert(id, project.clone());
        Ok(project)
    }

    /// They open again as soon as someone needs them, and see what has changed.
    pub fn close_all(&self) {
        self.open.lock().unwrap_or_else(PoisonError::into_inner).clear();
    }

    pub fn close(&self, id: Uuid) {
        self.open.lock().unwrap_or_else(PoisonError::into_inner).remove(&id);
    }
}
