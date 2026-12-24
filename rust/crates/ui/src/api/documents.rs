//! Notes, books, links and tags.

use super::{
    Project, Result, encode,
    request::{finding, get, post, put, send},
};
use gloo_net::http::Method;
use model::{
    ask::Excerpt,
    book::{Book, BookMark, BookMatch, BookMemory, BookState},
    document::FileVersion,
    file::{SaveText, TextFile},
    link::{Graph, GraphPlaces, Mention},
    markdown::{RenderRequest, RenderedNote},
    search::{FindOptions, FindRequest},
};
use std::ops::Range;
use uuid::Uuid;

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

    pub async fn find(self, request: &FindRequest) -> Result<Vec<Range<usize>>> {
        post(&self.at("find"), request).await
    }

    pub async fn backlinks(self, path: &str) -> Result<Vec<Mention>> {
        get(&self.about("backlinks", path)).await
    }

    /// The text around a page or chapter, with room for `limit` characters.
    pub async fn excerpt(self, path: &str, place: usize, limit: usize) -> Result<Excerpt> {
        get(&format!("{}&place={place}&limit={limit}", self.about("excerpt", path))).await
    }

    pub async fn graph(self) -> Result<Graph> {
        get(&self.at("graph")).await
    }

    pub async fn graph_places(self) -> Result<GraphPlaces> {
        get(&self.at("graph/places")).await
    }

    pub async fn save_graph_places(self, places: &GraphPlaces) -> Result<()> {
        put(&self.at("graph/places"), places).await
    }

    pub async fn book(self, path: &str) -> Result<Book> {
        get(&self.about("book/info", path)).await
    }

    pub async fn book_search(self, path: &str, query: &str, options: FindOptions) -> Result<Vec<BookMatch>> {
        get(&format!("{}&{}", self.about("book/search", path), finding(query, options))).await
    }

    /// How a book was left, and what was marked in it.
    pub async fn book_memory(self, path: &str) -> Result<BookMemory> {
        get(&self.about("book/memory", path)).await
    }

    pub async fn save_book_state(self, path: &str, state: &BookState) -> Result<()> {
        put(&self.about("book/memory", path), state).await
    }

    pub async fn save_book_mark(self, path: &str, mark: &BookMark) -> Result<()> {
        put(&self.about("book/marks", path), mark).await
    }

    pub async fn delete_book_mark(self, id: Uuid) -> Result<()> {
        send(Method::DELETE, &format!("{}?id={id}", self.at("book/marks")), &()).await
    }

    /// The address of a file inside a book. `href` keeps its slashes, so relative links work.
    pub fn book_file_url(self, path: &str, href: &str) -> String {
        let href = href.split('/').map(encode).collect::<Vec<_>>().join("/");
        self.at(&format!("book/files/{}/{href}", encode(path)))
    }
}
