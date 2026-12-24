//! Pictures that browsers cannot show, turned into ones that they can. A window asks for the same
//! ones again and again, and reading a photo takes a moment.

use super::{Documents, pdf_cache::Stamp};
use crate::{error::Result, projects::Project};
use library::read_bytes;
use std::{
    path::PathBuf,
    sync::{Arc, Mutex, PoisonError},
};

const CAPACITY: usize = 4;

/// The most recent one is last.
#[derive(Default)]
pub struct Foreign(Mutex<Vec<Readable>>);

/// The file, its version, and what stands for it.
type Readable = (PathBuf, Stamp, Arc<[u8]>);

impl Documents {
    /// The file, or what stands for it if browsers do not know its format.
    pub fn picture(&self, project: &Project, path: &str) -> Result<Arc<[u8]>> {
        if pictures::Foreign::detect(path).is_none() {
            return Ok(read_bytes(&project.folder, path)?.into());
        }
        let file = project.folder.existing(path)?;
        let stamp = Stamp::of(&file).map_err(library::LibraryError::from)?;
        let known = || self.foreign.0.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some((.., picture)) = known().iter().find(|(path, known, _)| (path, known) == (&file, &stamp)) {
            return Ok(picture.clone());
        }
        // Others can go on while this one is being read.
        let picture: Arc<[u8]> = pictures::readable(path, read_bytes(&project.folder, path)?)?.into();
        let mut known = known();
        known.retain(|(path, ..)| *path != file);
        if known.len() == CAPACITY {
            known.remove(0);
        }
        known.push((file, stamp, picture.clone()));
        Ok(picture)
    }
}
