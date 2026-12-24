//! Where tabs lie on their strip, and where one goes that is dragged
//! (Swift: TabStripDragMath in TabStripDragController.swift).

/// Where something lies along the strip, in pixels.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Slot {
    pub left: f64,
    pub width: f64,
}

impl Slot {
    pub fn right(self) -> f64 {
        self.left + self.width
    }

    fn center(self) -> f64 {
        self.left + self.width / 2.0
    }
}

/// Things of these widths in a row.
pub fn slots(widths: impl IntoIterator<Item = f64>, first: f64, gap: f64) -> Vec<Slot> {
    let mut left = first;
    let place = |width| {
        let slot = Slot { left, width };
        left += width + gap;
        slot
    };
    widths.into_iter().map(place).collect()
}

/// The place that the dragged one takes next. A neighbour gives way as soon as half of it is covered.
pub fn next_place(current: usize, dragged: Slot, slots: &[Slot]) -> Option<usize> {
    if slots.get(current + 1).is_some_and(|right| dragged.right() > right.center()) {
        return Some(current + 1);
    }
    let left = current.checked_sub(1)?;
    (dragged.left < slots.get(left)?.center()).then_some(left)
}

/// The side of a pane that a tab would open at, `true` for the right one. Over the middle, a drop does nothing.
pub fn drop_side(x: f64, pane: Slot) -> Option<bool> {
    let edge = pane.width * 0.35;
    let is_inside = x >= pane.left && x <= pane.right();
    (is_inside && (x < pane.left + edge || x > pane.right() - edge)).then(|| x > pane.center())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn swapping_never_goes_back_and_forth() {
        // A narrow one next to a wide one, as in the tests of the original.
        let row = slots([120.0, 260.0], 0.0, 1.0);
        let dragged = |left| Slot { left, width: 120.0 };
        assert_eq!(next_place(0, dragged(130.0), &row), None);
        assert_eq!(next_place(0, dragged(134.0), &row), Some(1));
        let swapped = slots([260.0, 120.0], 0.0, 1.0);
        assert_eq!(next_place(1, dragged(134.0), &swapped), None);
        assert_eq!(next_place(1, dragged(129.0), &swapped), Some(0));
    }

    #[test]
    fn tabs_open_beside_a_pane_near_its_edges() {
        let pane = Slot { left: 100.0, width: 400.0 };
        assert_eq!(drop_side(120.0, pane), Some(false));
        assert_eq!(drop_side(300.0, pane), None);
        assert_eq!(drop_side(480.0, pane), Some(true));
        assert_eq!(drop_side(90.0, pane), None);
    }
}
