//! The way from "there is a new version" to "it is installed".

use crate::{
    Download, GitHub, Install, Package, Release, Result, Source, UpdateError, Version, patience::Patience,
    read_releases, schedule::Schedule,
};
use model::update::{AppUpdate, Flow, UpdateStep};
use std::{
    ops::ControlFlow,
    path::Path,
    sync::{Arc, Condvar, Mutex, MutexGuard, OnceLock, PoisonError},
    thread,
    time::{Duration, Instant},
};

/// How often a download says how far it is.
const PULSE: Duration = Duration::from_millis(200);

type Listener = Box<dyn Fn(Option<AppUpdate>) + Send + Sync>;

/// Everything slow happens on threads of its own, which end with the app and never hold it up.
pub struct Updater {
    install: Install,
    source: Box<dyn Source>,
    schedule: Schedule,
    /// `None` while there is nothing to tell.
    found: Mutex<Option<Found>>,
    /// Wakes a download that waits for the internet, when the user does something.
    changed: Condvar,
    listener: OnceLock<Listener>,
}

struct Found {
    release: Release,
    step: Step,
}

enum Step {
    Offered,
    Downloading(Progress),
    /// Nothing is running, and what has arrived rests here.
    Paused(Download),
    Downloaded(Package),
    Installing,
    Installed,
    Failed {
        problem: String,
        kept: Kept,
    },
}

/// Shared by the thread that downloads and everybody who wants something from it.
struct Progress {
    /// Tells this download from an earlier one that is still stopping.
    number: u64,
    done: u64,
    /// `Paused` until the thread has noticed. Then the step is [`Step::Paused`].
    flow: Flow,
}

/// What is still good after something went wrong.
enum Kept {
    Nothing,
    /// The download broke off, and can go on from there.
    Part(Download),
    /// Only installing it went wrong.
    Package(Package),
}

impl Step {
    fn failed(error: &UpdateError, kept: Kept) -> Self {
        Self::Failed { problem: error.to_string(), kept }
    }
}

impl Updater {
    /// `data` is the app's own folder.
    pub fn new(data: &Path, install: Install) -> Self {
        Self::with_source(data, install, GitHub)
    }

    pub fn with_source(data: &Path, install: Install, source: impl Source + 'static) -> Self {
        Self {
            install,
            source: Box::new(source),
            schedule: Schedule::new(data),
            found: Mutex::default(),
            changed: Condvar::new(),
            listener: OnceLock::new(),
        }
    }

    /// `listener` hears of every change from now on. There can be only one.
    pub fn listen(&self, listener: impl Fn(Option<AppUpdate>) + Send + Sync + 'static) {
        let _ = self.listener.set(Box::new(listener));
    }

    pub fn state(&self) -> Option<AppUpdate> {
        self.describe(&self.lock())
    }

    /// Asks GitHub, unless that has happened today. Being offline is no news.
    pub fn check_daily(&self) {
        if self.lock().is_none()
            && self.schedule.is_due()
            && let Err(error) = self.check()
        {
            tracing::debug!("No look for updates today: {error}");
        }
    }

    /// Asks GitHub now, which may take a while.
    pub fn check(&self) -> Result<Option<AppUpdate>> {
        let releases = read_releases(&self.source.releases()?)?;
        self.schedule.has_asked();
        let newest = self.install.newest(releases).filter(|release| release.version > Version::running());
        let mut found = self.lock();
        // One that is on its way is not disturbed.
        if found.as_ref().is_none_or(|found| matches!(found.step, Step::Offered | Step::Failed { .. })) {
            *found = newest.map(|release| Found { release, step: Step::Offered });
            self.tell(&found);
        }
        Ok(self.describe(&found))
    }

    /// Downloads what is offered.
    pub fn download(self: &Arc<Self>) {
        let mut guard = self.lock();
        let Some(found) = &mut *guard else { return };
        if !matches!(found.step, Step::Offered | Step::Failed { .. }) {
            return;
        }
        let (Install::Fedora(fedora), Some(file)) = (&self.install, self.install.package(&found.release)) else {
            return;
        };
        // Done here and not on the thread, where it could take the folder from a later download.
        match Download::prepare(file, &fedora.cache) {
            Ok(download) => self.begin(found, download),
            Err(error) => found.step = Step::failed(&error, Kept::Nothing),
        }
        self.tell(&guard);
    }

    fn begin(self: &Arc<Self>, found: &mut Found, download: Download) {
        let number = next_number();
        found.step = Step::Downloading(Progress { number, done: download.done(), flow: Flow::Running });
        let updater = self.clone();
        thread::spawn(move || updater.fetch(download, number));
    }

    fn fetch(&self, mut download: Download, number: u64) {
        let mut patience = Patience::default();
        while let Err(error) = self.advance(&mut download, number) {
            let mut guard = self.lock();
            // Whoever stopped it has changed the step already.
            let Some(progress) = wanted(&mut guard, number) else { return };
            let next = match (progress.flow, error) {
                (Flow::Paused, error) if error.is_passing() => Step::Paused(download),
                // The user went on just after the pause was noticed here.
                (_, UpdateError::Stopped) => continue,
                (_, error) => match patience.after(&error, download.done()) {
                    Some(delay) => {
                        progress.flow = Flow::Waiting;
                        self.tell(&guard);
                        let waits = |found: &mut _| wanted(found, number).is_some_and(|it| it.flow == Flow::Waiting);
                        drop(self.changed.wait_timeout_while(guard, delay, waits));
                        continue;
                    }
                    None if error.is_passing() => Step::failed(&error, Kept::Part(download)),
                    None => Step::failed(&error, Kept::Nothing),
                },
            };
            if let Some(found) = &mut *guard {
                found.step = next;
            }
            return self.tell(&guard);
        }
        let next = match download.finish() {
            Ok(package) => Step::Downloaded(package),
            Err(error) => Step::failed(&error, Kept::Nothing),
        };
        let mut guard = self.lock();
        if wanted(&mut guard, number).is_some()
            && let Some(found) = &mut *guard
        {
            found.step = next;
            self.tell(&guard);
        }
    }

    /// Downloads until the end, or until something is in the way.
    fn advance(&self, download: &mut Download, number: u64) -> Result<()> {
        // Without this, somebody who does not want it any more would wait for a connection.
        if wanted(&mut self.lock(), number).is_none_or(|progress| progress.flow == Flow::Paused) {
            return Err(UpdateError::Stopped);
        }
        let mut told = Instant::now();
        download.run(&*self.source, |bytes| {
            let mut guard = self.lock();
            let Some(progress) = wanted(&mut guard, number) else { return ControlFlow::Break(()) };
            progress.done = bytes;
            if progress.flow == Flow::Paused {
                return ControlFlow::Break(());
            }
            let is_back = std::mem::replace(&mut progress.flow, Flow::Running) == Flow::Waiting;
            if is_back || told.elapsed() >= PULSE {
                told = Instant::now();
                self.tell(&guard);
            }
            ControlFlow::Continue(())
        })
    }

    /// Lets a download rest. It keeps what has arrived for as long as the app is open.
    pub fn pause(&self) {
        let mut guard = self.lock();
        if let Some(Found { step: Step::Downloading(progress), .. }) = &mut *guard {
            progress.flow = Flow::Paused;
            self.tell(&guard);
        }
    }

    /// Goes on with a download that rests, waits or broke off.
    pub fn resume(self: &Arc<Self>) {
        let mut guard = self.lock();
        let Some(found) = &mut *guard else { return };
        match std::mem::replace(&mut found.step, Step::Offered) {
            // Its thread is still there.
            Step::Downloading(progress) => {
                found.step = Step::Downloading(Progress { flow: Flow::Running, ..progress });
            }
            Step::Paused(download) | Step::Failed { kept: Kept::Part(download), .. } => self.begin(found, download),
            other => found.step = other,
        }
        self.tell(&guard);
    }

    /// Stops a download. It is offered again.
    pub fn stop(&self) {
        let mut guard = self.lock();
        if let Some(found) = &mut *guard
            && matches!(found.step, Step::Downloading(_) | Step::Paused(_))
        {
            found.step = Step::Offered;
            self.tell(&guard);
        }
    }

    /// Says no more about it until it is time to ask again.
    pub fn put_off(&self) {
        let mut found = self.lock();
        if found.as_ref().is_some_and(|found| !matches!(found.step, Step::Installing)) {
            *found = None;
            self.tell(&found);
        }
    }

    /// Installs what was downloaded.
    pub fn install(self: &Arc<Self>) {
        let mut guard = self.lock();
        let Some(found) = &mut *guard else { return };
        let package = match std::mem::replace(&mut found.step, Step::Installing) {
            Step::Downloaded(package) | Step::Failed { kept: Kept::Package(package), .. } => package,
            other => {
                found.step = other;
                return;
            }
        };
        let version = found.release.version;
        self.tell(&guard);
        drop(guard);
        let updater = self.clone();
        thread::spawn(move || {
            let step = updater.put_in_place(package, version);
            let mut guard = updater.lock();
            if let Some(found) = &mut *guard {
                found.step = step;
            }
            updater.tell(&guard);
        });
    }

    fn put_in_place(&self, package: Package, version: Version) -> Step {
        let Install::Fedora(fedora) = &self.install else { return Step::Offered };
        if let Err(error) = package.check() {
            return Step::failed(&error, Kept::Nothing);
        }
        match fedora.install(&package.path(), version) {
            Ok(()) => Step::Installed,
            Err(error) => Step::failed(&error, Kept::Package(package)),
        }
    }

    /// Goes back to where it went wrong.
    pub fn retry(self: &Arc<Self>) {
        let next = match &*self.lock() {
            Some(Found { step: Step::Failed { kept: Kept::Package(_), .. }, .. }) => Self::install,
            Some(Found { step: Step::Failed { kept: Kept::Part(_), .. }, .. }) => Self::resume,
            _ => Self::download,
        };
        next(self);
    }

    /// Whether the next start will be another version.
    pub fn is_installed(&self) -> bool {
        matches!(&*self.lock(), Some(Found { step: Step::Installed, .. }))
    }

    fn describe(&self, found: &Option<Found>) -> Option<AppUpdate> {
        let Found { release, step } = found.as_ref()?;
        let size = self.install.package(release).map_or(0, |file| file.size);
        let step = match step {
            Step::Offered => match self.install.why_by_hand(release) {
                Some(reason) => UpdateStep::ByHand { reason },
                None => UpdateStep::Offered { size },
            },
            Step::Downloading(Progress { done, flow, .. }) => {
                UpdateStep::Downloading { done: *done, size, flow: *flow }
            }
            Step::Paused(download) => UpdateStep::Downloading { done: download.done(), size, flow: Flow::Paused },
            Step::Downloaded(_) => UpdateStep::Downloaded,
            Step::Installing => UpdateStep::Installing,
            Step::Installed => UpdateStep::Installed,
            Step::Failed { problem, kept } => {
                UpdateStep::Failed { problem: problem.clone(), is_downloaded: matches!(kept, Kept::Package(_)) }
            }
        };
        let (running, version) = (Version::running().to_string(), release.version.to_string());
        Some(AppUpdate { running, version, page: release.page(), step })
    }

    /// Called while the state is still locked, so that changes are told in the order they happen.
    fn tell(&self, found: &Option<Found>) {
        self.changed.notify_all();
        if let Some(listener) = self.listener.get() {
            listener(self.describe(found));
        }
    }

    fn lock(&self) -> MutexGuard<'_, Option<Found>> {
        self.found.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// How far the download with this number is, unless it is no longer wanted.
fn wanted(found: &mut Option<Found>, wanted: u64) -> Option<&mut Progress> {
    match &mut found.as_mut()?.step {
        Step::Downloading(progress) if progress.number == wanted => Some(progress),
        _ => None,
    }
}

fn next_number() -> u64 {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}
