//! Documents in small windows of their own (Picture in Picture).

use crate::{
    App,
    error::{AppError, Result},
};
use model::{
    app::ErrorCode,
    event::ServerEvent,
    file::below,
    floating::{Floating, Followed},
};
use std::sync::{Mutex, MutexGuard, PoisonError};
use uuid::Uuid;

#[derive(Default)]
pub struct FloatingWindows {
    open: Mutex<Vec<Floating>>,
}

impl FloatingWindows {
    fn open(&self) -> MutexGuard<'_, Vec<Floating>> {
        self.open.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn all(&self) -> Vec<Floating> {
        self.open().clone()
    }

    pub fn find(&self, id: Uuid) -> Option<Floating> {
        self.open().iter().find(|floating| floating.id == id).cloned()
    }

    /// Whether it was there.
    fn remove(&self, id: Uuid) -> bool {
        let mut open = self.open();
        let before = open.len();
        open.retain(|floating| floating.id != id);
        open.len() < before
    }
}

impl App {
    /// A browser opens the window by itself, the desktop app is asked to.
    pub(crate) fn open_floating(&self, floating: Floating) -> Result<()> {
        self.known(floating.place)?;
        let (id, size, title) = (floating.id, floating.size, floating.pane.title().to_owned());
        let others = self.floating.open().iter().filter(|other| other.owner == floating.owner).count();
        self.floating.open().push(floating);
        self.floating_changed();
        self.config.host.open_floating(id, &title, size, others);
        Ok(())
    }

    pub(crate) fn close_floating(&self, id: Uuid) {
        if self.floating.remove(id) {
            self.config.host.close_window(id);
            self.floating_changed();
        }
    }

    /// The window is gone already.
    pub(crate) fn floating_gone(&self, id: Uuid) {
        if self.floating.remove(id) {
            self.floating_changed();
        }
    }

    pub(crate) fn close_floating_of(&self, owner: Uuid) {
        for floating in self.floating.all().iter().filter(|floating| floating.owner == owner) {
            self.close_floating(floating.id);
        }
    }

    /// Opens what was clicked in the window that the floating one belongs to.
    pub(crate) fn follow_from_floating(&self, id: Uuid, followed: Followed) -> Result<()> {
        let gone = || AppError::new(ErrorCode::NotFound, "That window is closed.");
        let floating = self.floating.find(id).ok_or_else(gone)?;
        let is_return = matches!(followed, Followed::Return(_));
        self.announce(ServerEvent::Follow { window: floating.owner, place: floating.place, followed });
        self.config.host.focus_window(floating.owner);
        if is_return {
            self.close_floating(id);
        }
        Ok(())
    }

    /// Stays on a file that has another absolute path now.
    pub(crate) fn floating_moved(&self, from: &str, to: &str) -> Result<()> {
        let mut has_changed = false;
        for floating in self.floating.all() {
            let Some(place) = self.store.workspace(floating.place)? else { continue };
            let path = place.absolute(&floating.pane.path);
            let Some(rest) = below(&path, from) else { continue };
            if let Some(known) = self.floating.open().iter_mut().find(|known| known.id == floating.id) {
                known.pane.path = place.local(&format!("{to}{rest}"));
                has_changed = true;
            }
        }
        if has_changed {
            self.floating_changed();
        }
        Ok(())
    }

    fn floating_changed(&self) {
        self.announce(ServerEvent::FloatingChanged { all: self.floating.all() });
    }
}
