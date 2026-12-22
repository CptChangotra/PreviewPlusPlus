//! Notes, books, links and tags.

use super::{
    Project, Result, encode,
    request::{get, post, put},
};
use model::{
    document::FileVersion,
    epub::Book,
    file::{SaveText, TextFile},
    link::{Graph, Mention, TagCount},
    markdown::{RenderRequest, RenderedNote},
};

impl Project {
    pub async fn text(self, path: &str) -> Result<TextFile> {
        get(&self.about("text", path)).await
    }

    pub async fn save_text(self, path: &str, save: &SaveText) -> Result<FileVersion> {
        put(&self.about("text", path), save).await
    }

    pub async fn render(self, note: &RenderRequest) -> Result<RenderedNote> {
        post(&self.at("render"), note).await
    }

    pub async fn backlinks(self, path: &str) -> Result<Vec<Mention>> {
        get(&self.about("backlinks", path)).await
    }

    pub async fn tags(self) -> Result<Vec<TagCount>> {
        get(&self.at("tags")).await
    }

    pub async fn tagged(self, tag: &str) -> Result<Vec<Mention>> {
        get(&self.at(&format!("tagged?tag={}", encode(tag)))).await
    }

    pub async fn graph(self) -> Result<Graph> {
        get(&self.at("graph")).await
    }

    pub async fn book(self, path: &str) -> Result<Book> {
        get(&self.about("book/info", path)).await
    }

    /// The address of a file inside a book. `href` keeps its slashes, so relative links work.
    pub fn book_file_url(self, path: &str, href: &str) -> String {
        let href = href.split('/').map(encode).collect::<Vec<_>>().join("/");
        self.at(&format!("book/files/{}/{href}", encode(path)))
    }
}
