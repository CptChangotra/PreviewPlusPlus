//! What can be wrong with a formula, in words for people who do not know LaTeX.

use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Severity {
    /// The formula cannot be shown.
    Error,
    /// It can be shown, but hardly the way it was meant.
    Hint,
    /// Something still has to be filled in.
    Gap,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Problem {
    pub range: Range<usize>,
    pub severity: Severity,
    pub message: String,
    pub fix: Option<Fix>,
}

/// A change that solves the problem.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Fix {
    /// What a button for it says: "Add }".
    pub label: String,
    pub range: Range<usize>,
    pub text: String,
}

impl Problem {
    pub fn error(range: Range<usize>, message: impl Into<String>) -> Self {
        Self { range, severity: Severity::Error, message: message.into(), fix: None }
    }

    pub fn hint(range: Range<usize>, message: impl Into<String>) -> Self {
        Self { severity: Severity::Hint, ..Self::error(range, message) }
    }

    pub fn gap(range: Range<usize>, message: impl Into<String>) -> Self {
        Self { severity: Severity::Gap, ..Self::error(range, message) }
    }

    pub fn fix(mut self, label: impl Into<String>, range: Range<usize>, text: impl Into<String>) -> Self {
        self.fix = Some(Fix { label: label.into(), range, text: text.into() });
        self
    }

    /// The same problem in a text in which the formula starts at `offset`.
    pub fn shifted(mut self, offset: usize) -> Self {
        let shift = |range: &mut Range<usize>| *range = range.start + offset..range.end + offset;
        shift(&mut self.range);
        if let Some(fix) = &mut self.fix {
            shift(&mut fix.range);
        }
        self
    }
}
