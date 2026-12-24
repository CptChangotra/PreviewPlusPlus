//! Which part of the document a view shows.

use super::Viewer;
use crate::{browser, pdf::geometry::layout::Anchor, state::Jump};
use leptos::prelude::*;
use model::{pdf::PageLinkTarget, search::Place};

impl Viewer {
    /// Stays at the same words when the zoom, the window or the pane changes.
    pub(super) fn keep_place(self) {
        Effect::new(move || {
            self.layout.track();
            request_animation_frame(move || {
                let Some(container) = self.container.try_get_untracked().flatten() else { return };
                let top = self.layout.with_untracked(|layout| layout.offset(self.anchor.get_value()));
                container.set_scroll_top(top.round() as i32);
                self.layout.with_untracked(|layout| {
                    container.set_scroll_left(((layout.width - f64::from(container.client_width())) / 2.0) as i32);
                });
            });
        });
    }

    pub(super) fn follow_jumps(self) {
        Effect::new(move || {
            // Without pages there is nowhere to go yet.
            if self.document.page_count() == 0 {
                return;
            }
            match self.app.take_jump(self.pane) {
                Some(Jump::Place(Place::Page(page))) => self.go_to(page),
                Some(Jump::Match { query, hit }) => {
                    if let Some(Place::Page(page)) = hit.place {
                        self.go_to(page);
                        self.go_to_match(query, page, hit.nth);
                    }
                }
                _ => {}
            }
        });
    }

    /// Called on every scroll event.
    pub fn scrolled(self) {
        let Some(container) = self.container.get_untracked() else { return };
        // A hidden tab reports position zero, which is not where the reader left off.
        if container.client_height() == 0 {
            return;
        }
        let top = f64::from(container.scroll_top());
        self.scroll.set(top);
        let (anchor, page) =
            self.layout.with_untracked(|layout| (layout.anchor(top), layout.page_at(top, self.size.get_untracked().1)));
        self.anchor.set_value(anchor);
        if self.view.with_untracked(|view| view.page != page && view.pdf_layout.is_continuous()) {
            self.app.moved_to(self.pane, page, false);
            self.app.update_view(self.pane, |view| view.page = page);
        }
    }

    /// Whether scrolling goes on from one page to the next.
    pub fn is_continuous(self) -> bool {
        self.view.with_untracked(|view| view.pdf_layout.is_continuous())
    }

    /// Jumps to a page, which "Back" can undo.
    pub fn go_to(self, page: usize) {
        self.app.moved_to(self.pane, page.min(self.last_page()), true);
        self.show_page(page);
    }

    fn last_page(self) -> usize {
        untrack(|| self.document.page_count()).saturating_sub(1)
    }

    pub fn show_page(self, page: usize) {
        let page = page.min(self.last_page());
        self.anchor.set_value(Anchor { page, fraction: 0.0 });
        self.app.update_view(self.pane, |view| view.page = page);
        request_animation_frame(move || {
            if let Some(container) = self.container.try_get_untracked().flatten() {
                container.set_scroll_top(self.layout.with_untracked(|layout| layout.top_of(page)) as i32);
            }
        });
    }

    /// Scrolls just far enough to show a point on a page.
    pub fn reveal(self, page: usize, y: f64) {
        if self.view.with_untracked(|view| !view.pdf_layout.is_continuous()) {
            return self.go_to(page);
        }
        let Some(container) = self.container.get_untracked() else { return };
        self.layout.with_untracked(|layout| {
            let Some(placed) = layout.placed(page) else { return };
            let target = placed.y + y * layout.scale;
            let (top, height) = (f64::from(container.scroll_top()), f64::from(container.client_height()));
            if target < top + 90.0 || target > top + height - 60.0 {
                container.set_scroll_top((target - height / 3.0).max(0.0) as i32);
            }
        });
    }

    /// Turns the page, or both when two are open.
    pub fn step_page(self, by: isize) {
        let (page, layout) = self.view.with_untracked(|view| (view.page, view.pdf_layout));
        let columns = layout.columns();
        let page = (page / columns * columns).saturating_add_signed(by * columns as isize).min(self.last_page());
        self.app.moved_to(self.pane, page, false);
        self.show_page(page);
    }

    pub fn follow(self, target: &PageLinkTarget) {
        match target {
            PageLinkTarget::Page(page) => self.go_to(*page),
            PageLinkTarget::Url(address) => browser::open_externally(address),
        }
    }
}
