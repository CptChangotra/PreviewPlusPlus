//! Checks what is in a part of a command against its type.

use super::{
    Problem, Reader,
    formula::Context,
    parts::Owner,
    token::{Token, tokens},
};
use crate::knowledge::{Part, Type, command};
use std::ops::Range;

const UNITS: [&str; 9] = ["em", "ex", "pt", "px", "mu", "mm", "cm", "in", "pc"];

impl<'a> Reader<'a> {
    /// Checks what is between the brackets of a part.
    pub fn content(&mut self, owner: &Owner, part: &Part, range: Range<usize>, context: Context<'a>) {
        self.place(range.clone(), part.kind, false);
        let text = self.source[range.clone()].trim();
        let is_in_braces = self.source[..range.start].ends_with(['{', '[']);
        let around = if is_in_braces { range.start - 1..(range.end + 1).min(self.source.len()) } else { range.clone() };
        let is_wrong = match part.kind {
            Type::Formula | Type::Words | Type::Raw | Type::Color | Type::Columns | Type::Lines => {
                if text.is_empty() && !part.is_optional && !matches!(part.kind, Type::Raw) {
                    let message = if owner.is_single || part.kind == Type::Columns {
                        format!("\\{} is still empty.", owner.name)
                    } else {
                        format!("The {} of \\{} is still empty.", part.label(), owner.name)
                    };
                    self.problems.push(Problem::gap(around.clone(), message));
                }
                false
            }
            Type::Length => length(text) != Some(text.len()),
            Type::Number => text.parse::<u32>().map_or(true, |number| number == 0),
            Type::Bracket => false,
        };
        if is_wrong {
            let wanted = match part.kind {
                Type::Length => format!("The {} needs a number and a unit, such as 1em or 5mm.", part.label()),
                _ => format!("The {} has to be a whole number.", part.label()),
            };
            self.problems.push(Problem::error(around, wanted));
        }
        match part.kind {
            Type::Raw if matches!(owner.name, "ce" | "pu") => self.chemistry(owner.name, range),
            Type::Formula => self.formula(range, context.deeper()),
            Type::Words => self.words(range, context.deeper()),
            Type::Lines => self.rows(range, crate::knowledge::Columns::Any, None, context),
            Type::Columns => self.column_letters(range),
            _ => {}
        }
    }

    /// `\ce` and `\pu` have a language of their own, in which only these are always wrong.
    fn chemistry(&mut self, name: &str, range: Range<usize>) {
        let found: Vec<_> = tokens(self.source, range).collect();
        for (index, (token, span)) in found.iter().enumerate() {
            let is_last = matches!(found.get(index + 1), None | Some((Token::Space, _)));
            match token {
                Token::Column => self.escape(span.clone(), "& separates the cells of a table."),
                // In `\ce`, it is a triple bond.
                Token::Hash if name == "pu" => self.escape(span.clone(), "# is reserved for definitions."),
                Token::Raise if name == "pu" && is_last => drop(self.nothing_follows(span.clone(), "^", "exponent")),
                Token::Lower if name == "pu" && is_last => drop(self.nothing_follows(span.clone(), "_", "index")),
                Token::Command(name) if name.starts_with(char::is_alphabetic) && command(name).is_none() => {
                    self.unknown(name, span);
                }
                _ => {}
            }
        }
    }
}

/// The length of the number with a unit that `text` starts with.
pub fn length(text: &str) -> Option<usize> {
    let number = text.trim_start_matches(['-', '+']);
    let after = number.trim_start_matches(|c: char| c.is_ascii_digit() || c == '.' || c == ',');
    let has_digits = number[..number.len() - after.len()].contains(|c: char| c.is_ascii_digit());
    let rest = after.trim_start();
    let unit = UNITS.iter().find(|unit| rest.starts_with(**unit))?;
    has_digits.then(|| text.len() - rest.len() + unit.len())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn measures_lengths() {
        assert_eq!(
            ["3em", "-1.5 cm x", ".5pt", "3", "em", "3 apples"].map(length),
            [Some(3), Some(7), Some(4), None, None, None]
        );
    }
}
