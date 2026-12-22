//! The table of contents stored in the file.

use super::destination::Destinations;
use lopdf::{Dictionary, Document, Object, ObjectId, decode_text_string};
use model::pdf::OutlineItem;
use std::collections::HashSet;

/// Enough for any real book.
const MAX_ITEMS: usize = 5_000;

pub fn read(document: &Document) -> Vec<OutlineItem> {
    let root =
        document.catalog().and_then(|catalog| catalog.get_deref(b"Outlines", document)).and_then(Object::as_dict);
    let Ok(root) = root else { return Vec::new() };
    let mut reader =
        Reader { document, destinations: Destinations::new(document), visited: HashSet::new(), items: Vec::new() };
    reader.children_of(root, 0);
    reader.items
}

struct Reader<'a> {
    document: &'a Document,
    destinations: Destinations<'a>,
    /// Damaged files can have entries that point in circles.
    visited: HashSet<ObjectId>,
    items: Vec<OutlineItem>,
}

impl<'a> Reader<'a> {
    fn children_of(&mut self, parent: &'a Dictionary, level: usize) {
        let mut next = parent.get(b"First").and_then(Object::as_reference).ok();
        while let Some(id) = next {
            if self.items.len() >= MAX_ITEMS || !self.visited.insert(id) {
                return;
            }
            let Ok(entry) = self.document.get_dictionary(id) else { return };
            if let (Some(title), Some(page)) = (self.title(entry), self.destinations.page_for(entry)) {
                self.items.push(OutlineItem { title, page, level });
            }
            self.children_of(entry, level + 1);
            next = entry.get(b"Next").and_then(Object::as_reference).ok();
        }
    }

    fn title(&self, entry: &Dictionary) -> Option<String> {
        let title = decode_text_string(entry.get_deref(b"Title", self.document).ok()?).ok()?;
        let title = title.trim();
        (!title.is_empty()).then(|| title.to_owned())
    }
}
