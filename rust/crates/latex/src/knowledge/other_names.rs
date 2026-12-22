//! Names people expect LaTeX to know.

/// What to write instead of a command that does not exist here.
pub fn other_name(name: &str) -> Option<&'static str> {
    let mut lines = include_str!("../../data/other-names.txt").lines().filter_map(|line| line.split_once(" = "));
    lines.find(|(wrong, _)| *wrong == name).map(|(_, right)| right)
}

#[cfg(test)]
mod tests {
    use super::{super::command, *};

    #[test]
    fn only_lists_names_that_do_not_work() {
        for line in include_str!("../../data/other-names.txt").lines().filter(|line| !line.starts_with('#')) {
            let (wrong, right) = line.split_once(" = ").unwrap();
            assert!(command(wrong).is_none(), "\\{wrong} exists");
            let reading = crate::read(right, &Default::default());
            let is_command = command(right.trim_start_matches('\\')).is_some();
            assert!(is_command || reading.errors().next().is_none(), "{right}: {reading:?}");
        }
        assert_eq!(other_name("bm"), Some("\\boldsymbol"));
    }
}
