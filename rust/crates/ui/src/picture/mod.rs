//! Looking at pictures.

use crate::{
    state::use_app,
    widgets::{Glyph, IconButton},
};
use leptos::{ev, prelude::*};
use model::session::Zoom;
use uuid::Uuid;

const STEP: f64 = 1.2;

#[component]
pub fn PictureView(pane: Uuid) -> impl IntoView {
    let app = use_app();
    let Some(project) = app.project() else { return ().into_any() };
    let path = Memo::new(move |known: Option<&String>| {
        app.pane(pane).map(|pane| pane.path).or(known.cloned()).unwrap_or_default()
    });
    // Counts up when the file changes, which makes the browser ask for it again.
    let version = RwSignal::new(0);
    Effect::new(move || {
        if app.changed.with(|paths| path.with_untracked(|path| paths.contains(path))) {
            version.update(|version| *version += 1);
        }
    });
    let source = move || path.with(|path| format!("{}&v={}", project.file_url(path), version.get()));
    let zoom = Memo::new(move |_| app.pane(pane).map_or(Zoom::FitPage, |pane| pane.view.zoom));
    let factor = move || match zoom.get_untracked() {
        Zoom::Scale(factor) => factor,
        Zoom::FitWidth | Zoom::FitPage => 1.0,
    };
    let set = move |zoom: Zoom| app.update_view(pane, |view| view.zoom = zoom);
    let zoom_by = move |steps: f64| set(Zoom::Scale((factor() * STEP.powf(steps)).clamp(0.05, 20.0)));
    let style = move || match zoom.get() {
        Zoom::Scale(factor) => format!("zoom: {factor}"),
        Zoom::FitWidth | Zoom::FitPage => "max-width: 100%; max-height: 100%".to_owned(),
    };
    let label = move || match zoom.get() {
        Zoom::Scale(factor) => format!("{:.0}%", factor * 100.0),
        Zoom::FitWidth | Zoom::FitPage => "Fit".to_owned(),
    };
    let on_wheel = move |event: ev::WheelEvent| {
        if event.ctrl_key() || event.meta_key() {
            event.prevent_default();
            zoom_by((-event.delta_y() / 100.0).clamp(-1.0, 1.0));
        }
    };
    view! {
        <div class="picture">
            <div class="toolbar" role="toolbar" aria-label="Picture">
                <IconButton glyph=Glyph::Minus label="Smaller" press=move |_| zoom_by(-1.0) />
                <button type="button" class="zoom-level" title="Fit the window" on:click=move |_| set(Zoom::FitPage)>{label}</button>
                <IconButton glyph=Glyph::Plus label="Larger" press=move |_| zoom_by(1.0) />
            </div>
            <div class="picture-area" on:wheel=on_wheel>
                <img src=source alt=path style=style />
            </div>
        </div>
    }
    .into_any()
}
