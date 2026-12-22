//! Rotate, delete, duplicate and move.

use super::PageTree;
use crate::{PdfError, Result, annotations};
use lopdf::{Document, Object, ObjectId, text_string};
use std::collections::BTreeSet;

pub fn rotate(document: &mut Document, tree: &PageTree, pages: &[usize], degrees: i64) -> Result<()> {
    for &page in pages {
        let page = document.get_dictionary_mut(at(tree, page)?)?;
        let current = page.get(b"Rotate").and_then(Object::as_i64).unwrap_or(0);
        page.set("Rotate", (current + degrees).rem_euclid(360) / 90 * 90);
    }
    Ok(())
}

pub fn delete(document: &mut Document, tree: &mut PageTree, pages: &[usize]) -> Result<()> {
    let doomed = pages.iter().map(|&page| at(tree, page)).collect::<Result<BTreeSet<_>>>()?;
    if doomed.len() >= tree.pages.len() {
        return Err(PdfError::LastPage);
    }
    tree.pages.retain(|page| !doomed.contains(page));
    // Outlines and links may still point here. Without the object they simply lead nowhere,
    // and the page's content really leaves the file.
    for page in doomed {
        document.objects.remove(&page);
    }
    Ok(())
}

/// Puts each copy right after its original.
pub fn duplicate(document: &mut Document, tree: &mut PageTree, pages: &[usize]) -> Result<()> {
    for &index in pages.iter().collect::<BTreeSet<_>>().into_iter().rev() {
        let mut copy = document.get_dictionary(at(tree, index)?)?.clone();
        // Entries that must stay unique to the original.
        for key in [&b"StructParents"[..], b"B"] {
            copy.remove(key);
        }
        let original = tree.pages[index];
        let copy = document.add_object(copy);
        let list = copy_annotations(document, original, copy);
        annotations::set_entries(document, copy, list)?;
        tree.pages.insert(index + 1, copy);
    }
    Ok(())
}

/// Without copies of their own, editing a note on one page would change the other.
fn copy_annotations(document: &mut Document, original: ObjectId, copy: ObjectId) -> Vec<Object> {
    let entries = annotations::entries(document, original);
    let dicts: Vec<_> =
        entries.iter().filter_map(|entry| document.dereference(entry).ok()?.1.as_dict().ok().cloned()).collect();
    dicts
        .into_iter()
        .map(|mut dict| {
            dict.set("P", copy);
            dict.set("NM", text_string(&uuid::Uuid::new_v4().to_string()));
            dict.remove(b"Popup");
            document.add_object(dict).into()
        })
        .collect()
}

pub fn move_page(tree: &mut PageTree, from: usize, to: usize) -> Result<()> {
    let page = at(tree, from)?;
    at(tree, to)?;
    tree.pages.remove(from);
    tree.pages.insert(to, page);
    Ok(())
}

fn at(tree: &PageTree, index: usize) -> Result<ObjectId> {
    tree.pages.get(index).copied().ok_or(PdfError::NoSuchPage(index))
}
