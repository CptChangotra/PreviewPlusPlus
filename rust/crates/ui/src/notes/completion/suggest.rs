//! What the list offers.

use crate::notes::{
    editing::Change,
    typing::{BLOCKS, Block},
};
use latex::library::{Found, Item, Template, search};
use model::{
    document::DocumentKind,
    file::{FileNode, file_name, file_stem, parent_of},
};
use std::ops::Range;

const MAX_LINKS: usize = 8;
const MAX_FORMULAS: usize = 40;

#[derive(Clone, Debug, PartialEq)]
pub struct Suggestion {
    pub label: String,
    pub detail: String,
    /// LaTeX for a picture of it.
    pub picture: Option<String>,
    pub action: Action,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Action {
    Change(Change),
    /// `query` is what was typed to find it.
    Formula {
        template: String,
        query: Range<usize>,
    },
    /// Its size is still to be asked for.
    Table {
        environment: String,
        query: Range<usize>,
    },
}

pub fn links(tree: &[FileNode], query: &str, range: Range<usize>) -> Vec<Suggestion> {
    let query = query.to_lowercase();
    let files: Vec<&FileNode> = tree.iter().flat_map(FileNode::files).collect();
    let mut found: Vec<&&FileNode> = files.iter().filter(|file| file.path.to_lowercase().contains(&query)).collect();
    found.sort_by_key(|file| (!file.name.to_lowercase().starts_with(&query), file.name.to_lowercase()));
    let name_of = |file: &FileNode| {
        // Notes are linked by title. The folder is needed only when the name alone is ambiguous.
        let is_unique = files.iter().filter(|other| other.name.eq_ignore_ascii_case(&file.name)).count() == 1;
        let path = if is_unique { file.name.as_str() } else { file.path.as_str() };
        match file.kind() {
            Some(DocumentKind::Markdown) if is_unique => file_stem(path).to_owned(),
            _ => path.to_owned(),
        }
    };
    let suggest = |file: &&&FileNode| Suggestion {
        label: file_name(&file.path).to_owned(),
        detail: parent_of(&file.path).to_owned(),
        picture: None,
        action: Action::Change(Change::insert(range.clone(), &format!("{}]]", name_of(file)))),
    };
    found.iter().take(MAX_LINKS).map(suggest).collect()
}

pub fn blocks(query: &str, range: Range<usize>) -> Vec<Suggestion> {
    let query = query.to_lowercase();
    let matching = BLOCKS.iter().filter(|block| block.name.to_lowercase().contains(&query));
    let suggest = |block: &Block| {
        let (text, cursor) = block.expand();
        let cursor = range.start + cursor;
        Suggestion {
            label: block.name.to_owned(),
            detail: text.lines().next().unwrap_or_default().to_owned(),
            picture: None,
            action: Action::Change(Change { range: range.clone(), text, selection: cursor..cursor }),
        }
    };
    matching.map(suggest).collect()
}

/// Symbols and forms by their command or by what people call them.
pub fn formulas(query: &str, range: Range<usize>) -> Vec<Suggestion> {
    search(query).iter().take(MAX_FORMULAS).map(|found| suggest(found.item, &range)).collect()
}

/// For a word in a formula, only what starts with it. Also says whether it is the name of something.
pub fn words(query: &str, range: Range<usize>) -> (Vec<Suggestion>, bool) {
    let found: Vec<Found> = search(query).into_iter().filter(|found| found.rank <= 3).take(MAX_FORMULAS).collect();
    let is_exact = found.first().is_some_and(|found| found.rank <= 1);
    (found.iter().map(|found| suggest(found.item, &range)).collect(), is_exact)
}

fn suggest(item: &Item, query: &Range<usize>) -> Suggestion {
    let query = query.clone();
    Suggestion {
        label: item.label(),
        detail: item.template().into_owned(),
        picture: Some(item.picture()),
        action: match item.kind() {
            Template::Formula(template) => Action::Formula { template: template.to_owned(), query },
            Template::Table(environment) => Action::Table { environment: environment.to_owned(), query },
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::file::FileEntry;

    fn file(path: &str) -> FileNode {
        let kind = DocumentKind::detect(path).unwrap();
        FileNode { name: file_name(path).into(), path: path.into(), entry: FileEntry::File { kind, tag: None } }
    }

    fn change(suggestion: &Suggestion) -> &Change {
        let Action::Change(change) = &suggestion.action else { panic!("{suggestion:?}") };
        change
    }

    #[test]
    fn links_are_as_short_as_they_can_be() {
        let tree = [file("a/Intro.md"), file("b/Intro.md"), file("b/Vectors.md"), file("b/slides.pdf")];
        let inserted =
            |query: &str| links(&tree, query, 0..0).iter().map(|s| change(s).text.clone()).collect::<Vec<_>>();
        assert_eq!(inserted("intro"), ["a/Intro.md]]", "b/Intro.md]]"]);
        assert_eq!(inserted("vec"), ["Vectors]]"]);
        assert_eq!(inserted("slides"), ["slides.pdf]]"]);
    }

    #[test]
    fn the_cursor_lands_in_the_block() {
        assert_eq!(change(&blocks("bullet", 0..7)[0]).selection, 2..2);
    }

    #[test]
    fn formulas_are_found_by_words_and_commands() {
        assert_eq!(formulas("\\fra", 5..9)[0].label, "Fraction");
        assert_eq!(formulas("square root", 0..12)[0].detail, "\\sqrt{▢}");
        assert!(matches!(&formulas("matrix", 0..7)[0].action, Action::Table { .. }));
    }

    #[test]
    fn words_that_are_no_symbol_are_left_alone() {
        assert!(words("sum", 0..3).1);
        assert!(!words("inte", 0..4).1);
        assert!(words("abc", 0..3).0.is_empty());
    }
}
