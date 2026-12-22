//! What starts with a backslash.

use super::{
    Problem, Reader,
    formula::{Base, Context},
    similar::command_like,
    token::{Token, token},
};
use crate::knowledge::{Environment, SPECIAL, Where, command};
use std::ops::Range;

/// Signs that mean something behind a backslash, in formulas.
const SIGNS: &str = " \n!#$%&,:;>_{|}";

impl<'a> Reader<'a> {
    /// Returns where the command ends, with all its parts.
    pub fn command(
        &mut self,
        name: &str,
        span: Range<usize>,
        end: usize,
        base: &mut Base,
        context: Context<'a>,
    ) -> usize {
        let is_operator = std::mem::take(base).is_operator;
        match name {
            "" => {
                self.problems.push(Problem::error(span.clone(), "Here is a \\ without the name of a symbol."));
                span.end
            }
            "left" => self.brackets(span, end, context),
            "right" => self.skip_bracket(span.end, end),
            "middle" => {
                if !context.in_brackets {
                    self.problems.push(Problem::error(span.clone(), "\\middle only works between \\left and \\right."));
                }
                self.bracket_after(name, &span, end, false)
            }
            "begin" => self.environment(span, end, context),
            // Its partner has been looked for already.
            "end" => super::structure::braced_name(self.source, span.end).map_or(span.end, |name| name.end + 1),
            "\\" | "newline" => {
                self.problems.push(Problem::hint(
                    span.clone(),
                    "A new line only works in a table, or in aligned and gathered. Here it does nothing.",
                ));
                span.end
            }
            "limits" | "nolimits" => {
                if !is_operator {
                    let message = format!("\\{name} only works right after an operator such as \\sum or \\int.");
                    self.problems.push(Problem::error(span.clone(), message));
                }
                base.is_operator = true;
                span.end
            }
            "newcommand"
            | "renewcommand"
            | "newenvironment"
            | "renewenvironment"
            | "def"
            | "DeclareMathOperator"
            | "DeclarePairedDelimiter"
            | "DeclarePairedDelimiters"
            | "DeclarePairedDelimiterX"
            | "DeclarePairedDelimitersX" => self.definition(span.end, end),
            _ if self.macros.command(name).is_some() => self.own_command(name, span, end, context),
            _ if SPECIAL.contains(&name) => {
                self.is_judged = false;
                span.end
            }
            _ if !name.starts_with(|c: char| c.is_ascii_alphabetic()) => {
                if !SIGNS.contains(name) {
                    self.problems.push(Problem::error(span.clone(), format!("\\{name} means nothing in a formula.")));
                }
                span.end
            }
            _ => self.known_command(name, span, end, base, context),
        }
    }

    fn known_command(
        &mut self,
        name: &str,
        span: Range<usize>,
        end: usize,
        base: &mut Base,
        context: Context<'a>,
    ) -> usize {
        let Some(known) = command(name) else {
            self.unknown(name, &span);
            return span.end;
        };
        base.is_operator = known.is_operator;
        base.has_limits = known.is_operator && !name.contains("int");
        let place = match known.place {
            Where::Table if !context.in_table => Some("a table, such as a matrix or array"),
            Where::Aligned if !Environment::is_aligned(context.environment) => Some("\\begin{align} or aligned"),
            Where::Proof if context.environment != "prooftree" => Some("\\begin{prooftree}"),
            Where::Multline if !context.environment.starts_with("multline") => Some("\\begin{multline}"),
            _ => None,
        };
        if let Some(place) = place {
            self.problems.push(Problem::error(span.clone(), format!("\\{name} only works inside {place}.")));
        }
        if let "tag" | "label" = name {
            self.label(name, &span, context);
        }
        let mut at = span.end;
        if let Some((Token::Char('*'), star)) = self.next(at, end)
            && matches!(name, "operatorname" | "tag" | "hspace" | "Aboxed")
        {
            at = star.end;
        }
        // Letters in these are names and not a product.
        let is_name = name.starts_with("math") && name != "mathstrut" || name == "operatorname";
        let context = Context { is_upright: context.is_upright || is_name, ..context };
        self.parts(name, &known.parts, span, at, end, context)
    }

    /// `\tag` and `\label`, of which every line can have one.
    fn label(&mut self, name: &str, span: &Range<usize>, context: Context<'a>) {
        let count = &mut self.labels[usize::from(name == "label")];
        *count += 1;
        if *count == 2 {
            self.problems.push(Problem::error(span.clone(), format!("There is a \\{name} already. One is allowed.")));
        }
        if name == "tag" && !Environment::has_tags(context.environment) {
            let message = format!("\\tag does not work in {0}. It belongs behind \\end{{{0}}}.", context.environment);
            self.problems.push(Problem::error(span.clone(), message));
        }
    }

    pub fn unknown(&mut self, name: &str, span: &Range<usize>) {
        let problem = match command_like(name) {
            Some(meant) => {
                let rest = &self.source[span.end..];
                let needs_space = meant.ends_with(|c: char| c.is_ascii_alphabetic())
                    && rest.starts_with(|c: char| c.is_ascii_alphabetic());
                let text = if needs_space { format!("{meant} ") } else { meant.clone() };
                Problem::error(span.clone(), format!("There is no \\{name}. Did you mean {meant}?")).fix(
                    format!("Write {meant}"),
                    span.clone(),
                    text,
                )
            }
            None => Problem::error(span.clone(), format!("There is no \\{name}.")),
        };
        self.problems.push(problem);
    }

    /// One the note defines itself.
    fn own_command(&mut self, name: &str, span: Range<usize>, end: usize, context: Context<'a>) -> usize {
        let count = self.macros.command(name).unwrap_or(0);
        let mut at = span.end;
        for given in 0..count {
            at = match self.next_solid(at, end) {
                Some((Token::Open, open)) => {
                    let close = self.structure.end(open.start).unwrap_or(end).min(end);
                    self.formula(open.end..close, context.deeper());
                    (close + 1).min(end)
                }
                Some((Token::Char(_) | Token::Command(_), found)) => found.end,
                _ => {
                    let labels: Vec<String> = (1..=count).map(|number| format!("part {number}")).collect();
                    self.missing(name, &span, at, &labels, given);
                    break;
                }
            };
        }
        at
    }

    /// Steps over the name, the number of parts and the meaning.
    fn definition(&mut self, mut at: usize, end: usize) -> usize {
        while let Some((found, span)) = self.next_solid(at, end) {
            at = match found {
                Token::Open => (self.structure.end(span.start).unwrap_or(end) + 1).min(end),
                Token::Char('[') => self.source[at..end].find(']').map_or(end, |close| at + close + 1),
                Token::Command(_) | Token::Hash | Token::Char('*' | '1'..='9') => span.end,
                _ => break,
            };
        }
        at
    }

    /// `\left( … \right)`
    fn brackets(&mut self, span: Range<usize>, end: usize, context: Context<'a>) -> usize {
        let start = self.bracket_after("left", &span, end, false);
        let close = self.structure.end(span.start).filter(|&close| close < end);
        let inner = start..close.unwrap_or(end).max(start);
        self.place(inner.clone(), crate::knowledge::Type::Formula, false);
        self.formula(inner, Context { in_brackets: true, ..context.deeper() });
        let after = match close {
            Some(close) => {
                let right = close..close + "\\right".len();
                self.bracket_after("right", &right, end, false)
            }
            None => end,
        };
        self.remember(span.start..after, context);
        after
    }

    /// Checks the bracket behind a command such as `\left` or `\big`.
    pub fn bracket_after(&mut self, name: &str, span: &Range<usize>, end: usize, in_braces: bool) -> usize {
        let found = self.next_solid(span.end, end);
        match found {
            Some((Token::Char('(' | ')' | '[' | ']' | '|' | '/' | '<' | '>' | '.'), bracket)) => bracket.end,
            Some((Token::Char('⟨' | '⟩' | '⌈' | '⌉' | '⌊' | '⌋' | '‖' | '↑' | '↓'), bracket)) => {
                bracket.end
            }
            Some((Token::Command(sign), bracket)) if "{}|".contains(sign) && !sign.is_empty() => bracket.end,
            Some((Token::Command(known), bracket)) if command(known).is_some_and(|known| known.is_bracket) => {
                bracket.end
            }
            // Reported with a better explanation when the pairs were made.
            Some((Token::Open | Token::Close, bracket)) if !in_braces && matches!(name, "left" | "right") => {
                bracket.end
            }
            Some((Token::Open, open)) if in_braces => {
                let close = self.structure.end(open.start).unwrap_or(end).min(end);
                // `\genfrac{}{}` stands for a fraction without brackets.
                if name != "genfrac" || !self.is_blank(&(open.end..close)) {
                    self.bracket_after(name, &(span.start..open.end), close, false);
                }
                (close + 1).min(end)
            }
            _ => {
                let mut problem = Problem::error(
                    span.clone(),
                    format!("\\{name} needs a bracket right after it, or a dot for none."),
                );
                if matches!(name, "left" | "right" | "middle") {
                    problem = problem.fix("Add a dot", span.end..span.end, ".");
                }
                self.problems.push(problem);
                span.end
            }
        }
    }

    fn skip_bracket(&self, at: usize, end: usize) -> usize {
        self.next_solid(at, end).map_or(end, |(_, bracket)| bracket.end)
    }

    /// Notes the outermost commands, which is where Tab leads out of.
    pub fn remember(&mut self, range: Range<usize>, context: Context<'a>) {
        if context.depth == 0 {
            self.commands.push(range);
        }
    }
}

/// The command that `text` ends with, if it does.
pub fn ends_with_command(text: &str) -> bool {
    let name = text.len() - text.trim_end_matches(|c: char| c.is_ascii_alphabetic()).len();
    let before = &text[..text.len() - name];
    let slashes = before.len() - before.trim_end_matches('\\').len();
    name > 0 && slashes % 2 == 1 && token(text, before.len() - 1).is_some()
}
