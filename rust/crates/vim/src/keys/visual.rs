//! The keys while something is selected.

use super::{Mode, Vim, first, motions::Answer};
use crate::{page::Page, text::Text};

impl Vim {
    pub(super) fn run_visual(&mut self, page: &mut dyn Page, key: char, after: &str, count: Option<usize>) -> bool {
        let text = Text(page.text());
        if matches!(key, 'i' | 'a') {
            let Some((object, _)) = first(after) else { return false };
            let found = text.object(object, self.cursor, key == 'a').filter(|(range, _)| !range.is_empty());
            if let Some((range, is_linewise)) = found {
                self.anchor = range.start;
                self.cursor = text.before(range.end);
                if is_linewise {
                    self.mode = Mode::VisualLine;
                }
                self.show_selection(page);
            }
            return true;
        }
        if key == 'r' {
            let Some((new, _)) = first(after) else { return false };
            let selected = self.selected(text);
            let filled = page.text()[selected.clone()].chars().map(|old| if old == '\n' { old } else { new });
            let filled: String = filled.collect();
            self.mode = Mode::Normal;
            self.replace(page, selected.clone(), &filled);
            self.go(page, selected.start);
            return true;
        }
        match self.motion(page, key, after, count, self.cursor) {
            Answer::Unfinished => return false,
            Answer::To(None) => return true,
            Answer::To(Some(motion)) => {
                let text = Text(page.text());
                self.cursor = if key == '$' { text.line(motion.target).end } else { motion.target.min(text.len()) };
                if !matches!(key, 'j' | 'k') {
                    self.wanted_column = None;
                }
                self.show_selection(page);
                return true;
            }
            Answer::NoMotion => {}
        }
        // The selection stretches to a match, as with any other motion.
        if !self.search_key(page, key) {
            self.change_selected(page, key);
        }
        true
    }

    fn change_selected(&mut self, page: &mut dyn Page, key: char) {
        let selected = self.selected(Text(page.text()));
        let has_lines = self.mode == Mode::VisualLine;
        match key {
            'v' | 'V' => {
                let mode = if key == 'v' { Mode::Visual } else { Mode::VisualLine };
                if self.mode == mode {
                    return self.leave_visual(page);
                }
                self.mode = mode;
                return self.show_selection(page);
            }
            'o' => {
                std::mem::swap(&mut self.anchor, &mut self.cursor);
                return self.show_selection(page);
            }
            _ if !"dxXDyYcsSCpP><J~uU".contains(key) => return,
            _ => self.mode = Mode::Normal,
        }
        match key {
            'y' | 'Y' => {
                self.copy(page, selected.clone(), has_lines);
                self.go(page, selected.start);
            }
            'c' | 's' | 'S' | 'C' => self.change(page, selected, has_lines),
            'p' | 'P' => {
                let mut new = self.clipboard.clone();
                if has_lines && !new.ends_with('\n') {
                    new.push('\n');
                }
                self.copy(page, selected.clone(), has_lines);
                self.replace(page, selected.clone(), &new);
                let place = Text(page.text()).clamp(selected.start);
                self.go(page, place);
            }
            '>' | '<' => self.indent(page, selected, key == '>'),
            'J' => {
                let lines = page.text()[selected.clone()].lines().count();
                self.cursor = selected.start;
                self.join(page, lines.max(2));
            }
            '~' | 'u' | 'U' => {
                match key {
                    '~' => drop(self.toggle_case(page, selected.clone())),
                    'u' => {
                        let new = page.text()[selected.clone()].to_lowercase();
                        self.replace(page, selected.clone(), &new);
                    }
                    _ => {
                        let new = page.text()[selected.clone()].to_uppercase();
                        self.replace(page, selected.clone(), &new);
                    }
                }
                self.go(page, selected.start);
            }
            _ => self.delete(page, selected, has_lines),
        }
    }
}
