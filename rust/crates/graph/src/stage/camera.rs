//! Moving the view.

use super::Stage;
use crate::Point;

/// Around all dots, when everything is shown.
const PADDING: f64 = 80.0;

impl Stage {
    /// Brings everything into view: slowly from a moment on, or at once.
    pub fn fit(&mut self, from: Option<f64>) {
        self.leave();
        let (pan, zoom) = self.view_of_all();
        match from {
            Some(now) => self.motion.camera.fly_to(pan, zoom, now),
            None => self.motion.camera.jump_to(pan, zoom),
        }
        self.motion.is_active = true;
    }

    fn view_of_all(&self) -> (Point, f64) {
        let endless = Point::new(f64::INFINITY, f64::INFINITY);
        let mut corners = (endless, endless * -1.0);
        for (place, radius) in self.motion.shown.iter().zip(&self.radii) {
            corners.0 = Point::new(corners.0.x.min(place.x - radius), corners.0.y.min(place.y - radius));
            corners.1 = Point::new(corners.1.x.max(place.x + radius), corners.1.y.max(place.y + radius));
        }
        let (least, most) = corners;
        if !least.is_finite() {
            return (Point::ZERO, 1.0);
        }
        let share = |room: f64, span: f64| (room - 2.0 * PADDING).max(80.0) / span.max(60.0);
        let zoom = share(self.size.0, most.x - least.x).min(share(self.size.1, most.y - least.y)).clamp(0.1, 2.2);
        ((least + most) * (-0.5 * zoom), zoom)
    }

    /// The hand holds the background.
    pub fn begin_pan(&mut self) {
        self.leave();
        self.motion.camera.stop();
        self.has_moved_camera = true;
    }

    pub fn pan(&mut self, by: Point) {
        self.leave();
        self.has_moved_camera = true;
        self.motion.camera.move_by(by);
    }

    pub fn end_pan(&mut self, speed: Point) {
        self.motion.camera.let_go(speed);
        self.motion.is_active = true;
    }

    /// `glide` is how fast it zooms on by itself.
    pub fn zoom(&mut self, factor: f64, around: Point, glide: f64) {
        self.leave();
        self.has_moved_camera = true;
        self.motion.camera.zoom_by(factor, around, self.size);
        if glide.abs() > 0.05 {
            self.motion.camera.glide_zoom(glide, around);
            self.motion.is_active = true;
        }
    }
}
