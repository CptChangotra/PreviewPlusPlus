//! Where dots start that have no place yet: linked ones in a spiral, lonely ones in a ring around it.

use crate::{GOLDEN_ANGLE, Point, sizes::radius};
use std::f64::consts::TAU;

const SPIRAL: f64 = 24.0;

pub struct Seed<'a> {
    pub id: &'a str,
    pub links: usize,
    /// The place it had the last time.
    pub known: Option<Point>,
    /// The place of something that it is linked to.
    pub neighbor: Option<Point>,
}

/// `farthest` is how far from the middle the saved places reach.
pub fn places(seeds: &[Seed<'_>], farthest: f64) -> Vec<Point> {
    let new = |is_linked: bool| seeds.iter().filter(move |seed| seed.known.is_none() && (seed.links > 0) == is_linked);
    let (linked, lonely) = (new(true).count(), new(false).count().max(1));
    let extent = if linked == 0 { farthest } else { (SPIRAL * (linked as f64).sqrt()).max(90.0) };
    let ring = if extent > 0.0 { extent + 95.0 } else { 55.0 } + (lonely as f64).sqrt() * 12.0;
    let (mut in_spiral, mut in_ring) = (0, 0);
    let place = |seed: &Seed<'_>| {
        if let Some(known) = seed.known {
            return known;
        }
        let turn = if seed.links > 0 { &mut in_spiral } else { &mut in_ring };
        let rank = f64::from(std::mem::replace(turn, *turn + 1));
        if let Some(neighbor) = seed.neighbor {
            // The others need not move for it.
            let angle = (hash(seed.id) % 360) as f64;
            neighbor + Point::at_angle(angle.to_radians(), 66.0 + radius(seed.links))
        } else if seed.links > 0 {
            Point::at_angle(rank * GOLDEN_ANGLE, SPIRAL * (rank + 1.0).sqrt())
        } else if seeds.len() == 1 {
            Point::ZERO
        } else {
            let jitter = (hash(seed.id) % 29) as f64 - 14.0;
            Point::at_angle(rank / lonely as f64 * TAU, (ring + jitter).max(20.0))
        }
    };
    seeds.iter().map(place).collect()
}

/// Spreads names evenly, and the same way every time (FNV-1a).
fn hash(name: &str) -> u64 {
    name.bytes().fold(14_695_981_039_346_656_037, |hash, byte| (hash ^ u64::from(byte)).wrapping_mul(1_099_511_628_211))
}
