//! The file tree, open tabs and search.

use super::{
    Project, Result, encode,
    request::{get, post, put, upload},
};
use model::{
    document::StatusTag,
    file::{FileNode, FileOperation, FileOperationResult},
    search::SearchResults,
    session::Session,
};

impl Project {
    pub async fn session(self) -> Result<Session> {
        get(&self.at("session")).await
    }

    pub async fn save_session(self, session: &Session) -> Result<()> {
        put(&self.at("session"), session).await
    }

    pub async fn tree(self) -> Result<Vec<FileNode>> {
        get(&self.at("tree")).await
    }

    pub async fn operate(self, operation: &FileOperation) -> Result<FileOperationResult> {
        post(&self.at("files"), operation).await
    }

    /// Copies a file into `folder` and tells which name it got.
    pub async fn upload(self, folder: &str, name: &str, file: &web_sys::Blob) -> Result<FileOperationResult> {
        upload(&self.at(&format!("upload?folder={}&name={}", encode(folder), encode(name))), file).await
    }

    pub async fn set_tag(self, path: &str, tag: Option<StatusTag>) -> Result<()> {
        put(&self.about("tag", path), &tag).await
    }

    pub async fn reveal(self, path: &str) -> Result<()> {
        post(&self.about("reveal", path), &()).await
    }

    pub async fn search(self, query: &str) -> Result<SearchResults> {
        get(&self.at(&format!("search?query={}", encode(query)))).await
    }

    pub fn file_url(self, path: &str) -> String {
        self.about("raw", path)
    }

    pub fn download_url(self, path: &str) -> String {
        format!("{}&download=true", self.about("raw", path))
    }
}
