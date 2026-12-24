//! The line between a shell on the server and its screen here.

use model::terminal::{TerminalNews, TerminalRequest};
use std::{cell::RefCell, rc::Rc};
use wasm_bindgen::{JsCast, closure::Closure};
use web_sys::{BinaryType, MessageEvent, WebSocket};

pub enum Heard {
    Output(Vec<u8>),
    News(TerminalNews),
    /// The shell has ended, or there never was one.
    Closed,
}

/// Dropping it ends the shell.
pub struct Connection {
    socket: WebSocket,
    /// What was said before anyone was listening. `None` once someone is.
    waiting: Rc<RefCell<Option<Vec<Said>>>>,
    _opened: Closure<dyn Fn()>,
    _message: Closure<dyn Fn(MessageEvent)>,
    _closed: Closure<dyn Fn()>,
}

enum Said {
    Typed(Vec<u8>),
    Request(TerminalRequest),
}

impl Said {
    fn send(self, socket: &WebSocket) {
        // Fails only after the shell has ended, and then nobody misses it.
        let _ = match self {
            Self::Typed(bytes) => socket.send_with_u8_array(&bytes),
            Self::Request(request) => socket.send_with_str(&serde_json::to_string(&request).unwrap_or_default()),
        };
    }
}

impl Connection {
    /// `at` is a folder, or a file to start beside.
    pub fn open(at: &str, columns: usize, rows: usize, heard: impl Fn(Heard) + Clone + 'static) -> Option<Self> {
        let at = crate::api::encode(at);
        let socket = WebSocket::new(&format!("/api/terminal?at={at}&columns={columns}&rows={rows}")).ok()?;
        socket.set_binary_type(BinaryType::Arraybuffer);
        let waiting = Rc::new(RefCell::new(Some(Vec::new())));
        let opened = Closure::<dyn Fn()>::new({
            let (socket, waiting) = (socket.clone(), waiting.clone());
            move || {
                let said: Option<Vec<Said>> = waiting.borrow_mut().take();
                said.into_iter().flatten().for_each(|said| said.send(&socket));
            }
        });
        let message = Closure::<dyn Fn(MessageEvent)>::new({
            let heard = heard.clone();
            move |event: MessageEvent| match event.data().dyn_into::<js_sys::ArrayBuffer>() {
                Ok(bytes) => heard(Heard::Output(js_sys::Uint8Array::new(&bytes).to_vec())),
                Err(text) => {
                    if let Ok(news) = serde_json::from_str(&text.as_string().unwrap_or_default()) {
                        heard(Heard::News(news));
                    }
                }
            }
        });
        let closed = Closure::<dyn Fn()>::new(move || heard(Heard::Closed));
        socket.set_onopen(Some(opened.as_ref().unchecked_ref()));
        socket.set_onmessage(Some(message.as_ref().unchecked_ref()));
        socket.set_onclose(Some(closed.as_ref().unchecked_ref()));
        Some(Self { socket, waiting, _opened: opened, _message: message, _closed: closed })
    }

    pub fn write(&self, bytes: Vec<u8>) {
        self.say(Said::Typed(bytes));
    }

    pub fn ask(&self, request: TerminalRequest) {
        self.say(Said::Request(request));
    }

    fn say(&self, said: Said) {
        match self.waiting.borrow_mut().as_mut() {
            Some(waiting) => waiting.push(said),
            None => said.send(&self.socket),
        }
    }
}

impl Drop for Connection {
    fn drop(&mut self) {
        self.socket.set_onopen(None);
        self.socket.set_onmessage(None);
        self.socket.set_onclose(None);
        let _ = self.socket.close();
    }
}
