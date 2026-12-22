//! The first pass: which `{`, `\left` and `\begin` belongs to which `}`, `\right` and `\end`.
//!
//! Everything after it can rely on these pairs, also in a formula that is broken somewhere.

use super::{
    problem::Problem,
    token::{Token, token},
};
use crate::knowledge::{self, Type};
use std::{collections::HashMap, ops::Range};

#[derive(Debug, Default)]
pub struct Structure {
    /// From where something opens to where its partner starts.
    ends: HashMap<usize, usize>,
}

#[derive(Clone, Debug, PartialEq)]
enum Opener {
    Brace { has_words: bool },
    Left,
    Begin(String),
}

struct Open {
    what: Opener,
    range: Range<usize>,
}

impl Structure {
    /// Where the partner of whatever opens at `start` starts.
    pub fn end(&self, start: usize) -> Option<usize> {
        self.ends.get(&start).copied()
    }

    pub fn of(source: &str, problems: &mut Vec<Problem>) -> Self {
        let mut pass = Pass { source, open: Vec::new(), crossed: Vec::new(), ends: HashMap::new(), problems };
        pass.run();
        Self { ends: pass.ends }
    }
}

struct Pass<'a> {
    source: &'a str,
    open: Vec<Open>,
    /// Closed by force, because something around them was closed first. Their own partner may still come.
    crossed: Vec<Opener>,
    ends: HashMap<usize, usize>,
    problems: &'a mut Vec<Problem>,
}

impl Pass<'_> {
    fn run(&mut self) {
        let mut at = 0;
        let mut before = None;
        while let Some((found, end)) = token(self.source, at) {
            let range = at..end;
            at = end;
            match found {
                Token::Open => {
                    let has_words = self.has_words() || before.is_some_and(takes_words);
                    self.open.push(Open { what: Opener::Brace { has_words }, range });
                }
                Token::Close => self.close(range, |what| matches!(what, Opener::Brace { .. })),
                Token::Command("left") => {
                    self.open.push(Open { what: Opener::Left, range });
                    at = self.skip_curly_bracket(at, "left");
                }
                Token::Command("right") => {
                    self.close(range, |what| *what == Opener::Left);
                    at = self.skip_curly_bracket(at, "right");
                }
                Token::Command("begin") => {
                    if let Some(name) = braced_name(self.source, end) {
                        at = name.end + 1;
                        let what = Opener::Begin(self.source[name].to_owned());
                        self.open.push(Open { what, range: range.start..at });
                    }
                }
                Token::Command("end") => {
                    if let Some(name) = braced_name(self.source, end) {
                        at = name.end + 1;
                        self.close_environment(range.start..at, name);
                    }
                }
                // In words, a percent sign is only a percent sign.
                Token::Comment if self.has_words() => at = range.start + 1,
                _ => {}
            }
            match found {
                Token::Space => {}
                Token::Command(name) => before = Some(name),
                // The second part of \textcolor is not words, but the braces around the first one are gone by then.
                _ => before = None,
            }
        }
        let end = self.source.trim_end().len();
        for open in std::mem::take(&mut self.open) {
            self.unclosed(&open, end, "");
        }
    }

    fn has_words(&self) -> bool {
        matches!(self.open.last(), Some(Open { what: Opener::Brace { has_words: true }, .. }))
    }

    /// `\left{` is a frequent mistake, which would confuse everything after it.
    fn skip_curly_bracket(&mut self, at: usize, name: &str) -> usize {
        match token(self.source, at) {
            Some((Token::Open | Token::Close, end)) => {
                let bracket = &self.source[at..end];
                self.problems.push(
                    Problem::error(at..end, format!("After \\{name}, a curly bracket is written \\{bracket}.")).fix(
                        format!("Write \\{bracket}"),
                        at..end,
                        format!("\\{bracket}"),
                    ),
                );
                end
            }
            _ => at,
        }
    }

    fn close(&mut self, range: Range<usize>, is_partner: impl Fn(&Opener) -> bool) {
        if let Some(index) = self.open.iter().rposition(|open| is_partner(&open.what)) {
            self.close_at(index, &range);
        } else if let Some(index) = self.crossed.iter().rposition(&is_partner) {
            self.crossed.remove(index);
        } else {
            let problem = if &self.source[range.clone()] == "}" {
                Problem::error(range.clone(), "This } closes nothing: there is no { before it.")
                    .fix("Remove }", range, "")
            } else {
                Problem::error(range, "This \\right has no \\left before it.")
            };
            self.problems.push(problem);
        }
    }

    fn close_environment(&mut self, range: Range<usize>, name: Range<usize>) {
        let wanted = &self.source[name.clone()];
        let is_environment = |open: &Open| matches!(open.what, Opener::Begin(_));
        let same = self.open.iter().rposition(|open| open.what == Opener::Begin(wanted.to_owned()));
        let Some(index) = same.or_else(|| self.open.iter().rposition(is_environment)) else {
            let crossed = self.crossed.iter().position(|what| *what == Opener::Begin(wanted.to_owned()));
            match crossed {
                Some(index) => drop(self.crossed.remove(index)),
                None => {
                    self.problems
                        .push(Problem::error(range, format!("There is no \\begin{{{wanted}}} for this \\end.")));
                }
            }
            return;
        };
        if let Opener::Begin(begun) = &self.open[index].what
            && begun != wanted
        {
            self.problems.push(
                Problem::error(
                    range.clone(),
                    format!("\\begin{{{begun}}} has to end with \\end{{{begun}}}, not {wanted}."),
                )
                .fix(format!("Write {begun}"), name, begun.clone()),
            );
        }
        self.close_at(index, &range);
    }

    /// Everything opened after `index` should have been closed before.
    fn close_at(&mut self, index: usize, range: &Range<usize>) {
        for inner in self.open.split_off(index + 1) {
            let before = format!(" before this {}", &self.source[range.clone()]);
            self.unclosed(&inner, range.start, &before);
            self.crossed.push(inner.what);
        }
        if let Some(open) = self.open.pop() {
            self.ends.insert(open.range.start, range.start);
        }
    }

    /// `end` is where the missing partner would go.
    fn unclosed(&mut self, open: &Open, end: usize, before: &str) {
        let end = open.range.end + self.source[open.range.end..end].trim_end().len();
        let range = open.range.clone();
        self.problems.push(match &open.what {
            Opener::Brace { .. } => Problem::error(range, format!("This {{ is not closed{before}. A }} is missing."))
                .fix("Add }", end..end, "}"),
            Opener::Left => {
                let partner = match self.source[open.range.end..].trim_start() {
                    rest if rest.starts_with('(') => ")",
                    rest if rest.starts_with('[') => "]",
                    rest if rest.starts_with("\\{") => "\\}",
                    rest if rest.starts_with("\\lvert") => "\\rvert",
                    rest if rest.starts_with("\\lVert") => "\\rVert",
                    rest if rest.starts_with("\\langle") => "\\rangle",
                    rest if rest.starts_with("\\lfloor") => "\\rfloor",
                    rest if rest.starts_with("\\lceil") => "\\rceil",
                    rest if rest.starts_with('|') => "|",
                    // An invisible bracket.
                    _ => ".",
                };
                let message = format!("This \\left has no \\right{before}. Brackets that grow come in pairs.");
                Problem::error(range, message).fix(
                    format!("Add \\right{partner}"),
                    end..end,
                    format!(" \\right{partner}"),
                )
            }
            Opener::Begin(name) => Problem::error(range, format!("\\end{{{name}}} is missing{before}.")).fix(
                format!("Add \\end{{{name}}}"),
                end..end,
                format!(" \\end{{{name}}}"),
            ),
        });
    }
}

/// Whether what follows the command in braces is plain text.
fn takes_words(name: &str) -> bool {
    knowledge::command(name).and_then(|command| command.required().next()).is_some_and(|part| part.kind == Type::Words)
}

/// The range of `name` in `{name}`, which starts at `at`.
pub fn braced_name(source: &str, at: usize) -> Option<Range<usize>> {
    let rest = source.get(at..)?;
    let inside = rest.trim_start().strip_prefix('{')?;
    let start = source.len() - inside.len();
    let name = &inside[..inside.find('}')?];
    name.chars().all(|c| c.is_ascii_alphanumeric() || c == '*').then_some(start..start + name.len())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn messages(source: &str) -> Vec<String> {
        let mut problems = Vec::new();
        Structure::of(source, &mut problems);
        problems.into_iter().map(|problem| problem.message).collect()
    }

    #[test]
    fn finds_partners() {
        let source = r"\left( {a} \right)";
        let structure = Structure::of(source, &mut Vec::new());
        assert_eq!((structure.end(0), structure.end(7)), (Some(11), Some(9)));
        assert!(messages(r"\begin{cases} \text{100%} & {b} \end{cases}").is_empty());
    }

    #[test]
    fn a_crossing_is_one_problem_and_not_two() {
        assert_eq!(messages(r"\left( {x \right)}"), [r"This { is not closed before this \right. A } is missing."]);
        assert_eq!(messages(r"\frac{\left( a}{b \right)}").len(), 1);
    }

    #[test]
    fn names_what_is_missing() {
        assert_eq!(messages("{a"), ["This { is not closed. A } is missing."]);
        assert_eq!(messages("a}"), ["This } closes nothing: there is no { before it."]);
        assert_eq!(messages(r"\begin{pmatrix} a"), [r"\end{pmatrix} is missing."]);
        assert_eq!(messages(r"\begin{a}x\end{b}"), [r"\begin{a} has to end with \end{a}, not b."]);
        assert_eq!(messages(r"\left{ x \right\}"), [r"After \left, a curly bracket is written \{."]);
    }
}
