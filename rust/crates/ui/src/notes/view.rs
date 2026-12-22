use super::{
    document::NoteDocument,
    editor::{Editor, EditorView},
    math::{Library, ProblemBar},
    preview::{Preview, go_to_heading, scroll_to},
    toolbar::{Problems, Toolbar},
};
use crate::{
    sidebar::OpenDocuments,
    state::{Jump, use_app},
};
use leptos::{html, prelude::*};
use model::{document::DocumentKind, search::Place, session::MarkdownMode};
use uuid::Uuid;

#[component]
pub fn NoteView(pane: Uuid) -> impl IntoView {
    let app = use_app();
    let opened = app.session.with_untracked(|session| session.pane(pane).cloned());
    let (Some(project), Some(opened)) = (app.project(), opened) else { return ().into_any() };
    let path = Memo::new(move |known: Option<&String>| {
        app.pane(pane).map(|pane| pane.path).or(known.cloned()).unwrap_or_default()
    });
    let document = NoteDocument::open(app, project, pane, opened.kind, path);
    let editor = Editor::new(document);
    let page = NodeRef::<html::Article>::new();
    OpenDocuments::register(pane, document.into());

    let is_note = opened.kind == DocumentKind::Markdown;
    let mode = Memo::new(move |_| {
        if is_note {
            app.pane(pane).map_or(MarkdownMode::Split, |pane| pane.view.markdown_mode)
        } else {
            MarkdownMode::Edit
        }
    });
    follow_jumps(document, editor, page, mode);

    let writing = NodeRef::<html::Div>::new();
    let reading = NodeRef::<html::Div>::new();
    // Side by side, the preview follows the text.
    let follow = move |_| {
        let (Some(writing), Some(reading)) = (writing.get_untracked(), reading.get_untracked()) else { return };
        let range =
            |element: &web_sys::HtmlElement| f64::from((element.scroll_height() - element.client_height()).max(1));
        let share = f64::from(writing.scroll_top()) / range(&writing);
        reading.set_scroll_top((share * range(&reading)) as i32);
    };
    view! {
        <div class="note">
            {is_note.then(|| view! { <Toolbar document editor mode /> })}
            <Problems document />
            <Show when=move || is_note && mode.get() != MarkdownMode::Read && app.settings.with(|settings| settings.formula_library)>
                <Library editor />
            </Show>
            <div class="note-halves" class:both=move || mode.get() == MarkdownMode::Split>
                <div class="writing" class:hidden=move || mode.get() == MarkdownMode::Read node_ref=writing on:scroll=follow>
                    <EditorView editor />
                </div>
                {is_note.then(|| view! {
                    <div class="reading" class:hidden=move || mode.get() == MarkdownMode::Edit node_ref=reading>
                        <Preview document editor page />
                    </div>
                })}
            </div>
            <Show when=move || is_note && mode.get() != MarkdownMode::Read>
                <ProblemBar editor />
            </Show>
        </div>
    }
    .into_any()
}

fn follow_jumps(document: NoteDocument, editor: Editor, page: NodeRef<html::Article>, mode: Memo<MarkdownMode>) {
    Effect::new(move || {
        // Headings are known once the note has been rendered.
        let is_ready = document.rendered.with(|note| !note.html.is_empty()) || document.kind != DocumentKind::Markdown;
        if !is_ready || document.replaced.get() == 0 {
            return;
        }
        let Some(jump) = document.app.take_jump(document.pane) else { return };
        // The text and its rendering are put on the page in between.
        set_timeout(
            move || match jump {
                Jump::Heading(slug) => go_to_heading(document, editor, page, &slug),
                Jump::Place(Place::Line(line)) if mode.get_untracked() == MarkdownMode::Read => {
                    let heading = document.rendered.with_untracked(|note| {
                        note.headings.iter().take_while(|heading| heading.line <= line).last().map(|h| h.slug.clone())
                    });
                    heading.map(|slug| scroll_to(page, &slug));
                }
                Jump::Place(Place::Line(line)) => editor.go_to_line(line),
                Jump::Place(_) => {}
            },
            std::time::Duration::from_millis(150),
        );
    });
}
