public struct MermaidPoint: Sendable, Equatable {
    // Cartesian coordinates use the conventional names.
    // swiftlint:disable:next identifier_name
    public let x: Double
    // swiftlint:disable:next identifier_name
    public let y: Double

    // swiftlint:disable:next identifier_name
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct MermaidSize: Sendable, Equatable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct MermaidRect: Sendable, Equatable {
    public let origin: MermaidPoint
    public let size: MermaidSize

    // Cartesian coordinates use the conventional names.
    // swiftlint:disable:next identifier_name
    public init(x: Double, y: Double, width: Double, height: Double) {
        origin = MermaidPoint(x: x, y: y)
        size = MermaidSize(width: width, height: height)
    }

    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { minX + size.width }
    public var maxY: Double { minY + size.height }
    public var midX: Double { minX + size.width / 2 }
    public var midY: Double { minY + size.height / 2 }
}

public struct MermaidLine: Sendable, Equatable {
    public let start: MermaidPoint
    public let end: MermaidPoint
}

public struct MermaidPath: Sendable, Equatable {
    public let points: [MermaidPoint]
}

/// Angle in radians, clockwise from the positive x axis in the diagram's y-down coordinates.
public struct MermaidArrowhead<Kind: Sendable & Equatable>: Sendable, Equatable {
    public let kind: Kind
    public let tip: MermaidPoint
    public let angle: Double
}

public struct MermaidLabel: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        public let text: String
        public let frame: MermaidRect
    }

    public let frame: MermaidRect
    public let lines: [Line]
}

extension MermaidPoint {
    static let zero = Self(x: 0, y: 0)

    func offset(by delta: Self) -> Self {
        .init(x: x + delta.x, y: y + delta.y)
    }
}

extension MermaidSize {
    static let zero = Self(width: 0, height: 0)
}

extension MermaidRect {
    init(origin: MermaidPoint = .zero, size: MermaidSize) {
        self.origin = origin
        self.size = size
    }

    init(center: MermaidPoint, size: MermaidSize) {
        self.init(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    var center: MermaidPoint { .init(x: midX, y: midY) }

    func offset(by delta: MermaidPoint) -> Self {
        .init(origin: origin.offset(by: delta), size: size)
    }

    func union(_ other: Self) -> Self {
        let left = min(minX, other.minX)
        let top = min(minY, other.minY)
        return .init(x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
    }

    func expanded(by inset: Double) -> Self {
        .init(x: minX - inset, y: minY - inset, width: size.width + 2 * inset, height: size.height + 2 * inset)
    }

    func radius(_ requested: Double) -> Double {
        min(requested, size.width / 2, size.height / 2)
    }
}

extension MermaidLabel {
    struct Text {
        let size: MermaidSize
        let lines: [(String, MermaidSize)]

        func centered(at point: MermaidPoint) -> MermaidLabel {
            placed(at: MermaidRect(center: point, size: size).origin)
        }

        func placed(at origin: MermaidPoint) -> MermaidLabel {
            var top = origin.y
            let lines = lines.map { text, lineSize in
                let left = origin.x + (size.width - lineSize.width) / 2
                let frame = MermaidRect(origin: .init(x: left, y: top), size: lineSize)
                top += lineSize.height
                return Line(text: text, frame: frame)
            }
            return MermaidLabel(frame: .init(origin: origin, size: size), lines: lines)
        }
    }
}
