use crate::{
    browser,
    state::use_app,
    widgets::{Glyph, Icon, Menu, MenuItem, PopupAt},
};
use leptos::prelude::*;
use uuid::Uuid;

/// Leads to the panes that do not fit beside the others (Swift: parkedPanesPill).
#[component]
pub fn ParkedPanes(#[prop(into)] parked: Signal<Vec<Uuid>>) -> impl IntoView {
    let app = use_app();
    let menu = PopupAt::new(None);
    let count = move || parked.with(Vec::len);
    let items = move || {
        let item = |id: Uuid| {
            let title = app.pane(id).map(|pane| pane.title().to_owned()).unwrap_or_default();
            let press = move |()| app.session.update(|session| session.focus(id));
            view! { <MenuItem label=format!("Focus “{title}”") press /> }
        };
        parked.get().into_iter().map(item).collect_view()
    };
    view! {
        <Show when=move || count() != 0>
            <button
                type="button"
                class="pill parked-panes"
                title="Widen the window or hide a side pane to see every split pane"
                aria-label=move || format!("{} split panes that do not fit", count())
                on:click=move |event| menu.set(browser::below(&event))
            >
                <Icon glyph=Glyph::Split />
                {move || format!("{} more", count())}
            </button>
        </Show>
        <Menu at=menu>{items}</Menu>
    }
}
