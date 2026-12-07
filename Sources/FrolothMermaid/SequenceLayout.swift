public struct SequenceLayout: Sendable, Equatable {
    public struct ParticipantHeader: Sendable, Equatable {
        public let frame: MermaidRect
        public let cornerRadius: Double
        public let label: MermaidLabel
        public let symbolFrame: MermaidRect?
    }

    public struct Participant: Sendable, Equatable {
        public let id: String
        public let kind: SequenceDiagram.ParticipantKind
        public let header: ParticipantHeader
        public let footer: ParticipantHeader?
        public let lifeline: [MermaidLine]
    }

    public struct Activation: Sendable, Equatable {
        public let participantID: String
        public let frame: MermaidRect
    }

    public struct Message: Sendable, Equatable {
        public let sourceID: String
        public let destinationID: String
        public let dotted: Bool
        public let path: MermaidPath
        public let startHead: MermaidArrowhead<SequenceDiagram.Head>
        public let endHead: MermaidArrowhead<SequenceDiagram.Head>
        public let label: MermaidLabel
        public let number: MermaidLabel?
        public let numberFrame: MermaidRect?
    }

    public struct Note: Sendable, Equatable {
        public let frame: MermaidRect
        public let label: MermaidLabel
    }

    public struct BlockSection: Sendable, Equatable {
        public let label: MermaidLabel?
        public let divider: MermaidLine?
    }

    public struct Block: Sendable, Equatable {
        public let kind: SequenceDiagram.BlockKind
        public let depth: Int
        public let frame: MermaidRect
        public let keyword: MermaidLabel?
        public let sections: [BlockSection]
    }

    public let size: MermaidSize
    public let participants: [Participant]
    public let activations: [Activation]
    public let messages: [Message]
    public let notes: [Note]
    /// Parents precede their children, so this order can also be used to paint their backgrounds.
    public let blocks: [Block]
}
