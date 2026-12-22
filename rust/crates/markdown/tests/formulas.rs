//! The editor finds formulas on its own, without the renderer. Both have to agree on what is one.

use markdown::Resolver;
use regex::Regex;

struct NoFiles;

impl Resolver for NoFiles {
    fn resolve(&self, _: &str, _: bool) -> Option<String> {
        None
    }
    fn file_url(&self, _: &str) -> String {
        String::new()
    }
    fn pdf_page_url(&self, _: &str, _: usize) -> String {
        String::new()
    }
    fn allows_remote_images(&self) -> bool {
        false
    }
}

/// What the preview shows as formulas.
fn shown(note: &str) -> Vec<String> {
    let html = markdown::render(note, "here.md", &NoFiles).html;
    let math = Regex::new(r#"(?s)<span class="math-[a-z]+">(.*?)</span>"#).unwrap();
    let source = |html: &str| html.replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&");
    math.captures_iter(&html).map(|found| source(&found[1])).collect()
}

/// What the editor takes for formulas, without those it reports as broken.
fn found(note: &str) -> Vec<String> {
    let is_whole = |formula: &latex::Formula| {
        let content = &note[formula.content.clone()];
        formula.is_closed && (formula.is_display || content.trim() == content)
    };
    let formulas = latex::formulas(note);
    formulas.into_iter().filter(is_whole).map(|formula| note[formula.content].to_owned()).collect()
}

#[test]
fn the_editor_finds_the_formulas_of_the_preview() {
    for note in [
        "A $x$ and $$y$$ and `$no$`, ``a ` $no$`` and \\$no$.",
        "It costs $5, or $6 for two, or 5$ and 6$.",
        "$\\text{costs $5$}$ and $a$",
        "$a\\$b$ and $c$",
        "$$\nx = 1\ny = 2\n$$\n\nText $z$",
        "$$x$$ $$y$$",
        "- $a$\n- $b$\n  $c$\n\n  $d$\n\n1. $e$\n2) $f$",
        "> $a$ is\n> $b$\n\n> > $$c$$",
        "# About $x$\nand $y$",
        "```math\nx^2\n```\n\n```latex-math\ny\n```\n\n```rust\n$no$\n```\n\n~~~\n$no$\n~~~",
        "    $no$\n\n$yes$",
        "---\ntitle: $no$\n---\n\n$yes$",
        "| a | b |\n|---|---|\n| $x$ | $y$ |",
        "[$a$](b.md) **$c$** *$d$* [^1]\n\n[^1]: A note with $e$",
        "ü $ä$ 😀 $\\text{😀}$ $a < b \\& c$",
    ] {
        assert_eq!(found(note), shown(note), "{note}");
    }
}
