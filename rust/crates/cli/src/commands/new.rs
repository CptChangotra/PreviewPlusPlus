use library::Folder;
use std::path::PathBuf;

/// Creates a note in the current folder.
pub fn note(name: &str) -> anyhow::Result<PathBuf> {
    create(name, "md", "")
}

pub fn rich_text(name: &str) -> anyhow::Result<PathBuf> {
    create(name, "rtf", &rtf::empty())
}

fn create(name: &str, extension: &str, content: &str) -> anyhow::Result<PathBuf> {
    let folder = Folder::open(".")?;
    let path = folder.root().join(library::create_file(&folder, "", name, extension, content.as_bytes())?);
    println!("Created {}", path.display());
    Ok(path)
}
