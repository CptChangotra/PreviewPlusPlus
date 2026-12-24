//! The panels at both sides (Swift: WorkspaceSessionController+Sidebar.swift, SideIslandOverlay).
//!
//! Switched on, an island is part of the window's layout. Otherwise it lies above the document
//! while the pointer is at its edge. In full screen nothing but the document has a place in the
//! layout, so an island that is switched on there stays above it as well.

use super::App;
use leptos::prelude::*;
use model::session::SidebarState;

/// The app's own windows never get this narrow, so only a phone or a tiny browser window does.
const PHONE: f64 = 640.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Left,
    Right,
}

/// An island above the document.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
enum Above {
    #[default]
    Hidden,
    /// For as long as the pointer is there.
    Hovered,
    Pinned,
}

impl Above {
    fn hover(self, is_hovering: bool) -> Self {
        match (self, is_hovering) {
            (Self::Pinned, _) => Self::Pinned,
            (_, true) => Self::Hovered,
            (_, false) => Self::Hidden,
        }
    }
}

#[derive(Clone, Copy)]
pub struct Islands {
    left: RwSignal<Above>,
    right: RwSignal<Above>,
}

impl Islands {
    pub fn new() -> Self {
        Self { left: RwSignal::default(), right: RwSignal::default() }
    }

    fn above(self, side: Side) -> RwSignal<Above> {
        match side {
            Side::Left => self.left,
            Side::Right => self.right,
        }
    }

    pub(super) fn hide(self) {
        self.left.set(Above::Hidden);
        self.right.set(Above::Hidden);
    }
}

impl App {
    /// Whether the island takes room beside the documents.
    pub fn is_island_in_layout(self, side: Side) -> bool {
        !self.is_full_screen() && self.is_switched_on(side)
    }

    /// Whether the island lies above the document right now.
    pub fn is_island_above(self, side: Side) -> bool {
        !self.is_island_in_layout(side) && self.islands.above(side).get() != Above::Hidden
    }

    /// Whether islands lie on top of the document even when they are switched on, for want of room.
    pub fn is_phone(self) -> bool {
        !self.is_desktop() && self.window_size.with(|(width, _)| *width < PHONE)
    }

    /// The width of an island with the usual things in it. A small window makes it narrower for as
    /// long as it is small.
    pub fn island_width(self, side: Side) -> f64 {
        let chosen = self.session.with(|session| match side {
            Side::Left => session.sidebar.left_width,
            Side::Right => session.sidebar.right_width,
        });
        SidebarState::fitting(chosen, self.window_size.get().0)
    }

    /// Whether the user has opened the island. Hovering at its edge counts only in full screen.
    pub fn is_island_open(self, side: Side) -> bool {
        if self.is_full_screen() { self.is_island_above(side) } else { self.is_switched_on(side) }
    }

    fn is_switched_on(self, side: Side) -> bool {
        self.session.with(|session| match side {
            Side::Left => session.sidebar.left_open,
            Side::Right => session.sidebar.right_open,
        })
    }

    pub fn open_island(self, side: Side, is_open: bool) {
        let is_full = untrack(|| self.is_full_screen());
        self.islands.above(side).set(if is_full && is_open { Above::Pinned } else { Above::Hidden });
        if is_full || untrack(|| self.is_switched_on(side)) == is_open {
            return;
        }
        self.session.update(|session| match side {
            Side::Left => session.sidebar.left_open = is_open,
            Side::Right => session.sidebar.right_open = is_open,
        });
    }

    pub fn toggle_left_island(self) {
        self.open_island(Side::Left, !untrack(|| self.is_island_open(Side::Left)));
    }

    /// The pointer comes to the edge of an island, or leaves the island.
    pub fn hover_island(self, side: Side, is_hovering: bool) {
        let above = self.islands.above(side);
        let next = above.get_untracked().hover(is_hovering);
        if above.get_untracked() != next {
            above.set(next);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pinned_island_does_not_leave_with_the_pointer() {
        assert_eq!(Above::Hidden.hover(true), Above::Hovered);
        assert_eq!(Above::Hovered.hover(false), Above::Hidden);
        assert_eq!(Above::Pinned.hover(false), Above::Pinned);
        assert_eq!(Above::Pinned.hover(true), Above::Pinned);
    }
}
