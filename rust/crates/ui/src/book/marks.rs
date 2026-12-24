//! Highlighting, underlining and writing notes (Swift: WorkspaceSessionController+EPUBAnnotations.swift).

use super::{BookDocument, document::Goal, script::Passage};
use crate::{pdf::Tool, widgets::Glyph};
use leptos::{prelude::*, task::spawn_local};
use model::{
    book::{BookMark, MarkKind},
    pdf::{InkColor, MarkupStyle},
};
use uuid::Uuid;

/// What happened to one mark: how it was before, and how it is now.
#[derive(Clone, Debug, PartialEq)]
struct Step {
    before: Option<BookMark>,
    after: Option<BookMark>,
}

impl Step {
    fn back(self) -> Self {
        Self { before: self.after, after: self.before }
    }

    /// Puts the mark into the list as it is after the step.
    fn apply(&self, marks: &mut Vec<BookMark>) {
        let id = self.before.as_ref().or(self.after.as_ref()).map(|mark| mark.id);
        marks.retain(|mark| Some(mark.id) != id);
        marks.extend(self.after.clone());
        marks.sort_by_key(|mark| (mark.chapter, mark.created));
    }
}

/// The steps that can be taken back, and those that were.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct History {
    done: Vec<Step>,
    undone: Vec<Step>,
}

impl BookDocument {
    /// Takes a tool in hand or puts it away. With words selected, it marks them at once.
    pub fn choose_tool(self, tool: Tool) {
        let Some(kind) = kind_of(tool) else { return };
        let passage = self.page.with_value(|page| page.as_ref()?.take_selection());
        if passage.is_none() && self.tool.get_untracked() == Some(tool) {
            return self.put_tool_away();
        }
        self.tool.set(Some(tool));
        self.app.tell(if kind.has_color() {
            format!("{} (Esc to exit • Alt+↑/↓ color)", tool.label())
        } else {
            format!("{} (Esc to exit)", tool.label())
        });
        if let Some(passage) = passage {
            self.mark(kind, passage);
        }
    }

    pub fn put_tool_away(self) {
        self.tool.set(None);
    }

    /// Goes through the colours with the arrow keys.
    pub(super) fn step_color(self, by: isize) {
        let color = self.app.ink_color.get_untracked().step(by);
        self.app.ink_color.set(color);
        if let Some(tool) = self.tool.get_untracked() {
            self.app.tell(format!("{} • Color: {}", tool.label(), color.label()));
        }
    }

    pub(super) fn armed_kind(self) -> Option<MarkKind> {
        kind_of(self.tool.get()?)
    }

    pub(super) fn mark(self, kind: MarkKind, Passage { start, end, quote }: Passage) {
        let mark = BookMark {
            id: Uuid::new_v4(),
            chapter: self.chapter.get_untracked(),
            start,
            end,
            quote,
            kind,
            color: self.app.ink_color.get_untracked(),
            note: None,
            created: js_sys::Date::now() as i64,
        };
        let id = mark.id;
        self.take(Step { before: None, after: Some(mark) });
        if kind == MarkKind::Note {
            self.editing.set(Some(id));
        }
    }

    pub fn delete_mark(self, id: Uuid) {
        self.take(Step { before: self.find_mark(id), after: None });
        if self.editing.get_untracked() == Some(id) {
            self.editing.set(None);
        }
    }

    pub(super) fn change_mark(self, id: Uuid, change: impl FnOnce(&mut BookMark)) {
        let before = self.find_mark(id);
        let mut after = before.clone();
        if let Some(mark) = &mut after {
            change(mark);
        }
        self.take(Step { before, after });
    }

    fn find_mark(self, id: Uuid) -> Option<BookMark> {
        self.marks.with_untracked(|marks| marks.iter().find(|mark| mark.id == id).cloned())
    }

    /// Goes to a mark, and opens its card if it is to be changed.
    pub fn show_mark(self, mark: &BookMark, edits: bool) {
        self.go_to_part(mark.chapter, Some(Goal::Mark(mark.id)));
        if edits {
            self.editing.set(Some(mark.id));
        }
    }

    pub fn can_undo(self) -> bool {
        self.history.with(|history| !history.done.is_empty())
    }

    pub fn can_redo(self) -> bool {
        self.history.with(|history| !history.undone.is_empty())
    }

    pub fn undo(self) {
        let step = self.history.try_update(|history| history.done.pop()).flatten();
        if let Some(step) = step {
            let back = step.clone().back();
            self.history.update(|history| history.undone.push(step));
            self.show_step(&back);
        }
    }

    pub fn redo(self) {
        let step = self.history.try_update(|history| history.undone.pop()).flatten();
        if let Some(step) = step {
            self.show_step(&step);
            self.history.update(|history| history.done.push(step));
        }
    }

    /// Something new. What was undone before cannot come back after it.
    fn take(self, step: Step) {
        if step.before == step.after {
            return;
        }
        self.show_step(&step);
        self.history.update(|history| {
            history.undone.clear();
            history.done.push(step);
        });
    }

    fn show_step(self, step: &Step) {
        self.marks.update(|marks| step.apply(marks));
        let (path, step) = (self.path.get_untracked(), step.clone());
        spawn_local(async move {
            let (saved, warning) = match (&step.after, &step.before) {
                (Some(mark), _) => (
                    self.project.save_book_mark(&path, mark).await,
                    format!("Could not save your {}. It will be gone when you close this book.", name(mark)),
                ),
                (None, Some(mark)) => (
                    self.project.delete_book_mark(mark.id).await,
                    format!("Could not delete your {}. It will be back next time.", name(mark)),
                ),
                (None, None) => return,
            };
            if saved.is_err() {
                self.app.fail(warning);
            }
        });
    }
}

fn name(mark: &BookMark) -> String {
    mark.kind.label().to_lowercase()
}

/// Books know four of the tools.
const fn kind_of(tool: Tool) -> Option<MarkKind> {
    match tool {
        Tool::Markup(MarkupStyle::Highlight) => Some(MarkKind::Highlight),
        Tool::Markup(MarkupStyle::Underline) => Some(MarkKind::Underline),
        Tool::Markup(MarkupStyle::Strikethrough) => Some(MarkKind::Strikethrough),
        Tool::Note => Some(MarkKind::Note),
        _ => None,
    }
}

/// Whether a tool is one for books.
pub const fn is_for_books(tool: Tool) -> bool {
    kind_of(tool).is_some()
}

pub const fn glyph(kind: MarkKind) -> Glyph {
    match kind {
        MarkKind::Highlight => Glyph::Highlight,
        MarkKind::Underline => Glyph::Underline,
        MarkKind::Strikethrough => Glyph::Strike,
        MarkKind::Note => Glyph::NoteText,
    }
}

/// The dot in front of a mark. Lines have the colour of the text.
pub fn dot(kind: MarkKind, color: InkColor) -> String {
    if kind.has_color() { color.css() } else { "var(--label)".to_owned() }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mark(number: u128, chapter: usize) -> BookMark {
        BookMark {
            id: Uuid::from_u128(number),
            chapter,
            start: String::new(),
            end: String::new(),
            quote: String::new(),
            kind: MarkKind::Highlight,
            color: InkColor::Yellow,
            note: None,
            created: number as i64,
        }
    }

    #[test]
    fn every_step_can_be_taken_back() {
        let (late, early) = (mark(1, 5), mark(2, 0));
        let noted = BookMark { note: Some("Look".into()), ..late.clone() };
        let steps = [
            Step { before: None, after: Some(late.clone()) },
            Step { before: None, after: Some(early.clone()) },
            Step { before: Some(late.clone()), after: Some(noted.clone()) },
            Step { before: Some(early.clone()), after: None },
        ];
        let mut marks = Vec::new();
        let mut seen = vec![marks.clone()];
        for step in &steps {
            step.apply(&mut marks);
            seen.push(marks.clone());
        }
        assert_eq!(seen[2], [early.clone(), late], "in reading order");
        assert_eq!(seen[3], [early, noted.clone()]);
        assert_eq!(seen[4], [noted]);
        for (step, before) in steps.iter().zip(&seen).rev() {
            step.clone().back().apply(&mut marks);
            assert_eq!(&marks, before);
        }
    }

    #[test]
    fn some_tools_are_not_for_books() {
        assert!(is_for_books(Tool::Note) && is_for_books(Tool::Markup(MarkupStyle::Underline)));
        assert!(!is_for_books(Tool::Ink) && !is_for_books(Tool::Redact));
    }
}
