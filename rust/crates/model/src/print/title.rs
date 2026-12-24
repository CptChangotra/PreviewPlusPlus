//! The title of a printed note, and its first heading (Swift: "Title & H1 Helpers" in MarkdownPDFExporter.swift).

use super::{PrintOptions, TitleSource};
use crate::document::DocumentKind;
use std::ops::Range;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Title {
    /// Empty if there is none.
    pub text: String,
    /// What gets printed below it. The note's own heading goes if it says the same.
    pub body: String,
}

pub fn title_for(markdown: &str, file_name: &str, options: &PrintOptions) -> Title {
    let untitled = Title { text: String::new(), body: markdown.to_owned() };
    if !options.include_title {
        return untitled;
    }
    let base = base_name(file_name);
    let text = match options.title_source {
        TitleSource::FileName => base.to_owned(),
        TitleSource::FirstHeading => first_heading(markdown).unwrap_or_else(|| base.to_owned()),
    };
    let text = text.trim().to_owned();
    if text.is_empty() {
        return untitled;
    }
    let lines: Vec<&str> = markdown.lines().collect();
    let repeated = leading_heading(&lines).filter(|(heading, _)| heading.to_lowercase() == text.to_lowercase());
    let body = match repeated {
        Some((_, place)) => [&lines[..place.start], &lines[place.end..]].concat().join("\n"),
        None => untitled.body,
    };
    Title { text, body }
}

/// The name without the ending of a note.
pub fn base_name(file_name: &str) -> &str {
    match file_name.rsplit_once('.') {
        Some((name, _)) if DocumentKind::detect(file_name) == Some(DocumentKind::Markdown) => name,
        _ => file_name,
    }
}

/// The first heading of the highest level, wherever it is.
pub fn first_heading(markdown: &str) -> Option<String> {
    let lines: Vec<&str> = markdown.lines().collect();
    let mut fence: Option<(char, usize)> = None;
    for index in after_front_matter(&lines)..lines.len() {
        let line = lines[index].trim();
        if let Some((mark, count)) = fence_mark(line) {
            match fence {
                None => fence = Some((mark, count)),
                Some((open, least)) if open == mark && count >= least && line.chars().all(|c| c == mark) => {
                    fence = None
                }
                Some(_) => {}
            }
            continue;
        }
        if fence.is_none()
            && let Some((heading, _)) = heading_at(&lines, index)
        {
            return Some(heading);
        }
    }
    None
}

/// The heading that the note begins with, and its lines.
fn leading_heading(lines: &[&str]) -> Option<(String, Range<usize>)> {
    let start = after_front_matter(lines);
    let first = start + lines[start..].iter().position(|line| !line.trim().is_empty())?;
    heading_at(lines, first)
}

fn heading_at(lines: &[&str], index: usize) -> Option<(String, Range<usize>)> {
    let line = lines[index].trim();
    if let Some(heading) = marked_heading(line) {
        return Some((heading, index..index + 1));
    }
    let is_underlined = lines.get(index + 1).is_some_and(|next| {
        let next = next.trim();
        !next.is_empty() && next.chars().all(|c| c == '=')
    });
    (is_underlined && !line.is_empty() && !line.starts_with('#')).then(|| (line.to_owned(), index..index + 2))
}

/// "# Heading #"
fn marked_heading(line: &str) -> Option<String> {
    let text = line.strip_prefix('#').filter(|rest| rest.starts_with([' ', '\t']))?.trim();
    // Marks at the end belong to the heading only when nothing separates them from it.
    let open = text.trim_end_matches('#');
    let text = if open.is_empty() || open.ends_with([' ', '\t']) { open.trim_end() } else { text };
    (!text.is_empty()).then(|| text.to_owned())
}

fn after_front_matter(lines: &[&str]) -> usize {
    if lines.first().is_none_or(|line| line.trim() != "---") {
        return 0;
    }
    let end = lines[1..].iter().position(|line| matches!(line.trim(), "---" | "..."));
    end.map_or(0, |end| end + 2)
}

fn fence_mark(line: &str) -> Option<(char, usize)> {
    let mark = line.chars().next().filter(|mark| matches!(mark, '`' | '~'))?;
    let count = line.chars().take_while(|c| *c == mark).count();
    (count >= 3).then_some((mark, count))
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOTE: &str = "---\ntitle: Ignored\n---\n\n# Quarterly Notes\n\nBody text.";

    #[test]
    fn a_heading_that_repeats_the_title_is_left_out() {
        let by_name = title_for(NOTE, "quarterly notes.MDOWN", &PrintOptions::default());
        assert_eq!((by_name.text.as_str(), by_name.body.contains('#')), ("quarterly notes", false));

        let options = PrintOptions { title_source: TitleSource::FirstHeading, ..PrintOptions::default() };
        let by_heading = title_for(NOTE, "Random.md", &options);
        assert_eq!((by_heading.text.as_str(), by_heading.body.contains('#')), ("Quarterly Notes", false));

        let other = title_for(NOTE, "Random.md", &PrintOptions::default());
        assert_eq!((other.text.as_str(), other.body.as_str()), ("Random", NOTE));

        let none = title_for(NOTE, "Random.md", &PrintOptions { include_title: false, ..PrintOptions::default() });
        assert_eq!((none.text.as_str(), none.body.as_str()), ("", NOTE));
    }

    #[test]
    fn code_has_no_headings() {
        assert_eq!(first_heading("```sh\n# not this\n```\n\nThis\n===\n").as_deref(), Some("This"));
        assert_eq!(first_heading("## Second\n#hash\n# C# #"), Some("C#".to_owned()));
        assert_eq!(first_heading("# C#"), Some("C#".to_owned()));
        assert_eq!(first_heading("nothing"), None);
    }
}
