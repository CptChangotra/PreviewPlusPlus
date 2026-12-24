use crate::{
    browser,
    state::{Side, use_app},
};
use leptos::{ev, prelude::*};
use model::{session::SidebarState, terminal::TerminalSettings};

/// Drag it, or focus it and use the arrow keys. A double click goes back to the usual width.
#[component]
pub fn Resizer(side: Side, width: Memo<f64>) -> impl IntoView {
    let app = use_app();
    let is_left = side == Side::Left;
    let start = RwSignal::new(None::<(f64, f64)>);
    let has_terminal = move || !is_left && untrack(|| app.right_island_shows_terminal());
    let set = move |width: f64| {
        if has_terminal() {
            return app.set_terminal_width(width);
        }
        let width = SidebarState::fitting(width, app.window_size.get_untracked().0);
        app.session.update(|session| {
            let sidebar = &mut session.sidebar;
            *(if is_left { &mut sidebar.left_width } else { &mut sidebar.right_width }) = width;
        });
    };
    let grow = move |by: f64| if is_left { by } else { -by };
    let press = move |event: ev::PointerEvent| {
        browser::capture_pointer(&event);
        event.prevent_default();
        start.set(Some((f64::from(event.client_x()), width.get_untracked())));
    };
    let drag = move |event: ev::PointerEvent| {
        if let Some((x, width)) = start.get_untracked() {
            set(width + grow(f64::from(event.client_x()) - x));
        }
    };
    let release = move || {
        start.set(None);
        if has_terminal() {
            app.keep_terminal_layout();
        }
    };
    let reset = move |_| {
        let usual = SidebarState::default();
        set(match (is_left, has_terminal()) {
            (true, _) => usual.left_width,
            (false, true) => TerminalSettings::default().width,
            (false, false) => usual.right_width,
        });
        release();
    };
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "ArrowLeft" => set(width.get_untracked() + grow(-10.0)),
        "ArrowRight" => set(width.get_untracked() + grow(10.0)),
        _ => {}
    };
    view! {
        <div
            class="resizer"
            class:dragging=move || start.with(Option::is_some)
            role="separator"
            aria-orientation="vertical"
            aria-label=if is_left { "Resize the folder pane" } else { "Resize the right island" }
            tabindex="0"
            on:pointerdown=press
            on:pointermove=drag
            on:pointerup=move |_| release()
            on:pointercancel=move |_| release()
            on:dblclick=reset
            on:keydown=on_key
        ></div>
    }
}
