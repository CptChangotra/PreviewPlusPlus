//! Finds symbols by command or by what people call them.

use super::{Item, items, other_commands};

#[derive(Clone, Copy, Debug)]
pub struct Found {
    pub item: &'static Item,
    /// The smaller, the better it fits.
    pub rank: u8,
}

/// The best first. `query` is the start of a command, with or without its backslash, or one or
/// more words: `\al`, `alp`, `greater equal`.
pub fn search(query: &str) -> Vec<Found> {
    let is_command = query.starts_with('\\');
    let query = query.trim().trim_start_matches('\\');
    if query.is_empty() {
        return Vec::new();
    }
    let lower = query.to_lowercase();
    let mut found: Vec<Found> = Vec::new();
    let known = items().map(|item| (item, true));
    // Rare commands only come up for those who know their name.
    for (item, is_known) in known.chain(other_commands().iter().map(|item| (item, false))) {
        let rank = by_command(item, query, &lower).or_else(|| if is_known { by_words(item, &lower) } else { None });
        let Some(mut rank) = rank else { continue };
        if is_command && rank != 0 && rank != 2 {
            rank += 10;
        }
        // Someone who looks for a word is rarely after a command without an English name.
        if !is_command && rank == 2 && !is_known {
            rank = 5;
        }
        match found.iter_mut().find(|other| other.item.text() == item.text()) {
            Some(other) => other.rank = other.rank.min(rank),
            None => found.push(Found { item, rank }),
        }
    }
    // Sorting is stable, so the order of the library decides between equals.
    found.sort_by_key(|found| found.rank);
    found
}

fn by_command(item: &Item, query: &str, lower: &str) -> Option<u8> {
    let has_name =
        |is_wanted: &dyn Fn(&str) -> bool| item.command().is_some_and(is_wanted) || item.other_names().any(is_wanted);
    if has_name(&|name| name == query) {
        return Some(0);
    }
    let starts = |name: &str| name.get(..lower.len()).is_some_and(|start| start.eq_ignore_ascii_case(lower));
    has_name(&starts).then_some(2)
}

fn by_words(item: &Item, query: &str) -> Option<u8> {
    let phrases = || item.lower_words().iter().map(String::as_str);
    if phrases().any(|phrase| phrase == query) {
        return Some(1);
    }
    if phrases().any(|phrase| phrase.starts_with(query)) {
        return Some(3);
    }
    // Every word of the query starts a word of the item.
    let starts_a_word = |part: &str| {
        let is_start = |phrase: &str| phrase.split([' ', '(', '-']).any(|word| word.starts_with(part));
        phrases().any(is_start)
    };
    if query.split_whitespace().all(starts_a_word) {
        return Some(4);
    }
    (query.len() > 2 && phrases().any(|phrase| phrase.contains(query))).then_some(5)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn best(query: &str) -> String {
        search(query).first().map(|found| found.item.template().into_owned()).unwrap_or_default()
    }

    #[test]
    fn finds_by_what_people_call_things() {
        for (query, template) in [
            ("fraction", "\\frac{▢}{▢}"),
            ("\\fra", "\\frac{▢}{▢}"),
            ("integral", "\\int"),
            ("square root", "\\sqrt{▢}"),
            ("sqrt", "\\sqrt{▢}"),
            ("greater equal", "\\geq"),
            ("alpha", "\\alpha"),
            ("infinity", "\\infty"),
            ("real numbers", "\\mathbb{R}"),
            ("\\le", "\\leq"),
            ("in", "\\in"),
            ("vector", "\\vec{▢}"),
            ("for all", "\\forall"),
            ("water", "\\ce{H2O}"),
            ("union", "\\cup"),
            ("arrow r", "\\to"),
        ] {
            assert_eq!(best(query), template, "{query}");
        }
        assert_eq!(best("xyzzy"), "");
    }

    #[test]
    fn capital_letters_decide_between_commands() {
        assert_eq!((best("\\delta").as_str(), best("\\Delta").as_str()), ("\\delta", "\\Delta"));
    }

    #[test]
    fn finds_nothing_twice() {
        let mut found: Vec<_> = search("e").iter().map(|found| found.item.template()).collect();
        let count = found.len();
        found.sort_unstable();
        found.dedup();
        assert_eq!(found.len(), count);
    }
}
