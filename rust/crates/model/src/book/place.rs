//! Places in a book that one can come back to (Swift: EPUBSpot in NavigationHistoryStack.swift).

use serde::{Deserialize, Serialize};

/// Where a reader is within a chapter. Its lines can break elsewhere the next time, so it takes
/// more than a distance to find the place again.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BookSpot {
    /// The way through the page to the first words.
    pub address: Option<String>,
    /// How far the page was scrolled, in pixels.
    pub scrolled: Option<f64>,
    /// The same from 0 to 1.
    pub ratio: f64,
}

/// Some words that were looked for.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct BookMatch {
    pub chapter: usize,
    pub words: String,
    /// Which one of the places in the chapter that have these very words.
    pub nth: usize,
}
