//! Searches folders that belong to no workspace for files with a certain name.
//!
//! Swift: searchFiles in FileSystemService+Search.swift, MacSpotlightSearchRunner in
//! QuickOpenAddressBar.swift. macOS keeps a list of all files, Linux does not.

use model::{
    document::DocumentKind,
    quick_open::{FoundFile, ON_COMPUTER, best_matches},
};
use std::{collections::HashSet, ffi::OsStr, fs, path::PathBuf};

/// How many folders below each other are looked through.
const MAX_DEPTH: usize = 4;
/// Where the search in one folder ends. Otherwise a huge one would hold up all others.
const MAX_ENTRIES: usize = 20_000;
/// What programs make for themselves.
const SKIPPED: [&str; 14] = [
    "node_modules",
    "DerivedData",
    "Library",
    "Applications",
    "Sites",
    "Trash",
    "venv",
    "__pycache__",
    "Pods",
    "Carthage",
    "target",
    "vendor",
    "dist",
    "build",
];

/// Folders in which people have their documents: those three first, then the others in their
/// home, except for those in `skipped`.
pub fn places_in(home: &std::path::Path, first: Vec<PathBuf>, skipped: &[PathBuf]) -> Vec<PathBuf> {
    let entries = fs::read_dir(home).into_iter().flatten().flatten();
    let mut others: Vec<PathBuf> =
        entries.filter(|entry| !is_skipped(&entry.file_name())).map(|entry| entry.path()).collect();
    others.sort();
    let mut known = HashSet::new();
    let is_new =
        |path: &PathBuf| path.is_dir() && path != home && !skipped.contains(path) && known.insert(path.clone());
    first.into_iter().chain(others).filter(is_new).collect()
}

/// The files in any of `places` that match `query` best.
pub fn search_places(places: &[PathBuf], query: &str, kinds: &[DocumentKind]) -> Vec<FoundFile> {
    let mut files = Vec::new();
    let is_everything = query.trim().is_empty();
    for place in places {
        let mut here = Vec::new();
        let mut left = MAX_ENTRIES;
        collect(
            place,
            MAX_DEPTH,
            &mut left,
            &mut |file| {
                here.push(file);
                // Without a word to look for, every folder gets its share.
                !is_everything || here.len() < ON_COMPUTER.div_ceil(places.len()).max(4)
            },
            kinds,
        );
        files.append(&mut here);
    }
    best_matches(&files, query, ON_COMPUTER, false)
}

/// Returns whether to go on.
fn collect(
    folder: &std::path::Path,
    depth: usize,
    left: &mut usize,
    found: &mut impl FnMut(FoundFile) -> bool,
    kinds: &[DocumentKind],
) -> bool {
    let Ok(entries) = fs::read_dir(folder) else { return true };
    let mut inner = Vec::new();
    for entry in entries.flatten() {
        if *left == 0 {
            return false;
        }
        *left -= 1;
        let (name, path) = (entry.file_name(), entry.path());
        // Links are left out. They could lead round in circles.
        let Some(kind) = entry.file_type().ok().filter(|_| !is_skipped(&name)) else { continue };
        if kind.is_dir() {
            inner.push(path);
            continue;
        }
        let Some((name, address)) = name.to_str().zip(path.to_str()).filter(|_| kind.is_file()) else { continue };
        let Some(kind) = DocumentKind::detect(name).filter(|kind| kinds.contains(kind)) else { continue };
        let parent = folder.file_name().unwrap_or_default().to_string_lossy();
        let location = format!("{parent}/{name}");
        if !found(FoundFile { path: address.to_owned(), name: name.to_owned(), location, kind }) {
            return false;
        }
    }
    // What lies near the top is found first.
    inner.sort();
    depth == 0 || inner.iter().all(|folder| collect(folder, depth - 1, left, found, kinds))
}

fn is_skipped(name: &OsStr) -> bool {
    let name = name.to_string_lossy();
    name.starts_with('.') || SKIPPED.contains(&name.as_ref())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_documents_in_the_home_folder() {
        let home = tempfile::tempdir().unwrap();
        for path in [
            "Documents/Thesis.pdf",
            "Study/a/b/c/d/Thesis plan.md",
            "Study/a/b/c/d/e/Thesis too deep.md",
            "Study/target/Thesis.md",
            ".config/Thesis.md",
            "Music/Thesis.md",
            "Study/Thesis.exe",
        ] {
            let path = home.path().join(path);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, "").unwrap();
        }
        let places = places_in(
            home.path(),
            vec![home.path().join("Documents"), home.path().join("Desktop")],
            &[home.path().join("Music")],
        );
        assert_eq!(places, [home.path().join("Documents"), home.path().join("Study")]);
        let kinds = [DocumentKind::Pdf, DocumentKind::Markdown];
        let found = search_places(&places, "thesis", &kinds);
        let locations: Vec<_> = found.iter().map(|file| file.location.as_str()).collect();
        assert_eq!(locations, ["d/Thesis plan.md", "Documents/Thesis.pdf"]);
        assert_eq!(search_places(&places, "", &kinds[..1]).len(), 1);
    }
}
