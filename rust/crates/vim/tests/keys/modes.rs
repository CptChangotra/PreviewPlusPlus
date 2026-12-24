//! The modes, and what is done with a selection.

use crate::sheet::{ESC, Editor, check};
use vim::Mode;

#[test]
fn a_selection_is_changed_as_a_whole() {
    for (text, keys, expected) in [
        ("one two", "ved", " two"),
        ("one two", "viwd", " two"),
        ("a\nb\nc", "Vjd", "c"),
        ("abc", "vlU", "ABc"),
        ("one two", "wviwcnew", "one new"),
        ("ab\ncd", "vjrx", "xx\nxd"),
        ("a\nb\nc", "Vj>", "  a\n  b\nc"),
        ("a\nb\nc", "VGJ", "a b c"),
        ("ab cd", "ylwviwp", "ab a"),
        ("a\nb\nc", "yyjVp", "a\na\nc"),
        ("a b\nc", "ylVp", "a\nc"),
        ("a\nb\n\nc", "vipd", "\nc"),
    ] {
        check(text, 0, keys, expected);
    }
}

#[test]
fn modes_begin_and_end() {
    let mut editor = Editor::of("one two");
    editor.press("vl");
    assert_eq!((editor.vim.mode(), editor.selected()), (Mode::Visual, 0..2));
    assert_eq!((editor.press("V").vim.mode(), editor.selected()), (Mode::VisualLine, 0..7));
    assert_eq!((editor.press("V").vim.mode(), editor.selected()), (Mode::Normal, 1..1));
    assert_eq!(editor.press("vb").selected(), 0..2);
    assert_eq!((editor.press(ESC).vim.mode(), editor.selected()), (Mode::Normal, 0..0));
    assert_eq!(editor.vim.block(&editor.sheet), Some(0));
    editor.press("i");
    assert_eq!(editor.vim.block(&editor.sheet), None);
    assert_eq!(editor.vim.mode().title(), "INSERT");
}

#[test]
fn a_selection_of_the_mouse_is_taken_over() {
    let mut editor = Editor::of("one two three");
    editor.sheet.selection = 4..7;
    assert_eq!(editor.press("d").sheet.text, "one  three");
    editor.sheet.selection = 0..3;
    assert_eq!(editor.press("ll").selected(), 0..5);
    editor.sheet.selection = 6..6;
    editor.press("x");
    assert_eq!((editor.sheet.text.as_str(), editor.vim.mode()), ("one  tree", Mode::Normal));
}

#[test]
fn a_selection_to_the_last_line_ends_at_its_first_letter() {
    let mut editor = Editor::of("one\n  two three");
    assert_eq!(editor.press("vG").selected(), 0..7);
    assert_eq!(editor.press("$").selected(), 0..15);
}
