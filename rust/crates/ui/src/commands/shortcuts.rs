//! Which keys run which command.
//!
//! Command (⌘) becomes Ctrl, Option (⌥) becomes Alt. Two rules cover the rest:
//!
//! * Control and Command together (⌃⌘) become Alt and Shift, because one Ctrl key cannot be both.
//! * GNOME takes Ctrl+Alt with the arrow keys for its own workspaces, so changing the view and
//!   moving tabs have other keys.
//!
//! A browser keeps some keys for itself. Those commands have a second set, which is also the one
//! that is shown there.

use super::{Command, Keys};
use crate::{pdf::Tool, state::App};
use leptos::prelude::*;
use model::{
    document::StatusTag,
    pdf::{MarkupStyle, PageStyle},
    session::SidebarPanel,
    terminal::TerminalPlacement,
};
use web_sys::KeyboardEvent;

const DIGITS: [&str; 9] = ["1", "2", "3", "4", "5", "6", "7", "8", "9"];

impl Command {
    pub const fn keys(self) -> Option<Keys> {
        Some(match self {
            Self::NewWindow => Keys::ctrl("n"),
            Self::NewSoloWindow => Keys::ctrl_shift("n"),
            Self::NewDocument => Keys::ctrl_alt("n"),
            Self::NewGroup => Keys::alt_shift("g"),
            Self::OpenFile => Keys::ctrl("o"),
            Self::OpenWorkspace => Keys::ctrl_shift("o"),
            Self::QuickOpen => Keys::ctrl("t"),
            Self::ReopenClosed => Keys::ctrl_shift("t"),
            Self::Save => Keys::ctrl("s"),
            Self::CloseTab => Keys::ctrl("w"),
            Self::Print => Keys::ctrl("p"),
            Self::Settings => Keys::ctrl(","),
            Self::Undo => Keys::ctrl("z"),
            Self::Redo => Keys::ctrl_shift("z"),
            Self::Find => Keys::ctrl("f"),
            Self::FindInWorkspace => Keys::ctrl_shift("f"),
            Self::FindNext => Keys::ctrl("g"),
            Self::FindPrevious => Keys::ctrl_shift("g"),
            Self::ToggleLeftIsland => Keys::ctrl("b"),
            Self::ToggleRightIsland => Keys::ctrl_alt("b"),
            Self::ToggleTerminal(TerminalPlacement::Bottom) => Keys::ctrl("j"),
            Self::ToggleTerminal(TerminalPlacement::Right) => Keys::ctrl_alt("j"),
            Self::NewTerminalTab => Keys::ctrl_alt("t"),
            Self::PictureInPicture => Keys::alt_shift("p"),
            Self::ToggleFullScreen => Keys::plain("F11"),
            Self::Space(space) => Keys::alt(match space {
                SidebarPanel::Files => "1",
                SidebarPanel::Pages => "2",
                SidebarPanel::Notes => "3",
                SidebarPanel::Sections => "4",
                SidebarPanel::Tabs => "5",
            }),
            Self::GraphView => Keys::ctrl_alt("g").with_shift(),
            Self::SaveAs => Keys::ctrl_shift("s"),
            Self::ExportPdf => Keys::ctrl_shift("e"),
            Self::SplitPane => Keys::ctrl("\\"),
            Self::CloseSplitPane => Keys::ctrl_shift("\\"),
            Self::DarkPages => Keys::alt_shift("d"),
            Self::ZoomIn => Keys::ctrl("+"),
            Self::ZoomOut => Keys::ctrl("-"),
            Self::FitWidth => Keys::ctrl("0"),
            Self::FitWidthAlias => Keys::ctrl_alt("w"),
            Self::FitHeight => Keys::ctrl_alt("0"),
            Self::FitHeightAlias => Keys::ctrl_alt("h"),
            Self::ContentWidth => Keys::alt_shift("w"),
            Self::PreviousViewMode => Keys::alt_shift("ArrowLeft"),
            Self::NextViewMode => Keys::alt_shift("ArrowRight"),
            Self::Back => Keys::ctrl("ArrowLeft"),
            Self::Forward => Keys::ctrl("ArrowRight"),
            Self::Tab(number) => Keys::ctrl(DIGITS[(number - 1) as usize]),
            Self::NextTab => Keys::ctrl("Tab"),
            Self::PreviousTab => Keys::ctrl_shift("Tab"),
            Self::MoveTabLeft => Keys::ctrl_shift("PageUp"),
            Self::MoveTabRight => Keys::ctrl_shift("PageDown"),
            Self::PreviousPage => Keys::ctrl("ArrowUp"),
            Self::NextPage => Keys::ctrl("ArrowDown"),
            Self::RotateLeft => Keys::ctrl("l"),
            Self::RotateRight => Keys::ctrl("r"),
            Self::Tag(StatusTag::Todo) => Keys::ctrl_shift("1"),
            Self::Tag(StatusTag::Doing) => Keys::ctrl_shift("2"),
            Self::Tag(StatusTag::Done) => Keys::ctrl_shift("3"),
            Self::CopyWithSource => Keys::alt_shift("c"),
            Self::Arm(tool) => match tool {
                Tool::Markup(MarkupStyle::Highlight) => Keys::ctrl_shift("h"),
                Tool::Markup(MarkupStyle::Underline) => Keys::ctrl_shift("u"),
                Tool::Markup(MarkupStyle::Strikethrough) => Keys::ctrl_shift("x"),
                Tool::Note => Keys::ctrl_shift("m"),
                Tool::TextBox => Keys::alt_shift("t"),
                Tool::Ink => Keys::ctrl_shift("d"),
                Tool::Eraser => Keys::ctrl("e"),
                Tool::Picture => Keys::ctrl_shift("i"),
                Tool::Signature => Keys::ctrl_alt("g"),
                Tool::Redact => Keys::ctrl_shift("r"),
                Tool::Figure(_) => return None,
            },
            Self::RotatePictureLeft => Keys::ctrl_alt("l"),
            Self::RotatePictureRight => Keys::ctrl_alt("r"),
            Self::AddPage(PageStyle::Ruled) => Keys::ctrl_alt("2"),
            Self::AddPage(PageStyle::Grid) => Keys::ctrl_alt("3"),
            Self::SlideInPages => Keys::ctrl_alt("s"),
            Self::MergePdf => Keys::ctrl_alt("m"),
            Self::DeletePage => Keys::ctrl_alt("Backspace"),
            Self::ToggleReadOnly => Keys::ctrl_shift("p"),
            Self::AutoFormat => Keys::ctrl_alt("f").with_shift(),
            Self::Bold => Keys::ctrl_shift("b"),
            Self::Italic => Keys::ctrl("i"),
            Self::InlineCode => Keys::ctrl_shift("c"),
            Self::Checklist => Keys::ctrl_shift("l"),
            Self::InsertTable => Keys::ctrl_shift("k"),
            Self::Underline => Keys::ctrl("u"),
            Self::Shortcuts => Keys::ctrl("k"),
            Self::NewNote
            | Self::ExitGroup
            | Self::ToggleTools
            | Self::DockTerminal(_)
            | Self::CheckForUpdates
            | Self::SignOut
            | Self::ActualSize
            | Self::ViewMode(_)
            | Self::DisarmTool
            | Self::Ask(_)
            | Self::Thumbnails
            | Self::ImportSignature
            | Self::ExportFlattened
            | Self::ExportRedacted
            | Self::ConvertToMarkdown
            | Self::RecognizeText
            | Self::AddPage(PageStyle::Blank)
            | Self::CodeBlock
            | Self::InsertLink
            | Self::ShowFonts
            | Self::TextColor
            | Self::FormulaLibrary
            | Self::Tour => return None,
        })
    }

    /// For keys that a browser does not hand over to a page. They work in the desktop app as well.
    const fn keys_in_browser(self) -> Option<Keys> {
        match self {
            Self::NewWindow => Some(Keys::alt("n")),
            Self::NewSoloWindow => Some(Keys::alt_shift("n")),
            Self::QuickOpen => Some(Keys::alt("t")),
            Self::ReopenClosed => Some(Keys::alt("r")),
            Self::CloseTab => Some(Keys::alt("w")),
            Self::NextTab => Some(Keys::alt(".")),
            Self::PreviousTab => Some(Keys::alt(",")),
            Self::MoveTabLeft => Some(Keys::alt_shift("PageUp")),
            Self::MoveTabRight => Some(Keys::alt_shift("PageDown")),
            _ => None,
        }
    }

    /// The keys to show, which depends on where the app runs.
    pub fn shown_keys(self, app: App) -> Option<Keys> {
        let is_browser = !app.capabilities.with(|capabilities| capabilities.native_dialogs);
        if let Some(keys) = self.keys_in_browser().filter(|_| is_browser) {
            return Some(keys);
        }
        // Nothing a page does brings these back in a browser.
        if is_browser && matches!(self, Self::Tab(_)) { None } else { self.keys() }
    }

    /// "Graph View (Ctrl+Alt+Shift+G)", for tooltips.
    pub fn hint(self, app: App, title: &str) -> String {
        self.shown_keys(app).map_or_else(|| title.to_owned(), |keys| format!("{title} ({})", keys.label()))
    }

    pub(super) fn is_pressed(self, event: &KeyboardEvent) -> bool {
        self.keys().is_some_and(|keys| keys.matches(event))
            || self.keys_in_browser().is_some_and(|keys| keys.matches(event))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn no_two_commands_share_keys() {
        let all: Vec<Command> = Command::all().collect();
        let keys = |command: Command| command.keys().into_iter().chain(command.keys_in_browser());
        for (index, command) in all.iter().enumerate() {
            for other in all[index + 1..].iter().filter(|other| *other != command) {
                let shared = keys(*command).find(|own| keys(*other).any(|theirs| theirs == *own));
                assert_eq!(shared, None, "{command:?} and {other:?}");
            }
        }
    }

    #[test]
    fn every_command_with_keys_is_in_a_menu_once() {
        let all: Vec<Command> = Command::all().collect();
        let twice = all.iter().enumerate().filter(|(index, command)| all[index + 1..].contains(command));
        let twice: Vec<Command> = twice.map(|(_, command)| *command).collect();
        // Notes and rich text have menus of their own.
        assert_eq!(twice, [Command::Bold, Command::Italic]);
    }
}
