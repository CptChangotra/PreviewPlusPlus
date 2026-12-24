//! Searching inside every document of a workspace (Swift: WorkspaceContentSearch.swift).

mod matches;

use super::{Documents, recognizing::text_of, sections::Section};
use crate::{error::Result, projects::Project};
use find::Pattern;
use library::read_words;
use matches::Source;
use model::{
    document::DocumentKind,
    file::file_name,
    name::natural_order,
    search::{MOST_HITS, Place, Scan, SearchHit, SearchResults, SearchStage},
};
use std::{
    num::NonZero,
    sync::{
        Mutex, PoisonError,
        atomic::{AtomicUsize, Ordering},
    },
    thread,
};

pub fn search(
    documents: &Documents,
    project: &Project,
    pattern: &Pattern,
    kind: Option<DocumentKind>,
    stage: &SearchStage,
) -> Result<SearchResults> {
    match stage {
        SearchStage::Scan(scan) => return search_scan(documents, project, pattern, scan),
        SearchStage::Names => {}
        SearchStage::Texts(_) => {}
    }
    let mut files = project.documents()?;
    files.retain(|(_, known)| match stage {
        SearchStage::Texts(wanted) => known == wanted,
        _ => kind.is_none_or(|kind| *known == kind),
    });
    files.sort_by(|(a, _), (b, _)| natural_order(file_name(a), file_name(b)).then_with(|| natural_order(a, b)));
    let mut results = in_parallel(&files, |(path, kind)| {
        if *stage == SearchStage::Names {
            SearchResults { hits: matches::in_name(pattern, path, *kind).into_iter().collect(), scans: Vec::new() }
        } else {
            search_file(documents, project, pattern, path, *kind)
        }
    });
    results.hits.truncate(MOST_HITS);
    Ok(results)
}

/// Looks at many files at once and puts what was found into their order.
fn in_parallel<T: Sync>(files: &[T], look: impl Fn(&T) -> SearchResults + Sync) -> SearchResults {
    let next = AtomicUsize::new(0);
    let found: Mutex<Vec<(usize, SearchResults)>> = Mutex::default();
    let workers = thread::available_parallelism().map_or(2, NonZero::get).min(files.len().max(1));
    thread::scope(|scope| {
        for _ in 0..workers {
            scope.spawn(|| {
                while let Some((index, file)) = {
                    let index = next.fetch_add(1, Ordering::Relaxed);
                    files.get(index).map(|file| (index, file))
                } {
                    let results = look(file);
                    if results != SearchResults::default() {
                        found.lock().unwrap_or_else(PoisonError::into_inner).push((index, results));
                    }
                }
            });
        }
    });
    let mut found = found.into_inner().unwrap_or_else(PoisonError::into_inner);
    found.sort_by_key(|(index, _)| *index);
    let mut all = SearchResults::default();
    for (_, results) in found {
        all.hits.extend(results.hits);
        all.scans.extend(results.scans);
    }
    all
}

/// Files that cannot be read simply have no hits.
fn search_file(
    documents: &Documents,
    project: &Project,
    pattern: &Pattern,
    path: &str,
    kind: DocumentKind,
) -> SearchResults {
    let mut results = SearchResults::default();
    let source = |place, can_copy| Source { path, kind, place, can_copy };
    if kind.is_editable_text() {
        let text = read_words(&project.folder, path).unwrap_or_default();
        results.hits = matches::in_text(pattern, &text, &source(None, true));
        return results;
    }
    let read = documents.sections(project, path, kind);
    for (index, section) in read.sections.iter().enumerate() {
        match section {
            Section::Text(text) => {
                let place = match kind {
                    DocumentKind::Pdf => Some(Place::Page(index)),
                    DocumentKind::Epub => Some(Place::Chapter(index)),
                    _ => None,
                };
                results.hits.extend(matches::in_text(pattern, text, &source(place, read.can_copy)));
            }
            Section::Scan => results.scans.push(Scan { path: path.to_owned(), page: index }),
        }
        if results.hits.len() >= MOST_HITS {
            break;
        }
    }
    results
}

fn search_scan(documents: &Documents, project: &Project, pattern: &Pattern, scan: &Scan) -> Result<SearchResults> {
    let Some(kind) = DocumentKind::detect(&scan.path) else { return Ok(SearchResults::default()) };
    let text = text_of(&documents.recognize(project, &scan.path, scan.page)?);
    let place = (kind == DocumentKind::Pdf).then_some(Place::Page(scan.page));
    let can_copy = kind != DocumentKind::Pdf || documents.pdf(project, &scan.path)?.file.allows_copying();
    let hits: Vec<SearchHit> = matches::in_text(pattern, &text, &Source { path: &scan.path, kind, place, can_copy });
    Ok(SearchResults { hits, scans: Vec::new() })
}
