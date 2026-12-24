//! Remembers how large the windows were.

use serde::{Deserialize, Serialize};
use std::{collections::HashMap, fs, path::Path};
use tao::window::Window;
use uuid::Uuid;

const FILE: &str = "window.json";

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Size {
    pub width: f64,
    pub height: f64,
    pub is_maximized: bool,
    #[serde(default)]
    pub is_full_screen: bool,
}

impl Default for Size {
    fn default() -> Self {
        Self { width: 1180.0, height: 760.0, is_maximized: false, is_full_screen: false }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Memory {
    /// Of the window that was closed last.
    #[serde(flatten)]
    last: Size,
    /// By what the windows showed: a workspace or a group.
    #[serde(default)]
    places: HashMap<Uuid, Size>,
}

impl Memory {
    pub fn load(data: &Path) -> Self {
        let known = fs::read(data.join(FILE)).ok().and_then(|content| serde_json::from_slice(&content).ok());
        known.unwrap_or_default()
    }

    pub fn size_for(&self, place: Option<Uuid>) -> Size {
        place.and_then(|place| self.places.get(&place)).copied().unwrap_or(self.last)
    }

    pub fn remember(&mut self, place: Option<Uuid>, window: &Window, is_full_screen: bool) {
        let mut size = self.size_for(place);
        (size.is_maximized, size.is_full_screen) = (window.is_maximized(), is_full_screen);
        // The size of such a window is not the one to go back to.
        if !size.is_maximized && !size.is_full_screen {
            let inner = window.inner_size().to_logical::<f64>(window.scale_factor());
            (size.width, size.height) = (inner.width, inner.height);
        }
        self.keep(place, size);
    }

    fn keep(&mut self, place: Option<Uuid>, size: Size) {
        self.last = size;
        if let Some(place) = place {
            self.places.insert(place, size);
        }
    }

    /// Losing the size is not worth a message.
    pub fn save(&self, data: &Path) {
        if let Ok(content) = serde_json::to_vec(self) {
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
        let (small, large) = (
            Size { width: 900.0, height: 700.0, ..Size::default() },
            Size { width: 1500.0, height: 900.0, is_maximized: true, is_full_screen: true },
        );
        let place = Uuid::new_v4();
        let mut memory = Memory::default();
        memory.keep(Some(place), large);
        memory.keep(None, small);
        memory.save(data.path());
        let memory = Memory::load(data.path());
        assert_eq!(memory.size_for(Some(place)), large);
        assert_eq!((memory.size_for(None), memory.size_for(Some(Uuid::new_v4()))), (small, small));
        fs::write(data.path().join(FILE), "{").unwrap();
        assert_eq!(Memory::load(data.path()), Memory::default());
    }

    #[test]
    fn the_file_of_version_0_2_still_counts() {
        let data = tempfile::tempdir().unwrap();
        fs::write(data.path().join(FILE), r#"{"width":800.0,"height":600.0,"is_maximized":false}"#).unwrap();
        assert_eq!(Memory::load(data.path()).size_for(None).width, 800.0);
    }
}
