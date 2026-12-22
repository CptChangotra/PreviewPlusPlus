//! `\begin{…}`, and the rows and cells inside.

use super::{
    Problem, Reader,
    content::length,
    formula::Context,
    similar::environment_like,
    structure::braced_name,
    token::{Token, tokens},
};
use crate::knowledge::{Columns, environment};
use std::ops::Range;

struct Row {
    range: Range<usize>,
    cells: usize,
    is_blank: bool,
}

impl<'a> Reader<'a> {
    /// `span` is the `\begin`. Returns where the `\end{…}` ends.
    pub fn environment(&mut self, span: Range<usize>, end: usize, context: Context<'a>) -> usize {
        let Some(name) = braced_name(self.source, span.end).filter(|name| name.end < end) else {
            let message = "\\begin needs the name of what begins, such as \\begin{cases}.";
            self.problems.push(Problem::error(span.clone(), message));
            return span.end;
        };
        let start = name.end + 1;
        let label = &self.source[name.clone()];
        let close = self.structure.end(span.start).unwrap_or(end).min(end);
        let after = braced_name(self.source, close + "\\end".len()).map_or(end, |name| (name.end + 1).min(end));
        if self.macros.has_environment(label) {
            return after;
        }
        let Some(known) = environment(label) else {
            self.unknown_environment(name, close);
            return after;
        };
        let at =
            self.parts(&format!("begin{{{label}}}"), known.parts, span.start..start, start, close, context.deeper());
        let inside = Context { environment: label, ..context };
        match known.columns {
            Columns::Special => {}
            Columns::None if label == "prooftree" => self.proof(at..close, inside.deeper()),
            Columns::None => self.formula(at..close, inside.deeper()),
            columns => self.rows(at..close, columns, Some(label), inside),
        }
        self.remember(span.start..after, context);
        after
    }

    fn unknown_environment(&mut self, name: Range<usize>, close: usize) {
        let label = &self.source[name.clone()];
        let problem = match environment_like(label) {
            Some(meant) => {
                let message = format!("There is no {label} to begin. Did you mean {meant}?");
                let problem = Problem::error(name.clone(), message);
                // Both the beginning and the end have to change.
                match braced_name(self.source, (close + "\\end".len()).min(self.source.len())) {
                    Some(end) => {
                        let text = format!("{meant}{}{meant}", &self.source[name.end..end.start]);
                        problem.fix(format!("Write {meant}"), name.start..end.end, text)
                    }
                    None => problem.fix(format!("Write {meant}"), name, meant),
                }
            }
            None => Problem::error(name.clone(), format!("There is no {label} to begin.")),
        };
        self.problems.push(problem);
    }

    /// Every step needs as many finished branches as its name says.
    fn proof(&mut self, range: Range<usize>, context: Context<'a>) {
        let mut branches = 0;
        for (found, span) in tokens(self.source, range.clone()).collect::<Vec<_>>() {
            let needed = match found {
                Token::Command("AxiomC" | "AXC") => 0,
                Token::Command("UnaryInfC" | "UIC") => 1,
                Token::Command("BinaryInfC" | "BIC") => 2,
                Token::Command("TrinaryInfC" | "TIC") => 3,
                Token::Command("QuaternaryInfC") => 4,
                Token::Command("QuinaryInfC") => 5,
                _ => continue,
            };
            if branches < needed {
                let name = &self.source[span.clone()];
                let message =
                    format!("{name} joins {needed} branches, but only {branches} are open. Add an \\AxiomC before it.");
                self.problems.push(Problem::error(span, message));
                break;
            }
            branches = branches - needed + 1;
        }
        self.formula(range, context);
    }

    /// Divides `range` at `&` and `\\` and reads the cells.
    pub fn rows(&mut self, range: Range<usize>, columns: Columns, label: Option<&str>, context: Context<'a>) {
        let context = Context { in_table: true, in_brackets: false, is_upright: false, ..context }.deeper();
        let mut rows: Vec<Row> = Vec::new();
        let (mut row, mut cell, mut cells) = (range.start, range.start, 1);
        let mut at = range.start;
        // Whether something other than lines stands in the row already.
        let mut has_content = false;
        let outer_labels = self.labels;
        let has_numbers = label.is_some_and(|label| label.contains("align") || label.starts_with("gather"));
        while let Some((found, span)) = self.next(at, range.end) {
            at = span.end;
            match found {
                Token::Column => {
                    self.cell(cell..span.start, context);
                    (cell, cells, has_content) = (span.end, cells + 1, true);
                }
                Token::Command("\\" | "cr" | "newline") => {
                    self.cell(cell..span.start, context);
                    let is_blank = cells == 1 && self.is_blank(&(cell..span.start));
                    rows.push(Row { range: row..span.start, cells, is_blank });
                    if has_numbers {
                        self.labels = [0; 2];
                    }
                    at = self.row_end(span.end, range.end);
                    (row, cell, cells, has_content) = (at, at, 1, false);
                }
                Token::Command(line @ ("hline" | "hdashline")) => {
                    if has_content {
                        let message = format!("\\{line} has to be the first thing in a row, right after \\\\.");
                        self.problems.push(Problem::error(span, message));
                    }
                }
                Token::Open | Token::Command("left" | "begin") => {
                    has_content = true;
                    if let Some(end) = self.structure.end(span.start) {
                        at = end.clamp(at, range.end);
                    }
                }
                Token::Space | Token::Comment => {}
                _ => has_content = true,
            }
        }
        self.cell(cell..range.end, context);
        let is_blank = cells == 1 && !has_content;
        rows.push(Row { range: row..range.end, cells, is_blank });
        if has_numbers {
            self.labels = outer_labels;
        }
        self.count_columns(&rows, columns, label);
    }

    /// Steps over the `*` and `[2pt]` that can follow `\\`.
    fn row_end(&mut self, mut at: usize, end: usize) -> usize {
        if let Some((Token::Char('*'), star)) = self.next(at, end) {
            at = star.end;
        }
        let Some((Token::Char('['), open)) = self.next(at, end) else { return at };
        let Some(close) = self.square_end(open.end, end) else {
            let message =
                "This [ right after \\\\ starts a distance and is not closed. For a real bracket, put {} before it.";
            self.problems.push(Problem::error(open.clone(), message).fix("Write {}[", open.clone(), "{}["));
            return open.end;
        };
        let text = self.source[open.end..close].trim();
        if !text.is_empty() && length(text) != Some(text.len()) {
            let message = "Square brackets right after \\\\ hold a distance, such as [2pt]. For real brackets, put {} before them.";
            self.problems.push(Problem::error(open.start..close + 1, message).fix("Write {}[", open, "{}["));
        }
        close + 1
    }

    fn cell(&mut self, range: Range<usize>, context: Context<'a>) {
        let text = &self.source[range.clone()];
        let trimmed =
            range.start + text.len() - text.trim_start().len()..range.end - text.len() + text.trim_end().len();
        self.place(if text.trim().is_empty() { range.clone() } else { trimmed }, crate::knowledge::Type::Formula, true);
        self.formula(range, context);
    }

    fn count_columns(&mut self, rows: &[Row], columns: Columns, label: Option<&str>) {
        let rows = rows.iter().filter(|row| !row.is_blank);
        let label = label.unwrap_or("this");
        match columns {
            Columns::AtMost(most) => {
                for row in rows.filter(|row| row.cells > most) {
                    let range = trimmed(self.source, &row.range);
                    let cells = if most == 1 { "one column".to_owned() } else { format!("{most} columns") };
                    let message = format!("{label} has {cells}, but this row has {} cells.", row.cells);
                    // MathJax only insists on it here.
                    let is_strict = label.starts_with("multline");
                    self.problems.push(if is_strict {
                        Problem::error(range, message)
                    } else {
                        Problem::hint(range, message)
                    });
                }
            }
            Columns::Even => {
                let rows: Vec<&Row> = rows.collect();
                let Some(most) = rows.iter().map(|row| row.cells).max() else { return };
                for row in rows.iter().filter(|row| row.cells < most) {
                    let range = trimmed(self.source, &row.range);
                    let count = if row.cells == 1 { "1 cell".to_owned() } else { format!("{} cells", row.cells) };
                    let message = format!("This row has {count}, but another one has {most}.");
                    let end = range.end..range.end;
                    self.problems.push(Problem::hint(range, message).fix(
                        "Add cells",
                        end,
                        " & ".repeat(most - row.cells),
                    ));
                }
            }
            Columns::Any | Columns::Given | Columns::None | Columns::Special => {}
        }
    }

    /// `cc|r`
    pub fn column_letters(&mut self, range: Range<usize>) {
        let text = &self.source[range.clone()];
        let is_simple = |c: char| "lcr|: ".contains(c);
        // Longer forms, such as p{3cm}, have rules of their own.
        if !text.contains(['{', '@', '!', '*', '>', '<']) && !text.chars().all(is_simple) {
            let message = "The columns are described with l, c and r, for left, centred and right. A | draws a line.";
            self.problems.push(Problem::hint(range, message));
        }
    }
}

fn trimmed(source: &str, range: &Range<usize>) -> Range<usize> {
    let text = &source[range.clone()];
    let start = range.start + text.len() - text.trim_start().len();
    start..start + text.trim().len()
}
