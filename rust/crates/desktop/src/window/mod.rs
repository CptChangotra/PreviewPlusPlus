//! The window and its life from start to finish.

mod memory;
mod page;

use crate::{backend::Backend, host::Desktop, restart};
use memory::Memory;
use model::app::{APP_ID, APP_NAME};
use std::{
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};
use tao::{
    dpi::LogicalSize,
    event::{Event, StartCause, WindowEvent},
    event_loop::{ControlFlow, EventLoop, EventLoopBuilder, EventLoopWindowTarget},
    window::{Window, WindowBuilder},
};
use update::{Install, Updater};

/// What other threads can ask of the window.
#[derive(Debug)]
pub enum Request {
    ComeToFront,
    ShowTitle(String),
    /// Closes the app and starts the updated one, with this document.
    Restart(Option<PathBuf>),
}

/// Ties the window to its menu entry, `packaging/fedora/com.previewplusplus.app.desktop`, and so to its icon.
/// The macOS app uses the same id.
#[cfg(target_os = "linux")]
const DESKTOP_ID: &str = "com.previewplusplus.app";
/// How long the page gets to send what was typed last.
const FAREWELL: Duration = Duration::from_millis(400);
const MIN_SIZE: LogicalSize<f64> = LogicalSize::new(480.0, 360.0);

/// Shows the app until the user closes it. `updated_from` is the version before an update.
pub fn run(data: PathBuf, paths: Vec<PathBuf>, updated_from: Option<String>) -> anyhow::Result<()> {
    let events = event_loop();
    let host = Arc::new(Desktop { window: events.create_proxy() });
    let cache = dirs::cache_dir().unwrap_or_else(|| data.clone()).join(APP_ID);
    let updater = Updater::new(&data, Install::here(cache));
    let backend = Backend::start(data.clone(), host, updater, |app| {
        for path in &paths {
            if let Err(error) = app.open(path) {
                tracing::warn!("{}: {}", path.display(), error.message);
            }
        }
        if let Some(from) = &updated_from {
            app.say_updated(from);
        }
    })?;
    let mut memory = Memory::load(&data);
    let window = build(&events, &memory)?;
    let titles = events.create_proxy();
    let on_title = move |title| drop(titles.send_event(Request::ShowTitle(title)));
    let page = page::show(&window, &backend, &data.join("browser"), on_title)?;

    let mut running = Some((backend, page));
    // What the updated app should open, once there is one to start.
    let mut next = None;
    events.run(move |event, _, flow| match event {
        Event::UserEvent(Request::ComeToFront) => {
            window.set_minimized(false);
            window.set_focus();
        }
        Event::UserEvent(Request::ShowTitle(title)) => window.set_title(&title),
        Event::WindowEvent { event: WindowEvent::CloseRequested, .. } | Event::UserEvent(Request::Restart(_)) => {
            if let Event::UserEvent(Request::Restart(open)) = event {
                next = Some(open);
            }
            memory.remember(&window);
            memory.save(&data);
            // To the user the app is gone now. The rest happens behind the scenes.
            window.set_visible(false);
            if let Some((_, page)) = &running {
                page::say_goodbye(page);
            }
            *flow = ControlFlow::WaitUntil(Instant::now() + FAREWELL);
        }
        Event::NewEvents(StartCause::ResumeTimeReached { .. }) => {
            if let Some((backend, page)) = running.take() {
                // Closes the page's connection first. The server would wait for it.
                drop(page);
                backend.stop();
            }
            if let Some(open) = next.take() {
                restart::start_successor(&data, open.as_deref());
            }
            *flow = ControlFlow::Exit;
        }
        Event::NewEvents(StartCause::Init) => *flow = ControlFlow::Wait,
        _ => {}
    })
}

fn event_loop() -> EventLoop<Request> {
    let mut builder = EventLoopBuilder::with_user_event();
    #[cfg(target_os = "linux")]
    tao::platform::unix::EventLoopBuilderExtUnix::with_app_id(&mut builder, DESKTOP_ID);
    builder.build()
}

fn build(events: &EventLoopWindowTarget<Request>, memory: &Memory) -> anyhow::Result<Window> {
    let window = WindowBuilder::new()
        .with_title(APP_NAME)
        .with_inner_size(LogicalSize::new(memory.width, memory.height))
        .with_min_inner_size(MIN_SIZE)
        .with_maximized(memory.is_maximized)
        .build(events)?;
    Ok(window)
}
