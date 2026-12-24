//! One row of shells, and the one in front below it. Under the document it is an island of its own.
//! On the right it fills the right island.

use super::{Drag, PlacementItems, Shell, screen::ShellScreen};
use crate::{
    browser,
    commands::Command,
    state::use_app,
    widgets::{Glyph, Icon, IconButton, Menu, PopupAt},
};
use leptos::{ev, prelude::*};
use model::terminal::TerminalPlacement;

#[component]
pub fn BottomTerminal() -> impl IntoView {
    let app = use_app();
    let start = StoredValue::new(None::<(f64, f64)>);
    let press = move |event: ev::PointerEvent| {
        browser::capture_pointer(&event);
        event.prevent_default();
        start.set_value(Some((f64::from(event.client_y()), untrack(|| app.terminal_height()))));
    };
    let drag = move |event: ev::PointerEvent| {
        if let Some((y, height)) = start.get_value() {
            app.set_terminal_height(height + y - f64::from(event.client_y()));
        }
    };
    let release = move |_| {
        if start.try_update_value(Option::take).flatten().is_some() {
            app.keep_terminal_layout();
        }
    };
    view! {
        <Show when=move || app.is_bottom_terminal_visible()>
            <section
                class="bottom-terminal"
                style:height=move || format!("{}px", app.terminal_height())
                aria-label="Terminal Panel"
            >
                <TerminalPanel />
                <div
                    class="terminal-resizer"
                    aria-hidden="true"
                    on:pointerdown=press
                    on:pointermove=drag
                    on:pointerup=release
                    on:pointercancel=release
                ></div>
            </section>
        </Show>
    }
}

#[component]
pub fn TerminalPanel() -> impl IntoView {
    let app = use_app();
    let front = Memo::new(move |_| app.front_terminal());
    on_cleanup(move || app.terminals.drag.set(None));
    view! {
        <div class="terminal">
            <Header />
            {move || front.get().map(|shell| view! { <ShellScreen shell /> })}
        </div>
    }
}

#[component]
fn Header() -> impl IntoView {
    let app = use_app();
    let is_bottom = Memo::new(move |_| app.terminals.layout.get().placement == TerminalPlacement::Bottom);
    let start = StoredValue::new(None::<(f64, f64)>);
    let menu = PopupAt::new(None);
    let press = move |event: ev::PointerEvent| {
        if event.button() == 0 && browser::closest(event.target(), "button").is_none() {
            browser::capture_pointer(&event);
            event.prevent_default();
            start.set_value(Some(browser::pointer(&event)));
        }
    };
    let drag = move |event: ev::PointerEvent| {
        let Some(from) = start.get_value() else { return };
        let at = browser::pointer(&event);
        // Not every click is steady.
        if app.terminals.drag.with_untracked(Option::is_some) || (at.0 - from.0).hypot(at.1 - from.1) >= 6.0 {
            let target = untrack(|| app.terminal_drop_target(from, at));
            app.terminals.drag.set(Some(Drag { at, target }));
        }
    };
    let release = move |_| {
        start.set_value(None);
        let drag = app.terminals.drag.try_update(Option::take).flatten();
        if let Some(target) = drag.and_then(|drag| drag.target) {
            app.move_terminal(target);
        }
    };
    let cancel = move |_| {
        start.set_value(None);
        app.terminals.drag.set(None);
    };
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        menu.set(Some(browser::pointer(&event)));
    };
    let other_side = move || if is_bottom.get() { "right side" } else { "bottom" };
    view! {
        <header
            class="terminal-header"
            title=move || format!("Drag to the {}, or right-click to choose a place", other_side())
            on:pointerdown=press
            on:pointermove=drag
            on:pointerup=release
            on:pointercancel=cancel
            on:contextmenu=context_menu
        >
            <div class="terminal-tabs" role="tablist" aria-label="Terminals">
                <For each=move || app.terminals_here() key=|shell| shell.id let(shell)>
                    <ShellTab shell />
                </For>
            </div>
            <span class="space"></span>
            <IconButton
                glyph=Glyph::Plus
                label=Signal::derive(move || Command::NewTerminalTab.hint(app, "New Terminal Tab"))
                press=move |_| app.open_terminal_tab()
            />
            <Show when=move || is_bottom.get()>
                <IconButton
                    glyph=Glyph::ChevronDown
                    label=Signal::derive(move || {
                        let command = Command::ToggleTerminal(TerminalPlacement::Bottom);
                        format!("{}. It keeps running.", command.hint(app, "Hide Terminal"))
                    })
                    press=move |_| app.hide_terminal()
                />
            </Show>
            <Menu at=menu><PlacementItems /></Menu>
        </header>
    }
}

#[component]
fn ShellTab(shell: Shell) -> impl IntoView {
    let app = use_app();
    let is_front = Memo::new(move |_| app.front_terminal() == Some(shell));
    view! {
        <div class="terminal-tab" class:front=is_front>
            <button
                type="button"
                role="tab"
                class="terminal-tab-name"
                aria-selected=move || is_front.get().to_string()
                on:click=move |_| app.select_terminal(shell)
            >
                <Icon glyph=Glyph::Terminal small=true />
                <span>{shell.title}</span>
            </button>
            <button
                type="button"
                class="terminal-tab-close"
                title="Close Terminal (Ctrl+Shift+W)"
                aria-label="Close Terminal"
                on:click=move |_| app.close_terminal(shell)
            >
                <Icon glyph=Glyph::Close small=true />
            </button>
        </div>
    }
}
