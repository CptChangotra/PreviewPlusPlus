//! The thin bar at the right, as beside every document. The canvas has nothing that could scroll by itself.

use super::view::View;
use crate::browser;
use leptos::{ev, prelude::*};

/// So that it can still be grabbed.
const SHORTEST: f64 = 24.0;

#[component]
pub fn Scrollbar(view: View) -> impl IntoView {
    let shell = view.shell;
    let history = Memo::new(move |_| {
        shell.changes.track();
        shell.read(|screen| if screen.is_alternate() { (0, screen.rows()) } else { (screen.history(), screen.rows()) })
    });
    // How long the thumb is, and how far it can go.
    let measures = move || {
        let ((history, rows), height) = (history.get(), view.size.get().1);
        let thumb = (height * rows as f64 / (rows + history) as f64).max(SHORTEST);
        (thumb, (height - thumb).max(1.0))
    };
    let top = move || {
        let history = history.get().0.max(1);
        let above = shell.above.get().min(history);
        measures().1 * (history - above) as f64 / history as f64
    };
    let grabbed = StoredValue::new(None::<(f64, usize)>);
    let press = move |event: ev::PointerEvent| {
        event.prevent_default();
        event.stop_propagation();
        browser::capture_pointer(&event);
        grabbed.set_value(Some((f64::from(event.client_y()), shell.above.get_untracked())));
    };
    let drag = move |event: ev::PointerEvent| {
        let Some((y, above)) = grabbed.get_value() else { return };
        let ((history, _), (_, way)) = untrack(|| (history.get(), measures()));
        let moved = (y - f64::from(event.client_y())) / way * history as f64;
        shell.above.set(above.saturating_add_signed(moved.round() as isize).min(history));
    };
    // A click beside the thumb goes on by one page.
    let page = move |event: ev::PointerEvent| {
        event.prevent_default();
        let rows = history.get_untracked().1 as isize;
        let is_above = f64::from(event.offset_y()) < untrack(top);
        view.scroll(if is_above { rows - 1 } else { 1 - rows });
    };
    view! {
        <Show when=move || { history.get().0 > 0 }>
            <div class="terminal-scrollbar" aria-hidden="true" on:pointerdown=page>
                <div
                    style:height=move || format!("{}px", measures().0)
                    style:top=move || format!("{}px", top())
                    on:pointerdown=press
                    on:pointermove=drag
                    on:pointerup=move |_| grabbed.set_value(None)
                    on:pointercancel=move |_| grabbed.set_value(None)
                ></div>
            </div>
        </Show>
    }
}
