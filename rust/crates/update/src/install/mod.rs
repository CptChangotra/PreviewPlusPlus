//! How the app came onto this computer, which decides how a new version gets there.

mod fedora;

pub use fedora::{Fedora, PROGRAM};

use crate::{File, Release};
use std::path::PathBuf;

#[derive(Clone, Debug)]
pub enum Install {
    /// The package for Fedora. It can install the next one.
    Fedora(Fedora),
    /// Built from its source.
    Source,
    /// Not on this computer at all, but on a server or in a container that browsers talk to.
    Server,
}

impl Install {
    /// Finds out how the running desktop app was installed. Has to be asked before an update
    /// replaces the program. Packages will be downloaded to `cache`.
    pub fn here(cache: PathBuf) -> Self {
        Fedora::here(cache).map_or(Self::Source, Self::Fedora)
    }

    /// The newest release that is made for this installation.
    pub fn newest(&self, releases: Vec<Release>) -> Option<Release> {
        let fits = |release: &Release| !matches!(self, Self::Fedora(_)) || self.package(release).is_some();
        releases.into_iter().filter(fits).max_by_key(|release| release.version)
    }

    /// The file that updates this installation.
    pub fn package<'a>(&self, release: &'a Release) -> Option<&'a File> {
        match self {
            Self::Fedora(fedora) => fedora.package(release),
            Self::Source | Self::Server => None,
        }
    }

    /// Why the user has to install `release` themselves, if so.
    pub fn why_by_hand(&self, release: &Release) -> Option<String> {
        match self {
            Self::Fedora(fedora) => fedora.why_by_hand(release),
            Self::Source => Some("This one was built from its source, so it cannot replace itself.".into()),
            Self::Server => Some("This one runs on a server or in a container, and is updated there.".into()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Version;

    #[test]
    fn without_a_package_every_release_counts() {
        let release = |minor| Release { version: Version(0, minor, 0), files: Vec::new() };
        let releases = vec![release(9), release(10), release(2)];
        for install in [Install::Source, Install::Server] {
            let newest = install.newest(releases.clone()).unwrap();
            assert_eq!(newest, release(10));
            assert!(install.package(&newest).is_none() && install.why_by_hand(&newest).is_some());
        }
    }
}
