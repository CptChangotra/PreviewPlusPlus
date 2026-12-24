//! Lists the files in a workspace.

use crate::{Folder, Result};
use model::{
    document::{DocumentKind, StatusTag},
    file::{FileEntry, FileNode, file_name},
    name::natural_order,
};
use std::{collections::HashMap, fs, path::Path};

const MAX_DEPTH: usize = 24;
/// Folders of generated files that would bury the documents.
const SKIPPED: [&str; 3] = ["node_modules", "target", "__pycache__"];

/// Files from elsewhere, in the order of their names. Those that are gone are left out.
pub fn listed_files(paths: &[String], tags: &HashMap<String, StatusTag>) -> Vec<FileNode> {
    let file = |path: &String| {
        let is_there = Path::new(path).is_file();
        is_there.then(|| FileNode {
            name: file_name(path).to_owned(),
            path: path.clone(),
            entry: file_entry(path, tags),
        })
    };
    let mut nodes: Vec<FileNode> = paths.iter().filter_map(file).collect();
    sort(&mut nodes);
    nodes
}

fn file_entry(path: &str, tags: &HashMap<String, StatusTag>) -> FileEntry {
    let tag = tags.get(path).copied();
    DocumentKind::detect(path).map_or(FileEntry::Other { tag }, |kind| FileEntry::File { kind, tag })
}

/// Folders first, then by name.
pub fn sort(nodes: &mut [FileNode]) {
    nodes.sort_by(|a, b| b.is_folder().cmp(&a.is_folder()).then_with(|| natural_order(&a.name, &b.name)));
}

pub fn read_tree(folder: &Folder, tags: &HashMap<String, StatusTag>) -> Result<Vec<FileNode>> {
    // An unreadable root is an error worth showing. An unreadable subfolder is not.
    fs::read_dir(folder.root())?;
    Ok(children(folder, folder.root(), tags, 0))
}

/// Every document in the workspace.
pub fn file_paths(folder: &Folder) -> Result<Vec<(String, DocumentKind)>> {
    let tree = read_tree(folder, &HashMap::new())?;
    let files = tree.iter().flat_map(FileNode::files);
    Ok(files.filter_map(|node| Some((node.path.clone(), node.kind()?))).collect())
}

fn children(folder: &Folder, directory: &Path, tags: &HashMap<String, StatusTag>, depth: usize) -> Vec<FileNode> {
    let Ok(entries) = fs::read_dir(directory) else { return Vec::new() };
    let mut nodes: Vec<FileNode> = entries
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name().into_string().ok()?;
            if name.starts_with('.') || SKIPPED.contains(&name.as_str()) {
                return None;
            }
            let path = folder.relative(&entry.path())?;
            let mut file_type = entry.file_type().ok()?;
            if file_type.is_symlink() {
                // Linked files are fine as long as they stay inside. Linked folders could loop.
                file_type = fs::metadata(folder.existing(&path).ok()?).ok()?.file_type();
                if file_type.is_dir() {
                    return None;
                }
            }
            let entry = if file_type.is_dir() {
                let children =
                    if depth < MAX_DEPTH { children(folder, &entry.path(), tags, depth + 1) } else { Vec::new() };
                FileEntry::Folder { children }
            } else {
                file_entry(&path, tags)
            };
            Some(FileNode { name, path, entry })
        })
        .collect();
    sort(&mut nodes);
    nodes
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists_documents_in_the_order_people_expect() {
        let temp = tempfile::tempdir().unwrap();
        fs::create_dir_all(temp.path().join("zeta/.git")).unwrap();
        for name in ["Lecture 10.pdf", "lecture 2.pdf", "program.exe", ".hidden.md", "zeta/deep.md"] {
            fs::write(temp.path().join(name), "").unwrap();
        }
        let folder = Folder::open(temp.path()).unwrap();
        let tags = HashMap::from([("lecture 2.pdf".to_owned(), StatusTag::Done)]);
        let tree = read_tree(&folder, &tags).unwrap();
        let names: Vec<_> = tree.iter().map(|node| node.name.as_str()).collect();
        assert_eq!(names, ["zeta", "lecture 2.pdf", "Lecture 10.pdf", "program.exe"]);
        assert_eq!(tree[3].entry, FileEntry::Other { tag: None });
        assert_eq!(tree[1].entry, FileEntry::File { kind: DocumentKind::Pdf, tag: Some(StatusTag::Done) });
        assert_eq!(file_paths(&folder).unwrap()[0].0, "zeta/deep.md");
    }
}
