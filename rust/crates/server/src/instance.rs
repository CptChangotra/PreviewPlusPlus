//! Lets the command line find a running desktop app.

use serde::{Deserialize, Serialize};
use std::{fs, io, path::Path};

const FILE: &str = "running.json";

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Instance {
    pub port: u16,
    pub token: String,
}

impl Instance {
    /// Only the current user may read the file, because the token opens every document.
    pub fn publish(&self, data: &Path) -> io::Result<()> {
        fs::create_dir_all(data)?;
        let path = data.join(FILE);
        let _ = fs::remove_file(&path);
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
        serde_json::to_writer(options.open(path)?, self).map_err(io::Error::from)
    }

    pub fn find(data: &Path) -> Option<Self> {
        serde_json::from_slice(&fs::read(data.join(FILE)).ok()?).ok()
    }

    pub fn withdraw(data: &Path) {
        let _ = fs::remove_file(data.join(FILE));
    }
}
