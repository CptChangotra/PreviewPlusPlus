//! What is clicked.
//!
//! Most clicks place the cursor, which the browser does. The page is not drawn anew before the button is
//! released, because the browser would lose what is being selected.
//!
//! Swift: mouseDown in MarkdownNSTextView.swift, clickRendered in MarkdownEditorCoordinator+Live.swift

use super::{Editor, Selected, history::History};
use crate::{
    browser::{closest, copy_text},
    notes::{
        embeds::is_in_embed,
        links::{follow, follow_target},
    },
    state::Overlay,
};
use leptos::{ev, prelude::*};
use std::time::Duration;
use web_sys::HtmlElement;

/// A mouse that moves further is dragging.
const MAX_SHAKE: i32 = 4;
/// So long a button says that the code was copied.
const COPIED: Duration = Duration::from_millis(1800);

/// A mouse button that is down.
#[derive(Clone, Debug)]
pub struct Press {
    /// What happens if it is released at the same place.
    action: Option<Action>,
    at: (i32, i32),
    had_focus: bool,
}

#[derive(Clone, Debug)]
enum Action {
    Follow { target: String, is_beside: bool },
    Search(String),
}

impl Editor {
    pub(super) fn pressed(self, event: &ev::MouseEvent) {
        if event.button() != 0 || is_in_embed(event.target()) {
            return;
        }
        let on = |selector| closest(event.target(), selector);
        if let Some(task) = on(".task") {
            event.prevent_default();
            return self.tick(&task);
        }
        if let Some(button) = on(".copy-code") {
            event.prevent_default();
            return self.copy_code(&button);
        }
        // Boxes fold with the click that follows.
        if on("summary, a.embed").is_some() {
            return event.prevent_default();
        }
        if let Some(shown) = on("[data-at]") {
            event.prevent_default();
            return self.go_to_source(&shown);
        }
        let action = self.action(event);
        let press = Press { action, at: (event.client_x(), event.client_y()), had_focus: self.has_focus() };
        self.press.set_value(Some(press));
    }

    /// What a click does besides placing the cursor.
    fn action(self, event: &ev::MouseEvent) -> Option<Action> {
        if event.detail() > 1 || event.shift_key() || event.alt_key() {
            return None;
        }
        let ctrl = event.ctrl_key() || event.meta_key();
        let position = self.position_at(event.client_x().into(), event.client_y().into())?;
        if let Some(link) = closest(event.target(), ".link") {
            // While its signs show, a link is being edited: a plain click places the cursor and Ctrl follows it.
            let is_edited = link.query_selector(".hidden-sign").ok().flatten().is_none();
            if is_edited && !ctrl {
                return None;
            }
            let target = self.note.with_untracked(|note| note.link_at(position).map(str::to_owned))?;
            return Some(Action::Follow { target, is_beside: ctrl });
        }
        closest(event.target(), ".tag")?;
        let range = self.note.with_untracked(|note| note.tag_at(position))?;
        let selection = self.selection();
        let is_edited =
            self.has_focus() && selection.is_empty() && range.start < selection.start && selection.start <= range.end;
        (!is_edited).then(|| Action::Search(self.document.text.with_untracked(|text| text[range].to_owned())))
    }

    /// Whether this is on its page.
    pub fn contains(self, element: &HtmlElement) -> bool {
        self.host.get_untracked().is_some_and(|host| host.contains(Some(element)))
    }

    /// The file of the workspace that the link at a point of the window leads to.
    pub fn file_behind_link(self, (x, y): (f64, f64)) -> Option<String> {
        let position = self.position_at(x, y)?;
        let target = self.note.with_untracked(|note| note.link_at(position).map(str::to_owned))?;
        self.document.rendered.with_untracked(|note| note.links.iter().find(|link| link.target == target)?.path.clone())
    }

    /// The button is up again, wherever that was.
    pub(super) fn released(self, event: &ev::MouseEvent) {
        let Some(press) = self.press.try_update_value(Option::take).flatten() else { return };
        let is_still =
            (event.client_x() - press.at.0).abs() <= MAX_SHAKE && (event.client_y() - press.at.1).abs() <= MAX_SHAKE;
        if let Some(action) = press.action.filter(|_| is_still) {
            // The cursor stays where it was.
            if press.had_focus {
                self.draw()
            } else {
                crate::browser::leave_field()
            }
            return match action {
                Action::Follow { target, is_beside } => follow_target(self.document, &target, is_beside),
                Action::Search(tag) => self.document.app.show_overlay(Overlay::Search { query: tag }),
            };
        }
        if !self.has_focus() {
            return;
        }
        if let Some(selected) = self.read_selection() {
            self.selected.set_value(selected);
        }
        self.history.update_untracked(History::pause);
        self.moved();
        self.draw();
        self.completion.look_after_click(self);
        self.use_armed_format();
    }

    /// The browser says that the cursor went somewhere, also after it was put there from here.
    pub(super) fn selection_changed(self) {
        let is_busy = self.is_composing.get_value() || self.press.with_value(Option::is_some);
        if is_busy || !self.has_focus() {
            return;
        }
        let Some(selected) = self.read_selection() else { return };
        if selected == self.selected.get_value() || self.is_echo(selected) {
            return;
        }
        self.selected.set_value(selected);
        self.document.rich.moved();
        self.history.update_untracked(History::pause);
        self.completion.close();
        self.moved();
        self.draw();
    }

    /// Puts the cursor into what is shown in place of its source.
    fn go_to_source(self, shown: &HtmlElement) {
        let Some(position) = self.start_of_block(shown) else { return };
        self.selected.set_value(Selected { anchor: position, focus: position });
        self.history.update_untracked(History::pause);
        self.focus();
    }

    fn tick(self, task: &HtmlElement) {
        let Some(row) = self.row_of(task) else { return };
        self.toggle_task(row.line);
    }

    fn copy_code(self, button: &HtmlElement) {
        let Some(row) = self.row_of(button) else { return };
        let Some(range) = self.note.with_untracked(|note| note.code_at(row.range.start)) else { return };
        self.document.text.with_untracked(|text| copy_text(&text[range]));
        show_copied(button);
    }

    /// Links in what the server has rendered.
    pub(super) fn clicked(self, event: &ev::MouseEvent) {
        if is_in_embed(event.target()) {
            return;
        }
        if let Some(link) = closest(event.target(), "a") {
            event.prevent_default();
            follow(self.document, &link, event.ctrl_key() || event.meta_key());
        }
    }
}

pub fn show_copied(button: &HtmlElement) {
    let _ = button.class_list().add_1("copied");
    button.set_title("Copied to clipboard!");
    let button = send_wrapper::SendWrapper::new(button.clone());
    set_timeout(
        move || {
            let _ = button.class_list().remove_1("copied");
            button.set_title("Copy code");
        },
        COPIED,
    );
}
