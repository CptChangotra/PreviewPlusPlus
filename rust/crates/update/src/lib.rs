//! Keeps the app up to date.
//!
//! * `github` asks for the releases and fetches files, `release` reads what it answers.
//! * `install` knows how the app came onto this computer, and so how a new version does.
//! * `download` fetches a package and checks that it is the one GitHub has.
//! * `patience` decides how long a download waits for the internet.
//! * `schedule` keeps the asking to once a day.
//! * `updater` puts the steps together and says how far they are.
//!
//! GitHub sees a visitor who reads a public page. Nothing about the user is sent.

mod download;
mod error;
mod folder;
mod github;
mod install;
mod patience;
mod release;
mod schedule;
mod updater;
mod version;

pub use download::{Download, Package};
pub use error::{Result, UpdateError};
pub use github::{GitHub, Incoming, Source};
pub use install::{Fedora, Install, PROGRAM};
pub use release::{File, Release, read_releases};
pub use updater::Updater;
pub use version::Version;

/// Where the releases are.
pub const REPOSITORY: &str = "M-Akram-H/PreviewPlusPlus";
