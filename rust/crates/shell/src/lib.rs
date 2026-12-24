//! A login shell on a pseudo-terminal (Swift: TerminalProcess.swift).
//!
//! The terminal belongs to the shell alone. Without one there is no job control: Ctrl+C, Ctrl+Z and
//! full-screen programs would not work.

mod environment;
mod foreground;

use portable_pty::{ChildKiller, CommandBuilder, MasterPty, PtySize, native_pty_system};
use std::{
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::mpsc,
    thread,
};

#[derive(Debug, thiserror::Error)]
#[error("The shell could not be started: {0}")]
pub struct StartError(String);

#[derive(Clone, Debug)]
pub struct Options {
    /// Where the shell starts.
    pub directory: PathBuf,
    /// Comes last in `PATH`, so `ppp` can be used here even when it is not installed.
    pub tools: Option<PathBuf>,
    pub columns: u16,
    pub rows: u16,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Event {
    Output(Vec<u8>),
    /// The shell has ended, by itself or because it was told to.
    Exited,
}

/// Dropping it hangs up, as closing a terminal window does: the shell passes that on to whatever it
/// is running.
pub struct Shell {
    name: String,
    process: Option<u32>,
    terminal: Box<dyn MasterPty + Send>,
    input: mpsc::Sender<Vec<u8>>,
    killer: Box<dyn ChildKiller + Send + Sync>,
}

impl Shell {
    /// `tell` hears everything the shell prints. It may take its time, and then the shell waits. When
    /// it returns false, nobody is listening any more.
    pub fn start(options: &Options, tell: impl Fn(Event) -> bool + Clone + Send + 'static) -> Result<Self, StartError> {
        Self::spawn(CommandBuilder::new_default_prog(), options, tell)
    }

    fn spawn(
        mut command: CommandBuilder,
        options: &Options,
        tell: impl Fn(Event) -> bool + Clone + Send + 'static,
    ) -> Result<Self, StartError> {
        let failed = |error: &dyn std::fmt::Display| StartError(error.to_string());
        let pair = native_pty_system().openpty(size(options.columns, options.rows)).map_err(|e| failed(&e))?;
        command.cwd(&options.directory);
        environment::prepare(&mut command, options.tools.as_deref());
        let name = Path::new(&command.get_shell()).file_name().map(|name| name.to_string_lossy().into_owned());
        let mut child = pair.slave.spawn_command(command).map_err(|e| failed(&e))?;
        // As long as this end is open, the other one never hears that the shell is gone.
        drop(pair.slave);

        let mut output = pair.master.try_clone_reader().map_err(|e| failed(&e))?;
        let mut keyboard = pair.master.take_writer().map_err(|e| failed(&e))?;
        let (input, typed) = mpsc::channel::<Vec<u8>>();
        let (process, killer) = (child.process_id(), child.clone_killer());
        let exited = tell.clone();
        thread::spawn(move || {
            let mut buffer = vec![0; 65_536];
            while let Ok(count @ 1..) = output.read(&mut buffer) {
                if !tell(Event::Output(buffer[..count].to_vec())) {
                    break;
                }
            }
        });
        // A program that does not read what is typed keeps only this thread waiting.
        thread::spawn(move || {
            while let Ok(bytes) = typed.recv() {
                if keyboard.write_all(&bytes).and_then(|()| keyboard.flush()).is_err() {
                    break;
                }
            }
        });
        // Something in the background may keep the terminal open for longer than the shell runs.
        thread::spawn(move || {
            let _ = child.wait();
            exited(Event::Exited);
        });
        Ok(Self { name: name.unwrap_or_else(|| "shell".into()), process, terminal: pair.master, input, killer })
    }

    /// "bash"
    pub fn name(&self) -> &str {
        &self.name
    }

    /// Types something.
    pub fn write(&self, bytes: Vec<u8>) {
        let _ = self.input.send(bytes);
    }

    pub fn resize(&self, columns: u16, rows: u16) {
        let _ = self.terminal.resize(size(columns, rows));
    }

    /// The program in front, when it is not the shell itself.
    pub fn running_command(&self) -> Option<String> {
        foreground::command(&*self.terminal, self.process)
    }
}

impl Drop for Shell {
    fn drop(&mut self) {
        let _ = self.killer.kill();
    }
}

const fn size(columns: u16, rows: u16) -> PtySize {
    PtySize { cols: columns, rows, pixel_width: 0, pixel_height: 0 }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    struct Running {
        shell: Shell,
        events: mpsc::Receiver<Event>,
        printed: String,
    }

    fn start(directory: &Path) -> Running {
        let (tell, events) = mpsc::channel();
        let options =
            Options { directory: directory.to_owned(), tools: Some("/opt/tools here".into()), columns: 90, rows: 30 };
        // The real one runs what its owner wants to see first, and forgets what was typed before that.
        let shell = CommandBuilder::new("/bin/sh");
        let shell = Shell::spawn(shell, &options, move |event| tell.send(event).is_ok()).unwrap();
        Running { shell, events, printed: String::new() }
    }

    impl Running {
        fn wait_for(&mut self, text: &str) {
            let end = Instant::now() + Duration::from_secs(20);
            while !self.printed.contains(text) {
                match self.events.recv_timeout(end.saturating_duration_since(Instant::now())) {
                    Ok(Event::Output(bytes)) => self.printed += &String::from_utf8_lossy(&bytes),
                    other => panic!("no “{text}” but {other:?} after:\n{}", self.printed),
                }
            }
        }
    }

    #[test]
    fn the_users_own_shell_starts() {
        let options = Options { directory: "/".into(), tools: None, columns: 80, rows: 24 };
        let (tell, events) = mpsc::channel();
        let shell = Shell::start(&options, move |event| tell.send(event).is_ok()).unwrap();
        assert!(!shell.name().is_empty() && !shell.name().contains('/'), "{}", shell.name());
        assert!(matches!(events.recv_timeout(Duration::from_secs(20)), Ok(Event::Output(_))));
    }

    #[test]
    fn a_shell_runs_in_its_folder_until_it_exits() {
        let folder = tempfile::tempdir().unwrap();
        let folder = folder.path().canonicalize().unwrap();
        let mut running = start(&folder);
        // The quotes keep the answer apart from the echo of what was typed.
        running.shell.write(b"echo \"at\":$(pwd); echo \"size\":$(stty size); echo \"path\":$PATH\r".into());
        running.wait_for(&format!("at:{}", folder.display()));
        running.wait_for("size:30 90");
        running.wait_for(":/opt/tools here");
        running.shell.resize(100, 40);
        running.shell.write(b"echo \"now\":$(stty size)\r".into());
        running.wait_for("now:40 100");
        running.shell.write(b"exit\r".into());
        while running.events.recv_timeout(Duration::from_secs(20)).unwrap() != Event::Exited {}
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn knows_what_runs_and_stops_it() {
        let folder = tempfile::tempdir().unwrap();
        let mut running = start(folder.path());
        running.shell.write(b"echo \"re\"ady\r".into());
        running.wait_for("ready");
        assert_eq!(running.shell.running_command(), None);
        running.shell.write(b"sleep 600\r".into());
        let end = Instant::now() + Duration::from_secs(20);
        while running.shell.running_command().as_deref() != Some("sleep") {
            assert!(Instant::now() < end, "{:?}", running.shell.running_command());
            thread::sleep(Duration::from_millis(20));
        }
        drop(running.shell);
        while running.events.recv_timeout(Duration::from_secs(20)).unwrap() != Event::Exited {}
    }
}
