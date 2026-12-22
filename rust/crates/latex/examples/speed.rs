//! How long the editor waits for its answers. `cargo run --release -p latex --example speed`

use latex::{Macros, check_note, formula_at, generate::insert, library::search, next_place, read};
use std::{hint::black_box, time::Instant};

fn main() {
    let formulas: Vec<&str> = include_str!("formulas.txt").lines().collect();
    let note: String =
        formulas.iter().cycle().take(1000).map(|formula| format!("Some words ${formula}$ more.\n\n")).collect();
    black_box((search("x"), read("\\farc", &Macros::default())));
    measure("read a formula", || read(formulas[0], &Macros::default()));
    measure("guess an unknown command", || read("\\farcc{a}{b}", &Macros::default()));
    measure("search the library", || search("integral"));
    println!("In a note with {} formulas and {} KB:", 1000, note.len() / 1000);
    measure("check the note", || check_note(&note));
    measure("find the formula at the cursor", || formula_at(&note, note.len() / 2));
    measure("find the next box", || next_place(&note, note.len() / 2));
    measure("insert a fraction", || insert(&note, note.len() / 2..note.len() / 2, "\\frac{▢}{▢}"));
}

fn measure<T>(what: &str, run: impl Fn() -> T) {
    let start = Instant::now();
    for _ in 0..20 {
        black_box(run());
    }
    println!("{what:>34}: {:.3} ms", start.elapsed().as_secs_f64() * 1000.0 / 20.0);
}
