//! Rendered notes.

use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RenderRequest {
    /// The note being rendered, so relative links and pictures resolve.
    pub path: String,
    pub text: String,
}

/// Sanitised HTML. Math and diagrams are left as marked-up source for the page to typeset.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct RenderedNote {
    pub html: String,
    pub headings: Vec<Heading>,
    pub has_math: bool,
    pub has_diagrams: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Heading {
    pub level: usize,
    pub title: String,
    /// The heading's `id` in the rendered page.
    pub slug: String,
    /// Counted from zero.
    pub line: usize,
}
