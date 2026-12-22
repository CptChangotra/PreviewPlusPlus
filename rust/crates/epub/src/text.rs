//! The words of a chapter, one paragraph per line.

use crate::xml::{Node, walk};

const HIDDEN: [&str; 3] = ["head", "script", "style"];
const BLOCKS: [&str; 18] = [
    "p",
    "div",
    "li",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
    "tr",
    "br",
    "blockquote",
    "section",
    "article",
    "dt",
    "dd",
    "figcaption",
    "pre",
];

pub fn extract(chapter: &[u8]) -> String {
    let mut text = String::new();
    let mut hidden = 0usize;
    walk(chapter, |node| match node {
        Node::Open { name, .. } if HIDDEN.contains(&name.as_str()) => hidden += 1,
        Node::Close { name } if HIDDEN.contains(&name.as_str()) => hidden = hidden.saturating_sub(1),
        Node::Open { name, .. } | Node::Close { name } if BLOCKS.contains(&name.as_str()) => text.push('\n'),
        // A line break in the file is just a space on the page.
        Node::Text(part) if hidden == 0 => text.push_str(&part.replace(['\n', '\r', '\t'], " ")),
        _ => {}
    });
    let lines = text.lines().map(|line| line.split_whitespace().collect::<Vec<_>>().join(" "));
    lines.filter(|line| !line.is_empty()).collect::<Vec<_>>().join("\n")
}
