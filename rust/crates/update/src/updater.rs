//! The way from "there is a new version" to "it is installed".

use crate::{Download, GitHub, Install, Package, Release, Result, Source, Version, read_releases, schedule::Schedule};
use model::update::{AppUpdate, UpdateStep};
use std::{
    ops::ControlFlow,
    path::Path,
    sync::{Arc, Mutex, MutexGuard, OnceLock, PoisonError},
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
    listener: OnceLock<Listener>,
}

struct Found {
    release: Release,
    step: Step,
}

enum Step {
    Offered,
    /// The number tells this download from an earlier one that is still stopping.
    Downloading {
        number: u64,
        done: u64,
    },
    Downloaded(Package),
    Installing,
    Installed,
    /// The package is kept if only installing it went wrong.
    Failed {
        problem: String,
        package: Option<Package>,
    },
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
            Ok(download) => {
                let number = next_number();
                found.step = Step::Downloading { number, done: 0 };
                let updater = self.clone();
                thread::spawn(move || updater.fetch(download, number));
            }
            Err(error) => found.step = Step::Failed { problem: error.to_string(), package: None },
        }
        self.tell(&guard);
    }

    fn fetch(&self, download: Download, number: u64) {
        let mut told = Instant::now();
        let result = download.run(&*self.source, |bytes| {
            let mut found = self.lock();
            let Some(done) = progress(&mut found, number) else { return ControlFlow::Break(()) };
            *done = bytes;
            if told.elapsed() >= PULSE {
                told = Instant::now();
                self.tell(&found);
            }
            ControlFlow::Continue(())
        });
        let mut found = self.lock();
        // Whoever stopped it has changed the step already.
        if progress(&mut found, number).is_some()
            && let Some(found) = &mut *found
        {
            found.step = match result {
                Ok(package) => Step::Downloaded(package),
                Err(error) => Step::Failed { problem: error.to_string(), package: None },
            };
        }
        self.tell(&found);
    }

    /// Stops a download. It is offered again.
    pub fn stop(&self) {
        let mut guard = self.lock();
        if let Some(found) = &mut *guard
            && matches!(found.step, Step::Downloading { .. })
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
            Step::Downloaded(package) | Step::Failed { package: Some(package), .. } => package,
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
            return Step::Failed { problem: error.to_string(), package: None };
        }
        match fedora.install(&package.path(), version) {
            Ok(()) => Step::Installed,
            Err(error) => Step::Failed { problem: error.to_string(), package: Some(package) },
        }
    }

    /// Goes back to where it went wrong.
    pub fn retry(self: &Arc<Self>) {
        let has_package = matches!(&*self.lock(), Some(Found { step: Step::Failed { package: Some(_), .. }, .. }));
        if has_package { self.install() } else { self.download() }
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
            Step::Downloading { done, .. } => UpdateStep::Downloading { done: *done, size },
            Step::Downloaded(_) => UpdateStep::Downloaded,
            Step::Installing => UpdateStep::Installing,
            Step::Installed => UpdateStep::Installed,
            Step::Failed { problem, .. } => UpdateStep::Failed { problem: problem.clone() },
        };
        let (running, version) = (Version::running().to_string(), release.version.to_string());
        Some(AppUpdate { running, version, page: release.page(), step })
    }

    /// Called while the state is still locked, so that changes are told in the order they happen.
    fn tell(&self, found: &Option<Found>) {
        if let Some(listener) = self.listener.get() {
            listener(self.describe(found));
        }
    }

    fn lock(&self) -> MutexGuard<'_, Option<Found>> {
        self.found.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// Where a download notes how far it is, unless it is no longer wanted.
fn progress(found: &mut Option<Found>, wanted: u64) -> Option<&mut u64> {
    match &mut found.as_mut()?.step {
        Step::Downloading { number, done } if *number == wanted => Some(done),
        _ => None,
    }
}

fn next_number() -> u64 {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}
