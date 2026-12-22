//! The document's list of pages.
//!
//! PDFs store pages in a tree whose branches can pass settings down to their pages.
//! Rearranging is simple once every page carries its own settings and the tree is flat.

use crate::Result;
use lopdf::{Document, Object, ObjectId, dictionary};

const INHERITED: [&[u8]; 4] = [b"Resources", b"MediaBox", b"CropBox", b"Rotate"];
const MAX_DEPTH: usize = 64;

pub struct PageTree {
    pub pages: Vec<ObjectId>,
}

impl PageTree {
    pub fn read(document: &mut Document) -> Result<Self> {
        let pages: Vec<ObjectId> = document.page_iter().collect();
        for &page in &pages {
            for key in INHERITED {
                if let Some(value) = inherited(document, page, key) {
                    document.get_dictionary_mut(page)?.set(key, value);
                }
            }
        }
        Ok(Self { pages })
    }

    /// Makes `self.pages` the document's pages, in that order.
    pub fn write(self, document: &mut Document) -> Result<()> {
        let root = document.catalog()?.get(b"Pages")?.as_reference()?;
        for &page in &self.pages {
            document.get_dictionary_mut(page)?.set("Parent", root);
        }
        let count = self.pages.len() as i64;
        let kids: Vec<Object> = self.pages.into_iter().map(Object::Reference).collect();
        document.set_object(root, dictionary! { "Type" => "Pages", "Kids" => kids, "Count" => count });
        Ok(())
    }
}

/// The nearest ancestor's value, or `None` when the page has its own.
fn inherited(document: &Document, page: ObjectId, key: &[u8]) -> Option<Object> {
    let mut node = document.get_dictionary(page).ok()?;
    if node.has(key) {
        return None;
    }
    for _ in 0..MAX_DEPTH {
        node = node.get_deref(b"Parent", document).ok()?.as_dict().ok()?;
        if let Ok(value) = node.get(key) {
            return Some(value.clone());
        }
    }
    None
}
