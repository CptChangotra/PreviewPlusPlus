//! What is dragged lines up with the page and with what is already there.

use model::pdf::Rect;

/// Lines across the page that show what something lines up with.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Guides {
    pub page: usize,
    pub x: Option<f64>,
    pub y: Option<f64>,
}

/// Shifts `area` so that an edge or its middle meets one of the others, if one is within `reach`.
pub fn snap(area: Rect, page: usize, size: (f64, f64), others: &[Rect], reach: f64) -> (Rect, Guides) {
    let sheet = Rect { x: 0.0, y: 0.0, width: size.0, height: size.1 };
    let targets = || others.iter().chain([&sheet]);
    let x = nearest(lines(area.x, area.width), targets().flat_map(|rect| lines(rect.x, rect.width)), reach);
    let y = nearest(lines(area.y, area.height), targets().flat_map(|rect| lines(rect.y, rect.height)), reach);
    let shift = |found: Option<(f64, f64)>| found.map_or(0.0, |(by, _)| by);
    let wanted = Rect { x: area.x + shift(x), y: area.y + shift(y), ..area };
    let snapped = wanted.within(size.0, size.1);
    // At the edge of the page the area may have to stop before it meets the line.
    let guide = |found: Option<(f64, f64)>, is_met: bool| found.filter(|_| is_met).map(|(_, line)| line);
    let guides = Guides {
        page,
        x: guide(x, (snapped.x - wanted.x).abs() < 0.01),
        y: guide(y, (snapped.y - wanted.y).abs() < 0.01),
    };
    (snapped, guides)
}

fn lines(start: f64, length: f64) -> [f64; 3] {
    [start, start + length / 2.0, start + length]
}

/// How far it is to the nearest line, and where that is.
fn nearest(edges: [f64; 3], targets: impl Iterator<Item = f64>, reach: f64) -> Option<(f64, f64)> {
    let pairs = targets.flat_map(|line| edges.map(|edge| (line - edge, line)));
    pairs.filter(|(by, _)| by.abs() <= reach).min_by(|a, b| a.0.abs().total_cmp(&b.0.abs()))
}

#[cfg(test)]
mod tests {
    use super::*;

    const PAGE: (f64, f64) = (600.0, 800.0);

    #[test]
    fn edges_and_middles_meet() {
        let other = Rect { x: 100.0, y: 300.0, width: 80.0, height: 40.0 };
        let area = Rect { x: 103.0, y: 500.0, width: 50.0, height: 20.0 };
        let (snapped, guides) = snap(area, 2, PAGE, &[other], 6.0);
        assert_eq!((snapped.x, snapped.y), (100.0, 500.0));
        assert_eq!(guides, Guides { page: 2, x: Some(100.0), y: None });

        let middle = Rect { x: 272.0, y: 389.0, width: 50.0, height: 20.0 };
        let (snapped, guides) = snap(middle, 0, PAGE, &[], 6.0);
        assert_eq!((snapped.x, snapped.y), (275.0, 390.0));
        assert_eq!((guides.x, guides.y), (Some(300.0), Some(400.0)));
    }

    #[test]
    fn nothing_leaves_the_page() {
        let area = Rect { x: -40.0, y: 790.0, width: 50.0, height: 20.0 };
        let (snapped, guides) = snap(area, 0, PAGE, &[], 6.0);
        assert_eq!((snapped.x, snapped.bottom()), (0.0, 800.0));
        assert_eq!(guides.x, None);
    }
}
