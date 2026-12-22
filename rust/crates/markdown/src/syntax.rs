//! The dialect, shared by the outline and the renderer so they always agree.

use pulldown_cmark::Options;
use regex::Regex;
use std::{collections::HashMap, sync::LazyLock};

/// A tag starts a word. What comes before the first letter of a text run is checked by the caller.
pub static TAG: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?:^|\s)(#(\p{L}[\p{L}\p{N}_/-]*))").expect("valid pattern"));

pub fn options() -> Options {
    Options::ENABLE_TABLES
        | Options::ENABLE_FOOTNOTES
        | Options::ENABLE_STRIKETHROUGH
        | Options::ENABLE_TASKLISTS
        | Options::ENABLE_MATH
        | Options::ENABLE_GFM
        | Options::ENABLE_WIKILINKS
        | Options::ENABLE_YAML_STYLE_METADATA_BLOCKS
}

/// Gives every heading an id that is unique within its note.
#[derive(Default)]
pub struct Slugs(HashMap<String, usize>);

impl Slugs {
    pub fn next(&mut self, title: &str) -> String {
        let slug = slug(title);
        let count = self.0.entry(slug.clone()).or_default();
        *count += 1;
        if *count == 1 { slug } else { format!("{slug}-{}", *count - 1) }
    }
}

pub fn slug(title: &str) -> String {
    let lower = title.trim().to_lowercase();
    let kept: String =
        lower.chars().filter(|c| c.is_alphanumeric() || c.is_whitespace() || "-_".contains(*c)).collect();
    let slug = kept.split_whitespace().collect::<Vec<_>>().join("-");
    if slug.is_empty() { lower } else { slug }
}

/// Turns byte offsets into line numbers, counted from zero.
pub struct Lines(Vec<usize>);

impl Lines {
    pub fn of(text: &str) -> Self {
        Self(std::iter::once(0).chain(text.match_indices('\n').map(|(index, _)| index + 1)).collect())
    }

    pub fn at(&self, offset: usize) -> usize {
        self.0.partition_point(|&start| start <= offset).saturating_sub(1)
    }
}
