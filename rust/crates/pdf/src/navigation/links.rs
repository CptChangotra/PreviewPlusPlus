//! Clickable areas stored in the file.

use super::destination::Destinations;
use crate::{annotations, space::PageSpace};
use lopdf::{Dictionary, Document, Object, ObjectId};
use model::pdf::{PageLink, PageLinkTarget};

/// The links on the page `id`, which has the number `page`.
pub fn read(document: &Document, (page, id): (usize, ObjectId), space: &PageSpace) -> Vec<PageLink> {
    let destinations = Destinations::new(document);
    annotations::entries(document, id)
        .iter()
        .filter_map(|entry| document.dereference(entry).ok()?.1.as_dict().ok())
        .filter(|link| link.get(b"Subtype").and_then(Object::as_name).is_ok_and(|kind| kind == b"Link"))
        .filter_map(|link| {
            let bounds = space.rect_to_page(annotations::numbers(document, link, b"Rect")?);
            let target = web_address(document, link)
                .map(PageLinkTarget::Url)
                .or_else(|| destinations.page_for(link).map(PageLinkTarget::Page))?;
            Some(PageLink { page, bounds, target })
        })
        .collect()
}

/// Only addresses a browser or mail program handles. Files can also hold `file:` and script links.
fn web_address(document: &Document, link: &Dictionary) -> Option<String> {
    let action = link.get_deref(b"A", document).ok()?.as_dict().ok()?;
    let address = String::from_utf8_lossy(action.get_deref(b"URI", document).ok()?.as_str().ok()?).into_owned();
    let lower = address.to_lowercase();
    ["https://", "http://", "mailto:"].iter().any(|scheme| lower.starts_with(scheme)).then_some(address)
}
