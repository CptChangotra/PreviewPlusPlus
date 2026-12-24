use crate::{
    commands::Command,
    state::use_app,
    widgets::{Glyph, Icon, Keycaps},
};
use leptos::prelude::*;

/// Tools under a heading. `aside` is what stands at the right of the heading.
#[component]
pub fn ToolSection(
    title: &'static str,
    #[prop(optional, into)] aside: Option<ViewFn>,
    children: Children,
) -> impl IntoView {
    view! {
        <section class="tool-section">
            <header>
                <h2>{title}</h2>
                {aside.map(|aside| aside.run())}
            </header>
            {children()}
        </section>
    }
}

/// A command with its icon, name and shortcut. It is lit while its tool is in hand.
#[component]
pub fn ToolRow(
    command: Command,
    #[prop(into, optional)] title: Signal<String>,
    #[prop(into, optional)] help: Signal<String>,
    /// Something else than running the command.
    #[prop(into, optional)]
    press: Option<Callback<()>>,
) -> impl IntoView {
    let app = use_app();
    let title =
        move || title.with(|title| if title.is_empty() { command.short_title().to_owned() } else { title.clone() });
    let keys = Signal::derive(move || command.shown_keys(app).map(|keys| keys.parts()).unwrap_or_default());
    let run = move |_| match press {
        Some(press) => press.run(()),
        None => command.run(app),
    };
    view! {
        <button
            type="button"
            class="tool-row"
            class:active=move || matches!(command, Command::Arm(_) | Command::Bold | Command::Italic | Command::InlineCode | Command::FormulaLibrary) && command.is_on(app)
            title=help
            disabled=move || !command.is_available(app)
            on:click=run
        >
            <Icon glyph=command.glyph() />
            <span>{title}</span>
            <Keycaps keys />
        </button>
    }
}

/// One of several choices beside each other.
#[component]
pub fn ChromeButton(
    #[prop(into)] title: Signal<String>,
    #[prop(optional)] glyph: Option<Glyph>,
    #[prop(into, optional)] active: Signal<bool>,
    #[prop(into, optional)] disabled: Signal<bool>,
    #[prop(into, optional)] help: Signal<String>,
    /// The colour it has while it is chosen, if not the workspace's.
    #[prop(optional)]
    color: &'static str,
    #[prop(into)] press: Callback<()>,
) -> impl IntoView {
    view! {
        <button
            type="button"
            class="chrome-button"
            class:active=active
            style=(!color.is_empty()).then(|| format!("--chip: {color}"))
            title=help
            aria-pressed=move || active.get().then_some("true")
            disabled=disabled
            on:click=move |_| press.run(())
        >
            {glyph.map(|glyph| view! { <Icon glyph=glyph /> })}
            {title}
        </button>
    }
}
