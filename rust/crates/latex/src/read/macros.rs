//! Commands a note defines itself, with `\newcommand` and the like.

use super::token::{Token, token};
use std::collections::HashMap;

/// The name of a command or environment, and how many parts it takes.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Macros {
    commands: HashMap<String, usize>,
    environments: Vec<String>,
}

impl Macros {
    /// MathJax remembers a definition for all formulas after it, so one set serves a whole note.
    pub fn learn(&mut self, source: &str) {
        let mut at = 0;
        while let Some((found, end)) = token(source, at) {
            at = end;
            match found {
                Token::Command("newcommand" | "renewcommand") => self.learn_command(&source[end..]),
                Token::Command("DeclareMathOperator" | "let") => self.learn_name(&source[end..], 0),
                Token::Command("DeclarePairedDelimiter" | "DeclarePairedDelimiters") => {
                    self.learn_name(&source[end..], 1)
                }
                Token::Command("DeclarePairedDelimiterX" | "DeclarePairedDelimitersX") => {
                    self.learn_command(&source[end..])
                }
                Token::Command("def") => {
                    let count = source[end..].split('{').next().unwrap_or_default().matches('#').count();
                    self.learn_name(&source[end..], count);
                }
                Token::Command("newenvironment" | "renewenvironment") => {
                    let name = source[end..].trim_start().trim_start_matches('{').split('}').next().unwrap_or_default();
                    self.environments.push(name.to_owned());
                }
                _ => {}
            }
        }
    }

    pub fn command(&self, name: &str) -> Option<usize> {
        self.commands.get(name).copied()
    }

    pub fn has_environment(&self, name: &str) -> bool {
        self.environments.iter().any(|known| known == name)
    }

    /// `{\name}[2]…`
    fn learn_command(&mut self, rest: &str) {
        let after =
            rest.split_once('[').filter(|(name, _)| name.trim().trim_matches(['{', '}', '*']).starts_with('\\'));
        let count = after.filter(|(name, _)| !name.trim().trim_end_matches('}').contains('}'));
        let count = count.and_then(|(_, count)| count.split(']').next()?.trim().parse().ok()).unwrap_or(0);
        self.learn_name(rest, count);
    }

    fn learn_name(&mut self, rest: &str, count: usize) {
        let rest = rest.trim_start_matches([' ', '*', '{']);
        if let Some((Token::Command(name), _)) = token(rest, 0) {
            self.commands.insert(name.to_owned(), count);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn remembers_what_a_note_defines() {
        let mut macros = Macros::default();
        macros.learn(r"\newcommand{\R}{\mathbb{R}} \newcommand{\pair}[2]{(#1, #2)} \def\half#1{\frac{#1}{2}}");
        macros.learn(r"\DeclareMathOperator{\rank}{rank} \newenvironment{steps}{}{}");
        assert_eq!(
            ["R", "pair", "half", "rank", "x"].map(|name| macros.command(name)),
            [Some(0), Some(2), Some(1), Some(0), None]
        );
        assert!(macros.has_environment("steps"));
    }
}
