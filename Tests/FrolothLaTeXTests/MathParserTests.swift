import Foundation
import FrolothLaTeX
import Testing

struct MathParserTests {
    @Test func ac1_12_mathFraction() {
        let one = MathNode.symbol("1", kind: .number)
        let two = MathNode.symbol("2", kind: .number)
        #expect(MathParser.parse(#"\frac{1}{2}"#) == .parsed(.row([
            .fraction(numerator: .row([one]), denominator: .row([two]), hasRule: true)
        ])))
        #expect(MathParser.parse(#"\frac12"#) == .parsed(.row([
            .fraction(numerator: one, denominator: two, hasRule: true)
        ])))
    }

    @Test func ac1_12_mathNestedScripts() {
        let inner = MathNode.scripts(base: .symbol("y", kind: .identifier), superscript: nil,
                                     subscript: .symbol("z", kind: .identifier))
        #expect(MathParser.parse("x_i^{y_z}") == .parsed(.row([
            .scripts(base: .symbol("x", kind: .identifier),
                     superscript: .row([inner]), subscript: .symbol("i", kind: .identifier))
        ])))
    }

    @Test func ac1_12_mathIndexedRadical() {
        #expect(MathParser.parse(#"\sqrt[3]{x}"#) == .parsed(.row([
            .radical(index: .row([.symbol("3", kind: .number)]), radicand: .row([.symbol("x", kind: .identifier)]))
        ])))
    }

    @Test func ac1_12_mathSumWithLimits() {
        let lower: MathNode = .row([
            .symbol("i", kind: .identifier), .symbol("=", kind: .relation), .symbol("1", kind: .number)
        ])
        let upper = MathNode.symbol("n", kind: .identifier)
        #expect(MathParser.parse(#"\sum_{i=1}^n"#) == .parsed(.row([
            .scripts(base: .mathOperator("∑", large: true, limits: .display), superscript: upper, subscript: lower)
        ])))
        #expect(MathParser.parse(#"\int\limits_0"#) == .parsed(.row([
            .scripts(base: .mathOperator("∫", large: true, limits: .aboveAndBelow),
                     superscript: nil, subscript: .symbol("0", kind: .number))
        ])))
    }

    @Test func ac1_12_mathDelimiters() {
        let fraction: MathNode = .fraction(numerator: .row([.symbol("a", kind: .identifier)]),
                                           denominator: .row([.symbol("b", kind: .identifier)]), hasRule: true)
        #expect(MathParser.parse(#"\left(\frac{a}{b}\right)"#) == .parsed(.row([
            .delimited(left: "(", body: .row([fraction]), right: ")")
        ])))
    }

    @Test func ac1_12_mathMatrix() {
        let cells = [["1", "2"], ["3", "4"]].map { row in
            row.map { MathNode.row([.symbol($0, kind: .number)]) }
        }
        #expect(MathParser.parse(#"\begin{pmatrix}1&2\\3&4\end{pmatrix}"#) == .parsed(.row([
            .delimited(left: "(", body: .grid(rows: cells, alignment: .centered), right: ")")
        ])))
    }

    @Test func ac1_12_mathTextAccentsAndSpacing() {
        #expect(MathParser.parse(#"\hat\alpha\,\mathrm{x}\cdot1.25\text{ if \{yes\} }"#) == .parsed(.row([
            .accent("ˆ", stretchy: false, body: .symbol("α", kind: .identifier)), .space(mathUnits: 3),
            .font(.upright, body: .row([.symbol("x", kind: .identifier)])), .symbol("⋅", kind: .binaryOperator),
            .symbol("1.25", kind: .number), .text(" if {yes} ")
        ])))
    }

    @Test func ac1_16_mathUnsupportedCommand() {
        expectFallback(#"  x\unknown  "#, .unsupportedCommand("unknown"))
        expectFallback(#"\text{before \unknown{after}}"#, .unsupportedCommand("unknown"))
    }

    @Test func ac1_16_mathUnbalancedBraces() {
        expectFallback(#"\frac{a}{b"#, .malformed)
        expectFallback("x}", .malformed)
    }

    @Test func ac1_16_mathMalformed() {
        expectFallback(#"\left(x"#, .malformed)
        expectFallback(#"\begin{matrix}x\end{aligned}"#, .malformed)
        expectFallback("x^1^2", .malformed)
    }

    @Test func ac1_16_mathEmpty() {
        expectFallback("", .empty)
        expectFallback(" \n\t", .empty)
        expectFallback("{{}}", .empty)
    }

    @Test func ac1_16_mathTooLong() {
        expectFallback(String(repeating: "x", count: 4_001), .tooLong)
        expectFallback(String(repeating: "{", count: 4_001), .tooLong)
        expectFallback(String(repeating: " ", count: 4_000) + "x", .tooLong)
        expectParsed(String(repeating: "x", count: 4_000))
    }

    @Test func ac1_16_mathTooDeep() {
        expectFallback(nested(41), .tooDeep)
        expectFallback(String(repeating: "{", count: 4_000), .tooDeep)
        expectFallback(String(repeating: #"\sqrt "#, count: 41) + "x", .tooDeep)
        expectFallback(#"\text"# + nested(41), .tooDeep)
        expectFallback(String(repeating: #"\sqrt["#, count: 41) + "x" + String(repeating: "]{x}", count: 41), .tooDeep)
        expectParsed(nested(40))
    }

    private func nested(_ depth: Int) -> String {
        String(repeating: "{", count: depth) + "x" + String(repeating: "}", count: depth)
    }

    private func expectFallback(
        _ source: String, _ reason: MathParseFailure, at location: SourceLocation = #_sourceLocation
    ) {
        #expect(MathParser.parse(source) == .fallback(source: source, reason: reason), sourceLocation: location)
    }

    private func expectParsed(_ source: String, at location: SourceLocation = #_sourceLocation) {
        switch MathParser.parse(source) {
        case .parsed(.row(let nodes)) where !nodes.isEmpty:
            break
        case .parsed:
            Issue.record("Expected a nonempty math tree", sourceLocation: location)
        case .fallback(_, let reason):
            Issue.record("Expected a math tree, got \(reason)", sourceLocation: location)
        }
    }
}
