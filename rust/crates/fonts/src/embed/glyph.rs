//! One outline in the form that TrueType stores.

use super::tables::Writer;
use kurbo::{BezPath, CubicBez, ParamCurve, PathEl, Point};

/// How far a curve may be off, in units of the font. Nobody sees half a unit.
const ACCURACY: f64 = 0.5;
const ON_CURVE: u8 = 0x01;
/// Contours of variable fonts may overlap each other.
const OVERLAPS: u8 = 0x40;

pub struct Glyph {
    pub bytes: Vec<u8>,
    pub bounds: [i16; 4],
    pub points: u16,
    pub contours: u16,
}

type Contour = Vec<((i16, i16), bool)>;

impl Glyph {
    pub fn of(path: &BezPath) -> Self {
        let contours = contours_of(path);
        let points: Vec<_> = contours.iter().flatten().collect();
        if points.is_empty() {
            return Self { bytes: Vec::new(), bounds: [0; 4], points: 0, contours: 0 };
        }
        let xs = || points.iter().map(|((x, _), _)| *x);
        let ys = || points.iter().map(|((_, y), _)| *y);
        let least = |values: &mut dyn Iterator<Item = i16>| values.min().unwrap_or(0);
        let most = |values: &mut dyn Iterator<Item = i16>| values.max().unwrap_or(0);
        let bounds = [least(&mut xs()), least(&mut ys()), most(&mut xs()), most(&mut ys())];

        let mut out = Writer::default();
        out.i16(contours.len() as i16);
        out.i16s(&bounds);
        let mut end = 0;
        for contour in &contours {
            end += contour.len();
            out.u16((end - 1) as u16);
        }
        // No hints.
        out.u16(0);
        for (index, (_, is_on)) in points.iter().enumerate() {
            let overlap = if index == 0 { OVERLAPS } else { 0 };
            out.0.push(overlap | if *is_on { ON_CURVE } else { 0 });
        }
        // Each number is the way from the one before.
        for values in [xs().collect::<Vec<_>>(), ys().collect()] {
            let mut before = 0;
            for value in values {
                out.i16(value.wrapping_sub(before));
                before = value;
            }
        }
        out.0.resize(out.0.len().next_multiple_of(4), 0);
        Self { bytes: out.0, bounds, points: points.len() as u16, contours: contours.len() as u16 }
    }
}

fn contours_of(path: &BezPath) -> Vec<Contour> {
    let round = |point: Point| (point.x.round() as i16, point.y.round() as i16);
    let mut contours: Vec<Contour> = Vec::new();
    let mut last = Point::ZERO;
    for element in path.elements() {
        if let PathEl::MoveTo(point) = element {
            contours.push(vec![(round(*point), true)]);
            last = *point;
            continue;
        }
        let Some(contour) = contours.last_mut() else { continue };
        match element {
            PathEl::MoveTo(_) | PathEl::ClosePath => continue,
            PathEl::LineTo(to) => contour.push((round(*to), true)),
            PathEl::QuadTo(control, to) => contour.extend([(round(*control), false), (round(*to), true)]),
            PathEl::CurveTo(a, b, to) => {
                for (_, _, quad) in CubicBez::new(last, *a, *b, *to).to_quads(ACCURACY) {
                    contour.extend([(round(quad.p1), false), (round(quad.eval(1.0)), true)]);
                }
            }
        }
        last = element.end_point().unwrap_or(last);
    }
    for contour in &mut contours {
        // Contours close by themselves.
        if contour.len() > 1 && contour.first() == contour.last() {
            contour.pop();
        }
    }
    contours.retain(|contour| contour.len() > 1);
    contours
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_square_has_four_points() {
        let mut path = BezPath::new();
        path.move_to((0.0, 0.0));
        path.line_to((100.0, 0.0));
        path.line_to((100.0, 100.0));
        path.line_to((0.0, 100.0));
        path.line_to((0.0, 0.0));
        path.close_path();
        let glyph = Glyph::of(&path);
        assert_eq!((glyph.points, glyph.contours, glyph.bounds), (4, 1, [0, 0, 100, 100]));
        assert!(Glyph::of(&BezPath::new()).bytes.is_empty());
    }

    #[test]
    fn round_curves_become_simpler_ones() {
        let mut path = BezPath::new();
        path.move_to((0.0, 0.0));
        path.curve_to((0.0, 500.0), (500.0, 1000.0), (1000.0, 1000.0));
        path.close_path();
        let contour = &contours_of(&path)[0];
        assert!(contour.len() >= 5 && contour.last().unwrap().0 == (1000, 1000));
    }
}
