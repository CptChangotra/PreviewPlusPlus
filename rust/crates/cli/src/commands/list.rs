use library::Folder;
use serde_json::json;
use std::path::Path;

pub fn run(folder: &Path) -> anyhow::Result<()> {
    let folder = Folder::open(folder)?;
    let files = library::file_paths(&folder)?;
    let listed = files.iter().map(|(path, kind)| json!({ "path": folder.root().join(path), "kind": kind }));
    super::print(&listed.collect())
}
