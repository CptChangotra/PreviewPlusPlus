//! What was open last without a workspace, and the books (Swift: RecentIndependentFile, RecentEPUBBook).

use crate::document::DocumentKind;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Recent {
    /// Absolute.
    pub path: String,
    pub kind: DocumentKind,
    pub title: String,
    /// Where the reader was. Only books have it.
    #[serde(default)]
    pub place: Option<BookPlace>,
    /// In seconds since 1970. The server fills it in.
    #[serde(default)]
    pub opened: i64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BookPlace {
    /// Counted from zero.
    pub chapter: usize,
    /// How far down the chapter, from 0 to 1.
    pub ratio: f64,
}

impl BookPlace {
    /// "Ch. 3 • 40%"
    pub fn label(self) -> String {
        let chapter = format!("Ch. {}", self.chapter + 1);
        if self.ratio > 0.005 {
            format!("{chapter} • {}%", (self.ratio.clamp(0.0, 1.0) * 100.0).round())
        } else {
            chapter
        }
    }
}

/// "5m ago"
pub fn ago(seconds: i64) -> String {
    match seconds {
        ..60 => "Just now".to_owned(),
        60..3600 => format!("{}m ago", seconds / 60),
        3600..86400 => format!("{}h ago", seconds / 3600),
        _ => format!("{}d ago", seconds / 86400),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn says_where_and_when() {
        assert_eq!(BookPlace { chapter: 2, ratio: 0.4 }.label(), "Ch. 3 • 40%");
        assert_eq!(BookPlace { chapter: 0, ratio: 0.001 }.label(), "Ch. 1");
        assert_eq!([-5, 59, 60, 7200, 200_000].map(ago), ["Just now", "Just now", "1m ago", "2h ago", "2d ago"]);
    }
}
