//! Tables of any size.

use crate::library::SLOT;

/// The template for a table such as `pmatrix`, `cases` or `aligned`.
pub fn table(environment: &str, rows: usize, columns: usize) -> String {
    let slot = SLOT.to_string();
    let row = match environment {
        // Lined up at their equals signs.
        "aligned" => format!("{SLOT} &= {SLOT}"),
        _ if !has_columns(environment) => slot,
        "cases" | "dcases" | "rcases" => format!("{SLOT} & {SLOT}"),
        _ => vec![slot; columns.max(1)].join(" & "),
    };
    let rows = vec![row; rows.max(1)].join(" \\\\ ");
    let letters = if environment == "array" { format!("{{{}}}", "c".repeat(columns.max(1))) } else { String::new() };
    format!("\\begin{{{environment}}}{letters} {rows} \\end{{{environment}}}")
}

/// Whether one can choose how many columns there are.
pub fn has_columns(environment: &str) -> bool {
    !matches!(environment, "aligned" | "gathered" | "cases" | "dcases" | "rcases")
}

/// Rows and columns to offer first.
pub fn first_size(environment: &str) -> (usize, usize) {
    if has_columns(environment) { (2, 2) } else { (2, 1) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn makes_tables_of_any_size() {
        assert_eq!(table("pmatrix", 1, 3), "\\begin{pmatrix} ▢ & ▢ & ▢ \\end{pmatrix}");
        assert_eq!(table("aligned", 2, 9), "\\begin{aligned} ▢ &= ▢ \\\\ ▢ &= ▢ \\end{aligned}");
        assert_eq!(table("array", 1, 2), "\\begin{array}{cc} ▢ & ▢ \\end{array}");
        assert_eq!(table("gathered", 2, 5), "\\begin{gathered} ▢ \\\\ ▢ \\end{gathered}");
    }
}
