//! Links between notes, tags and the knowledge graph.

use crate::document::DocumentKind;
use serde::{Deserialize, Serialize};

/// A line in some note that mentions a document or a `#tag`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Mention {
    pub path: String,
    /// Counted from zero.
    pub line: usize,
    pub snippet: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TagCount {
    pub name: String,
    pub count: usize,
}

/// Where a `[[wikilink]]` or Markdown link leads.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct LinkTarget {
    /// `None` when no such document exists yet.
    pub path: Option<String>,
    /// A heading slug, or `page=3` for a PDF.
    pub anchor: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Graph {
    pub nodes: Vec<GraphNode>,
    /// Pairs of indices into `nodes`.
    pub edges: Vec<(usize, usize)>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct GraphNode {
    pub path: String,
    pub title: String,
    pub kind: DocumentKind,
}
