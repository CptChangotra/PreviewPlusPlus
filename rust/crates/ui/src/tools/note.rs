//! What can be done with the text of a note.

use super::section::{ChromeButton, ToolRow, ToolSection};
use crate::{
    commands::Command,
    notes::Editor,
    state::use_app,
    widgets::{Glyph, Keycaps},
};
use leptos::prelude::*;
use model::{
    document::DocumentKind,
    session::{ContentWidth, MarkdownMode},
};

const FORMATS: [Command; 7] = [
    Command::AutoFormat,
    Command::Bold,
    Command::Italic,
    Command::InlineCode,
    Command::CodeBlock,
    Command::Checklist,
    Command::InsertTable,
];

const RICH_FORMATS: [Command; 5] =
    [Command::Bold, Command::Italic, Command::Underline, Command::ShowFonts, Command::TextColor];

#[component]
pub fn NoteTools(editor: Editor) -> impl IntoView {
    match editor.document.kind {
        DocumentKind::Markdown => view! { <MarkdownTools editor /> }.into_any(),
        DocumentKind::Json => view! {
            <ToolSection title="JSON"><ToolRow command=Command::AutoFormat title="Format JSON" /></ToolSection>
        }
        .into_any(),
        DocumentKind::Rtf => view! {
            <ToolSection title="Rich Text">
                {RICH_FORMATS.map(|command| view! { <ToolRow command /> }).collect_view()}
            </ToolSection>
        }
        .into_any(),
        _ => ().into_any(),
    }
}

#[component]
fn MarkdownTools(editor: Editor) -> impl IntoView {
    let app = use_app();
    let pane = editor.document.pane;
    let view = Memo::new(move |_| app.pane(pane).map(|pane| pane.view).unwrap_or_default());
    let keys = move |command: Command| {
        let keys = Signal::derive(move || command.shown_keys(app).map(|keys| keys.parts()).unwrap_or_default());
        view! { <Keycaps keys /> }
    };
    let mode = move |option: MarkdownMode| {
        view! {
            <ChromeButton
                title=option.label()
                glyph=if option == MarkdownMode::Edit { Glyph::Pencil } else { Glyph::Eye }
                active=Signal::derive(move || view.with(|view| view.markdown_mode == option))
                press=move |()| app.update_view(pane, |view| view.markdown_mode = option)
            />
        }
    };
    let width = move |option: ContentWidth| {
        let is_full = option == ContentWidth::FullWidth;
        view! {
            <ChromeButton
                title=if is_full { "Full width" } else { "Readable" }
                glyph=if is_full { Glyph::WidthArrows } else { Glyph::Readable }
                active=Signal::derive(move || view.with(|view| view.content_width == option))
                press=move |()| app.update_view(pane, |view| view.content_width = option)
            />
        }
    };
    let is_editing = move || view.with(|view| view.markdown_mode == MarkdownMode::Edit);
    view! {
        <ToolSection title="Markdown Mode" aside=move || keys(Command::NextViewMode)>
            <div class="tool-buttons">{MarkdownMode::ALL.map(mode).collect_view()}</div>
        </ToolSection>
        <ToolSection title="Content Width" aside=move || keys(Command::ContentWidth)>
            <div class="tool-buttons">{width(ContentWidth::Readable)}{width(ContentWidth::FullWidth)}</div>
        </ToolSection>
        <Show when=is_editing>
            <ToolSection title="Format & Insert">
                {FORMATS.map(|command| view! { <ToolRow command /> }).collect_view()}
                <ToolRow command=Command::FormulaLibrary />
            </ToolSection>
        </Show>
        <ToolRow command=Command::Print />
    }
}
