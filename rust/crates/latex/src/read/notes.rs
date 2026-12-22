//! Everything about the formulas of a whole Markdown note.

use super::{Macros, Problem, finder::Finder, labels::Labels, read};
use std::ops::Range;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Formula {
    /// With the dollar signs.
    pub range: Range<usize>,
    pub content: Range<usize>,
    pub is_display: bool,
    pub is_closed: bool,
}

/// All formulas, also those still being written.
pub fn formulas(note: &str) -> Vec<Formula> {
    Finder::run(note, None).formulas
}

/// The same while someone is writing at `cursor`, where `$a + $` is about to become a formula.
pub fn formulas_around(note: &str, cursor: usize) -> Vec<Formula> {
    Finder::run(note, Some(cursor)).formulas
}

/// The formula around `position`, which can also be right behind the first or before the last sign.
pub fn formula_at(note: &str, position: usize) -> Option<Formula> {
    let mut found = formulas_around(note, position).into_iter();
    found.find(|formula| formula.content.start <= position && position <= formula.content.end)
}

/// Everything that is wrong with the formulas of a note, in the order of the text.
pub fn check_note(note: &str) -> Vec<Problem> {
    let Finder { formulas, mut problems, .. } = Finder::run(note, None);
    let mut macros = Macros::default();
    let mut labels = Labels::default();
    for formula in &formulas {
        let source = &note[formula.content.clone()];
        macros.learn(source);
        labels.collect(source, formula.content.start);
        let found = read(source, &macros).problems.into_iter();
        problems.extend(found.map(|problem| problem.shifted(formula.content.start)));
    }
    problems.extend(labels.problems());
    problems.sort_by_key(|problem| problem.range.start);
    problems
}

#[cfg(test)]
mod tests {
    use super::*;

    fn contents(note: &str) -> Vec<&str> {
        formulas(note).into_iter().map(|formula| &note[formula.content]).collect()
    }

    fn messages(note: &str) -> Vec<String> {
        check_note(note).into_iter().map(|problem| problem.message).collect()
    }

    #[test]
    fn finds_formulas_and_leaves_the_rest_alone() {
        assert_eq!(contents("a $x$ and $$y$$, `$c$`, \\$d$ and $5 or $6."), ["x", "y"]);
        assert_eq!(contents("```\n$x$\n```\n\n$$\na\nb\n$$"), ["\na\nb\n"]);
        assert_eq!(contents("```math\nx^2\n```"), ["x^2\n"]);
        assert_eq!(contents("---\ntitle: $x$\n---\n- $a$\n- $b$\n"), ["a", "b"]);
        assert!(messages("It costs $5 or 6$, not 7$.").is_empty());
    }

    #[test]
    fn finds_the_formula_at_the_cursor() {
        let at = |note: &str, position| formula_at(note, position).map(|formula| note[formula.content].to_owned());
        assert_eq!(at("a $x$ b", 3).as_deref(), Some("x"));
        assert_eq!(at("a $x$ b", 4).as_deref(), Some("x"));
        assert_eq!(at("a $x$ b", 5), None);
        assert_eq!(at("a $x + $", 7).as_deref(), Some("x + "));
        assert_eq!(at("a $$ b", 3).as_deref(), Some(""));
        assert_eq!(at("a $\\al", 6).as_deref(), Some("\\al"), "one that is still being written");
    }

    #[test]
    fn reports_what_keeps_a_formula_from_being_one() {
        for (note, message) in [
            (r"so $\alpha", "This $ starts a formula that does not end. A second $ is missing."),
            (r"so $ \alpha $.", "Spaces right inside the $ signs keep this from being a formula."),
            ("$$\nx\n\ny\n$$", "An empty line ends this formula too early. Remove the empty line."),
            ("$$\nx", "This $$ starts a formula that does not end. A second $$ is missing."),
        ] {
            assert_eq!(messages(note)[0], message, "{note}");
        }
        assert!(messages("$$\na\n- b\n$$")[0].starts_with("A line of this formula starts with -"));
    }

    #[test]
    fn places_are_those_of_the_note() {
        let note = "ü $a$ $\\farc{a}{b}$";
        assert_eq!(&note[check_note(note)[0].range.clone()], "\\farc");
        assert!(messages("$\\newcommand{\\R}{\\mathbb{R}}$ and $x \\in \\R$").is_empty());
    }
}
