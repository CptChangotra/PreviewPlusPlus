//! What was moved to the trash since the app was started, so that it can be undone.

use library::{Discarded, LibraryError, Result};
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Mutex, PoisonError},
};
use uuid::Uuid;

#[derive(Default)]
pub struct Trashed(Mutex<HashMap<Uuid, Discarded>>);

impl Trashed {
    /// Returns what to ask for to get it back.
    pub fn keep(&self, discarded: Discarded) -> Uuid {
        let id = Uuid::new_v4();
        self.0.lock().unwrap_or_else(PoisonError::into_inner).insert(id, discarded);
        id
    }

    /// Returns where it is again. After a failure it can be tried once more.
    pub fn restore(&self, id: Uuid) -> Result<PathBuf> {
        let mut kept = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        let discarded = kept.get(&id).ok_or(LibraryError::NotFound)?;
        discarded.restore()?;
        let original = discarded.original.clone();
        kept.remove(&id);
        Ok(original)
    }
}
