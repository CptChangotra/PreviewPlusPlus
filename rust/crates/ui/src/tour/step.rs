//! What the tour asks for, step by step (Swift: TutorialStep).

use crate::{
    commands::{Command, Keys},
    pdf::Tool,
    state::{App, OpenDocument, Overlay, Side},
};
use leptos::prelude::*;
use model::{document::DocumentKind, pdf::MarkupStyle, terminal::TerminalPlacement};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Step {
    Welcome,
    Sidebar,
    Tools,
    Highlight,
    Quote,
    Switcher,
    Split,
    Peek,
    Search,
    Graph,
    Picture,
    Terminal,
    Reopen,
    Shortcuts,
    Finish,
}

impl Step {
    const ALL: [Self; 15] = [
        Self::Welcome,
        Self::Sidebar,
        Self::Tools,
        Self::Highlight,
        Self::Quote,
        Self::Switcher,
        Self::Split,
        Self::Peek,
        Self::Search,
        Self::Graph,
        Self::Picture,
        Self::Terminal,
        Self::Reopen,
        Self::Shortcuts,
        Self::Finish,
    ];

    /// The step after or before this one. A browser has no terminal to show.
    pub fn neighbor(self, by: isize, has_terminal: bool) -> Self {
        let steps: Vec<Self> = Self::ALL.into_iter().filter(|step| *step != Self::Terminal || has_terminal).collect();
        let at = steps.iter().position(|step| *step == self).unwrap_or(0);
        at.checked_add_signed(by).and_then(|at| steps.get(at)).copied().unwrap_or(self)
    }

    /// How much of the tour is behind the user, from 0 to 1.
    pub fn progress(self) -> f64 {
        self as u8 as f64 / Self::Finish as u8 as f64
    }

    pub const fn title(self) -> &'static str {
        match self {
            Self::Welcome => "Studying just got easier",
            Self::Sidebar => "Your files, out of the way",
            Self::Tools => "Tools when you need them",
            Self::Highlight => "Highlight without breaking focus",
            Self::Quote => "Quotes that remember their page",
            Self::Split => "Slides and notes, side by side",
            Self::Switcher => "Switch tabs at a glance",
            Self::Peek => "Peek before you open",
            Self::Search => "Find it without digging",
            Self::Graph => "See how your notes connect",
            Self::Picture => "Keep a page in sight",
            Self::Terminal => "A terminal right here",
            Self::Reopen => "Nothing is lost",
            Self::Shortcuts => "Every shortcut, one key away",
            Self::Finish => "You are ready",
        }
    }

    pub fn instruction(self, app: App) -> String {
        let keys = |command: Command| command.shown_keys(app).map(Keys::label).unwrap_or_default();
        // The switcher stays for as long as the first of its keys is held.
        let next = keys(Command::NextTab);
        let (hold, press) = next.split_once('+').unwrap_or(("", &next));
        match self {
            Self::Welcome => "Learn Preview++ by trying it, in a practice workspace with a sample PDF and notes. It \
                 takes about two minutes."
                .into(),
            Self::Sidebar => {
                format!(
                    "Press {} to hide the sidebar. Press it again to bring it back.",
                    keys(Command::ToggleLeftIsland)
                )
            }
            Self::Tools => format!(
                "Press {} to open the tools on the right. Press it again to close them.",
                keys(Command::ToggleRightIsland)
            ),
            Self::Highlight => format!(
                "Press {}, then drag across a sentence in the PDF. The highlighter stays on until you press Esc.",
                keys(Command::Arm(Tool::Markup(MarkupStyle::Highlight)))
            ),
            Self::Quote => format!(
                "Select a sentence and press {}. Click My Notes and paste with Ctrl+V: the link takes you back to the \
                 page.",
                keys(Command::CopyWithSource)
            ),
            Self::Split => format!(
                "Hold {hold}, press {press} until the other file is highlighted, then press S. Or drag its tab to one \
                 side of the page."
            ),
            Self::Switcher => {
                format!("Hold {hold} and press {press} to move between open files. Let go to open the highlighted one.")
            }
            Self::Peek => "Hold Ctrl and hover over Study Tips, in the sidebar or in My Notes.".into(),
            Self::Search => format!(
                "Press {} and type “memory” to search every file here. Press Esc to close.",
                keys(Command::FindInWorkspace)
            ),
            Self::Graph => format!(
                "Press {} to see your notes as a graph of their links. Close it with {} before going on.",
                keys(Command::GraphView),
                keys(Command::CloseTab)
            ),
            Self::Picture => format!(
                "Press {} to float the document in a small window. Press it again to put it back.",
                keys(Command::PictureInPicture)
            ),
            Self::Terminal => format!(
                "Press {} for a terminal on the right. {} puts it below instead.",
                keys(Command::ToggleTerminal(TerminalPlacement::Right)),
                keys(Command::ToggleTerminal(TerminalPlacement::Bottom))
            ),
            Self::Reopen => format!(
                "Close a tab with {}, then bring it back with {}.",
                keys(Command::CloseTab),
                keys(Command::ReopenClosed)
            ),
            Self::Shortcuts => {
                format!("Press {} to see and search every shortcut. Press Esc to close.", keys(Command::Shortcuts))
            }
            Self::Finish => "That is the tour. Take it again any time from Help → Take the Tour.".into(),
        }
    }

    /// What the step's shortcut changes. Another value than the one at its beginning means that
    /// the user has tried it.
    pub fn signal(self, app: App) -> usize {
        let is = |value: bool| usize::from(value);
        match self {
            Self::Welcome | Self::Quote | Self::Peek | Self::Finish => 0,
            Self::Sidebar => is(app.is_island_open(Side::Left)),
            Self::Tools => is(app.are_tools_visible()),
            Self::Highlight => is(match app.focused_document() {
                Some(OpenDocument::Pdf(viewer)) => viewer.tool.get() == Some(Tool::Markup(MarkupStyle::Highlight)),
                _ => false,
            }),
            Self::Split => is(app.session.with(|session| session.tabs.iter().any(|tab| tab.is_split()))),
            Self::Switcher => is(app.switcher.with(Option::is_some)),
            Self::Search => is(app.overlay.with(|overlay| matches!(overlay, Some(Overlay::Search { .. })))),
            Self::Graph => {
                is(app.session.with(|session| session.focused().is_some_and(|pane| pane.kind == DocumentKind::Graph)))
            }
            Self::Picture => is(app.has_floating()),
            Self::Terminal => is(app.is_terminal_visible()),
            Self::Reopen => app.session.with(|session| session.tabs.len()),
            Self::Shortcuts => is(app.overlay.with(|overlay| matches!(overlay, Some(Overlay::Shortcuts)))),
        }
    }

    /// Whether the user has done what the step asks for. `changed` tells if the signal ever was
    /// another one: closing a tab is only half of reopening it.
    pub fn is_done(self, start: usize, now: usize, changed: bool) -> bool {
        if self == Self::Reopen { changed && now == start } else { now != start }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_tour_ends_where_it_should() {
        assert_eq!(Step::Welcome.neighbor(-1, true), Step::Welcome);
        assert_eq!(Step::Finish.neighbor(1, true), Step::Finish);
        assert_eq!(Step::Picture.neighbor(1, true), Step::Terminal);
        assert_eq!(Step::Picture.neighbor(1, false), Step::Reopen);
        assert_eq!(Step::Reopen.neighbor(-1, false), Step::Picture);
        assert_eq!((Step::Welcome.progress(), Step::Finish.progress()), (0.0, 1.0));
    }

    #[test]
    fn a_tab_has_to_come_back() {
        assert!(!Step::Reopen.is_done(2, 1, true));
        assert!(Step::Reopen.is_done(2, 2, true) && !Step::Reopen.is_done(2, 2, false));
        assert!(Step::Sidebar.is_done(1, 0, true) && !Step::Sidebar.is_done(1, 1, true));
    }
}
