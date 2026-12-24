//! What a terminal and its shell say to each other besides what is typed and printed.

use serde::{Deserialize, Serialize};

/// Where a terminal is docked (Swift: TerminalPlacement).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TerminalPlacement {
    #[default]
    Bottom,
    Right,
}

impl TerminalPlacement {
    /// The order menus list them in.
    pub const ALL: [Self; 2] = [Self::Right, Self::Bottom];

    pub const fn title(self) -> &'static str {
        match self {
            Self::Right => "Dock on the Right",
            Self::Bottom => "Dock at the Bottom",
        }
    }

    /// Where letting go of the dragged terminal would put it. `None` leaves it where it is.
    pub fn drop_target(self, start: Place, at: Place, window: Place, right_width: f64) -> Option<Self> {
        // The header of the bottom panel already reaches into the right side, so a small slip moves nothing.
        if (at.0 - start.0).hypot(at.1 - start.1) < 40.0 {
            return None;
        }
        match self {
            Self::Bottom => (at.0 >= window.0 - right_width.min(window.0 / 4.0)).then_some(Self::Right),
            Self::Right => (at.0 < window.0 - right_width && at.1 > window.1 / 2.0).then_some(Self::Bottom),
        }
    }
}

/// How far something is from the left and from the top, or a width and a height.
type Place = (f64, f64);

/// How the terminal was left. Every later window starts like that.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct TerminalSettings {
    pub placement: TerminalPlacement,
    /// Its own width on the right, because a terminal needs more room than the tools.
    pub width: f64,
    pub height: f64,
    pub font_size: f64,
}

impl TerminalSettings {
    pub const MIN_WIDTH: f64 = 240.0;
    pub const MIN_HEIGHT: f64 = 120.0;
    pub const FONT_SIZE: f64 = 12.0;

    pub fn set_font_size(&mut self, size: f64) {
        self.font_size = size.clamp(8.0, 32.0);
    }

    /// The width it gets on the right: up to half the window, leaving the document's toolbar room
    /// beside a left island that is `left` wide.
    pub fn fitting_width(&self, window: f64, left: f64) -> f64 {
        let most = (window / 2.0).floor().min(window - left - 460.0);
        self.width.max(Self::MIN_WIDTH).min(most.max(Self::MIN_WIDTH))
    }

    /// The height it gets at the bottom, in a window of this height.
    pub fn fitting_height(&self, window: f64) -> f64 {
        self.height.max(Self::MIN_HEIGHT).min((window * 0.7).max(Self::MIN_HEIGHT))
    }
}

impl Default for TerminalSettings {
    fn default() -> Self {
        Self { placement: TerminalPlacement::Bottom, width: 420.0, height: 260.0, font_size: Self::FONT_SIZE }
    }
}

/// From the terminal to its shell.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "ask", rename_all = "snake_case")]
pub enum TerminalRequest {
    Resize {
        columns: u16,
        rows: u16,
    },
    /// This much of the output is on screen. The shell waits when it is too far ahead.
    Seen {
        bytes: usize,
    },
    /// Closing the terminal would stop a program. Which one?
    WhatRuns,
}

/// From the shell to its terminal.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "news", rename_all = "snake_case")]
pub enum TerminalNews {
    /// `folder` is where it started.
    Started {
        shell: String,
        folder: String,
    },
    Failed {
        message: String,
    },
    Runs {
        command: Option<String>,
    },
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_leaves_the_document_some_room() {
        let settings = |width, height| TerminalSettings { width, height, ..Default::default() };
        assert_eq!(settings(420.0, 260.0).fitting_width(1500.0, 240.0), 420.0);
        assert_eq!(settings(900.0, 0.0).fitting_width(1500.0, 0.0), 750.0, "half the window");
        assert_eq!(settings(900.0, 0.0).fitting_width(1000.0, 240.0), 300.0, "the toolbar needs 460");
        assert_eq!(settings(100.0, 0.0).fitting_width(500.0, 240.0), 240.0);
        assert_eq!(settings(0.0, 900.0).fitting_height(1000.0), 700.0);
        assert_eq!(settings(0.0, 10.0).fitting_height(100.0), 120.0);
    }

    #[test]
    fn it_can_be_dragged_to_the_other_side() {
        use TerminalPlacement::{Bottom, Right};
        let window = (1200.0, 800.0);
        let drop = |from: TerminalPlacement, start, at| from.drop_target(start, at, window, 420.0);
        assert_eq!(drop(Bottom, (1100.0, 600.0), (1120.0, 610.0)), None, "a slip");
        assert_eq!(drop(Bottom, (300.0, 600.0), (950.0, 300.0)), Some(Right));
        assert_eq!(drop(Bottom, (300.0, 600.0), (800.0, 300.0)), None);
        assert_eq!(drop(Right, (900.0, 50.0), (500.0, 700.0)), Some(Bottom));
        assert_eq!(drop(Right, (900.0, 50.0), (500.0, 300.0)), None);
    }
}
