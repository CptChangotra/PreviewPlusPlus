//! Searching inside every document of a workspace.

use super::{Documents, text_cache::Sections};
use crate::{error::Result, projects::Project};
use epub::EpubFile;
use library::{file_paths, read_bytes, read_text};
use model::{
    document::DocumentKind,
    search::{Place, SearchHit, SearchResults},
};
use pdf::PdfFile;
use std::{
    num::NonZero,
    sync::{
        Arc, Mutex, PoisonError,
        atomic::{AtomicUsize, Ordering},
    },
    thread,
};

const MAX_HITS: usize = 300;
/// One long document must not push all others out of the list.
const MAX_HITS_PER_FILE: usize = 40;
const SNIPPET_LENGTH: usize = 160;

pub fn search(documents: &Documents, project: &Project, query: &str) -> Result<SearchResults> {
    let needle = query.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase();
    if needle.is_empty() {
        return Ok(SearchResults::default());
    }
    let files = file_paths(&project.folder)?;
    let next = AtomicUsize::new(0);
    let found: Mutex<Vec<(usize, Vec<SearchHit>)>> = Mutex::default();
    let workers = thread::available_parallelism().map_or(2, NonZero::get).min(files.len().max(1));
    thread::scope(|scope| {
        for _ in 0..workers {
            scope.spawn(|| {
                while let Some((index, (path, kind))) = {
                    let index = next.fetch_add(1, Ordering::Relaxed);
                    files.get(index).map(|file| (index, file))
                } {
                    let hits = search_file(documents, project, path, *kind, &needle);
                    if !hits.is_empty() {
                        found.lock().unwrap_or_else(PoisonError::into_inner).push((index, hits));
                    }
                }
            });
        }
    });
    let mut found = found.into_inner().unwrap_or_else(PoisonError::into_inner);
    found.sort_by_key(|(index, _)| *index);
    let mut hits: Vec<SearchHit> = found.into_iter().flat_map(|(_, hits)| hits).collect();
    let truncated = hits.len() > MAX_HITS;
    hits.truncate(MAX_HITS);
    Ok(SearchResults { hits, truncated })
}

/// Files that cannot be read simply have no hits.
fn search_file(
    documents: &Documents,
    project: &Project,
    path: &str,
    kind: DocumentKind,
    needle: &str,
) -> Vec<SearchHit> {
    let place: fn(usize) -> Place = match kind {
        DocumentKind::Pdf => Place::Page,
        DocumentKind::Epub => Place::Chapter,
        _ => Place::Line,
    };
    let sections = match kind {
        DocumentKind::Markdown | DocumentKind::Text | DocumentKind::Json => {
            let text = read_text(&project.folder, path).map(|file| file.text).unwrap_or_default();
            Arc::new(text.lines().map(str::to_owned).collect())
        }
        DocumentKind::Pdf | DocumentKind::Epub => sections(documents, project, path, kind),
        DocumentKind::Image | DocumentKind::Graph => return Vec::new(),
    };
    let lines = sections.iter().enumerate().flat_map(|(index, text)| text.lines().map(move |line| (index, line)));
    lines
        .filter_map(|(index, line)| Some((index, snippet(line, needle)?)))
        .take(MAX_HITS_PER_FILE)
        .map(|(index, snippet)| SearchHit { path: path.to_owned(), kind, place: place(index), snippet })
        .collect()
}

fn sections(documents: &Documents, project: &Project, path: &str, kind: DocumentKind) -> Sections {
    let Ok(real) = project.folder.existing(path) else { return Sections::default() };
    documents.texts.get(&real, || match kind {
        DocumentKind::Pdf => {
            let bytes = read_bytes(&project.folder, path).unwrap_or_default();
            let version = library::version_of(&bytes);
            let Ok(file) = PdfFile::open(Arc::new(bytes)) else { return Vec::new() };
            let page = |page| {
                let lines = file.text(page).unwrap_or_default();
                // Scans have no text of their own, but may have been recognised before.
                let lines = if lines.is_empty() {
                    documents.recognized.load(&version, page).unwrap_or_default()
                } else {
                    lines
                };
                lines.iter().map(|line| line.text()).collect::<Vec<_>>().join("\n")
            };
            (0..file.page_count()).map(page).collect()
        }
        _ => {
            let Ok(mut book) = EpubFile::open(&real) else { return Vec::new() };
            (0..book.book.chapters.len()).map(|chapter| book.chapter_text(chapter).unwrap_or_default()).collect()
        }
    })
}

/// The part of `line` around the match, or `None` without one.
fn snippet(line: &str, needle: &str) -> Option<String> {
    let lower = line.to_lowercase();
    let position = lower.find(needle)?;
    let line = line.trim();
    if line.chars().count() <= SNIPPET_LENGTH {
        return Some(line.to_owned());
    }
    // Lower case can have a different length, so the position is only a good estimate. That is enough here.
    let start = lower[..position].chars().count().saturating_sub(SNIPPET_LENGTH / 3);
    let part: String = line.chars().skip(start).take(SNIPPET_LENGTH).collect();
    Some(format!("{}{}…", if start > 0 { "…" } else { "" }, part.trim()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn snippets_show_the_match() {
        assert_eq!(snippet("  A Short Line ", "short").as_deref(), Some("A Short Line"));
        let long = format!("{} needle {}", "x ".repeat(200), "y ".repeat(200));
        let found = snippet(&long, "needle").unwrap();
        assert!(found.contains("needle") && found.starts_with('…') && found.chars().count() < 170);
        assert_eq!(snippet("nothing", "else"), None);
    }
}
