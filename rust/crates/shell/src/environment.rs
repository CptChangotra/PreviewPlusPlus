//! What the shell is told about its surroundings.

use portable_pty::CommandBuilder;
use std::{ffi::OsString, path::Path};

/// These describe the terminal this app was started from, if there was one.
const LEFTOVERS: [&str; 7] = ["TERM_SESSION_ID", "SHLVL", "PWD", "OLDPWD", "COLUMNS", "LINES", "NO_COLOR"];
const USUAL_PATH: &str = "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";

pub fn prepare(command: &mut CommandBuilder, tools: Option<&Path>) {
    for name in LEFTOVERS {
        command.env_remove(name);
    }
    command.env("TERM", "xterm-256color");
    command.env("COLORTERM", "truecolor");
    command.env("TERM_PROGRAM", "PreviewPlusPlus");
    command.env("TERM_PROGRAM_VERSION", env!("CARGO_PKG_VERSION"));
    if command.get_env("LANG").is_none() && command.get_env("LC_ALL").is_none() {
        // Without a locale every accented letter would be broken.
        command.env("LANG", "C.UTF-8");
    }
    let Some(tools) = tools else { return };
    let mut path = command.get_env("PATH").map_or_else(|| USUAL_PATH.into(), OsString::from);
    // Last, so a version the user installed wins.
    if !std::env::split_paths(&path).any(|known| known == tools) {
        path.push(if cfg!(windows) { ";" } else { ":" });
        path.push(tools);
        command.env("PATH", path);
    }
}
