//! Lists the documents in a workspace.

use crate::{Folder, Result};
use model::{
    document::{DocumentKind, StatusTag},
    file::{FileEntry, FileNode},
};
use std::{cmp::Ordering, collections::HashMap, fs, path::Path};

const MAX_DEPTH: usize = 24;
/// Folders of generated files that would bury the documents.
const SKIPPED: [&str; 3] = ["node_modules", "target", "__pycache__"];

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
                FileEntry::File { kind: DocumentKind::detect(&name)?, tag: tags.get(&path).copied() }
            };
            Some(FileNode { name, path, entry })
        })
        .collect();
    nodes.sort_by(|a, b| a.kind().is_some().cmp(&b.kind().is_some()).then_with(|| natural_order(&a.name, &b.name)));
    nodes
}

/// "Lecture 2" comes before "Lecture 10".
fn natural_order(a: &str, b: &str) -> Ordering {
    let (mut a, mut b) = (a.chars().peekable(), b.chars().peekable());
    loop {
        match (a.peek().copied(), b.peek().copied()) {
            (Some(x), Some(y)) if x.is_ascii_digit() && y.is_ascii_digit() => {
                let number = |chars: &mut std::iter::Peekable<std::str::Chars<'_>>| {
                    let mut value: u128 = 0;
                    while let Some(digit) = chars.peek().and_then(|c| c.to_digit(10)) {
                        value = value.saturating_mul(10).saturating_add(digit.into());
                        chars.next();
                    }
                    value
                };
                let order = number(&mut a).cmp(&number(&mut b));
                if order.is_ne() {
                    return order;
                }
            }
            (Some(x), Some(y)) => {
                let order = x.to_lowercase().cmp(y.to_lowercase());
                if order.is_ne() {
                    return order;
                }
                a.next();
                b.next();
            }
            (x, y) => return x.is_some().cmp(&y.is_some()),
        }
    }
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
        assert_eq!(names, ["zeta", "lecture 2.pdf", "Lecture 10.pdf"]);
        assert_eq!(tree[1].entry, FileEntry::File { kind: DocumentKind::Pdf, tag: Some(StatusTag::Done) });
        assert_eq!(file_paths(&folder).unwrap()[0].0, "zeta/deep.md");
    }
}
