import Foundation

enum MathSymbols {
    static let fonts: [String: MathNode.Font] = [
        "mathrm": .upright, "mathit": .italic, "mathbf": .bold, "boldsymbol": .boldItalic,
        "mathbb": .blackboard, "mathcal": .calligraphic
    ]

    static let accents: [String: (mark: String, stretchy: Bool)] = [
        "hat": ("ˆ", false), "widehat": ("ˆ", true), "tilde": ("˜", false), "widetilde": ("˜", true),
        "bar": ("¯", false), "overline": ("¯", true), "vec": ("⃗", false), "dot": ("˙", false), "ddot": ("¨", false)
    ]

    static let delimiters: [String: (String, MathNode.SymbolKind)] = [
        "{": ("{", .openingDelimiter), "lbrace": ("{", .openingDelimiter),
        "}": ("}", .closingDelimiter), "rbrace": ("}", .closingDelimiter),
        "langle": ("⟨", .openingDelimiter), "rangle": ("⟩", .closingDelimiter),
        "lfloor": ("⌊", .openingDelimiter), "rfloor": ("⌋", .closingDelimiter),
        "lceil": ("⌈", .openingDelimiter), "rceil": ("⌉", .closingDelimiter),
        "lvert": ("|", .openingDelimiter), "rvert": ("|", .closingDelimiter),
        "lVert": ("‖", .openingDelimiter), "rVert": ("‖", .closingDelimiter),
        "vert": ("|", .ordinary), "Vert": ("‖", .ordinary), "|": ("‖", .ordinary)
    ]

    static let textEscapes = ["{": "{", "}": "}", "_": "_", "%": "%", "$": "$", "#": "#", "&": "&", " ": " "]

    static let environments: [String: (alignment: MathNode.GridAlignment, fence: (left: String, right: String?)?)] = [
        "matrix": (.centered, nil), "pmatrix": (.centered, ("(", ")")), "bmatrix": (.centered, ("[", "]")),
        "Bmatrix": (.centered, ("{", "}")), "vmatrix": (.centered, ("|", "|")), "Vmatrix": (.centered, ("‖", "‖")),
        "cases": (.leading, ("{", nil)), "aligned": (.alternatingTrailingLeading, nil)
    ]

    static let commands: [String: MathNode] = {
        var nodes: [String: MathNode] = ["displaystyle": .style(.display), "textstyle": .style(.text)]
        for (kind, symbols) in glyphs {
            for (name, glyph) in symbols {
                nodes[name] = .symbol(glyph, kind: kind)
            }
        }
        for (name, glyph) in textEscapes { nodes[name] = .symbol(glyph, kind: .ordinary) }
        for (name, (glyph, kind)) in delimiters { nodes[name] = .symbol(glyph, kind: kind) }
        nodes[" "] = .space(mathUnits: 6)
        for (name, width) in [",": 3, ":": 4, ";": 5, "!": -3, "quad": 18, "qquad": 36] {
            nodes[name] = .space(mathUnits: width)
        }
        for function in ["sin", "cos", "tan", "tanh", "log", "ln", "exp"] {
            nodes[function] = .mathOperator(function, large: false, limits: .side)
        }
        for function in ["max", "min", "lim", "Pr"] {
            nodes[function] = .mathOperator(function, large: false, limits: .display)
        }
        for (name, glyph) in ["sum": "∑", "prod": "∏"] {
            nodes[name] = .mathOperator(glyph, large: true, limits: .display)
        }
        for (name, glyph) in ["int": "∫", "oint": "∮"] {
            nodes[name] = .mathOperator(glyph, large: true, limits: .side)
        }
        return nodes
    }()

    private static let glyphs: [(MathNode.SymbolKind, [String: String])] = [
        (.identifier, [
            "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε",
            "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
            "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "varpi": "ϖ", "rho": "ρ",
            "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ", "phi": "ϕ",
            "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω", "Gamma": "Γ", "Delta": "Δ",
            "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ",
            "Psi": "Ψ", "Omega": "Ω", "ell": "ℓ"
        ]),
        (.binaryOperator, ["cdot": "⋅", "times": "×", "pm": "±", "div": "÷"]),
        (.relation, [
            "in": "∈", "notin": "∉", "mid": "∣", "parallel": "∥", "sim": "∼", "approx": "≈",
            "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠",
            "to": "→", "rightarrow": "→", "leftarrow": "←", "Rightarrow": "⇒"
        ]),
        (.ordinary, [
            "infty": "∞", "nabla": "∇", "partial": "∂", "forall": "∀", "exists": "∃",
            "ldots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱", "prime": "′"
        ])
    ]

    private static let literalKinds: [Unicode.Scalar: MathNode.SymbolKind] = {
        var kinds: [Unicode.Scalar: MathNode.SymbolKind] = [:]
        for (kind, symbols) in glyphs {
            for glyph in symbols.values {
                if let scalar = glyph.unicodeScalars.first { kinds[scalar] = kind }
            }
        }
        return kinds
    }()

    static func literal(_ scalar: Unicode.Scalar) -> MathNode {
        switch scalar {
        case "~":
            .space(mathUnits: 6)
        case "-", "−":
            .symbol("−", kind: .binaryOperator)
        case "+", "*", "/":
            .symbol(String(scalar), kind: .binaryOperator)
        case "=", "<", ">", ":":
            .symbol(String(scalar), kind: .relation)
        case "(", "[", "⟨", "⌊", "⌈":
            .symbol(String(scalar), kind: .openingDelimiter)
        case ")", "]", "⟩", "⌋", "⌉":
            .symbol(String(scalar), kind: .closingDelimiter)
        case ",", ";", ".":
            .symbol(String(scalar), kind: .punctuation)
        default:
            .symbol(String(scalar), kind: literalKinds[scalar] ?? defaultKind(scalar))
        }
    }

    private static func defaultKind(_ scalar: Unicode.Scalar) -> MathNode.SymbolKind {
        if scalar.properties.numericType == .decimal { return .number }
        if scalar.properties.isAlphabetic { return .identifier }
        return .ordinary
    }
}
