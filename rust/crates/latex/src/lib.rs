//! Writing formulas without knowing LaTeX.
//!
//! * `library` holds the symbols and forms one can choose from, under names people know.
//! * `generate` turns a choice into LaTeX that fits the place where it goes.
//! * `read` checks LaTeX and says in plain words what is wrong with it.
//! * `knowledge` is what the other three know about LaTeX.

pub mod generate;
pub mod knowledge;
pub mod library;
mod read;

pub use read::{
    Fix, Formula, Macros, Place, Problem, Reading, Severity, check_note, ends_with_command, formula_at, formulas,
    formulas_around, is_at_closing, next_place, previous_place, read,
};
