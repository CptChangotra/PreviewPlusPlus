//! One tab. A split view is one wide tab with a part for each pane.

use super::{
    dragging::{Item, use_tab_drag},
    menu::TabMenu,
};
use crate::{
    book::theme_name,
    browser,
    state::{OpenDocument, use_app},
    widgets::{Glyph, Icon, PopupAt, TagDot},
};
use leptos::prelude::*;
use uuid::Uuid;

#[component]
pub fn TabView(id: Uuid) -> impl IntoView {
    let app = use_app();
    let drag = use_tab_drag();
    let menu = PopupAt::new(None);
    // The pane the menu is about.
    let target = RwSignal::new(None::<Uuid>);
    let panes = Memo::new(move |_| drag.panes(id));
    let is_split = Memo::new(move |_| panes.with(|panes| panes.len() > 1));
    let is_active = Memo::new(move |_| app.session.with(|session| session.active_tab == Some(id)));
    let is_pinned =
        Memo::new(move |_| app.session.with(|session| session.tabs.iter().any(|tab| tab.id == id && tab.pinned)));
    let close = move || app.close_tab(id);
    // A book gives its colours to its tab.
    let colors = Memo::new(move |_| if is_active.get() { app.page_colors() } else { None });
    let theme = Signal::derive(move || colors.with(|colors| colors.as_ref().map(theme_name)));
    let part = move |pane: Uuid| view! { <TabPart tab=id pane is_split is_active theme target /> };
    view! {
        <div
            class="tab"
            class:active=is_active
            class:split=is_split
            class:lifted-tab=move || drag.is_lifted(Item::Tab(id))
            data-tab=id.to_string()
            style=("--panes", move || panes.with(Vec::len).to_string())
            style:translate=move || shifted(drag.shift(Item::Tab(id)))
            style=("--sheet", move || colors.with(|colors| colors.as_ref().map(|colors| colors.background)))
            on:pointerdown=move |event| drag.press(&event, id)
            on:pointermove=move |event| drag.moved(&event)
            on:pointerup=move |_| drag.released()
            on:pointercancel=move |_| drag.released()
            on:auxclick=move |event| if event.button() == 1 { close() }
            on:contextmenu=move |event| {
                event.prevent_default();
                menu.set(Some(browser::pointer(&event)));
            }
        >
            <Show when=move || is_pinned.get()>
                <span class="tab-pin" title="Pinned tab"><Icon glyph=Glyph::PinFilled /></span>
            </Show>
            <For each=move || panes.get() key=|pane| *pane let(pane)>{part(pane)}</For>
            <Show when=move || !is_split.get()>
                <button type="button" class="tab-close" data-theme=theme aria-label="Close Tab" title="Close Tab" on:click=move |_| close()>
                    <Icon glyph=Glyph::Close />
                </button>
            </Show>
            <TabMenu at=menu tab=id pane=target />
        </div>
    }
}

/// The name of one pane. It fills the tab when there is no other.
#[component]
fn TabPart(
    tab: Uuid,
    pane: Uuid,
    is_split: Memo<bool>,
    is_active: Memo<bool>,
    theme: Signal<Option<&'static str>>,
    target: RwSignal<Option<Uuid>>,
) -> impl IntoView {
    let app = use_app();
    let drag = use_tab_drag();
    let known = Memo::new(move |_| app.pane(pane).map(|pane| (pane.title().to_owned(), pane.path, pane.kind)));
    let title = move || known.get().map(|(title, ..)| title);
    let glyph = Signal::derive(move || known.get().map_or(Glyph::Document, |(.., kind)| Glyph::for_kind(kind)));
    let tag = Memo::new(move |_| known.with(|known| app.tag_of(&known.as_ref()?.1)));
    let is_focused = Memo::new(move |_| {
        app.session.with(|session| {
            session
                .tabs
                .iter()
                .any(|known| known.id == tab && known.focused().is_some_and(|focused| focused.id == pane))
        })
    });
    let is_unsaved = Memo::new(move |_| match app.document(pane) {
        Some(OpenDocument::Pdf(viewer)) => viewer.document.is_saving(),
        Some(OpenDocument::Note(editor)) => editor.document.is_unsaved(),
        _ => false,
    });
    let press = move |_| {
        app.session.update(|session| {
            session.active_tab = Some(tab);
            session.focus(pane);
        });
    };
    view! {
        <span
            class:tab-part=is_split
            class:tab-whole=move || !is_split.get()
            class:focused=is_focused
            class:lifted-tab=move || drag.is_lifted(Item::Pane { pane, tab })
            data-pane=pane.to_string()
            style:translate=move || shifted(drag.shift(Item::Pane { pane, tab }))
            data-theme=theme
            on:contextmenu=move |_| target.set(Some(pane))
        >
            <button
                type="button"
                role="tab"
                class="tab-title"
                title=title
                aria-selected=move || (is_active.get() && is_focused.get()).to_string()
                on:click=press
            >
                <Icon glyph />
                <span class="tab-name">{title}</span>
                {move || tag.get().map(|tag| view! { <TagDot tag /> })}
                <Show when=move || is_unsaved.get()><span class="dirty-dot" title="Not saved yet"></span></Show>
            </button>
            <Show when=move || is_split.get()>
                <button
                    type="button"
                    class="tab-close"
                    aria-label="Close Pane from Split"
                    title="Close Pane from Split"
                    on:click=move |_| app.session.update(|session| session.separate(pane))
                >
                    <Icon glyph=Glyph::Close />
                </button>
            </Show>
        </span>
    }
}

/// `None` leaves the style away, so that a tab at rest lies in no layer of its own.
fn shifted(by: f64) -> Option<String> {
    (by != 0.0).then(|| format!("{by}px"))
}
