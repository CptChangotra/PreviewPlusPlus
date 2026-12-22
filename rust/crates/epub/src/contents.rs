//! Chapter titles, from either generation of table of contents.

use crate::{
    archive::resolve,
    xml::{Node, attribute, walk},
};
use std::collections::HashMap;

/// Titles by file. `path` is where the table of contents itself is stored.
pub fn titles(bytes: &[u8], path: &str) -> HashMap<String, String> {
    let mut titles = HashMap::new();
    let mut add = |href: &str, label: &str| {
        let label = label.split_whitespace().collect::<Vec<_>>().join(" ");
        if let (Some(file), false) = (resolve(path, href), label.is_empty()) {
            // Several entries can point into one file. The first is its title.
            titles.entry(file).or_insert(label);
        }
    };
    let mut label = String::new();
    let mut link: Option<String> = None;
    walk(bytes, |node| match node {
        // EPUB 3: <a href="ch1.xhtml">Title</a>
        Node::Open { name, attributes } if name == "a" => {
            link = attribute(&attributes, "href").map(str::to_owned);
            label.clear();
        }
        Node::Close { name } if name == "a" => {
            if let Some(href) = link.take() {
                add(&href, &label);
            }
        }
        // EPUB 2: <navLabel><text>Title</text></navLabel><content src="ch1.xhtml"/>
        Node::Open { name, .. } if name == "navlabel" => label.clear(),
        Node::Open { name, attributes } if name == "content" => {
            if let Some(href) = attribute(&attributes, "src") {
                add(href, &label);
            }
        }
        Node::Text(part) => label.push_str(&part),
        _ => {}
    });
    titles
}
