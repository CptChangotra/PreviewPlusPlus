//! The names of the dots, as many as there is room for.

use super::{Picture, colors::css};
use graph::{Point, Rect, place_label};
use std::cmp::Reverse;

/// Up to so many dots, all names are shown.
const FEW: usize = 150;
const MANY: usize = 2000;
const LINE: f64 = 13.5;
/// Longer names of the focused dot continue on a second line.
const WIDEST: f64 = 240.0;

struct Name {
    index: usize,
    /// The higher, the earlier it gets a place.
    rank: u8,
    strength: f64,
    is_focused: bool,
}

impl Picture<'_> {
    pub(super) fn names(&self, font: &str) {
        let mut names: Vec<Name> = (0..self.count()).filter_map(|index| self.name(index)).collect();
        names.sort_by_key(|name| Reverse((name.rank, self.stage.snapshot.nodes[name.index].links)));
        let mut taken = Vec::new();
        if self.focused.is_some() {
            // Names keep clear of the dots that matter now.
            let near = names.iter().take(48).filter(|name| name.rank >= 4);
            taken.extend(near.map(|name| {
                let side = 2.0 * (self.stage.frame.radii[name.index] + 2.0);
                Rect::around(self.stage.frame.centers[name.index], side, side)
            }));
        }
        self.pen.set_text_align("center");
        self.pen.set_text_baseline("middle");
        for name in names.iter().take(if self.count() > MANY { 120 } else { 300 }) {
            self.draw_name(name, font, &mut taken);
        }
    }

    /// Whether the name of a dot belongs into the picture at all.
    fn name(&self, index: usize) -> Option<Name> {
        let (stage, count) = (self.stage, self.count());
        let (center, radius) = (stage.frame.centers[index], stage.frame.radii[index]);
        if !self.is_visible(center, radius * 3.2) {
            return None;
        }
        let is_focused = self.focused == Some(index);
        let rank = if is_focused {
            5
        } else if self.is_neighbor(index) {
            4
        } else if self.current == Some(index) {
            3
        } else if stage.frame.matches[index] {
            2
        } else {
            u8::from(stage.hubs.contains(&index))
        };
        let is_close = count <= FEW || count <= MANY && stage.motion.names > 0.02;
        if rank == 0 && (!is_close || self.is_passed_over(index)) {
            return None;
        }
        if count > FEW && self.focused.is_some() && rank < 2 {
            return None;
        }
        let fade = if rank > 0 || count <= FEW { 1.0 } else { stage.motion.names };
        let strength = self.strength_of(index) * fade;
        (strength > 0.02).then_some(Name { index, rank, strength, is_focused })
    }

    fn draw_name(&self, name: &Name, font: &str, taken: &mut Vec<Rect>) {
        let (stage, pen) = (self.stage, self.pen);
        let Name { index, rank, strength, is_focused } = *name;
        pen.set_font(&format!("{} 11px {font}", if is_focused { 600 } else { 400 }));
        let label = if is_focused { &stage.snapshot.nodes[index].label } else { &stage.frame.names[index] };
        let (lines, width) = self.lines_of(label);
        let size = (width, LINE * lines.len() as f64);
        let radius = stage.frame.radii[index] + if is_focused { 7.0 } else { 0.0 };
        let must_fit = self.count() <= FEW || is_focused;
        let Some(place) = place_label(stage.frame.centers[index], radius, size, taken, must_fit) else { return };
        let mut middle = place.middle();
        if is_focused {
            let (width, height) = (place.width + 10.0, place.height + 6.0);
            middle = self.inside(middle, width, height);
            let badge = Rect::around(middle, width, height);
            self.rounded(badge, 6.0);
            self.fill(&self.colors.paper, 1.0);
            self.stroke(&css(self.colors.accent), 0.75, 1.0);
            taken.push(badge);
        } else {
            taken.push(place);
            if rank == 4 {
                self.rounded(place, 4.0);
                self.fill(&self.colors.paper, 0.94);
            }
        }
        let base = match (is_focused || self.paint.has_contrast, self.colors.is_dark) {
            (true, _) => 1.0,
            (_, true) => 0.70,
            _ => 0.74,
        };
        pen.set_global_alpha(base * strength);
        pen.set_fill_style_str(&css(self.colors.name));
        let first = middle.y - LINE * (lines.len() as f64 - 1.0) / 2.0;
        for (number, line) in lines.iter().enumerate() {
            let _ = pen.fill_text(line, middle.x, first + LINE * number as f64);
        }
    }

    /// Breaks a long name into two lines. Also returns how wide they are.
    fn lines_of(&self, label: &str) -> (Vec<String>, f64) {
        let width = |text: &str| self.pen.measure_text(text).map_or(0.0, |size| size.width());
        let most = WIDEST.min((self.paint.size.0 - 22.0).max(1.0));
        if width(label) <= most {
            return (vec![label.to_owned()], width(label));
        }
        let end = self.fitting(label, most);
        let end = label[..end].rfind(' ').filter(|space| *space > end / 2).unwrap_or(end);
        let (first, rest) = (label[..end].trim(), label[end..].trim());
        let second = if width(rest) <= most {
            rest.to_owned()
        } else {
            format!("{}…", &rest[..self.fitting(rest, most - width("…"))])
        };
        let widest = width(first).max(width(&second));
        (vec![first.to_owned(), second], widest)
    }

    /// Where a text has to end to be at most this wide.
    fn fitting(&self, text: &str, most: f64) -> usize {
        let width = |end: usize| self.pen.measure_text(&text[..end]).map_or(0.0, |size| size.width());
        text.char_indices().map(|(at, _)| at).take_while(|at| width(*at) <= most).last().unwrap_or(0)
    }

    /// Keeps a badge within the canvas.
    fn inside(&self, middle: Point, width: f64, height: f64) -> Point {
        let limit = |at: f64, size: f64, end: f64| {
            let (least, most) = (4.0 + size / 2.0, end - 4.0 - size / 2.0);
            at.min(most).max(least)
        };
        Point::new(limit(middle.x, width, self.paint.size.0), limit(middle.y, height, self.paint.size.1))
    }

    fn rounded(&self, rect: Rect, corner: f64) {
        self.pen.begin_path();
        let _ = self.pen.round_rect_with_f64(rect.left, rect.top, rect.width, rect.height, corner);
    }
}
