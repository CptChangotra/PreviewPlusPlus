//! What becomes of the text.

use crate::sheet::{ESC, Editor, check, check_cursor};

#[test]
fn operators_take_motions_counts_and_objects() {
    for (text, at, keys, expected) in [
        ("one two three", 0, "dw", "two three"),
        ("one two three", 0, "2dw", "three"),
        ("one two three", 0, "d2w", "three"),
        ("one two", 4, "dw", "one "),
        ("one two\nnext", 4, "dw", "one \nnext"),
        ("one two three", 0, "de", " two three"),
        ("one two three", 4, "d$", "one "),
        ("one two three", 4, "D", "one "),
        ("a\nb\nc", 0, "dd", "b\nc"),
        ("a\nb\nc", 4, "dd", "a\nb"),
        ("a\nb\nc", 0, "2dd", "c"),
        ("a\nb\nc", 0, "dj", "c"),
        ("a\nb\nc", 2, "dG", "a"),
        ("f(a, b)", 3, "di(", "f()"),
        ("f(a, b)", 3, "da(", "f"),
        ("say **bold** now", 7, "di*", "say **** now"),
        ("say **bold** now", 7, "da*", "say  now"),
        ("one two three", 5, "daw", "one three"),
        ("one two three", 5, "diw", "one  three"),
        ("a\nb\n\nc", 0, "dap", "c"),
        ("a, b", 0, "dt,", ", b"),
        ("a, b", 0, "df,", " b"),
        ("(a b) c", 0, "d%", " c"),
        ("one two", 4, "dgg", ""),
        ("one two", 0, "dx", "one two"),
    ] {
        check(text, at, keys, expected);
    }
    check_cursor("a\nb\nc", 4, "dd", 2);
    check("say \"it\" now", 5, &format!("ci\"x{ESC}"), "say \"x\" now");
}

#[test]
fn text_is_written_and_replaced() {
    for (text, at, keys, expected) in [
        ("one two", 0, "cwnew", "new two"),
        ("a b c", 0, "cwx", "x b c"),
        ("a b c", 0, "2cwx", "x c"),
        ("one two", 2, "cwx", "onx two"),
        ("one two", 0, "ccnew", "new"),
        ("  one\nb", 3, "ccnew", "  new\nb"),
        ("ab", 0, "ix", "xab"),
        ("ab", 0, "ax", "axb"),
        ("ab", 0, "Ax", "abx"),
        ("  ab", 3, "Ix", "  xab"),
        ("ab", 0, "ox", "ab\nx"),
        ("ab", 0, "Ox", "x\nab"),
        ("  ab", 0, "Ox", "  x\n  ab"),
        ("ab", 0, "sx", "xb"),
        ("ab cd", 1, "Cx", "ax"),
    ] {
        check(text, at, &format!("{keys}{ESC}"), expected);
    }
    check_cursor("one two", 0, &format!("cwnew{ESC}"), 2);
    check_cursor("ab", 0, &format!("ix{ESC}"), 0);
}

#[test]
fn letters_and_lines_change() {
    for (text, at, keys, expected) in [
        ("abc", 0, "x", "bc"),
        ("abc", 0, "3x", ""),
        ("abc", 2, "X", "ac"),
        ("abc", 0, "rz", "zbc"),
        ("abc", 0, "2rz", "zzc"),
        ("abc", 0, "~~", "ABc"),
        ("straße", 0, "7~", "STRASSE"),
        ("a\nb", 0, "J", "a b"),
        ("a\n  b\nc", 0, "3J", "a b c"),
        ("a", 0, ">>", "  a"),
        ("\ta\n   b", 0, "2<<", "a\n b"),
        ("a\nb\nc", 0, "ddp", "b\na\nc"),
        ("a\nb\nc", 0, "ddGp", "b\nc\na"),
        ("a\nb", 0, "yyp", "a\na\nb"),
        ("a\nb", 0, "yyP", "a\na\nb"),
        ("a\nb", 0, "yy2p", "a\na\na\nb"),
        ("ab", 0, "xp", "ba"),
    ] {
        check(text, at, keys, expected);
    }
    check_cursor("abc", 0, "rz", 0);
    check_cursor("abc", 0, "~~", 2);
}

#[test]
fn a_dot_does_it_again() {
    check("one two three", 0, &format!("cwx{ESC}w."), "x x three");
    check("one two three", 0, "dw.", "three");
    check("a\nb\nc", 0, &format!("A!{ESC}j.j."), "a!\nb!\nc!");
    check("ab", 0, "yl..", "ab");
    check("ab", 0, "ylp..", "aaaab");
}

#[test]
fn edges_of_the_text_and_composed_letters_are_safe() {
    for keys in [
        "dd", "x", "dw", "D", "p", "J", "~", "G", "gg", "w", "b", "e", "$", "}", "{", "%", "diw", "dip", "vd", "Vd",
        "j", "k", ">>", ".", "u", ";", "X", "yy", "yyp", "cw", "ge", "vip", "v$d", "vGd", "di(", "da\"", "rx", "vrx",
        "I", "O",
    ] {
        for (text, before) in
            [("", ""), ("a\n", "G"), ("ä\n\nü", ""), ("ä\n\nü", "j"), ("ä\n\nü", "G$"), ("👩‍💻 (é)", "$")]
        {
            Editor::of(text).press(before).press(keys).press(ESC).press("hjkl");
        }
    }
    check("👩‍💻b", 0, "x", "b");
    check("e\u{301}b", 0, "lx", "e\u{301}");
}

#[test]
fn undo_goes_back_step_by_step() {
    let mut editor = Editor::of("one two three");
    assert_eq!(editor.press("dwdw").sheet.text, "three");
    assert_eq!(editor.press("u").sheet.text, "two three");
    assert_eq!(editor.press("u").sheet.text, "one two three");
    assert_eq!(editor.ctrl('r').sheet.text, "two three");
}

#[test]
fn the_clipboard_is_shared_with_other_apps() {
    let mut editor = Editor::of("one two");
    editor.press("yw");
    assert_eq!(editor.sheet.clipboard, "one ");
    editor.sheet.clipboard = "X".to_owned();
    assert_eq!(editor.press("P").sheet.text, "Xone two");
}

#[test]
fn text_for_reading_is_never_changed() {
    let mut editor = Editor::of("one two");
    editor.sheet.is_read_only = true;
    editor.press("wyw");
    assert_eq!((editor.sheet.clipboard.as_str(), editor.sheet.refused), ("two", 0));
    editor.press("dwxddpcwrxJ>>oOi");
    assert_eq!(editor.sheet.text, "one two");
    assert_eq!(editor.vim.mode(), vim::Mode::Normal);
    assert!(editor.sheet.refused > 0);
}
