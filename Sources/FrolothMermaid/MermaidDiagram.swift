public enum MermaidDiagram: Sendable, Equatable {
    case flowchart(Flowchart)
    case sequence(SequenceDiagram)
}

public enum MermaidParseResult: Sendable, Equatable {
    case parsed(MermaidDiagram)
    /// The source is exactly the input passed to the parser.
    case fallback(source: String, reason: MermaidParseFailure)
}

public enum MermaidParseFailure: Error, Sendable, Equatable {
    case empty
    case unsupportedDiagram(String)
    case unsupportedSyntax
    case malformed
    case tooLong
    case tooDeep
    case tooManyEdges
}

public struct Flowchart: Sendable, Equatable {
    public enum Direction: String, Sendable {
        case topToBottom = "TB"
        case bottomToTop = "BT"
        case leftToRight = "LR"
        case rightToLeft = "RL"
    }

    public enum Shape: String, Sendable {
        case rectangle = "rect", rounded, stadium, subroutine = "fr-rect", cylinder = "cyl"
        case circle, asymmetric = "odd", diamond = "diam", hexagon = "hex"
        case parallelogram = "lean-r", reverseParallelogram = "lean-l"
        case trapezoid = "trap-b", reverseTrapezoid = "trap-t", doubleCircle = "dbl-circ"
        case bang, browser, bucket, card = "notch-rect", cloud, hourglass, bolt
        case leftBrace = "brace", rightBrace = "brace-r", braces, console, dataStore = "datastore"
        case delay, horizontalCylinder = "h-cyl", linedCylinder = "lin-cyl", display = "curv-trap"
        case dividedRectangle = "div-rect", document = "doc", triangle = "tri", folder, fork
        case windowPane = "win-pane", filledCircle = "f-circ", linedDocument = "lin-doc"
        case linedRectangle = "lin-rect", notchedPentagon = "notch-pent", flippedTriangle = "flip-tri"
        case slopedRectangle = "sl-rect", stackedDocuments = "docs", stackedRectangles = "st-rect"
        case flag, person, smallCircle = "sm-circ", framedCircle = "fr-circ", bowTieRectangle = "bow-rect"
        case crossedCircle = "cross-circ", taggedDocument = "tag-doc", taggedRectangle = "tag-rect", text
        case icon, image
    }

    public enum Stroke: Sendable, Equatable {
        case solid, dotted, thick, invisible
    }

    public enum Head: Sendable, Equatable {
        case none, arrow, circle, cross
    }

    public enum LabelPosition: String, Sendable {
        case top = "t", bottom = "b"
    }

    public enum IconForm: String, Sendable {
        case square, circle, rounded
    }

    /// References and size hints for a renderer.
    public enum Media: Sendable, Equatable {
        case icon(name: String, form: IconForm?, labelPosition: LabelPosition, height: Double)
        case image(source: String, labelPosition: LabelPosition, width: Double?, height: Double?, constrained: Bool)
    }

    public struct Node: Sendable, Equatable {
        public let id: String
        public let label: String
        public let shape: Shape
        public let media: Media?
        /// The ID of the immediate containing subgraph.
        public let subgraph: String?
    }

    public struct Edge: Sendable, Equatable {
        /// Endpoints refer to node or subgraph IDs.
        public let sourceID: String
        public let destinationID: String
        public let stroke: Stroke
        public let startHead: Head
        public let endHead: Head
        public let label: String?
        /// The minimum number of ranks requested by the link syntax.
        public let minimumLength: Int
    }

    public struct Subgraph: Sendable, Equatable {
        public let id: String
        public let title: String
        public let parent: String?
        /// The requested local direction. Nil inherits the parent direction.
        public let direction: Direction?
    }

    public let direction: Direction
    public let nodes: [Node]
    public let edges: [Edge]
    public let subgraphs: [Subgraph]
}

public struct SequenceDiagram: Sendable, Equatable {
    public enum ParticipantKind: String, Sendable {
        case participant, actor, boundary, control, entity, database, collections, queue
    }

    public struct Participant: Sendable, Equatable {
        public let id: String
        public let label: String
        public let kind: ParticipantKind
    }

    public enum Head: Sendable, Equatable {
        case none, arrow, cross, open, halfTop, halfBottom, stickTop, stickBottom
    }

    public struct Message: Sendable, Equatable {
        public let sourceID: String
        public let destinationID: String
        public let text: String
        public let dotted: Bool
        public let startHead: Head
        public let endHead: Head
        public let startsAtCenter: Bool
        public let endsAtCenter: Bool
    }

    public enum NotePosition: Sendable, Equatable {
        case leftOf, rightOf, over
    }

    public struct Background: Sendable, Equatable {
        public let red: UInt8
        public let green: UInt8
        public let blue: UInt8
        public let alpha: Double
    }

    public enum BlockKind: Sendable, Equatable {
        case loop, alt, opt, par, critical, `break`
        case rect(Background)
    }

    public struct Branch: Sendable, Equatable {
        /// The opening or branch label. A rect has an empty label.
        public let label: String
        public let events: [Event]
    }

    public enum Event: Sendable, Equatable {
        case message(Message)
        case activation(participant: String, active: Bool)
        case note(position: NotePosition, participants: [String], text: String)
        case block(kind: BlockKind, branches: [Branch])
        case autonumber(start: Double, increment: Double)
    }

    public let participants: [Participant]
    public let events: [Event]
}
