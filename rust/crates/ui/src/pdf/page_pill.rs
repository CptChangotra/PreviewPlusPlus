//! The pill in the lower left corner: the page, the zoom and the tool in hand.
//!
//! Swift: WorkspaceWindowView+PDFControls.swift

use super::viewer::Viewer;
use crate::{
    browser,
    widgets::{Glyph, Icon},
};
use leptos::{html, prelude::*};

#[component]
pub fn PagePill(viewer: Viewer) -> impl IntoView {
    let page = Memo::new(move |_| viewer.page());
    let count = Memo::new(move |_| viewer.document.page_count());
    // A click on "Page 3 of 12" turns it into a field for another number.
    let is_editing = RwSignal::new(false);
    let field = NodeRef::<html::Input>::new();
    Effect::new(move || {
        if let Some(field) = field.get() {
            browser::take_keyboard(field.clone().into(), move |_| field.select());
        }
    });
    let go = move |event| {
        is_editing.set(false);
        if let Ok(page) = event_target_value(&event).trim().parse::<usize>() {
            viewer.go_to(page.saturating_sub(1));
        }
    };
    let percent = move || format!("• {:.0}%", viewer.zoom_factor() * 100.0);
    view! {
        <Show when=move || { count.get() > 0 }>
            <div class="pill status-pill start">
                <button type="button" aria-label="Previous Page" title="Previous Page" disabled=move || page.get() == 0 on:click=move |_| viewer.step_page(-1)>
                    <Icon glyph=Glyph::Back />
                </button>
                <Show
                    when=move || is_editing.get()
                    fallback=move || view! {
                        <button type="button" class="page" title="Go to Page…" on:click=move |_| is_editing.set(true)>
                            {move || format!("Page {} of {}", page.get() + 1, count.get())}
                        </button>
                    }
                >
                    <input
                        type="text"
                        inputmode="numeric"
                        size="4"
                        aria-label="Go to Page"
                        node_ref=field
                        value=move || (page.get_untracked() + 1).to_string()
                        on:change=go
                        on:blur=move |_| is_editing.set(false)
                    />
                </Show>
                <button type="button" aria-label="Next Page" title="Next Page" disabled=move || { page.get() + 1 >= count.get() } on:click=move |_| viewer.step_page(1)>
                    <Icon glyph=Glyph::Forward />
                </button>
                <span>{percent}</span>
                {move || viewer.tool.get().map(|tool| view! {
                    <span class="tool-dot" style:background=move || viewer.tool_color().map(|color| viewer.shown(color))></span>
                    <span class="tool-name">{format!("• {}", tool.hint())}</span>
                    <span class="tool-keys">{if tool.has_color() { "• Esc exit • Alt+↑/↓ color" } else { "• Esc exit" }}</span>
                })}
            </div>
        </Show>
    }
}
