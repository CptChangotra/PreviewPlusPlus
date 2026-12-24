//! "Markdown"

use super::form::{Caption, Pick, Section, Slide, Toggle};
use crate::state::use_app;
use leptos::prelude::*;
use model::{
    session::ContentWidth,
    settings::{AttachmentFolder, LineNumbers, LinkFormat, NoteFont, NoteSettings},
};

#[component]
pub fn Markdown() -> impl IntoView {
    view! {
        <EditorSettings />
        <AttachmentSettings />
        <Section title="Rendering & Privacy">
            <Pick
                label="Content width"
                options=[(ContentWidth::Readable, "Readable"), (ContentWidth::FullWidth, "Full width")]
                get=|s| s.notes.content_width
                set=|s, width| s.notes.content_width = width
            />
            <Toggle label="Render HTML in Markdown" get=|s| s.notes.render_html set=|s, on| s.notes.render_html = on />
            <Toggle label="Live preview in edit mode" get=|s| s.notes.live_preview set=|s, on| s.notes.live_preview = on />
            <Toggle
                label="Load remote content (images & media)"
                hint="Takes effect the next time the app starts."
                get=|s| s.notes.remote_images
                set=|s, on| s.notes.remote_images = on
            />
            <Caption text="Remote images and media are disabled by default to prevent tracking pixels in notes." />
        </Section>
        <Section title="Formulas">
            <Toggle label="Mark mistakes in formulas" get=|s| s.notes.check_formulas set=|s, on| s.notes.check_formulas = on />
            <Toggle label="Show the symbol library" get=|s| s.notes.formula_library set=|s, on| s.notes.formula_library = on />
        </Section>
    }
}

#[component]
fn EditorSettings() -> impl IntoView {
    view! {
        <Section title="Editor">
            <Pick label="Body font" options=NoteFont::ALL.map(|font| (font, font.label())) get=|s| s.notes.font set=|s, font| s.notes.font = font />
            <Slide
                label=|size| format!("Size ({size}) pt")
                range=(NoteSettings::SIZES.0.into(), NoteSettings::SIZES.1.into())
                get=|s| s.notes.size.into()
                set=|s, size| s.notes.size = size as u8
            />
            <Slide
                label=|width| format!("Readable width ({width}) pt")
                range=NoteSettings::WIDTHS
                step=10
                get=|s| s.notes.readable_width
                set=|s, width| s.notes.readable_width = width
            />
            <Toggle label="Strict line breaks" get=|s| s.notes.strict_breaks set=|s, on| s.notes.strict_breaks = on />
            <Toggle label="Check spelling while typing" get=|s| s.notes.check_spelling set=|s, on| s.notes.check_spelling = on />
            <Pick
                label="Line numbers"
                hint="Hybrid shows the current line's number and counts the other lines from it."
                options=LineNumbers::ALL.map(|numbers| (numbers, numbers.label()))
                get=|s| s.notes.line_numbers
                set=|s, numbers| s.notes.line_numbers = numbers
            />
            <Toggle
                label="Vim motions"
                hint="For notes, text and JSON files. The same keys scroll PDFs, books and images, and move between panes. Ctrl+K lists every key."
                get=|s| s.notes.vim
                set=|s, on| s.notes.vim = on
            />
            <Toggle label="Show inline title" get=|s| s.notes.show_title set=|s, on| s.notes.show_title = on />
            <Toggle label="Show breadcrumb" get=|s| s.notes.show_breadcrumb set=|s, on| s.notes.show_breadcrumb = on />
            <Toggle label="Show status bar" get=|s| s.notes.show_status set=|s, on| s.notes.show_status = on />
        </Section>
    }
}

/// Where files go that are pasted or dropped into a note.
#[component]
fn AttachmentSettings() -> impl IntoView {
    let app = use_app();
    let is_custom = move || app.settings.with(|s| s.notes.attachment_folder == AttachmentFolder::Custom);
    view! {
        <Section title="Pasted Images">
            <Pick
                label="Image paste folder"
                options=AttachmentFolder::PASTED.map(|folder| (folder, folder.label()))
                get=|s| s.notes.paste_folder
                set=|s, folder| s.notes.paste_folder = folder
            />
        </Section>
        <Section title="Workspace Attachments">
            <Pick
                label="Attachment folder"
                options=AttachmentFolder::ATTACHMENTS.map(|folder| (folder, folder.label()))
                get=|s| s.notes.attachment_folder
                set=|s, folder| s.notes.attachment_folder = folder
            />
            <Show when=is_custom>
                <label class="form-row">
                    <span>"Folder name"</span>
                    <input
                        type="text"
                        prop:value=move || app.settings.with(|settings| settings.notes.custom_folder.clone())
                        on:change=move |event| {
                            let name = event_target_value(&event);
                            app.change_settings(|settings| settings.notes.custom_folder = name);
                        }
                    />
                </label>
            </Show>
            <Pick
                label="Link format"
                options=LinkFormat::ALL.map(|format| (format, format.label()))
                get=|s| s.notes.link_format
                set=|s, format| s.notes.link_format = format
            />
        </Section>
    }
}
