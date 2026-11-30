import Foundation

enum MermaidLayoutLimits {
    static let flowVertices = 256
    static let flowEdges = 512
    static let flowRanks = 512
    static let flowDummies = 8_192
    static let sequenceParticipants = 64
    static let sequenceEvents = 1_024
    static let labelLines = 64
    static let dimension = 1_000_000.0

    static func checkSize(_ size: MermaidSize) throws(MermaidLayoutFailure) {
        guard size.width <= dimension, size.height <= dimension else { throw .tooLarge }
    }
}

struct LayoutTextMeasurer {
    let measure: MermaidLayouter.Measure

    func text(_ text: String, role: MermaidTextRole) throws(MermaidLayoutFailure) -> MermaidLabel.Text {
        let rawLines = text.split(maxSplits: MermaidLayoutLimits.labelLines, omittingEmptySubsequences: false,
                                  whereSeparator: \.isNewline)
        guard rawLines.count <= MermaidLayoutLimits.labelLines else { throw .tooLarge }
        var lines: [(String, MermaidSize)] = []
        var width = 0.0
        var height = 0.0
        for rawLine in rawLines {
            let line = String(rawLine)
            let size = measure(line, role)
            guard size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0 else {
                throw .invalidMeasurement
            }
            width = max(width, size.width)
            height += size.height
            lines.append((line, size))
        }
        let size = MermaidSize(width: width, height: height)
        try MermaidLayoutLimits.checkSize(size)
        return .init(size: size, lines: lines)
    }
}

extension MermaidRect {
    func border(toward point: MermaidPoint) -> MermaidPoint {
        let deltaX = point.x - midX
        let deltaY = point.y - midY
        let scale = max(abs(deltaX) / (size.width / 2), abs(deltaY) / (size.height / 2))
        guard scale > 0 else { return .init(x: midX, y: minY) }
        return .init(x: midX + deltaX / scale, y: midY + deltaY / scale)
    }
}

extension MermaidPath {
    init(removingRepeated points: [MermaidPoint]) {
        var output: [MermaidPoint] = []
        for point in points where point != output.last { output.append(point) }
        self.init(points: output)
    }

    func head<Kind>(_ kind: Kind, atStart: Bool) -> MermaidArrowhead<Kind> {
        let tip = (atStart ? points.first : points.last) ?? .zero
        let inner = points.count > 1 ? points[atStart ? 1 : points.count - 2] : tip
        return .init(kind: kind, tip: tip, angle: atan2(tip.y - inner.y, tip.x - inner.x))
    }
}
