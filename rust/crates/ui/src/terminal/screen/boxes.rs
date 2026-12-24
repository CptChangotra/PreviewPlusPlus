//! Frames, bars and the arrows of prompts. They are drawn as shapes so they meet from cell to cell,
//! which the letters of a font do not at every size.

use web_sys::CanvasRenderingContext2d;

/// Where a character goes, in pixels.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Area {
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

impl Area {
    pub fn fill(self, pen: &CanvasRenderingContext2d) {
        pen.fill_rect(self.left, self.top, self.width, self.height);
    }

    fn middle(self) -> (f64, f64) {
        (self.left + self.width / 2.0, self.top + self.height / 2.0)
    }

    /// A part of it, measured in its own width and height.
    fn part(self, (left, top, width, height): (f64, f64, f64, f64)) -> Self {
        Self {
            left: self.left + self.width * left,
            top: self.top + self.height * top,
            width: self.width * width,
            height: self.height * height,
        }
    }
}

/// Draws the character in the pen's colours, if it is one of these.
pub fn draw(pen: &CanvasRenderingContext2d, character: char, area: Area) -> bool {
    match character {
        '\u{256D}'..='\u{2570}' => corner(pen, character, area),
        '\u{E0B0}' | '\u{E0B2}' | '\u{E0B4}' | '\u{E0B6}' => separator(pen, character, area),
        _ => match areas(character, area) {
            Some(areas) => areas.into_iter().for_each(|area| area.fill(pen)),
            None => return false,
        },
    }
    true
}

/// What to fill for bars and for straight frames.
fn areas(character: char, area: Area) -> Option<Vec<Area>> {
    let code = u32::from(character);
    let eighths = |count: u32| f64::from(count) / 8.0;
    let one = |part| Some(vec![area.part(part)]);
    match character {
        '\u{2500}'..='\u{257F}' => arms(character).map(|arms| lines(arms, area)),
        '▀' => one((0.0, 0.0, 1.0, 0.5)),
        '▁'..='█' => one((0.0, 1.0 - eighths(code - 0x2580), 1.0, eighths(code - 0x2580))),
        '▉'..='▏' => one((0.0, 0.0, eighths(0x2590 - code), 1.0)),
        '▐' => one((0.5, 0.0, 0.5, 1.0)),
        '▔' => one((0.0, 0.0, 1.0, 0.125)),
        '▕' => one((0.875, 0.0, 0.125, 1.0)),
        '▖'..='▟' => {
            // Upper left, upper right, lower left, lower right.
            const QUARTERS: [u8; 10] = [0b0010, 0b0001, 0b1000, 0b1011, 0b1001, 0b1110, 0b1101, 0b0100, 0b0110, 0b0111];
            let bits = QUARTERS[(code - 0x2596) as usize];
            let places = [(8, 0.0, 0.0), (4, 0.5, 0.0), (2, 0.0, 0.5), (1, 0.5, 0.5)];
            let filled = places.into_iter().filter(|(bit, ..)| bits & bit != 0);
            Some(filled.map(|(_, left, top)| area.part((left, top, 0.5, 0.5))).collect())
        }
        _ => None,
    }
}

/// Lines from the middle to the edges.
#[derive(Clone, Copy)]
struct Arms {
    left: bool,
    right: bool,
    up: bool,
    down: bool,
    thickness: f64,
}

fn arms(character: char) -> Option<Arms> {
    let (directions, thickness) = match character {
        '─' => ("lr", 1.0),
        '━' => ("lr", 2.0),
        '│' => ("ud", 1.0),
        '┃' => ("ud", 2.0),
        '┌' => ("rd", 1.0),
        '┐' => ("ld", 1.0),
        '└' => ("ru", 1.0),
        '┘' => ("lu", 1.0),
        '├' => ("rud", 1.0),
        '┤' => ("lud", 1.0),
        '┬' => ("lrd", 1.0),
        '┴' => ("lru", 1.0),
        '┼' => ("lrud", 1.0),
        _ => return None,
    };
    let has = |direction| directions.contains(direction);
    Some(Arms { left: has('l'), right: has('r'), up: has('u'), down: has('d'), thickness })
}

fn lines(arms: Arms, area: Area) -> Vec<Area> {
    let Arms { left, right, up, down, thickness } = arms;
    let (x, y) = area.middle();
    let (x, y) = ((x - thickness / 2.0).floor(), (y - thickness / 2.0).floor());
    let (end, bottom) = (area.left + area.width, area.top + area.height);
    let mut lines = Vec::new();
    if left || right {
        let from = if left { area.left } else { x };
        let to = if right { end } else { x + thickness };
        lines.push(Area { left: from, top: y, width: to - from, height: thickness });
    }
    if up || down {
        // Where it meets the line across, nothing is painted twice. It would show in faint text.
        let from = if up { area.top } else { y + thickness };
        let to = if down { bottom } else { y };
        lines.push(Area { left: x, top: from, width: thickness, height: to - from });
    }
    lines
}

fn corner(pen: &CanvasRenderingContext2d, character: char, area: Area) {
    let (x, y) = area.middle();
    let (x, y) = ((x - 0.5).floor() + 0.5, (y - 0.5).floor() + 0.5);
    let goes_right = matches!(character, '╭' | '╰');
    let goes_down = matches!(character, '╭' | '╮');
    let radius = area.left + area.width - x;
    let (across, along) = (if goes_right { radius } else { -radius }, if goes_down { radius } else { -radius });
    pen.begin_path();
    pen.move_to(x, if goes_down { area.top + area.height } else { area.top });
    pen.line_to(x, y + along);
    let end = if goes_right { area.left + area.width } else { area.left };
    pen.bezier_curve_to(x, y + along * 0.45, x + across * 0.45, y, end, y);
    pen.set_line_width(1.0);
    pen.stroke();
}

/// The arrows and half circles between the parts of a prompt.
fn separator(pen: &CanvasRenderingContext2d, character: char, area: Area) {
    let points_right = matches!(character, '\u{E0B0}' | '\u{E0B4}');
    let (left, right) = (area.left, area.left + area.width);
    let (base, tip) = if points_right { (left, right) } else { (right, left) };
    let (_, middle) = area.middle();
    let bottom = area.top + area.height;
    pen.begin_path();
    pen.move_to(base, area.top);
    if matches!(character, '\u{E0B0}' | '\u{E0B2}') {
        pen.line_to(tip, middle);
    } else {
        // Two quarter ellipses.
        const ROUND: f64 = 0.5523;
        let (across, along) = ((tip - base) * ROUND, area.height / 2.0 * ROUND);
        pen.bezier_curve_to(base + across, area.top, tip, middle - along, tip, middle);
        pen.bezier_curve_to(tip, middle + along, base + across, bottom, base, bottom);
    }
    pen.line_to(base, bottom);
    pen.close_path();
    pen.fill();
}

#[cfg(test)]
mod tests {
    use super::*;

    const CELL: Area = Area { left: 10.0, top: 20.0, width: 8.0, height: 16.0 };

    fn of(character: char) -> Vec<(f64, f64, f64, f64)> {
        let areas = areas(character, CELL).unwrap();
        areas.into_iter().map(|area| (area.left, area.top, area.width, area.height)).collect()
    }

    #[test]
    fn bars_fill_their_part_of_the_cell() {
        assert_eq!(of('█'), [(10.0, 20.0, 8.0, 16.0)]);
        assert_eq!(of('▄'), [(10.0, 28.0, 8.0, 8.0)]);
        assert_eq!(of('▌'), [(10.0, 20.0, 4.0, 16.0)]);
        assert_eq!(of('▚'), [(10.0, 20.0, 4.0, 8.0), (14.0, 28.0, 4.0, 8.0)]);
    }

    #[test]
    fn lines_reach_the_neighbours_and_never_overlap() {
        assert_eq!(of('─'), [(10.0, 27.0, 8.0, 1.0)]);
        assert_eq!(of('│'), [(13.0, 20.0, 1.0, 16.0)]);
        assert_eq!(of('┌'), [(13.0, 27.0, 5.0, 1.0), (13.0, 28.0, 1.0, 8.0)]);
        assert_eq!(of('┘'), [(10.0, 27.0, 4.0, 1.0), (13.0, 20.0, 1.0, 7.0)]);
    }

    #[test]
    fn everything_else_is_left_to_the_font() {
        for character in ['a', '╬', '░', '\u{E0A0}'] {
            assert_eq!(areas(character, CELL), None, "{character}");
        }
    }
}
