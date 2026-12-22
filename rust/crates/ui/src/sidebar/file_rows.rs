//! The file tree as the list of rows that is on screen.

use model::{
    document::{DocumentKind, StatusTag},
    file::{FileEntry, FileNode},
};

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct Row {
    pub path: String,
    pub name: String,
    pub depth: usize,
    pub kind: RowKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum RowKind {
    Folder { is_open: bool },
    File { kind: DocumentKind, tag: Option<StatusTag> },
}

/// Everything except the content of closed folders.
pub fn rows(tree: &[FileNode], expanded: &[String]) -> Vec<Row> {
    let mut rows = Vec::new();
    collect(tree, expanded, 0, &mut rows);
    rows
}

fn collect(nodes: &[FileNode], expanded: &[String], depth: usize, rows: &mut Vec<Row>) {
    for node in nodes {
        let (kind, children): (_, &[FileNode]) = match &node.entry {
            FileEntry::Folder { children } => {
                let is_open = expanded.contains(&node.path);
                (RowKind::Folder { is_open }, if is_open { children } else { &[] })
            }
            FileEntry::File { kind, tag } => (RowKind::File { kind: *kind, tag: *tag }, &[]),
        };
        rows.push(Row { path: node.path.clone(), name: node.name.clone(), depth, kind });
        collect(children, expanded, depth + 1, rows);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn closed_folders_hide_their_content() {
        let file = |path: &str| FileNode {
            name: path.rsplit('/').next().unwrap().into(),
            path: path.into(),
            entry: FileEntry::File { kind: DocumentKind::Pdf, tag: None },
        };
        let folder = FileNode {
            name: "a".into(),
            path: "a".into(),
            entry: FileEntry::Folder { children: vec![file("a/x.pdf")] },
        };
        let tree = [folder, file("b.pdf")];
        let paths = |expanded: &[String]| {
            rows(&tree, expanded).into_iter().map(|row| (row.path, row.depth)).collect::<Vec<_>>()
        };
        assert_eq!(paths(&[]), [("a".into(), 0), ("b.pdf".into(), 0)]);
        assert_eq!(paths(&["a".into()]), [("a".into(), 0), ("a/x.pdf".into(), 1), ("b.pdf".into(), 0)]);
    }
}
