//! Groups dots that are far away, so that thousands of them can push each other (Barnes and Hut).

use super::forces::{apart, push};
use crate::Point;

/// Groups that look smaller than this from where a dot is count as one.
const SMALL_SQUARED: f64 = 0.49;
const DEEPEST: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq)]
enum Content {
    Nothing,
    Dot(usize),
    /// The first of four smaller squares, which follow each other.
    Squares(usize),
}

#[derive(Clone, Copy, Debug)]
struct Square {
    middle: Point,
    /// From one side to the other.
    size: f64,
    weight: f64,
    /// The places of all dots inside, times their weights.
    sum: Point,
    content: Content,
}

impl Square {
    const fn new(middle: Point, size: f64) -> Self {
        Self { middle, size, weight: 0.0, sum: Point::ZERO, content: Content::Nothing }
    }

    fn quarter_of(&self, place: Point) -> usize {
        usize::from(place.x >= self.middle.x) + 2 * usize::from(place.y >= self.middle.y)
    }
}

pub struct Tree {
    squares: Vec<Square>,
}

impl Tree {
    pub fn of(places: &[Point], weights: &[f64]) -> Self {
        let first = places.first().copied().unwrap_or_default();
        let (least, most) = places.iter().fold((first, first), |(least, most), place| {
            (
                Point::new(least.x.min(place.x), least.y.min(place.y)),
                Point::new(most.x.max(place.x), most.y.max(place.y)),
            )
        });
        let size = (most.x - least.x).max(most.y - least.y).max(40.0) + 40.0;
        let mut tree = Self { squares: vec![Square::new((least + most) / 2.0, size)] };
        for (index, place) in places.iter().enumerate() {
            tree.add(index, *place, places, weights);
        }
        tree
    }

    fn add(&mut self, index: usize, place: Point, places: &[Point], weights: &[f64]) {
        // Whoever was in the square first moves down with the new one.
        let mut going = vec![(index, place, 0, 0)];
        while let Some((index, place, square, depth)) = going.pop() {
            let here = &mut self.squares[square];
            here.weight += weights[index];
            here.sum += place * weights[index];
            if here.content == Content::Nothing {
                here.content = Content::Dot(index);
                continue;
            }
            if depth >= DEEPEST || here.size < 0.05 {
                continue;
            }
            if let Content::Dot(before) = here.content {
                let quarter = here.quarter_of(places[before]);
                let first = self.split(square);
                going.push((before, places[before], first + quarter, depth + 1));
            }
            let here = &self.squares[square];
            if let Content::Squares(first) = here.content {
                going.push((index, place, first + here.quarter_of(place), depth + 1));
            }
        }
    }

    fn split(&mut self, square: usize) -> usize {
        let Square { middle, size, .. } = self.squares[square];
        let first = self.squares.len();
        for (x, y) in [(-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)] {
            self.squares.push(Square::new(middle + Point::new(x, y) * size, size / 2.0));
        }
        self.squares[square].content = Content::Squares(first);
        first
    }

    /// The push of all others on a dot, before the general strength.
    pub fn push(&self, index: usize, place: Point, weight: f64) -> Point {
        let mut sum = Point::ZERO;
        let mut open = vec![0];
        while let Some(number) = open.pop() {
            let square = &self.squares[number];
            if square.weight <= 0.0 || square.content == Content::Dot(index) {
                continue;
            }
            let mut way = place - square.sum / square.weight;
            let squared = way.length_squared();
            match square.content {
                Content::Squares(first) if square.size * square.size >= SMALL_SQUARED * squared => {
                    open.extend(first..first + 4);
                }
                _ => {
                    if squared < 0.0001 {
                        way = apart(index, number);
                    }
                    sum += push(way) * (square.weight * (0.5 + 0.5 * weight));
                }
            }
        }
        sum
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn groups_push_almost_like_each_dot_would() {
        let places: Vec<_> = (0..400).map(|index| Point::at_angle(f64::from(index), f64::from(index) * 3.0)).collect();
        let weights = vec![1.0; places.len()];
        let tree = Tree::of(&places, &weights);
        for index in [0, 57, 399] {
            let others = places.iter().enumerate().filter(|(other, _)| *other != index);
            let exact = others.fold(Point::ZERO, |sum, (_, other)| sum + push(places[index] - *other));
            let grouped = tree.push(index, places[index], 1.0);
            assert!((exact - grouped).length() < exact.length() * 0.15 + 1e-4, "{exact:?} is not {grouped:?}");
        }
    }

    #[test]
    fn dots_in_one_place_do_not_split_forever() {
        let places = vec![Point::new(3.0, 3.0); 20];
        assert!(Tree::of(&places, &[1.0; 20]).push(0, places[0], 1.0).is_finite());
    }
}
