use crate::{
    browser,
    state::use_app,
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::session::Tab;
use uuid::Uuid;

#[component]
pub fn TabBar() -> impl IntoView {
    let app = use_app();
    let tabs =
        Memo::new(move |_| app.session.with(|session| session.tabs.iter().map(|tab| tab.id).collect::<Vec<_>>()));
    let dragged = RwSignal::new(None::<Uuid>);
    view! {
        <nav class="tab-bar" role="tablist" aria-label="Open documents">
            <For each=move || tabs.get() key=|id| *id let(id)>
                <TabButton id dragged />
            </For>
        </nav>
    }
}

/// "Lecture 3 + Notes" for a split view.
fn title(tab: &Tab) -> String {
    tab.panes.iter().map(|pane| pane.title()).collect::<Vec<_>>().join(" + ")
}

#[component]
fn TabButton(id: Uuid, dragged: RwSignal<Option<Uuid>>) -> impl IntoView {
    let app = use_app();
    let menu = PopupAt::new(None);
    let title = Memo::new(move |_| {
        app.session.with(|session| session.tabs.iter().find(|tab| tab.id == id).map(title).unwrap_or_default())
    });
    let is_active = Memo::new(move |_| app.session.with(|session| session.active_tab == Some(id)));
    let close = move || app.session.update(|session| session.close_tab(id));
    let close_others = move |()| {
        app.session.update(|session| {
            let others: Vec<Uuid> = session.tabs.iter().map(|tab| tab.id).filter(|other| *other != id).collect();
            others.into_iter().for_each(|other| session.close_tab(other));
        });
    };
    // Tabs swap places while one is dragged over them, so the result is visible right away.
    let drag_over = move |event: ev::DragEvent| {
        if let Some(moving) = dragged.get_untracked() {
            event.prevent_default();
            if moving != id {
                app.session.update(|session| session.move_tab(moving, id));
            }
        }
    };
    view! {
        <div
            class="tab"
            class:active=is_active
            draggable="true"
            on:dragstart=move |event| {
                browser::carry(&event, &title.get_untracked());
                dragged.set(Some(id));
            }
            on:dragend=move |_| dragged.set(None)
            on:dragover=drag_over
            on:auxclick=move |event| if event.button() == 1 { close() }
            on:contextmenu=move |event| {
                event.prevent_default();
                menu.set(Some((f64::from(event.client_x()), f64::from(event.client_y()))));
            }
        >
            <button
                type="button"
                role="tab"
                class="tab-title"
                title=title
                aria-selected=move || is_active.get().to_string()
                on:click=move |_| app.session.update(|session| session.active_tab = Some(id))
            >
                {title}
            </button>
            <button type="button" class="tab-close" aria-label="Close tab" on:click=move |_| close()>
                <Icon glyph=Glyph::Close />
            </button>
            <Menu at=menu>
                <MenuItem label="Close" press=move |()| close() />
                <MenuItem label="Close others" press=close_others />
                <MenuLine />
                <MenuItem label="Reopen closed tab" press=move |()| app.session.update(|session| session.reopen()) />
            </Menu>
        </div>
    }
}
