//! The knowledge graph.

use crate::Index;
use model::{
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
        for (path, entry) in &self.entries {
            let from = position[path.as_str()];
            for target in entry.outline.links.iter().filter_map(|link| self.resolve(link, path)) {
                let to = position[target.as_str()];
                if from != to {
                    edges.insert((from.min(to), from.max(to)));
                }
            }
        }
        Graph { nodes, edges: edges.into_iter().collect() }
    }
}
