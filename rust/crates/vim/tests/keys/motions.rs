//! Where the cursor goes.

use crate::sheet::{ESC, Editor, check_cursor};

#[test]
fn motions_lead_where_vim_leads() {
    let text = "one two, three\n\nfour five\nsix";
    for (keys, cursor) in [
        ("w", 4),
        ("2w", 7),
        ("W", 4),
        ("e", 2),
        ("2e", 6),
        ("$", 13),
        ("$0", 0),
        ("j", 15),
        ("jj", 16),
        ("2j", 16),
        ("G", 26),
        ("Ggg", 0),
        ("3G", 16),
        ("ft", 4),
        ("tt", 3),
        ("ft;", 9),
        ("ft;,", 4),
        ("wb", 0),
        ("}", 15),
        ("l", 1),
        ("99l", 13),
        ("h", 0),
        ("llj", 15),
        ("5lGk", 16),
        ("$jj", 24),
        ("tt;", 8),
        ("wge", 2),
        ("jj+", 26),
        ("jj\r-", 16),
        ("G{", 15),
        ("wg_", 13),
        ("99999999999999999999j", 26),
    ] {
        check_cursor(text, 0, keys, cursor);
    }
}

#[test]
fn letters_of_several_signs_are_one() {
    let woman = "👩‍💻";
    check_cursor(&format!("{woman}b"), 0, "l", woman.len());
    check_cursor("ä\nöü", 0, "jlk", 0);
    check_cursor("äöü\nabc", 0, "$j", 9);
}

#[test]
fn the_page_scrolls_with_the_cursor() {
    let mut editor = Editor::of("a\nb\nc\nd\ne\nf\ng");
    assert_eq!(editor.ctrl('d').selected(), 4..4);
    assert_eq!(editor.ctrl('f').selected(), 10..10);
    assert_eq!(editor.ctrl('b').ctrl('u').selected(), 0..0);
    assert_eq!(editor.press("v").ctrl('d').selected(), 0..5);
}

#[test]
fn rows_on_the_screen_are_asked_of_the_editor() {
    check_cursor("one two", 0, "gj", 6);
    check_cursor("one two", 5, "gk", 1);
}

#[test]
fn an_unknown_or_unfinished_key_does_no_harm() {
    check_cursor("one two", 2, "gxQZ", 2);
    check_cursor("one two", 0, &format!("2{ESC}w"), 4);
    check_cursor("one two", 0, &format!("d{ESC}w"), 4);
}
