import Foundation

/// One line of the suggestion list.
struct LaTeXCommand: Equatable, Sendable {
    /// `frac`, without the backslash.
    let name: String
    /// What gets inserted, with `▢` where the user still has to write something: `\frac{▢}{▢}`.
    let template: String
    /// `∈` for `\in`.
    let symbol: String?

    static let placeholder: Character = "▢"
    var source: String { template.filter { $0 != Self.placeholder } }
    /// Where the caret goes, in UTF-16 units from the start of `source`.
    var caret: Int { (template.firstIndex(of: Self.placeholder).map { String(template[..<$0]) } ?? source).utf16.count }
    var hasPlaceholders: Bool { template.contains(Self.placeholder) }
    var title: String { template.hasPrefix(#"\begin"#) ? #"\begin{\#(name)}"# : template }
}

/// The commands that can be suggested. Built the first time someone types in math, never at launch.
struct LaTeXCatalogue: Sendable {
    /// Something people say for a command. `order` puts the best answer first when several commands share a phrase.
    struct Phrase: Sendable {
        let text: String
        let order: Int
        let isHandWritten: Bool
    }
    struct Entry: Sendable {
        let command: LaTeXCommand
        let lowercasedName: [UInt8]
        let phrases: [Phrase]
        /// Position in the list of everyday commands, or nil.
        let commonness: Int?
        /// `\sum` with and without limits share a name.
        let variant: Int
    }

    static let shared = LaTeXCatalogue()
    let entries: [Entry]
    /// How many `{}` arguments follow a command. Also covers commands that are never suggested.
    let argumentCounts: [String: Int]

    private init() {
        var counts: [String: Int] = [:], symbols: [String: String] = [:]
        for line in LaTeXCommandTable.source.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 2, let count = Int(parts[1]) else { continue }
            let name = String(parts[0])
            counts[name] = count
            if parts.count > 2 { symbols[name] = String(parts[2]) }
        }

        var phrases: [String: [Phrase]] = [:]
        for (words, targets) in Self.english {
            for word in words {
                for (order, target) in targets.enumerated() {
                    phrases[target, default: []].append(Phrase(text: word, order: order, isHandWritten: true))
                }
            }
        }
        for environment in Self.environments {
            phrases[environment.name, default: []].append(Phrase(text: "begin", order: 0, isHandWritten: true))
        }
        let common = Dictionary(Self.common.enumerated().map { ($1, $0) }, uniquingKeysWith: min)

        var commands: [LaTeXCommand] = Self.special + Self.environments
        let written = Set(commands.map(\.name))
        for name in counts.keys.sorted() where !Self.hidden.contains(name) && !written.contains(name) {
            guard let count = counts[name], count < 5 else { continue }
            commands.append(LaTeXCommand(name: name, template: #"\"# + name + String(repeating: "{▢}", count: count), symbol: symbols[name]))
        }

        var variants: [String: Int] = [:]
        entries = commands.map { command in
            let variant = variants[command.name, default: 0]
            variants[command.name] = variant + 1
            // A variant such as `\left[` is found by its own words.
            let key = phrases[command.template] != nil ? command.template : variant == 0 ? command.name : ""
            var known = phrases[key] ?? []
            let symbol = command.symbol ?? symbols[command.name]
            if variant == 0, let name = Self.spokenName(of: symbol), name != command.name, !known.contains(where: { $0.text == name }) {
                known.append(Phrase(text: name, order: 0, isHandWritten: false))
            }
            return Entry(command: LaTeXCommand(name: command.name, template: command.template, symbol: symbol),
                         lowercasedName: Array(command.name.lowercased().utf8), phrases: known,
                         commonness: common[command.name], variant: variant)
        }
        argumentCounts = counts
    }

    /// Unicode's own name for a symbol in everyday spelling: "element of", "less than or equal to".
    private static func spokenName(of symbol: String?) -> String? {
        guard let name = symbol?.unicodeScalars.first?.properties.name else { return nil }
        let filler: Set = ["sign", "operator", "symbol", "greek", "letter", "small"]
        let words = name.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).filter { !filler.contains(String($0)) }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    // MARK: - Written by hand

    private static func entry(_ name: String, _ template: String, _ symbol: String? = nil) -> LaTeXCommand {
        LaTeXCommand(name: name, template: template, symbol: symbol)
    }

    /// Commands whose placeholders MathJax can't report, because they are optional or in a special form.
    private static let special: [LaTeXCommand] = {
        var all = [
            entry("sqrt", #"\sqrt{▢}"#, "√"), entry("sqrt", #"\sqrt[▢]{▢}"#, "ⁿ√"),
            entry("frac{d}{dx}", #"\frac{d}{dx}"#), entry("frac{partial}{partial x}", #"\frac{\partial}{\partial x}"#),
            entry("argmax", #"\operatorname*{arg\,max}_{▢}"#), entry("argmin", #"\operatorname*{arg\,min}_{▢}"#),
            entry("degree", #"^\circ"#, "°"),
            entry("left", #"\left( ▢ \right)"#), entry("left", #"\left[ ▢ \right]"#), entry("left", #"\left\{ ▢ \right\}"#),
            entry("left", #"\left\lvert ▢ \right\rvert"#), entry("left", #"\left\lVert ▢ \right\rVert"#),
            entry("left", #"\left\langle ▢ \right\rangle"#), entry("left", #"\left\lfloor ▢ \right\rfloor"#),
            entry("left", #"\left\lceil ▢ \right\rceil"#)
        ]
        for (name, letter) in [("R", "ℝ"), ("N", "ℕ"), ("Z", "ℤ"), ("Q", "ℚ"), ("C", "ℂ")] {
            all.append(entry("mathbb{\(name)}", #"\mathbb{\#(name)}"#, letter))
        }
        for name in ["sum", "prod", "coprod", "int", "bigcup", "bigcap", "bigoplus", "bigotimes", "bigvee", "bigwedge", "bigsqcup"] {
            all += [entry(name, #"\\#(name)_{▢}^{▢}"#), entry(name, #"\\#(name)"#)]
        }
        for name in ["lim"] { all += [entry(name, #"\\#(name)_{▢}"#), entry(name, #"\\#(name)"#)] }
        for name in ["iint", "iiint", "oint", "max", "min", "sup", "inf", "limsup", "liminf"] {
            all += [entry(name, #"\\#(name)"#), entry(name, #"\\#(name)_{▢}"#)]
        }
        return all
    }()

    static let environments: [LaTeXCommand] = {
        let square = #"▢ & ▢ \\ ▢ & ▢"#
        var all = ["pmatrix", "bmatrix", "vmatrix", "matrix", "Bmatrix", "Vmatrix", "smallmatrix", "cases", "rcases", "dcases"]
            .map { entry($0, #"\begin{\#($0)} \#(square) \end{\#($0)}"#) }
        all += ["aligned", "align*", "split"].map { entry($0, #"\begin{\#($0)} ▢ &= ▢ \\ ▢ &= ▢ \end{\#($0)}"#) }
        all.append(entry("gathered", #"\begin{gathered} ▢ \\ ▢ \end{gathered}"#))
        all.append(entry("array", #"\begin{array}{cc} \#(square) \end{array}"#))
        return all
    }()

    /// Everyday commands, best first. They come before the rest whenever they match.
    private static let common = [
        "frac", "sqrt", "sum", "int", "lim", "prod", "times", "cdot", "alpha", "beta", "pi", "theta", "infty", "in",
        "leq", "geq", "neq", "to", "partial", "vec", "text", "left", "pmatrix", "cases", "delta", "epsilon", "lambda", "mu",
        "sigma", "phi", "omega", "gamma", "Delta", "Sigma", "Omega", "Gamma", "Theta", "Lambda", "Phi", "Pi", "Psi", "rho",
        "tau", "eta", "psi", "chi", "xi", "nu", "zeta", "kappa", "varepsilon", "varphi", "sin", "cos", "tan", "log", "ln",
        "exp", "max", "min", "det", "gcd", "sup", "inf", "arcsin", "arccos", "arctan", "approx", "equiv", "sim", "pm", "mp",
        "div", "ast", "circ", "propto", "forall", "exists", "nexists", "notin", "subset", "subseteq", "supset", "supseteq",
        "cup", "cap", "setminus", "emptyset", "varnothing", "land", "lor", "neg", "implies", "iff", "therefore", "because",
        "rightarrow", "leftarrow", "Rightarrow", "Leftarrow", "leftrightarrow", "Leftrightarrow", "mapsto", "uparrow", "downarrow",
        "nabla", "perp", "parallel", "angle", "oplus", "otimes", "hat", "bar", "dot", "ddot", "tilde", "overline", "underline",
        "widehat", "overbrace", "underbrace", "binom", "dfrac", "tfrac", "iint", "iiint", "oint", "ldots", "cdots", "vdots", "ddots",
        "mathbb", "mathbf", "mathcal", "mathrm", "mathbb{R}", "mathbb{N}", "mathbb{Z}", "boldsymbol", "operatorname", "quad",
        "bmatrix", "vmatrix", "matrix", "aligned", "bigcup", "bigcap", "hbar", "ell", "prime", "mid", "cong", "simeq", "ll", "gg",
        "boxed", "cancel", "overset", "underset", "xrightarrow", "color", "degree"
    ]

    /// What people say, and the commands they mean, best first. Unicode's own names cover every other symbol.
    static let english: [(words: [String], commands: [String])] = [
        (["belongs to", "element of", "member of"], ["in"]),
        (["not in", "does not belong to", "not element of", "not a member of"], ["notin"]),
        (["multiply", "multiplied by", "multiplication", "times", "cross"], ["times", "cdot", "ast"]),
        (["product"], ["times", "cdot", "prod", "ast"]),
        (["product of"], ["prod"]),
        (["cross product"], ["times"]),
        (["dot", "dotc", "dot product", "scalar product"], ["cdot"]),
        (["divide", "divided by", "division", "over"], ["frac", "div"]),
        (["fraction", "ratio", "quotient"], ["frac", "dfrac", "tfrac"]),
        (["plus or minus", "plus minus"], ["pm", "mp"]),
        (["minus or plus"], ["mp"]),
        (["less than or equal", "less or equal", "at most", "no more than"], ["leq"]),
        (["greater than or equal", "greater or equal", "more than or equal", "at least", "no less than"], ["geq"]),
        (["less than"], ["lt", "leq"]),
        (["greater than", "more than"], ["gt", "geq"]),
        (["much less than"], ["ll"]),
        (["much greater than", "much more than"], ["gg"]),
        (["not equal", "does not equal", "unequal", "different from"], ["neq"]),
        (["approximately", "about", "roughly", "almost equal"], ["approx", "sim"]),
        (["similar to", "distributed as"], ["sim"]),
        (["congruent"], ["cong", "equiv"]),
        (["identical", "equivalent", "defined as"], ["equiv", "iff"]),
        (["proportional"], ["propto"]),
        (["for all", "for every", "for each", "for any"], ["forall"]),
        (["there exists", "exists", "there is"], ["exists"]),
        (["does not exist", "there is no"], ["nexists"]),
        (["therefore", "hence", "thus"], ["therefore"]),
        (["because", "since"], ["because"]),
        (["implies", "it follows"], ["implies", "Rightarrow"]),
        (["if and only if"], ["iff", "Leftrightarrow"]),
        (["and"], ["land"]), (["or"], ["lor"]), (["not", "negation"], ["neg"]),
        (["exclusive or", "xor"], ["oplus"]),
        (["union"], ["cup", "bigcup"]), (["intersection", "intersect"], ["cap", "bigcap"]),
        (["subset", "subset of", "contained in"], ["subseteq", "subset"]),
        (["superset", "superset of"], ["supseteq", "supset"]),
        (["not a subset"], ["nsubseteq"]),
        (["set minus", "difference of sets", "without"], ["setminus"]),
        (["empty set", "nothing"], ["emptyset", "varnothing"]),
        (["real numbers", "reals"], ["mathbb{R}"]), (["natural numbers", "naturals"], ["mathbb{N}"]),
        (["integers", "whole numbers"], ["mathbb{Z}"]), (["rational numbers", "rationals"], ["mathbb{Q}"]),
        (["complex numbers"], ["mathbb{C}"]),
        (["square root", "root"], ["sqrt"]), (["nth root", "cube root"], [#"\sqrt[▢]{▢}"#]),
        (["sum", "add up", "summation"], ["sum"]),
        (["integral", "integrate", "area under"], ["int", "iint", "oint"]),
        (["indefinite integral", "antiderivative"], [#"\int"#]),
        (["double integral"], ["iint"]), (["triple integral"], ["iiint"]),
        (["contour integral", "line integral", "closed integral"], ["oint"]),
        (["limit"], ["lim"]), (["approaches", "tends to", "goes to"], ["to"]),
        (["derivative", "differentiate"], ["frac{d}{dx}", "frac{partial}{partial x}", "partial", "dot"]),
        (["partial derivative"], ["frac{partial}{partial x}", "partial"]),
        (["gradient", "del", "divergence", "curl"], ["nabla"]),
        (["infinity", "infinite"], ["infty"]),
        (["perpendicular", "orthogonal", "right angle"], ["perp"]), (["parallel"], ["parallel"]),
        (["arrow", "right arrow"], ["to", "rightarrow", "Rightarrow"]), (["left arrow"], ["leftarrow", "Leftarrow"]),
        (["up arrow"], ["uparrow"]), (["down arrow"], ["downarrow"]),
        (["double arrow", "both ways"], ["leftrightarrow", "Leftrightarrow"]), (["maps to"], ["mapsto"]),
        (["vector"], ["vec", "mathbf"]), (["average", "mean"], ["bar", "overline"]), (["unit vector", "estimate"], ["hat"]),
        (["conjugate"], ["overline", "bar"]),
        (["absolute value", "abs", "modulus", "magnitude"], [#"\left\lvert ▢ \right\rvert"#]),
        (["norm", "length"], [#"\left\lVert ▢ \right\rVert"#]),
        (["parentheses", "round brackets", "brackets"], [#"\left( ▢ \right)"#]),
        (["square brackets"], [#"\left[ ▢ \right]"#]), (["curly brackets", "braces", "set of"], [#"\left\{ ▢ \right\}"#]),
        (["angle brackets", "inner product", "expected value"], [#"\left\langle ▢ \right\rangle"#]),
        (["floor", "round down"], [#"\left\lfloor ▢ \right\rfloor"#]), (["ceiling", "round up"], [#"\left\lceil ▢ \right\rceil"#]),
        (["degree", "degrees"], ["degree"]),
        (["choose", "combinations", "binomial"], ["binom"]),
        (["matrix", "table"], ["pmatrix", "bmatrix", "matrix", "vmatrix"]), (["determinant"], ["det", "vmatrix"]),
        (["system of equations", "piecewise", "case distinction"], ["cases"]),
        (["align equations", "multiple lines", "equations"], ["aligned"]),
        (["words", "plain text"], ["text"]), (["bold"], ["mathbf", "boldsymbol"]),
        (["dots", "ellipsis", "and so on"], ["ldots", "cdots", "vdots", "ddots"]),
        (["big space", "space"], ["quad", "qquad"]),
        (["strike through", "cross out"], ["cancel"]), (["box", "highlight"], ["boxed"]),
        (["colour"], ["color"]),
        (["convolution", "star"], ["ast", "star"]), (["composition", "composed with"], ["circ"]),
        (["tensor product"], ["otimes"]), (["direct sum"], ["oplus"]),
        (["divides", "such that", "given"], ["mid"]), (["does not divide"], ["nmid"]),
        (["planck constant"], ["hbar"]), (["logarithm"], ["log", "ln"]), (["natural logarithm"], ["ln"]),
        (["sine"], ["sin"]), (["cosine"], ["cos"]), (["tangent"], ["tan"]),
        (["maximum"], ["max"]), (["minimum"], ["min"]), (["greatest common divisor"], ["gcd"])
    ]

    /// Commands that work when typed but don't belong in a list: they define things, set options, number equations,
    /// nudge the layout, or are old spellings of something that is listed.
    private static let hidden: Set<String> = [
        "DeclareMathOperator", "DeclarePairedDelimiter", "DeclarePairedDelimiters", "DeclarePairedDelimiterX", "DeclarePairedDelimitersX",
        "newcommand", "renewcommand", "newenvironment", "renewenvironment", "newtagform", "renewtagform", "usetagform",
        "label", "ref", "eqref", "refeq", "tag", "notag", "nonumber", "newline", "nonscript", "notChar", "strut", "mathstrut",
        "displaylines", "eqalign", "eqalignno", "leqalignno", "over", "atop", "brace", "brack", "choose",
        "llap", "rlap", "clap", "mathllap", "mathrlap", "mathclap", "textllap", "textrlap", "textclap", "smash",
        "cramped", "crampedllap", "crampedrlap", "crampedclap", "crampedsubstack", "hbox", "mbox", "vcenter", "framebox",
        "mathmbox", "mathmakebox", "mathinner", "mathopen", "mathclose", "mathpunct", "mathord", "mathchoice",
        "rm", "it", "sf", "tt", "bf", "cal", "frak", "scr", "mit", "oldstyle", "bbFont",
        "Tiny", "tiny", "scriptsize", "small", "normalsize", "large", "Large", "LARGE", "huge", "Huge",
        "MTThinColon", "ordinarycolon", "centercolon", "dblcolon", "nobreakspace", "space", "And", "ldotp", "cdotp", "divsymbol",
        "symbb", "symbf", "symbfcal", "symbffrak", "symbfit", "symbfscr", "symbfsf", "symbfsfit", "symbfsfup", "symbfup", "symcal",
        "symfrak", "symit", "symnormal", "symrm", "symscr", "symsf", "symsfit", "symsfup", "symtt", "symup"
    ]
}
