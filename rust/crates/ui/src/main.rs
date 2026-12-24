//! The interface.
//!
//! * `state` holds what the whole window shares, `api` talks to the server.
//! * `shell` is the window: tabs, split panes, pills, islands. `overlays` appear above it.
//! * `sidebar` is what the left island shows, `tools` what the right one shows.
//! * `commands` is everything the menus and shortcuts can do, `find` and `print` are parts of it.
//! * `pdf`, `notes`, `book`, `picture` and `graph` each show one kind of document.
//! * `terminal` shows the shells that run on this computer.
//! * `hover` shows what is in a file before it is opened.
//! * `tour` shows new users around.
//! * `ask` prepares questions for a chat site.
//! * `widgets` and `browser` are small helpers without knowledge of the app.

mod api;
mod ask;
mod book;
mod browser;
mod commands;
mod find;
mod graph;
mod hover;
mod notes;
mod overlays;
mod pdf;
mod picture;
mod print;
mod shell;
mod sidebar;
mod state;
mod steering;
mod terminal;
mod tools;
mod tour;
mod widgets;

fn main() {
    browser::report_crashes();
    leptos::mount::mount_to_body(shell::Root);
}
