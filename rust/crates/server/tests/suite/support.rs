use axum::{
    Router,
    body::Body,
    http::{Method, Request, StatusCode, header},
    response::Response,
};
use http_body_util::BodyExt;
use library::TrashCan;
use model::{
    event::ServerEvent,
    file::OtherApp,
    floating::FloatingSize,
    search::{FindOptions, SearchRequest, SearchResults, SearchStage},
    window::Start,
    workspace::Workspace,
};
use serde::{Serialize, de::DeserializeOwned};
use server::{Access, App, Config, Host};
use std::{
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
};
use tempfile::TempDir;
use tower::ServiceExt;
use update::{Install, Source, UpdateError, Updater};
use uuid::Uuid;

/// A server with an empty documents folder, like a fresh container.
pub struct TestApp {
    pub router: Router,
    pub documents: PathBuf,
    pub workspace: Workspace,
    /// What the desktop was asked to do.
    pub desktop: Arc<Desktop>,
    _temp: TempDir,
}

pub struct Answer {
    pub status: StatusCode,
    pub response: axum::http::response::Parts,
    pub body: Vec<u8>,
}

impl Answer {
    pub fn json<T: DeserializeOwned>(&self) -> T {
        assert_eq!(self.status, StatusCode::OK, "{}", self.text());
        serde_json::from_slice(&self.body).unwrap_or_else(|error| panic!("{error}: {}", self.text()))
    }

    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }

    pub fn header(&self, name: header::HeaderName) -> &str {
        self.response.headers.get(name).map_or("", |value| value.to_str().unwrap())
    }
}

impl TestApp {
    pub async fn start() -> Self {
        let mut app = Self::with(Access::Localhost);
        app.workspace = app.get("/api/workspaces").await.json::<Vec<Workspace>>().remove(0);
        app
    }

    /// Does not look up the workspace, because that may need a password.
    pub fn with(access: Access) -> Self {
        let temp = tempfile::tempdir().unwrap();
        let documents = temp.path().join("documents");
        std::fs::create_dir(&documents).unwrap();
        let desktop = Arc::new(Desktop::default());
        let config = Config {
            data: temp.path().join("data"),
            documents: Some(documents.clone()),
            trash: TrashCan::Folder(documents.join(".trash")),
            access,
            host: desktop.clone(),
            updater: Arc::new(Updater::with_source(temp.path(), Install::Server, Pretend)),
        };
        let router = server::router(Arc::new(App::new(config).unwrap()));
        let workspace = Workspace::folder("", "", Default::default());
        Self { router, documents: documents.canonicalize().unwrap(), workspace, desktop, _temp: temp }
    }

    /// An address inside the workspace.
    pub fn at(&self, rest: &str) -> String {
        format!("/api/workspaces/{}/{rest}", self.workspace.id)
    }

    pub async fn send(&self, request: Request<Body>) -> Answer {
        let response: Response = self.router.clone().oneshot(request).await.unwrap();
        let (parts, body) = response.into_parts();
        let body = body.collect().await.unwrap().to_bytes().to_vec();
        Answer { status: parts.status, response: parts, body }
    }

    pub async fn get(&self, address: &str) -> Answer {
        self.send(request(Method::GET, address).body(Body::empty()).unwrap()).await
    }

    pub async fn post(&self, address: &str, body: &impl Serialize) -> Answer {
        self.json(Method::POST, address, body).await
    }

    pub async fn put(&self, address: &str, body: &impl Serialize) -> Answer {
        self.json(Method::PUT, address, body).await
    }

    pub async fn delete(&self, address: &str, body: &impl Serialize) -> Answer {
        self.json(Method::DELETE, address, body).await
    }

    pub async fn patch(&self, address: &str, body: &impl Serialize) -> Answer {
        self.json(Method::PATCH, address, body).await
    }

    async fn json(&self, method: Method, address: &str, body: &impl Serialize) -> Answer {
        let body = Body::from(serde_json::to_vec(body).unwrap());
        self.send(request(method, address).header(header::CONTENT_TYPE, "application/json").body(body).unwrap()).await
    }

    /// One step of a search in all files.
    pub async fn find(&self, query: &str, stage: SearchStage) -> SearchResults {
        self.post(&self.at("search"), &wanted(query, stage)).await.json()
    }

    pub fn write(&self, path: &str, content: impl AsRef<[u8]>) {
        let path = self.documents.join(path);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, content).unwrap();
    }

    /// Where a document is on the disk.
    pub fn absolute(&self, path: &str) -> String {
        self.documents.join(path).to_str().unwrap().to_owned()
    }

    pub fn read(&self, path: &str) -> String {
        std::fs::read_to_string(self.documents.join(path)).unwrap()
    }
}

pub fn wanted(query: &str, stage: SearchStage) -> SearchRequest {
    SearchRequest { query: query.to_owned(), options: FindOptions::default(), kind: None, stage }
}

pub fn request(method: Method, address: &str) -> axum::http::request::Builder {
    Request::builder().method(method).uri(address).header(header::HOST, "localhost:8080")
}

/// Only writes down what it is asked for.
#[derive(Default)]
pub struct Desktop {
    /// Without it, the server is one for browsers.
    pub is_there: AtomicBool,
    pub opened: Mutex<Vec<Start>>,
    /// The ids of the floating windows, and how many there were before.
    pub floating: Mutex<Vec<(Uuid, usize)>>,
    pub focused: Mutex<Vec<Uuid>>,
    pub closed: Mutex<Vec<Uuid>>,
    pub kept: Mutex<Vec<Uuid>>,
    pub revealed: Mutex<Vec<PathBuf>>,
    pub opened_with: Mutex<Vec<(PathBuf, String)>>,
    pub copied: Mutex<Vec<PathBuf>>,
}

impl Host for Desktop {
    fn is_available(&self) -> bool {
        self.is_there.load(Ordering::Relaxed)
    }
    fn pick_folder(&self, _: Option<&Path>) -> Option<PathBuf> {
        None
    }
    fn pick_documents(&self, _: Option<&Path>) -> Vec<PathBuf> {
        Vec::new()
    }
    fn reveal(&self, paths: &[PathBuf]) {
        self.revealed.lock().unwrap().extend_from_slice(paths);
    }
    fn show_info(&self, paths: &[PathBuf]) {
        self.revealed.lock().unwrap().extend_from_slice(paths);
    }
    fn apps_for(&self, _: &Path) -> Vec<OtherApp> {
        vec![OtherApp { id: "org.gnome.TextEditor.desktop".into(), name: "Text Editor".into(), is_default: true }]
    }
    fn open_with(&self, path: &Path, app: &str) {
        self.opened_with.lock().unwrap().push((path.to_owned(), app.to_owned()));
    }
    fn open_terminal(&self, folder: &Path) {
        self.opened_with.lock().unwrap().push((folder.to_owned(), "terminal".into()));
    }
    fn copy_files(&self, paths: Vec<PathBuf>) {
        *self.copied.lock().unwrap() = paths;
    }
    fn copied_files(&self) -> Vec<PathBuf> {
        self.copied.lock().unwrap().clone()
    }
    fn open_window(&self, start: Start) {
        self.opened.lock().unwrap().push(start);
    }
    fn open_floating(&self, id: Uuid, _: &str, _: FloatingSize, others: usize) {
        self.floating.lock().unwrap().push((id, others));
    }
    fn focus_window(&self, window: Uuid) {
        self.focused.lock().unwrap().push(window);
    }
    fn close_window(&self, window: Uuid) {
        self.closed.lock().unwrap().push(window);
    }
    fn keep_window(&self, window: Uuid) {
        self.kept.lock().unwrap().push(window);
    }
    fn restart(&self) {}
}

/// A GitHub with version 99.0.0.
struct Pretend;

impl Source for Pretend {
    fn releases(&self) -> update::Result<String> {
        Ok(r#"[{ "tag_name": "fedora-v99.0.0", "draft": false, "assets": [] }]"#.into())
    }
    fn open(&self, _: &str, _: u64) -> update::Result<update::Incoming> {
        Err(UpdateError::Unreachable)
    }
}

/// What a window hears from the server.
pub struct Events(Body);

impl TestApp {
    pub async fn events(&self, address: &str) -> Events {
        let request = request(Method::GET, address).body(Body::empty()).unwrap();
        Events(self.router.clone().oneshot(request).await.unwrap().into_body())
    }
}

impl Events {
    pub async fn next(&mut self) -> ServerEvent {
        loop {
            let frame = self.0.frame().await.unwrap().unwrap().into_data().unwrap();
            // Everything else is a sign of life.
            if let Some(event) = std::str::from_utf8(&frame).unwrap().strip_prefix("data: ") {
                return serde_json::from_str(event.trim()).unwrap();
            }
        }
    }
}
