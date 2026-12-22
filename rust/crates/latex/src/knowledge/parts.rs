//! The parts of a command and their types: `\frac` takes two formulas, `\text` takes words.

use std::{collections::HashMap, sync::LazyLock};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Type {
    Formula,
    /// Plain text, in which maths needs its own dollar signs.
    Words,
    /// Several lines, divided by `\\` and `&`.
    Lines,
    /// `3em`
    Length,
    Color,
    /// One of the brackets that can grow.
    Bracket,
    /// `cc|r`
    Columns,
    Number,
    /// Something with its own rules, such as the name of a label.
    Raw,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Part {
    /// What to call it in a message: "top".
    pub name: &'static str,
    pub kind: Type,
    /// Written in square brackets, or left out.
    pub is_optional: bool,
}

static SIGNATURES: LazyLock<HashMap<&str, Vec<Part>>> = LazyLock::new(|| {
    let lines = include_str!("../../data/signatures.txt").lines();
    let mut signatures = HashMap::new();
    for (names, parts) in lines.filter(|line| !line.starts_with('#')).filter_map(|line| line.split_once('=')) {
        let parts: Vec<Part> = parts.split_whitespace().map(Part::read).collect();
        signatures.extend(names.split_whitespace().map(|name| (name, parts.clone())));
    }
    signatures
});

/// What is written down about a command, if it is not simply a number of formulas.
pub(super) fn signature(name: &str) -> Option<&'static [Part]> {
    SIGNATURES.get(name).map(Vec::as_slice)
}

#[cfg(test)]
pub(super) fn all() -> impl Iterator<Item = (&'static str, &'static [Part])> {
    SIGNATURES.iter().map(|(name, parts)| (*name, parts.as_slice()))
}

impl Part {
    pub(super) const fn formula(name: &'static str) -> Self {
        Self { name, kind: Type::Formula, is_optional: false }
    }

    /// Reads `top`, `width:length` or `[degree]`.
    fn read(text: &'static str) -> Self {
        let bare = text.trim_start_matches('[').trim_end_matches(']');
        let (name, kind) = bare.split_once(':').unwrap_or((bare, "formula"));
        Self { name, kind: Type::read(kind), is_optional: bare.len() != text.len() }
    }

    /// The name as people read it.
    pub fn label(&self) -> String {
        self.name.replace('_', " ")
    }
}

impl Type {
    fn read(name: &str) -> Self {
        match name {
            "formula" => Self::Formula,
            "words" => Self::Words,
            "lines" => Self::Lines,
            "length" => Self::Length,
            "color" => Self::Color,
            "bracket" => Self::Bracket,
            "columns" => Self::Columns,
            "number" => Self::Number,
            "raw" => Self::Raw,
            other => unreachable!("data/signatures.txt has no type {other}"),
        }
    }
}
