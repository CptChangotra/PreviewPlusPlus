//! Remembers how large the window was.

use serde::{Deserialize, Serialize};
use std::{fs, path::Path};
use tao::window::Window;

const FILE: &str = "window.json";

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Memory {
    pub width: f64,
    pub height: f64,
    pub is_maximized: bool,
}

impl Default for Memory {
    fn default() -> Self {
        Self { width: 1240.0, height: 820.0, is_maximized: false }
    }
}

impl Memory {
    pub fn load(data: &Path) -> Self {
        let known = fs::read(data.join(FILE)).ok().and_then(|content| serde_json::from_slice(&content).ok());
        known.unwrap_or_default()
    }

    pub fn remember(&mut self, window: &Window) {
        self.is_maximized = window.is_maximized();
        // The size of a maximised window is not the one to go back to.
        if !self.is_maximized {
            let size = window.inner_size().to_logical::<f64>(window.scale_factor());
            (self.width, self.height) = (size.width, size.height);
        }
    }

    /// Losing the size is not worth a message.
    pub fn save(self, data: &Path) {
        if let Ok(content) = serde_json::to_vec(&self) {
            let _ = fs::write(data.join(FILE), content);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn survives_a_restart_and_a_broken_file() {
        let data = tempfile::tempdir().unwrap();
        assert_eq!(Memory::load(data.path()), Memory::default());
        let memory = Memory { width: 900.0, height: 700.0, is_maximized: true };
        memory.save(data.path());
        assert_eq!(Memory::load(data.path()), memory);
        fs::write(data.path().join(FILE), "{").unwrap();
        assert_eq!(Memory::load(data.path()), Memory::default());
    }
}
