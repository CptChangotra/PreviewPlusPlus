//! Finding files by their names (Swift: FileSystemService+Search.swift).

use crate::{document::DocumentKind, name::natural_order};
use serde::{Deserialize, Serialize};
use std::cmp::Reverse;

/// How many files of a workspace are listed.
pub const IN_WORKSPACE: usize = 24;
/// How many files of the whole computer are listed.
pub const ON_COMPUTER: usize = 36;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FoundFile {
    pub path: String,
    pub name: String,
    /// Where it is, with its name. What was typed may be a part of it.
    pub location: String,
    pub kind: DocumentKind,
}

/// The files that match best, in the order of their names. `is_loose` also finds folders by some
/// of their letters.
pub fn best_matches(files: &[FoundFile], query: &str, limit: usize, is_loose: bool) -> Vec<FoundFile> {
    let query = query.trim().to_lowercase();
    let mut rated: Vec<(i32, &FoundFile)> = if query.is_empty() {
        files.iter().map(|file| (0, file)).collect()
    } else {
        files.iter().filter_map(|file| Some((score(file, &query, is_loose)?, file))).collect()
    };
    let by_name =
        |a: &FoundFile, b: &FoundFile| natural_order(&a.name, &b.name).then_with(|| natural_order(&a.path, &b.path));
    rated.sort_by(|(a, one), (b, other)| Reverse(a).cmp(&Reverse(b)).then_with(|| by_name(one, other)));
    rated.truncate(limit);
    let mut found: Vec<FoundFile> = rated.into_iter().map(|(_, file)| file.clone()).collect();
    found.sort_by(by_name);
    found
}

/// Short names come before long ones. `query` is in lower case.
fn score(file: &FoundFile, query: &str, is_loose: bool) -> Option<i32> {
    let (name, location) = (file.name.to_lowercase(), file.location.to_lowercase());
    let length = |text: &str| text.chars().count() as i32;
    if name.starts_with(query) {
        Some(300 - length(&name))
    } else if name.contains(query) {
        Some(200 - length(&name))
    } else if location.contains(query) {
        Some(120 - length(&location))
    } else if has_letters(&name, query) {
        Some(70 - length(&name))
    } else {
        (is_loose && has_letters(&location, query)).then(|| 40 - length(&location))
    }
}

/// Whether the letters of `query` appear in this order.
fn has_letters(text: &str, query: &str) -> bool {
    let mut letters = text.chars();
    query.chars().all(|wanted| letters.any(|letter| letter == wanted))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(query: &str, limit: usize, is_loose: bool) -> Vec<String> {
        let file = |location: &str| FoundFile {
            path: format!("/w/{location}"),
            name: location.rsplit('/').next().unwrap().into(),
            location: location.into(),
            kind: DocumentKind::Pdf,
        };
        let all = ["Rings.pdf", "Lectures/Groups.pdf", "Exam 10.pdf", "Exam 2.pdf", "Old exams/Solution.pdf"];
        best_matches(&all.map(file), query, limit, is_loose).into_iter().map(|file| file.name).collect()
    }

    #[test]
    fn the_best_ones_are_listed_by_name() {
        assert_eq!(found("exam", 9, true), ["Exam 2.pdf", "Exam 10.pdf", "Solution.pdf"]);
        assert_eq!(found("exam", 2, true), ["Exam 2.pdf", "Exam 10.pdf"], "a folder's name counts less");
        assert_eq!(found("", 9, true).len(), 5);
        assert_eq!(found("gps", 9, true), ["Groups.pdf"]);
        assert_eq!(found("lctgrps", 9, true), ["Groups.pdf"]);
        assert!(found("lctgrps", 9, false).is_empty());
        assert!(found("xyz", 9, true).is_empty());
    }
}
