//! What the editor knows about the formulas of a note.

use super::Sizing;
use crate::{browser::Debounce, notes::document::NoteDocument};
use highlight::Mark;
use latex::{Problem, Severity, check_note, formula_at, generate::boxes};
use leptos::prelude::*;
use model::document::DocumentKind;

/// Longer notes are not checked with every keystroke.
const MAX_CHECKED: usize = 400_000;
/// So long after the last keystroke, the formula being written is judged as well.
const PAUSE: u64 = 900;

#[derive(Clone, Copy)]
pub struct Math {
    /// What the user should know now, in the order of the text.
    pub problems: Memo<Vec<Problem>>,
    /// How the text shows it.
    pub marks: Memo<Vec<Mark>>,
    /// Behind a command that was just chosen. A letter typed there would become part of its name.
    pub fresh: StoredValue<Option<usize>>,
    /// Open while the size of a table is being chosen.
    pub sizing: RwSignal<Option<Sizing>>,
    pub times_typed: RwSignal<u32>,
    is_typing: RwSignal<bool>,
    pause: Debounce,
}

impl Math {
    pub fn new(document: NoteDocument) -> Self {
        let is_checked = document.kind == DocumentKind::Markdown;
        let settings = document.app.settings;
        let is_typing = RwSignal::new(false);
        let all = Memo::new(move |_| {
            let is_wanted = is_checked && settings.with(|settings| settings.notes.check_formulas);
            let problems = document
                .text
                .with(|text| if is_wanted && text.len() <= MAX_CHECKED { check_note(text) } else { Vec::new() });
            // Empty parts have their boxes.
            problems.into_iter().filter(|problem| problem.severity != Severity::Gap).collect::<Vec<_>>()
        });
        let problems = Memo::new(move |_| {
            let mut problems = all.get();
            if is_typing.get()
                && let Some(cursor) = document.cursor.get()
            {
                // A half-written formula is always wrong.
                let being_written = document.text.with(|text| formula_at(text, cursor.min(text.len())));
                if let Some(formula) = being_written {
                    problems.retain(|problem| {
                        problem.range.end <= formula.range.start || problem.range.start >= formula.range.end
                    });
                }
            }
            problems
        });
        let marks = Memo::new(move |_| {
            let class = |severity| if severity == Severity::Error { "math-error" } else { "math-hint" };
            let mut marks: Vec<Mark> = problems.with(|problems| {
                problems.iter().map(|problem| (problem.range.clone(), class(problem.severity))).collect()
            });
            if let Some(cursor) = document.cursor.get().filter(|_| is_checked) {
                let empty = document.text.with(|text| boxes(text, cursor.min(text.len())));
                marks.extend(empty.into_iter().map(|range| (range, "math-box")));
            }
            marks
        });
        Self {
            problems,
            marks,
            fresh: StoredValue::new(None),
            sizing: RwSignal::new(None),
            times_typed: RwSignal::new(0),
            is_typing,
            pause: Debounce::new(PAUSE),
        }
    }

    /// Called with every keystroke.
    pub fn typed(self) {
        self.is_typing.set(true);
        self.times_typed.update(|times| *times += 1);
        self.pause.run(move || self.is_typing.set(false));
    }
}
