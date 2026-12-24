//! The workspaces and groups that the desktop app knows.

use model::workspace::Workspace;
use storage::Store;

/// None if the app has never been started.
pub fn workspaces() -> anyhow::Result<Vec<Workspace>> {
    let Some(database) = storage::data_folder().map(|data| storage::database(&data)).filter(|file| file.exists())
    else {
        return Ok(Vec::new());
    };
    Ok(Store::open(&database)?.workspaces()?)
}
