//! Going back and forward in one pane (Swift: NavigationHistoryStack.swift).

use crate::{book::BookSpot, file::below};
use serde::{Deserialize, Serialize};

const MAX_ENTRIES: usize = 100;

/// A place in a document.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Location {
    /// The pane may have shown another document before.
    pub path: String,
    /// A page, a chapter, or a line of a text.
    pub place: usize,
    /// Where in the chapter, once the reader has left it.
    pub spot: Option<BookSpot>,
}

impl Location {
    pub fn new(path: impl Into<String>, place: usize) -> Self {
        Self { path: path.into(), place, spot: None }
    }
}

/// Bounded, and never leaves its pane.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct History {
    current: Option<Location>,
    back: Vec<Location>,
    forward: Vec<Location>,
}

impl History {
    pub fn starting_at(location: Location) -> Self {
        Self { current: Some(location), ..Self::default() }
    }

    pub fn current(&self) -> Option<&Location> {
        self.current.as_ref()
    }

    pub fn can_go_back(&self) -> bool {
        !self.back.is_empty()
    }

    pub fn can_go_forward(&self) -> bool {
        !self.forward.is_empty()
    }

    /// Records a jump. What was ahead is forgotten.
    pub fn visit(&mut self, location: Location) {
        let Some(current) = self.current.replace(location) else { return };
        if self.current.as_ref() == Some(&current) {
            return;
        }
        if self.back.last() != Some(&current) {
            self.back.push(current);
            if self.back.len() > MAX_ENTRIES {
                self.back.remove(0);
            }
        }
        self.forward.clear();
    }

    /// Follows the reader while they scroll, without making an entry of every page.
    pub fn follow(&mut self, location: Location) {
        self.current = Some(location);
    }

    pub fn go_back(&mut self) -> Option<Location> {
        let previous = self.back.pop()?;
        if let Some(current) =
            self.current.replace(previous.clone()).filter(|current| self.forward.last() != Some(current))
        {
            self.forward.push(current);
        }
        Some(previous)
    }

    pub fn go_forward(&mut self) -> Option<Location> {
        let next = self.forward.pop()?;
        if let Some(current) = self.current.replace(next.clone()).filter(|current| self.back.last() != Some(current)) {
            self.back.push(current);
        }
        Some(next)
    }

    /// Follows a file or folder that has got another name.
    pub fn renamed(&mut self, from: &str, to: &str) {
        for location in self.back.iter_mut().chain(&mut self.forward).chain(&mut self.current) {
            if let Some(rest) = below(&location.path, from) {
                location.path = format!("{to}{rest}");
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(place: usize) -> Location {
        Location::new("a.pdf", place)
    }

    #[test]
    fn goes_back_and_forward() {
        let mut history = History::starting_at(at(1));
        history.visit(at(8));
        history.follow(at(9));
        history.visit(at(30));
        assert_eq!(history.go_back(), Some(at(9)));
        assert_eq!(history.go_back(), Some(at(1)));
        assert_eq!(history.go_back(), None);
        assert_eq!(history.go_forward(), Some(at(9)));
        assert!(history.can_go_back() && history.can_go_forward());
    }

    #[test]
    fn a_new_jump_forgets_what_was_ahead() {
        let mut history = History::starting_at(at(1));
        history.visit(at(8));
        history.go_back();
        history.visit(at(5));
        assert!(!history.can_go_forward());
        history.visit(at(5));
        assert_eq!((history.go_back(), history.can_go_back()), (Some(at(1)), false));
    }

    #[test]
    fn stays_bounded() {
        let mut history = History::starting_at(at(0));
        (1..500).for_each(|page| history.visit(at(page)));
        assert_eq!(history.back.len(), MAX_ENTRIES);
    }

    #[test]
    fn leads_to_other_files_by_their_new_names() {
        let mut history = History::starting_at(at(4));
        history.visit(Location::new("b.md", 0));
        history.renamed("a.pdf", "c.pdf");
        assert_eq!(history.go_back(), Some(Location::new("c.pdf", 4)));
    }
}
