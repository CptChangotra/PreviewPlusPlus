//! The system's own terminal, for "Open in Terminal".

use std::{
    path::Path,
    process::{Command, Stdio},
    thread,
};

/// The way to ask for the terminal that the user prefers comes first, then those that desktops
/// bring along. `{}` stands for the folder.
const TERMINALS: [(&str, &[&str]); 9] = [
    ("xdg-terminal-exec", &["--dir={}"]),
    ("ptyxis", &["--new-window", "--working-directory={}"]),
    ("kgx", &["--working-directory={}"]),
    ("gnome-terminal", &["--working-directory={}"]),
    ("konsole", &["--workdir", "{}"]),
    ("xfce4-terminal", &["--working-directory={}"]),
    ("kitty", &["--directory", "{}"]),
    ("alacritty", &["--working-directory", "{}"]),
    ("xterm", &[]),
];

pub fn open_terminal(folder: &Path) {
    let started = TERMINALS.iter().find_map(|(program, arguments)| {
        let arguments = arguments.iter().map(|argument| argument.replace("{}", &folder.to_string_lossy()));
        Command::new(program).args(arguments).current_dir(folder).stdin(Stdio::null()).spawn().ok()
    });
    match started {
        // Someone has to wait for a program that ends, or it stays in the list of programs.
        Some(mut terminal) => drop(thread::spawn(move || terminal.wait())),
        None => tracing::error!("There is no terminal on this system"),
    }
}
