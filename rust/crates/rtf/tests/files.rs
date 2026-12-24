//! Files of other programs, read and written again (Swift: RTFDocumentTests.swift).

use rtf::{Align, Color, Document, Lock, Paragraph, Runs, Shift, Style, read, write};
use std::sync::Arc;

const FIXTURE: &str =
    r"{\rtf1\ansi{\fonttbl{\f0 Helvetica;}}{\colortbl;\red255\green0\blue0;}\f0\fs32\qc\b Hello\b0  \cf1 world}";

fn style(document: &Document, words: &str) -> Arc<Style> {
    let position = document.text.find(words).unwrap_or_else(|| panic!("{words:?} is not in {:?}", document.text));
    document.runs.at(position).unwrap().clone()
}

/// What is left after saving and opening it again.
fn again(document: &Document) -> Document {
    let source = write(&document.head, &document.text, &document.runs);
    assert!(source.is_ascii());
    read(&source).unwrap_or_else(|_| panic!("{source}"))
}

#[track_caller]
fn assert_survives(source: &str) -> Document {
    let document = read(source).unwrap();
    assert_eq!(document.runs.len(), document.text.len());
    let saved = again(&document);
    assert_eq!(saved.text, document.text);
    assert_eq!(saved.runs, document.runs);
    assert_eq!(write(&saved.head, &saved.text, &saved.runs), write(&document.head, &document.text, &document.runs));
    document
}

#[test]
fn the_look_of_a_text_survives_being_saved() {
    let document = assert_survives(FIXTURE);
    assert_eq!((document.text.as_str(), document.lock), ("Hello world", None));
    let (hello, world) = (style(&document, "Hello"), style(&document, "world"));
    assert_eq!((hello.bold, hello.size, hello.color, &*hello.font), (true, 32, None, "Helvetica"));
    assert_eq!((world.bold, world.color), (false, Some(Color(255, 0, 0))));
    assert_eq!(hello.paragraph.align, Align::Center);
}

#[test]
fn letters_of_all_scripts_can_be_added() {
    let mut document = read(FIXTURE).unwrap();
    let added = " – über 👋\ta\u{2028}{\\b}\n日本";
    let look = document.runs.for_typing(&document.text, &(11..11));
    document.runs.push(added.len(), look);
    document.text.push_str(added);
    assert_eq!(again(&document), Document { head: again(&document).head, ..document });
}

#[test]
fn macs_write_like_this() {
    let document = assert_survives(
        r"{\rtf1\ansi\ansicpg1252\cocoartf2822
\cocoatextscaling0\cocoaplatform0{\fonttbl\f0\fswiss\fcharset0 Helvetica-Bold;\f1\fswiss\fcharset0 Helvetica;\f2\fnil\fcharset128 HiraginoSans-W3;}
{\colortbl;\red255\green255\blue255;\red251\green2\blue7;}
{\*\expandedcolortbl;;\cssrgb\c100000\c14913\c0;}
\paperw11900\paperh16840\margl1440\margr1440\vieww11520\viewh8400\viewkind0
\pard\tx720\tx1440\pardirnatural\partightenfactor0

\f0\b\fs48 \cf0 Title\
\pard\pardirnatural\partightenfactor0

\f1\b0\fs24 \cf0 Caf\'e9 \uc0\u8211  \f2 \'93\'fa\'96\'7b
\f1  end\
}",
    );
    assert_eq!(document.text, "Title\nCafé – 日本 end\n");
    let (title, body) = (style(&document, "Title"), style(&document, "Café"));
    assert_eq!((title.bold, title.size, &*title.font), (true, 48, "Helvetica"));
    assert_eq!((body.bold, body.size, &*body.font), (false, 24, "Helvetica"));
    assert_eq!(title.paragraph.tabs, [720, 1440]);
    assert!(document.head.page.starts_with(r"\paperw11900\paperh16840"));
    assert_eq!(document.lock, None);
}

#[test]
fn word_writes_like_this() {
    let document = assert_survives(
        r#"{\rtf1\adeflang1025\ansi\ansicpg1252\uc1\adeff0\deff0\deflang1031{\fonttbl{\f0\froman\fcharset0\fprq2{\*\panose 02020603050405020304}Times New Roman{\*\falt Tms Rmn};}{\f3\froman\fcharset2\fprq2 Symbol;}{\f31506\fswiss\fcharset0\fprq2 Calibri;}}{\colortbl;\red0\green0\blue0;\red5\green99\blue193;}{\stylesheet{\ql \li0 \f31506\fs22 Normal;}}{\*\listtable{\list\listid1}}{\info{\title My essay}{\author Somebody}}\paperw11906\margl1417\pard\plain\ql\sa160\sl259\slmult1\f31506\fs22{\rtlch\fcs1 \af0 \ltrch\fcs0 \b\insrsid123 Bold}{\ltrch It\rquote s \u8364\'80 5}\par{\listtext\pard\plain\f3 \'b7\tab}\pard\ql\fi-360\li720 Point\par{\field{\*\fldinst{ HYPERLINK "https://example.org/a_b"}}{\fldrslt{\cf2\ul a link}}} H{\sub 2}O{\*\bkmkstart x}\par}"#,
    );
    assert_eq!(document.text, "BoldIt’s € 5\n•\tPoint\na link H2O\n");
    let link = style(&document, "a link");
    assert_eq!((link.link.as_deref(), link.underline), (Some("https://example.org/a_b"), true));
    assert_eq!(style(&document, " H2O").link, None);
    assert_eq!(style(&document, "2O").shift, Shift::Subscript);
    assert!(style(&document, "Bold").bold && !style(&document, "It").bold);
    let point = style(&document, "Point").paragraph.clone();
    assert_eq!((point.first, point.left, point.after), (-360, 720, 0));
    assert_eq!(document.head.kept.len(), 2);
    assert!(document.head.kept[1].contains("My essay") && again(&document).head.kept == document.head.kept);
}

#[test]
fn what_would_be_lost_cannot_be_saved() {
    let lock = |source: &str| read(source).unwrap().lock;
    assert_eq!(lock(r"{\rtf1\ansi Before{\pict\pngblip 89504E47}After}"), Some(Lock::Objects));
    assert_eq!(lock(r"{\rtf1\ansi {\*\shppict{\pict\bin3 }}} a}"), Some(Lock::Objects));
    assert_eq!(lock(r"{\rtf1\ansi A literal \\pict command}"), None);
    assert_eq!(lock(r"{\rtf1\ansi\trowd\cellx100\intbl a\cell\row}"), Some(Lock::Layout));
    assert_eq!(lock(r"{\rtf1\ansi a{\footnote b}}"), Some(Lock::Layout));
    assert_eq!(lock(r"{\rtf1\ansi\readonly1 a}"), Some(Lock::ReadOnly));
    let picture = read(r"{\rtf1\ansi Before{\pict\pngblip 89504E47}After}").unwrap();
    assert_eq!(picture.text, "BeforeAfter");
}

#[test]
fn only_rich_text_is_read() {
    assert!(read("not rich text").is_err() && read("").is_err());
    let nothing = read(&rtf::empty()).unwrap();
    assert_eq!((nothing.text.as_str(), nothing.runs, nothing.lock), ("", Runs::default(), None));
    // Whatever is wrong with a file, reading it comes to an end.
    for end in 0..FIXTURE.len() {
        if let Ok(document) = read(&FIXTURE[..end]) {
            assert_eq!(document.text.len(), document.runs.len());
        }
    }
    assert_eq!(read(r"{\rtf1 a}}}} b").unwrap().text, "a");
}

#[test]
fn bytes_of_old_files_are_written_out() {
    let source = rtf::to_source(b"{\\rtf1\\ansi\\ansicpg1252 gr\xfc\xdfe}");
    assert_eq!(read(&source).unwrap().text, "grüße");
}

#[test]
fn paragraphs_keep_their_shape() {
    let source =
        r"{\rtf1\ansi\pard\qj\li200\ri100\fi-50\sb120\sa240\sl360\slmult1 a\par\pard\sl-300 b\par\pard\sl400 c}";
    let document = assert_survives(source);
    let first = Paragraph {
        align: Align::Justified,
        left: 200,
        right: 100,
        first: -50,
        before: 120,
        after: 240,
        line: rtf::LineHeight::Times(360),
        tabs: Vec::new(),
    };
    assert_eq!(*style(&document, "a").paragraph, first);
    assert_eq!(style(&document, "b").paragraph.line, rtf::LineHeight::Exactly(300));
    assert_eq!(style(&document, "c").paragraph.line, rtf::LineHeight::AtLeast(400));
}
