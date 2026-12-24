//! Tells about a newer version, quietly, at the lower edge of the window.

use crate::{
    api::UpdateAction,
    state::{App, use_app},
    widgets::{Glyph, IconButton},
};
use leptos::prelude::*;
use model::{
    app::APP_NAME,
    update::{AppUpdate, Flow, UpdateStep},
};

#[component]
pub fn UpdateStrip() -> impl IntoView {
    let app = use_app();
    // Without the progress, because a button that is replaced all the time cannot be pressed.
    let update = Memo::new(move |_| {
        let mut update = app.update.get();
        if let Some(AppUpdate { step: UpdateStep::Downloading { done, .. }, .. }) = &mut update {
            *done = 0;
        }
        update
    });
    move || {
        update.get().map(|update| {
            // Installing cannot be called off, and hiding it would make the password window a riddle.
            let can_close = update.step != UpdateStep::Installing;
            view! {
                <aside class="update-strip" aria-label="Update">
                    {contents(app, update)}
                    {can_close.then(|| view! {
                        <IconButton glyph=Glyph::Close label="Not now" press=move |_| app.update_app(UpdateAction::PutOff) />
                    })}
                </aside>
            }
        })
    }
}

fn contents(app: App, AppUpdate { running, version, page, step }: AppUpdate) -> AnyView {
    let act = move |action| move |_| app.update_app(action);
    let link = |label: &'static str| view! { <a href=page target="_blank" rel="noreferrer">{label}</a> };
    match step {
        UpdateStep::Offered { size } => view! {
            <p role="status">{format!("{APP_NAME} {version} is available. This is {running}.")}</p>
            {link("What’s new")}
            <button type="button" class="primary" on:click=act(UpdateAction::Download)>
                {format!("Download and install ({} MB)", megabytes(size))}
            </button>
        }
        .into_any(),
        UpdateStep::ByHand { reason } => view! {
            <p role="status">{format!("{APP_NAME} {version} is available. This is {running}.")}<small>{reason}</small></p>
            {link("Download page")}
        }
        .into_any(),
        UpdateStep::Downloading { size, flow, .. } => {
            let (text, hint, label, action) = match flow {
                Flow::Running => (
                    format!("Downloading {APP_NAME} {version}…"),
                    "You can go on working.",
                    "Pause",
                    UpdateAction::Pause,
                ),
                Flow::Paused => (
                    format!("The download of {APP_NAME} {version} is paused."),
                    "It is kept until you close the app.",
                    "Resume",
                    UpdateAction::Resume,
                ),
                Flow::Waiting => (
                    format!("The download of {APP_NAME} {version} waits for the internet."),
                    "It goes on by itself.",
                    "Try now",
                    UpdateAction::Resume,
                ),
            };
            let done = move || match app.update.get().map(|update| update.step) {
                Some(UpdateStep::Downloading { done, .. }) => done,
                _ => size,
            };
            view! {
                <p role="status">{text}<small>{hint}</small></p>
                <progress max=size.to_string() prop:value=move || done() as f64></progress>
                <span class="update-size">{move || format!("{} of {} MB", megabytes(done()), megabytes(size))}</span>
                <button type="button" on:click=act(action)>{label}</button>
                <button type="button" on:click=act(UpdateAction::Stop)>"Stop"</button>
            }
            .into_any()
        }
        UpdateStep::Downloaded => {
            let install = Callback::new(act(UpdateAction::Install));
            ready(app, format!("{APP_NAME} {version} is downloaded."), "Restart and install", install)
        }
        UpdateStep::Installing => view! {
            <p role="status">
                {format!("Installing {APP_NAME} {version}…")}<small>"The system asks for your password. After that it can take a few minutes."</small>
            </p>
        }
        .into_any(),
        UpdateStep::Installed => {
            let restart = Callback::new(move |_| app.restart());
            ready(app, format!("{APP_NAME} {version} is installed."), "Restart now", restart)
        }
        UpdateStep::Failed { problem, is_downloaded } => {
            let (text, label) = if is_downloaded {
                (format!("{APP_NAME} {version} could not be installed."), "Try again")
            } else {
                (format!("The download of {APP_NAME} {version} failed."), "Restart download")
            };
            view! {
                <p role="status">{text}<small>{problem}</small></p>
                {link("Download it by hand")}
                <button type="button" class="primary" on:click=act(UpdateAction::Retry)>{label}</button>
            }
            .into_any()
        }
    }
}

/// A step that ends with a restart, and so has to wait for a good moment.
fn ready(app: App, text: String, label: &'static str, press: Callback<web_sys::MouseEvent>) -> AnyView {
    let reason = Memo::new(move |_| app.reason_to_wait());
    view! {
        <p role="status">{text}<small>{move || reason.get()}</small></p>
        <button type="button" class="primary" disabled=move || reason.with(Option::is_some) on:click=move |event| press.run(event)>
            {label}
        </button>
    }
    .into_any()
}

/// Rounded, but never "0 MB" for something that is there.
fn megabytes(bytes: u64) -> u64 {
    let rounded = (bytes + 500_000) / 1_000_000;
    if bytes > 0 { rounded.max(1) } else { 0 }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sizes_are_rounded() {
        assert_eq!([0, 1, 1_400_000, 1_500_000, 20_975_331].map(megabytes), [0, 1, 1, 2, 21]);
    }
}
