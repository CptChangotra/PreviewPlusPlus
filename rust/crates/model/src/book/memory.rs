//! What is remembered about a book, wherever it is opened next (Swift: EPUBBookState).

use super::{BookLook, BookMark};
use crate::recent::BookPlace;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct BookState {
    pub place: BookPlace,
    /// The first words on the screen, as an EPUB address.
    pub address: Option<String>,
    /// How far the chapter was scrolled, in pixels.
    pub scrolled: Option<f64>,
    /// 1 is the normal size.
    pub zoom: Option<f64>,
    /// `None` looks as all books do.
    pub look: Option<BookLook>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BookMemory {
    /// `None` for a book that is opened for the first time.
    pub state: Option<BookState>,
    pub marks: Vec<BookMark>,
}
