//! `#tags` in running text.

use crate::syntax::TAG;
use pulldown_cmark::{CowStr, Event};

/// Splits `words` so that every tag becomes a link. `starts_word` is false right after other text.
pub fn with_tags(words: CowStr<'_>, starts_word: bool) -> Vec<Event<'_>> {
    let mut events = Vec::new();
    let mut position = 0;
    for found in TAG.captures_iter(&words) {
        let (Some(tag), Some(name)) = (found.get(1), found.get(2)) else { continue };
        if tag.start() == 0 && !starts_word {
            continue;
        }
        events.push(Event::Text(words[position..tag.start()].to_owned().into()));
        // The pattern allows only letters, digits and `_/-`, so nothing needs escaping.
        let name = name.as_str();
        events.push(Event::InlineHtml(format!("<a class=\"tag\" href=\"#\" data-tag=\"{name}\">#{name}</a>").into()));
        position = tag.end();
    }
    if position == 0 {
        return vec![Event::Text(words)];
    }
    events.push(Event::Text(words[position..].to_owned().into()));
    events
}
