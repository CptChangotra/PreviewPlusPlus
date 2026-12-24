//! What the command line asks for.
//!
//! File managers and menus only know paths and links. `ppp` knows more, and hands it over as JSON.

use model::window::{LINK_SCHEME, Wish};
use std::path::{Path, PathBuf};

/// `paths` may be files, folders and links. `given` comes from `ppp`, or from the app before an update.
pub fn collect(paths: &[PathBuf], given: &[String]) -> Vec<Wish> {
    let mut wishes = Vec::new();
    for wish in given {
        match serde_json::from_str(wish) {
            Ok(wish) => wishes.push(wish),
            // From a version of the app that knows more, or less.
            Err(error) => tracing::warn!("“{wish}” means nothing to this version: {error}"),
        }
    }
    let is_link = |path: &&PathBuf| path.to_str().is_some_and(|path| path.starts_with(&format!("{LINK_SCHEME}:")));
    let (links, paths): (Vec<_>, Vec<_>) = paths.iter().partition(is_link);
    wishes.extend(links.iter().filter_map(|link| Wish::from_link(link.to_str()?)));
    let paths = paths.into_iter().map(|path| from_address(path).unwrap_or_else(|| path.clone()));
    let (folders, files): (Vec<_>, Vec<_>) = paths.partition(|path| path.is_dir());
    wishes.extend(folders.into_iter().map(|path| Wish::Folder { path: absolute(&path), temporary: false }));
    if !files.is_empty() {
        wishes.push(Wish::Files { paths: files.iter().map(|path| absolute(path)).collect() });
    }
    if wishes.is_empty() { vec![Wish::Window] } else { wishes }
}

/// File managers write `file:///home/a%20b.pdf`, because the app also takes links.
fn from_address(address: &Path) -> Option<PathBuf> {
    let path = address.to_str()?.strip_prefix("file://")?;
    let path = &path[path.find('/')?..];
    Some(percent_encoding::percent_decode_str(path).decode_utf8().ok()?.into_owned().into())
}

/// Relative paths mean nothing to an app that was started somewhere else.
fn absolute(path: &Path) -> String {
    let path = path.canonicalize().or_else(|_| std::path::absolute(path)).unwrap_or(path.to_owned());
    path.to_string_lossy().into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use uuid::Uuid;

    #[test]
    fn everything_can_come_at_once() {
        let temp = tempfile::tempdir().unwrap();
        let base = temp.path().canonicalize().unwrap();
        let (a, b, folder) = (base.join("a.pdf"), base.join("b.md"), base.join("notes"));
        std::fs::write(&a, "").unwrap();
        std::fs::create_dir(&folder).unwrap();
        let id = Uuid::new_v4();
        let link = PathBuf::from(format!("previewplusplus://open-group?id={id}"));
        let address = PathBuf::from(format!("file://{}", a.display()).replace(".pdf", "%2Epdf"));
        let given = [format!(r#"{{"wish":"place","id":"{id}","new_window":true}}"#), r#"{"wish":"magic"}"#.into()];
        let text = |path: &Path| path.to_str().unwrap().to_owned();
        assert_eq!(
            collect(&[address, folder.clone(), link, b.clone()], &given),
            [
                Wish::Place { id, new_window: true },
                Wish::Place { id, new_window: false },
                Wish::Folder { path: text(&folder), temporary: false },
                Wish::Files { paths: vec![text(&a), text(&b)] },
            ]
        );
        assert_eq!(collect(&[], &[]), [Wish::Window], "the usual start");
    }
}
