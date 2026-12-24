use crate::{
    browser,
    commands::{Command, CommandItem},
    state::{OpenDocument, use_app},
    widgets::{Glyph, Icon, Menu, MenuLine, PopupAt},
};
use leptos::prelude::*;
use model::{document::DocumentKind, session::Zoom};

/// 100 % of a note's text, in pixels.
const NORMAL_TEXT: f64 = 16.0;

/// Back, forward and the zoom.
#[component]
pub fn NavigationPill() -> impl IntoView {
    let app = use_app();
    let menu = PopupAt::new(None);
    let percent = |factor: f64| format!("{:.0}%", factor * 100.0);
    let zoom = move || {
        let (factor, mode) = match app.focused_document()? {
            OpenDocument::Pdf(viewer) => (viewer.zoom_factor(), viewer.view.with(|view| view.zoom.unwrap_or_default())),
            OpenDocument::Picture(picture) => (picture.factor(), picture.zoom.get()),
            OpenDocument::Book(book) => (book.factor(), Zoom::Scale(1.0)),
            // Other text has the size it has.
            OpenDocument::Note(note) if note.document.kind != DocumentKind::Markdown => return None,
            OpenDocument::Note(_) => {
                let size = app.settings.with(|settings| settings.notes.size);
                (f64::from(size) / NORMAL_TEXT, Zoom::Scale(1.0))
            }
        };
        Some(if matches!(mode, Zoom::Scale(_)) { percent(factor) } else { format!("Fit · {}", percent(factor)) })
    };
    let zoom = Memo::new(move |_| zoom());
    let can_fit = move || matches!(app.focused_document(), Some(OpenDocument::Pdf(_) | OpenDocument::Picture(_)));
    let step = move |command: Command, glyph: Glyph| {
        view! {
            <button
                type="button"
                class="icon-only narrow"
                title=move || command.hint(app, command.title())
                aria-label=command.title()
                disabled=move || !command.is_available(app)
                on:click=move |_| command.run(app)
            >
                <Icon glyph />
            </button>
        }
    };
    view! {
        <div class="pill">
            {step(Command::Back, Glyph::Back)}
            {step(Command::Forward, Glyph::Forward)}
            <Show when=move || zoom.with(Option::is_some)>
                <span class="pill-line"></span>
                <button
                    type="button"
                    class="zoom"
                    title=move || menu.get().is_none().then_some("Zoom")
                    aria-haspopup="menu"
                    on:click=move |event| menu.set(browser::below(&event))
                >
                    <span>{zoom}</span>
                    <Icon glyph=Glyph::ChevronDown small=true />
                </button>
            </Show>
        </div>
        <Menu at=menu>
            <Show when=can_fit>
                <CommandItem command=Command::FitWidth />
                <CommandItem command=Command::FitHeight />
                <MenuLine />
            </Show>
            <CommandItem command=Command::ActualSize title="100% (Actual Size)" />
            <CommandItem command=Command::ZoomIn />
            <CommandItem command=Command::ZoomOut />
        </Menu>
    }
}
