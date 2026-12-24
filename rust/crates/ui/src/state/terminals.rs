//! The shells of this window and the panel that shows them
//! (Swift: WorkspaceSessionController+Terminal.swift).

use super::{App, Question, Side};
use crate::{
    browser,
    terminal::{Drag, Shell},
};
use leptos::{prelude::*, task::spawn_local};
use model::terminal::{TerminalPlacement, TerminalSettings};
use std::collections::HashMap;
use uuid::Uuid;
use web_sys::HtmlElement;

#[derive(Clone, Copy)]
pub struct Terminals {
    shells: RwSignal<Vec<Shell>>,
    /// The one in front, by workspace.
    fronts: RwSignal<HashMap<Option<Uuid>, Uuid>>,
    /// The terminal is chosen. On the right it shares the island with the tools, which can also be closed.
    is_chosen: RwSignal<bool>,
    /// Begins as the last window was left, then belongs to this one.
    pub layout: RwSignal<TerminalSettings>,
    /// Set while the terminal is dragged to another side.
    pub drag: RwSignal<Option<Drag>>,
    /// The screen takes the keyboard as soon as it is there.
    pub wants_focus: RwSignal<bool>,
    /// What had the keyboard before.
    before: StoredValue<Option<HtmlElement>, LocalStorage>,
    /// Shells belong to the window, not to the button that started them.
    owner: StoredValue<Option<Owner>>,
}

impl Terminals {
    pub fn new() -> Self {
        Self {
            shells: RwSignal::default(),
            fronts: RwSignal::default(),
            is_chosen: RwSignal::new(false),
            layout: RwSignal::default(),
            drag: RwSignal::new(None),
            wants_focus: RwSignal::new(false),
            before: StoredValue::new_local(None),
            owner: StoredValue::new(Owner::current()),
        }
    }
}

/// Whether the terminal has the keyboard.
fn has_focus() -> bool {
    browser::focused_element().is_some_and(|element| element.class_list().contains("terminal-keys"))
}

impl App {
    pub fn terminals_here(self) -> Vec<Shell> {
        let place = self.workspace.get();
        self.terminals.shells.with(|all| all.iter().filter(|shell| shell.place == place).copied().collect())
    }

    pub fn front_terminal(self) -> Option<Shell> {
        let all = self.terminals_here();
        let front = self.terminals.fronts.with(|fronts| fronts.get(&self.workspace.get()).copied());
        all.iter().find(|shell| Some(shell.id) == front).or(all.last()).copied()
    }

    pub fn terminal_placement(self) -> TerminalPlacement {
        self.terminals.layout.with(|layout| layout.placement)
    }

    pub fn is_bottom_terminal_visible(self) -> bool {
        self.terminals.is_chosen.get() && self.terminal_placement() == TerminalPlacement::Bottom
    }

    /// Whether the right island holds the terminal rather than the tools. A workspace without shells
    /// falls back to the tools.
    pub fn right_island_shows_terminal(self) -> bool {
        self.terminals.is_chosen.get()
            && self.terminal_placement() == TerminalPlacement::Right
            && !self.terminals_here().is_empty()
    }

    pub fn is_right_island_open(self) -> bool {
        self.is_island_open(Side::Right)
    }

    fn set_right_island(self, is_open: bool) {
        self.open_island(Side::Right, is_open);
    }

    pub fn is_terminal_visible(self) -> bool {
        self.is_bottom_terminal_visible() || (self.right_island_shows_terminal() && self.is_right_island_open())
    }

    pub fn are_tools_visible(self) -> bool {
        self.is_right_island_open() && !self.right_island_shows_terminal()
    }

    /// Opens or closes the right island with whatever it showed last: the tools or the terminal.
    pub fn toggle_right_island(self) {
        let (is_open, shows_terminal) = untrack(|| (self.is_right_island_open(), self.right_island_shows_terminal()));
        match (is_open, shows_terminal) {
            (true, _) => {
                if shows_terminal {
                    self.give_focus_back();
                }
                self.set_right_island(false);
            }
            (false, true) => self.show_terminal(),
            (false, false) => self.set_right_island(true),
        }
    }

    /// The pencil: shows the tools in the right island, or closes it when they are already there.
    pub fn toggle_tools(self) {
        if untrack(|| self.are_tools_visible()) {
            return self.set_right_island(false);
        }
        if untrack(|| self.right_island_shows_terminal()) {
            self.give_focus_back();
            self.terminals.is_chosen.set(false);
        }
        self.set_right_island(true);
    }

    pub fn toggle_terminal(self) {
        if untrack(|| self.is_terminal_visible()) { self.hide_terminal() } else { self.show_terminal() }
    }

    /// The shortcut of one side: brings the terminal there from wherever it is, or hides it when it
    /// already is there.
    pub fn toggle_terminal_at(self, placement: TerminalPlacement) {
        if untrack(|| self.terminal_placement()) == placement {
            self.toggle_terminal();
        } else {
            self.move_terminal(placement);
        }
    }

    /// Docks the terminal on another side, where it stays for every later window and launch.
    pub fn move_terminal(self, placement: TerminalPlacement) {
        if untrack(|| self.terminal_placement()) == placement {
            return;
        }
        self.terminals.layout.update(|layout| layout.placement = placement);
        self.keep_terminal_layout();
        self.show_terminal();
    }

    fn show_terminal(self) {
        if !has_focus() {
            self.terminals.before.set_value(browser::focused_element());
        }
        if untrack(|| self.terminals_here()).is_empty() {
            self.add_terminal();
        }
        self.terminals.is_chosen.set(true);
        if untrack(|| self.terminal_placement()) == TerminalPlacement::Right {
            self.set_right_island(true);
        }
        self.focus_terminal();
    }

    pub fn hide_terminal(self) {
        self.give_focus_back();
        if untrack(|| self.right_island_shows_terminal()) {
            self.set_right_island(false);
        }
        self.terminals.is_chosen.set(false);
    }

    pub fn focus_terminal(self) {
        self.terminals.wants_focus.set(true);
    }

    fn give_focus_back(self) {
        if !has_focus() {
            return;
        }
        if let Some(before) = self.terminals.before.try_update_value(Option::take).flatten() {
            browser::focus_in_place(&before);
        }
    }

    /// A fresh shell, opening the panel if it is hidden.
    pub fn open_terminal_tab(self) {
        if !untrack(|| self.terminals_here()).is_empty() {
            self.add_terminal();
        }
        self.show_terminal();
    }

    fn add_terminal(self) {
        let at = untrack(|| self.terminal_start());
        let place = self.workspace.get_untracked();
        let start = || Shell::new(place, at, move |id| self.remove_terminal(id));
        let shell = match self.terminals.owner.get_value() {
            Some(owner) => owner.with(start),
            None => start(),
        };
        self.terminals.shells.update(|all| all.push(shell));
        self.select_terminal(shell);
    }

    /// Shells start in the workspace folder, or beside the open file when the window has no workspace.
    /// Without either, the server takes the user's own folder.
    fn terminal_start(self) -> String {
        if let Some(home) = self.home() {
            return home.root;
        }
        let file =
            self.session.with(|session| session.focused().filter(|pane| pane.is_file()).map(|pane| pane.path.clone()));
        file.and_then(|file| self.current_workspace().map(|place| place.absolute(&file))).unwrap_or_default()
    }

    pub fn select_terminal(self, shell: Shell) {
        self.terminals.fronts.update(|fronts| {
            fronts.insert(shell.place, shell.id);
        });
        self.focus_terminal();
    }

    /// Closes a shell. Asks first when something is still running in it.
    pub fn close_terminal(self, shell: Shell) {
        shell.what_runs(move |command| {
            let Some(command) = command else { return self.remove_terminal(shell.id) };
            let text = "It is still running in this terminal. Closing the terminal stops it.";
            self.ask(
                Question::new(format!("Stop “{command}”?"), "Stop and Close", move || {
                    self.remove_terminal(shell.id)
                })
                .text(text),
            );
        });
    }

    fn remove_terminal(self, id: Uuid) {
        let shells = self.terminals.shells;
        let Some(shell) = shells.with_untracked(|all| all.iter().find(|shell| shell.id == id).copied()) else {
            return;
        };
        let is_here = shell.place == self.workspace.get_untracked();
        let is_last = is_here && untrack(|| self.terminals_here()).len() == 1;
        let had_focus = has_focus();
        // The island has to know that the terminal was in it.
        if is_last {
            self.hide_terminal();
        }
        shells.update(|all| all.retain(|shell| shell.id != id));
        // Its screen is still being taken down.
        spawn_local(async move { shell.end() });
        if is_here && !is_last && had_focus {
            self.focus_terminal();
        }
    }

    /// The command that starting the app again would stop.
    pub(super) fn running_command(self) -> Option<String> {
        self.terminals.shells.with(|all| all.iter().find_map(|shell| shell.runs.get()))
    }

    // Its measures.

    /// The width a terminal on the right gets.
    pub fn terminal_width(self) -> f64 {
        let left = if self.is_island_in_layout(Side::Left) {
            self.session.with(|session| session.sidebar.left_width)
        } else {
            0.0
        };
        self.terminals.layout.with(|layout| layout.fitting_width(self.window_size.get().0, left))
    }

    pub fn terminal_height(self) -> f64 {
        self.terminals.layout.with(|layout| layout.fitting_height(self.window_size.get().1))
    }

    pub fn set_terminal_width(self, width: f64) {
        self.terminals.layout.update(|layout| layout.width = width);
        let fitting = untrack(|| self.terminal_width());
        self.terminals.layout.update(|layout| layout.width = fitting);
    }

    pub fn set_terminal_height(self, height: f64) {
        self.terminals.layout.update(|layout| layout.height = height);
        let fitting = untrack(|| self.terminal_height());
        self.terminals.layout.update(|layout| layout.height = fitting);
    }

    /// Later windows start like this one.
    pub fn keep_terminal_layout(self) {
        let layout = self.terminals.layout.get_untracked();
        if self.settings.with_untracked(|settings| settings.terminal != layout) {
            self.change_settings(|settings| settings.terminal = layout);
        }
    }

    pub fn terminal_drop_target(self, start: (f64, f64), at: (f64, f64)) -> Option<TerminalPlacement> {
        self.terminal_placement().drop_target(start, at, self.window_size.get(), self.terminal_width())
    }
}
