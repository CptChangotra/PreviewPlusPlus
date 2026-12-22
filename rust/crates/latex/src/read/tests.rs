//! What the checker says about whole formulas.

use super::*;
use crate::generate::insert;

const CORRECT: &str = include_str!("../../examples/formulas.txt");

fn problems(source: &str) -> Vec<Problem> {
    let reading = read(source, &Macros::default());
    reading.problems.into_iter().filter(|problem| problem.severity != Severity::Gap).collect()
}

/// The formula after pressing "Fix" for its first problem.
fn fixed(source: &str) -> String {
    let found = problems(source);
    let fix = found[0].fix.as_ref().unwrap_or_else(|| panic!("no fix for {source}: {found:?}"));
    format!("{}{}{}", &source[..fix.range.start], fix.text, &source[fix.range.end..])
}

#[test]
fn correct_formulas_have_no_problems() {
    for source in CORRECT.lines() {
        assert_eq!(problems(source), [], "{source}");
    }
    for source in [
        r"\frac12 \sqrt\frac{a}{b} x^\frac{1}{2} a_1^2 f''(x) x'^2 \sum_a^{b}'",
        r"\begin{aligned} \begin{cases} a & b \\ c & d \end{cases} \\[1ex] &= \{ x \} \end{aligned}",
        r"\begin{align} a &= b \tag{1} \\ c &= d \tag{2} \end{align}",
        r"\text{100\% of $x_1$, or 5% of \textbf{all}} \quad \mathrm{max} \operatorname{sin}",
        "x %\n + y",
        r"n!=n(n-1)! \kern3pt \hspace{-1.5em} \ce{A#B} \genfrac{}{}{0pt}{}{a}{b}",
    ] {
        assert_eq!(problems(source), [], "{source}");
    }
}

#[test]
fn says_what_is_wrong() {
    for (source, message) in [
        (r"\farc{a}{b}", r"There is no \farc. Did you mean \frac?"),
        (r"\frac{a}", r"\frac needs 2 parts in { }: top and bottom. The bottom is missing."),
        (r"\sqrt", r"\sqrt needs something after it, in { }."),
        (r"x^", "There is no exponent after ^."),
        (r"x^2^3", "Two exponents follow each other. Show with { } what belongs together: a^{b^c}."),
        (r"x_1_2", "Two indexes follow each other. Show with { } what belongs together: a_{b_c}."),
        (r"{a", "This { is not closed. A } is missing."),
        (r"\left( a", r"This \left has no \right. Brackets that grow come in pairs."),
        (r"\left a \right)", r"\left needs a bracket right after it, or a dot for none."),
        (r"\middle| a", r"\middle only works between \left and \right."),
        (
            r"a & b",
            r"& separates the cells of a table and only works in one, such as a matrix. For the sign itself, write \&.",
        ),
        (r"\text{a_1}", r"_ makes an index, which only works in formulas. For the sign itself, write \_."),
        (r"\text{\alpha}", r"\alpha is for formulas. Among words it needs dollar signs: $\alpha$."),
        (r"\hspace{3}", "The width needs a number and a unit, such as 1em or 5mm."),
        (r"\hat\sqrt{2}", r"Put { } around this, so that all of it belongs to \hat."),
        (r"a^\sin", "Put { } around this, so that all of it belongs to ^."),
        (r"\int_a^b'", "A dash after an exponent does not work. Write the dash first: x'^{2}."),
        (r"x\limits_a", r"\limits only works right after an operator such as \sum or \int."),
        (r"\hline", r"\hline only works inside a table, such as a matrix or array."),
        (r"\begin{matrix} a & \hline b \end{matrix}", r"\hline has to be the first thing in a row, right after \\."),
        (r"\begin{pmatirx} a \end{pmatirx}", "There is no pmatirx to begin. Did you mean pmatrix?"),
        (r"\begin{multline} a & b \end{multline}", "multline has one column, but this row has 2 cells."),
        (r"5€", "€ cannot be shown in a formula, only among words."),
    ] {
        assert_eq!(problems(source).first().map(|problem| problem.message.as_str()), Some(message), "{source}");
        assert_eq!(problems(source)[0].severity, Severity::Error, "{source}");
    }
}

#[test]
fn hints_at_what_was_probably_not_meant() {
    for (source, after) in [
        ("x^10", "x^{10}"),
        ("sin x", r"\sin x"),
        ("a<=b", r"a\leq b"),
        ("a -> b", r"a \to b"),
        (r"\sqrt16", r"\sqrt{16}"),
        ("5% of", r"5\% of"),
        ("5%", r"5\%"),
        (r"\begin{pmatrix} a & b \\ c \end{pmatrix}", r"\begin{pmatrix} a & b \\ c &  \end{pmatrix}"),
    ] {
        assert_eq!(problems(source)[0].severity, Severity::Hint, "{source}");
        assert_eq!(fixed(source), after);
    }
}

#[test]
fn fixes_solve_the_problem() {
    for (source, after) in [
        (r"\farc{a}{b}", r"\frac{a}{b}"),
        (r"\alphax", r"\alpha x"),
        (r"\frac{a}", r"\frac{a}{}"),
        ("{a + b", "{a + b}"),
        (r"\left( a", r"\left( a \right)"),
        (r"\hat\sqrt{2} x", r"\hat{\sqrt{2}} x"),
        (r"\begin{pmatirx} a \end{pmatirx}", r"\begin{pmatrix} a \end{pmatrix}"),
        (r"\begin{cases} a", r"\begin{cases} a \end{cases}"),
        ("5€", r"5\text{€}"),
    ] {
        assert_eq!(fixed(source), after);
        assert_eq!(problems(after), [], "{after}");
    }
}

#[test]
fn empty_parts_are_gaps() {
    let reading = read(r"\frac{a}{}", &Macros::default());
    assert_eq!(reading.problems.len(), 1);
    assert_eq!((reading.problems[0].severity, &reading.problems[0].range), (Severity::Gap, &(8..10)));
    assert_eq!(reading.problems[0].message, r"The bottom of \frac is still empty.");
}

#[test]
fn nothing_it_does_not_understand_is_judged() {
    assert_eq!(problems(r"\mathchoice{a}{b}{c}{d} \foo"), []);
}

/// The editor asks for all of this with every keystroke, so none of it may ever panic.
/// The parts run side by side.
mod survives_every_slip_of_the_finger {
    use super::*;

    #[test]
    fn in_a_first_part() {
        survives(CORRECT.lines().take(7));
    }

    #[test]
    fn in_a_second_part() {
        survives(CORRECT.lines().skip(7).take(7));
    }

    #[test]
    fn in_a_third_part() {
        survives(CORRECT.lines().skip(14));
    }

    #[test]
    fn in_strange_notes() {
        survives(["ü${", "$$\n- a\n$$ €", "\\", "`$", "\\begin{cases}", "\\left{"].into_iter());
    }
}

fn survives(formulas: impl Iterator<Item = &'static str>) {
    for formula in formulas {
        let note = format!("ä ${formula}$ $$x$$");
        for position in (0..note.len()).filter(|&position| note.is_char_boundary(position)) {
            let (before, after) = note.split_at(position);
            let first = after.chars().next().map_or(0, char::len_utf8);
            survives_note(&format!("{before}{}", &after[first..]), position);
            for sign in ["{", "}", "\\", "$", "&", "^", "\\left", "\\begin{", "\\end", "[", "%", "ü"] {
                survives_note(&format!("{before}{sign}{after}"), position + sign.len());
            }
        }
    }
}

fn survives_note(note: &str, cursor: usize) {
    for problem in check_note(note) {
        assert!(note.get(problem.range).is_some(), "{note}");
        assert!(problem.fix.is_none_or(|fix| note.get(fix.range).is_some()), "{note}");
    }
    for stop in [next_place(note, cursor), previous_place(note, cursor)].into_iter().flatten() {
        assert!(note.get(stop).is_some(), "{note}");
    }
    let inserted = insert(note, cursor..cursor, "\\frac{▢}{▢}");
    assert!(note.get(inserted.range).is_some(), "{note}");
}
