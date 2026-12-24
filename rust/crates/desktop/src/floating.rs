//! The window of a document that floats above all others (Picture in Picture).
//!
//! It is a program of its own, started by the app. On Wayland no window can ask to stay on top or
//! to appear in a corner, but windows of the older X11 can, and those are always there next to the
//! others. A program is either one or the other, and the app itself is better off with Wayland.
//!
//! The app writes to the input of this program what to show. When the input ends, so does the
//! program.
//!
//! Swift: PictureInPicturePanel in WorkspaceSessionController+PictureInPicture.swift

use crate::window::page;
use anyhow::Context;
use model::floating::FloatingSize;
use serde::{Deserialize, Serialize};
use std::{
    io::{self, BufRead, BufReader},
    thread,
};
use tao::{
    dpi::{LogicalPosition, LogicalSize},
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoop, EventLoopBuilder},
    window::{ResizeDirection, Window, WindowBuilder},
};
use wry::WebContext;

/// Between the window and the edges of the screen.
const MARGIN: f64 = 24.0;
/// Further windows step up and left, so none hides another.
const STEP: f64 = 28.0;

/// What the window shows.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Floating {
    pub origin: String,
    /// Lets whoever knows it into the app, so it must not be on a command line.
    pub address: String,
    pub title: String,
    pub size: FloatingSize,
    pub others: usize,
}

enum Request {
    /// The page wants the window to follow the pointer.
    Drag,
    Resize(ResizeDirection),
    Close,
}

pub fn run() -> anyhow::Result<()> {
    let mut input = BufReader::new(io::stdin()).lines();
    let first = input.next().context("Nobody said what to show")??;
    let floating: Floating = serde_json::from_str(&first)?;
    let events = EventLoopBuilder::<Request>::with_user_event().build();
    let window = open_window(&floating, &events)?;

    let mut context = WebContext::new(None);
    let page = page::builder(&mut context, &floating.origin, &floating.address)
        // The app's own windows use the folder for cookies and the like.
        .with_incognito(true)
        .with_transparent(true)
        .with_ipc_handler({
            let proxy = events.create_proxy();
            move |message| drop(understand(message.body()).map(|request| proxy.send_event(request)))
        });
    let page = page::put(page, &window)?;
    window.set_visible(true);

    let proxy = events.create_proxy();
    thread::spawn(move || {
        let _ = input.map_while(Result::ok).last();
        let _ = proxy.send_event(Request::Close);
    });
    events.run(move |event, _, flow| {
        *flow = ControlFlow::Wait;
        match event {
            Event::UserEvent(Request::Drag) => {
                let _ = window.drag_window();
                page::let_go(&page);
            }
            Event::UserEvent(Request::Resize(edge)) => {
                let _ = window.drag_resize_window(edge);
                page::let_go(&page);
            }
            Event::UserEvent(Request::Close) | Event::WindowEvent { event: WindowEvent::CloseRequested, .. } => {
                *flow = ControlFlow::Exit;
            }
            _ => {}
        }
    })
}

fn open_window(floating: &Floating, events: &EventLoop<Request>) -> anyhow::Result<Window> {
    let size = floating.size;
    let mut builder = WindowBuilder::new()
        .with_title(&floating.title)
        .with_inner_size(LogicalSize::new(size.width, size.height))
        .with_min_inner_size(LogicalSize::new(FloatingSize::MIN.width, FloatingSize::MIN.height))
        .with_decorations(false)
        .with_transparent(true)
        .with_always_on_top(true)
        .with_visible_on_all_workspaces(true)
        // Whoever is writing somewhere goes on writing there.
        .with_focused(false)
        .with_visible(false);
    #[cfg(target_os = "linux")]
    {
        builder = tao::platform::unix::WindowBuilderExtUnix::with_skip_taskbar(builder, true);
    }
    if let Some(screen) = events.primary_monitor().or_else(|| events.available_monitors().next()) {
        let scale = screen.scale_factor();
        let (at, room) = (screen.position().to_logical::<f64>(scale), screen.size().to_logical::<f64>(scale));
        let (x, y) = corner((at.x, at.y), (room.width, room.height), size, floating.others);
        builder = builder.with_position(LogicalPosition::new(x, y));
    }
    Ok(builder.build(events)?)
}

/// In the lower right corner of the screen, which begins `at` a place and has some `room`.
fn corner(at: (f64, f64), room: (f64, f64), size: FloatingSize, others: usize) -> (f64, f64) {
    let away = MARGIN + others as f64 * STEP;
    (at.0 + (room.0 - size.width - away).max(0.0), at.1 + (room.1 - size.height - away).max(0.0))
}

/// What the page says when the pointer goes down on something that moves the window.
fn understand(message: &str) -> Option<Request> {
    use ResizeDirection::{East, North, NorthEast, NorthWest, South, SouthEast, SouthWest, West};
    let edge = match message {
        "drag" => return Some(Request::Drag),
        "resize n" => North,
        "resize e" => East,
        "resize s" => South,
        "resize w" => West,
        "resize ne" => NorthEast,
        "resize se" => SouthEast,
        "resize sw" => SouthWest,
        "resize nw" => NorthWest,
        _ => return None,
    };
    Some(Request::Resize(edge))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_step_out_of_the_corner() {
        let size = FloatingSize { width: 400.0, height: 500.0 };
        let place = |others| corner((1920.0, 0.0), (1000.0, 800.0), size, others);
        assert_eq!((place(0), place(1)), ((2496.0, 276.0), (2468.0, 248.0)));
        assert_eq!(place(99), (1920.0, 0.0), "it never leaves the screen");
    }

    #[test]
    fn the_page_can_only_move_and_resize() {
        assert!(matches!(understand("drag"), Some(Request::Drag)));
        assert!(matches!(understand("resize sw"), Some(Request::Resize(ResizeDirection::SouthWest))));
        assert!(understand("close").is_none() && understand("resize").is_none());
    }
}
