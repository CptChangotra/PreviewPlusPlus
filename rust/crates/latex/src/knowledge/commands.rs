//! Every command MathJax can draw.

use super::parts::{Part, signature};
use std::{collections::HashMap, sync::LazyLock};

#[derive(Debug)]
pub struct Command {
    /// Without the backslash.
    pub name: &'static str,
    pub parts: Vec<Part>,
    /// Can have limits above and below, like `\sum`.
    pub is_operator: bool,
    /// Allowed among words, in `\text{…}`.
    pub in_words: bool,
    /// Can follow `\left`.
    pub is_bracket: bool,
    /// `a^\sin` does not work, `a^{\sin}` does.
    pub needs_braces: bool,
    /// The character it stands for, if it is that simple.
    pub symbol: Option<&'static str>,
    pub place: Where,
}

/// Some commands have a meaning in one place only.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Where {
    Anywhere,
    Table,
    /// In equations that are lined up, such as `aligned`.
    Aligned,
    Proof,
    /// Between the lines of `multline`.
    Multline,
}

const NAMES: [&str; 6] = ["first part", "second part", "third part", "fourth part", "fifth part", "sixth part"];

const IN_TABLES: [&str; 9] =
    ["hline", "hdashline", "cr", "hfil", "hfill", "hfilll", "cellcolor", "rowcolor", "columncolor"];
const IN_ALIGNED: [&str; 4] = ["Aboxed", "MoveEqLeft", "vdotswithin", "shortvdotswithin"];
const IN_PROOFS: [&str; 25] = [
    "AxiomC",
    "UnaryInfC",
    "BinaryInfC",
    "TrinaryInfC",
    "QuaternaryInfC",
    "QuinaryInfC",
    "AXC",
    "UIC",
    "BIC",
    "TIC",
    "RightLabel",
    "LeftLabel",
    "RL",
    "LL",
    "noLine",
    "singleLine",
    "solidLine",
    "dashedLine",
    "alwaysNoLine",
    "alwaysSingleLine",
    "alwaysSolidLine",
    "alwaysDashedLine",
    "rootAtTop",
    "rootAtBottom",
    "alwaysRootAtTop",
];

/// Commands whose form no signature describes. A formula with one of them is not judged,
/// because a wrong complaint is worse than none.
pub const SPECIAL: [&str; 29] = [
    "adjustlimits",
    "mmlToken",
    "mathtoolsset",
    "Newextarrow",
    "buildrel",
    "root",
    "uproot",
    "leftroot",
    "toggle",
    "Axiom",
    "UnaryInf",
    "BinaryInf",
    "TrinaryInf",
    "QuaternaryInf",
    "QuinaryInf",
    "alwaysRootAtBottom",
    "ArrowBetweenLines",
    "MTFlushSpaceAbove",
    "MTFlushSpaceBelow",
    "overwithdelims",
    "atopwithdelims",
    "abovewithdelims",
    "above",
    "verb",
    "fCenter",
    "DeclarePairedDelimiterXPP",
    "DeclarePairedDelimitersXPP",
    "let",
    "mathchoice",
];

static COMMANDS: LazyLock<HashMap<&str, Command>> = LazyLock::new(|| {
    let lines = include_str!("../../data/commands.txt").lines().filter(|line| !line.starts_with('#'));
    lines.map(Command::read).map(|command| (command.name, command)).collect()
});

pub fn command(name: &str) -> Option<&'static Command> {
    COMMANDS.get(name)
}

pub fn commands() -> impl Iterator<Item = &'static Command> {
    COMMANDS.values()
}

impl Command {
    fn read(line: &'static str) -> Self {
        let mut fields = line.split(' ');
        let name = fields.next().unwrap_or_default();
        let count = fields.next().and_then(|count| count.parse().ok()).unwrap_or(0);
        let flags = fields.next().unwrap_or_default();
        let one = [Part::formula("content")];
        let several = NAMES.map(Part::formula);
        let counted = if count == 1 { &one[..] } else { &several[..count] };
        let place = match name {
            _ if IN_TABLES.contains(&name) => Where::Table,
            _ if IN_ALIGNED.contains(&name) => Where::Aligned,
            _ if IN_PROOFS.contains(&name) => Where::Proof,
            "shoveleft" | "shoveright" => Where::Multline,
            _ => Where::Anywhere,
        };
        Self {
            name,
            parts: signature(name).unwrap_or(counted).to_vec(),
            is_operator: flags.contains('o'),
            in_words: flags.contains('t'),
            is_bracket: flags.contains('d'),
            needs_braces: flags.contains('b'),
            symbol: fields.next().filter(|symbol| !symbol.is_empty()),
            place,
        }
    }

    pub fn required(&self) -> impl Iterator<Item = &Part> {
        self.parts.iter().filter(|part| !part.is_optional)
    }
}

#[cfg(test)]
mod tests {
    use super::{super::parts, *};

    #[test]
    fn signatures_agree_with_what_mathjax_counted() {
        for (name, parts) in parts::all() {
            let line = include_str!("../../data/commands.txt").lines().find(|line| {
                let mut fields = line.split(' ');
                fields.next() == Some(name)
            });
            let fields: Vec<&str> = line.unwrap_or_else(|| panic!("\\{name} does not exist")).split(' ').collect();
            let required = parts.iter().filter(|part| !part.is_optional).count();
            // Commands marked with x could not be counted.
            assert!(fields[2].contains('x') || fields[1] == required.to_string(), "\\{name} has {} parts", fields[1]);
        }
    }

    #[test]
    fn commands_know_their_parts() {
        let labels = |name| command(name).unwrap().parts.iter().map(Part::label).collect::<Vec<_>>();
        assert_eq!(labels("frac"), ["top", "bottom"]);
        assert_eq!(labels("sqrt"), ["degree", "inside"]);
        assert_eq!(command("in").unwrap().symbol, Some("∈"));
        assert!(command("sum").unwrap().is_operator && command("langle").unwrap().is_bracket);
        assert!(command("nonsense").is_none());
    }
}
