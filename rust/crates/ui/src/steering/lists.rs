//! The lists of the left island.

use super::Steering;
use crate::state::App;
use leptos::prelude::*;
use model::session::SidebarPanel;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ListKey {
    Down,
    Up,
    Top,
    Bottom,
    Collapse,
    Expand,
    Open,
}

impl ListKey {
    fn of(key: &str) -> Option<Self> {
        Some(match key {
            "j" => Self::Down,
            "k" => Self::Up,
            "h" => Self::Collapse,
            "l" => Self::Expand,
            "Enter" | "o" => Self::Open,
            "G" => Self::Bottom,
            _ => return None,
        })
    }

    /// The row that a moving key leads to. Nothing for a key that does something with the row it is on.
    pub fn step(self, current: Option<usize>, count: usize) -> Option<usize> {
        let last = count.checked_sub(1)?;
        match self {
            Self::Down => Some(current.map_or(0, |row| row + 1).min(last)),
            Self::Up => Some(current.unwrap_or(0).saturating_sub(1)),
            Self::Top => Some(0),
            Self::Bottom => Some(last),
            Self::Collapse | Self::Expand | Self::Open => None,
        }
    }
}

/// Lets a list hear of the keys that are meant for it.
pub fn use_list(steering: Steering, act: impl Fn(ListKey) + 'static) {
    Effect::new(move |before: Option<Option<u32>>| {
        let pressed = steering.pressed.get();
        let number = pressed.map(|(number, _)| number);
        if let Some((_, key)) = pressed
            && before.is_some_and(|before| before != number)
        {
            untrack(|| act(key));
        }
        number
    });
}

impl App {
    pub(super) fn list_key(self, key: &str, typed: &str) -> bool {
        if typed == "g" {
            if key == "g" {
                self.press_in_list(ListKey::Top);
            }
        } else if key == "g" {
            self.steering.typed.set_value("g".to_owned());
        } else if key == "Escape" {
            self.enter_document(None);
        } else if let Some(key) = ListKey::of(key) {
            self.press_in_list(key);
        } else {
            return false;
        }
        true
    }

    fn press_in_list(self, key: ListKey) {
        match untrack(|| self.space()) {
            Some(SidebarPanel::Tabs) => self.walk_through_tabs(key),
            Some(SidebarPanel::Pages) => self.walk_through_pages(key),
            Some(_) => self.steering.pressed.update(|pressed| {
                *pressed = Some((pressed.map_or(0, |(number, _)| number.wrapping_add(1)), key));
            }),
            None => {}
        }
    }

    fn walk_through_tabs(self, key: ListKey) {
        let (tabs, active) = self.session.with_untracked(|session| {
            let active = session.tabs.iter().position(|tab| session.active_tab == Some(tab.id));
            (session.tabs.iter().map(|tab| tab.id).collect::<Vec<_>>(), active)
        });
        match key.step(active, tabs.len()) {
            Some(next) if Some(next) != active => self.session.update(|session| session.active_tab = Some(tabs[next])),
            None if key != ListKey::Collapse => self.enter_document(None),
            _ => {}
        }
    }

    fn walk_through_pages(self, key: ListKey) {
        let Some(viewer) = untrack(|| self.focused_pdf()) else { return };
        match key {
            ListKey::Down | ListKey::Expand => viewer.step_page(1),
            ListKey::Up | ListKey::Collapse => viewer.step_page(-1),
            ListKey::Top => viewer.go_to(0),
            ListKey::Bottom => viewer.go_to(usize::MAX),
            ListKey::Open => self.enter_document(None),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Swift: SidebarKeyTests
    #[test]
    fn rows_end_at_both_ends() {
        let steps = |current| {
            [ListKey::Down, ListKey::Up, ListKey::Top, ListKey::Bottom].map(|key| key.step(current, 3).unwrap())
        };
        assert_eq!(steps(Some(1)), [2, 0, 0, 2]);
        assert_eq!(steps(Some(2)), [2, 1, 0, 2]);
        assert_eq!(steps(None), [0, 0, 0, 2], "without a row the first one comes next");
        assert_eq!(ListKey::Down.step(None, 0), None);
        assert_eq!(ListKey::Open.step(Some(1), 3), None);
    }
}
