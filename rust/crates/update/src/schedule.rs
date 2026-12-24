//! Asking once a day, however often the app is started.

use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

/// A little less than a day, so that someone who starts the app at nine every morning is not
/// told every other day.
const PAUSE: u64 = 20 * 60 * 60;

pub struct Schedule {
    file: PathBuf,
}

#[derive(Serialize, Deserialize)]
struct Asked {
    /// In seconds since 1970.
    at: u64,
}

impl Schedule {
    pub fn new(data: &Path) -> Self {
        Self { file: data.join("updates.json") }
    }

    pub fn is_due(&self) -> bool {
        let asked = fs::read(&self.file).ok().and_then(|content| serde_json::from_slice::<Asked>(&content).ok());
        asked.is_none_or(|Asked { at }| {
            // A time in the future means that the clock was wrong then.
            now().checked_sub(at).is_none_or(|passed| passed >= PAUSE)
        })
    }

    pub fn has_asked(&self) {
        self.write(now());
    }

    fn write(&self, at: u64) {
        // At worst it asks again.
        if let Ok(content) = serde_json::to_vec(&Asked { at }) {
            let _ = fs::write(&self.file, content);
        }
    }
}

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |since| since.as_secs())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_is_due_once_a_day() {
        let data = tempfile::tempdir().unwrap();
        let schedule = Schedule::new(data.path());
        assert!(schedule.is_due(), "never asked");
        schedule.has_asked();
        assert!(!schedule.is_due(), "just asked");
        schedule.write(now() - PAUSE + 60);
        assert!(!schedule.is_due(), "asked today");
        schedule.write(now() - PAUSE);
        assert!(schedule.is_due(), "asked yesterday");
    }

    #[test]
    fn a_wrong_clock_or_a_broken_file_does_not_stop_it() {
        let data = tempfile::tempdir().unwrap();
        let schedule = Schedule::new(data.path());
        schedule.write(now() + 1000 * PAUSE);
        assert!(schedule.is_due());
        fs::write(&schedule.file, "{").unwrap();
        assert!(schedule.is_due());
    }
}
