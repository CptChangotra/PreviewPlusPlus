//! Glass pills above the document that has the focus (Swift: WorkspaceDocumentControls,
//! NavigationPillView.swift, BreadcrumbPill in WorkspaceWindowComponents.swift).

mod breadcrumb;
mod controls;
mod navigation;

use crate::{book::theme_name, browser::use_size, state::use_app};
use breadcrumb::Breadcrumb;
pub use controls::Controls;
use leptos::{html, prelude::*};
use model::document::DocumentKind;
pub use navigation::NavigationPill;

/// Below these widths, buttons lose their labels.
const COMPACT_NOTE: f64 = 692.0;
const COMPACT: f64 = 382.0;
/// What the pills at the left and at the right take.
const NAVIGATION: f64 = 150.0;
const CONTROLS: f64 = 432.0;
const COMPACT_CONTROLS: f64 = 262.0;
const MARGINS: f64 = 20.0;
const GAPS: f64 = 24.0;

#[component]
pub fn Pills() -> impl IntoView {
    let app = use_app();
    let row = NodeRef::<html::Div>::new();
    let size = use_size(row);
    let free = move || size.get().0 - MARGINS;
    let is_note = Memo::new(move |_| {
        app.session.with(|session| session.focused().is_some_and(|pane| pane.kind == DocumentKind::Markdown))
    });
    let is_compact = Memo::new(move |_| free() < if is_note.get() { COMPACT_NOTE } else { COMPACT });
    let room =
        Signal::derive(move || free() - NAVIGATION - GAPS - if is_compact.get() { COMPACT_CONTROLS } else { CONTROLS });
    view! {
        <div
            class="pills"
            class:compact=is_compact
            // On a book, they follow the light or dark of its page.
            data-theme=move || app.page_colors().as_ref().map(theme_name)
            node_ref=row
        >
            <NavigationPill />
            <Breadcrumb room />
            <span class="pill-gap"></span>
            <Controls />
        </div>
    }
}
