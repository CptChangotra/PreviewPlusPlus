//! What sets programming languages apart, as far as colouring is concerned.

pub struct Language {
    pub names: &'static [&'static str],
    pub keywords: &'static str,
    pub line_comments: &'static [&'static str],
    pub block_comment: Option<(&'static str, &'static str)>,
    pub quotes: &'static [char],
}

const C_BLOCK: Option<(&str, &str)> = Some(("/*", "*/"));

const LANGUAGES: &[Language] = &[
    Language {
        names: &["rust", "rs"],
        keywords: "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while",
        line_comments: &["//"],
        block_comment: C_BLOCK,
        quotes: &['"'],
    },
    Language {
        names: &["python", "py"],
        keywords: "False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return try while with yield",
        line_comments: &["#"],
        block_comment: None,
        quotes: &['"', '\''],
    },
    Language {
        names: &["javascript", "js", "typescript", "ts", "jsx", "tsx"],
        keywords: "as async await break case catch class const continue default delete do else enum export extends false finally for from function if implements import in instanceof interface let new null of private public readonly return static super switch this throw true try type typeof undefined var void while yield",
        line_comments: &["//"],
        block_comment: C_BLOCK,
        quotes: &['"', '\'', '`'],
    },
    Language {
        names: &["c", "h", "cpp", "c++", "cc", "hpp", "cuda", "arduino"],
        keywords: "alignas auto bool break case catch char class const constexpr continue default delete do double else enum explicit extern false float for friend goto if inline int long namespace new noexcept nullptr operator private protected public return short signed sizeof static struct switch template this throw true try typedef typename union unsigned using virtual void volatile while",
        line_comments: &["//"],
        block_comment: C_BLOCK,
        quotes: &['"', '\''],
    },
    Language {
        names: &["java", "kotlin", "kt", "scala", "csharp", "cs", "swift", "go", "dart"],
        keywords: "abstract as async await boolean break case catch chan char class const continue data def default defer do double else enum extends extension false final finally float for foreach fun func go goto guard if implements import in inline instanceof int interface internal is let long map namespace new nil null object open operator override package private protected protocol public range return sealed select self short static struct super switch this throw throws true try type using val var virtual void when where while yield",
        line_comments: &["//"],
        block_comment: C_BLOCK,
        quotes: &['"', '\''],
    },
    Language {
        names: &["haskell", "hs", "ocaml", "ml", "fsharp"],
        keywords: "and as begin case class data deriving do else end exception external False fun function if import in infixl infixr instance let match module mutable newtype of open rec then True try type val when where with",
        line_comments: &["--"],
        block_comment: None,
        quotes: &['"'],
    },
    Language {
        names: &["sql", "postgres", "mysql", "sqlite"],
        keywords: "ADD ALTER AND AS ASC BETWEEN BY CASE CREATE CROSS DELETE DESC DISTINCT DROP ELSE END EXISTS FOREIGN FROM FULL GROUP HAVING IN INDEX INNER INSERT INTO IS JOIN KEY LEFT LIKE LIMIT NOT NULL ON OR ORDER OUTER PRIMARY REFERENCES RIGHT SELECT SET TABLE THEN UNION UNIQUE UPDATE VALUES VIEW WHEN WHERE WITH add alter and as asc between by case create cross delete desc distinct drop else end exists foreign from full group having in index inner insert into is join key left like limit not null on or order outer primary references right select set table then union unique update values view when where with",
        line_comments: &["--"],
        block_comment: C_BLOCK,
        quotes: &['"', '\''],
    },
    Language {
        names: &["bash", "sh", "zsh", "shell", "fish", "console", "dockerfile", "docker", "make", "makefile"],
        keywords: "ADD ARG CMD COPY ENTRYPOINT ENV EXPOSE FROM RUN USER VOLUME WORKDIR case do done elif else esac exit export fi for function if in local return set source then until while",
        line_comments: &["#"],
        block_comment: None,
        quotes: &['"', '\''],
    },
    Language {
        names: &["json", "yaml", "yml", "toml", "ini"],
        keywords: "true false null yes no",
        line_comments: &["#"],
        block_comment: None,
        quotes: &['"', '\''],
    },
    Language {
        names: &["css", "scss", "php", "r", "matlab", "octave", "julia", "jl", "lua", "ruby", "rb", "perl"],
        keywords: "and begin break case catch class def do echo else elseif elsif end false for foreach function if import in let local module next nil not null or repeat return self struct switch then true try unless until use using var when while",
        line_comments: &["#", "%", "--", "//"],
        block_comment: C_BLOCK,
        quotes: &['"', '\''],
    },
];

pub fn find(name: &str) -> Option<&'static Language> {
    let name = name.to_ascii_lowercase();
    LANGUAGES.iter().find(|language| language.names.contains(&name.as_str()))
}
