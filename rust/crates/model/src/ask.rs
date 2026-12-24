//! "Ask": the text of a document as a question for a chat site.
//!
//! Swift: AskProvider and AskPrompt in PreviewAI. Nothing is sent anywhere: the text is copied,
//! and the user pastes it.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AskSite {
    #[default]
    ChatGpt,
    Claude,
    Gemini,
}

impl AskSite {
    pub const ALL: [Self; 3] = [Self::ChatGpt, Self::Claude, Self::Gemini];

    pub const fn label(self) -> &'static str {
        match self {
            Self::ChatGpt => "ChatGPT",
            Self::Claude => "Claude",
            Self::Gemini => "Gemini",
        }
    }

    /// Never carries text of the document. That would reach the site before the user chose to send anything.
    pub const fn url(self) -> &'static str {
        match self {
            Self::ChatGpt => "https://chatgpt.com/",
            Self::Claude => "https://claude.ai/new",
            Self::Gemini => "https://gemini.google.com/app",
        }
    }
}

/// About 10,000 tokens of English. The smallest free chat window is around 16,000, which also
/// has to hold the answer.
pub const LIMIT: usize = 40_000;

/// Text of a document, and where in it that text is.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Excerpt {
    pub text: String,
    /// "pages 3–9 of 200"
    pub location: Option<String>,
    /// As in "Copied the whole PDF".
    pub name: String,
}

/// What the question is about.
#[derive(Clone, Debug, Default)]
pub struct Question {
    pub file_name: String,
    /// Where the reader is, such as "page 12". Used when nothing is selected.
    pub position: Option<String>,
    pub selection: String,
    pub selection_location: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Prompt {
    pub text: String,
    /// "your selection and the whole PDF"
    pub copied: String,
}

/// How much text around a selection there is room for. `None` when the selection is long enough to stand alone.
pub fn room_beside(selection: &str) -> Option<usize> {
    let count = selection.chars().count();
    (count <= LIMIT / 2).then(|| LIMIT - count)
}

/// `None` when there is nothing to ask about.
pub fn prompt(excerpt: Excerpt, question: &Question) -> Option<Prompt> {
    let selected = question.selection.trim();
    let room = room_beside(selected);
    let context = excerpt.text.trim();
    let stands_alone = !selected.is_empty() && (room.is_none() || context.is_empty() || context == selected);
    let (context, location, selected) = if stands_alone {
        (selected, question.selection_location.clone(), "")
    } else {
        (context, excerpt.location, selected)
    };
    if context.is_empty() {
        return None;
    }
    let room = if selected.is_empty() { LIMIT } else { room.unwrap_or(LIMIT) };
    let (context, cut) = shorten(context, selected, room);

    let name = question.file_name.replace(['\n', '\r'], " ");
    let location = location.map(|location| format!(", {location}")).unwrap_or_default();
    let notice = match &cut {
        Some(Cut::Around) => "\n(This is only part of the file.)".to_owned(),
        Some(Cut::Start(kept)) => format!("\n(This is only {kept}.)"),
        None => String::new(),
    };
    let mut parts = vec![format!("From \"{name}\"{location}:"), format!("\"\"\"\n{context}\n\"\"\"{notice}")];
    if !selected.is_empty() {
        let place = question.selection_location.as_ref().map(|place| format!(", from {place}")).unwrap_or_default();
        parts.push(format!("I am asking about this part{place}:"));
        parts.push(format!("\"\"\"\n{selected}\n\"\"\""));
    } else if let Some(position) = question.position.as_ref().filter(|_| question.selection.is_empty()) {
        parts.push(format!("I am on {position}."));
    }
    parts.push("My question: ".to_owned());

    let whole = if stands_alone { "your selection".to_owned() } else { excerpt.name };
    let copied = match cut {
        Some(Cut::Around) => "the text around it".to_owned(),
        Some(Cut::Start(kept)) => kept,
        None => whole,
    };
    let copied = if selected.is_empty() { copied } else { format!("your selection and {copied}") };
    Some(Prompt { text: parts.join("\n\n"), copied })
}

enum Cut {
    /// Only what is around the selection was kept.
    Around,
    /// Only the beginning was kept: "the first 40,000 characters".
    Start(String),
}

fn shorten(context: &str, selected: &str, room: usize) -> (String, Option<Cut>) {
    let total = context.chars().count();
    if total <= room {
        return (context.to_owned(), None);
    }
    let found = (!selected.is_empty()).then(|| context.find(selected)).flatten();
    match found {
        Some(at) => {
            // Text on both sides of the selection, or more on one side when it is near an end.
            let before = context[..at].chars().count();
            let margin = room.saturating_sub(selected.chars().count()) / 2;
            let start = before.saturating_sub(margin).min(total - room);
            (context.chars().skip(start).take(room).collect(), Some(Cut::Around))
        }
        None => {
            let kept = format!("the first {} characters", with_commas(room));
            (context.chars().take(room).collect(), Some(Cut::Start(kept)))
        }
    }
}

/// 40000 becomes "40,000".
fn with_commas(number: usize) -> String {
    let digits = number.to_string();
    let mut text = String::new();
    for (index, digit) in digits.chars().enumerate() {
        if index > 0 && (digits.len() - index).is_multiple_of(3) {
            text.push(',');
        }
        text.push(digit);
    }
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    fn whole(text: &str) -> Excerpt {
        Excerpt { text: text.into(), location: Some("all 3 pages".into()), name: "the whole PDF".into() }
    }

    #[test]
    fn a_document_comes_with_its_source() {
        let question =
            Question { file_name: "Rings.pdf".into(), position: Some("page 2".into()), ..Default::default() };
        let prompt = prompt(whole(" ice "), &question).unwrap();
        let text = "From \"Rings.pdf\", all 3 pages:\n\n\"\"\"\nice\n\"\"\"\n\nI am on page 2.\n\nMy question: ";
        assert_eq!(prompt.text, text);
        assert_eq!(prompt.copied, "the whole PDF");
    }

    #[test]
    fn a_selection_comes_with_the_text_around_it() {
        let question = Question {
            file_name: "Rings.pdf".into(),
            selection: "ice".into(),
            selection_location: Some("page 2".into()),
            ..Default::default()
        };
        let short = prompt(whole("water ice"), &question).unwrap();
        assert!(short.text.contains("I am asking about this part, from page 2:\n\n\"\"\"\nice\n\"\"\""));
        assert_eq!(short.copied, "your selection and the whole PDF");

        let long = format!("{}ice{}", "ä".repeat(LIMIT), "b".repeat(LIMIT));
        let cut = prompt(whole(&long), &question).unwrap();
        assert!(cut.text.contains("äiceb") && cut.text.contains("(This is only part of the file.)"));
        assert_eq!(cut.copied, "your selection and the text around it");

        let alone = prompt(Excerpt::default(), &question).unwrap();
        assert!(alone.text.starts_with("From \"Rings.pdf\", page 2:\n\n\"\"\"\nice"));
        assert_eq!(alone.copied, "your selection");
    }

    #[test]
    fn long_documents_are_cut_and_empty_ones_refused() {
        let question = Question { file_name: "a.md".into(), ..Default::default() };
        let cut = prompt(whole(&"x".repeat(LIMIT + 1)), &question).unwrap();
        assert_eq!(cut.copied, "the first 40,000 characters");
        assert!(prompt(whole("  "), &question).is_none());
    }
}
