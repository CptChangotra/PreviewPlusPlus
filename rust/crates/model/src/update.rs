//! A newer version of the app, and how far installing it has come.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct AppUpdate {
    /// The version that is running.
    pub running: String,
    /// The newer one.
    pub version: String,
    /// Its page on GitHub, with what is new in it.
    pub page: String,
    pub step: UpdateStep,
}

/// Sizes are in bytes.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "name", rename_all = "snake_case")]
pub enum UpdateStep {
    Offered {
        size: u64,
    },
    /// This installation cannot replace itself.
    ByHand {
        reason: String,
    },
    Downloading {
        done: u64,
        size: u64,
    },
    Downloaded,
    Installing,
    /// The next start will be the new version.
    Installed,
    Failed {
        problem: String,
    },
}

/// Asks the desktop app to start again.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Restart {
    /// A document that is to be open again. Those in folders come back by themselves.
    pub open: Option<OpenAgain>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct OpenAgain {
    pub workspace: Uuid,
    pub path: String,
}
