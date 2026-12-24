//! One window with its page.

use super::{
    Request,
    frame::{self, Shown, Wish},
    memory::Size,
    page,
    printer::{self, Order},
};
use crate::backend::Backend;
use model::{app::APP_NAME, window::Start};
use std::{path::PathBuf, time::Instant};
use tao::{
    dpi::LogicalSize,
    event_loop::{EventLoopProxy, EventLoopWindowTarget},
    window::{Fullscreen, Window, WindowBuilder},
};
use uuid::Uuid;
use wry::{WebContext, WebView};

const MIN_SIZE: LogicalSize<f64> = LogicalSize::new(640.0, 500.0);

pub struct View {
    pub id: Uuid,
    pub window: Window,
    page: WebView,
    /// In full screen, maximised or neither.
    pub shown: Shown,
    /// When the page was asked whether it may be closed.
    pub asked: Option<Instant>,
    /// It may, and waits for the others.
    pub is_ready: bool,
}

impl View {
    pub fn open(
        start: Start,
        size: Size,
        target: &EventLoopWindowTarget<Request>,
        backend: &Backend,
        context: &mut WebContext,
        proxy: &EventLoopProxy<Request>,
    ) -> anyhow::Result<Self> {
        let id = Uuid::new_v4();
        let window = WindowBuilder::new()
            .with_title(APP_NAME)
            .with_inner_size(LogicalSize::new(size.width, size.height))
            .with_min_inner_size(MIN_SIZE)
            .with_maximized(size.is_maximized);
        let window = frame::prepare(window, size).build(target)?;
        let titles = proxy.clone();
        let on_title = move |title| drop(titles.send_event(Request::ShowTitle(id, title)));
        let wishes = proxy.clone();
        let page = page::builder(context, &backend.origin(), &backend.entrance(id, start))
            // Its corners are round, and the window ends there.
            .with_transparent(true)
            .with_ipc_handler(move |message| {
                if let Some(wish) = Wish::understand(message.body()) {
                    let _ = wishes.send_event(Request::Frame(id, wish));
                }
            });
        // The title says which document is in view.
        let page = page::put(page.with_document_title_changed_handler(on_title), &window)?;
        let drags = proxy.clone();
        page::watch_drags(&page, move |paths| drop(drags.send_event(Request::Carried(id, paths))));
        let changes = proxy.clone();
        frame::dress(&window, move |shown| drop(changes.send_event(Request::Shown(id, shown))));
        let shown = Shown { is_full: size.is_full_screen, is_maximized: size.is_maximized, ..Shown::default() };
        Ok(Self { id, window, page, shown, asked: None, is_ready: false })
    }

    /// Does what the page wants, except for what the other windows have to do with.
    pub fn follow(&mut self, wish: Wish) {
        match wish {
            Wish::Drag => {
                let _ = self.window.drag_window();
                page::let_go(&self.page);
            }
            Wish::Minimize => self.window.set_minimized(true),
            Wish::Maximize => self.window.set_maximized(!self.window.is_maximized()),
            Wish::FullScreen => {
                let is_full = !self.shown.is_full;
                self.window.set_fullscreen(is_full.then_some(Fullscreen::Borderless(None)));
                // On Linux the system says when it is done.
                if !cfg!(target_os = "linux") {
                    self.show(Shown { is_full, ..self.shown });
                }
            }
            Wish::Tell => self.shown.tell(&self.page),
            Wish::Print(_) | Wish::Close => {}
        }
    }

    /// Prints what the page has prepared, and keeps that until `done`.
    pub fn print(&self, order: &Order, done: impl Fn() + Clone + 'static) {
        printer::print(&self.page, &self.window, order, done);
    }

    pub fn printed(&self) {
        page::tell(&self.page, "printed", &());
    }

    /// Files from another program are over the page.
    pub fn carry(&self, paths: &[PathBuf]) {
        page::tell(&self.page, "carried", &paths);
    }

    pub fn show(&mut self, shown: Shown) {
        if self.shown != shown {
            self.shown = shown;
            shown.tell(&self.page);
        }
    }

    pub fn focus(&self) {
        self.window.set_minimized(false);
        self.window.set_focus();
    }

    /// Asks the page whether it may be closed. It saves what it has not sent yet, or shows what
    /// would be lost.
    pub fn ask(&mut self, proxy: &EventLoopProxy<Request>) {
        self.asked.get_or_insert_with(Instant::now);
        let (id, proxy) = (self.id, proxy.clone());
        page::ask_to_leave(&self.page, move |may_leave| drop(proxy.send_event(Request::Answer(id, may_leave))));
    }
}
