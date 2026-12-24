//! Rules for the names of workspaces (Swift: NamePolicy.swift), and the order of names.

use crate::workspace::SOLO;
use std::cmp::Ordering;

/// Built-in labels, including the one Solo replaced.
const RESERVED: [&str; 2] = [SOLO, "Independent"];

/// Why a name cannot be used. An empty name is left to the caller.
pub fn name_problem<'a>(name: &str, existing: impl IntoIterator<Item = &'a str>) -> Option<&'static str> {
    let key = key(name);
    if key.is_empty() {
        None
    } else if RESERVED.iter().any(|name| self::key(name) == key) {
        Some("That name is reserved.")
    } else if existing.into_iter().any(|name| self::key(name) == key) {
        Some("A workspace or group already has that name.")
    } else {
        None
    }
}

/// For names nobody typed, such as those of folders: appends a number until the name is free.
pub fn available_name<'a>(name: &str, existing: impl IntoIterator<Item = &'a str> + Clone) -> String {
    let base = name.trim();
    let numbered = (2..).map(|number| format!("{base} {number}"));
    std::iter::once(base.to_owned())
        .chain(numbered)
        .find(|name| name_problem(name, existing.clone()).is_none())
        .unwrap_or_default()
}

/// "Lecture 2" comes before "Lecture 10".
pub fn natural_order(a: &str, b: &str) -> Ordering {
    let (mut a, mut b) = (a.chars().peekable(), b.chars().peekable());
    loop {
        match (a.peek().copied(), b.peek().copied()) {
            (Some(x), Some(y)) if x.is_ascii_digit() && y.is_ascii_digit() => {
                let number = |chars: &mut std::iter::Peekable<std::str::Chars<'_>>| {
                    let mut value: u128 = 0;
                    while let Some(digit) = chars.peek().and_then(|c| c.to_digit(10)) {
                        value = value.saturating_mul(10).saturating_add(digit.into());
                        chars.next();
                    }
                    value
                };
                let order = number(&mut a).cmp(&number(&mut b));
                if order.is_ne() {
                    return order;
                }
            }
            (Some(x), Some(y)) => {
                let order = x.to_lowercase().cmp(y.to_lowercase());
                if order.is_ne() {
                    return order;
                }
                a.next();
                b.next();
            }
            (x, y) => return x.is_some().cmp(&y.is_some()),
        }
    }
}

/// "Études" and "etudes" are the same name.
fn key(name: &str) -> String {
    let plain = |letter: char| match letter {
        'à'..='å' => 'a',
        'ç' => 'c',
        'è'..='ë' => 'e',
        'ì'..='ï' => 'i',
        'ñ' => 'n',
        'ò'..='ö' => 'o',
        'ù'..='ü' => 'u',
        'ý' | 'ÿ' => 'y',
        other => other,
    };
    name.trim().to_lowercase().chars().map(plain).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_means_one_workspace() {
        assert_eq!(name_problem("Physics", ["Maths"]), None);
        assert_eq!(name_problem(" ", ["Maths"]), None);
        assert!(name_problem(" maths ", ["Maths"]).is_some());
        assert!(name_problem("Études", ["etudes"]).is_some());
        assert!(name_problem("solo", []).is_some());
    }

    #[test]
    fn a_taken_name_gets_a_number() {
        assert_eq!(available_name(" Maths ", ["Physics"]), "Maths");
        assert_eq!(available_name("Maths", ["maths", "Maths 2"]), "Maths 3");
        assert_eq!(available_name("Solo", []), "Solo 2");
    }
}
