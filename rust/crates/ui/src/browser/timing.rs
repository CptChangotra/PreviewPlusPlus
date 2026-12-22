use leptos::{leptos_dom::helpers::TimeoutHandle, prelude::*};
use std::time::Duration;

/// Runs an action once things have been quiet for a while.
#[derive(Clone, Copy)]
pub struct Debounce {
    delay: Duration,
    waiting: StoredValue<Option<TimeoutHandle>>,
}

impl Debounce {
    pub fn new(milliseconds: u64) -> Self {
        let debounce = Self { delay: Duration::from_millis(milliseconds), waiting: StoredValue::new(None) };
        on_cleanup(move || debounce.cancel());
        debounce
    }

    pub fn run(self, action: impl FnOnce() + 'static) {
        self.cancel();
        let waiting = self.waiting;
        let act = move || {
            waiting.try_set_value(None);
            action();
        };
        self.waiting.try_set_value(set_timeout_with_handle(act, self.delay).ok());
    }

    pub fn cancel(self) {
        if let Some(Some(handle)) = self.waiting.try_update_value(Option::take) {
            handle.clear();
        }
    }
}

/// Calls `save` when the page is about to close, until the component is gone. If it returns
/// true, the browser asks whether to leave, which gives the saving time to finish.
pub fn on_leave(save: impl Fn() -> bool + 'static) {
    let handle = window_event_listener(leptos::ev::beforeunload, move |event| {
        if save() {
            event.prevent_default();
        }
    });
    on_cleanup(move || handle.remove());
}

/// Calls `listener` for every key pressed in the window, until the component is gone.
pub fn on_window_key(listener: impl Fn(web_sys::KeyboardEvent) + 'static) {
    let handle = window_event_listener(leptos::ev::keydown, listener);
    on_cleanup(move || handle.remove());
}
