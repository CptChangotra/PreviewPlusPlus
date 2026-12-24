//! Which part of the graph is visible.

use crate::Point;

const LEAST: f64 = 0.1;
const MOST: f64 = 8.0;
/// How long the way to a view of everything takes, in seconds.
const FLIGHT: f64 = 0.30;

#[derive(Clone, Copy, Debug, PartialEq)]
struct Flight {
    from: (Point, f64),
    to: (Point, f64),
    start: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Camera {
    /// Where the middle of the graph is, from the middle of the canvas.
    pub pan: Point,
    pub zoom: f64,
    /// After letting go, it moves on for a while. In pixels for each second.
    glide: Point,
    zoom_glide: f64,
    zoom_around: Point,
    flight: Option<Flight>,
}

impl Default for Camera {
    fn default() -> Self {
        Self {
            pan: Point::ZERO,
            zoom: 1.0,
            glide: Point::ZERO,
            zoom_glide: 0.0,
            zoom_around: Point::ZERO,
            flight: None,
        }
    }
}

impl Camera {
    pub fn to_canvas(self, place: Point, size: (f64, f64)) -> Point {
        Point::new(size.0 / 2.0, size.1 / 2.0) + self.pan + place * self.zoom
    }

    pub fn to_graph(self, point: Point, size: (f64, f64)) -> Point {
        (point - Point::new(size.0 / 2.0, size.1 / 2.0) - self.pan) / self.zoom
    }

    pub fn stop(&mut self) {
        (self.glide, self.zoom_glide, self.flight) = (Point::ZERO, 0.0, None);
    }

    pub fn jump_to(&mut self, pan: Point, zoom: f64) {
        self.stop();
        (self.pan, self.zoom) = (pan, zoom);
    }

    pub fn fly_to(&mut self, pan: Point, zoom: f64, now: f64) {
        self.stop();
        self.flight = Some(Flight { from: (self.pan, self.zoom), to: (pan, zoom), start: now });
    }

    pub fn move_by(&mut self, by: Point) {
        self.flight = None;
        self.pan += by;
    }

    /// Moves on by itself, if it was fast enough.
    pub fn let_go(&mut self, speed: Point) {
        if speed.length() > 35.0 {
            self.glide = speed;
        }
    }

    /// The spot around which it zooms stays where it is.
    pub fn zoom_by(&mut self, factor: f64, around: Point, size: (f64, f64)) {
        self.flight = None;
        let zoom = (self.zoom * factor).clamp(LEAST, MOST);
        let place = self.to_graph(around, size);
        self.zoom = zoom;
        self.pan += around - self.to_canvas(place, size);
    }

    pub fn glide_zoom(&mut self, speed: f64, around: Point) {
        self.zoom_around = around;
        self.zoom_glide = (self.zoom_glide * 0.4 + speed).clamp(-4.0, 4.0);
    }

    /// Returns whether it still moves.
    pub fn advance(&mut self, now: f64, passed: f64, size: (f64, f64)) -> bool {
        let mut is_moving = false;
        if let Some(Flight { from, to, start }) = self.flight {
            let time = ((now - start) / FLIGHT).clamp(0.0, 1.0);
            let share = if time < 0.5 { 4.0 * time.powi(3) } else { 1.0 - (2.0 - 2.0 * time).powi(3) / 2.0 };
            self.pan = from.0.towards(to.0, share);
            self.zoom = from.1 + (to.1 - from.1) * share;
            if time < 1.0 { is_moving = true } else { self.flight = None }
        }
        if self.glide.x.abs().max(self.glide.y.abs()) > 4.0 {
            self.pan += self.glide * passed;
            self.glide = self.glide * 0.045_f64.powf(passed);
            is_moving = true;
        } else {
            self.glide = Point::ZERO;
        }
        if self.zoom_glide.abs() > 0.015 {
            self.zoom_by((self.zoom_glide * passed).exp(), self.zoom_around, size);
            self.zoom_glide *= 0.03_f64.powf(passed);
            is_moving = true;
        } else {
            self.zoom_glide = 0.0;
        }
        is_moving
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SIZE: (f64, f64) = (800.0, 600.0);

    #[test]
    fn zooming_keeps_the_spot_under_the_pointer() {
        let mut camera = Camera::default();
        camera.move_by(Point::new(30.0, -20.0));
        let spot = Point::new(500.0, 120.0);
        let before = camera.to_graph(spot, SIZE);
        camera.zoom_by(2.5, spot, SIZE);
        assert!((camera.to_graph(spot, SIZE) - before).length() < 1e-9);
        assert!((camera.to_canvas(before, SIZE) - spot).length() < 1e-9);
        camera.zoom_by(1000.0, spot, SIZE);
        assert_eq!(camera.zoom, MOST);
    }

    #[test]
    fn flights_and_glides_end() {
        let mut camera = Camera::default();
        camera.fly_to(Point::new(100.0, 0.0), 2.0, 5.0);
        assert!(camera.advance(5.1, 0.016, SIZE));
        assert!(camera.pan.x > 0.0 && camera.pan.x < 100.0);
        assert!(!camera.advance(5.4, 0.016, SIZE));
        assert_eq!((camera.pan, camera.zoom), (Point::new(100.0, 0.0), 2.0));

        camera.let_go(Point::new(600.0, 0.0));
        let frames = (0..600).take_while(|_| camera.advance(6.0, 0.016, SIZE)).count();
        assert!(frames > 10 && frames < 200);
        assert!(camera.pan.x > 150.0);
    }
}
