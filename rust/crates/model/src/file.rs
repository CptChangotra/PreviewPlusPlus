//! The file tree and the operations on it.
//!
//! Paths are relative to the workspace root and always use `/`.

use crate::document::{DocumentKind, FileVersion, StatusTag};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileNode {
    pub name: String,
    pub path: String,
    pub entry: FileEntry,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum FileEntry {
    Folder { children: Vec<FileNode> },
    File { kind: DocumentKind, tag: Option<StatusTag> },
}

impl FileNode {
    /// Every file below this node, depth first.
    pub fn files(&self) -> Vec<&FileNode> {
        match &self.entry {
            FileEntry::File { .. } => vec![self],
            FileEntry::Folder { children } => children.iter().flat_map(Self::files).collect(),
        }
    }

    pub fn kind(&self) -> Option<DocumentKind> {
        match self.entry {
            FileEntry::File { kind, .. } => Some(kind),
            FileEntry::Folder { .. } => None,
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
    pub base: FileVersion,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum FileOperation {
    CreateFolder { parent: String, name: String },
    CreateNote { parent: String, name: String },
    CreatePdf { parent: String, name: String },
    Rename { path: String, name: String },
    Move { path: String, folder: String },
    Duplicate { path: String },
    Trash { path: String },
}

/// Where the affected file ended up. `None` after it was moved to the trash.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct FileOperationResult {
    pub path: Option<String>,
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

pub fn join(folder: &str, name: &str) -> String {
    if folder.is_empty() { name.to_owned() } else { format!("{folder}/{name}") }
}
