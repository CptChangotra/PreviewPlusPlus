//! Whether the pointer is still on its way between a file and its card.

/// A rectangle in the window.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Area {
    pub left: f64,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
}

/// How far the way to the card reaches beyond the file.
const PADDING: f64 = 6.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Zone {
    OnFile,
    /// Between the two, where they are as wide as the nearer one.
    Between,
    OnCard,
    Outside,
}

impl Area {
    pub fn of(element: &web_sys::Element) -> Self {
        let bounds = element.get_bounding_client_rect();
        Self { left: bounds.left(), top: bounds.top(), right: bounds.right(), bottom: bounds.bottom() }
    }

    const fn has(&self, (x, y): (f64, f64)) -> bool {
        x >= self.left && x <= self.right && y >= self.top && y <= self.bottom
    }
}

impl Zone {
    pub fn of(at: (f64, f64), file: Area, card: Area) -> Self {
        if card.has(at) {
            Self::OnCard
        } else if file.has(at) {
            Self::OnFile
        } else if is_between(at, file, card) {
            Self::Between
        } else {
            Self::Outside
        }
    }

    pub const fn keeps_open(self, has_ctrl: bool, has_entered: bool) -> bool {
        match self {
            Self::OnCard => true,
            Self::Between => has_ctrl || has_entered,
            Self::OnFile => has_ctrl,
            Self::Outside => false,
        }
    }
}

fn is_between((x, y): (f64, f64), file: Area, card: Area) -> bool {
    let (from, to) = if card.left >= file.right { (file.right, card.left) } else { (file.left, card.right) };
    if from == to || x < from.min(to) || x > from.max(to) {
        return false;
    }
    let part = (x - from) / (to - from);
    let edge = |a: f64, b: f64| (b - a).mul_add(part, a);
    y >= edge(file.top - PADDING, card.top) && y <= edge(file.bottom + PADDING, card.bottom)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_way_to_the_card_widens() {
        let file = Area { left: 10.0, top: 100.0, right: 200.0, bottom: 120.0 };
        let card = Area { left: 220.0, top: 0.0, right: 640.0, bottom: 330.0 };
        assert_eq!(Zone::of((50.0, 110.0), file, card), Zone::OnFile);
        assert_eq!(Zone::of((300.0, 10.0), file, card), Zone::OnCard);
        assert_eq!(Zone::of((210.0, 60.0), file, card), Zone::Between);
        assert_eq!(Zone::of((201.0, 60.0), file, card), Zone::Outside);
        assert_eq!(Zone::of((210.0, 340.0), file, card), Zone::Outside);
        let left = Area { left: -430.0, right: -10.0, ..card };
        assert_eq!(Zone::of((0.0, 60.0), file, left), Zone::Between);
    }

    #[test]
    fn without_ctrl_only_who_was_in_the_card_may_cross() {
        assert!(Zone::OnFile.keeps_open(true, false) && !Zone::OnFile.keeps_open(false, true));
        assert!(Zone::Between.keeps_open(false, true) && !Zone::Between.keeps_open(false, false));
        assert!(Zone::OnCard.keeps_open(false, false) && !Zone::Outside.keeps_open(true, true));
    }
}
