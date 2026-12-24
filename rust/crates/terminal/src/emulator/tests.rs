//! Swift: TerminalEmulatorTests.swift.

use super::*;
use crate::{Color, Flags};

fn terminal(columns: usize, rows: usize, output: &str) -> Emulator {
    let mut terminal = Emulator::new(columns, rows);
    terminal.feed(output.as_bytes());
    terminal
}

fn lines(terminal: &Emulator) -> Vec<String> {
    terminal.screen_text().split('\n').map(str::to_owned).collect()
}

fn first_line(columns: usize, output: &str) -> String {
    lines(&terminal(columns, 3, output)).remove(0)
}

#[test]
fn text_wraps_and_keeps_wrapped_lines_together() {
    let terminal = terminal(5, 3, "abcdefgh\r\nx");
    assert_eq!(terminal.screen_text(), "abcdefgh\nx");
    assert!(terminal.line(terminal.screen_start()).unwrap().wraps);
    assert_eq!(terminal.row, 2);
}

#[test]
fn the_cursor_waits_at_the_right_edge() {
    let terminal = terminal(5, 3, "abcde\rX");
    assert_eq!(lines(&terminal)[0], "Xbcde");
    assert_eq!(terminal.row, 0);
}

#[test]
fn moving_erasing_inserting_and_deleting() {
    assert_eq!(first_line(10, "abcdef\x1B[3G\x1B[K"), "ab");
    assert_eq!(first_line(10, "abcdef\x1B[3G\x1B[2P"), "abef");
    assert_eq!(first_line(10, "abcdef\x1B[3G\x1B[2@"), "ab  cdef");
    assert_eq!(lines(&terminal(10, 3, "a\r\nb\r\nc\x1B[2;1H\x1B[L")), ["a", "", "b"]);
    assert_eq!(lines(&terminal(10, 3, "a\r\nb\r\nc\x1B[1;1H\x1B[M")), ["b", "c", ""]);
    assert_eq!(lines(&terminal(10, 3, "a\x1B[3;5Hz\x1B[1J")), ["", "", ""]);
    assert_eq!(first_line(20, "a\tb\x1B[Zc"), "a       c");
}

#[test]
fn a_scroll_region_leaves_the_rest_alone() {
    let terminal = terminal(10, 4, "head\r\n\x1B[2;3r\x1B[2;1Hone\r\ntwo\r\nthree\x1B[4;1Hfoot");
    assert_eq!(lines(&terminal), ["head", "two", "three", "foot"]);
    assert_eq!(terminal.history(), 0);
}

#[test]
fn the_scrollback_is_bounded_and_positions_stay_put() {
    let mut terminal = terminal(10, 2, "");
    for number in 0..7000 {
        terminal.feed(format!("{number}\r\n").as_bytes());
    }
    assert_eq!(terminal.history(), SCROLLBACK);
    let at = |column| Position { line: 6500, column };
    assert_eq!(terminal.text(at(0), at(10)), "6500");
    assert!(terminal.line(3).is_none());
}

#[test]
fn the_second_screen_leaves_the_shell_alone() {
    let mut terminal = terminal(10, 3, "shell\x1B[?1049h\x1B[2J\x1B[Heditor");
    assert!(terminal.is_alternate());
    assert_eq!(lines(&terminal)[0], "editor");
    terminal.feed(b"\x1B[?1049l!");
    assert_eq!(lines(&terminal)[0], "shell!");
}

#[test]
fn resizing_lets_wrapped_text_flow_and_keeps_the_cursor() {
    let mut terminal = terminal(10, 4, "0123456789abcde\r\n$ ls");
    terminal.resize(5, 4);
    let start = Position { line: terminal.first_line(), column: 0 };
    let everything = terminal.text(start, Position { line: terminal.last_line(), column: 5 });
    assert_eq!(everything, "0123456789abcde\n$ ls");
    terminal.resize(20, 4);
    assert_eq!(lines(&terminal)[0], "0123456789abcde");
    terminal.feed(b"!");
    assert_eq!(lines(&terminal)[1], "$ ls!");
    terminal.resize(20, 1);
    assert_eq!(lines(&terminal), ["$ ls!"]);
    terminal.resize(20, 6);
    assert_eq!(lines(&terminal)[0], "0123456789abcde");
}

#[test]
fn resizing_while_an_editor_is_open() {
    let mut terminal = terminal(10, 4, "0123456789ab\x1B[?1049hedit");
    terminal.resize(6, 3);
    terminal.feed(b"\x1B[?1049l");
    assert_eq!(lines(&terminal).concat(), "0123456789ab");
}

#[test]
fn colours_in_every_notation() {
    let output = "\x1B[31ma\x1B[38;5;200mb\x1B[38;2;1;2;3mc\x1B[38:2::4:5:6md\x1B[97;1;4:3me\x1B[0mf\x1B[48;5;9;2mg";
    let terminal = terminal(20, 2, output);
    let styles: Vec<Style> = terminal.screen[0].cells.iter().map(|cell| cell.style).collect();
    assert_eq!(styles[0].foreground, Color::Palette(1));
    assert_eq!(styles[1].foreground, Color::Palette(200));
    assert_eq!(styles[2].foreground, Color::Rgb(1, 2, 3));
    assert_eq!(styles[3].foreground, Color::Rgb(4, 5, 6));
    assert_eq!((styles[4].foreground, styles[4].flags), (Color::Palette(15), Flags::BOLD | Flags::UNDERLINE));
    assert_eq!(styles[5], Style::default());
    assert_eq!((styles[6].background, styles[6].flags), (Color::Palette(9), Flags::FAINT));
}

#[test]
fn wide_characters_and_clusters() {
    let wide = terminal(6, 2, "漢e\u{301}👩\u{200D}💻x");
    let cells = &wide.screen[0].cells;
    assert_eq!(cells.iter().map(|cell| cell.width).collect::<Vec<_>>(), [2, 0, 1, 2, 0, 1]);
    assert_eq!(wide.text_of(cells[2]), "e\u{301}");
    assert_eq!(wide.text_of(cells[3]), "👩\u{200D}💻");
    assert_eq!(first_line(6, "漢\x1B[2GX"), " X");
}

#[test]
fn bytes_cut_anywhere_give_the_same_screen() {
    let output = "h\x1B[1;32mé漢\x1B]0;title\x1B\\\x1B[2;2Hok\x1B]2;second\x07";
    let mut pieces = terminal(20, 5, "");
    output.bytes().for_each(|byte| drop(pieces.feed(&[byte])));
    assert_eq!(pieces.screen_text(), terminal(20, 5, output).screen_text());
    assert_eq!(pieces.title(), "second");
}

#[test]
fn invalid_bytes_and_unknown_sequences_do_not_disturb_text() {
    let mut terminal = terminal(20, 5, "");
    terminal.feed(&[0x61, 0xFF, 0xC3, 0x62]);
    terminal.feed(b"\x1B[>1u\x1B[<u\x1B[?5000h\x1BP+q544e\x1B\\\x1B_x\x1B\\c");
    assert_eq!(lines(&terminal)[0], "a\u{FFFD}\u{FFFD}bc");
}

#[test]
fn questions_are_answered_once() {
    let reply = |question: &str| String::from_utf8(Emulator::new(20, 5).feed(question.as_bytes()).replies).unwrap();
    assert_eq!(reply("ab\x1B[6n"), "\x1B[1;3R");
    assert_eq!(reply("\x1B[5n"), "\x1B[0n");
    assert_eq!(reply("\x1B[c"), "\x1B[?62;22c");
    assert_eq!(reply("\x1B[?2026$p"), "\x1B[?2026;2$y");
    assert_eq!(reply("\x1B]11;?\x07"), "\x1B]11;rgb:1e1e/1e1e/1e1e\x1B\\");

    let mut terminal = Emulator::new(20, 1);
    let first = terminal.feed(b"ab\x07\x1B[6n");
    assert_eq!(first, Effects { replies: b"\x1B[1;3R".into(), bell: true });
    assert_eq!(terminal.feed(b"c"), Effects::default());
    assert_eq!(terminal.screen_text(), "abc");
}

#[test]
fn line_drawing_and_repeating() {
    assert_eq!(first_line(10, "\x1B(0lqk\x1B(Bq"), "┌─┐q");
    assert_eq!(first_line(10, "a\x1B[3b"), "aaaa");
}

#[test]
fn clearing_keeps_the_prompt() {
    let mut terminal = terminal(10, 3, "a\r\nb\r\nc\r\n$ x");
    terminal.clear();
    assert_eq!(lines(&terminal), ["$ x", "", ""]);
    assert_eq!((terminal.history(), terminal.row), (0, 0));
}

#[test]
fn the_shell_reports_its_folder() {
    let at = |address: &str| terminal(9, 2, &format!("\x1B]7;{address}\x07")).working_directory;
    assert_eq!(at("file://computer/home/a%20b/%C3%BC").as_deref(), Some("/home/a b/ü"));
    assert_eq!(at("file:///tmp").as_deref(), Some("/tmp"));
    assert_eq!(at("https://a.b/c"), None);
    assert_eq!(at("file:///100%"), None);
}

/// Random bytes must never move the cursor off the grid or crash.
#[test]
fn garbage_is_safe() {
    let interesting = "\x1B[;0123456789?HJKLMPX@rhlmST\r\n\t\x08a漢".as_bytes();
    // Always the same numbers, so that a failure can be repeated.
    let mut seed = 0x2545_F491_4F6C_DD1D_u64;
    let mut random = move |below: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed >> 16) as usize % below
    };
    let mut terminal = terminal(12, 6, "");
    for round in 0..3000 {
        let garbage: Vec<u8> = (0..400)
            .map(|_| if random(2) == 0 { interesting[random(interesting.len())] } else { random(256) as u8 })
            .collect();
        terminal.feed(&garbage);
        if round % 10 == 0 {
            terminal.resize(2 + random(39), 1 + random(20));
        }
        assert!(terminal.row < terminal.rows && terminal.column < terminal.columns);
        assert_eq!(terminal.screen.len(), terminal.rows);
        assert!(terminal.screen.iter().all(|line| line.cells.len() <= terminal.columns));
        terminal.screen_text();
    }
}
