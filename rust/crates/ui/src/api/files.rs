//! The file tree, open tabs and search.

use super::{
    Project, Result, encode,
    request::{get, head, post, put, upload},
};
use model::{
    document::StatusTag,
    file::{FileNode, FileOperation, FileOperationResult, OtherApp, Pasted},
    search::{SearchRequest, SearchResults},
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

    /// Returns the path the file has now, since its name ends with the tag.
    pub async fn set_tag(self, path: &str, tag: Option<StatusTag>) -> Result<String> {
        put(&self.about("tag", path), &tag).await
    }

    /// Shows files in the file manager.
    pub async fn reveal(self, paths: &[String]) -> Result<()> {
        post(&self.at("reveal"), &paths).await
    }

    /// Shows the properties of files in the file manager.
    pub async fn show_info(self, paths: &[String]) -> Result<()> {
        post(&self.at("info"), &paths).await
    }

    /// Puts files on the clipboard.
    pub async fn copy_files(self, paths: &[String]) -> Result<()> {
        post(&self.at("copied"), &paths).await
    }

    pub async fn paste_files(self, folder: &str) -> Result<Pasted> {
        post(&self.about("paste", folder), &()).await
    }

    /// The programs that can open a file.
    pub async fn apps(self, path: &str) -> Result<Vec<OtherApp>> {
        get(&self.about("apps", path)).await
    }

    pub async fn open_with(self, path: &str, app: &str) -> Result<()> {
        post(&format!("{}&app={}", self.about("open-with", path), encode(app)), &()).await
    }

    /// Opens a folder in the user's terminal.
    pub async fn open_terminal(self, folder: &str) -> Result<()> {
        post(&self.about("open-terminal", folder), &()).await
    }

    pub async fn search(self, request: &SearchRequest) -> Result<SearchResults> {
        post(&self.at("search"), request).await
    }

    pub fn file_url(self, path: &str) -> String {
        self.about("raw", path)
    }

    /// In bytes.
    pub async fn file_size(self, path: &str) -> Option<u64> {
        head(&self.file_url(path), "content-length").await?.parse().ok()
    }

    pub fn download_url(self, path: &str) -> String {
        format!("{}&download=true", self.about("raw", path))
    }
}
