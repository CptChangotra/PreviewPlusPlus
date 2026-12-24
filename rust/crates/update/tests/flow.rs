//! From "there is a new version" to "it is installed", with a pretend GitHub and pretend system programs.
#![cfg(unix)]

use model::update::{AppUpdate, Flow, UpdateStep};
use serde_json::json;
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::{self, Read},
    path::Path,
    process::Command,
    sync::{Arc, Mutex, mpsc},
    time::{Duration, Instant},
};
use tempfile::TempDir;
use update::{Fedora, Incoming, Install, REPOSITORY, Result, Source, UpdateError, Updater};

const PACKAGE: &[u8] = b"the new version";
const SIZE: u64 = PACKAGE.len() as u64;

/// What GitHub answers. Can be changed while a test runs.
#[derive(Clone)]
struct Pretend(Arc<Mutex<Answers>>);

struct Answers {
    releases: Option<String>,
    package: &'static [u8],
    /// The next download waits for a word after the first piece, if there is one to wait for.
    gate: Option<mpsc::Receiver<()>>,
    /// Downloads break off after the first piece.
    breaks_off: bool,
    /// Then nothing but what has begun gets on.
    is_offline: bool,
    /// From which byte on the package was asked for, each time.
    asked: Vec<u64>,
}

/// The size of the pieces that a package comes in.
const PIECE: u64 = 3;

struct Pieces {
    left: &'static [u8],
    is_first: bool,
    gate: Option<mpsc::Receiver<()>>,
    breaks_off: bool,
}

impl Read for Pieces {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        if !std::mem::take(&mut self.is_first) {
            if self.breaks_off {
                return Err(io::ErrorKind::ConnectionReset.into());
            }
            if let Some(gate) = self.gate.take() {
                let _ = gate.recv_timeout(Duration::from_secs(10));
            }
        }
        self.left.read(&mut buffer[..PIECE as usize])
    }
}

impl Source for Pretend {
    fn releases(&self) -> Result<String> {
        self.0.lock().unwrap().releases.clone().ok_or(UpdateError::Unreachable)
    }

    fn open(&self, _: &str, from: u64) -> Result<Incoming> {
        let mut answers = self.0.lock().unwrap();
        if answers.is_offline {
            return Err(UpdateError::Unreachable);
        }
        answers.asked.push(from);
        let (left, gate) = (&answers.package[from as usize..], answers.gate.take());
        let body = Box::new(Pieces { left, is_first: true, gate, breaks_off: answers.breaks_off });
        Ok(Incoming { from, body })
    }
}

struct Test {
    updater: Arc<Updater>,
    github: Pretend,
    heard: mpsc::Receiver<Option<AppUpdate>>,
    temp: TempDir,
}

fn release(version: &str) -> String {
    let name = format!("previewplusplus-{version}-1.fc45.{}.rpm", std::env::consts::ARCH);
    let digest: String = Sha256::digest(PACKAGE).iter().map(|byte| format!("{byte:02x}")).collect();
    json!([{
        "tag_name": format!("fedora-v{version}"), "draft": false, "prerelease": true,
        "assets": [{
            "name": name, "size": PACKAGE.len(), "digest": format!("sha256:{digest}"),
            "browser_download_url": format!("https://github.com/{REPOSITORY}/releases/download/fedora-v{version}/{name}"),
        }],
    }])
    .to_string()
}

fn downloading(done: u64, flow: Flow) -> UpdateStep {
    UpdateStep::Downloading { done, size: SIZE, flow }
}

/// Written by another process. A file that this one had open for writing could not be started while
/// a different test is just starting something.
fn script(folder: &Path, name: &str, text: &str) {
    let write = "printf '#!/bin/sh\\n%s\\n' \"$1\" > \"$0\" && chmod +x \"$0\"";
    let written = Command::new("sh").arg("-c").arg(write).arg(folder.join(name)).arg(text).status().unwrap();
    assert!(written.success());
}

impl Test {
    /// Version 99.0.0 is out, and this app came as a package.
    fn new() -> Self {
        let temp = tempfile::tempdir().unwrap();
        let folder = temp.path();
        script(folder, "pkexec", "shift; exec \"$@\"");
        script(folder, "dnf", &format!("cp \"$3\" {0}/installed", folder.display()));
        script(folder, "program", "echo previewplusplus 99.0.0");
        let fedora = Fedora {
            version: 45,
            is_image_based: false,
            cache: folder.join("cache"),
            pkexec: folder.join("pkexec"),
            dnf: folder.join("dnf"),
            program: folder.join("program"),
        };
        Self::with(Install::Fedora(fedora), temp)
    }

    fn with(install: Install, temp: TempDir) -> Self {
        let answers = Answers {
            releases: Some(release("99.0.0")),
            package: PACKAGE,
            gate: None,
            breaks_off: false,
            is_offline: false,
            asked: Vec::new(),
        };
        let github = Pretend(Arc::new(Mutex::new(answers)));
        let updater = Arc::new(Updater::with_source(temp.path(), install, github.clone()));
        let (tell, heard) = mpsc::channel();
        updater.listen(move |update| drop(tell.send(update)));
        Self { updater, github, heard, temp }
    }

    fn answers(&self, change: impl FnOnce(&mut Answers)) {
        change(&mut self.github.0.lock().unwrap());
    }

    /// Waits until the update has come to a step like that, and returns it.
    fn wait(&self, is_it: impl Fn(&UpdateStep) -> bool) -> UpdateStep {
        loop {
            let heard = self.heard.recv_timeout(Duration::from_secs(10)).expect("nothing more happened");
            if let Some(update) = heard.filter(|update| is_it(&update.step)) {
                return update.step;
            }
        }
    }

    /// Waits until this is so.
    fn until(&self, is_it: impl Fn(&Self) -> bool) {
        let end = Instant::now() + Duration::from_secs(10);
        while !is_it(self) {
            assert!(Instant::now() < end, "it stays like this: {:?}", self.updater.state());
            std::thread::sleep(Duration::from_millis(1));
        }
    }

    fn step(&self) -> UpdateStep {
        self.updater.state().unwrap().step
    }

    /// Starts a download that waits for a word after its first piece.
    fn begin(&self) -> mpsc::Sender<()> {
        let (go_on, gate) = mpsc::channel();
        self.answers(|answers| answers.gate = Some(gate));
        self.updater.check().unwrap();
        self.updater.download();
        self.until(|test| test.step() == downloading(PIECE, Flow::Running));
        go_on
    }

    fn asked(&self) -> Vec<u64> {
        self.github.0.lock().unwrap().asked.clone()
    }

    /// How many packages there are, finished or not.
    fn leftovers(&self) -> usize {
        fs::read_dir(self.temp.path().join("cache")).map_or(0, Iterator::count)
    }
}

#[test]
fn a_new_version_is_offered_downloaded_and_installed() {
    let test = Test::new();
    let offered = test.updater.check().unwrap().unwrap();
    assert_eq!(offered.version, "99.0.0");
    assert_eq!(offered.running, env!("CARGO_PKG_VERSION"));
    assert!(offered.page.ends_with("/releases/tag/fedora-v99.0.0"));
    assert_eq!(offered.step, UpdateStep::Offered { size: SIZE });

    test.updater.download();
    test.wait(|step| *step == UpdateStep::Downloaded);
    assert!(!test.updater.is_installed(), "it waits until the window says that nothing gets lost");
    test.updater.install();
    test.wait(|step| *step == UpdateStep::Installed);
    assert!(test.updater.is_installed());
    assert_eq!(fs::read(test.temp.path().join("installed")).unwrap(), PACKAGE);
    assert_eq!(test.leftovers(), 0);
}

#[test]
fn nothing_newer_means_nothing_to_tell() {
    let test = Test::new();
    for version in ["0.0.1", env!("CARGO_PKG_VERSION")] {
        test.answers(|answers| answers.releases = Some(release(version)));
        assert_eq!(test.updater.check().unwrap(), None, "{version}");
    }
}

#[test]
fn the_daily_look_happens_once_and_keeps_quiet_about_problems() {
    let test = Test::new();
    test.answers(|answers| answers.releases = None);
    test.updater.check_daily();
    assert_eq!(test.updater.state(), None, "offline");
    assert!(test.updater.check().is_err(), "who asks gets an answer");

    test.answers(|answers| answers.releases = Some(release("99.0.0")));
    test.updater.check_daily();
    assert!(test.updater.state().is_some(), "being offline did not count as today's look");

    test.updater.put_off();
    assert_eq!(test.updater.state(), None);
    test.updater.check_daily();
    assert_eq!(test.updater.state(), None, "put off for today");
    assert!(test.updater.check().unwrap().is_some(), "unless the user asks");
}

#[test]
fn a_stopped_download_is_offered_again_and_leaves_nothing() {
    let test = Test::new();
    let go_on = test.begin();
    test.updater.stop();
    test.wait(|step| matches!(step, UpdateStep::Offered { .. }));

    // The next one starts while the first has not noticed yet.
    test.updater.download();
    test.wait(|step| *step == UpdateStep::Downloaded);
    go_on.send(()).unwrap();
    std::thread::sleep(Duration::from_millis(100));
    assert_eq!(test.updater.state().unwrap().step, UpdateStep::Downloaded);
    assert_eq!(test.leftovers(), 1, "only the second package is there");
    test.updater.put_off();
    assert_eq!(test.leftovers(), 0, "and it goes when it is not wanted");
}

#[test]
fn a_paused_download_goes_on_where_it_was() {
    let test = Test::new();
    let go_on = test.begin();
    test.updater.pause();
    assert_eq!(test.step(), downloading(PIECE, Flow::Paused), "at once, for the user");
    go_on.send(()).unwrap();
    let paused = downloading(2 * PIECE, Flow::Paused);
    test.until(|test| test.step() == paused);
    std::thread::sleep(Duration::from_millis(50));
    test.updater.pause();
    test.updater.install();
    test.updater.check().unwrap();
    assert_eq!(test.step(), paused, "nothing but the user ends it");

    test.updater.resume();
    test.wait(|step| *step == UpdateStep::Downloaded);
    assert_eq!(test.asked(), [0, 2 * PIECE], "only what was missing");
    test.updater.install();
    test.wait(|step| *step == UpdateStep::Installed);
    assert_eq!(fs::read(test.temp.path().join("installed")).unwrap(), PACKAGE);
}

#[test]
fn a_pause_that_ends_at_once_changes_nothing() {
    let test = Test::new();
    let go_on = test.begin();
    test.updater.pause();
    test.updater.resume();
    assert_eq!(test.step(), downloading(PIECE, Flow::Running));
    go_on.send(()).unwrap();
    test.wait(|step| *step == UpdateStep::Downloaded);
    assert_eq!(test.asked(), [0]);
}

#[test]
fn a_paused_download_can_be_stopped() {
    let test = Test::new();
    let go_on = test.begin();
    test.updater.pause();
    go_on.send(()).unwrap();
    test.until(|test| test.step() == downloading(2 * PIECE, Flow::Paused));
    test.updater.stop();
    assert_eq!(test.step(), UpdateStep::Offered { size: SIZE });
    test.until(|test| test.leftovers() == 0);
    test.updater.resume();
    assert_eq!(test.step(), UpdateStep::Offered { size: SIZE }, "there is nothing to go on with");
}

/// Loses the connection after the first piece.
fn lost() -> Test {
    let test = Test::new();
    test.answers(|answers| answers.breaks_off = true);
    test.updater.check().unwrap();
    test.updater.download();
    test.until(|test| !test.asked().is_empty());
    test.answers(|answers| (answers.breaks_off, answers.is_offline) = (false, true));
    test.until(|test| test.step() == downloading(PIECE, Flow::Waiting));
    test
}

#[test]
fn a_download_goes_on_by_itself_when_the_internet_is_back() {
    let test = lost();
    test.answers(|answers| answers.is_offline = false);
    test.wait(|step| *step == UpdateStep::Downloaded);
    assert_eq!(test.asked(), [0, PIECE], "only what was missing");
    test.updater.install();
    test.wait(|step| *step == UpdateStep::Installed);
    assert_eq!(fs::read(test.temp.path().join("installed")).unwrap(), PACKAGE);
}

#[test]
fn nobody_has_to_wait_with_a_download() {
    let test = lost();
    test.updater.resume();
    test.until(|test| test.step() == downloading(PIECE, Flow::Waiting));
    test.updater.pause();
    test.answers(|answers| answers.is_offline = false);
    std::thread::sleep(Duration::from_millis(1200));
    assert_eq!(test.step(), downloading(PIECE, Flow::Paused), "a pause lasts longer than being offline");
    test.updater.resume();
    test.wait(|step| *step == UpdateStep::Downloaded);

    let test = lost();
    test.updater.stop();
    assert_eq!(test.step(), UpdateStep::Offered { size: SIZE });
    test.until(|test| test.leftovers() == 0);
}

#[test]
fn a_download_that_fails_can_be_started_again() {
    let test = Test::new();
    // It ends too early, however often it is asked for.
    test.answers(|answers| (answers.package, answers.breaks_off) = (&PACKAGE[..PIECE as usize], true));
    test.updater.check().unwrap();
    test.updater.download();
    test.until(|test| {
        let step = test.step();
        if step == downloading(PIECE, Flow::Waiting) {
            test.updater.resume();
        }
        matches!(step, UpdateStep::Failed { .. })
    });
    let step = test.step();
    assert_eq!(step, UpdateStep::Failed { problem: "The download broke off.".into(), is_downloaded: false });

    test.answers(|answers| (answers.package, answers.breaks_off) = (PACKAGE, false));
    test.updater.retry();
    test.wait(|step| *step == UpdateStep::Downloaded);
}

/// Threads may start late, and then a stopped download runs next to the one after it.
#[test]
fn changing_ones_mind_quickly_does_no_harm() {
    let test = Test::new();
    test.updater.check().unwrap();
    for _ in 0..50 {
        test.updater.download();
        test.updater.pause();
        test.updater.resume();
        test.updater.stop();
    }
    for _ in 0..50 {
        test.updater.download();
        test.updater.pause();
        std::thread::yield_now();
        test.updater.resume();
    }
    test.updater.download();
    test.wait(|step| *step == UpdateStep::Downloaded);
    test.updater.install();
    test.wait(|step| *step == UpdateStep::Installed);
}

#[test]
fn a_wrong_file_is_never_installed() {
    let test = Test::new();
    test.answers(|answers| answers.package = b"something else!");
    test.updater.check().unwrap();
    test.updater.download();
    let step = test.wait(|step| matches!(step, UpdateStep::Failed { .. }));
    assert!(matches!(step, UpdateStep::Failed { problem, is_downloaded: false } if problem.contains("not the file")));
    test.updater.install();
    assert!(!test.temp.path().join("installed").exists());

    test.answers(|answers| answers.package = PACKAGE);
    test.updater.retry();
    test.wait(|step| *step == UpdateStep::Downloaded);
}

#[test]
fn after_a_missing_password_the_package_is_still_there() {
    let test = Test::new();
    script(test.temp.path(), "pkexec", "exit 126");
    test.updater.check().unwrap();
    test.updater.download();
    test.wait(|step| *step == UpdateStep::Downloaded);
    test.updater.install();
    let step = test.wait(|step| matches!(step, UpdateStep::Failed { .. }));
    assert_eq!(step, UpdateStep::Failed { problem: "The password was not given.".into(), is_downloaded: true });

    script(test.temp.path(), "pkexec", "shift; exec \"$@\"");
    test.answers(|answers| answers.package = b"would fail now");
    test.updater.retry();
    test.wait(|step| *step == UpdateStep::Installed);
}

#[test]
fn a_server_only_points_to_the_page() {
    let test = Test::with(Install::Server, tempfile::tempdir().unwrap());
    let offered = test.updater.check().unwrap().unwrap();
    assert!(matches!(offered.step, UpdateStep::ByHand { reason } if reason.contains("container")));
    test.updater.download();
    assert!(matches!(test.updater.state().unwrap().step, UpdateStep::ByHand { .. }));
}
