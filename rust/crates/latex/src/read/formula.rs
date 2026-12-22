//! A run of letters, symbols, exponents and commands.

use super::{
    Problem, Reader,
    places::Place,
    token::{Token, token, tokens},
};
use crate::knowledge::{Type, command};
use std::ops::Range;

/// Where a formula stands, which decides what may occur in it.
#[derive(Clone, Copy, Debug, Default)]
pub(super) struct Context<'a> {
    /// The name of the innermost one, or nothing.
    pub environment: &'a str,
    /// Somewhere inside a table. `&` and `\\` between its cells never get here.
    pub in_table: bool,
    /// Between `\left` and `\right`.
    pub in_brackets: bool,
    /// Letters form words here, as in `\mathrm{max}`.
    pub is_upright: bool,
    pub depth: usize,
}

/// Deeper formulas are not read, so that no text can exhaust the memory for nested calls.
const MAX_DEPTH: usize = 50;

/// What an exponent or index would be attached to.
#[derive(Clone, Copy, Debug, Default)]
pub(super) struct Base {
    pub is_operator: bool,
    /// What would be its exponent goes above it.
    pub has_limits: bool,
    is_raised: bool,
    is_lowered: bool,
}

/// They divide the group in which they stand into a top and a bottom.
const DIVIDERS: [&str; 5] = ["over", "atop", "choose", "brace", "brack"];

/// Signs people type because they know them from elsewhere.
const TYPED: [(&str, &str, &str); 6] = [
    ("<=>", "\\iff", "if and only if"),
    ("<=", "\\leq", "less than or equal"),
    (">=", "\\geq", "greater than or equal"),
    ("!=", "\\neq", "not equal"),
    ("->", "\\to", "an arrow"),
    ("=>", "\\Rightarrow", "a double arrow"),
];

impl Context<'_> {
    pub fn deeper(self) -> Self {
        Self { depth: self.depth + 1, ..self }
    }
}

impl<'a> Reader<'a> {
    pub fn formula(&mut self, range: Range<usize>, context: Context<'a>) {
        if context.depth > MAX_DEPTH {
            self.is_judged = false;
            return;
        }
        let mut base = Base::default();
        let mut divided = false;
        let mut at = range.start;
        while let Some((found, span)) = self.next(at, range.end) {
            at = span.end;
            match found {
                Token::Space | Token::Close => continue,
                Token::Comment => self.comment(span),
                Token::Open => {
                    let end = self.structure.end(span.start).unwrap_or(range.end).min(range.end);
                    self.formula(span.end..end, context.deeper());
                    at = (end + 1).min(range.end);
                    base = Base::default();
                }
                Token::Raise | Token::Lower => at = self.script(found, span, range.end, &mut base, context),
                // `\sum^{n}'` is fine, because the exponent of a sum is a limit.
                Token::Prime if base.is_raised && !base.has_limits => self.problems.push(Problem::error(
                    span,
                    "A dash after an exponent does not work. Write the dash first: x'^{2}.",
                )),
                Token::Prime => {}
                Token::Column => self.lonely_column(span, context),
                Token::Hash => self.escape(span, "# is reserved for definitions."),
                Token::Dollar => {
                    self.problems.push(Problem::hint(
                        span,
                        "A $ inside a formula is shown as a dollar sign, or ends the formula.",
                    ));
                }
                Token::Char(char) => {
                    at = self.char(char, span, range.end, context);
                    base = Base::default();
                }
                Token::Command(name) if DIVIDERS.contains(&name) => {
                    if divided {
                        let message = "There are two of these in one group. Use { } to show what belongs together.";
                        self.problems.push(Problem::error(span, message));
                    }
                    divided = true;
                    base = Base::default();
                }
                Token::Command(name) => at = self.command(name, span, range.end, &mut base, context),
            }
        }
    }

    /// The token at `at`, unless the text to look at ends there.
    pub fn next(&self, at: usize, end: usize) -> Option<(Token<'a>, Range<usize>)> {
        if at >= end {
            return None;
        }
        token(self.source, at).map(|(token, after)| (token, at..after.min(end)))
    }

    /// The same, but spaces do not count.
    pub fn next_solid(&self, at: usize, end: usize) -> Option<(Token<'a>, Range<usize>)> {
        match self.next(at, end)? {
            (Token::Space | Token::Comment, span) => self.next_solid(span.end, end),
            found => Some(found),
        }
    }

    /// `x^2`, `x_{max}`. Returns where it ends.
    fn script(&mut self, mark: Token, span: Range<usize>, end: usize, base: &mut Base, context: Context<'a>) -> usize {
        let is_raised = mark == Token::Raise;
        let (sign, name, taken) =
            if is_raised { ("^", "exponent", &mut base.is_raised) } else { ("_", "index", &mut base.is_lowered) };
        if std::mem::replace(taken, true) {
            let message =
                format!("Two {name}es follow each other. Show with {{ }} what belongs together: a{sign}{{b{sign}c}}.");
            self.problems.push(Problem::error(span.clone(), message.replace("exponentes", "exponents")));
        }
        let Some((found, inner)) = self.next_solid(span.end, end) else {
            return self.nothing_follows(span, sign, name);
        };
        match found {
            Token::Open => {
                let close = self.structure.end(inner.start).unwrap_or(end).min(end);
                let content = inner.end..close;
                self.place(content.clone(), Type::Formula, false);
                if self.is_blank(&content) {
                    self.problems
                        .push(Problem::gap(inner.start..(close + 1).min(end), format!("The {name} is still empty.")));
                }
                self.formula(content, context.deeper());
                (close + 1).min(end)
            }
            Token::Char(first) => {
                let after = self.source[inner.end..end].chars().take_while(char::is_ascii_digit).count();
                if first.is_ascii_digit() && after > 0 {
                    let number = inner.start..inner.end + after;
                    let digits = self.source[number.clone()].to_owned();
                    let message =
                        format!("Only the {first} is in the {name}. Write {sign}{{{digits}}} for the whole number.");
                    self.problems.push(Problem::hint(span.start..number.end, message).fix(
                        format!("Write {sign}{{{digits}}}"),
                        number.clone(),
                        format!("{{{digits}}}"),
                    ));
                    return number.end;
                }
                inner.end
            }
            Token::Command(name) if !matches!(name, "\\" | "middle" | "right" | "end") && !DIVIDERS.contains(&name) => {
                let is_whole = name != "begin" && command(name).is_none_or(|known| !known.needs_braces);
                if is_whole {
                    self.command(name, inner, end, &mut Base::default(), context.deeper())
                } else {
                    self.put_in_braces(name, inner, end, sign, context)
                }
            }
            _ => self.nothing_follows(span, sign, name),
        }
    }

    pub fn nothing_follows(&mut self, span: Range<usize>, sign: &str, name: &str) -> usize {
        let end = span.end;
        self.problems.push(Problem::error(span, format!("There is no {name} after {sign}.")).fix(
            "Add a box",
            end..end,
            "{}",
        ));
        end
    }

    fn char(&mut self, char: char, span: Range<usize>, end: usize, context: Context<'a>) -> usize {
        let rest = &self.source[span.start..end];
        if cannot_be_drawn(char) {
            self.problems.push(
                Problem::error(span.clone(), format!("{char} cannot be shown in a formula, only among words.")).fix(
                    format!("Write \\text{{{char}}}"),
                    span.clone(),
                    format!("\\text{{{char}}}"),
                ),
            );
            return span.end;
        }
        if char.is_ascii_alphabetic() && !context.is_upright {
            let length = rest.len() - rest.trim_start_matches(|c: char| c.is_ascii_alphabetic()).len();
            let word = &rest[..length];
            let is_function = word.len() > 1 && command(word).is_some_and(|command| command.symbol.is_none());
            if is_function && FUNCTIONS.contains(&word) {
                let range = span.start..span.start + length;
                let message = format!("{word} is read as {} here. The function is \\{word}.", spelled(word));
                self.problems.push(Problem::hint(range.clone(), message).fix(
                    format!("Write \\{word}"),
                    range,
                    format!("\\{word}"),
                ));
            }
            // The last letter can have an exponent. The others need no second look.
            return span.start + length;
        }
        let typed = TYPED.iter().find(|(sign, ..)| rest.starts_with(sign));
        if let Some((sign, latex, name)) = typed
            // `n!=n(n-1)!` is a factorial.
            && (*sign != "!=" || self.source[..span.start].ends_with(' '))
        {
            let range = span.start..span.start + sign.len();
            let after = if self.source[range.end..].starts_with(|c: char| c.is_ascii_alphabetic()) { " " } else { "" };
            self.problems.push(
                Problem::hint(range.clone(), format!("{sign} is shown as separate signs. For {name}, write {latex}."))
                    .fix(format!("Write {latex}"), range.clone(), format!("{latex}{after}")),
            );
            return range.end;
        }
        span.end
    }

    fn lonely_column(&mut self, span: Range<usize>, context: Context<'a>) {
        let message = if context.in_brackets && context.in_table {
            "This & is between \\left and \\right. Each cell of a table needs its own pair of brackets."
        } else if context.in_table {
            "This & is inside { }, so it cannot separate two cells of the table."
        } else {
            "& separates the cells of a table and only works in one, such as a matrix. For the sign itself, write \\&."
        };
        let problem = Problem::error(span.clone(), message);
        self.problems.push(if context.in_table { problem } else { problem.fix("Write \\&", span, "\\&") });
    }

    pub fn escape(&mut self, span: Range<usize>, why: &str) {
        let sign = self.source[span.clone()].to_owned();
        let message = format!("{why} For the sign itself, write \\{sign}.");
        self.problems.push(Problem::error(span.clone(), message).fix(
            format!("Write \\{sign}"),
            span,
            format!("\\{sign}"),
        ));
    }

    fn comment(&mut self, span: Range<usize>) {
        // At the end of a line it is a habit of those who know LaTeX, and leaves nothing out.
        let is_line_end = span.len() == 1 && self.source[span.end..].starts_with('\n');
        if !is_line_end || self.source[..span.start].ends_with(|c: char| c.is_ascii_digit()) {
            let sign = span.start..span.start + 1;
            let message = "% and everything after it are left out. For a percent sign, write \\%.";
            self.problems.push(Problem::hint(span, message).fix("Write \\%", sign, "\\%"));
        }
    }

    pub fn is_blank(&self, range: &Range<usize>) -> bool {
        tokens(self.source, range.clone()).all(|(token, _)| token == Token::Space)
    }

    pub fn place(&mut self, range: Range<usize>, kind: Type, is_cell: bool) {
        let is_blank = self.is_blank(&range);
        self.places.push(Place { range, kind, is_cell, is_blank });
    }
}

/// MathJax has no shapes for these and gives up on the whole formula. Among words, they come
/// from the font of the page.
fn cannot_be_drawn(char: char) -> bool {
    matches!(char,
        '\u{250}'..='\u{2af}' | '\u{1a21}'..='\u{1aaf}' | '\u{20a0}'..='\u{20ff}' | '\u{2400}'..='\u{245f}'
        | '\u{2de1}'..='\u{2dff}' | '\u{2fe0}'..='\u{2fef}' | '\u{a4a0}'..='\u{a4cf}' | '\u{e000}'..='\u{f8ff}'
        | '\u{1d260}'..='\u{1d35f}' | '\u{1d380}'..='\u{1deff}' | '\u{1fa00}'..='\u{1ffff}')
}

/// `s·i·n`
fn spelled(word: &str) -> String {
    word.chars().map(String::from).collect::<Vec<_>>().join("·")
}

const FUNCTIONS: [&str; 27] = [
    "sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh", "coth", "arcsin", "arccos", "arctan", "ln",
    "log", "exp", "lim", "max", "min", "sup", "inf", "det", "dim", "ker", "gcd", "limsup", "liminf",
];
