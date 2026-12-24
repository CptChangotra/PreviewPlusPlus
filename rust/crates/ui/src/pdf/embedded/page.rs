//! A page within a note.

use super::state::Embedded;
use crate::{
    browser::{self, Debounce},
    pdf::{geometry::selection::SelectedPage, page::Area, text_box::position},
};
use leptos::prelude::*;
use model::pdf::{PageLink, PageLinkTarget};

#[component]
pub fn EmbeddedPage(index: usize, embedded: Embedded) -> impl IntoView {
    let placed = Memo::new(move |_| embedded.layout.with(|layout| layout.placed(index).copied()));
    let scale = Memo::new(move |_| embedded.scale());
    // Runs again when a new version makes the old text worthless.
    Effect::new(move || {
        if embedded.info.with(Option::is_some) && !embedded.texts.with(|texts| texts.contains_key(&index)) {
            embedded.read_page(index);
        }
    });
    let place = move || {
        placed.get().map(|page| {
            format!("left: {}px; top: {}px; width: {}px; height: {}px", page.x, page.y, page.width, page.height)
        })
    };
    let view_box = move || {
        embedded.info.with(|info| {
            let size = info.as_ref()?.pages.get(index)?;
            Some(format!("0 0 {} {}", size.width, size.height))
        })
    };
    let areas = move |pages: &[SelectedPage], class: &'static str| {
        let here = pages.iter().filter(|page| page.page == index).flat_map(|page| page.lines.iter().copied());
        here.map(|bounds| view! { <Area bounds class /> }).collect_view()
    };
    view! {
        <div class="page" style=place>
            <img class="page-picture" alt=format!("Page {}", index + 1) draggable="false" src=picture(index, embedded, scale) />
            <svg class="page-overlay marker" viewBox=view_box>
                {move || embedded.highlights.with(|pages| areas(pages, "embedded-highlight"))}
                {move || areas(&embedded.selected(), "selected-words")}
            </svg>
            {move || embedded.links.get().into_iter().filter(|link| link.page == index).map(|link| view! {
                <Link link embedded scale />
            }).collect_view()}
        </div>
    }
}

/// While zooming, the old picture is stretched. A sharp one is fetched once the zoom settles.
fn picture(index: usize, embedded: Embedded, scale: Memo<f64>) -> Memo<Option<String>> {
    let sharpness = RwSignal::new(scale.get_untracked());
    let settle = Debounce::new(180);
    Effect::new(move || {
        let scale = scale.get();
        if sharpness.get_untracked() != scale {
            settle.run(move || sharpness.set(scale));
        }
    });
    Memo::new(move |_| {
        // Steps of a quarter let nearby zoom levels share a picture.
        let scale = (sharpness.get() * browser::pixel_ratio() * 4.0).ceil() / 4.0;
        embedded.info.with(|info| {
            let version = &info.as_ref()?.version;
            Some(embedded.path.with_value(|path| embedded.project.page_url(path, index, scale, false, version, &[])))
        })
    })
}

#[component]
fn Link(link: PageLink, embedded: Embedded, scale: Memo<f64>) -> impl IntoView {
    let title = match &link.target {
        PageLinkTarget::Page(page) => format!("Go to page {}", page + 1),
        PageLinkTarget::Url(address) => address.clone(),
    };
    let follow = move |event: web_sys::MouseEvent| {
        event.prevent_default();
        embedded.follow(&link.target);
    };
    let place = move || position(link.bounds, scale.get());
    view! { <a class="page-link" href="#" title=title.clone() aria-label=title style=place on:click=follow></a> }
}
