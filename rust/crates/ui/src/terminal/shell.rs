use super::connection::{Connection, Heard};
use crate::browser::{self, Debounce};
use leptos::prelude::*;
use model::terminal::{TerminalNews, TerminalRequest};
use std::time::Duration;
use terminal::Emulator;
use uuid::Uuid;

/// How long a program may keep the screen as it is while it paints the next picture.
const PAINTING: Duration = Duration::from_millis(150);

/// One shell and its screen (Swift: TerminalSession.swift). It keeps running while the panel is hidden.
#[derive(Clone, Copy)]
pub struct Shell {
    pub id: Uuid,
    /// A window can move between workspaces. Each keeps its own shells, and they keep running meanwhile.
    pub place: Option<Uuid>,
    /// What the running program calls its window, or the shell's name.
    pub title: RwSignal<String>,
    /// Why there is none.
    pub failure: RwSignal<Option<String>>,
    /// The command that closing this terminal would stop, as of a moment ago.
    pub runs: RwSignal<Option<String>>,
    /// How many lines above the newest output the view is. 0 follows it.
    pub above: RwSignal<usize>,
    /// Goes up with everything that should be seen.
    pub changes: RwSignal<u32>,
    screen: StoredValue<Emulator>,
    /// The folder it started in, or a file beside it.
    at: StoredValue<String>,
    name: StoredValue<String>,
    connection: StoredValue<Option<Connection>, LocalStorage>,
    is_drawing_soon: StoredValue<bool>,
    /// Asks what is running once the output has calmed down.
    calm: Debounce,
    /// What to do with the answer to that, when someone waits for it.
    asked: StoredValue<Vec<Callback<Option<String>>>>,
    ended: Callback<Uuid>,
}

impl PartialEq for Shell {
    fn eq(&self, other: &Self) -> bool {
        self.id == other.id
    }
}

impl Shell {
    /// It starts as soon as something shows it, because it has to know how large its screen is.
    pub fn new(place: Option<Uuid>, at: String, ended: impl Fn(Uuid) + Send + Sync + 'static) -> Self {
        Self {
            id: Uuid::new_v4(),
            place,
            title: RwSignal::new("Terminal".into()),
            failure: RwSignal::new(None),
            runs: RwSignal::new(None),
            above: RwSignal::new(0),
            changes: RwSignal::new(0),
            screen: StoredValue::new(Emulator::new(80, 24)),
            at: StoredValue::new(at),
            name: StoredValue::new(String::new()),
            connection: StoredValue::new_local(None),
            is_drawing_soon: StoredValue::new(false),
            calm: Debounce::new(400),
            asked: StoredValue::default(),
            ended: Callback::new(ended),
        }
    }

    pub fn read<T>(self, look: impl FnOnce(&Emulator) -> T) -> T {
        self.screen.with_value(look)
    }

    pub fn send(self, bytes: Vec<u8>) {
        self.connection.with_value(|connection| connection.iter().for_each(|line| line.write(bytes.clone())));
    }

    fn ask(self, request: TerminalRequest) {
        self.connection.with_value(|connection| connection.iter().for_each(|line| line.ask(request)));
    }

    pub fn resize(self, columns: usize, rows: usize) {
        let has_changed = self.screen.try_update_value(|screen| screen.resize(columns, rows)).unwrap_or_default();
        let is_new = self.connection.with_value(Option::is_none) && self.failure.with_untracked(Option::is_none);
        if is_new {
            let connection =
                self.at.with_value(|at| Connection::open(at, columns, rows, move |heard| self.heard(heard)));
            self.connection.set_value(connection);
        } else if has_changed {
            let limit = |size: usize| u16::try_from(size).unwrap_or(u16::MAX);
            self.ask(TerminalRequest::Resize { columns: limit(columns), rows: limit(rows) });
        }
        if has_changed {
            self.changes.update(|changes| *changes += 1);
        }
    }

    pub fn clear(self) {
        self.screen.update_value(Emulator::clear);
        self.above.set(0);
        self.changes.update(|changes| *changes += 1);
    }

    /// For programs that ask which colours they are shown in.
    pub fn report_colors(self, foreground: (u8, u8, u8), background: (u8, u8, u8)) {
        self.screen.update_value(|screen| screen.report_colors(foreground, background));
    }

    /// Where names in the output begin.
    pub fn folder(self) -> String {
        let reported = self.read(|screen| screen.working_directory().map(str::to_owned));
        reported.unwrap_or_else(|| self.at.get_value())
    }

    /// Asks for the command that closing this terminal would stop.
    pub fn what_runs(self, answer: impl Fn(Option<String>) + Send + Sync + 'static) {
        if self.connection.with_value(Option::is_none) {
            return answer(None);
        }
        self.asked.update_value(|asked| asked.push(Callback::new(answer)));
        self.ask(TerminalRequest::WhatRuns);
    }

    /// Ends the shell and lets go of its text.
    pub fn end(self) {
        self.connection.set_value(None);
        self.calm.cancel();
        self.screen.set_value(Emulator::new(1, 1));
    }

    fn heard(self, heard: Heard) {
        match heard {
            Heard::Output(bytes) => self.printed(&bytes),
            Heard::News(TerminalNews::Started { shell, folder }) => {
                self.title.set(shell.clone());
                self.name.set_value(shell);
                self.at.set_value(folder);
            }
            Heard::News(TerminalNews::Failed { message }) => self.failure.set(Some(message)),
            Heard::News(TerminalNews::Runs { command }) => {
                if self.runs.with_untracked(|known| *known != command) {
                    self.runs.set(command.clone());
                }
                let asked = self.asked.try_update_value(std::mem::take).unwrap_or_default();
                asked.into_iter().for_each(|answer| answer.run(command.clone()));
            }
            Heard::Closed => {
                let has_started = self.name.with_value(|name| !name.is_empty());
                if has_started {
                    self.ended.run(self.id);
                } else if self.failure.with_untracked(Option::is_none) {
                    self.failure.set(Some("The app could not start a shell.".into()));
                }
            }
        }
    }

    fn printed(self, bytes: &[u8]) {
        let Some(effects) = self.screen.try_update_value(|screen| screen.feed(bytes)) else { return };
        self.ask(TerminalRequest::Seen { bytes: bytes.len() });
        if !effects.replies.is_empty() {
            self.send(effects.replies);
        }
        if effects.bell {
            browser::beep();
        }
        // Output that arrives faster than the screen refreshes is drawn once.
        if self.is_drawing_soon.get_value() {
            return;
        }
        self.is_drawing_soon.set_value(true);
        if self.read(Emulator::is_synchronizing) {
            set_timeout(move || self.show(), PAINTING);
        } else {
            request_animation_frame(move || self.show());
        }
    }

    fn show(self) {
        self.is_drawing_soon.set_value(false);
        let title = self.read(|screen| screen.title().to_owned());
        let title = if title.is_empty() { self.name.get_value() } else { title };
        if self.title.with_untracked(|known| *known != title) {
            self.title.set(title);
        }
        self.changes.update(|changes| *changes += 1);
        self.calm.run(move || self.ask(TerminalRequest::WhatRuns));
    }
}
