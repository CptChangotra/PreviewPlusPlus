import Foundation
@testable import PreviewMarkdown
import XCTest

/// `|` marks the caret in every example.
final class MathEquationTests: XCTestCase {
    private func split(_ marked: String) -> (text: NSString, caret: Int) {
        let ns = marked as NSString
        let caret = ns.range(of: "|").location
        return (ns.replacingCharacters(in: NSRange(location: caret, length: 1), with: "") as NSString, caret)
    }

    private func equation(_ marked: String, code: [NSRange] = []) -> MathEquation? {
        let (text, caret) = split(marked)
        return MathEquation(in: text, caret: caret, excluding: code)
    }

    private func tab(_ marked: String, back: Bool = false, line: UInt = #line) -> String {
        let (text, caret) = split(marked)
        guard let equation = MathEquation(in: text, caret: caret) else { return "no equation" }
        guard let stop = back ? equation.previousStop(before: caret) : equation.nextStop(after: caret) else { return "nothing" }
        return text.replacingCharacters(in: NSRange(location: stop, length: 0), with: "|")
    }

    func testFindsTheEquationAroundTheCaret() {
        for (marked, source) in [
            ("$|$", "$$"), ("a $|$ b $$x$$", "$$"), ("$$|$$", "$$$$"), (#"$\fr|$"#, #"$\fr$"#), ("so $x|$ and $y$", "$x$"), ("so $x$ and $y|$", "$y$"),
            ("$$\na\n\n|b\n$$", "$$\na\n\nb\n$$"), (#"$\frac{a}{b} |$"#, #"$\frac{a}{b} $"#), (#"$\frac{|}{b} $ then"#, #"$\frac{}{b} $"#),
            (#"costs \$5 and $x|$"#, "$x$"), (#"$a \$ b|$"#, #"$a \$ b$"#), ("🦊🦊 $x|$", "$x$"), ("$$x$$ $y|$", "$y$"), ("$x + |$", "$x + $"), (#"$\|$ then"#, #"$\$"#), (#"$$\|$$"#, #"$$\$$"#)
        ] {
            XCTAssertEqual(equation(marked)?.source, source, marked)
        }
        XCTAssertEqual(equation("$$|x$$")?.isDisplay, true)
        XCTAssertEqual(equation("$|x$")?.isDisplay, false)
    }

    func testIgnoresTextThatIsNotMath() {
        for marked in ["|", "a|b", "$5 and| $10", "it was $5 |and $10", "$5 and |$10", "$x$|", "|$x$", "$x$ a|b $y$", "$open| end", "$x\ny|$", "$ x|$",
                       #"\$x|\$"#, "$$ open |end", "$|$$x$$ $".replacingOccurrences(of: "$|$$", with: "a|")] {
            XCTAssertNil(equation(marked), marked)
        }
        XCTAssertNil(equation("`$x|$`", code: [NSRange(location: 0, length: 5)]))
        XCTAssertEqual(equation("`$` $x|$", code: [NSRange(location: 0, length: 3)])?.source, "$x$")
    }

    func testWorksInANoteTooLongToStyle() {
        let long = String(repeating: "Some words that cost $5 each. ", count: 9000) + "\n\n$\\frac{|}{}$"
        XCTAssertEqual(equation(long)?.source, "$\\frac{}{}$")
        let clock = ContinuousClock()
        let time = clock.measure { _ = equation(long) }
        XCTAssertLessThan(time, .milliseconds(100))
    }

    func testTabWorksThroughNestedCommandsLikeAStack() {
        // The example from the spec, and one level deeper.
        XCTAssertEqual(tab(#"$\frac{\sqrt{x|}}{}$"#), #"$\frac{\sqrt{x}}{|}$"#)
        XCTAssertEqual(tab(#"$\frac{\sqrt{x}}{2|}$"#), #"$\frac{\sqrt{x}}{2}|$"#)
        XCTAssertEqual(tab(#"$\frac{\sqrt{\sum_{i|}^{}}}{}$"#), #"$\frac{\sqrt{\sum_{i}^{|}}}{}$"#)
        XCTAssertEqual(tab(#"$\frac{\sqrt{\sum_{i}^{n|}}}{}$"#), #"$\frac{\sqrt{\sum_{i}^{n}}}{|}$"#)
        // Leaving a command looks for gaps beside it before moving on.
        XCTAssertEqual(tab(#"$\frac{\sqrt{x|} + \sqrt{}}{}$"#), #"$\frac{\sqrt{x} + \sqrt{|}}{}$"#)
        // Skipped ones come back at the end.
        XCTAssertEqual(tab(#"$\frac{|}{b}$"#), #"$\frac{}{b|}$"#)
        XCTAssertEqual(tab(#"$\frac{}{b|}$"#), #"$\frac{|}{b}$"#)
        XCTAssertEqual(tab(#"$\frac{a}{|}$"#), #"$\frac{a}{}|$"#, "the only gap must not hold the caret captive")
        // Commands next to each other.
        XCTAssertEqual(tab(#"$\sqrt{a|} + \sqrt{}$"#), #"$\sqrt{a} + \sqrt{|}$"#)
        XCTAssertEqual(tab(#"$\sqrt{a} +| \sqrt{b}$ c"#), #"$\sqrt{a} + \sqrt{b}$| c"#)
        XCTAssertEqual(tab(#"$|\sqrt{}$"#), #"$\sqrt{|}$"#)
        XCTAssertEqual(tab(#"$\sqrt[|]{}$"#), #"$\sqrt[]{|}$"#)
        XCTAssertEqual(tab("$x+1|$"), "nothing")
        XCTAssertEqual(tab("$x^2|$"), "nothing")
        XCTAssertEqual(tab("$x^{|}y_{}$"), "$x^{}y_{|}$")
    }

    func testMatricesAndFences() {
        XCTAssertEqual(tab(#"$$\begin{pmatrix} a| &  \\  &  \end{pmatrix}$$"#), #"$$\begin{pmatrix} a & | \\  &  \end{pmatrix}$$"#)
        XCTAssertEqual(tab(#"$$\begin{pmatrix} a & b| \\  &  \end{pmatrix}$$"#), #"$$\begin{pmatrix} a & b \\ | &  \end{pmatrix}$$"#)
        XCTAssertEqual(tab(#"$$\begin{pmatrix} \frac{a}{b|} &  \\ c & d \end{pmatrix}$$"#), #"$$\begin{pmatrix} \frac{a}{b} & | \\ c & d \end{pmatrix}$$"#)
        XCTAssertEqual(tab(#"$$\begin{aligned} a| &=  \\  &=  \end{aligned}$$"#), #"$$\begin{aligned} a &= | \\  &=  \end{aligned}$$"#)
        XCTAssertEqual(equation(#"$$\begin{array}{cc} a & b \\ c & d| \\ \end{array}$$"#)?.slots.count, 4, "neither {cc} nor the last \\\\ is a gap")
        XCTAssertEqual(tab(#"$\left( | \right)$"#), #"$\left(  \right)|$"#)
        XCTAssertEqual(tab(#"$\frac{\left( x| \right)}{}$"#), #"$\frac{\left( x \right)}{|}$"#)
        XCTAssertEqual(tab(#"$\left\lvert x| \right\rvert^{}$"#), #"$\left\lvert x \right\rvert^{|}$"#)
    }

    func testShiftTabGoesBackTheSameWay() {
        for template in LaTeXCatalogue.shared.entries.map(\.command).filter(\.hasPlaceholders).map(\.template) + [
            #"\frac{\sqrt{▢}}{▢}"#, #"\frac{\sum_{▢}^{▢}}{\sqrt[▢]{▢}} + \sqrt{▢}"#, #"\begin{pmatrix} \frac{▢}{▢} & ▢ \\ ▢ & ▢ \end{pmatrix}"#
        ] {
            let text = "$" + template.replacingOccurrences(of: "▢", with: "") + "$" as NSString
            guard var caret = MathEquation(in: text, caret: 1)?.nextStop(after: 0) else { continue }
            var forward = [caret]
            for _ in 1..<template.filter({ $0 == "▢" }).count {
                caret = MathEquation(in: text, caret: caret)?.nextStop(after: caret) ?? -1
                forward.append(caret)
            }
            // Every placeholder of every suggestion is found, in reading order.
            let expected = template.split(separator: "▢", omittingEmptySubsequences: false).dropLast()
                .reduce(into: [Int]()) { $0.append(($0.last ?? 1) + $1.utf16.count) }
            XCTAssertEqual(forward, expected, template)
            var backward = [caret]
            for _ in 1..<forward.count {
                caret = MathEquation(in: text, caret: caret)?.previousStop(before: caret) ?? -1
                backward.append(caret)
            }
            XCTAssertEqual(backward.reversed(), forward, template)
        }
        XCTAssertEqual(tab(#"$\frac{\sqrt{x}}{2|}$"#, back: true), #"$\frac{\sqrt{x|}}{2}$"#)
        XCTAssertEqual(tab(#"$\frac{|}{2}$"#, back: true), #"$\frac{|}{2}$"#)
    }

    func testKnowsWhenEverythingIsFilledIn() {
        for filled in [#"$\frac{a}{b|}$"#, #"$\frac{\sqrt{x}}{2|}$"#, #"$\begin{pmatrix} a & b \\ c & d| \end{pmatrix}$"#, "$x_{1|}$"] {
            XCTAssertEqual(equation(filled)?.isFilled, true, filled)
        }
        for open in [#"$\frac{a|}{}$"#, #"$\frac{\sqrt{|}}{2}$"#, #"$\frac{a|}{ }$"#, "$x+1|$", #"$\alpha|$"#] {
            XCTAssertEqual(equation(open)?.isFilled, false, open)
        }
    }

    func testBrokenLaTeXDoesNoHarm() {
        let pieces = [#"\frac"#, "{", "}", "[", "]", "^", "_", #"\left"#, #"\right"#, "(", #"\begin{matrix}"#, #"\end{matrix}"#, "&", #"\\"#, #"\"#, "a", " ", #"\sqrt"#, "🦊"]
        var seed: UInt64 = 7
        func random(_ limit: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % limit }
        for _ in 0..<4000 {
            let text = "$x" + (0..<random(14)).map { _ in pieces[random(pieces.count)] }.joined() + "x$" as NSString
            for caret in 1..<text.length {
                guard let equation = MathEquation(in: text, caret: caret) else { continue }
                for slot in equation.slots {
                    XCTAssertTrue(slot.range.location >= equation.content.location && slot.range.upperBound <= equation.content.upperBound, text as String)
                }
                for stop in [equation.nextStop(after: caret), equation.previousStop(before: caret)].compactMap({ $0 }) {
                    XCTAssertTrue(stop > equation.range.location && stop <= equation.range.upperBound, "\(text) \(caret) \(stop)")
                }
                _ = MathQuery(in: equation, caret: caret)
            }
        }
        let deep = "$" + String(repeating: "{", count: 2000) + "|" + String(repeating: "}", count: 2000) + "$"
        XCTAssertNotNil(equation(deep))
    }

    private func query(_ marked: String) -> String? {
        let (text, caret) = split(marked)
        return MathEquation(in: text, caret: caret).flatMap { MathQuery(in: $0, caret: caret) }.map {
            text.substring(with: $0.range) + ($0.isEnvironment ? " env" : $0.isExplicit ? " !" : "")
        }
    }

    func testFindsWhatIsBeingTyped() {
        for (marked, expected) in [
            (#"$\|$"#, #"\ !"#), (#"$\fr|$"#, #"\fr !"#), ("$fr|$", "fr"), ("$2pi|$", "pi"), (#"$a \\ fr|$"#, "fr"), (#"$a \\fr|$"#, "fr"), (#"$a\\\fr|$"#, #"\fr !"#),
            (#"$x \belongs to|$"#, #"\belongs to !"#), ("$x /belongs to|$", "/belongs to !"), ("$/frac|$", "/frac !"), (#"$\sqrt{/frac|}$"#, "/frac !"),
            ("$a/pi|$", "pi"), (#"$\alpha pi|$"#, "pi"), (#"$\dot pr|$"#, #"\dot pr !"#), (#"$\begin{pm|$"#, #"\begin{pm env"#), (#"$\begin{|}$"#, #"\begin{} env"#),
            (#"$\begin{align*|}$"#, #"\begin{align*} env"#), (#"$\mathrm{\al|}$"#, #"\al !"#)
        ] {
            XCTAssertEqual(query(marked), expected, marked)
        }
        for marked in ["$|$", "$x|$", "$/|$", "$a/b|$", "$x /|$", #"$\alpha x|$"#, #"$\alpha |$"#, #"$x \in S|$"#, #"$\text{pi|}$"#, #"$\mathrm{in|}$"#,
                       "$a_1|$", "$fr|ac$", #"$\textcolor{re|}{x}$"#, #"$\\|$"#] {
            XCTAssertNil(query(marked), marked)
        }
    }
}
