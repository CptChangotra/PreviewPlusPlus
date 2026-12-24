//! Which panes of a split view fit side by side (Swift: SplitPaneLayoutCalculator.swift).

use std::ops::Range;

/// No pane gets narrower than this. The rest waits until there is room, or until it is asked for.
pub const MIN_PANE_WIDTH: f64 = 340.0;

/// How many panes fit side by side.
pub fn room_for_panes(width: f64) -> usize {
    ((width + 1.0) / (MIN_PANE_WIDTH + 1.0)).max(1.0) as usize
}

/// The panes to show, of `count`. The focused one is always among them, and `leading`, which was the first one
/// so far, stays the first if that is possible.
pub fn fitting_panes(count: usize, focused: usize, leading: Option<usize>, width: f64) -> Range<usize> {
    let room = room_for_panes(width);
    // Before the first measurement, nothing is known about the room.
    if count <= room || width <= 0.0 {
        return 0..count;
    }
    let first = leading.unwrap_or(focused).max((focused + 1).saturating_sub(room)).min(focused);
    let first = first.min(count - room);
    first..first + room
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn everything_is_shown_while_there_is_room() {
        assert_eq!(fitting_panes(3, 0, None, 1100.0), 0..3);
        assert_eq!(fitting_panes(2, 1, None, 681.0), 0..2);
        assert_eq!(fitting_panes(4, 2, None, 0.0), 0..4);
    }

    #[test]
    fn the_focused_pane_always_has_a_place() {
        assert_eq!(fitting_panes(2, 1, None, 500.0), 1..2);
        assert_eq!(fitting_panes(2, 0, None, 200.0), 0..1);
        assert_eq!(fitting_panes(4, 3, None, 700.0), 2..4);
        assert_eq!(fitting_panes(4, 3, Some(0), 700.0), 2..4);
    }

    #[test]
    fn the_first_one_stays_where_it_is() {
        assert_eq!(fitting_panes(4, 2, Some(1), 700.0), 1..3);
        assert_eq!(fitting_panes(4, 1, Some(1), 700.0), 1..3);
        assert_eq!(fitting_panes(4, 1, Some(2), 700.0), 1..3);
    }
}
