//! The picture of a page.

use crate::{
    browser::{self, Debounce},
    pdf::{tools::Tool, viewer::Viewer},
};
use leptos::{ev, prelude::*};
use model::pdf::AnnotationShape;

/// While zooming, the old picture is stretched. A sharp one is fetched once the zoom settles.
#[component]
pub fn PagePicture(index: usize, viewer: Viewer, scale: Memo<f64>, lacking: RwSignal<Vec<String>>) -> impl IntoView {
    let document = viewer.document;
    let sharpness = RwSignal::new(scale.get_untracked());
    let settle = Debounce::new(180);
    Effect::new(move || {
        let scale = scale.get();
        if sharpness.get_untracked() != scale {
            settle.run(move || sharpness.set(scale));
        }
    });
    let address = move |without: &[String]| {
        // Steps of a quarter let nearby zoom levels share a picture.
        let scale = (sharpness.get() * browser::pixel_ratio() * 4.0).ceil() / 4.0;
        document.page_address(index, scale, viewer.has_dark_pages(), without)
    };
    let absent = Memo::new(move |_| viewer.absent_here(index));
    let source = Memo::new(move |_| (address(&absent.get()), absent.get()));
    let loaded = move |event: ev::Event| {
        let shown = event_target::<web_sys::Element>(&event).get_attribute("src");
        let (wanted, absent) = source.get_untracked();
        // Something may have changed while it was on its way.
        if shown == wanted {
            lacking.set(absent);
            document.page_drawn(index);
        }
    };
    // Whatever is selected is likely to move soon. The picture without it is there by then.
    let ahead = StoredValue::new_local(None::<web_sys::HtmlImageElement>);
    Effect::new(move || {
        let selected = viewer.selected_annotations().into_iter();
        let movable: Vec<_> = selected.filter(|a| a.page == index && viewer.can_move(a)).map(|a| a.id).collect();
        let address = if movable.is_empty() { None } else { address(&movable) };
        ahead.set_value(address.and_then(|address| {
            let picture = web_sys::HtmlImageElement::new().ok()?;
            picture.set_src(&address);
            Some(picture)
        }));
    });
    view! {
        <img
            class="page-picture"
            alt=format!("Page {}", index + 1)
            draggable="false"
            src=move || source.with(|(address, _)| address.clone())
            on:load=loaded
        />
    }
}

impl Viewer {
    /// Annotations of a page that its picture should not have, because the window draws them.
    fn absent_here(self, page: usize) -> Vec<String> {
        let mut absent = self.moving();
        let is_erasing = self.tool.get() == Some(Tool::Eraser);
        self.document.annotations.with(|all| {
            let here = |id: &String| all.iter().any(|annotation| annotation.page == page && annotation.id == *id);
            absent.retain(here);
            if is_erasing {
                let drawings = all.iter().filter(|a| a.page == page && matches!(a.shape, AnnotationShape::Ink { .. }));
                let others: Vec<_> = drawings.map(|a| a.id.clone()).filter(|id| !absent.contains(id)).collect();
                absent.extend(others);
            }
        });
        absent
    }
}
