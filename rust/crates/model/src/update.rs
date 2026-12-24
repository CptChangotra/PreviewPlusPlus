//! A newer version of the app, and how far installing it has come.

use serde::{Deserialize, Serialize};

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
