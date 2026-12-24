//! The last step before HTML leaves this crate.
//!
//! Notes may contain HTML of their own, and shared notes may contain hostile HTML.
//! Everything goes through one allow-list, including what the renderer produced.

use ammonia::Builder;
use std::{collections::HashSet, sync::LazyLock};

static CLEANER: LazyLock<Builder<'static>> = LazyLock::new(|| {
    let mut builder = Builder::default();
    builder
        .add_tags(["input", "section", "u"])
        .add_generic_attributes(["class", "id", "align"])
        .add_tag_attributes("a", ["data-path", "data-anchor", "data-target", "data-tag", "target"])
        .add_tag_attributes("input", ["type", "checked", "disabled", "data-line"])
        .add_tag_attributes("details", ["open"])
        .add_tag_attributes("pre", ["data-language"])
        .add_tag_attributes("img", ["loading"])
        .add_tag_attributes("span", ["data-source", "data-page", "data-height"])
        .url_schemes(HashSet::from(["http", "https", "mailto", "data"]))
        .attribute_filter(|element, attribute, value| match (element, attribute) {
            // Inline pictures are fine. Any other `data:` address could be a whole page.
            ("img", "src") => Some(value.into()),
            (_, "src" | "href") if value.trim_start().to_lowercase().starts_with("data:") => None,
            // The only form control a note needs is a checkbox.
            ("input", "type") if value != "checkbox" => None,
            _ => Some(value.into()),
        });
    builder
});

pub fn clean(html: &str) -> String {
    CLEANER.clean(html).to_string()
}
