//! The panels beside the documents (Swift: LeftIslandView, RightIslandView.swift).
//!
//! An island is part of the window's layout while it is switched on. Switched off, it comes
//! back above the document for as long as the pointer stays at its edge.

mod resizer;

use super::{frame::WindowButtons, main_menu::MainMenu, workspaces::WorkspacePill};
use crate::{
    commands::{Command, CommandButton},
    sidebar::Sidebar,
    state::{Side, use_app},
    terminal::TerminalPanel,
    tools::Tools,
    widgets::Glyph,
};
use leptos::{ev, prelude::*};
use resizer::Resizer;

#[component]
pub fn LeftIsland() -> impl IntoView {
    let app = use_app();
    view! {
        <Island side=Side::Left label="Folder Pane">
            <header class="island-header">
                <Show when=move || app.is_island_in_layout(Side::Left)>
                    <WindowButtons />
                </Show>
                <MainMenu />
                <WorkspacePill compact=true />
                <span class="space"></span>
                <CommandButton command=Command::ToggleLeftIsland glyph=Glyph::Sidebar title="Hide Folder Pane" />
            </header>
            <Sidebar />
        </Island>
    }
}

#[component]
pub fn RightIsland() -> impl IntoView {
    let app = use_app();
    let has_terminal = Memo::new(move |_| app.right_island_shows_terminal());
    let title = move || if has_terminal.get() { "Terminal" } else { "Tools" };
    let is_open = Memo::new(move |_| app.is_island_open(Side::Right));
    let button = Signal::derive(move || if is_open.get() { "Hide Right Island" } else { "Keep Right Island Open" });
    view! {
        <Island side=Side::Right label="Right Island">
            <header class="island-header">
                <h2 class="island-title">{title}</h2>
                <CommandButton command=Command::ToggleRightIsland glyph=Glyph::SidebarRight title=button />
            </header>
            <Show when=move || has_terminal.get() fallback=|| view! { <Tools /> }>
                <TerminalPanel />
            </Show>
        </Island>
    }
}

#[component]
fn Island(side: Side, label: &'static str, children: ChildrenFn) -> impl IntoView {
    let app = use_app();
    let is_left = side == Side::Left;
    let is_open = Memo::new(move |_| app.is_island_in_layout(side));
    let is_above = Memo::new(move |_| app.is_island_above(side));
    let width = Memo::new(move |_| {
        if !is_left && app.right_island_shows_terminal() {
            return app.terminal_width();
        }
        app.island_width(side)
    });
    let enter = move |_| {
        if !is_open.get_untracked() {
            app.hover_island(side, true);
        }
    };
    // An island that was called by hovering must not leave while something in it is being used.
    let leave = move |event: ev::PointerEvent| {
        if event.buttons() == 0 {
            app.hover_island(side, false);
        }
    };
    let children = StoredValue::new(children);
    let panel = move || {
        view! {
            <aside
                class="island"
                class:left=is_left
                class:right=!is_left
                class:hovering=move || !is_open.get()
                style:width=move || format!("{}px", width.get())
                aria-label=label
            >
                {children.with_value(|children| children())}
            </aside>
        }
    };
    let resizer = move || is_open.get().then(|| view! { <Resizer side width=width /> });
    view! {
        {(!is_left).then_some(resizer)}
        // The space between the island and the edge belongs to it. The pointer rests there, and the
        // island passes under it while it slides in, so asking the island alone would make it flicker.
        <div
            class="reach"
            class:edge=move || !is_open.get()
            class:left=is_left
            class:right=!is_left
            on:pointerenter=enter
            on:pointerleave=leave
        >
            <Show when=move || is_open.get() || is_above.get()>{panel()}</Show>
        </div>
        {is_left.then_some(resizer)}
    }
}
