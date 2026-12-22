//! One page: its picture and what lies on top of it.

use super::{
    drawing::{Area, Drawing},
    editors::Editor,
    pointer::handle,
    selection_bar::{AnnotationBar, SelectionBar},
    viewer::Viewer,
};
use crate::browser::{self, Debounce};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, PageLink, PageLinkTarget};

#[component]
pub fn PageView(index: usize, viewer: Viewer) -> impl IntoView {
    let document = viewer.document;
    let placed = Memo::new(move |_| viewer.layout.with(|layout| layout.placed(index).copied()));
    let scale = Memo::new(move |_| viewer.layout.with(|layout| layout.scale));
    let size = Memo::new(move |_| {
        document
            .info
            .with(|info| info.as_ref().and_then(|info| info.pages.get(index)).map(|page| (page.width, page.height)))
    });
    // Runs again when a new version makes the old text worthless.
    Effect::new(move || {
        if document.info.with(Option::is_some) && !document.texts.with(|texts| texts.contains_key(&index)) {
            document.read_page(index);
        }
    });
    let position = move || {
        placed.get().map(|page| {
            format!("left: {}px; top: {}px; width: {}px; height: {}px", page.x, page.y, page.width, page.height)
        })
    };
    let view_box = move || size.get().map(|(width, height)| format!("0 0 {width} {height}"));
    view! {
        <div class="page" class:dark=move || viewer.view.with(|view| view.dark_pages) style=position>
            <PagePicture index viewer scale />
            <svg class="page-overlay" viewBox=view_box>
                <Matches index viewer />
                <SelectedWords index viewer />
                <Unsaved index viewer />
                <SelectedFrame index viewer />
                <Marks index viewer />
            </svg>
            <PageLinks index viewer scale />
            <PageText index viewer />
            <Editor index viewer scale />
            <SelectionBar index viewer scale />
            <AnnotationBar index viewer scale />
        </div>
    }
}

/// While zooming, the old picture is stretched. A sharp one is fetched once the zoom settles.
#[component]
fn PagePicture(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let document = viewer.document;
    let sharpness = RwSignal::new(scale.get_untracked());
    let settle = Debounce::new(180);
    Effect::new(move || {
        let scale = scale.get();
        if sharpness.get_untracked() != scale {
            settle.run(move || sharpness.set(scale));
        }
    });
    let source = Memo::new(move |_| {
        let version = document.info.with(|info| info.as_ref().map(|info| info.version.clone()))?;
        // Steps of a quarter let nearby zoom levels share a picture.
        let scale = (sharpness.get() * browser::pixel_ratio() * 4.0).ceil() / 4.0;
        let dark = viewer.view.with(|view| view.dark_pages);
        Some(document.path.with(|path| document.project.page_url(path, index, scale, dark, &version)))
    });
    view! {
        <img
            class="page-picture"
            alt=format!("Page {}", index + 1)
            draggable="false"
            src=source
            on:load=move |_| document.page_drawn(index)
        />
    }
}

#[component]
fn SelectedWords(index: usize, viewer: Viewer) -> impl IntoView {
    move || {
        let page = viewer.selected_text().into_iter().find(|page| page.page == index)?;
        Some(page.lines.into_iter().map(|line| view! { <Area bounds=line class="selected-words" /> }).collect_view())
    }
}

/// What the picture of the page does not show yet.
#[component]
fn Unsaved(index: usize, viewer: Viewer) -> impl IntoView {
    let pending = move || {
        let on_page = |pending: &Vec<super::document::Pending>| {
            pending.iter().filter(|item| item.page == index).cloned().collect::<Vec<_>>()
        };
        let items = viewer.document.pending.with(on_page).into_iter();
        items.map(|item| view! { <Drawing shape=item.shape color=item.color /> }).collect_view()
    };
    let draft = move || {
        let draft = viewer.draft.get().filter(|draft| draft.page == index)?;
        Some(view! { <Drawing shape=draft.shape color=draft.color /> })
    };
    let ink = move || {
        let (_, strokes) = viewer.ink.get().filter(|(page, _)| *page == index)?;
        let shape = AnnotationShape::Ink { strokes, width: super::pointer::INK_WIDTH };
        Some(view! { <Drawing shape color=viewer.color.get() /> })
    };
    view! { {pending} {draft} {ink} }
}

#[component]
fn SelectedFrame(index: usize, viewer: Viewer) -> impl IntoView {
    move || {
        let annotation = viewer.selected_annotation().filter(|annotation| annotation.page == index)?;
        // While it is being dragged, the draft shows where it goes.
        if viewer.draft.with(Option::is_some) {
            return None;
        }
        let corner = handle(&annotation.shape).map(|bounds| view! { <Area bounds class="handle" /> });
        Some(view! { <Area bounds=annotation.bounds.expanded(2.0) class="selected-frame" /> {corner} })
    }
}

#[component]
fn Matches(index: usize, viewer: Viewer) -> impl IntoView {
    move || {
        let find = viewer.find;
        let current = find.current.get();
        find.matches.with(|matches| {
            let on_page = matches.iter().enumerate().filter(|(_, found)| found.page == index);
            on_page
                .map(|(position, found)| {
                    let class = if position == current { "match current" } else { "match" };
                    view! { <Area bounds=found.bounds class /> }
                })
                .collect_view()
        })
    }
}

#[component]
fn Marks(index: usize, viewer: Viewer) -> impl IntoView {
    move || {
        let marks = viewer.marks.get().into_iter().chain(viewer.mark_draft.get());
        marks
            .filter(|mark| mark.page == index)
            .map(|mark| view! { <Area bounds=mark.rect class="redaction" /> })
            .collect_view()
    }
}

/// Links in the file itself, such as those of a table of contents.
#[component]
fn PageLinks(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let links = Memo::new(move |_| viewer.document.links.with(|links| links.get(&index).cloned().unwrap_or_default()));
    let link = move |link: PageLink| {
        let bounds = link.bounds;
        let title = match &link.target {
            PageLinkTarget::Page(page) => format!("Go to page {}", page + 1),
            PageLinkTarget::Url(address) => address.clone(),
        };
        let follow = move |event: web_sys::MouseEvent| {
            event.prevent_default();
            match &link.target {
                PageLinkTarget::Page(page) => viewer.go_to(*page),
                PageLinkTarget::Url(address) => browser::open_externally(address),
            }
        };
        let position = move || {
            let scale = scale.get();
            let [x, y, width, height] = [bounds.x, bounds.y, bounds.width, bounds.height].map(|part| part * scale);
            format!("left: {x}px; top: {y}px; width: {width}px; height: {height}px")
        };
        view! { <a class="page-link" href="#" title=title.clone() aria-label=title style=position on:click=follow></a> }
    };
    // Links would be in the way of a tool.
    view! {
        <Show when=move || viewer.tool.with(Option::is_none)>
            {move || links.get().into_iter().map(link).collect_view()}
        </Show>
    }
}

/// The words of the page for screen readers.
#[component]
fn PageText(index: usize, viewer: Viewer) -> impl IntoView {
    let text = Memo::new(move |_| {
        viewer.document.texts.with(|texts| {
            let lines = texts.get(&index).map(Vec::as_slice).unwrap_or_default();
            lines.iter().map(|line| line.text()).collect::<Vec<_>>().join("\n")
        })
    });
    view! { <div class="for-screen-readers">{text}</div> }
}
