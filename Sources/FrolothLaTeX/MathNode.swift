import Foundation

/// A platform-independent math tree with resolved glyphs and layout attributes.
public indirect enum MathNode: Sendable, Equatable {
    public enum SymbolKind: Sendable, Equatable {
        case identifier, number, ordinary, binaryOperator, relation, openingDelimiter, closingDelimiter, punctuation
    }

    public enum Font: Sendable, Equatable {
        case upright, italic, bold, boldItalic, blackboard, calligraphic
    }

    public enum Style: Sendable, Equatable {
        case display, text
    }

    public enum Limits: Sendable, Equatable {
        /// Above and below in display style, beside the operator otherwise.
        case display
        case aboveAndBelow, side
    }

    public enum GridAlignment: Sendable, Equatable {
        case centered, leading, alternatingTrailingLeading
    }

    /// A formula, a brace group, or a grid cell in source order.
    case row([MathNode])
    case symbol(String, kind: SymbolKind)
    case scripts(base: MathNode, superscript: MathNode?, subscript: MathNode?)
    case fraction(numerator: MathNode, denominator: MathNode, hasRule: Bool)
    case radical(index: MathNode?, radicand: MathNode)
    case mathOperator(String, large: Bool, limits: Limits)
    /// A nil delimiter has no glyph or width.
    case delimited(left: String?, body: MathNode, right: String?)
    case accent(String, stretchy: Bool, body: MathNode)
    case text(String)
    case font(Font, body: MathNode)
    /// Changes the math style for subsequent nodes in the current row.
    case style(Style)
    /// A math unit is one eighteenth of a math em.
    case space(mathUnits: Int)
    case grid(rows: [[MathNode]], alignment: GridAlignment)
}

public enum MathParseFailure: Error, Sendable, Equatable {
    case unsupportedCommand(String)
    case malformed
    case empty
    case tooLong
    case tooDeep
}

public enum MathParseResult: Sendable, Equatable {
    case parsed(MathNode)
    /// The source is exactly the input passed to the parser.
    case fallback(source: String, reason: MathParseFailure)
}

extension MathNode {
    var hasContent: Bool {
        switch self {
        case let .row(nodes):
            nodes.contains(where: \.hasContent)
        case let .font(_, body):
            body.hasContent
        case let .text(text), let .mathOperator(text, _, _):
            text.unicodeScalars.contains { !$0.properties.isWhitespace }
        case let .grid(rows, _):
            rows.joined().contains(where: \.hasContent)
        case .space, .style:
            false
        default:
            true
        }
    }
}
