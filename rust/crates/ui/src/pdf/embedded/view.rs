//! The frame of an embedded PDF: its name above, the zoom below, and a grip for its height.

use super::{
    EmbedAction,
    fit::turned,
    menu::EmbedMenu,
    page::EmbeddedPage,
    state::{Embedded, Remembered},
};
use crate::{
    api::Project,
    browser::{capture_pointer, copy_text, pointer},
    state::App,
    widgets::{Glyph, Icon, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{
    file::file_name,
    pdf::{EMBED_HEIGHTS, PdfEmbed},
};

const STEP: f64 = 1.2;

#[component]
pub fn EmbeddedPdf(
    app: App,
    project: Project,
    path: String,
    /// How it is written in the note.
    source: String,
    embed: PdfEmbed,
    before: Option<Remembered>,
    leave: Callback<Remembered>,
    act: Callback<EmbedAction>,
) -> impl IntoView {
    let name = file_name(&path).to_owned();
    let embedded = Embedded::new(app, project, path, embed.page, before);
    on_cleanup(move || leave.run(embedded.remembered()));
    let source = StoredValue::new(source);
    let height = RwSignal::new(embed.height);
    let menu = PopupAt::new(None);
    view! {
        <div
            class="embedded-pdf"
            style:height=move || format!("{}px", height.get())
            on:contextmenu=move |event| {
                event.prevent_default();
                event.stop_propagation();
                menu.set(Some(pointer(&event)));
            }
        >
            <div class="embedded-head">
                <button type="button" class="embedded-name" title="Open PDF" on:click=move |_| act.run(EmbedAction::Open)>
                    <Icon glyph=Glyph::OpenSquare small=true />
                    <span>{name}</span>
                </button>
                <span class="embedded-place">{move || embedded.place()}</span>
                <button
                    type="button"
                    class="embedded-copy"
                    title="Copy PDF Link"
                    aria-label="Copy PDF Link"
                    on:click=move |_| source.with_value(|source| copy_text(source))
                >
                    <Icon glyph=Glyph::Link small=true />
                </button>
            </div>
            {move || match embedded.problem.get() {
                Some(problem) => view! { <p class="embedded-problem">{problem}</p> }.into_any(),
                None => view! { <Pages embedded /> <ZoomRow embedded /> }.into_any(),
            }}
            <HeightGrip height act />
            <EmbedMenu at=menu embedded source act />
        </div>
    }
}

#[component]
fn Pages(embedded: Embedded) -> impl IntoView {
    let visible = Memo::new(move |_| {
        let height = embedded.size.get().1;
        embedded.layout.with(|layout| layout.visible(embedded.top.get(), height))
    });
    let content =
        move || embedded.layout.with(|layout| format!("width: {}px; height: {}px", layout.width, layout.height));
    let dragged = StoredValue::new(None);
    let turn = move |event: ev::WheelEvent| {
        if event.ctrl_key() || event.meta_key() {
            event.prevent_default();
            event.stop_propagation();
            embedded.zoom_by(turned(event.delta_y()));
        }
    };
    let key = move |event: ev::KeyboardEvent| {
        if (event.ctrl_key() || event.meta_key()) && event.key() == "c" {
            event.prevent_default();
            event.stop_propagation();
            embedded.copy();
        }
    };
    view! {
        <div
            class="embedded-pages"
            tabindex="0"
            node_ref=embedded.viewport
            on:scroll=move |_| embedded.scrolled()
            on:wheel=turn
            on:keydown=key
            on:pointerdown=move |event| dragged.set_value(embedded.press(&event))
            on:pointermove=move |event| if let Some(from) = dragged.get_value() { embedded.drag(from, &event) }
            on:pointerup=move |_| dragged.set_value(None)
            on:pointercancel=move |_| dragged.set_value(None)
            on:click=move |event| embedded.click(&event)
        >
            <div class="pages-content" style=content>
                <For each=move || visible.get() key=|index| *index let(index)>
                    <EmbeddedPage index embedded />
                </For>
            </div>
        </div>
    }
}

#[component]
fn ZoomRow(embedded: Embedded) -> impl IntoView {
    let is_ready = move || embedded.info.with(Option::is_some);
    let scale = move || if is_ready() { embedded.scale() } else { 1.0 };
    let button = move |glyph, title: &'static str, is_off: Signal<bool>, press: Callback<()>| {
        view! {
            <button type="button" title=title aria-label=title disabled=is_off on:click=move |_| press.run(())>
                <Icon glyph=glyph small=true />
            </button>
        }
    };
    let smallest = Signal::derive(move || !is_ready() || scale() <= 0.101);
    let largest = Signal::derive(move || !is_ready() || scale() >= 4.999);
    let nothing = Signal::derive(move || !is_ready());
    view! {
        <div class="embedded-zoom">
            {button(Glyph::Minus, "Zoom Out", smallest, Callback::new(move |()| embedded.zoom_by(1.0 / STEP)))}
            <span aria-label="Embedded PDF Zoom">{move || format!("{}%", (scale() * 100.0).round())}</span>
            {button(Glyph::Plus, "Zoom In", largest, Callback::new(move |()| embedded.zoom_by(STEP)))}
            {button(Glyph::WidthArrows, "Fit", nothing, Callback::new(move |()| embedded.fit()))}
        </div>
    }
}

/// Dragging it makes the viewer higher or lower. The note remembers the height.
#[component]
fn HeightGrip(height: RwSignal<u32>, act: Callback<EmbedAction>) -> impl IntoView {
    let start = StoredValue::new(None::<(i32, u32)>);
    let press = move |event: ev::PointerEvent| {
        if event.button() == 0 {
            capture_pointer(&event);
            start.set_value(Some((event.client_y(), height.get_untracked())));
        }
    };
    let drag = move |event: ev::PointerEvent| {
        if let Some((from, before)) = start.get_value() {
            let wanted = i64::from(before) + i64::from(event.client_y() - from);
            let (least, most) = (i64::from(*EMBED_HEIGHTS.start()), i64::from(*EMBED_HEIGHTS.end()));
            height.set(wanted.clamp(least, most) as u32);
        }
    };
    let release = move |_: ev::PointerEvent| {
        let Some((_, before)) = start.try_update_value(Option::take).flatten() else { return };
        if height.get_untracked() != before {
            act.run(EmbedAction::Resize(height.get_untracked()));
        }
    };
    view! {
        <div
            class="embedded-grip"
            on:pointerdown=press
            on:pointermove=drag
            on:pointerup=release
            on:pointercancel=release
        ></div>
    }
}
