//! Links in the file itself, such as those of a table of contents.

use crate::pdf::{text_box::position, viewer::Viewer};
use leptos::prelude::*;
use model::pdf::{PageLink, PageLinkTarget};

#[component]
pub fn PageLinks(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let links = Memo::new(move |_| {
        viewer.document.links.with(|links| links.iter().filter(|link| link.page == index).cloned().collect::<Vec<_>>())
    });
    let link = move |link: PageLink| {
        let title = match &link.target {
            PageLinkTarget::Page(page) => format!("Go to page {}", page + 1),
            PageLinkTarget::Url(address) => address.clone(),
        };
        let follow = move |event: web_sys::MouseEvent| {
            event.prevent_default();
            viewer.follow(&link.target);
        };
        let place = move || position(link.bounds, scale.get());
        view! { <a class="page-link" href="#" title=title.clone() aria-label=title style=place on:click=follow></a> }
    };
    // Links would be in the way of a tool.
    view! {
        <Show when=move || viewer.tool.with(Option::is_none)>
            {move || links.get().into_iter().map(link).collect_view()}
        </Show>
    }
}
