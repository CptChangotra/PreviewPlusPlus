//! Writes thousands of formulas with the checker's verdicts, to compare them with MathJax.
//!
//! `cargo run -p latex --example verdicts > verdicts.json`, then see `data/compare.html`.
//! Each entry is `[LaTeX, first error or null]`.

use latex::{
    Macros,
    generate::{insert, table},
    knowledge::{Command, SPECIAL, Type, Where, commands, environments},
    library::{SLOT, items},
    read,
};
use std::collections::BTreeSet;

/// Correct ones, of which broken ones are made.
const FORMULAS: &str = include_str!("formulas.txt");

fn main() {
    let mut formulas: BTreeSet<String> = FORMULAS.lines().map(str::to_owned).collect();
    for item in items() {
        let template = item.template();
        formulas.insert(insert("$$", 1..1, &template).text);
        formulas.insert(template.replace(SLOT, "x"));
        formulas.insert(item.picture());
    }
    for command in commands().filter(|command| !SPECIAL.contains(&command.name) && !changes_others(command.name)) {
        let whole = with_parts(command);
        formulas.insert(whole.clone());
        formulas.insert(format!("\\{}", command.name));
        formulas.insert(format!("a^\\{} b", command.name));
        formulas.insert(format!("\\hat\\{} b", command.name));
        formulas.insert(format!("\\text{{a {whole} b}}"));
        formulas.insert(format!("\\left\\{} x \\right.", command.name));
        formulas.insert(format!("\\{}\\limits_a", command.name));
        formulas.insert(format!("\\begin{{matrix}} {whole} & x \\\\ y & z \\end{{matrix}}"));
    }
    for name in environments() {
        formulas.insert(format!("\\begin{{{name}}} a & b \\\\ c & d \\end{{{name}}}"));
        formulas.insert(format!("\\begin{{{name}}} a \\end{{{name}}}"));
        formulas.insert(table(name.trim_end_matches('*'), 3, 3).replace(SLOT, "x"));
    }
    for formula in FORMULAS.lines() {
        formulas.extend(broken(formula));
    }
    let verdicts: Vec<String> = formulas.iter().map(|formula| verdict(formula)).collect();
    println!("[{}]", verdicts.join(",\n"));
}

/// Definitions would change what the formulas after them mean.
fn changes_others(name: &str) -> bool {
    ["Declare", "new", "renew", "def", "let", "require", "usetagform"].iter().any(|start| name.starts_with(start))
}

fn with_parts(command: &Command) -> String {
    let content = |kind| match kind {
        Type::Formula => "x",
        Type::Words => "abc",
        Type::Lines => "a \\\\ b",
        Type::Length => "1em",
        Type::Color => "red",
        Type::Bracket => "(",
        Type::Columns => "cc",
        Type::Number | Type::Raw => "2",
    };
    let parts: String = command.required().map(|part| format!("{{{}}}", content(part.kind))).collect();
    let whole = format!("\\{}{parts}", command.name);
    match command.place {
        Where::Anywhere => whole,
        Where::Table => format!("\\begin{{matrix}} {whole} \\end{{matrix}}"),
        Where::Aligned => format!("\\begin{{aligned}} {whole} \\end{{aligned}}"),
        Where::Proof => format!("\\begin{{prooftree}} \\AxiomC{{a}} \\AxiomC{{b}} {whole} \\end{{prooftree}}"),
        Where::Multline => format!("\\begin{{multline}} {whole} \\end{{multline}}"),
    }
}

/// Everything that one slip of the finger can make of a formula.
fn broken(formula: &str) -> Vec<String> {
    let signs = [
        "{",
        "}",
        "&",
        "\\\\",
        "^",
        "_",
        "\\left",
        "\\right",
        "\\right)",
        "\\frac",
        "\\alpha",
        "\\end{matrix}",
        "#",
        "'",
        "\\sum",
        "[",
        "]",
    ];
    let positions: Vec<usize> = formula.char_indices().map(|(index, _)| index).collect();
    let mut made = Vec::new();
    for &position in &positions {
        let (before, after) = formula.split_at(position);
        let next = after.chars().next().map_or(0, char::len_utf8);
        made.push(format!("{before}{}", &after[next..]));
        // Inside the name of a command, a sign only makes an unknown command.
        let name = before.trim_end_matches(|c: char| c.is_ascii_alphabetic());
        if !name.ends_with('\\') {
            made.extend(signs.map(|sign| format!("{before}{sign}{after}")));
        }
    }
    made
}

fn verdict(formula: &str) -> String {
    let reading = read(formula, &Macros::default());
    let error = reading.errors().next().map_or("null".to_owned(), |problem| quoted(&problem.message));
    format!("[{},{error}]", quoted(formula))
}

fn quoted(text: &str) -> String {
    let escaped = text.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', "\\n").replace('\t', "\\t");
    format!("\"{escaped}\"")
}
