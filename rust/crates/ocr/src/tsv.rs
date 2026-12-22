//! Tesseract's table of recognised words.

use model::pdf::{Rect, TextLine, Word};

/// Below this, "words" are mostly specks and lines.
const MIN_CONFIDENCE: f64 = 30.0;

pub fn parse(table: &str, scale: f64) -> Vec<TextLine> {
    let mut lines: Vec<TextLine> = Vec::new();
    let mut current = None;
    for row in table.lines().skip(1) {
        // level page block paragraph line word left top width height confidence text
        let cells: Vec<&str> = row.splitn(12, '\t').collect();
        let [_, _, block, paragraph, line, _, left, top, width, height, confidence, text] = cells[..] else { continue };
        let number = |cell: &str| cell.parse::<f64>().unwrap_or(-1.0);
        if number(confidence) < MIN_CONFIDENCE || text.trim().is_empty() {
            continue;
        }
        let word = Word {
            text: text.trim().to_owned(),
            bounds: Rect {
                x: number(left) / scale,
                y: number(top) / scale,
                width: number(width) / scale,
                height: number(height) / scale,
            },
        };
        let position = Some((block.to_owned(), paragraph.to_owned(), line.to_owned()));
        if position != current {
            lines.push(TextLine { words: Vec::new() });
            current = position;
        }
        if let Some(line) = lines.last_mut() {
            line.words.push(word);
        }
    }
    lines
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn groups_words_into_lines_and_drops_noise() {
        let table = "level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n\
                     4\t1\t1\t1\t1\t0\t0\t0\t9\t9\t-1\t\n\
                     5\t1\t1\t1\t1\t1\t20\t40\t60\t10\t96.5\tLinear\n\
                     5\t1\t1\t1\t1\t2\t90\t40\t60\t10\t91\tAlgebra\n\
                     5\t1\t1\t1\t2\t1\t20\t60\t60\t10\t12\t|~\n\
                     5\t1\t1\t1\t3\t1\t20\t80\t60\t10\t88\tEnd\n";
        let lines = parse(table, 2.0);
        assert_eq!(lines.iter().map(TextLine::text).collect::<Vec<_>>(), ["Linear Algebra", "End"]);
        assert_eq!(lines[0].words[0].bounds, Rect { x: 10.0, y: 20.0, width: 30.0, height: 5.0 });
    }
}
