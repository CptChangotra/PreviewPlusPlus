//! `/`, `?`, `n` and `N`.

use crate::sheet::{ESC, Editor};
use vim::{Mode, Search};

#[test]
fn searches_begin_at_the_cursor_and_know_their_direction() {
    let mut editor = Editor::at("one two three", 4);
    editor.press("/nN?nN");
    let at = |is_forward| Search { from: 4, is_forward };
    assert_eq!(editor.sheet.searches, [at(true), at(false)]);
    // After `?`, `n` goes on upwards and `N` goes down.
    assert_eq!(editor.sheet.steps, [at(true), at(false), at(false), at(true)]);
}

#[test]
fn a_selection_stretches_to_the_match() {
    let mut editor = Editor::of("one two three");
    editor.press("v/");
    editor.vim.show_match(&mut editor.sheet, 8..13);
    assert_eq!((editor.selected(), editor.vim.mode()), (0..9, Mode::Visual));
    editor.vim.finish_search();
    assert_eq!(editor.press("d").sheet.text, "hree");

    let mut editor = Editor::at("one two three", 8);
    editor.press("v?");
    editor.vim.show_match(&mut editor.sheet, 4..7);
    assert_eq!(editor.selected(), 4..9);
    assert_eq!(editor.press("o").selected(), 4..9, "the anchor stayed where `v` was typed");
}

#[test]
fn the_cursor_moves_without_a_selection() {
    let mut editor = Editor::of("one two three");
    editor.press("/");
    editor.vim.show_match(&mut editor.sheet, 4..7);
    assert_eq!((editor.selected(), editor.vim.mode()), (4..4, Mode::Normal));
    assert_eq!(editor.press("x").sheet.text, "one wo three");
}

#[test]
fn a_search_can_be_cancelled_until_it_is_confirmed() {
    let mut editor = Editor::of("one two three");
    editor.press("vl/");
    editor.vim.show_match(&mut editor.sheet, 8..13);
    editor.vim.cancel_search(&mut editor.sheet);
    assert_eq!((editor.selected(), editor.vim.mode()), (0..2, Mode::Visual));

    editor.press(ESC).press("/");
    editor.vim.show_match(&mut editor.sheet, 8..13);
    editor.vim.finish_search();
    editor.vim.cancel_search(&mut editor.sheet);
    assert_eq!(editor.selected(), 8..8);

    // Keys in the text end the search as well.
    editor.press("/");
    editor.vim.show_match(&mut editor.sheet, 4..7);
    editor.press("l");
    editor.vim.cancel_search(&mut editor.sheet);
    assert_eq!(editor.selected(), 5..5);
}
