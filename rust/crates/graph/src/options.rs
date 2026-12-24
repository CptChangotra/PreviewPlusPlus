use std::collections::BTreeSet;

/// Which documents the graph shows.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Filters {
    /// Only what is around the current note, up to `depth` links away.
    pub is_local: bool,
    pub depth: usize,
    /// Notes without any link.
    pub orphans: bool,
    /// Pictures, PDFs and books.
    pub attachments: bool,
    /// Notes that links lead to and that nobody has written yet.
    pub unresolved: bool,
    /// The names of folders right in the workspace.
    pub left_out: BTreeSet<String>,
}

impl Default for Filters {
    fn default() -> Self {
        Self {
            is_local: false,
            depth: 1,
            orphans: true,
            attachments: false,
            unresolved: true,
            left_out: BTreeSet::new(),
        }
    }
}

impl Filters {
    pub const DEEPEST: usize = 3;

    pub(crate) fn lets_through(&self, path: &str) -> bool {
        top_folder(path).is_none_or(|folder| !self.left_out.contains(folder))
    }
}

pub(crate) fn top_folder(path: &str) -> Option<&str> {
    path.split_once('/').map(|(folder, _)| folder)
}
