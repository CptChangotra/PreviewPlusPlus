//! The windows and their life from start to finish.

mod floating;
mod frame;
mod memory;
pub mod page;
mod printer;
mod view;

use crate::{backend::Backend, files, floating::Floating, host::Desktop, restart};
use floating::FloatingWindows;
use frame::{Shown, Wish as FrameWish};
use memory::Memory;
use model::{
    app::APP_ID,
    floating::FloatingSize,
    window::{Start, Wish},
};
use std::{
    path::PathBuf,
    sync::{Arc, mpsc::Sender},
    time::{Duration, Instant},
};
use tao::{
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoop, EventLoopBuilder, EventLoopProxy, EventLoopWindowTarget},
};
use update::{Install, Updater};
use uuid::Uuid;
use view::View;
use wry::WebContext;

/// What pages and other threads can ask of the windows, which they know by the ids in their addresses.
#[derive(Debug)]
pub enum Request {
    Open(Start),
    /// Shows a document in a small window above all others.
    Float {
        id: Uuid,
        title: String,
        size: FloatingSize,
        others: usize,
    },
    FloatingGone(Uuid),
    Focus(Uuid),
    /// What the page of a window says at once when it is asked whether it may be closed. A page
    /// that says no is busy saving, and closes the window or keeps it a moment later.
    Answer(Uuid, bool),
    /// Closes a window whose page has nothing left to lose.
    Close(Uuid),
    /// The user wants to keep the window after all.
    Keep(Uuid),
    ShowTitle(Uuid, String),
    /// Somebody used the title bar, which is a part of the page.
    Frame(Uuid, FrameWish),
    Shown(Uuid, Shown),
    /// The printer has all it needs from the page.
    Printed(Uuid),
    /// Files are being dragged over the window.
    Carried(Uuid, Vec<PathBuf>),
    /// Puts files on the clipboard, which belongs to the thread of the windows.
    CopyFiles(Vec<PathBuf>),
    CopiedFiles(Sender<Vec<PathBuf>>),
    /// Closes the app and starts the updated one, with the same windows.
    Restart,
}

/// Ties the windows to their menu entry, `packaging/fedora/com.previewplusplus.app.desktop`, and so to its icon.
/// The macOS app uses the same id.
#[cfg(target_os = "linux")]
const DESKTOP_ID: &str = "com.previewplusplus.app";
/// How long a page gets to send what was typed last.
const FAREWELL: Duration = Duration::from_millis(400);
/// A page that does not answer in this time never will.
const PATIENCE: Duration = Duration::from_secs(3);

/// Shows the app until the user closes the last window. `updated_from` is the version before an update.
pub fn run(data: PathBuf, wishes: Vec<Wish>, updated_from: Option<String>) -> anyhow::Result<()> {
    let events = event_loop();
    let host = Arc::new(Desktop { windows: events.create_proxy() });
    let cache = dirs::cache_dir().unwrap_or_else(|| data.clone()).join(APP_ID);
    let updater = Updater::new(&data, Install::here(cache));
    let backend = Backend::start(data.clone(), host, updater, |app| {
        app.fulfil(wishes);
        if let Some(from) = &updated_from {
            app.say_updated(from);
        }
    })?;
    let mut shell = Shell {
        memory: Memory::load(&data),
        context: WebContext::new(Some(data.join("browser"))),
        proxy: events.create_proxy(),
        backend: Some(backend),
        views: Vec::new(),
        floating: FloatingWindows::default(),
        leaving: Vec::new(),
        restart: None,
        has_begun: false,
        data,
    };
    events.run(move |event, target, flow| {
        match event {
            Event::UserEvent(request) => shell.answer(request, target),
            Event::WindowEvent { event: WindowEvent::CloseRequested, window_id, .. } => shell.ask_to_close(window_id),
            Event::WindowEvent { event: WindowEvent::Focused(is_focused), window_id, .. } => {
                if let Some(view) = shell.views.iter_mut().find(|view| view.window.id() == window_id) {
                    view.show(Shown { is_behind: !is_focused, ..view.shown });
                }
            }
            _ => {}
        }
        *flow = shell.next_step();
    })
}

fn event_loop() -> EventLoop<Request> {
    let mut builder = EventLoopBuilder::with_user_event();
    #[cfg(target_os = "linux")]
    tao::platform::unix::EventLoopBuilderExtUnix::with_app_id(&mut builder, DESKTOP_ID);
    builder.build()
}

struct Shell {
    data: PathBuf,
    memory: Memory,
    /// The windows share what the browser engine keeps.
    context: WebContext,
    proxy: EventLoopProxy<Request>,
    /// Gone once the app is closing for good.
    backend: Option<Backend>,
    views: Vec<View>,
    floating: FloatingWindows,
    /// To the user these are closed. Their pages are still sending what was typed last.
    leaving: Vec<(View, Instant)>,
    /// What the updated app is to show, while this one makes way for it.
    restart: Option<Vec<Uuid>>,
    /// The first window opens a moment after the app has started.
    has_begun: bool,
}

impl Shell {
    fn answer(&mut self, request: Request, target: &EventLoopWindowTarget<Request>) {
        match request {
            Request::Open(start) => self.open(start, target),
            Request::Float { id, title, size, others } => self.float(id, title, size, others),
            Request::FloatingGone(id) => {
                self.floating.close(id);
                self.backend.iter().for_each(|backend| backend.app.window_closed(id));
            }
            // A page that floats has nothing to lose.
            Request::Close(id) if self.floating.close(id) => {}
            Request::Focus(id) => self.view(id).into_iter().for_each(|view| view.focus()),
            Request::ShowTitle(id, title) => self.view(id).into_iter().for_each(|view| view.window.set_title(&title)),
            Request::Frame(id, FrameWish::Close) => {
                self.view(id).map(|view| view.window.id()).into_iter().for_each(|window| self.ask_to_close(window))
            }
            Request::Frame(id, FrameWish::Print(order)) => {
                let proxy = self.proxy.clone();
                let done = move || drop(proxy.send_event(Request::Printed(id)));
                self.view(id).into_iter().for_each(|view| view.print(&order, done.clone()));
            }
            Request::Printed(id) => self.view(id).into_iter().for_each(|view| view.printed()),
            Request::Frame(id, wish) => {
                if let Some(view) = self.view(id) {
                    view.follow(wish);
                }
            }
            Request::Carried(id, paths) => self.view(id).into_iter().for_each(|view| view.carry(&paths)),
            Request::Shown(id, shown) => self.view(id).into_iter().for_each(|view| view.show(shown)),
            Request::CopyFiles(paths) => files::copy(&paths),
            Request::CopiedFiles(answer) => files::ask_for_copied(answer),
            Request::Answer(id, false) => self.view(id).into_iter().for_each(|view| view.asked = None),
            Request::Answer(id, true) | Request::Close(id) if self.restart.is_none() => self.close(id),
            Request::Answer(id, true) | Request::Close(id) => {
                self.view(id).into_iter().for_each(|view| (view.is_ready, view.asked) = (true, None));
                // Either all of them go or none.
                if self.views.iter().all(|view| view.is_ready) {
                    self.close_all();
                }
            }
            Request::Keep(id) => {
                self.restart = None;
                for view in &mut self.views {
                    (view.is_ready, view.asked) = (false, None);
                }
                self.view(id).into_iter().for_each(|view| view.focus());
            }
            Request::Restart => {
                let backend = self.backend.as_ref();
                let places = self.views.iter().filter_map(|view| backend?.app.place_in(view.id)).collect();
                self.restart = Some(places);
                self.views.iter_mut().for_each(|view| view.ask(&self.proxy));
            }
        }
    }

    fn view(&mut self, id: Uuid) -> Option<&mut View> {
        self.views.iter_mut().find(|view| view.id == id)
    }

    fn open(&mut self, start: Start, target: &EventLoopWindowTarget<Request>) {
        let Some(backend) = &self.backend else { return };
        self.has_begun = true;
        let size = self.memory.size_for(start.place());
        match View::open(start, size, target, backend, &mut self.context, &self.proxy) {
            Ok(view) => {
                view.focus();
                self.views.push(view);
            }
            Err(error) => tracing::error!("The window did not open: {error:#}"),
        }
    }

    fn float(&mut self, id: Uuid, title: String, size: FloatingSize, others: usize) {
        let Some(backend) = &self.backend else { return };
        let address = backend.entrance(id, Start::Floating(id));
        let floating = Floating { origin: backend.origin(), address, title, size, others };
        if let Err(error) = self.floating.open(id, &floating, &self.proxy) {
            tracing::error!("The floating window did not open: {error}");
            backend.app.window_closed(id);
        }
    }

    fn ask_to_close(&mut self, window: tao::window::WindowId) {
        let Some(view) = self.views.iter_mut().find(|view| view.window.id() == window) else { return };
        view.ask(&self.proxy);
    }

    fn close(&mut self, id: Uuid) {
        let Some(index) = self.views.iter().position(|view| view.id == id) else { return };
        let view = self.views.remove(index);
        let place = self.backend.as_ref().and_then(|backend| backend.app.place_in(id));
        self.memory.remember(place, &view.window, view.shown.is_full);
        view.window.set_visible(false);
        self.leaving.push((view, Instant::now() + FAREWELL));
    }

    fn close_all(&mut self) {
        for id in self.views.iter().map(|view| view.id).collect::<Vec<_>>() {
            self.close(id);
        }
    }

    /// Does what is due, and says when to look again.
    fn next_step(&mut self) -> ControlFlow {
        let now = Instant::now();
        let silent = |view: &View| view.asked.is_some_and(|asked| asked + PATIENCE <= now);
        for id in self.views.iter().filter(|view| silent(view)).map(|view| view.id).collect::<Vec<_>>() {
            self.close(id);
        }
        let (gone, leaving) = std::mem::take(&mut self.leaving).into_iter().partition(|(_, until)| *until <= now);
        self.leaving = leaving;
        for (view, _) in gone {
            let id = view.id;
            // Closes the page's connection first, so that the server can tell that it is gone.
            drop(view);
            if let Some(backend) = &self.backend {
                backend.app.window_closed(id);
            }
        }
        if self.views.is_empty() && self.leaving.is_empty() && self.has_begun {
            return self.leave();
        }
        let answers = self.views.iter().filter_map(|view| Some(view.asked? + PATIENCE));
        let next = self.leaving.iter().map(|(_, until)| *until).chain(answers).min();
        next.map_or(ControlFlow::Wait, ControlFlow::WaitUntil)
    }

    fn leave(&mut self) -> ControlFlow {
        self.memory.save(&self.data);
        if let Some(backend) = self.backend.take() {
            backend.stop();
        }
        if let Some(places) = self.restart.take() {
            restart::start_successor(&self.data, &places);
        }
        ControlFlow::Exit
    }
}
