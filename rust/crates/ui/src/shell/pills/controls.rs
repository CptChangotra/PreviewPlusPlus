use crate::{
    ask::AskButton,
    browser,
    commands::Command,
    state::use_app,
    terminal::PlacementItems,
    widgets::{Glyph, Icon, Menu, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{
    document::DocumentKind,
    session::{ContentWidth, MarkdownMode},
    settings::Settings,
};

/// The buttons at the right, which depend on what is open.
#[component]
pub fn Controls() -> impl IntoView {
    let app = use_app();
    let kind = Memo::new(move |_| app.session.with(|session| session.focused().map(|pane| pane.kind)));
    let is_note = move || kind.get() == Some(DocumentKind::Markdown);
    let is_pdf = move || kind.get() == Some(DocumentKind::Pdf);
    let is_dark = move || Command::DarkPages.is_on(app);
    let dark_glyph = Signal::derive(move || if is_dark() { Glyph::Sun } else { Glyph::Moon });
    let dark_title =
        Signal::derive(move || if is_dark() { "Use Light Pages in This Tab" } else { "Use Dark Pages in This Tab" });
    view! {
        <Show when=is_note>
            <ModePill />
            <WidthPill />
        </Show>
        <div class="pill">
            <Show when=is_pdf>
                <PillButton command=Command::DarkPages glyph=dark_glyph title=dark_title />
                <PillButton command=Command::Find glyph=Glyph::Search title="Find in PDF" />
            </Show>
            <PillButton command=Command::SplitPane glyph=Glyph::Split title="Split Pane with Another Open Tab" />
            <PillButton command=Command::PictureInPicture glyph=Glyph::Float title="Picture in Picture" />
        </div>
        <div class="pill">
            <PillButton command=Command::ToggleTools glyph=Glyph::Pencil title="Annotation Tools" />
            <Show when=move || app.capabilities.with(|capabilities| capabilities.terminal)>
                <TerminalButton />
            </Show>
            <Show when=move || app.settings.with(Settings::shows_ask)>
                <AskButton />
            </Show>
        </div>
    }
}

#[component]
fn PillButton(
    command: Command,
    #[prop(into)] glyph: Signal<Glyph>,
    #[prop(into)] title: Signal<&'static str>,
) -> impl IntoView {
    let app = use_app();
    view! {
        <button
            type="button"
            class="icon-only"
            class:active=move || command.is_on(app)
            title=move || command.hint(app, title.get())
            aria-label=title
            disabled=move || !command.is_available(app)
            on:click=move |_| command.run(app)
        >
            <Icon glyph />
        </button>
    }
}

/// Opens the terminal where it is docked. A right click chooses another place.
#[component]
fn TerminalButton() -> impl IntoView {
    let app = use_app();
    let menu = PopupAt::new(None);
    let command = move || Command::ToggleTerminal(app.terminal_placement());
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        event.stop_propagation();
        menu.set(Some(browser::pointer(&event)));
    };
    view! {
        <button
            type="button"
            class="icon-only"
            class:active=move || app.is_terminal_visible()
            title=move || command().hint(app, "Terminal")
            aria-label="Terminal"
            on:click=move |_| app.toggle_terminal()
            on:contextmenu=context_menu
        >
            <Icon glyph=Glyph::Terminal />
        </button>
        <Menu at=menu><PlacementItems /></Menu>
    }
}

/// Edit | Read Only
#[component]
fn ModePill() -> impl IntoView {
    let app = use_app();
    let current = Memo::new(move |_| {
        app.session.with(|session| session.focused().map(|pane| pane.view.markdown_mode).unwrap_or_default())
    });
    let choose = move |mode: MarkdownMode| {
        if let Some(pane) = untrack(|| app.focused_pane()) {
            app.update_view(pane, |view| view.markdown_mode = mode);
        }
    };
    let glyph = |mode| if mode == MarkdownMode::Edit { Glyph::Pencil } else { Glyph::Eye };
    view! {
        <div class="pill" role="group" aria-label="Markdown Mode">
            {MarkdownMode::ALL.map(|mode| view! {
                <button
                    type="button"
                    class:chosen=move || current.get() == mode
                    title=move || Command::ToggleReadOnly.hint(app, mode.label())
                    aria-pressed=move || (current.get() == mode).to_string()
                    on:click=move |_| choose(mode)
                >
                    <Icon glyph=glyph(mode) />
                    <span class="pill-label">{mode.label()}</span>
                </button>
            }).collect_view()}
        </div>
    }
}

#[component]
fn WidthPill() -> impl IntoView {
    let app = use_app();
    let is_full = Memo::new(move |_| {
        app.session
            .with(|session| session.focused().is_some_and(|pane| pane.view.content_width == ContentWidth::FullWidth))
    });
    // Tells what it is now, a click changes it.
    let glyph = Signal::derive(move || if is_full.get() { Glyph::WidthArrows } else { Glyph::Readable });
    let label = move || if is_full.get() { "Full width" } else { "Readable" };
    view! {
        <div class="pill">
            <button
                type="button"
                title=move || Command::ContentWidth.hint(app, "Toggle Content Width: Readable / Full Width")
                aria-label=move || format!("Content Width: {}", label())
                on:click=move |_| Command::ContentWidth.run(app)
            >
                <Icon glyph />
                <span class="pill-label">{label}</span>
            </button>
        </div>
    }
}
