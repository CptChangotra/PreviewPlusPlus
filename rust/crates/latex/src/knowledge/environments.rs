//! What can stand in `\begin{…}`.

use super::parts::{Part, Type};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Columns {
    /// As many as one likes, but the same number in every row.
    Even,
    Any,
    AtMost(usize),
    /// What the part with the columns says, such as `{cc}`.
    Given,
    /// Neither `&` nor `\\`.
    None,
    /// Has rules of its own. Its content is not judged.
    Special,
}

#[derive(Clone, Copy, Debug)]
pub struct Environment {
    pub columns: Columns,
    pub parts: &'static [Part],
}

const fn part(name: &'static str, kind: Type, is_optional: bool) -> Part {
    Part { name, kind, is_optional }
}

const NOTHING: &[Part] = &[];
const POSITION: &[Part] = &[part("position", Type::Raw, true)];
const COLUMNS: &[Part] = &[part("position", Type::Raw, true), part("columns", Type::Columns, false)];
const DISTANCE: &[Part] = &[part("distance", Type::Length, false)];
const LEFT: &[Part] = &[part("left side", Type::Formula, false)];
const NUMBER: &[Part] = &[part("position", Type::Raw, true), part("number of columns", Type::Number, false)];

const ALL: &[(&str, Columns, &[Part])] = &[
    ("matrix pmatrix bmatrix Bmatrix vmatrix Vmatrix smallmatrix", Columns::Even, NOTHING),
    ("psmallmatrix bsmallmatrix Bsmallmatrix vsmallmatrix Vsmallmatrix", Columns::Even, NOTHING),
    ("matrix* pmatrix* bmatrix* Bmatrix* vmatrix* Vmatrix* smallmatrix*", Columns::Even, POSITION),
    ("psmallmatrix* bsmallmatrix* Bsmallmatrix* vsmallmatrix* Vsmallmatrix*", Columns::Even, POSITION),
    ("cases dcases rcases drcases", Columns::AtMost(2), NOTHING),
    ("aligned", Columns::Any, POSITION),
    ("align align* flalign flalign*", Columns::Any, NOTHING),
    ("split", Columns::AtMost(2), NOTHING),
    ("eqnarray eqnarray*", Columns::AtMost(3), NOTHING),
    ("alignedat", Columns::Any, NUMBER),
    ("alignat alignat* xalignat xalignat* xxalignat", Columns::Any, NUMBER),
    ("gathered lgathered rgathered multlined", Columns::AtMost(1), POSITION),
    ("gather gather* multline multline*", Columns::AtMost(1), NOTHING),
    ("array subarray crampedsubarray", Columns::Given, COLUMNS),
    ("equation equation* prooftree", Columns::None, NOTHING),
    // The second column of the starred ones is text.
    ("cases* dcases* rcases* drcases*", Columns::Special, NOTHING),
    ("spreadlines", Columns::Special, DISTANCE),
    ("numcases subnumcases", Columns::Special, LEFT),
    ("CD empheq", Columns::Special, NOTHING),
];

impl Environment {
    /// Whether its lines can have numbers of their own.
    pub fn has_tags(name: &str) -> bool {
        !matches!(name, "aligned" | "alignedat" | "gathered" | "lgathered" | "rgathered" | "split" | "multlined")
    }

    pub fn is_aligned(name: &str) -> bool {
        name.contains("align") || name == "split"
    }
}

pub fn environment(name: &str) -> Option<Environment> {
    let (_, columns, parts) = ALL.iter().find(|(names, ..)| names.split(' ').any(|known| known == name))?;
    Some(Environment { columns: *columns, parts })
}

/// Everyday ones first.
pub fn environments() -> impl Iterator<Item = &'static str> {
    ALL.iter().flat_map(|(names, ..)| names.split(' '))
}
