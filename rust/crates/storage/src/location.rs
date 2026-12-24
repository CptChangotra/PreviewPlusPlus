//! Where the app keeps its things.

use model::app::APP_ID;
use std::path::{Path, PathBuf};

/// The desktop app's own folder. Nothing is there before its first start.
pub fn data_folder() -> Option<PathBuf> {
    let chosen = std::env::var_os("PREVIEWPLUSPLUS_DATA").filter(|folder| !folder.is_empty());
    chosen.map(PathBuf::from).or_else(|| Some(dirs::data_dir()?.join(APP_ID)))
}

/// The database in such a folder.
pub fn database(data: &Path) -> PathBuf {
    data.join("previewplusplus.sqlite")
}
