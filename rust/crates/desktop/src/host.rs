//! What the server may ask the desktop to do.

use crate::{files, window::Request};
use model::{document::DocumentKind, file::OtherApp, floating::FloatingSize, window::Start};
use rfd::FileDialog;
use server::Host;
use std::{
    path::{Path, PathBuf},
    sync::mpsc,
    time::Duration,
};
use tao::event_loop::EventLoopProxy;
use uuid::Uuid;

/// How long another program may take to say what it put on the clipboard.
const PATIENCE: Duration = Duration::from_secs(5);

pub struct Desktop {
    pub windows: EventLoopProxy<Request>,
}

impl Desktop {
    fn ask(&self, request: Request) {
        // Fails only while the app is closing.
        let _ = self.windows.send_event(request);
    }
}

impl Host for Desktop {
    fn is_available(&self) -> bool {
        true
    }

    fn pick_folder(&self, start: Option<&Path>) -> Option<PathBuf> {
        dialog("Choose a folder with documents", start).pick_folder()
    }

    fn pick_documents(&self, start: Option<&Path>) -> Vec<PathBuf> {
        let extensions: Vec<&str> = DocumentKind::FILES.iter().flat_map(|kind| kind.extensions()).copied().collect();
        dialog("Open documents", start).add_filter("Documents", &extensions).pick_files().unwrap_or_default()
    }

    fn reveal(&self, paths: &[PathBuf]) {
        files::reveal(paths);
    }

    fn show_info(&self, paths: &[PathBuf]) {
        files::show_info(paths);
    }

    fn apps_for(&self, path: &Path) -> Vec<OtherApp> {
        files::apps_for(path)
    }

    fn open_with(&self, path: &Path, app: &str) {
        files::open_with(path, app);
    }

    fn open_terminal(&self, folder: &Path) {
        files::open_terminal(folder);
    }

    fn copy_files(&self, paths: Vec<PathBuf>) {
        self.ask(Request::CopyFiles(paths));
    }

    fn copied_files(&self) -> Vec<PathBuf> {
        let (answer, copied) = mpsc::channel();
        self.ask(Request::CopiedFiles(answer));
        copied.recv_timeout(PATIENCE).unwrap_or_default()
    }

    fn open_window(&self, start: Start) {
        self.ask(Request::Open(start));
    }

    fn open_floating(&self, id: Uuid, title: &str, size: FloatingSize, others: usize) {
        self.ask(Request::Float { id, title: title.to_owned(), size, others });
    }

    fn focus_window(&self, window: Uuid) {
        self.ask(Request::Focus(window));
    }

    fn close_window(&self, window: Uuid) {
        self.ask(Request::Close(window));
    }

    fn keep_window(&self, window: Uuid) {
        self.ask(Request::Keep(window));
    }

    fn restart(&self) {
        self.ask(Request::Restart);
    }
}

fn dialog(title: &str, start: Option<&Path>) -> FileDialog {
    let dialog = FileDialog::new().set_title(title);
    match start.filter(|start| start.is_dir()) {
        Some(start) => dialog.set_directory(start),
        None => dialog,
    }
}
