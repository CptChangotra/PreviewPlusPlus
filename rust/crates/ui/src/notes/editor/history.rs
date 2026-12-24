//! What was changed, to undo it and to do it again.
//!
//! The browser has its own undo, but it knows nothing of a page that is drawn anew with every key.
//!
//! Swift: MarkdownEditorController+History.swift

use crate::notes::editing::Change;
use rtf::Runs;
use std::ops::Range;

/// Nobody goes back further than this.
const MAX_STEPS: usize = 2000;

/// What to do to the text, and in rich text how the new words look.
pub type Rewrite = (Change, Option<Runs>);

#[derive(Clone, Debug)]
struct Step {
    at: usize,
    removed: String,
    added: String,
    /// How both look in rich text.
    looks: Option<(Runs, Runs)>,
    before: Range<usize>,
    after: Range<usize>,
}

#[derive(Debug, Default)]
pub struct History {
    done: Vec<Step>,
    undone: Vec<Step>,
    /// Whether what is typed next belongs to the last step.
    is_open: bool,
}

impl History {
    pub const fn can_undo(&self) -> bool {
        !self.done.is_empty()
    }

    pub const fn can_redo(&self) -> bool {
        !self.undone.is_empty()
    }

    /// The next letter starts a new step.
    pub const fn pause(&mut self) {
        self.is_open = false;
    }

    /// Remembers a change of `text` that is about to be made. The `looks` are those of the words that go
    /// and of those that come.
    pub fn record(
        &mut self,
        text: &str,
        change: &Change,
        looks: Option<(Runs, Runs)>,
        before: Range<usize>,
        is_typed: bool,
    ) {
        let step = Step {
            at: change.range.start,
            removed: text[change.range.clone()].to_owned(),
            added: change.text.clone(),
            looks,
            before,
            after: change.selection.clone(),
        };
        let is_same_look = step.looks.as_ref().is_none_or(|(removed, added)| removed == added);
        if step.removed == step.added && is_same_look {
            return;
        }
        self.undone.clear();
        let joins = is_typed && self.is_open && self.done.last_mut().is_some_and(|last| last.join(&step));
        // A step is about as long as a word.
        self.is_open = is_typed && !step.added.ends_with(char::is_whitespace);
        if !joins {
            self.done.push(step);
        }
        if self.done.len() > MAX_STEPS {
            self.done.drain(..MAX_STEPS / 10);
        }
    }

    pub fn undo(&mut self) -> Option<Rewrite> {
        let step = self.done.pop()?;
        let change = Change {
            range: step.at..step.at + step.added.len(),
            text: step.removed.clone(),
            selection: step.before.clone(),
        };
        let look = step.looks.as_ref().map(|(removed, _)| removed.clone());
        self.undone.push(step);
        self.is_open = false;
        Some((change, look))
    }

    pub fn redo(&mut self) -> Option<Rewrite> {
        let step = self.undone.pop()?;
        let change = Change {
            range: step.at..step.at + step.removed.len(),
            text: step.added.clone(),
            selection: step.after.clone(),
        };
        let look = step.looks.as_ref().map(|(_, added)| added.clone());
        self.done.push(step);
        self.is_open = false;
        Some((change, look))
    }
}

impl Step {
    /// Whether `next` could be made a part of this one.
    fn join(&mut self, next: &Self) -> bool {
        if next.removed.is_empty() && next.at == self.at + self.added.len() {
            self.added.push_str(&next.added);
            if let (Some((_, added)), Some((_, more))) = (&mut self.looks, &next.looks) {
                added.extend(more);
            }
        } else if next.added.is_empty() && self.added.is_empty() && next.at + next.removed.len() == self.at {
            self.removed.insert_str(0, &next.removed);
            if let (Some((removed, _)), Some((more, _))) = (&mut self.looks, &next.looks) {
                removed.replace(0..0, more);
            }
            self.at = next.at;
        } else {
            return false;
        }
        self.after = next.after.clone();
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Text(String, History);

    impl Text {
        fn change(&mut self, change: Change, is_typed: bool) {
            self.1.record(&self.0, &change, None, change.range.clone(), is_typed);
            self.0.replace_range(change.range, &change.text);
        }

        fn typed(&mut self, words: &str) {
            for char in words.chars() {
                let end = self.0.len();
                self.change(Change::insert(end..end, &char.to_string()), true);
            }
        }

        fn step(&mut self, step: fn(&mut History) -> Option<Rewrite>) -> &str {
            if let Some((change, _)) = step(&mut self.1) {
                self.0.replace_range(change.range, &change.text);
            }
            &self.0
        }
    }

    #[test]
    fn words_are_undone_one_by_one() {
        let mut text = Text(String::new(), History::default());
        text.typed("two wörds");
        assert_eq!(text.step(History::undo), "two ");
        assert_eq!(text.step(History::undo), "");
        assert_eq!(text.step(History::undo), "");
        assert_eq!(text.step(History::redo), "two ");
        text.typed("x");
        assert!(!text.1.can_redo(), "something else was written");
    }

    #[test]
    fn letters_deleted_in_a_row_come_back_together() {
        let mut text = Text("abc".to_owned(), History::default());
        text.change(Change::insert(2..3, ""), true);
        text.change(Change::insert(1..2, ""), true);
        assert_eq!(text.0, "a");
        assert_eq!(text.step(History::undo), "abc");
    }
}
