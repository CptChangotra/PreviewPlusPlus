//! Parts that take whole lines: code, boxes, HTML and properties.

use super::{Block, Sheet, words::Item};
use crate::properties;
use highlight::escaped;
use std::ops::Range;

/// Longer code is not coloured.
const MAX_CODE_LINES: usize = 2000;

impl Sheet<'_> {
    /// Shows `html` in place of `lines`.
    pub(super) fn block(&mut self, lines: Range<usize>, class: &'static str, target: usize, html: String) {
        self.blocks.push(Block { lines, class, target, html });
    }

    /// The one look of everything whose source is showing.
    pub(super) fn source(&mut self, lines: Range<usize>) {
        self.filled(lines.clone());
        for line in lines {
            self.class(line, "source-line");
        }
    }

    /// Lines on a common ground.
    fn filled(&mut self, lines: Range<usize>) {
        for line in lines.clone() {
            self.class(line, "filled");
        }
        self.class(lines.start, "filled-top");
        self.class(lines.end - 1, "filled-bottom");
    }

    pub(super) fn code(&mut self, range: &Range<usize>, language: &str, is_fenced: bool, is_touched: bool) {
        let lines = self.lines(range);
        if !is_fenced {
            self.filled(lines.clone());
            for line in lines {
                self.class(line, "code-line");
            }
            return;
        }
        let fences = [lines.start, lines.end - 1];
        let body = self.line(lines.start).end + 1..self.line(lines.end - 1).start;
        let is_empty = self.text[body.start.min(body.end)..body.end].trim().is_empty();
        if is_empty || lines.len() > MAX_CODE_LINES {
            for line in lines {
                self.class(line, "code-line");
            }
            return;
        }
        self.filled(lines.clone());
        for line in lines {
            self.class(line, "code-line");
        }
        for line in fences {
            let fence = self.line(line);
            if is_touched {
                self.add(fence, Item::class("hl-comment"));
            } else {
                self.class(line, "fence");
                self.add(fence, Item::hidden());
            }
        }
        if !is_touched {
            let language = escaped(language);
            self.looks[fences[0]].after = format!(
                "<span class=\"code-tools\" contenteditable=\"false\" data-length=\"0\"><span class=\"code-language\">\
                 {language}</span><button type=\"button\" class=\"copy-code\" title=\"Copy code\" aria-label=\"Copy code\" \
                 tabindex=\"-1\"></button></span>"
            );
        }
        self.colors(body, language);
    }

    pub(super) fn callout(&mut self, range: &Range<usize>, is_touched: bool) {
        let lines = self.lines(range);
        let source = &self.text[range.clone()];
        let html = if is_touched { None } else { self.rendered(source) };
        if let Some(html) = html {
            let target = if lines.len() > 1 { self.line(lines.start + 1).start + 2 } else { range.start };
            return self.block(lines, "callout-block rendered", target, html);
        }
        // An ordinary quote while it is edited, and until the box is there.
        for line in lines {
            let range = self.line(line);
            self.quote(&range, true);
            self.class(line, "of-callout");
        }
    }

    pub(super) fn html(&mut self, range: &Range<usize>, is_touched: bool) {
        let lines = self.lines(range);
        let source = &self.text[range.clone()];
        let html = if is_touched { None } else { self.rendered(source) };
        match html {
            Some(html) => self.block(lines, "html-block rendered", range.start, html),
            None => self.source(lines),
        }
    }

    pub(super) fn properties(&mut self, range: &Range<usize>, is_touched: bool) {
        let lines = self.lines(range);
        match properties::read(&self.text[range.clone()]) {
            Some(rows) if !is_touched => {
                self.block(lines, "properties-block", range.start + 4, properties::html(&rows));
            }
            Some(_) => self.source(lines),
            None => {
                self.source(lines);
                self.add(range.clone(), Item::class("unsupported"));
            }
        }
    }
}
