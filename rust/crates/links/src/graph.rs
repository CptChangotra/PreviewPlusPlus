//! The knowledge graph.

use crate::Index;
use markdown::split_anchor;
use model::{
    document::DocumentKind,
    file::file_stem,
    link::{Graph, GraphNode},
};
use std::collections::{BTreeSet, HashMap};

impl Index {
    /// Every document, and one edge per linked pair whichever way the links point.
    pub fn graph(&self) -> Graph {
        let position: HashMap<&str, usize> =
            self.entries.keys().enumerate().map(|(index, path)| (path.as_str(), index)).collect();
        let nodes = self
            .entries
            .iter()
            .map(|(path, entry)| GraphNode { path: path.clone(), title: file_stem(path).to_owned(), kind: entry.kind })
            .collect();
        let mut edges = BTreeSet::new();
        let mut missing = BTreeSet::new();
        for (path, entry) in &self.entries {
            let from = position[path.as_str()];
            for link in &entry.outline.links {
                let Some(target) = self.resolve(link, path) else {
                    missing.extend(missing_note(&link.target, link.wiki).map(|name| (from, name)));
                    continue;
                };
                let to = position[target.as_str()];
                if from != to {
                    edges.insert((from.min(to), from.max(to)));
                }
            }
        }
        Graph { nodes, edges: edges.into_iter().collect(), missing: missing.into_iter().collect() }
    }
}

/// The note that somebody still has to write. A picture that is gone is none.
fn missing_note(target: &str, wiki: bool) -> Option<String> {
    let (name, _) = split_anchor(target, wiki);
    let name = name.trim();
    (!name.is_empty() && DocumentKind::detect(name) != Some(DocumentKind::Image)).then(|| name.to_owned())
}
