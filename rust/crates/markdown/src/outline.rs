//! What a note contains.

use crate::{
    resolver::is_external,
    syntax::{Lines, Slugs, TAG, options},
};
use model::markdown::Heading;
use pulldown_cmark::{Event, LinkType, Parser, Tag, TagEnd, TextMergeWithOffset};

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Outline {
    pub headings: Vec<Heading>,
    pub links: Vec<NoteLink>,
    pub tags: Vec<NoteTag>,
}

/// A link or embedded file inside the workspace.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NoteLink {
    pub target: String,
    pub wiki: bool,
    pub line: usize,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NoteTag {
    /// Without the `#`.
    pub name: String,
    pub line: usize,
}

pub fn outline(text: &str) -> Outline {
    let lines = Lines::of(text);
    let mut outline = Outline::default();
    let mut slugs = Slugs::default();
    let mut heading: Option<(usize, usize, String)> = None;
    let mut in_code = false;
    let mut in_metadata = false;

    for (event, range) in TextMergeWithOffset::new(Parser::new_ext(text, options()).into_offset_iter()) {
        let line = lines.at(range.start);
        match event {
            Event::Start(Tag::Heading { level, .. }) => heading = Some((level as usize, line, String::new())),
            Event::End(TagEnd::Heading(_)) => {
                if let Some((level, line, title)) = heading.take() {
                    let slug = slugs.next(&title);
                    outline.headings.push(Heading { level, title, slug, line });
                }
            }
            Event::Start(Tag::CodeBlock(_)) => in_code = true,
            Event::End(TagEnd::CodeBlock) => in_code = false,
            Event::Start(Tag::MetadataBlock(_)) => in_metadata = true,
            Event::End(TagEnd::MetadataBlock(_)) => in_metadata = false,
            Event::Start(Tag::Link { link_type, dest_url, .. } | Tag::Image { link_type, dest_url, .. }) => {
                if !is_external(&dest_url) && !dest_url.starts_with('#') && !dest_url.starts_with("data:") {
                    let wiki = matches!(link_type, LinkType::WikiLink { .. });
                    outline.links.push(NoteLink { target: dest_url.into_string(), wiki, line });
                }
            }
            Event::Text(metadata) if in_metadata => front_matter_tags(&metadata, line, &mut outline.tags),
            Event::Text(words) if !in_code => {
                if let Some((.., title)) = &mut heading {
                    title.push_str(&words);
                }
                let starts_word = text[..range.start].chars().next_back().is_none_or(char::is_whitespace);
                for found in TAG.captures_iter(&words) {
                    if found[0].starts_with('#') && !starts_word {
                        continue;
                    }
                    let position = range.start + found.get(1).map_or(0, |tag| tag.start());
                    outline.tags.push(NoteTag { name: found[2].to_owned(), line: lines.at(position.min(text.len())) });
                }
            }
            Event::Code(words) | Event::InlineMath(words) => {
                if let Some((.., title)) = &mut heading {
                    title.push_str(&words);
                }
            }
            _ => {}
        }
    }
    outline
}

/// `tags: [a, b]`, `tags: a, b` and the form with one tag per line.
fn front_matter_tags(metadata: &str, first_line: usize, tags: &mut Vec<NoteTag>) {
    let mut in_list = false;
    for (index, line) in metadata.lines().enumerate() {
        let line = line.trim();
        let values = if let Some(item) = line.strip_prefix("- ").filter(|_| in_list) {
            item
        } else if let Some((key, rest)) = line.split_once(':').filter(|(key, _)| matches!(*key, "tags" | "tag")) {
            debug_assert!(!key.is_empty());
            in_list = rest.trim().is_empty();
            rest
        } else {
            in_list = false;
            continue;
        };
        for name in values.split(',') {
            let name = name.trim_matches([' ', '"', '\'', '#', '[', ']']);
            if !name.is_empty() {
                tags.push(NoteTag { name: name.to_owned(), line: first_line + index });
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_links_tags_and_headings_outside_code() {
        let note = "# Über `x` #1\n\nSee [[Other#Part|there]] and [pdf](a%20b.pdf#page=2), #exam/ss26.\n\n\
                    ```\n[[no]] #no\n```\n`[[no]]` [web](https://x.org)\n\n# Über x 1\n![[pic.png|200]]";
        let outline = outline(note);
        let slugs: Vec<_> = outline.headings.iter().map(|h| (h.slug.as_str(), h.line)).collect();
        assert_eq!(slugs, [("über-x-1", 0), ("über-x-1-1", 9)]);
        let links: Vec<_> = outline.links.iter().map(|l| (l.target.as_str(), l.wiki, l.line)).collect();
        assert_eq!(links, [("Other#Part", true, 2), ("a%20b.pdf#page=2", false, 2), ("pic.png", true, 10)]);
        assert_eq!(outline.tags, [NoteTag { name: "exam/ss26".into(), line: 2 }]);
    }

    #[test]
    fn reads_tags_from_front_matter() {
        let names = |note: &str| outline(note).tags.into_iter().map(|tag| tag.name).collect::<Vec<_>>();
        assert_eq!(names("---\ntags: [a, \"b\"]\n---\n"), ["a", "b"]);
        assert_eq!(names("---\ntitle: x\ntags:\n- c\n- d\nother:\n- e\n---\n"), ["c", "d"]);
    }

    #[test]
    fn a_hash_inside_a_word_is_not_a_tag() {
        assert!(outline("a#b **x**#y C# 100").tags.is_empty());
    }
}
