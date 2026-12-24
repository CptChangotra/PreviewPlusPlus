//! Starting the app again after an update.
//!
//! The new one has to wait until the old one is completely gone. As long as that exists, the
//! system takes a second start for a wish to see the first window, and nothing opens.

use model::window::Wish;
use std::{
    io, mem,
    path::Path,
    process::{Command, Stdio},
    sync::mpsc,
    thread,
    time::Duration,
};
use uuid::Uuid;

/// Better two apps for a moment than none, should the old one hang.
const PATIENCE: Duration = Duration::from_secs(15);

/// Starts the program that the package has put in place. It goes on when this app is gone.
/// It opens a window for each of the places.
pub fn start_successor(data: &Path, places: &[Uuid]) {
    match command(Path::new(update::PROGRAM), data, places).spawn() {
        // Dropping it would close its input, and that is the sign to go on.
        Ok(child) => mem::forget(child),
        Err(error) => tracing::error!("The new version did not start: {error}"),
    }
}

fn command(program: &Path, data: &Path, places: &[Uuid]) -> Command {
    let mut command = Command::new(program);
    command.args(["--updated-from", env!("CARGO_PKG_VERSION"), "--data"]).arg(data);
    for wish in places.iter().map(|&id| Wish::Place { id, new_window: true }) {
        // A wish that is only made of ids and numbers can always be written down.
        command.arg("--wish").arg(serde_json::to_string(&wish).unwrap_or_default());
    }
    // Nothing is ever written to it. It closes by itself when this app ends, however that happens.
    command.stdin(Stdio::piped());
    // Ctrl+C in the terminal that started this app is not meant for the next one.
    #[cfg(unix)]
    std::os::unix::process::CommandExt::process_group(&mut command, 0);
    command
}

/// Returns once the app that started this one is gone.
pub fn wait_for_predecessor() {
    let (tell, gone) = mpsc::channel();
    thread::spawn(move || {
        let _ = io::copy(&mut io::stdin(), &mut io::sink());
        let _ = tell.send(());
    });
    let _ = gone.recv_timeout(PATIENCE);
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::{fs, os::unix::fs::PermissionsExt};

    #[test]
    fn the_next_app_goes_on_only_when_this_one_lets_go() {
        let temp = tempfile::tempdir().unwrap();
        let (program, said) = (temp.path().join("program"), temp.path().join("said"));
        // Like the real one, it waits for its input to end.
        fs::write(&program, format!("#!/bin/sh\ncat\necho \"$@\" > '{}'\n", said.display())).unwrap();
        fs::set_permissions(&program, fs::Permissions::from_mode(0o755)).unwrap();
        let mut child = command(&program, Path::new("/data"), &[Uuid::nil()]).spawn().unwrap();
        thread::sleep(Duration::from_millis(150));
        assert!(!said.exists(), "it has to wait");
        drop(child.stdin.take());
        child.wait().unwrap();
        let version = env!("CARGO_PKG_VERSION");
        let place = r#"{"wish":"place","id":"00000000-0000-0000-0000-000000000000","new_window":true}"#;
        let expected = format!("--updated-from {version} --data /data --wish {place}\n");
        assert_eq!(fs::read_to_string(said).unwrap(), expected);
    }
}
