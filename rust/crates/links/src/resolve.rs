//! Where a link leads.
//!
//! Answers come only from the list of known documents, so no link can reach a file
//! outside the workspace.

use crate::Index;
use markdown::{NoteLink, split_anchor};
use model::{
    document::{DocumentKind, untagged},
    file::{file_name, file_stem, parent_of},
};
use unicode_normalization::UnicodeNormalization;

impl Index {
    pub(crate) fn resolve(&self, link: &NoteLink, source: &str) -> Option<String> {
        let (path, _) = split_anchor(&link.target, link.wiki);
        if path.is_empty() { Some(source.to_owned()) } else { self.find(&path, link.wiki, source) }
    }

    /// Finds the document a link in `source` names, as written but without its anchor.
    pub fn find(&self, target: &str, wiki: bool, source: &str) -> Option<String> {
        let target = target.replace('\\', "/");
        let folder = parent_of(source);
        // A leading slash means the workspace's own folder, never the computer's.
        let starts: &[&str] = if target.starts_with('/') {
            &[""]
        } else if wiki {
            &[folder, ""]
        } else {
            &[folder]
        };
        let target = target.trim_start_matches('/');
        for start in starts {
            if let Some(found) = normalize(start, target).and_then(|path| self.known(&path)) {
                return Some(found.to_owned());
            }
        }
        // A wikilink may leave the folder out. The closest document with that name wins.
        let candidates = self.by_name.get(&fold(target)).filter(|_| !target.contains('/') && wiki)?;
        candidates
            .iter()
            .min_by_key(|path| (parent_of(path) != folder, path.matches('/').count(), path.len(), path.as_str()))
            .cloned()
    }

    fn known(&self, path: &str) -> Option<&str> {
        if let Some((path, _)) = self.entries.get_key_value(path) {
            return Some(path);
        }
        let folded = fold(path);
        [folded.clone(), format!("{folded}.md")]
            .iter()
            .find_map(|path| self.by_folded_path.get(path))
            .map(String::as_str)
    }

    pub(crate) fn index_names(&mut self) {
        self.by_name.clear();
        self.by_folded_path.clear();
        for (path, entry) in &self.entries {
            self.by_folded_path.insert(fold(path), path.clone());
            self.by_name.entry(fold(file_name(path))).or_default().push(path.clone());
            if entry.kind == DocumentKind::Markdown {
                self.by_name.entry(fold(untagged(file_stem(path)))).or_default().push(path.clone());
            }
        }
    }
}

/// Ignores case and the different ways of storing "ü".
fn fold(text: &str) -> String {
    text.nfc().collect::<String>().to_lowercase()
}

/// Joins and tidies a relative path. `None` when it climbs out of the workspace.
fn normalize(folder: &str, target: &str) -> Option<String> {
    let mut parts: Vec<&str> = Vec::new();
    for part in folder.split('/').chain(target.split('/')) {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop()?;
            }
            part => parts.push(part),
        }
    }
    Some(parts.join("/"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use library::Folder;

    fn index(paths: &[&str]) -> (tempfile::TempDir, Index) {
        let temp = tempfile::tempdir().unwrap();
        for path in paths {
            let path = temp.path().join(path);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, "").unwrap();
        }
        let mut index = Index::default();
        index.refresh(&Folder::open(temp.path()).unwrap()).unwrap();
        (temp, index)
    }

    #[test]
    fn a_tag_in_the_name_breaks_no_link() {
        let (_temp, index) = index(&["Essay #todo.md", "Note.md"]);
        assert_eq!(index.find("Essay", true, "Note.md"), Some("Essay #todo.md".into()));
    }

    #[test]
    fn follows_the_rules_people_know_from_other_note_apps() {
        let (_temp, index) = index(&["Intro.md", "a/Intro.md", "a/b/Note.md", "a/Übung.pdf", "x/y/Deep.md"]);
        let find = |target, wiki| index.find(target, wiki, "a/b/Note.md");
        assert_eq!(find("deep", true).as_deref(), Some("x/y/Deep.md"));
        assert_eq!(find("deep", false), None, "plain links need the folder");
        assert_eq!(find("Intro", true).as_deref(), Some("Intro.md"), "the workspace's folder comes first");
        assert_eq!(find("../Intro.md", false).as_deref(), Some("a/Intro.md"));
        assert_eq!(find("/Intro.md", false).as_deref(), Some("Intro.md"));
        assert_eq!(find("u\u{308}bung.pdf", true).as_deref(), Some("a/Übung.pdf"));
        assert_eq!(find("../../../etc/passwd", false), None);
    }
}
