use super::{Emulator, cursor::usual_tab_stops};
use crate::{Line, Style};

/// How the program that is running wants the terminal to behave.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Modes {
    pub application_cursor: bool,
    /// Rows count from the top of the scroll region.
    pub(crate) origin: bool,
    pub(crate) wrap: bool,
    pub(crate) insert: bool,
    pub(crate) new_line: bool,
    pub bracketed_paste: bool,
    pub focus_reports: bool,
    pub mouse: MouseMode,
    pub sgr_mouse: bool,
    /// The wheel moves the cursor where there is no scrollback.
    pub alternate_scroll: bool,
}

impl Default for Modes {
    fn default() -> Self {
        Self {
            application_cursor: false,
            origin: false,
            wrap: true,
            insert: false,
            new_line: false,
            bracketed_paste: false,
            focus_reports: false,
            mouse: MouseMode::Off,
            sgr_mouse: false,
            alternate_scroll: true,
        }
    }
}

/// What a program wants to hear about the mouse.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum MouseMode {
    #[default]
    Off,
    Click,
    Drag,
    Move,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum CursorShape {
    #[default]
    Block,
    Underline,
    Bar,
}

impl Emulator {
    pub(super) fn set_private_mode(&mut self, mode: usize, on: bool) {
        let mouse = |mode| if on { mode } else { MouseMode::Off };
        match mode {
            1 => self.modes.application_cursor = on,
            6 => {
                self.modes.origin = on;
                self.place(0, 0);
            }
            7 => self.modes.wrap = on,
            25 => self.is_cursor_visible = on,
            47 | 1047 => self.set_alternate(on, false),
            1048 if on => self.save_cursor(),
            1048 => self.restore_cursor(),
            1049 => self.set_alternate(on, true),
            1000 => self.modes.mouse = mouse(MouseMode::Click),
            1002 => self.modes.mouse = mouse(MouseMode::Drag),
            1003 => self.modes.mouse = mouse(MouseMode::Move),
            1004 => self.modes.focus_reports = on,
            1006 => self.modes.sgr_mouse = on,
            1007 => self.modes.alternate_scroll = on,
            2004 => self.modes.bracketed_paste = on,
            2026 => self.is_synchronizing = on,
            _ => {}
        }
    }

    pub(super) fn report_mode(&mut self, mode: usize) {
        let state = match mode {
            1 => Some(self.modes.application_cursor),
            7 => Some(self.modes.wrap),
            25 => Some(self.is_cursor_visible),
            1004 => Some(self.modes.focus_reports),
            1006 => Some(self.modes.sgr_mouse),
            1049 => Some(self.is_alternate()),
            2004 => Some(self.modes.bracketed_paste),
            2026 => Some(self.is_synchronizing),
            _ => None,
        };
        let state = state.map_or(0, |on| if on { 1 } else { 2 });
        self.reply(&format!("\x1B[?{mode};{state}$y"));
    }

    /// The second screen that editors and pagers draw on, which leaves the shell's output untouched.
    fn set_alternate(&mut self, on: bool, saving_cursor: bool) {
        if on == self.is_alternate() {
            return;
        }
        if on {
            if saving_cursor {
                self.save_cursor();
            }
            let screen = std::mem::replace(&mut self.screen, vec![Line::default(); self.rows]);
            self.shell = Some((screen, self.saved));
        } else if let Some((screen, saved)) = self.shell.take() {
            (self.screen, self.saved) = (screen, saved);
            if saving_cursor {
                self.restore_cursor();
            }
        }
        (self.scroll_top, self.scroll_bottom) = (0, self.rows - 1);
        self.row = self.row.min(self.rows - 1);
        self.is_past_edge = false;
    }

    pub(super) fn soft_reset(&mut self) {
        self.modes = Modes::default();
        self.style = Style::default();
        (self.draws_lines, self.charset) = ([false; 2], 0);
        self.is_cursor_visible = true;
        self.cursor_shape = CursorShape::Block;
        (self.scroll_top, self.scroll_bottom) = (0, self.rows - 1);
        self.saved = Default::default();
        self.is_synchronizing = false;
    }

    pub(super) fn reset(&mut self) {
        self.set_alternate(false, false);
        self.soft_reset();
        self.erase_display(2);
        self.place(0, 0);
        self.tab_stops = usual_tab_stops();
    }
}
