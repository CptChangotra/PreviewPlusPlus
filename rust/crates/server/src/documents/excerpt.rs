//! The text around a place that gives a reader without the document enough to go on: all of a
//! short PDF, otherwise its chapter, otherwise the pages nearby. (Swift: PDFTextContext.swift)

use super::{Documents, recognizing::text_of};
use crate::{
    error::{AppError, Result},
    projects::Project,
};
use model::{app::ErrorCode, ask::Excerpt, document::DocumentKind, pdf::OutlineItem};
use std::ops::Range;

/// An outline that lists single slides or short sections says nothing useful about chapters.
const SHORTEST_CHAPTER: usize = 3;

/// `place` is a page or a chapter, `limit` the number of characters there is room for.
pub fn excerpt(documents: &Documents, project: &Project, path: &str, place: usize, limit: usize) -> Result<Excerpt> {
    let kind = match DocumentKind::detect(path) {
        Some(kind @ (DocumentKind::Pdf | DocumentKind::Epub)) => kind,
        Some(DocumentKind::Image) => {
            let text = text_of(&documents.recognize(project, path, 0)?);
            return Ok(Excerpt { text, location: None, name: "the text in this image".into() });
        }
        _ => return Err(AppError::new(ErrorCode::Unsupported, "This file has no pages.")),
    };
    let texts = documents.texts(project, path, kind);
    if kind == DocumentKind::Epub {
        let text = texts.get(place).cloned().unwrap_or_default();
        return Ok(Excerpt { text, location: Some(format!("chapter {}", place + 1)), name: "this chapter".into() });
    }
    let outline = documents.pdf(project, path)?.file.outline();
    Ok(around(&texts, &outline, place.min(texts.len().saturating_sub(1)), limit))
}

fn around(pages: &[String], outline: &[OutlineItem], index: usize, limit: usize) -> Excerpt {
    let entry = |page: usize| match pages.get(page).map(|text| text.trim()) {
        None | Some("") => String::new(),
        Some(text) => format!("[Page {}]\n{text}\n\n", page + 1),
    };
    let length = |page: usize| entry(page).chars().count();
    let is_short = (0..pages.len()).map(length).sum::<usize>() <= limit;
    let chapter = if is_short { None } else { chapter(outline, index, pages.len()) };
    let bounds = chapter.as_ref().map_or(0..pages.len(), |(_, pages)| pages.clone());

    // Grows in both directions until nothing more fits.
    let (mut first, mut last, mut used) = (index, index, length(index));
    let (mut grows_down, mut grows_up) = (true, true);
    while grows_down || grows_up {
        grows_down = grows_down && last + 1 < bounds.end && used + length(last + 1) <= limit;
        if grows_down {
            last += 1;
            used += length(last);
        }
        grows_up = grows_up && first > bounds.start && used + length(first - 1) <= limit;
        if grows_up {
            first -= 1;
            used += length(first);
        }
    }

    let count = pages.len();
    let range =
        if first == last { format!("page {}", first + 1) } else { format!("pages {}–{}", first + 1, last + 1) };
    let (location, name) = match chapter {
        _ if first == 0 && last + 1 >= count => {
            let all = if count == 1 { "page 1".to_owned() } else { format!("all {count} pages") };
            (all, "the whole PDF".to_owned())
        }
        Some((title, pages)) if pages == (first..last + 1) && !title.is_empty() => {
            (format!("\"{title}\", {range} of {count}"), format!("“{title}”, {range}"))
        }
        _ => (format!("{range} of {count}"), range),
    };
    let text = (first..=last).map(entry).collect::<String>().trim().to_owned();
    Excerpt { text, location: Some(location), name }
}

/// The outermost outline entry around a page that is not simply the whole book.
fn chapter(outline: &[OutlineItem], index: usize, count: usize) -> Option<(String, Range<usize>)> {
    let mut level = outline.iter().map(|item| item.level).min()?;
    let mut bounds = 0..count;
    loop {
        let mut entries: Vec<&OutlineItem> =
            outline.iter().filter(|item| item.level == level && bounds.contains(&item.page)).collect();
        entries.sort_by_key(|item| item.page);
        let position = entries.iter().rposition(|item| item.page <= index)?;
        let entry = entries[position];
        // Entries can share a page, so this one ends where a later one starts.
        let end = entries[position..].iter().find(|next| next.page > entry.page).map_or(bounds.end, |next| next.page);
        let pages = entry.page..end.max(entry.page + 1);
        let has_children = outline.iter().any(|item| item.level == level + 1);
        if entries.len() == 1 && has_children {
            // A lone top entry is the book's own title.
            level += 1;
            bounds = pages;
            continue;
        }
        let title = entry.title.split_whitespace().collect::<Vec<_>>().join(" ");
        return (pages.len() >= SHORTEST_CHAPTER).then_some((title, pages));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(title: &str, page: usize, level: usize) -> OutlineItem {
        OutlineItem { title: title.into(), page, level }
    }

    #[test]
    fn a_short_document_is_taken_whole() {
        let pages = ["one".to_owned(), String::new(), "three".to_owned()];
        let excerpt = around(&pages, &[], 1, 1000);
        assert_eq!(excerpt.text, "[Page 1]\none\n\n[Page 3]\nthree");
        assert_eq!((excerpt.location.as_deref(), &*excerpt.name), (Some("all 3 pages"), "the whole PDF"));
    }

    #[test]
    fn a_long_one_gives_its_chapter_or_the_pages_nearby() {
        let pages = vec!["x".repeat(88); 20]; // 100 characters each, with the page number
        let outline = [item("Book", 0, 0), item("Rings", 0, 1), item("Moons", 8, 1), item("End", 12, 1)];
        let chapter = around(&pages, &outline, 9, 500);
        assert_eq!(chapter.location.as_deref(), Some("\"Moons\", pages 9–12 of 20"));
        assert_eq!(chapter.name, "“Moons”, pages 9–12");
        assert_eq!(around(&pages, &outline, 9, 250).name, "pages 10–11");
        assert_eq!(around(&pages, &[], 9, 350).name, "pages 9–11");
        assert_eq!(around(&pages, &[], 9, 1).name, "page 10");
    }
}
