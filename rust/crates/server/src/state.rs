use crate::{Config, documents::Documents, projects::Projects};
use library::{Folder, LibraryError};
use model::{
    event::ServerEvent,
    workspace::{Workspace, WorkspaceColor, WorkspaceKind},
};
use std::sync::Mutex;
use storage::{StorageError, Store};
use tokio::sync::broadcast;
use uuid::Uuid;

/// Everything the routes share.
pub struct App {
    pub(crate) config: Config,
    pub(crate) store: Store,
    pub(crate) projects: Projects,
    pub(crate) documents: Documents,
    pub(crate) events: broadcast::Sender<ServerEvent>,
    /// What was opened before any window listened.
    pub(crate) waiting: Mutex<Vec<ServerEvent>>,
}

#[derive(Debug, thiserror::Error)]
pub enum StartError {
    #[error(transparent)]
    Storage(#[from] StorageError),
    #[error("The documents folder cannot be used: {0}")]
    Documents(LibraryError),
}

impl App {
    pub fn new(config: Config) -> Result<Self, StartError> {
        let store = Store::open(&config.data.join("previewplusplus.sqlite"))?;
        if let Some(documents) = &config.documents {
            // Failing now, with a reason, beats an app in which nothing can be opened.
            let folder = Folder::open(documents).map_err(StartError::Documents)?;
            if store.workspaces()?.is_empty() {
                store.save_workspace(&first_workspace(&folder))?;
            }
        }
        let (events, _) = broadcast::channel(256);
        let documents = Documents::new(config.data.join("ocr"));
        let windows = events.clone();
        config.updater.listen(move |update| drop(windows.send(ServerEvent::UpdateChanged { update })));
        Ok(Self {
            config,
            store,
            projects: Projects::new(events.clone()),
            documents,
            events,
            waiting: Mutex::default(),
        })
    }

    pub(crate) fn announce(&self, event: ServerEvent) {
        // Nobody listening is not a problem.
        let _ = self.events.send(event);
    }
}

/// Shows the documents folder right away instead of asking for the only folder there is.
fn first_workspace(documents: &Folder) -> Workspace {
    Workspace {
        id: Uuid::new_v4(),
        name: "Documents".into(),
        root: documents.root().to_string_lossy().into_owned(),
        color: WorkspaceColor::default(),
        kind: WorkspaceKind::Folder,
        position: 0,
    }
}
