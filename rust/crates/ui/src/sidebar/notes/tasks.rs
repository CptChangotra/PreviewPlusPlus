use super::outline::Entry;

/// "- [ ] …" and "- [x] …", except in blocks of code.
pub fn tasks(text: &str) -> Vec<Entry> {
    let mut is_code = false;
    let task = |(line, content): (usize, &str)| {
        let content = content.trim_start();
        if content.starts_with("```") || content.starts_with("~~~") {
            is_code = !is_code;
            return None;
        }
        let item = ["- ", "* ", "+ "].iter().find_map(|bullet| content.strip_prefix(bullet)).filter(|_| !is_code)?;
        let (is_done, text) = match item.get(..4)? {
            "[ ] " => (false, &item[4..]),
            "[x] " | "[X] " => (true, &item[4..]),
            _ => return None,
        };
        Some(Entry::Task { is_done, text: text.trim().to_owned(), line })
    };
    text.lines().enumerate().filter_map(task).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_tasks_outside_of_code() {
        let found = tasks("- [ ] read ü\n```\n- [ ] no\n```\n  * [x] done\n- [] no\n- plain");
        let expected = [(false, "read ü", 0), (true, "done", 4)];
        let expected = expected.map(|(is_done, text, line)| Entry::Task { is_done, text: text.into(), line });
        assert_eq!(found, expected);
    }
}
