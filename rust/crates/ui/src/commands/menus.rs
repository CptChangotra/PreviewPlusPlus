//! The menu bar. A Mac shows it at the top of the screen, here it hangs below the menu button.

use super::{
    Command::{self, *},
    availability::is_rich,
};
use crate::{pdf::Tool, state::App};
use model::{
    ask::AskSite,
    document::StatusTag,
    pdf::{Figure, MarkupStyle, PageStyle},
    session::{PdfLayout, SidebarPanel},
    terminal::TerminalPlacement,
};

pub struct MenuGroup {
    pub title: &'static str,
    pub entries: &'static [MenuEntry],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum MenuEntry {
    Do(Command),
    /// A choice, in a menu of its own.
    Choose(&'static str, &'static [Command]),
    Line,
}

impl MenuGroup {
    /// The menu for notes makes room for the one for rich text.
    pub fn is_offered(&self, app: App) -> bool {
        match self.title {
            "Markdown" => !is_rich(app),
            "Rich Text" => is_rich(app),
            _ => true,
        }
    }
}

impl MenuEntry {
    pub const fn command(&self) -> Option<Command> {
        match self {
            Self::Do(command) => Some(*command),
            Self::Choose(..) | Self::Line => None,
        }
    }
}

use MenuEntry::{Choose, Do, Line};

pub static MENUS: &[MenuGroup] = &[
    MenuGroup {
        title: "File",
        entries: &[
            Do(NewWindow),
            Do(NewSoloWindow),
            Do(NewDocument),
            Do(NewNote),
            Do(OpenFile),
            Do(OpenWorkspace),
            Line,
            Do(QuickOpen),
            Do(ReopenClosed),
            Do(NewGroup),
            Do(ExitGroup),
            Line,
            Do(Save),
            Do(SaveAs),
            Do(ExportPdf),
            Do(ConvertToMarkdown),
            Line,
            Do(CloseTab),
            Line,
            Do(Print),
            Line,
            Do(Settings),
            Do(CheckForUpdates),
            Do(SignOut),
        ],
    },
    MenuGroup {
        title: "Edit",
        entries: &[Do(Undo), Do(Redo), Line, Do(Find), Do(FindInWorkspace), Do(FindNext), Do(FindPrevious)],
    },
    MenuGroup {
        title: "View",
        entries: &[
            Do(DarkPages),
            Line,
            Do(ZoomIn),
            Do(ZoomOut),
            Do(FitWidth),
            Do(FitHeight),
            Do(ActualSize),
            Do(ContentWidth),
            Line,
            Do(PreviousViewMode),
            Do(NextViewMode),
            Do(ViewMode(PdfLayout::Single)),
            Do(ViewMode(PdfLayout::Continuous)),
            Do(ViewMode(PdfLayout::TwoPages)),
            Do(ViewMode(PdfLayout::TwoPagesContinuous)),
            Line,
            Do(Back),
            Do(Forward),
            Do(PreviousPage),
            Do(NextPage),
            Line,
            Do(RotateLeft),
            Do(RotateRight),
            Line,
            Do(Tag(StatusTag::Todo)),
            Do(Tag(StatusTag::Doing)),
            Do(Tag(StatusTag::Done)),
            Line,
            Do(DisarmTool),
            Do(Ask(AskSite::ChatGpt)),
            Do(Ask(AskSite::Claude)),
            Do(Ask(AskSite::Gemini)),
            Line,
            Do(ToggleFullScreen),
        ],
    },
    MenuGroup {
        title: "Panes",
        entries: &[
            Do(ToggleLeftIsland),
            Do(ToggleRightIsland),
            Do(ToggleTerminal(TerminalPlacement::Bottom)),
            Do(ToggleTerminal(TerminalPlacement::Right)),
            Choose(
                "Terminal Position",
                &[DockTerminal(TerminalPlacement::Right), DockTerminal(TerminalPlacement::Bottom)],
            ),
            Do(NewTerminalTab),
            Do(PictureInPicture),
            Do(Thumbnails),
            Line,
            Do(Space(SidebarPanel::Files)),
            Do(Space(SidebarPanel::Pages)),
            Do(Space(SidebarPanel::Notes)),
            Do(Space(SidebarPanel::Sections)),
            Do(Space(SidebarPanel::Tabs)),
            Line,
            Do(GraphView),
            Line,
            Do(SplitPane),
            Do(CloseSplitPane),
        ],
    },
    MenuGroup {
        title: "PDF Tools",
        entries: &[
            Do(CopyWithSource),
            Line,
            Do(Arm(Tool::Markup(MarkupStyle::Highlight))),
            Do(Arm(Tool::Markup(MarkupStyle::Underline))),
            Do(Arm(Tool::Markup(MarkupStyle::Strikethrough))),
            Line,
            Do(Arm(Tool::Note)),
            Do(Arm(Tool::TextBox)),
            Do(Arm(Tool::Ink)),
            Choose(
                "Shapes",
                &[
                    Arm(Tool::Figure(Figure::Rectangle)),
                    Arm(Tool::Figure(Figure::Ellipse)),
                    Arm(Tool::Figure(Figure::Line)),
                    Arm(Tool::Figure(Figure::Arrow)),
                ],
            ),
            Do(Arm(Tool::Eraser)),
            Do(ExportFlattened),
            Do(Arm(Tool::Redact)),
            Do(ExportRedacted),
            Do(Arm(Tool::Signature)),
            Do(ImportSignature),
            Do(RecognizeText),
            Line,
            Do(Arm(Tool::Picture)),
            Do(RotatePictureLeft),
            Do(RotatePictureRight),
            Do(AddPage(PageStyle::Blank)),
            Do(AddPage(PageStyle::Ruled)),
            Do(AddPage(PageStyle::Grid)),
            Do(SlideInPages),
            Do(MergePdf),
            Line,
            Do(DeletePage),
        ],
    },
    MenuGroup {
        title: "Markdown",
        entries: &[
            Do(ToggleReadOnly),
            Do(AutoFormat),
            Line,
            Do(Bold),
            Do(Italic),
            Do(InlineCode),
            Do(CodeBlock),
            Do(InsertLink),
            Line,
            Do(Checklist),
            Do(InsertTable),
            Do(FormulaLibrary),
        ],
    },
    MenuGroup {
        title: "Rich Text",
        entries: &[Do(Bold), Do(Italic), Do(Underline), Line, Do(ShowFonts), Do(TextColor)],
    },
    MenuGroup { title: "Window", entries: &[Do(NextTab), Do(PreviousTab), Do(MoveTabLeft), Do(MoveTabRight)] },
    MenuGroup { title: "Help", entries: &[Do(Shortcuts), Do(Tour), Do(FitWidthAlias), Do(FitHeightAlias)] },
];
