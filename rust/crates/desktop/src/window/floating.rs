//! The windows that float above all others. Each is a program of its own, see `crate::floating`.

use super::Request;
use crate::floating::Floating;
use std::{
    collections::HashMap,
    io::{self, Write},
    path::{Path, PathBuf},
    process::{Child, ChildStdin, Command, Stdio},
    thread,
};
use tao::event_loop::EventLoopProxy;
use uuid::Uuid;

/// The input of each window's program, which ends as soon as that is dropped.
#[derive(Default)]
pub struct FloatingWindows {
    open: HashMap<Uuid, ChildStdin>,
}

impl FloatingWindows {
    pub fn open(&mut self, id: Uuid, floating: &Floating, proxy: &EventLoopProxy<Request>) -> io::Result<()> {
        let (mut child, input) = start(&program()?, floating)?;
        self.open.insert(id, input);
        let proxy = proxy.clone();
        thread::spawn(move || {
            let _ = child.wait();
            let _ = proxy.send_event(Request::FloatingGone(id));
        });
        Ok(())
    }

    /// Whether there was such a window.
    pub fn close(&mut self, id: Uuid) -> bool {
        self.open.remove(&id).is_some()
    }
}

/// The program that is running. Its file may have been replaced by an update in the meantime, but
/// this app needs a window of its own version.
fn program() -> io::Result<PathBuf> {
    if cfg!(target_os = "linux") { Ok("/proc/self/exe".into()) } else { std::env::current_exe() }
}

fn start(program: &Path, floating: &Floating) -> io::Result<(Child, ChildStdin)> {
    let mut command = Command::new(program);
    command.arg("--floating").stdin(Stdio::piped());
    // Without X11 the window still opens, only not above the others.
    #[cfg(target_os = "linux")]
    command.env("GDK_BACKEND", "x11,wayland");
    let mut child = command.spawn()?;
    let mut input = child.stdin.take().ok_or(io::ErrorKind::BrokenPipe)?;
    writeln!(input, "{}", serde_json::to_string(floating)?)?;
    Ok((child, input))
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use model::floating::FloatingSize;
    use std::{fs, os::unix::fs::PermissionsExt};

    #[test]
    fn a_window_hears_what_to_show_and_ends_with_its_input() {
        let temp = tempfile::tempdir().unwrap();
        let (program, said) = (temp.path().join("program"), temp.path().join("said"));
        fs::write(&program, format!("#!/bin/sh\n(echo \"$@\"; cat) > '{}'\n", said.display())).unwrap();
        fs::set_permissions(&program, fs::Permissions::from_mode(0o755)).unwrap();
        let floating = Floating {
            origin: "http://127.0.0.1:1".into(),
            address: "http://127.0.0.1:1/?token=secret".into(),
            title: "Notes".into(),
            size: FloatingSize { width: 380.0, height: 480.0 },
            others: 2,
        };
        // Another test may be starting a program and still hold on to the file.
        let started = std::iter::repeat_with(|| start(&program, &floating))
            .take(100)
            .find_map(|started| started.inspect_err(|_| std::thread::sleep(std::time::Duration::from_millis(10))).ok());
        let (mut child, input) = started.unwrap();
        drop(input);
        assert!(child.wait().unwrap().success());
        let said = fs::read_to_string(said).unwrap();
        let (arguments, rest) = said.split_once('\n').unwrap();
        // Everybody on the computer can read the command line.
        assert_eq!(arguments, "--floating");
        assert_eq!(serde_json::from_str::<Floating>(rest).unwrap(), floating);
    }
}
