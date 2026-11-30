public enum MermaidLayout: Sendable, Equatable {
    case flowchart(FlowchartLayout)
    case sequence(SequenceLayout)

    public var size: MermaidSize {
        switch self {
        case .flowchart(let layout): layout.size
        case .sequence(let layout): layout.size
        }
    }
}

public enum MermaidLayoutFailure: Error, Sendable, Equatable {
    case tooLarge
    case invalidMetrics
    case invalidMeasurement
    case invalidDiagram
}

public enum MermaidTextRole: Sendable, Equatable {
    case nodeLabel, edgeLabel, subgraphTitle, participant, message, note, blockLabel, sequenceNumber
}

public struct MermaidLayoutMetrics: Sendable, Equatable {
    public var rankSpacing: Double
    public var nodeSpacing: Double
    public var padding: Double
    public var cornerRadius: Double
    public var mirrorsParticipants: Bool

    public init(
        rankSpacing: Double = 40, nodeSpacing: Double = 28, padding: Double = 12,
        cornerRadius: Double = 6, mirrorsParticipants: Bool = false
    ) {
        self.rankSpacing = rankSpacing
        self.nodeSpacing = nodeSpacing
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.mirrorsParticipants = mirrorsParticipants
    }
}

public enum MermaidLayouter {
    /// Measures one line at a time. Sizes must be finite and nonnegative.
    public typealias Measure = (String, MermaidTextRole) -> MermaidSize

    /// Returns geometry in a top-left, y-down coordinate system. The caller can display the source on failure.
    ///
    /// Flowcharts allow 256 nodes and groups combined, 512 edges, 512 ranks per scope, and 8,192 virtual
    /// vertices across all scopes. Sequence diagrams allow 64 participants and 1,024 events and extra
    /// branches combined. Labels allow 64 lines, and the canvas is limited to 1,000,000 units per axis.
    /// Metrics must be finite and in 0...4,096. Minimum track spacing keeps zero metrics drawable.
    public static func layout(
        _ diagram: MermaidDiagram, metrics: MermaidLayoutMetrics = .init(), measure: @escaping Measure
    ) -> Result<MermaidLayout, MermaidLayoutFailure> {
        let values = [metrics.rankSpacing, metrics.nodeSpacing, metrics.padding, metrics.cornerRadius]
        guard values.allSatisfy({ (0...4_096).contains($0) }) else { return .failure(.invalidMetrics) }
        let text = LayoutTextMeasurer(measure: measure)
        do {
            return .success(try geometry(diagram, metrics: metrics, text: text))
        } catch {
            return .failure(error)
        }
    }

    private static func geometry(
        _ diagram: MermaidDiagram, metrics: MermaidLayoutMetrics, text: LayoutTextMeasurer
    ) throws(MermaidLayoutFailure) -> MermaidLayout {
        switch diagram {
        case .flowchart(let graph):
            var builder = try FlowchartLayoutBuilder(graph, metrics: metrics, text: text)
            return .flowchart(try builder.layout())
        case .sequence(let sequence):
            let builder = try SequenceLayoutBuilder(sequence, metrics: metrics, text: text)
            return .sequence(try builder.layout())
        }
    }
}
