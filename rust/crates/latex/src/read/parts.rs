//! Finds the parts of a command, and says which are missing.

use super::{Problem, Reader, content::length, formula::Context, token::Token};
use crate::knowledge::{Part, Type, command};
use std::ops::Range;

/// The command whose parts are read.
pub struct Owner<'a> {
    pub name: &'a str,
    pub span: Range<usize>,
    /// Whether it has only one part, which then needs no name.
    pub is_single: bool,
}

impl<'a> Reader<'a> {
    /// Reads `parts` from `at` on. Returns where the last one ends.
    pub fn parts(
        &mut self,
        name: &str,
        parts: &'static [Part],
        span: Range<usize>,
        mut at: usize,
        end: usize,
        context: Context<'a>,
    ) -> usize {
        let required: Vec<&Part> = parts.iter().filter(|part| !part.is_optional).collect();
        let owner = Owner { name, span: span.clone(), is_single: required.len() == 1 };
        let mut given = 0;
        for part in parts {
            if part.is_optional {
                at = self.optional_part(&owner, part, at, end, context);
            } else if let Some(after) = self.required_part(&owner, part, at, end, context) {
                at = after;
                given += 1;
            } else {
                let labels: Vec<String> = required.iter().map(|part| part.label()).collect();
                self.missing(name, &span, at, &labels, given);
                break;
            }
        }
        if !parts.is_empty() {
            self.remember(span.start..at, context);
        }
        at
    }

    /// `[…]`, if it is there.
    fn optional_part(&mut self, owner: &Owner, part: &Part, at: usize, end: usize, context: Context<'a>) -> usize {
        let Some((Token::Char('['), open)) = self.next_solid(at, end) else { return at };
        let Some(close) = self.square_end(open.end, end) else {
            self.problems.push(Problem::error(
                open.clone(),
                format!("This [ belongs to \\{} and is not closed. A ] is missing.", owner.name),
            ));
            return end;
        };
        self.content(owner, part, open.end..close, context);
        close + 1
    }

    /// The next `]` that is not inside braces.
    pub fn square_end(&self, mut at: usize, end: usize) -> Option<usize> {
        while let Some((found, span)) = self.next(at, end) {
            at = match found {
                Token::Char(']') => return Some(span.start),
                Token::Open => self.structure.end(span.start)? + 1,
                _ => span.end,
            };
        }
        None
    }

    /// `None` if there is nothing where the part should be.
    fn required_part(
        &mut self,
        owner: &Owner,
        part: &Part,
        at: usize,
        end: usize,
        context: Context<'a>,
    ) -> Option<usize> {
        match part.kind {
            Type::Bracket => return Some(self.bracket_after(owner.name, &(owner.span.start..at), end, true)),
            Type::Length => {
                if let Some(length) = self.bare_length(at, end) {
                    return Some(length);
                }
            }
            _ => {}
        }
        let (found, span) = self.next_solid(at, end)?;
        match found {
            Token::Open => {
                let close = self.structure.end(span.start).unwrap_or(end).min(end);
                self.content(owner, part, span.end..close, context);
                Some((close + 1).min(end))
            }
            // Lines always need braces.
            _ if part.kind == Type::Lines => None,
            Token::Char(first) => {
                if part.kind == Type::Formula && owner.is_single {
                    self.whole_number(owner.name, first, &span, end);
                }
                if !matches!(part.kind, Type::Formula | Type::Words | Type::Raw | Type::Color) {
                    self.content(owner, part, span.clone(), context);
                }
                Some(span.end)
            }
            Token::Command(inner) if inner != "\\" => Some(self.bare_command(owner, part, inner, span, end, context)),
            _ => None,
        }
    }

    /// `\hat\alpha` is fine. `\hat\sqrt{2}` is not, as the hat would only get the root sign.
    fn bare_command(
        &mut self,
        owner: &Owner,
        part: &Part,
        inner: &str,
        span: Range<usize>,
        end: usize,
        context: Context<'a>,
    ) -> usize {
        let needs_parts = matches!(inner, "left" | "begin" | "middle" | "right" | "end")
            || command(inner).is_some_and(|known| known.required().next().is_some())
            || self.macros.command(inner).is_some_and(|count| count > 0);
        // The one combination MathJax puts together itself.
        let is_excepted = owner.name == "sqrt" && inner == "frac";
        match part.kind {
            Type::Formula if needs_parts && !is_excepted => {
                self.put_in_braces(inner, span, end, &format!("\\{}", owner.name), context)
            }
            Type::Formula => self.command(inner, span, end, &mut Default::default(), context.deeper()),
            Type::Words => self.command_in_words(inner, span, end, context.deeper()),
            Type::Length | Type::Number => {
                self.content(owner, part, span.clone(), context);
                span.end
            }
            _ => span.end,
        }
    }

    /// Reports a command that has to be in braces to belong to `owner` with all its parts.
    pub fn put_in_braces(
        &mut self,
        name: &str,
        span: Range<usize>,
        end: usize,
        owner: &str,
        context: Context<'a>,
    ) -> usize {
        let before = self.problems.len();
        let after = self.command(name, span.clone(), end, &mut Default::default(), context.deeper());
        // One complaint about this place is enough.
        self.problems.truncate(before);
        let whole = span.start..after;
        let text = format!("{{{}}}", &self.source[whole.clone()]);
        let message = format!("Put {{ }} around this, so that all of it belongs to {owner}.");
        self.problems.push(Problem::error(whole.clone(), message).fix("Add { }", whole, text));
        after
    }

    fn whole_number(&mut self, name: &str, first: char, span: &Range<usize>, end: usize) {
        let digits = self.source[span.start..end].chars().take_while(char::is_ascii_digit).count();
        if digits > 1 {
            let number = span.start..span.start + digits;
            let text = format!("{{{}}}", &self.source[number.clone()]);
            self.problems.push(
                Problem::hint(
                    number.clone(),
                    format!("Only the {first} belongs to \\{name}. For all of it, write {text}."),
                )
                .fix(format!("Write {text}"), number, text),
            );
        }
    }

    /// `3pt`, without braces.
    fn bare_length(&self, at: usize, end: usize) -> Option<usize> {
        let rest = &self.source[at..end];
        let start = at + rest.len() - rest.trim_start().len();
        length(&self.source[start..end]).map(|length| start + length)
    }

    /// Reports the parts from `given` on.
    pub fn missing(&mut self, name: &str, span: &Range<usize>, at: usize, labels: &[String], given: usize) {
        let message = if labels.len() == 1 {
            format!("\\{name} needs something after it, in {{ }}.")
        } else {
            let missing = &labels[given..];
            let is = if missing.len() == 1 { "is" } else { "are" };
            format!(
                "\\{name} needs {} parts in {{ }}: {}. The {} {is} missing.",
                labels.len(),
                listed(labels),
                listed(missing)
            )
        };
        let boxes = "{}".repeat(labels.len() - given);
        self.problems.push(Problem::error(span.start..at.max(span.end), message).fix(
            "Add what is missing",
            at..at,
            boxes,
        ));
    }
}

/// `a, b and c`
fn listed(names: &[String]) -> String {
    match names {
        [] => String::new(),
        [one] => one.clone(),
        [first @ .., last] => format!("{} and {last}", first.join(", ")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists_names() {
        let names = ["a", "b", "c"].map(String::from);
        assert_eq!([1, 2, 3].map(|count| listed(&names[..count])), ["a", "a and b", "a, b and c"]);
    }
}
