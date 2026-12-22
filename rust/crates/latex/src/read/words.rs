//! Words among formulas, as in `\text{for all $x$}`.

use super::{Problem, Reader, formula::Context, token::Token};
use crate::knowledge::command;
use std::ops::Range;

/// Signs that may follow a backslash among words.
const SIGNS: &str = " \n,;:!>\"'`^~=.{}%$&#_\\()";

impl<'a> Reader<'a> {
    pub fn words(&mut self, range: Range<usize>, context: Context<'a>) {
        let mut at = range.start;
        while let Some((found, span)) = self.next(at, range.end) {
            at = span.end;
            match found {
                Token::Open => {
                    let end = self.structure.end(span.start).unwrap_or(range.end).min(range.end);
                    self.words(span.end..end, context.deeper());
                    at = (end + 1).min(range.end);
                }
                Token::Dollar => at = self.formula_in_words(span, range.end, context),
                // Among words, a percent sign is only a percent sign.
                Token::Comment => at = span.start + 1,
                Token::Hash => self.escape(span, "# is reserved for definitions."),
                Token::Column => self.escape(span, "& separates the cells of a table."),
                Token::Lower => self.escape(span, "_ makes an index, which only works in formulas."),
                Token::Raise => {
                    let message =
                        "^ makes an exponent, which only works in formulas. Put the formula between dollar signs.";
                    self.problems.push(Problem::error(span, message));
                }
                Token::Command(name) => at = self.command_in_words(name, span, range.end, context),
                _ => {}
            }
        }
    }

    /// `$…$` inside `\text`.
    fn formula_in_words(&mut self, open: Range<usize>, end: usize, context: Context<'a>) -> usize {
        let mut at = open.end;
        while let Some((found, span)) = self.next(at, end) {
            at = match found {
                Token::Dollar => {
                    let inner = open.end..span.start;
                    self.place(inner.clone(), crate::knowledge::Type::Formula, false);
                    self.formula(inner, Context { depth: context.depth + 1, ..Context::default() });
                    return span.end;
                }
                Token::Open => self.structure.end(span.start).map_or(span.end, |end| end + 1),
                _ => span.end,
            };
        }
        self.problems.push(
            Problem::error(open.clone(), "This $ starts a formula that does not end. A second $ is missing.").fix(
                "Add $",
                end..end,
                "$",
            ),
        );
        end
    }

    pub fn command_in_words(&mut self, name: &str, span: Range<usize>, end: usize, context: Context<'a>) -> usize {
        let is_sign = !name.starts_with(|c: char| c.is_ascii_alphabetic());
        if is_sign {
            if name.is_empty() {
                self.problems.push(Problem::error(span.clone(), "Here is a \\ without the name of a symbol."));
            } else if !SIGNS.contains(name) {
                self.problems.push(Problem::error(span.clone(), format!("\\{name} means nothing among words.")));
            }
            return span.end;
        }
        let Some(known) = command(name).filter(|_| self.macros.command(name).is_none()) else {
            return self.command(name, span, end, &mut Default::default(), context);
        };
        if !known.in_words {
            let whole = self.source[span.clone()].to_owned();
            let problem = Problem::error(
                span.clone(),
                format!("{whole} is for formulas. Among words it needs dollar signs: ${whole}$."),
            );
            let is_symbol = known.required().next().is_none();
            self.problems.push(if is_symbol {
                problem.fix("Add $ $", span.clone(), format!("${whole}$"))
            } else {
                problem
            });
            return span.end;
        }
        self.parts(name, &known.parts, span.clone(), span.end, end, context.deeper())
    }
}
