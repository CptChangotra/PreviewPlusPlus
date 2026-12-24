use library::{Folder, Result, file_paths};
use markdown::{Outline, outline};
use model::{
    document::DocumentKind,
    link::{Mention, TagCount},
};
use std::{
    collections::{BTreeMap, HashMap, HashSet},
    fs,
    time::SystemTime,
};

/// Notes longer than this are not worth holding up everything else for.
const MAX_NOTE_BYTES: u64 = 8 * 1024 * 1024;

#[derive(Default)]
pub struct Index {
    pub(crate) entries: BTreeMap<String, Entry>,
    /// Folded names to paths, for links that name a document without its folder.
    pub(crate) by_name: HashMap<String, Vec<String>>,
    pub(crate) by_folded_path: HashMap<String, String>,
}

pub(crate) struct Entry {
    pub kind: DocumentKind,
    modified: Option<SystemTime>,
    pub outline: Outline,
    /// The note's lines, for snippets.
    lines: Vec<String>,
}

impl Index {
    /// Catches up with the disk, reading only notes that changed.
    pub fn refresh(&mut self, folder: &Folder) -> Result<()> {
        let mut previous = std::mem::take(&mut self.entries);
        for (path, kind) in file_paths(folder)? {
            let metadata = folder.existing(&path).and_then(|real| Ok(fs::metadata(real)?)).ok();
            let modified = metadata.as_ref().and_then(|metadata| metadata.modified().ok());
            let entry = match previous.remove(&path) {
                Some(entry) if entry.modified == modified && modified.is_some() => entry,
                _ => {
                    let is_note = kind == DocumentKind::Markdown;
                    let is_small = metadata.is_some_and(|metadata| metadata.len() <= MAX_NOTE_BYTES);
                    let text = if is_note && is_small { library::read_text(folder, &path).ok() } else { None };
                    let text = text.map(|file| file.text).unwrap_or_default();
                    Entry { kind, modified, outline: outline(&text), lines: text.lines().map(str::to_owned).collect() }
                }
            };
            self.entries.insert(path, entry);
        }
        self.index_names();
        Ok(())
    }

    /// Notes that link to `path`.
    pub fn backlinks(&self, path: &str) -> Vec<Mention> {
        self.mentions(|source, outline| {
            let links = outline.links.iter();
            links.filter(|link| self.resolve(link, source).as_deref() == Some(path)).map(|link| link.line).collect()
        })
        .into_iter()
        .filter(|mention| mention.path != path)
        .collect()
    }

    /// Uses of a tag. `#project` also finds `#project/app`.
    pub fn tagged(&self, tag: &str) -> Vec<Mention> {
        let wanted = tag.to_lowercase();
        self.mentions(|_, outline| {
            let is_wanted =
                |name: &str| name.strip_prefix(&wanted).is_some_and(|rest| rest.is_empty() || rest.starts_with('/'));
            outline.tags.iter().filter(|tag| is_wanted(&tag.name.to_lowercase())).map(|tag| tag.line).collect()
        })
    }

    pub fn tags(&self) -> Vec<TagCount> {
        // The first spelling found stands for all of them.
        let mut counts: BTreeMap<String, TagCount> = BTreeMap::new();
        for tag in self.entries.values().flat_map(|entry| &entry.outline.tags) {
            let count = counts.entry(tag.name.to_lowercase());
            count.or_insert_with(|| TagCount { name: tag.name.clone(), count: 0 }).count += 1;
        }
        counts.into_values().collect()
    }

    /// One mention per line, however often the line matches.
    fn mentions(&self, matching_lines: impl Fn(&str, &Outline) -> HashSet<usize>) -> Vec<Mention> {
        let mut mentions = Vec::new();
        for (path, entry) in &self.entries {
            let mut lines: Vec<usize> = matching_lines(path, &entry.outline).into_iter().collect();
            lines.sort_unstable();
            mentions.extend(lines.into_iter().map(|line| Mention {
                path: path.clone(),
                line,
                snippet: entry.lines.get(line).map(|text| text.trim().to_owned()).unwrap_or_default(),
            }));
        }
        mentions
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use library::write_new;

    fn workspace(files: &[(&str, &str)]) -> (tempfile::TempDir, Folder, Index) {
        let temp = tempfile::tempdir().unwrap();
        for (path, text) in files {
            let path = temp.path().join(path);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, text).unwrap();
        }
        let folder = Folder::open(temp.path()).unwrap();
        let mut index = Index::default();
        index.refresh(&folder).unwrap();
        (temp, folder, index)
    }

    #[test]
    fn finds_backlinks_across_folders() {
        let (_temp, folder, mut index) = workspace(&[
            ("week1/Vectors.md", "# Vectors\nSelf: [[Vectors]]"),
            ("week2/Matrices.md", "intro\nBuilds on [[vectors]] and [again](../week1/Vectors.md)."),
            ("slides.pdf", ""),
        ]);
        let expected = Mention {
            path: "week2/Matrices.md".into(),
            line: 1,
            snippet: "Builds on [[vectors]] and [again](../week1/Vectors.md).".into(),
        };
        assert_eq!(index.backlinks("week1/Vectors.md"), [expected]);
        assert!(index.backlinks("slides.pdf").is_empty());

        write_new(&folder, "", "New.md", b"[[slides.pdf#page=2]]").unwrap();
        index.refresh(&folder).unwrap();
        assert_eq!(index.backlinks("slides.pdf")[0].path, "New.md");
    }

    #[test]
    fn the_graph_knows_notes_that_are_still_missing() {
        let (_temp, _folder, index) =
            workspace(&[("a.md", "[[b]] [[Later#Idea]] ![[gone.png]] [site](https://example.com)"), ("b.md", "[[a]]")]);
        let graph = index.graph();
        assert_eq!(graph.edges, [(0, 1)]);
        assert_eq!(graph.missing, [(0, "Later".to_owned())]);
    }

    #[test]
    fn tags_ignore_case_and_include_nested_ones() {
        let (_temp, _folder, index) = workspace(&[("a.md", "#Exam and #exam\n#exam/ss26\n#example")]);
        assert_eq!(index.tagged("exam").iter().map(|m| m.line).collect::<Vec<_>>(), [0, 1]);
        assert_eq!(
            index.tags().iter().map(|t| (t.name.as_str(), t.count)).collect::<Vec<_>>(),
            [("Exam", 2), ("exam/ss26", 1), ("example", 1)]
        );
    }
}
