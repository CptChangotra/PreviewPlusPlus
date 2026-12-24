//! What the server may ask the desktop to do.

use crate::window::Request;
use model::document::DocumentKind;
use rfd::FileDialog;
use server::Host;
use std::path::{Path, PathBuf};
use tao::event_loop::EventLoopProxy;

pub struct Desktop {
    pub window: EventLoopProxy<Request>,
}

impl Host for Desktop {
    fn is_available(&self) -> bool {
        true
    }

    fn pick_folder(&self) -> Option<PathBuf> {
        FileDialog::new().set_title("Choose a folder with documents").pick_folder()
    }

    fn pick_document(&self) -> Option<PathBuf> {
        let extensions: Vec<&str> = DocumentKind::FILES.iter().flat_map(|kind| kind.extensions()).copied().collect();
        FileDialog::new().set_title("Open a document").add_filter("Documents", &extensions).pick_file()
    }

    fn reveal(&self, path: &Path) {
        // Some file managers cannot point at a file. Its folder is the next best thing.
        if opener::reveal(path).is_err() {
            let _ = path.parent().map(opener::open);
        }
    }

    fn come_to_front(&self) {
        // Fails only while the app is closing.
        let _ = self.window.send_event(Request::ComeToFront);
    }

    fn restart(&self, open: Option<PathBuf>) {
        let _ = self.window.send_event(Request::Restart(open));
    }
}
