public struct FlowchartLayout: Sendable, Equatable {
    public struct Node: Sendable, Equatable {
        public let id: String
        public let shape: Flowchart.Shape
        public let frame: MermaidRect
        public let cornerRadius: Double
        public let label: MermaidLabel
        public let media: Flowchart.Media?
        public let mediaFrame: MermaidRect?
    }

    public struct Subgraph: Sendable, Equatable {
        public let id: String
        public let parent: String?
        public let frame: MermaidRect
        public let cornerRadius: Double
        public let title: MermaidLabel
    }

    public struct Edge: Sendable, Equatable {
        public let sourceID: String
        public let destinationID: String
        public let stroke: Flowchart.Stroke
        public let path: MermaidPath
        public let startHead: MermaidArrowhead<Flowchart.Head>
        public let endHead: MermaidArrowhead<Flowchart.Head>
        public let label: MermaidLabel?
    }

    public let size: MermaidSize
    public let nodes: [Node]
    /// Parents precede their children, so this order can also be used to paint their backgrounds.
    public let subgraphs: [Subgraph]
    public let edges: [Edge]
}
