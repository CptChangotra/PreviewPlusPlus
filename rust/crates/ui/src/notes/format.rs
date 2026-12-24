//! "Auto-Format Document" (Swift: MarkdownAutocompleteEngine.formatDocument, JSONDocumentFormatter).

/// Tidies a note up. Blocks of code stay as they are.
pub fn markdown(note: &str) -> String {
    let note = note.replace("\r\n", "\n").replace('\r', "\n");
    let mut output: Vec<String> = Vec::new();
    let mut is_code = false;
    for raw in note.split('\n') {
        let trimmed = raw.trim_matches([' ', '\t']);
        if trimmed.starts_with("```") || trimmed.starts_with("~~~") {
            is_code = !is_code;
            output.push(raw.to_owned());
        } else if is_code {
            output.push(raw.to_owned());
        } else if trimmed.is_empty() {
            // One empty line is enough, and none at the start.
            if output.last().is_some_and(|line| !line.is_empty()) {
                output.push(String::new());
            }
        } else {
            output.push(line(raw));
        }
    }
    while output.last().is_some_and(String::is_empty) {
        output.pop();
    }
    if output.is_empty() { String::new() } else { output.join("\n") + "\n" }
}

fn line(raw: &str) -> String {
    let line = raw.trim_end_matches([' ', '\t']);
    let hashes = line.len() - line.trim_start_matches('#').len();
    if (1..=6).contains(&hashes) {
        let title = &line[hashes..];
        // "#Title" was meant to be a heading.
        return if title.is_empty() || title.starts_with([' ', '\t']) {
            line.to_owned()
        } else {
            format!("{} {title}", &line[..hashes])
        };
    }
    // Two spaces at the end are a line break, and there on purpose.
    let end = if raw.ends_with("  ") { "  " } else { "" };
    let indent = &line[..line.len() - line.trim_start().len()];
    match line[indent.len()..].strip_prefix('+').filter(|rest| rest.starts_with([' ', '\t'])) {
        Some(item) => format!("{indent}- {}{end}", item.trim_start()),
        None => format!("{line}{end}"),
    }
}

/// Every value on its own line, with the names in order.
pub fn json(text: &str) -> Result<String, String> {
    let value: serde_json::Value = serde_json::from_str(text).map_err(|error| error.to_string())?;
    match value {
        serde_json::Value::Array(_) | serde_json::Value::Object(_) => {
            serde_json::to_string_pretty(&value).map_err(|error| error.to_string())
        }
        _ => Ok(text.trim().to_owned()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Swift: PreviewMarkdownTests.testAutoFormatAndToggleWrap
    #[test]
    fn tidies_everything_but_code() {
        let messy = "#Title   \r\n\r\n\r\n+   First item\n```py\n#keep_unmodified\n```\n";
        assert_eq!(markdown(messy), "# Title\n\n- First item\n```py\n#keep_unmodified\n```\n");
        assert_eq!(markdown("\n\na  \nb \n\n"), "a  \nb\n");
        assert_eq!(markdown(" \n"), "");
        assert_eq!(markdown("####### seven\n#"), "####### seven\n#\n");
    }

    #[test]
    fn json_is_spread_out() {
        assert_eq!(json(r#"{"b":[1],"a":null}"#).unwrap(), "{\n  \"a\": null,\n  \"b\": [\n    1\n  ]\n}");
        assert_eq!(json(" 12 ").unwrap(), "12");
        assert!(json("{").is_err());
    }
}
