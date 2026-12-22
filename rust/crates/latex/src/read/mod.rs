//! Reads a formula the way a compiler reads a program, and says what is wrong with it.
//!
//! * `token` splits it into words, `structure` finds out what belongs together.
//! * `formula`, `command`, `parts`, `content`, `table` and `words` go through it and check every part
//!   against its type: `\text` takes words, `\hspace` a length, `\left` a bracket.
//! * `labels` checks that formulas mention each other by names that exist.
//! * `similar` guesses what was meant, `problem` is what is reported.
//! * `places` are the boxes to fill in, `notes` looks at all formulas of a note. `finder` finds
//!   them with the help of `markdown`, which knows what a line is.

mod command;
mod content;
mod finder;
mod formula;
mod labels;
mod macros;
mod markdown;
mod notes;
mod parts;
mod places;
mod problem;
mod similar;
mod structure;
mod table;
mod token;
mod words;

pub use command::ends_with_command;
pub use macros::Macros;
pub use notes::{Formula, check_note, formula_at, formulas, formulas_around};
pub use places::{Place, is_at_closing, next_place, previous_place};
pub use problem::{Fix, Problem, Severity};
pub(crate) use token::command_names;

use formula::Context;
use std::ops::Range;
use structure::Structure;

/// What a formula consists of, as far as the editor needs to know.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Reading {
    /// In the order of the text.
    pub problems: Vec<Problem>,
    /// In the order of the text. A place can contain others.
    pub places: Vec<Place>,
    /// The outermost commands that have places.
    pub commands: Vec<Range<usize>>,
}

impl Reading {
    pub fn errors(&self) -> impl Iterator<Item = &Problem> {
        self.problems.iter().filter(|problem| problem.severity == Severity::Error)
    }
}

/// Reads LaTeX without the dollar signs around it.
pub fn read(source: &str, macros: &Macros) -> Reading {
    let mut problems = Vec::new();
    let structure = Structure::of(source, &mut problems);
    let mut reader = Reader {
        source,
        structure,
        macros,
        places: Vec::new(),
        commands: Vec::new(),
        labels: [0; 2],
        is_judged: true,
        problems,
    };
    reader.formula(0..source.len(), Context::default());
    let Reader { mut problems, mut places, commands, is_judged, .. } = reader;
    if !is_judged {
        problems.clear();
    }
    problems.sort_by_key(|problem| (problem.range.start, problem.severity, problem.range.end));
    problems.dedup();
    places.sort_by_key(|place| (place.range.start, std::cmp::Reverse(place.range.end)));
    Reading { problems, places, commands }
}

struct Reader<'a> {
    source: &'a str,
    structure: Structure,
    macros: &'a Macros,
    problems: Vec<Problem>,
    places: Vec<Place>,
    commands: Vec<Range<usize>>,
    /// How many of `\tag` and `\label` there were in this line.
    labels: [usize; 2],
    /// Off once something turns up that this reader does not understand.
    is_judged: bool,
}

#[cfg(test)]
mod tests;
