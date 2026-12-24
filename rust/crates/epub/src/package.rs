//! The book's own description of itself.

use crate::{
    EpubError, Result,
    archive::{Archive, resolve},
    contents,
    xml::{Node, attribute, walk},
};
use model::book::{Book, Chapter};
use std::collections::HashMap;

/// The book, and the name of its cover picture.
pub fn read(archive: &mut Archive) -> Result<(Book, Option<String>)> {
    let container = archive.read("META-INF/container.xml").map_err(|_| EpubError::Unreadable)?;
    let package_path = package_path(&container).ok_or(EpubError::Unreadable)?;
    let package = Package::parse(&archive.read(&package_path)?);

    let titles = package
        .contents_href()
        .and_then(|href| resolve(&package_path, href))
        .and_then(|path| Some(contents::titles(&archive.read(&path).ok()?, &path)))
        .unwrap_or_default();
    let chapters: Vec<Chapter> = package
        .spine
        .iter()
        .filter_map(|id| resolve(&package_path, package.files.get(id)?))
        .enumerate()
        .map(|(index, href)| Chapter {
            title: titles.get(&href).cloned().unwrap_or_else(|| format!("Section {}", index + 1)),
            href,
        })
        .collect();
    let cover = package.cover_href().and_then(|href| resolve(&package_path, href));
    let title = package.title.unwrap_or_default();
    Ok((Book { title, author: package.author, chapters, is_fixed: package.is_fixed }, cover))
}

fn package_path(container: &[u8]) -> Option<String> {
    let mut path = None;
    walk(container, |node| {
        if let Node::Open { name, attributes } = node
            && name == "rootfile"
            && path.is_none()
        {
            path = attribute(&attributes, "full-path").map(str::to_owned);
        }
    });
    path
}

#[derive(Default)]
struct Package {
    title: Option<String>,
    author: Option<String>,
    /// Manifest ids to file names.
    files: HashMap<String, String>,
    /// Chapters in reading order, by manifest id.
    spine: Vec<String>,
    /// The cover picture, the way EPUB 3 names it and the way EPUB 2 did, by manifest id.
    cover: Option<String>,
    cover_id: Option<String>,
    /// EPUB 3 contents.
    navigation: Option<String>,
    /// EPUB 2 contents.
    ncx: Option<String>,
    /// Its pages are laid out for good, like those of a comic.
    is_fixed: bool,
    /// What the text of the open `<meta property="…">` is about.
    property: Option<String>,
}

impl Package {
    fn parse(bytes: &[u8]) -> Self {
        let mut package = Self::default();
        let mut text = String::new();
        walk(bytes, |node| match node {
            Node::Open { name, attributes } => {
                text.clear();
                package.open(&name, &attributes);
            }
            Node::Text(part) => text.push_str(&part),
            Node::Close { name } => {
                let value = text.split_whitespace().collect::<Vec<_>>().join(" ");
                match name.as_str() {
                    "title" if package.title.is_none() && !value.is_empty() => package.title = Some(value),
                    "creator" if package.author.is_none() && !value.is_empty() => package.author = Some(value),
                    "meta" => {
                        let property = package.property.take();
                        package.is_fixed |= property.is_some_and(|property| is_fixed_layout(&property, &value));
                    }
                    _ => {}
                }
                text.clear();
            }
        });
        package
    }

    fn open(&mut self, name: &str, attributes: &[(String, String)]) {
        let get = |name| attribute(attributes, name);
        match name {
            "item" => {
                let (Some(id), Some(href)) = (get("id"), get("href")) else { return };
                self.files.insert(id.to_owned(), href.to_owned());
                let has = |wanted| get("properties").is_some_and(|all| all.split_whitespace().any(|one| one == wanted));
                if has("nav") {
                    self.navigation = Some(href.to_owned());
                }
                if has("cover-image") {
                    self.cover = Some(href.to_owned());
                }
                if get("media-type") == Some("application/x-dtbncx+xml") {
                    self.ncx = Some(href.to_owned());
                }
            }
            "itemref" => self.spine.extend(get("idref").map(str::to_owned)),
            "meta" => {
                self.property = get("property").map(str::to_owned);
                if get("name") == Some("cover") {
                    self.cover_id = get("content").map(str::to_owned);
                }
                // Before EPUB 3, it was all in attributes.
                self.is_fixed |= is_fixed_layout(get("name").unwrap_or_default(), get("content").unwrap_or_default());
            }
            _ => {}
        }
    }

    fn cover_href(&self) -> Option<&str> {
        let by_id = || self.files.get(self.cover_id.as_ref()?);
        self.cover.as_deref().or_else(|| by_id().map(String::as_str))
    }

    fn contents_href(&self) -> Option<&str> {
        self.navigation.as_deref().or(self.ncx.as_deref())
    }
}

fn is_fixed_layout(name: &str, value: &str) -> bool {
    let value = value.trim().to_lowercase();
    match name.trim().to_lowercase().as_str() {
        "rendition:layout" => value == "pre-paginated",
        "fixed-layout" => value == "true",
        _ => false,
    }
}
