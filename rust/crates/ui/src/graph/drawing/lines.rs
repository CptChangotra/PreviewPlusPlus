//! The links, and the sparks that run along them.

use super::{
    Picture,
    colors::{between, css},
};
use std::f64::consts::PI;

const MOST_SPARKS: usize = 48;

impl Picture<'_> {
    pub(super) fn lines(&self) {
        let (stage, colors) = (self.stage, &self.colors);
        let (frame, motion) = (&stage.frame, &stage.motion);
        let base = match (self.paint.has_contrast, colors.is_dark) {
            (true, _) => 0.48,
            (_, true) => 0.25,
            _ => 0.22,
        };
        let strongest = if self.paint.has_contrast { 1.0 } else { 0.70 };
        let mut sparks = MOST_SPARKS;
        for (&(a, b), &lit) in stage.snapshot.edges.iter().zip(&motion.lit) {
            let (from, to) = (frame.centers[a], frame.centers[b]);
            if !self.is_visible(from.towards(to, 0.5), (to - from).length() / 2.0 + 40.0) {
                continue;
            }
            let dimmed = base * motion.brightness[a].min(motion.brightness[b]);
            self.pen.begin_path();
            self.pen.move_to(from.x, from.y);
            self.pen.line_to(to.x, to.y);
            let color = css(between(colors.link, colors.accent, lit));
            self.stroke(&color, dimmed + (strongest - dimmed) * lit, 1.0 + 0.75 * lit);

            let hovered = stage.hovered.filter(|hovered| (*hovered == a || *hovered == b) && sparks > 0);
            if let (Some(pulse), Some(hovered)) = (motion.pulse, hovered) {
                let spot = from.towards(to, if hovered == a { pulse } else { 1.0 - pulse });
                let strength = (PI * pulse).sin();
                self.circle(spot, 4.0);
                self.fill(&css(colors.accent), 0.35 * strength);
                self.circle(spot, 2.0);
                self.fill(&css(if colors.is_dark { colors.name } else { colors.accent }), strength);
                sparks -= 1;
            }
        }
    }
}
