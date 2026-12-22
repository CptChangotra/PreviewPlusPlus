use super::{
    document::PdfDocument, find::FindBar, page::PageView, redaction::RedactionBar, toolbar::Toolbar, tools::Tool,
    viewer::Viewer,
};
use crate::{browser, sidebar::OpenDocuments, state::use_app};
use leptos::{ev, prelude::*};
use uuid::Uuid;

#[component]
pub fn PdfView(pane: Uuid) -> impl IntoView {
    let app = use_app();
    let Some(project) = app.project() else { return ().into_any() };
    let path = Memo::new(move |known: Option<&String>| {
        // The pane disappears from the session a moment before this view does.
        app.pane(pane).map(|pane| pane.path).or(known.cloned()).unwrap_or_default()
    });
    let document = PdfDocument::open(app, project, path);
    let viewer = Viewer::new(app, pane, document);
    viewer.listen_to_keys();
    OpenDocuments::register(pane, viewer.into());
    on_cleanup(move || viewer.finish_ink());
    browser::on_leave(move || {
        browser::leave_field();
        viewer.finish_ink();
        document.is_saving()
    });

    let visible = Memo::new(move |_| {
        let height = viewer.size.get().1;
        viewer.layout.with(|layout| layout.visible(viewer.scroll.get(), height))
    });
    let content_size =
        move || viewer.layout.with(|layout| format!("width: {}px; height: {}px", layout.width, layout.height));
    let on_wheel = move |event: ev::WheelEvent| {
        if event.ctrl_key() || event.meta_key() {
            event.prevent_default();
            // Trackpads report many small steps, mouse wheels a few large ones.
            viewer.zoom_by((-event.delta_y() / 100.0).clamp(-1.0, 1.0));
        }
    };
    let tool_class = move || match viewer.tool.get() {
        None => "pages",
        Some(Tool::Markup(_)) => "pages marking",
        Some(Tool::Ink | Tool::Eraser) => "pages drawing",
        Some(_) => "pages placing",
    };
    view! {
        <div class="pdf">
            <Toolbar viewer />
            <Show when=move || viewer.find.is_open.get()>
                <FindBar viewer />
            </Show>
            {move || document.problem.get().map(|problem| view! { <p class="document-problem" role="alert">{problem}</p> })}
            <div
                class=tool_class
                tabindex="0"
                node_ref=viewer.container
                on:scroll=move |_| viewer.scrolled()
                on:wheel=on_wheel
                on:pointerdown=move |event| viewer.pointer_down(event)
                on:mousedown=move |event| viewer.mouse_down(event)
                on:pointermove=move |event| viewer.pointer_move(event)
                on:pointerup=move |_| viewer.pointer_up()
                on:pointercancel=move |_| viewer.pointer_up()
                on:dblclick=move |_| viewer.double_click()
            >
                <div class="pages-content" style=content_size>
                    <For each=move || visible.get() key=|index| *index let(index)>
                        <PageView index viewer />
                    </For>
                </div>
            </div>
            <RedactionBar viewer />
        </div>
    }
    .into_any()
}
