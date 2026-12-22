//! Names that formulas have in a note, with `\label`, and formulas that mention them.

use super::{
    Problem,
    token::{Token, token},
};
use std::{collections::HashSet, ops::Range};

/// Collects names from all formulas of a note.
#[derive(Default)]
pub struct Labels<'a> {
    given: Vec<(&'a str, Range<usize>)>,
    mentioned: Vec<(&'a str, Range<usize>)>,
}

impl<'a> Labels<'a> {
    /// `start` is where the formula begins in its note.
    pub fn collect(&mut self, source: &'a str, start: usize) {
        let mut at = 0;
        while let Some((found, end)) = token(source, at) {
            let command = std::mem::replace(&mut at, end);
            let list = match found {
                Token::Command("label") => &mut self.given,
                Token::Command("ref" | "eqref") => &mut self.mentioned,
                _ => continue,
            };
            let name = source[end..].strip_prefix('{').and_then(|rest| rest.split_once('}'));
            if let Some((name, _)) = name.filter(|(name, _)| !name.trim().is_empty()) {
                list.push((name, start + command..start + end + name.len() + 2));
            }
        }
    }

    pub fn problems(self) -> Vec<Problem> {
        let mut known = HashSet::new();
        let twice = self.given.into_iter().filter(|(name, _)| !known.insert(*name)).map(|(name, range)| {
            Problem::error(
                range,
                format!("The label {name} already belongs to a formula further up. Choose another name."),
            )
        });
        let mut problems: Vec<Problem> = twice.collect();
        let unknown = self.mentioned.into_iter().filter(|(name, _)| !known.contains(name));
        problems.extend(unknown.map(|(name, range)| {
            Problem::hint(
                range,
                format!("No formula in this note has the label {name}. Give it one with \\label{{{name}}}."),
            )
        }));
        problems
    }
}

#[cfg(test)]
mod tests {
    use crate::check_note;

    #[test]
    fn every_label_belongs_to_one_formula() {
        let messages = |note: &str| check_note(note).into_iter().map(|problem| problem.message).collect::<Vec<_>>();
        assert!(messages("See $\\eqref{a}$.\n\n$$x \\label{a}$$\n\n$$y \\label{b}$$").is_empty());
        let note = "$$x \\label{a}$$\n\n$$y \\label{a}$$ $\\ref{b}$";
        assert_eq!(
            messages(note),
            [
                "The label a already belongs to a formula further up. Choose another name.",
                "No formula in this note has the label b. Give it one with \\label{b}."
            ]
        );
        assert_eq!(&note[check_note(note)[0].range.clone()], "\\label{a}");
    }
}
