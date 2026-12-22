//! The interface.
//!
//! * `state` holds what the whole window shares, `api` talks to the server.
//! * `shell` is the frame: tabs, split panes, sidebars. `overlays` appear above it.
//! * `pdf`, `notes`, `book`, `picture` and `graph` each show one kind of document.
//! * `widgets` and `browser` are small helpers without knowledge of the app.

mod api;
mod book;
mod browser;
mod commands;
mod details;
mod graph;
mod notes;
mod overlays;
mod pdf;
mod picture;
mod shell;
mod sidebar;
mod state;
mod widgets;

fn main() {
    browser::report_crashes();
    leptos::mount::mount_to_body(shell::Root);
}
