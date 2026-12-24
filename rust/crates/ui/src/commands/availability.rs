//! What a command needs, and whether it is switched on.

use super::Command;
use crate::{
    book::is_for_books,
    notes::{Editor, Format},
    pdf::Viewer,
    state::{App, OpenDocument, Side},
};
use leptos::prelude::*;
use model::{
    document::{DocumentKind, StatusTag},
    pdf::PdfInfo,
    session::{ContentWidth, MarkdownMode, Pane, Session, Tab},
};

impl Command {
    /// Whether it would do something right now. Menus show the others in grey.
    pub fn is_available(self, app: App) -> bool {
        let document = app.focused_document();
        let pdf = |test: fn(Viewer) -> bool| matches!(document, Some(OpenDocument::Pdf(viewer)) if test(viewer));
        let info = |test: fn(&PdfInfo) -> bool| {
            app.focused_pdf().is_some_and(|viewer| viewer.document.info.with(|info| info.as_ref().is_some_and(test)))
        };
        let can_write = || {
            app.focused_note()
                .is_some_and(|note| note.document.kind == DocumentKind::Markdown && note.document.is_writable())
        };
        let can_write_rich = || app.focused_note().is_some_and(|note| note.is_rich() && note.document.is_writable());
        let session = |test: fn(&Session) -> bool| app.session.with(test);
        match self {
            Self::NewWindow
            | Self::NewSoloWindow
            | Self::NewDocument
            | Self::NewNote
            | Self::OpenFile
            | Self::OpenWorkspace
            | Self::NewGroup
            | Self::Settings
            | Self::CheckForUpdates
            | Self::Shortcuts
            | Self::Tour
            | Self::ToggleFullScreen
            | Self::ToggleLeftIsland
            | Self::ToggleRightIsland
            | Self::ToggleTools => true,
            Self::Space(_) | Self::ToggleTerminal(_) | Self::DockTerminal(_) | Self::NewTerminalTab => {
                self.is_offered(app)
            }
            Self::SignOut => app.capabilities.with(|capabilities| capabilities.password),
            Self::QuickOpen => true,
            Self::FindInWorkspace => app.workspace.get().is_some(),
            Self::PictureInPicture => app.focused_path().is_some_and(|path| app.can_float(&path)),
            Self::GraphView => app.current_group().is_none() && app.home().is_some(),
            Self::ExitGroup => app.current_group().is_some(),
            Self::ReopenClosed => app.reopens_window() || session(|session| !session.closed_tabs.is_empty()),
            // A browser lets a page close only the windows that the page has opened.
            Self::CloseTab => app.is_desktop() || session(|session| session.focused().is_some()),
            Self::NextTab | Self::PreviousTab | Self::MoveTabLeft | Self::MoveTabRight => {
                session(|session| session.tabs.len() > 1)
            }
            Self::Tab(number) => app.session.with(|session| session.tabs.len() >= usize::from(number)),
            Self::SplitPane => app.has_pane_room() && session(|session| session.split_partner().is_some()),
            Self::CloseSplitPane => session(|session| session.active().is_some_and(Tab::is_split)),
            Self::Tag(_) => session(|session| session.focused().is_some_and(Pane::is_file)),
            Self::Back => app.can_go(false),
            Self::Forward => app.can_go(true),
            Self::Undo => app.can_undo_in_document() || app.can_restore(),
            Self::Redo => match document {
                Some(OpenDocument::Note(note)) => note.document.is_writable() && note.can_step().1,
                Some(OpenDocument::Book(book)) => book.can_redo(),
                _ => info(|info| info.can_redo),
            },
            Self::Save => match document {
                Some(OpenDocument::Note(note)) => !note.is_rich() || note.document.is_writable(),
                _ => false,
            },
            Self::SaveAs | Self::Underline | Self::ShowFonts | Self::TextColor => can_write_rich(),
            Self::Find | Self::FindNext | Self::FindPrevious => {
                document.is_some_and(|document| document.find().is_some())
            }
            Self::ZoomIn | Self::ZoomOut | Self::ActualSize => match document {
                Some(OpenDocument::Note(note)) => note.document.kind == DocumentKind::Markdown,
                document => document.is_some(),
            },
            Self::FitWidth | Self::FitWidthAlias | Self::FitHeight | Self::FitHeightAlias => {
                matches!(document, Some(OpenDocument::Pdf(_) | OpenDocument::Picture(_)))
            }
            Self::DarkPages | Self::PreviousViewMode | Self::NextViewMode | Self::ViewMode(_) => match document {
                Some(OpenDocument::Pdf(_)) => true,
                // Changing the view of a note switches between editing and reading.
                Some(OpenDocument::Note(note)) => {
                    note.document.kind == DocumentKind::Markdown
                        && matches!(self, Self::PreviousViewMode | Self::NextViewMode)
                }
                _ => false,
            },
            Self::PreviousPage | Self::NextPage => {
                matches!(document, Some(OpenDocument::Pdf(_) | OpenDocument::Book(_)))
            }
            Self::RotateLeft | Self::RotateRight => {
                matches!(document, Some(OpenDocument::Picture(_))) || pdf(|viewer| !viewer.document.is_read_only())
            }
            Self::Print => match document {
                Some(OpenDocument::Pdf(_) | OpenDocument::Picture(_)) => true,
                Some(OpenDocument::Note(note)) => note.document.kind == DocumentKind::Markdown,
                _ => false,
            },
            Self::Ask(_) => document.is_some() && self.is_offered(app),
            Self::DisarmTool => match document {
                Some(OpenDocument::Book(book)) => book.tool.with(Option::is_some),
                _ => pdf(|viewer| viewer.tool.with(Option::is_some)),
            },
            Self::Arm(tool) if matches!(document, Some(OpenDocument::Book(_))) => is_for_books(tool),
            // What is selected in a book is only known on request.
            Self::CopyWithSource => {
                matches!(document, Some(OpenDocument::Book(_))) || pdf(|viewer| viewer.selection.with(Option::is_some))
            }
            Self::RecognizeText => app.capabilities.with(|capabilities| capabilities.ocr) && pdf(|_| true),
            Self::Arm(_) | Self::ImportSignature | Self::AddPage(_) | Self::SlideInPages | Self::MergePdf => {
                pdf(|viewer| !viewer.document.is_read_only())
            }
            Self::Thumbnails => pdf(|_| true),
            Self::RotatePictureLeft | Self::RotatePictureRight => {
                pdf(|viewer| !viewer.document.is_read_only() && viewer.selected_picture().is_some())
            }
            Self::ExportPdf | Self::ExportFlattened | Self::ConvertToMarkdown => pdf(|_| true),
            Self::ExportRedacted => pdf(|viewer| viewer.marks.with(|marks| !marks.is_empty())),
            Self::DeletePage => pdf(|viewer| !viewer.document.is_read_only() && viewer.document.page_count() > 1),
            Self::ToggleReadOnly | Self::ContentWidth => {
                session(|session| session.focused().is_some_and(|pane| pane.kind == DocumentKind::Markdown))
            }
            Self::AutoFormat => {
                can_write() || app.focused_note().is_some_and(|note| note.document.kind == DocumentKind::Json)
            }
            Self::Bold | Self::Italic if is_rich(app) => can_write_rich(),
            Self::Bold
            | Self::Italic
            | Self::InlineCode
            | Self::CodeBlock
            | Self::Checklist
            | Self::InsertTable
            | Self::InsertLink
            | Self::FormulaLibrary => can_write(),
        }
    }

    /// Whether menus have it at all. The settings can take some commands away.
    pub fn is_offered(self, app: App) -> bool {
        match self {
            // Every site before the first choice, then only the chosen one.
            Self::Ask(site) => app
                .settings
                .with(|settings| settings.shows_ask() && settings.ask_site.is_none_or(|known| known == site)),
            Self::ToggleTerminal(_) | Self::DockTerminal(_) | Self::NewTerminalTab => {
                app.capabilities.with(|capabilities| capabilities.terminal)
            }
            Self::NewGroup => app.current_group().is_none(),
            Self::ExitGroup => app.current_group().is_some(),
            Self::SaveAs => is_rich(app),
            Self::Space(space) => app.settings.with(|settings| settings.views.is_visible(space)),
            _ => true,
        }
    }

    /// Whether it has a check mark in a menu, or the workspace's colour in the Tools panel.
    pub fn is_on(self, app: App) -> bool {
        let pane = |test: &dyn Fn(&Pane) -> bool| app.session.with(|session| session.focused().is_some_and(test));
        match self {
            Self::ToggleFullScreen => app.is_full_screen(),
            Self::ToggleLeftIsland => app.is_island_open(Side::Left),
            Self::ToggleRightIsland => app.is_island_open(Side::Right),
            Self::ToggleTools => app.are_tools_visible(),
            Self::ToggleTerminal(placement) => app.is_terminal_visible() && app.terminal_placement() == placement,
            Self::DockTerminal(placement) => app.terminal_placement() == placement,
            Self::Space(space) => app.space() == Some(space) && app.is_island_open(Side::Left),
            Self::PictureInPicture => app.focused_path().is_some_and(|path| app.is_afloat(&path)),
            Self::DarkPages => pane(&|pane| pane.kind == DocumentKind::Pdf && app.has_dark_pages(&pane.view)),
            Self::ViewMode(layout) => pane(&|pane| pane.kind == DocumentKind::Pdf && pane.view.pdf_layout == layout),
            Self::ContentWidth => pane(&|pane| pane.view.content_width == ContentWidth::FullWidth),
            Self::ToggleReadOnly => {
                pane(&|pane| pane.kind == DocumentKind::Markdown && pane.view.markdown_mode == MarkdownMode::Read)
            }
            Self::Tag(tag) => app.focused_tag() == Some(tag),
            Self::Arm(tool) => match app.focused_document() {
                Some(OpenDocument::Pdf(viewer)) => viewer.tool.get() == Some(tool),
                Some(OpenDocument::Book(book)) => book.tool.get() == Some(tool),
                _ => false,
            },
            Self::Bold => is_armed(app, Format::Bold),
            Self::Italic => is_armed(app, Format::Italic),
            Self::InlineCode => is_armed(app, Format::InlineCode),
            Self::FormulaLibrary => app.settings.with(|settings| settings.notes.formula_library),
            _ => false,
        }
    }
}

/// Whether rich text is open.
pub(super) fn is_rich(app: App) -> bool {
    app.focused_note().is_some_and(Editor::is_rich)
}

fn is_armed(app: App, format: Format) -> bool {
    app.focused_note().is_some_and(|note| note.armed.get() == Some(format))
}

impl App {
    /// Whether the document itself has something to undo.
    pub(super) fn can_undo_in_document(self) -> bool {
        match self.focused_document() {
            Some(OpenDocument::Pdf(viewer)) => {
                let can_undo = viewer.document.info.with(|info| info.as_ref().is_some_and(|info| info.can_undo));
                can_undo || viewer.ink.with(Option::is_some)
            }
            Some(OpenDocument::Note(note)) => note.document.is_writable() && note.can_step().0,
            Some(OpenDocument::Book(book)) => book.can_undo(),
            _ => false,
        }
    }

    pub fn focused_tag(self) -> Option<StatusTag> {
        self.tag_of(&self.focused_path()?)
    }

    fn focused_path(self) -> Option<String> {
        self.session.with(|session| session.focused().filter(|pane| pane.is_file()).map(|pane| pane.path.clone()))
    }
}
