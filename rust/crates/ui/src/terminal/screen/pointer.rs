//! Clicks, drags and the wheel. They select text, unless a program wants to hear about them.

use super::{
    selection::{Selection, Unit},
    view::View,
};
use leptos::{ev, leptos_dom::helpers::IntervalHandle, prelude::*};
use std::time::Duration;
use terminal::{
    Modes, MouseMode, Position,
    keys::{self, Held, MouseAction},
};

/// How often the view scrolls while a drag is above or below it.
const AUTOSCROLL: Duration = Duration::from_millis(50);
/// A wheel that spins freely must not send more keys at once than a program can take.
const MOST_STEPS: usize = 20;

/// What the pointer is doing.
#[derive(Clone, Copy, Default)]
pub struct Pointer {
    /// It selects.
    is_selecting: bool,
    /// A program heard that a button is down.
    is_reported: bool,
    autoscroll: Option<IntervalHandle>,
    /// The part of a line that the wheel has turned.
    turned: f64,
}

impl View {
    pub fn pressed(self, event: &ev::MouseEvent) {
        // The keyboard stays where it belongs.
        event.prevent_default();
        self.app.focus_terminal();
        if event.button() != 0 {
            return;
        }
        let at = place(event);
        if event.ctrl_key() {
            let Position { line, column } = self.position(at, false);
            return self.follow(line, column);
        }
        if let Some(modes) = self.reports(event) {
            self.selection.set(None);
            self.pointer.update_value(|pointer| pointer.is_reported = true);
            return self.report(event, 0, MouseAction::Press, modes);
        }
        let unit = Unit::of_clicks(event.detail());
        let at = self.position(at, unit == Unit::Character);
        let before = self.selection.get_untracked().filter(|_| event.shift_key());
        let selection = self.shell.read(|screen| match before {
            Some(before) => before.resumed(at, unit).extended(at, screen),
            None => Selection::begin(at, unit, screen),
        });
        self.selection.set(Some(selection));
        self.is_by_character.set_value(unit == Unit::Character);
        self.pointer.update_value(|pointer| pointer.is_selecting = true);
    }

    pub fn moved(self, event: &ev::PointerEvent) {
        let Pointer { is_selecting, is_reported, .. } = self.pointer.get_value();
        if !is_selecting {
            let Some(modes) = self.reports(event) else { return };
            return match modes.mouse {
                MouseMode::Drag | MouseMode::Move if is_reported => self.report(event, 0, MouseAction::Move, modes),
                MouseMode::Move => self.report(event, 3, MouseAction::Move, modes),
                _ => {}
            };
        }
        let at = place(event);
        self.extend(at);
        self.stop_scrolling();
        let step = if at.1 < 0.0 { 1 } else { -1 };
        if at.1 < 0.0 || at.1 > self.size.get_untracked().1 {
            let scroll = move || {
                self.scroll(step);
                self.extend(at);
            };
            let autoscroll = set_interval_with_handle(scroll, AUTOSCROLL).ok();
            self.pointer.update_value(|pointer| pointer.autoscroll = autoscroll);
        }
    }

    pub fn released(self, event: &ev::PointerEvent) {
        self.stop_scrolling();
        let before = self.pointer.try_update_value(std::mem::take).unwrap_or_default();
        if before.is_reported {
            self.report(event, 0, MouseAction::Release, self.shell.read(|screen| screen.modes()));
        }
    }

    pub fn stop_scrolling(self) {
        if let Some(Some(handle)) = self.pointer.try_update_value(|pointer| pointer.autoscroll.take()) {
            handle.clear();
        }
    }

    pub fn wheel(self, event: &ev::WheelEvent) {
        event.prevent_default();
        // Ctrl with the wheel is for zooming, which the terminal leaves to its keys.
        if event.ctrl_key() {
            return;
        }
        let height = self.metrics.with_untracked(|metrics| metrics.height).max(1.0);
        let lines = match event.delta_mode() {
            ev::WheelEvent::DOM_DELTA_PIXEL => -event.delta_y() / height,
            _ => -event.delta_y(),
        };
        let turned = self.pointer.with_value(|pointer| pointer.turned) + lines;
        self.pointer.update_value(|pointer| pointer.turned = turned.fract());
        let lines = turned.trunc() as isize;
        if lines == 0 {
            return;
        }
        let steps = lines.unsigned_abs().min(MOST_STEPS);
        let (modes, is_alternate) = self.shell.read(|screen| (screen.modes(), screen.is_alternate()));
        if modes.mouse != MouseMode::Off && !event.shift_key() {
            let button = if lines > 0 { 64 } else { 65 };
            (0..steps).for_each(|_| self.report(event, button, MouseAction::Press, modes));
        } else if is_alternate && modes.alternate_scroll {
            // Pagers and editors have no scrollback here, so the wheel moves them as the arrow keys do.
            let key = if lines > 0 { "ArrowUp" } else { "ArrowDown" };
            let bytes = keys::key(key, Held::default(), modes).unwrap_or_default();
            self.shell.send(bytes.repeat(steps));
        } else {
            self.scroll(lines);
        }
    }

    fn extend(self, at: (f64, f64)) {
        let to = self.position(at, self.is_by_character.get_value());
        let Some(before) = self.selection.get_untracked() else { return };
        let next = self.shell.read(|screen| before.extended(to, screen));
        if next != before {
            self.selection.set(Some(next));
        }
    }

    /// The modes of a program that wants the mouse. Shift and Alt select text even there.
    fn reports(self, event: &ev::MouseEvent) -> Option<Modes> {
        let modes = self.shell.read(|screen| screen.modes());
        let is_wanted = modes.mouse != MouseMode::Off && !event.shift_key() && !event.alt_key();
        is_wanted.then_some(modes)
    }

    fn report(self, event: &ev::MouseEvent, button: u8, action: MouseAction, modes: Modes) {
        let (column, row) = self.cell(place(event));
        let held = Held { shift: event.shift_key(), alt: event.alt_key(), ctrl: event.ctrl_key() };
        self.shell.send(keys::mouse(button, action, column, row, held, modes));
    }

    /// The column and row on screen under a point.
    fn cell(self, at: (f64, f64)) -> (usize, usize) {
        let (column, row) = self.metrics.with_untracked(|metrics| metrics.at(at));
        let (columns, rows) = self.shell.read(|screen| (screen.columns(), screen.rows()));
        // Below zero becomes zero.
        ((column as usize).min(columns - 1), (row as usize).min(rows - 1))
    }

    /// The character at a point, or with `between` the nearest gap between two of them.
    fn position(self, at: (f64, f64), between: bool) -> Position {
        let column = self.metrics.with_untracked(|metrics| metrics.at(at)).0;
        let column = if between { column.round() } else { column.floor() };
        let (_, row) = self.cell(at);
        let above = self.shell.above.get_untracked();
        self.shell.read(|screen| Position {
            line: screen.screen_start().saturating_sub(above) + row,
            column: (column as usize).min(screen.columns()),
        })
    }
}

fn place(event: &ev::MouseEvent) -> (f64, f64) {
    (f64::from(event.offset_x()), f64::from(event.offset_y()))
}
