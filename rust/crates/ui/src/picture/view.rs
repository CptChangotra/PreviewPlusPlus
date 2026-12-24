use super::{PictureDocument, info::InfoPill, text::PictureText};
use crate::{
    find::FindBar,
    state::{Jump, OpenDocument, use_app},
    widgets::{Glyph, Icon},
};
use leptos::{ev, html, prelude::*};
use model::file::file_name;
use uuid::Uuid;

#[component]
pub fn PictureView(pane: Uuid) -> impl IntoView {
    let app = use_app();
    let Some(project) = app.project() else { return ().into_any() };
    let path = Memo::new(move |known: Option<&String>| {
        app.pane(pane).map(|pane| pane.path).or(known.cloned()).unwrap_or_default()
    });
    let picture = PictureDocument::new(app, project, pane, path);
    app.register(pane, OpenDocument::Picture(picture));
    // Counts up when the file changes, which makes the browser ask for it again.
    let version = RwSignal::new(0_usize);
    let is_broken = RwSignal::new(false);
    Effect::new(move || {
        if app.changed.with(|paths| path.with_untracked(|path| paths.contains(path))) {
            is_broken.set(false);
            version.update(|version| *version += 1);
        }
    });
    picture.keep_reading(version);
    picture.keep_finding();
    Effect::new(move || {
        if let Some(Jump::Match { query, hit }) = app.take_jump(pane) {
            picture.go_to_match(query, hit.nth);
        }
    });
    let source = move || path.with(|path| format!("{}&v={}", project.file_url(path), version.get()));
    let image = NodeRef::<html::Img>::new();
    let loaded = move |_| {
        if let Some(image) = image.get_untracked() {
            // A drawing without a size of its own is shown at a readable one.
            let size = |own: u32| if own == 0 { 600.0 } else { f64::from(own) };
            picture.natural.set((size(image.natural_width()), size(image.natural_height())));
        }
    };
    // The frame has the size of the turned picture, so that scrolling reaches all of it.
    let frame = move || {
        let ((width, height), factor) = (picture.natural.get(), picture.factor());
        let (width, height) = if picture.turns.get() % 2 == 1 { (height, width) } else { (width, height) };
        format!("width: {}px; height: {}px", width * factor, height * factor)
    };
    let own = move || {
        let ((width, height), factor) = (picture.natural.get(), picture.factor());
        let turn = u32::from(picture.turns.get()) * 90;
        format!("width: {}px; height: {}px; rotate: {turn}deg", width * factor, height * factor)
    };
    let on_wheel = move |event: ev::WheelEvent| {
        if event.ctrl_key() || event.meta_key() {
            event.prevent_default();
            let factor = untrack(|| picture.factor());
            picture.zoom_by(factor * (-event.delta_y() / 500.0).clamp(-0.2, 0.2));
        }
    };
    view! {
        <div class="picture">
            <FindBar find=picture.find step=move |by| picture.step_match(by) />
            <div class="picture-area" node_ref=picture.area on:wheel=on_wheel>
                <Show when=move || !is_broken.get() fallback=move || view! { <Broken path /> }>
                    <div class="picture-frame" style=frame>
                        <div class="picture-sheet" style=own>
                            <img
                                src=source
                                alt=path
                                draggable="false"
                                node_ref=image
                                on:load=loaded
                                on:error=move |_| is_broken.set(true)
                            />
                            <PictureText picture />
                        </div>
                    </div>
                </Show>
            </div>
            <InfoPill picture version />
        </div>
    }
    .into_any()
}

#[component]
fn Broken(path: Memo<String>) -> impl IntoView {
    view! {
        <div class="picture-broken">
            <Icon glyph=Glyph::FilePicture />
            <strong>"Unable to Open Image"</strong>
            <span>{move || path.with(|path| file_name(path).to_owned())}</span>
        </div>
    }
}
