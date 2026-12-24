//! What every kind of document has.

use super::section::{ChromeButton, ToolRow, ToolSection};
use crate::{commands::Command, state::use_app, widgets::Glyph};
use leptos::prelude::*;
use model::document::{DocumentKind, StatusTag};

/// Todo | Doing | Done
#[component]
pub fn StatusTags() -> impl IntoView {
    let app = use_app();
    let button = move |tag: StatusTag| {
        let command = Command::Tag(tag);
        let color = match tag {
            StatusTag::Todo => "var(--todo)",
            StatusTag::Doing => "var(--doing)",
            StatusTag::Done => "var(--done)",
        };
        view! {
            <ChromeButton
                title=tag.label()
                glyph=Glyph::for_tag(tag)
                active=Signal::derive(move || command.is_on(app))
                help=Signal::derive(move || command.hint(app, &format!("Tag as {}", tag.label())))
                color
                press=move |()| command.run(app)
            />
        }
    };
    view! {
        <ToolSection title="Status Tag">
            <div class="tool-buttons">{StatusTag::ALL.map(button).collect_view()}</div>
        </ToolSection>
    }
}

#[component]
pub fn HistoryAndView(kind: DocumentKind) -> impl IntoView {
    let app = use_app();
    let button = move |command: Command| {
        view! {
            <ChromeButton
                title=command.title()
                glyph=command.glyph()
                disabled=Signal::derive(move || !command.is_available(app))
                help=Signal::derive(move || command.hint(app, command.title()))
                press=move |()| command.run(app)
            />
        }
    };
    let layout = Signal::derive(move || {
        let layout = app.session.with(|session| session.focused().map(|pane| pane.view.pdf_layout).unwrap_or_default());
        format!("Now: {}. Click for the next one.", Command::ViewMode(layout).title())
    });
    view! {
        <ToolSection title="History & View">
            <div class="tool-buttons">{button(Command::Undo)}{button(Command::Redo)}</div>
            {(kind == DocumentKind::Pdf).then(|| view! { <ToolRow command=Command::NextViewMode help=layout /> })}
            {matches!(kind, DocumentKind::Pdf | DocumentKind::Epub).then(|| view! {
                <ToolRow command=Command::ZoomIn />
                <ToolRow command=Command::ZoomOut />
            })}
            {(kind == DocumentKind::Epub).then(|| view! { <ToolRow command=Command::ActualSize /> })}
            {(kind == DocumentKind::Pdf).then(|| view! {
                <ToolRow command=Command::FitHeight />
                <ToolRow command=Command::FitWidthAlias />
                <ToolRow command=Command::FitHeightAlias />
            })}
        </ToolSection>
    }
}
