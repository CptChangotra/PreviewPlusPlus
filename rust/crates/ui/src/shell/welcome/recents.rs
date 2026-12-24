use crate::{
    browser,
    state::use_app,
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{
    document::DocumentKind,
    file::{file_name, parent_of},
    recent::{Recent, ago},
    workspace::NewSolo,
};

/// Two lists beside each other.
#[component]
pub fn Recents() -> impl IntoView {
    let app = use_app();
    let files = Signal::derive(move || app.recent_files());
    let books = Signal::derive(move || app.books());
    view! {
        <div class="recents">
            <Card
                title="Recent files"
                glyph=Glyph::Clock
                recents=files
                empty="Files you open in Solo windows will appear here."
            />
            <Card
                title="Books"
                glyph=Glyph::Books
                recents=books
                empty="EPUB books you open will appear here so you can continue where you left off."
            />
        </div>
    }
}

#[component]
fn Card(title: &'static str, glyph: Glyph, recents: Signal<Vec<Recent>>, empty: &'static str) -> impl IntoView {
    view! {
        <section class="recents-card">
            <header><Icon glyph=glyph /><h2>{title}</h2><span>{move || recents.with(Vec::len)}</span></header>
            <Show when=move || recents.with(|recents| !recents.is_empty()) fallback=move || view! { <p>{empty}</p> }>
                <div class="recents-list">
                    {move || recents.get().into_iter().map(|recent| view! { <Row recent /> }).collect_view()}
                </div>
            </Show>
        </section>
    }
}

#[component]
fn Row(recent: Recent) -> impl IntoView {
    let app = use_app();
    let is_book = recent.kind == DocumentKind::Epub;
    let list = if is_book { "Books" } else { "Recent Files" };
    let detail = match &recent.place {
        Some(place) => place.label(),
        None => file_name(parent_of(&recent.path)).to_owned(),
    };
    let glyph = if is_book { Glyph::Book } else { Glyph::for_kind(recent.kind) };
    let when = ago(browser::now() - recent.opened);
    let title = recent.title.clone();
    let path = StoredValue::new(recent.path.clone());
    let recent = StoredValue::new(recent);
    let menu = PopupAt::new(None);
    let open = move || app.open_recent(recent.get_value());
    let forget = move || app.forget_recent(path.get_value());
    let elsewhere = move |()| app.open_in_solo_window(NewSolo { files: vec![path.get_value()], ..Default::default() });
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        menu.set(Some(browser::pointer(&event)));
    };
    let is_desktop = app.is_desktop();
    view! {
        <div class="recents-row" on:contextmenu=context_menu>
            <button type="button" class="recents-open" title=path.get_value() on:click=move |_| open()>
                <Icon glyph=glyph />
                <span><strong>{title}</strong><small>{detail}</small></span>
                <time>{when}</time>
            </button>
            <button type="button" class="recents-forget" title=format!("Remove from {list}") aria-label=format!("Remove from {list}") on:click=move |_| forget()>
                <Icon glyph=Glyph::Close />
            </button>
        </div>
        <Menu at=menu>
            <MenuItem label=if is_book { "Open Book" } else { "Open" } press=move |()| open() />
            <MenuItem label="Open in New Window" press=elsewhere />
            {is_desktop.then(|| view! { <MenuItem label="Show in Files" press=move |()| app.reveal_anywhere(path.get_value()) /> })}
            <MenuLine />
            <MenuItem label=format!("Remove from {list}") press=move |()| forget() />
        </Menu>
    }
}
