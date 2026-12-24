//! What sets programming languages apart, as far as colouring is concerned.
//!
//! Swift: LanguageProfile in CodeSyntaxHighlighter.swift

pub struct Language {
    pub names: &'static [&'static str],
    pub kind: Kind,
    pub comments: Comments,
    /// Separated by spaces, like the following.
    pub keywords: &'static str,
    pub types: &'static str,
    pub literals: &'static str,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Code,
    /// Its names are strings.
    Json,
    /// `name: value` and `name = value`
    Settings,
    Markup,
}

/// How a comment begins.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Comments {
    Slashes,
    Hash,
    SlashesAndHash,
    Dashes,
    Tags,
}

const LANGUAGES: &[Language] = &[
    Language {
        names: &["swift"],
        kind: Kind::Code,
        comments: Comments::Slashes,
        keywords: "actor as async await break case catch class continue default defer deinit do else enum extension fallthrough fileprivate final for func guard if import in init inout internal is lazy let mutating nonisolated open override private protocol public repeat required rethrows return self Self sending some any static struct subscript super switch throw throws try typealias unowned var weak where while yield",
        types: "Int Double Float Bool String Character Array Dictionary Set URL Data Date UUID Void Never Error Task Result Optional",
        literals: "true false nil",
    },
    Language {
        names: &["python", "py"],
        kind: Kind::Code,
        comments: Comments::Hash,
        keywords: "and as assert async await break class continue def del elif else except finally for from global if import in is lambda match case nonlocal not or pass raise return self try while with yield",
        types: "int float str bool list dict set tuple bytes object Exception",
        literals: "True False None",
    },
    Language {
        names: &["javascript", "js", "jsx", "mjs", "cjs", "typescript", "ts", "tsx"],
        kind: Kind::Code,
        comments: Comments::Slashes,
        keywords: "as async await break case catch class const continue debugger default delete do else enum export extends finally for from function if implements import in instanceof interface keyof let new of package private protected public readonly return static super switch this throw try type typeof var void while with yield",
        types: "string number boolean object unknown never any Promise Array Record Map Set Date Error",
        literals: "true false null undefined NaN Infinity",
    },
    Language {
        names: &["rust", "rs"],
        kind: Kind::Code,
        comments: Comments::Slashes,
        keywords: "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while",
        types: "bool char str String Vec Option Result Box Rc Arc i8 i16 i32 i64 isize u8 u16 u32 u64 usize f32 f64",
        literals: "true false Some None Ok Err",
    },
    Language {
        names: &["go", "golang"],
        kind: Kind::Code,
        comments: Comments::Slashes,
        keywords: "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var",
        types: "bool byte rune string int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 uintptr float32 float64 error any",
        literals: "true false nil iota",
    },
    Language {
        names: &["c", "h", "cpp", "cc", "cxx", "hpp", "m", "mm", "objc", "java", "kotlin", "kt", "kts"],
        kind: Kind::Code,
        comments: Comments::Slashes,
        keywords: "abstract as auto break case catch class companion const continue data default do else enum explicit extends extern final finally for fun goto if implements import in inline interface is namespace new noexcept object operator override package private protected public return sealed sizeof static struct super suspend switch template this throw throws try typedef typename using val var virtual void volatile when while",
        types: "bool boolean byte char double float int long short unsigned size_t String List Map Set Int Boolean",
        literals: "true false null nullptr NULL",
    },
    Language {
        names: &["shell", "sh", "bash", "zsh", "fish"],
        kind: Kind::Code,
        comments: Comments::Hash,
        keywords: "alias case declare do done elif else esac export fi for function if in local readonly return select set source then time unset until while",
        types: "echo printf cd pwd ls grep rg sed awk find curl git swift xcodebuild",
        literals: "true false",
    },
    Language {
        names: &["sql", "sqlite", "postgres", "postgresql"],
        kind: Kind::Code,
        comments: Comments::Dashes,
        keywords: "SELECT FROM WHERE INSERT INTO VALUES UPDATE SET DELETE CREATE TABLE INDEX DROP ALTER JOIN INNER LEFT RIGHT ON AS AND OR NOT IN IS ORDER BY GROUP HAVING LIMIT OFFSET DISTINCT COUNT PRIMARY KEY FOREIGN REFERENCES select from where insert into values update set delete create table index drop alter join inner left right on as and or not in is order by group having limit offset distinct count primary key",
        types: "INT INTEGER TEXT REAL BLOB VARCHAR BOOLEAN TIMESTAMP",
        literals: "TRUE FALSE NULL true false null",
    },
    Language {
        names: &["json", "jsonc"],
        kind: Kind::Json,
        comments: Comments::Slashes,
        keywords: "",
        types: "",
        literals: "true false null",
    },
    Language {
        names: &["yaml", "yml", "toml"],
        kind: Kind::Settings,
        comments: Comments::Hash,
        keywords: "",
        types: "",
        literals: "true false null yes no",
    },
    Language {
        names: &["html", "htm", "xml", "svg"],
        kind: Kind::Markup,
        comments: Comments::Tags,
        keywords: "",
        types: "",
        literals: "",
    },
];

/// Most languages have much in common.
const OTHER: Language = Language {
    names: &[],
    kind: Kind::Code,
    comments: Comments::SlashesAndHash,
    keywords: "as async await break case catch class const continue def default do else enum export extends finally fn for from func function if impl import in interface let match new not or private public return self static struct super switch this throw try type use var void where while with yield",
    types: "String Int Float Double Bool Array Map Set Object",
    literals: "true false True False nil null None undefined",
};

pub fn find(name: &str) -> &'static Language {
    let name = name.trim().to_ascii_lowercase();
    LANGUAGES.iter().find(|language| language.names.contains(&name.as_str())).unwrap_or(&OTHER)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn languages_have_several_names() {
        assert!(std::ptr::eq(find("PY"), find(" python ")));
        assert!(find("rs").keywords.contains("fn"));
        assert!(find("klingon").names.is_empty() && !find("").keywords.is_empty());
    }
}
