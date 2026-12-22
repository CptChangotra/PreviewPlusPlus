//! The symbols and forms one can choose from.
//!
//! They are kept as text in `data/library`, one file for each group, so that anyone can add
//! some without knowing Rust. `item` explains how a line is written, `search` finds things.

mod item;
mod search;

pub(crate) use item::BOX;
pub use item::{Item, SLOT, Template};
pub use search::{Found, search};

use crate::{
    knowledge::{Command, SPECIAL, Where, commands},
    read::command_names,
};
use std::{collections::HashMap, sync::LazyLock};

pub struct Group {
    pub name: &'static str,
    /// LaTeX for the picture on its tab.
    pub icon: &'static str,
    pub sections: Vec<Section>,
}

pub struct Section {
    pub title: &'static str,
    pub items: Vec<Item>,
}

static GROUPS: LazyLock<Vec<Group>> = LazyLock::new(|| {
    vec![
        Group::read("Basics", r"\tfrac{\square}{\square}", include_str!("../../data/library/basic.txt")),
        Group::read("Greek letters", r"\alpha\beta\gamma", include_str!("../../data/library/greek.txt")),
        Group::read("Functions", r"\sin", include_str!("../../data/library/functions.txt")),
        Group::read("Calculus", r"\textstyle\int\!\sum", include_str!("../../data/library/calculus.txt")),
        Group::read("Operators", r"\pm\,\times", include_str!("../../data/library/operators.txt")),
        Group::read("Relations", r"\leq\,\in", include_str!("../../data/library/relations.txt")),
        Group::read("Logic and sets", r"\forall\,\mathbb{R}", include_str!("../../data/library/logic.txt")),
        Group::read("Arrows", r"\Rightarrow", include_str!("../../data/library/arrows.txt")),
        Group::read(
            "Brackets and tables",
            r"\left(\begin{smallmatrix}\cdot&\cdot\\\cdot&\cdot\end{smallmatrix}\right)",
            include_str!("../../data/library/brackets.txt"),
        ),
        Group::read("Accents and styles", r"\hat{x}\,\mathbf{A}", include_str!("../../data/library/letters.txt")),
        Group::read("Science", r"\ce{H2O}", include_str!("../../data/library/science.txt")),
        Group::read("More", r"\cdots", include_str!("../../data/library/more.txt")),
    ]
});

/// Commands that are too special for a group, but can be searched for.
static OTHERS: LazyLock<Vec<Item>> = LazyLock::new(|| {
    let is_useful = |command: &&Command| {
        command.place == Where::Anywhere && !SPECIAL.contains(&command.name) && !ORDER.contains_key(command.name)
    };
    let mut others: Vec<_> = commands().filter(is_useful).collect();
    others.sort_by_key(|command| command.name);
    others.into_iter().map(Item::from_command).collect()
});

/// Where a command turns up first.
static ORDER: LazyLock<HashMap<&'static str, usize>> = LazyLock::new(|| {
    let mut order = HashMap::new();
    for (index, item) in items().enumerate() {
        for name in command_names(item.text()).chain(item.other_names()) {
            order.entry(name).or_insert(index);
        }
    }
    order
});

pub fn groups() -> &'static [Group] {
    &GROUPS
}

/// Everything in the groups, in order. Some items are in more than one.
pub fn items() -> impl Iterator<Item = &'static Item> {
    GROUPS.iter().flat_map(|group| &group.sections).flat_map(|section| &section.items)
}

pub fn other_commands() -> &'static [Item] {
    &OTHERS
}

/// The smaller, the more often a command is needed.
pub fn rarity(command: &str) -> usize {
    ORDER.get(command).copied().unwrap_or(usize::MAX)
}

impl Group {
    fn read(name: &'static str, icon: &'static str, text: &'static str) -> Self {
        let mut sections = Vec::new();
        for line in text.lines().filter(|line| !line.is_empty()) {
            if let Some(title) = line.strip_prefix("# ") {
                sections.push(Section { title, items: Vec::new() });
            } else if let Some(section) = sections.last_mut() {
                section.items.push(Item::read(line));
            }
        }
        Self { name, icon, sections }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        Macros, Severity,
        generate::{Insertion, insert},
        knowledge::SPECIAL,
        read,
    };

    /// Another command draws the same, or it makes no sense on its own.
    const LEFT_OUT: &str = include_str!("../../data/left-out.txt");

    #[test]
    fn every_symbol_can_be_chosen() {
        let left_out: Vec<&str> =
            LEFT_OUT.lines().filter(|line| !line.starts_with('#')).flat_map(str::split_whitespace).collect();
        let is_symbol = |command: &&crate::knowledge::Command| command.symbol.is_some() || command.is_operator;
        let mut missing: Vec<&str> = commands()
            .filter(is_symbol)
            .map(|command| command.name)
            .filter(|name| rarity(name) == usize::MAX && !left_out.contains(name) && !SPECIAL.contains(name))
            .collect();
        missing.sort_unstable();
        assert!(missing.is_empty(), "neither in the library nor left out: {}", missing.join(" "));
        let both: Vec<&&str> = left_out.iter().filter(|name| rarity(name) != usize::MAX).collect();
        assert!(both.is_empty(), "left out, but in the library: {both:?}");
    }

    #[test]
    fn everything_in_the_library_is_correct() {
        for item in items() {
            let Insertion { text, .. } = insert("$$", 1..1, &item.template());
            let reading = read(&text, &Macros::default());
            let problem = reading.problems.iter().find(|problem| problem.severity != Severity::Gap);
            assert!(problem.is_none(), "{text}: {problem:?}");
        }
    }

    #[test]
    fn every_picture_can_be_drawn() {
        let of_groups = groups().iter().map(|group| group.icon.to_owned());
        let is_wrong = |picture: &String| !read(picture, &Macros::default()).problems.is_empty();
        let pictures = items().chain(other_commands()).map(Item::picture).chain(of_groups);
        assert_eq!(pictures.filter(is_wrong).collect::<Vec<_>>(), [""; 0]);
    }

    #[test]
    fn lines_are_complete_and_not_repeated_in_a_group() {
        for group in groups() {
            let mut seen = Vec::new();
            for item in group.sections.iter().flat_map(|section| &section.items) {
                assert!(!item.name().is_empty() && !item.text().contains("  "), "{}", item.text());
                assert!(!seen.contains(&item.text()), "{} is twice in {}", item.text(), group.name);
                seen.push(item.text());
            }
        }
        assert!(items().count() > 800);
    }
}
