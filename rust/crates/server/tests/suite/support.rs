use axum::{
    Router,
    body::Body,
    http::{Method, Request, StatusCode, header},
    response::Response,
};
use http_body_util::BodyExt;
use library::TrashCan;
use model::{event::ServerEvent, workspace::Workspace};
use serde::{Serialize, de::DeserializeOwned};
use server::{Access, App, Config, NoHost};
use std::{path::PathBuf, sync::Arc};
use tempfile::TempDir;
use tower::ServiceExt;
use update::{Install, Source, UpdateError, Updater};

/// A server with an empty documents folder, like a fresh container.
pub struct TestApp {
    pub router: Router,
    pub documents: PathBuf,
    pub workspace: Workspace,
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
        let config = Config {
            data: temp.path().join("data"),
            documents: Some(documents.clone()),
            trash: TrashCan::Folder(documents.join(".trash")),
            access,
            host: Arc::new(NoHost),
            updater: Arc::new(Updater::with_source(temp.path(), Install::Server, Pretend)),
        };
        let router = server::router(Arc::new(App::new(config).unwrap()));
        let workspace = Workspace {
            id: Default::default(),
            name: String::new(),
            root: String::new(),
            color: Default::default(),
            kind: model::workspace::WorkspaceKind::Folder,
            position: 0,
        };
        Self { router, documents: documents.canonicalize().unwrap(), workspace, _temp: temp }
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

    async fn json(&self, method: Method, address: &str, body: &impl Serialize) -> Answer {
        let body = Body::from(serde_json::to_vec(body).unwrap());
        self.send(request(method, address).header(header::CONTENT_TYPE, "application/json").body(body).unwrap()).await
    }

    pub fn write(&self, path: &str, content: impl AsRef<[u8]>) {
        let path = self.documents.join(path);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, content).unwrap();
    }

    pub fn read(&self, path: &str) -> String {
        std::fs::read_to_string(self.documents.join(path)).unwrap()
    }
}

pub fn request(method: Method, address: &str) -> axum::http::request::Builder {
    Request::builder().method(method).uri(address).header(header::HOST, "localhost:8080")
}

/// A GitHub with version 99.0.0.
struct Pretend;

impl Source for Pretend {
    fn releases(&self) -> update::Result<String> {
        Ok(r#"[{ "tag_name": "fedora-v99.0.0", "draft": false, "assets": [] }]"#.into())
    }
    fn open(&self, _: &str) -> update::Result<Box<dyn std::io::Read>> {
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
