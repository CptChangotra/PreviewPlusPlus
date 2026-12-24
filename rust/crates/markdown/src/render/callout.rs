//! Coloured boxes: a quote that begins with `[!tip] Title` (Swift: MarkdownCallout in MarkdownPalette.swift).

use regex::Regex;
use std::sync::LazyLock;

/// `>` may already be gone, the title may be missing, and `-` or `+` makes the box foldable.
static HEAD: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^>?\s*(\[!([^\]\n]+)\]([-+]?)[ \t]*)([^\n]*)").expect("valid pattern"));

pub struct Callout {
    /// Shares its colour and icon with similar kinds.
    pub tone: &'static str,
    /// What the text begins with and nobody should see.
    pub marker: String,
    /// Stands in for a missing title.
    pub name: Option<String>,
    /// `Some(true)` for a box that can be folded and starts open.
    pub fold: Option<bool>,
}

impl Callout {
    /// Reads the first line of a quote.
    pub fn of(quote: &str) -> Option<Self> {
        let found = HEAD.captures(quote)?;
        let kind = found[2].trim().to_lowercase();
        let mut letters = kind.chars();
        let name = letters.next().map(|first| first.to_uppercase().chain(letters).collect());
        Some(Self {
            tone: tone(&kind),
            marker: found[1].to_owned(),
            name: name.filter(|_| found[4].trim().is_empty()),
            fold: match &found[3] {
                "" => None,
                sign => Some(sign == "+"),
            },
        })
    }

    pub fn opening(&self) -> String {
        let open = if self.fold == Some(true) { " open" } else { "" };
        match self.fold {
            Some(_) => {
                format!("<details class=\"callout {}\"{open}><summary class=\"callout-title\"><span>", self.tone)
            }
            None => format!("<div class=\"callout {}\"><div class=\"callout-title\"><span>", self.tone),
        }
    }

    pub const fn after_title(&self) -> &'static str {
        if self.fold.is_some() {
            "</span></summary><div class=\"callout-body\">"
        } else {
            "</span></div><div class=\"callout-body\">"
        }
    }

    pub const fn closing(&self) -> &'static str {
        if self.fold.is_some() { "</div></details>" } else { "</div></div>" }
    }
}

fn tone(kind: &str) -> &'static str {
    match kind {
        "tip" | "hint" => "tone-tip",
        "success" | "check" | "done" => "tone-success",
        "question" | "help" | "faq" => "tone-question",
        "warning" | "attention" => "tone-warning",
        "danger" | "error" | "caution" | "bug" | "failure" | "fail" | "missing" => "tone-danger",
        "important" | "example" => "tone-important",
        "abstract" | "summary" | "tldr" => "tone-abstract",
        "quote" | "cite" => "tone-quote",
        _ => "tone-note",
    }
}
