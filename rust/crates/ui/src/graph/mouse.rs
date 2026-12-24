//! What the mouse does on the graph (Swift: WorkspaceGraphInputOverlay.swift).

use super::scene::{Scene, now};
use crate::browser;
use graph::Point;
use leptos::{ev, prelude::*};

/// A dot has to be pulled this far before it moves. A click must not change its place.
const THRESHOLD: f64 = 4.0;
/// The most that one turn of the wheel zooms.
const MOST_ZOOM: f64 = 40.0;
/// Whoever holds still before letting go does not push.
const STILL: f64 = 0.08;
/// In pixels for each second. Browsers may report two moves at almost the same moment, which looks endlessly fast.
const TOP_THROW: f64 = 3_000.0;

#[derive(Clone, Copy)]
enum Grip {
    Dot { index: usize, start: Point, has_moved: bool },
    Background { last: Point, time: f64, speed: Point },
}

#[derive(Clone, Copy)]
pub struct Mouse {
    scene: Scene,
    grip: StoredValue<Option<Grip>>,
    pub is_holding: RwSignal<bool>,
}

impl Mouse {
    pub fn new(scene: Scene) -> Self {
        Self { scene, grip: StoredValue::new(None), is_holding: RwSignal::new(false) }
    }

    pub fn press(self, event: &ev::PointerEvent) {
        if event.button() != 0 {
            return;
        }
        browser::capture_pointer(event);
        let point = self.scene.point(event);
        let hit = self.scene.stage.try_update_value(|stage| stage.dot_at(point)).flatten();
        self.grip.set_value(Some(match hit {
            Some(index) => Grip::Dot { index, start: point, has_moved: false },
            None => {
                self.scene.change(|stage| {
                    stage.select(None);
                    stage.begin_pan();
                });
                self.is_holding.set(true);
                Grip::Background { last: point, time: now(), speed: Point::ZERO }
            }
        }));
    }

    pub fn moved(self, event: &ev::PointerEvent) {
        let point = self.scene.point(event);
        let next = match self.grip.get_value() {
            None => return self.scene.change(|stage| stage.hover(point)),
            Some(Grip::Dot { index, start, has_moved }) => {
                let moves = has_moved || (point - start).length() >= THRESHOLD;
                if moves {
                    self.is_holding.set(true);
                    self.scene.change(|stage| {
                        if !has_moved {
                            stage.grab(index, point, now());
                        }
                        stage.pull(point);
                    });
                }
                Grip::Dot { index, start, has_moved: moves }
            }
            Some(Grip::Background { last, time, speed }) => {
                let by = point - last;
                let speed = speed * 0.45 + by / (now() - time).max(0.004) * 0.55;
                self.scene.change(|stage| stage.pan(by));
                Grip::Background { last: point, time: now(), speed }
            }
        };
        self.grip.set_value(Some(next));
    }

    pub fn release(self, event: &ev::PointerEvent) {
        self.is_holding.set(false);
        match self.grip.try_update_value(Option::take).flatten() {
            Some(Grip::Dot { has_moved: true, .. }) => self.scene.change(graph::Stage::let_go),
            Some(Grip::Dot { index, .. }) => {
                self.scene.change(|stage| stage.select(Some(index)));
                let node = self.scene.stage.with_value(|stage| stage.snapshot.nodes.get(index).cloned());
                if let Some(node) = node.filter(|_| event.type_() == "pointerup") {
                    self.scene.open(&node, event.ctrl_key() || event.meta_key());
                }
            }
            Some(Grip::Background { time, speed, .. }) => {
                let speed = if now() - time < STILL { speed } else { Point::ZERO };
                self.scene.change(|stage| stage.end_pan(speed.limited(TOP_THROW)));
            }
            None => {}
        }
        let point = self.scene.point(event);
        self.scene.change(|stage| stage.hover(point));
    }

    pub fn leave(self) {
        if self.grip.with_value(Option::is_none) {
            self.scene.change(graph::Stage::leave);
        }
    }

    /// Twice on the background shows everything.
    pub fn press_twice(self, event: &ev::MouseEvent) {
        let point = self.scene.point(event);
        self.scene.change(|stage| {
            if stage.dot_at(point).is_none() {
                stage.fit(Some(now()));
            }
        });
    }

    /// Moves the view. With Ctrl, it zooms.
    pub fn turn(self, event: &ev::WheelEvent) {
        event.prevent_default();
        let unit = if event.delta_mode() == web_sys::WheelEvent::DOM_DELTA_PIXEL { 1.0 } else { 24.0 };
        let by = Point::new(event.delta_x(), event.delta_y()) * -unit;
        let point = self.scene.point(event);
        if event.ctrl_key() || event.meta_key() {
            // One click of a wheel is much more than a little push on a touchpad.
            let turn = if by.y.abs() >= 80.0 { by.y * 0.2 } else { by.y };
            let factor = (turn.clamp(-MOST_ZOOM, MOST_ZOOM) * 0.012).exp();
            self.scene.change(|stage| stage.zoom(factor, point, 0.0));
        } else {
            let by = if event.shift_key() && by.x == 0.0 { Point::new(by.y, 0.0) } else { by };
            self.scene.change(|stage| stage.pan(by));
        }
    }
}
