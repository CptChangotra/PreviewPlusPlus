//! Picks what the graph shows.

mod seeds;

use crate::{Filters, Point, options::top_folder};
use model::{
    document::DocumentKind,
    file::file_name,
    link::{Graph, GraphPlaces},
};
use std::collections::{BTreeMap, BTreeSet};

/// One dot.
#[derive(Clone, Debug, PartialEq)]
pub struct Node {
    /// Stays the same when the graph is built again.
    pub id: String,
    pub label: String,
    /// The document, or what the links to a missing one say.
    pub path: String,
    pub kind: DocumentKind,
    /// Nobody has written this note yet.
    pub is_missing: bool,
    /// How many other dots it is linked to.
    pub links: usize,
    pub place: Point,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Snapshot {
    pub nodes: Vec<Node>,
    /// Pairs of positions in `nodes`.
    pub edges: Vec<(usize, usize)>,
    /// Every dot had a place from the last time.
    pub is_settled: bool,
    /// The folders that can be left out.
    pub folders: Vec<String>,
}

/// Everything that could be shown, before the filters for single dots.
struct Candidates {
    nodes: Vec<Candidate>,
    edges: BTreeSet<(usize, usize)>,
}

struct Candidate {
    id: String,
    label: String,
    path: String,
    kind: DocumentKind,
    is_missing: bool,
}

impl Snapshot {
    /// `center` is the current note, which the local graph is about.
    pub fn build(graph: &Graph, filters: &Filters, center: Option<&str>, saved: &GraphPlaces) -> Self {
        let Candidates { mut nodes, edges } = Candidates::find(graph, filters);
        let mut neighbors = vec![BTreeSet::new(); nodes.len()];
        for &(a, b) in &edges {
            neighbors[a].insert(b);
            neighbors[b].insert(a);
        }
        let center = center.map(|path| nodes.iter().position(|node| node.path == path && !node.is_missing));
        let shown: Vec<usize> = match center {
            Some(center) if filters.is_local => {
                center.map(|center| around(center, filters.depth, &neighbors)).unwrap_or_default()
            }
            _ => (0..nodes.len()).filter(|&index| filters.orphans || !neighbors[index].is_empty()).collect(),
        };
        // From here on, the positions are those among the shown ones.
        let position: BTreeMap<usize, usize> = shown.iter().enumerate().map(|(new, old)| (*old, new)).collect();
        let edges: Vec<_> =
            edges.into_iter().filter_map(|(a, b)| Some((*position.get(&a)?, *position.get(&b)?))).collect();
        let mut links = vec![0; shown.len()];
        for &(a, b) in &edges {
            links[a] += 1;
            links[b] += 1;
        }
        let known = |index: usize| saved.get(&nodes[index].id).map(|&(x, y)| Point::new(x, y));
        let seeds: Vec<_> = shown
            .iter()
            .zip(&links)
            .map(|(&index, &links)| seeds::Seed {
                id: &nodes[index].id,
                links,
                known: known(index),
                neighbor: neighbors[index].iter().find_map(|&neighbor| known(neighbor)),
            })
            .collect();
        let farthest = saved.values().map(|(x, y)| x.hypot(*y)).fold(0.0, f64::max);
        let places = seeds::places(&seeds, farthest);
        let is_settled = !seeds.is_empty() && seeds.iter().all(|seed| seed.known.is_some());

        let folders: BTreeSet<&str> = graph.nodes.iter().filter_map(|node| top_folder(&node.path)).collect();
        let nodes = shown.into_iter().zip(links).zip(places).map(|((index, links), place)| {
            let Candidate { id, label, path, kind, is_missing } = nodes[index].take();
            Node { id, label, path, kind, is_missing, links, place }
        });
        Self { nodes: nodes.collect(), edges, is_settled, folders: folders.into_iter().map(str::to_owned).collect() }
    }
}

impl Candidate {
    fn take(&mut self) -> Self {
        Self {
            id: std::mem::take(&mut self.id),
            label: std::mem::take(&mut self.label),
            path: std::mem::take(&mut self.path),
            ..*self
        }
    }
}

impl Candidates {
    fn find(graph: &Graph, filters: &Filters) -> Self {
        let mut nodes = Vec::new();
        // Where each document went, if it is shown at all.
        let position: Vec<Option<usize>> = graph
            .nodes
            .iter()
            .map(|node| {
                let is_attachment = matches!(node.kind, DocumentKind::Image | DocumentKind::Pdf | DocumentKind::Epub);
                let is_note = node.kind == DocumentKind::Markdown;
                let is_wanted = is_note || filters.attachments && is_attachment;
                (is_wanted && filters.lets_through(&node.path)).then(|| {
                    let label = if is_note { node.title.clone() } else { file_name(&node.path).to_owned() };
                    let (id, path) = (node.path.clone(), node.path.clone());
                    nodes.push(Candidate { id, label, path, kind: node.kind, is_missing: false });
                    nodes.len() - 1
                })
            })
            .collect();
        let mut edges: BTreeSet<(usize, usize)> = graph
            .edges
            .iter()
            .filter_map(|&(a, b)| Some((position[a]?, position[b]?)))
            .filter(|(a, b)| a != b)
            .map(ordered)
            .collect();
        let missing = graph.missing.iter().filter(|_| filters.unresolved);
        for (note, name) in missing.filter_map(|(note, name)| Some((position[*note]?, name))) {
            let id = format!("unresolved:{}", name.to_lowercase());
            let ghost = nodes.iter().position(|node| node.id == id).unwrap_or_else(|| {
                let (label, path) = (name.clone(), name.clone());
                nodes.push(Candidate { id, label, path, kind: DocumentKind::Markdown, is_missing: true });
                nodes.len() - 1
            });
            edges.insert(ordered((note, ghost)));
        }
        Self { nodes, edges }
    }
}

fn ordered((a, b): (usize, usize)) -> (usize, usize) {
    (a.min(b), a.max(b))
}

/// Everything that is at most `depth` links away.
fn around(center: usize, depth: usize, neighbors: &[BTreeSet<usize>]) -> Vec<usize> {
    let mut seen = BTreeSet::from([center]);
    let mut edge = vec![center];
    for _ in 0..depth.clamp(1, Filters::DEEPEST) {
        let next = edge.iter().flat_map(|&index| neighbors[index].iter().copied());
        edge = next.collect::<BTreeSet<_>>().into_iter().filter(|&index| seen.insert(index)).collect();
    }
    seen.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::link::GraphNode;

    /// a – b – c, a lonely note, a picture on a, and a note that c dreams of.
    fn graph() -> Graph {
        let node = |path: &str, kind| GraphNode { path: path.into(), title: model::file::file_stem(path).into(), kind };
        let note = |path| node(path, DocumentKind::Markdown);
        Graph {
            nodes: vec![
                note("Week 1/a.md"),
                note("Week 1/b.md"),
                note("Week 2/c.md"),
                note("lonely.md"),
                node("photo.png", DocumentKind::Image),
            ],
            edges: vec![(0, 1), (1, 2), (0, 4)],
            missing: vec![(2, "Later".into()), (1, "later".into())],
        }
    }

    fn labels(filters: &Filters, center: Option<&str>) -> Vec<String> {
        let shown = Snapshot::build(&graph(), filters, center, &GraphPlaces::new());
        shown.nodes.into_iter().map(|node| node.label).collect()
    }

    #[test]
    fn filters_choose_the_dots() {
        let all = Filters::default();
        assert_eq!(labels(&all, None), ["a", "b", "c", "lonely", "Later"]);
        assert_eq!(labels(&Filters { orphans: false, ..all.clone() }, None), ["a", "b", "c", "Later"]);
        assert_eq!(labels(&Filters { unresolved: false, ..all.clone() }, None), ["a", "b", "c", "lonely"]);
        let attachments = Filters { attachments: true, unresolved: false, ..all.clone() };
        assert_eq!(labels(&attachments, None), ["a", "b", "c", "lonely", "photo.png"]);
        let left_out = Filters { left_out: ["Week 1".to_owned()].into(), ..all };
        assert_eq!(labels(&left_out, None), ["c", "lonely", "Later"]);
    }

    #[test]
    fn the_local_graph_goes_as_deep_as_asked() {
        let local = |depth| Filters { is_local: true, depth, ..Filters::default() };
        assert_eq!(labels(&local(1), Some("Week 1/a.md")), ["a", "b"]);
        assert_eq!(labels(&local(2), Some("Week 1/a.md")), ["a", "b", "c", "Later"]);
        assert!(labels(&local(1), Some("gone.md")).is_empty());
    }

    #[test]
    fn links_are_counted_among_the_shown_ones() {
        let shown = Snapshot::build(&graph(), &Filters::default(), None, &GraphPlaces::new());
        assert_eq!(shown.nodes.iter().map(|node| node.links).collect::<Vec<_>>(), [1, 3, 2, 0, 2]);
        assert_eq!(shown.edges, [(0, 1), (1, 2), (1, 4), (2, 4)]);
        assert_eq!(shown.folders, ["Week 1", "Week 2"]);
    }

    #[test]
    fn known_dots_stay_and_new_ones_come_beside_them() {
        let mut saved: GraphPlaces = [("lonely.md", 5.0), ("Week 1/a.md", 240.0), ("Week 1/b.md", 310.0)]
            .map(|(id, x)| (id.to_owned(), (x, -120.0)))
            .into();
        let new = Snapshot::build(&graph(), &Filters { unresolved: false, ..Filters::default() }, None, &saved);
        assert!(!new.is_settled);
        assert_eq!(new.nodes[0].place, Point::new(240.0, -120.0));
        assert!((new.nodes[2].place - new.nodes[1].place).length() < 90.0);
        saved.insert("Week 2/c.md".into(), (0.0, 0.0));
        let known = Snapshot::build(&graph(), &Filters { unresolved: false, ..Filters::default() }, None, &saved);
        assert!(known.is_settled);
    }
}
