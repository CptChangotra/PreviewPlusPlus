use crate::{Access, Host};
use library::TrashCan;
use std::{path::PathBuf, sync::Arc};
use update::Updater;

pub struct Config {
    /// The app's own data: database and caches. Never documents.
    pub data: PathBuf,
    /// When set, workspaces can only be folders in here. Containers set it to their volume.
    pub documents: Option<PathBuf>,
    pub trash: TrashCan,
    pub access: Access,
    pub host: Arc<dyn Host>,
    pub updater: Arc<Updater>,
}
