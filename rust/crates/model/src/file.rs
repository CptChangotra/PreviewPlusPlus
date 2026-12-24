//! The file tree and the operations on it.
//!
//! Paths are relative to the workspace root and always use `/`. Files from elsewhere, and those
//! of groups, have absolute ones.

use crate::{
    document::{DocumentKind, FileVersion, StatusTag},
    pdf::PageStyle,
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileNode {
    pub name: String,
    pub path: String,
    pub entry: FileEntry,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum FileEntry {
    Folder {
        children: Vec<FileNode>,
    },
    File {
        kind: DocumentKind,
        tag: Option<StatusTag>,
    },
    /// A file that the app cannot open.
    Other {
        tag: Option<StatusTag>,
    },
}

impl FileNode {
    /// Every document below this node, depth first.
    pub fn files(&self) -> Vec<&FileNode> {
        match &self.entry {
            FileEntry::File { .. } => vec![self],
            FileEntry::Folder { children } => children.iter().flat_map(Self::files).collect(),
            FileEntry::Other { .. } => Vec::new(),
        }
    }

    pub fn tag(&self) -> Option<StatusTag> {
        match self.entry {
            FileEntry::File { tag, .. } | FileEntry::Other { tag } => tag,
            FileEntry::Folder { .. } => None,
        }
    }

    pub fn is_folder(&self) -> bool {
        matches!(self.entry, FileEntry::Folder { .. })
    }

    pub fn kind(&self) -> Option<DocumentKind> {
        match self.entry {
            FileEntry::File { kind, .. } => Some(kind),
            FileEntry::Folder { .. } | FileEntry::Other { .. } => None,
        }
    }
}

/// Text of an editable document, with the version later saves must name.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TextFile {
    pub text: String,
    pub version: FileVersion,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SaveText {
    pub text: String,
    /// The version it replaces. Without one it replaces whatever is there.
    pub base: Option<FileVersion>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum FileOperation {
    CreateFolder {
        parent: String,
        name: String,
    },
    /// The name's extension decides what it becomes. Without one it is a note.
    CreateFile {
        parent: String,
        name: String,
    },
    CreateNote {
        parent: String,
        name: String,
    },
    CreatePdf {
        parent: String,
        name: String,
        #[serde(default)]
        style: PageStyle,
    },
    Rename {
        path: String,
        name: String,
    },
    Move {
        path: String,
        folder: String,
    },
    Duplicate {
        path: String,
    },
    Trash {
        path: String,
    },
    /// Gets something back from the trash.
    Restore {
        trashed: Uuid,
    },
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct FileOperationResult {
    /// Where the affected file ended up. `None` after it was moved to the trash.
    pub path: Option<String>,
    /// What to restore to get it back from there.
    pub trashed: Option<Uuid>,
}

/// What became of the files on the clipboard.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Pasted {
    pub paths: Vec<String>,
    /// The names of the others, and what went wrong.
    pub failures: Vec<(String, String)>,
}

/// A program of the desktop that can open a file.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct OtherApp {
    pub id: String,
    pub name: String,
    /// The one that a double click in the file manager opens.
    pub is_default: bool,
}

/// A folder of the tree and every folder inside of it.
pub fn folders_in(tree: &[FileNode], path: &str) -> Vec<String> {
    let mut found = Vec::new();
    for node in tree {
        let FileEntry::Folder { children } = &node.entry else { continue };
        let is_inside = node.path == path || node.path.starts_with(&format!("{path}/"));
        found.extend(is_inside.then(|| node.path.clone()));
        found.extend(folders_in(children, path));
    }
    found
}

pub fn all_folders(tree: &[FileNode]) -> Vec<String> {
    let mut found = Vec::new();
    for node in tree {
        if let FileEntry::Folder { children } = &node.entry {
            found.push(node.path.clone());
            found.extend(all_folders(children));
        }
    }
    found
}

/// The folder part of a relative path, empty at the root.
pub fn parent_of(path: &str) -> &str {
    path.rsplit_once('/').map_or("", |(parent, _)| parent)
}

pub fn file_name(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

/// The file name without its last extension.
pub fn file_stem(path: &str) -> &str {
    let name = file_name(path);
    match name.rsplit_once('.') {
        Some((stem, _)) if !stem.is_empty() => stem,
        _ => name,
    }
}

/// Whether a path names a file wherever it is, instead of one inside the place's folder.
pub fn is_absolute(path: &str) -> bool {
    path.starts_with('/') || path.as_bytes().get(1..3) == Some(b":/")
}

/// What is left of `path` inside of `folder`, or of `path` itself: empty, or with a slash in front.
pub fn below<'a>(path: &'a str, folder: &str) -> Option<&'a str> {
    path.strip_prefix(folder).filter(|rest| rest.is_empty() || rest.starts_with('/'))
}

pub fn join(folder: &str, name: &str) -> String {
    if folder.is_empty() { name.to_owned() } else { format!("{folder}/{name}") }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folder(path: &str, children: Vec<FileNode>) -> FileNode {
        FileNode { name: file_name(path).into(), path: path.into(), entry: FileEntry::Folder { children } }
    }

    #[test]
    fn a_folder_is_found_with_everything_below_it() {
        let deep = folder("a/b", vec![folder("a/b/c", vec![])]);
        let tree = [folder("a", vec![deep]), folder("a b", vec![]), folder("ab", vec![])];
        assert_eq!(folders_in(&tree, "a"), ["a", "a/b", "a/b/c"]);
        assert_eq!(folders_in(&tree, "a/b"), ["a/b", "a/b/c"]);
        assert!(folders_in(&tree, "b").is_empty());
    }
}
