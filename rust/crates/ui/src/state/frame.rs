//! The frame around the page: full screen, and in the desktop app the buttons that the system
//! would otherwise draw (Swift: WindowChromeConfigurator.swift).

use super::App;
use crate::browser;
use leptos::prelude::*;

impl App {
    pub fn is_full_screen(self) -> bool {
        self.frame.get().is_full
    }

    /// Whether the window has no frame of its own, so that the page shows its buttons and corners.
    pub fn draws_frame(self) -> bool {
        self.is_desktop() && !self.is_full_screen() && !self.is_floating()
    }

    pub fn is_maximized(self) -> bool {
        self.frame.get().is_maximized
    }

    /// Whether the window lies at an edge of the screen, where it has no round corners.
    pub fn is_at_edge(self) -> bool {
        let frame = self.frame.get();
        frame.is_maximized || frame.is_tiled
    }

    /// Whether another window has the keyboard. The page cannot tell by itself, because it also loses
    /// the keyboard to the chapter of a book.
    pub fn is_behind(self) -> bool {
        self.frame.get().is_behind
    }

    pub fn toggle_full_screen(self) {
        if untrack(|| self.is_desktop()) {
            browser::tell_window("fullscreen");
        } else {
            browser::toggle_full_screen();
        }
    }

    /// Entering or leaving full screen begins without islands above the document.
    pub(super) fn keep_islands_down(self) {
        Effect::new(move |known: Option<bool>| {
            let is_full = self.is_full_screen();
            if known.is_some_and(|known| known != is_full) {
                self.islands.hide();
            }
            is_full
        });
    }
}
