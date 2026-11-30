struct FlowchartNodeDescription {
    let shape: Flowchart.Shape?
    let label: String?
    var media: Flowchart.Media?
}

extension MermaidCursor {
    mutating func nodeDescription() throws(MermaidParseFailure) -> FlowchartNodeDescription? {
        if rest.hasPrefix("@{") {
            return try metadataNode(fields())
        }
        if take("[/") { return try slantedNode(forward: true) }
        if take("[\\") { return try slantedNode(forward: false) }
        for legacy in Self.legacyShapes where take(legacy.opening) {
            let text = try label { $0.hasPrefix(legacy.closing) }
            spaces()
            try require(legacy.closing)
            return .init(shape: legacy.shape, label: text)
        }
        return nil
    }

    private func metadataNode(
        _ fields: [String: String]
    ) throws(MermaidParseFailure) -> FlowchartNodeDescription {
        if let icon = fields["icon"] {
            let media = try iconMedia(name: icon, fields: fields)
            return .init(shape: .icon, label: fields["label"] ?? "", media: media)
        }
        if let image = fields["img"] {
            let media = try imageMedia(source: image, fields: fields)
            return .init(shape: .image, label: fields["label"] ?? "", media: media)
        }
        guard fields.keys.allSatisfy({ $0 == "shape" || $0 == "label" }) else { throw .unsupportedSyntax }
        guard let name = fields["shape"] else { return .init(shape: nil, label: fields["label"]) }
        guard let shape = Flowchart.Shape(mermaid: name) else { throw .unsupportedSyntax }
        guard shape != .icon, shape != .image else { throw .malformed }
        return .init(shape: shape, label: fields["label"])
    }

    private func iconMedia(
        name: String, fields: [String: String]
    ) throws(MermaidParseFailure) -> Flowchart.Media {
        let keys: Set = ["icon", "shape", "form", "label", "pos", "h"]
        guard fields.keys.allSatisfy(keys.contains) else { throw .unsupportedSyntax }
        guard !name.isEmpty, fields["shape", default: "icon"] == "icon" else { throw .malformed }
        let form = fields["form"].flatMap(Flowchart.IconForm.init(rawValue:))
        guard fields["form"] == nil || form != nil else { throw .malformed }
        let position = try mediaLabelPosition(fields)
        let height = max(48, try mediaDimension(fields["h"]) ?? 48)
        return .icon(name: name, form: form, labelPosition: position, height: height)
    }

    private func imageMedia(
        source: String, fields: [String: String]
    ) throws(MermaidParseFailure) -> Flowchart.Media {
        let keys: Set = ["img", "shape", "label", "pos", "w", "h", "constraint"]
        guard fields.keys.allSatisfy(keys.contains) else { throw .unsupportedSyntax }
        let constraint = fields["constraint", default: "off"]
        guard !source.isEmpty, fields["shape", default: "image"] == "image",
              constraint == "on" || constraint == "off" else { throw .malformed }
        return .image(source: source, labelPosition: try mediaLabelPosition(fields),
                      width: try mediaDimension(fields["w"]), height: try mediaDimension(fields["h"]),
                      constrained: constraint == "on")
    }

    private func mediaLabelPosition(_ fields: [String: String]) throws(MermaidParseFailure) -> Flowchart.LabelPosition {
        guard let position = Flowchart.LabelPosition(rawValue: fields["pos", default: "b"]) else { throw .malformed }
        return position
    }

    private func mediaDimension(_ text: String?) throws(MermaidParseFailure) -> Double? {
        guard let text else { return nil }
        guard let value = Double(text), value.isFinite, value > 0 else { throw .malformed }
        return value
    }

    private mutating func slantedNode(forward: Bool) throws(MermaidParseFailure) -> FlowchartNodeDescription {
        let text = try label { $0.hasPrefix("/]") || $0.hasPrefix("\\]") }
        spaces()
        let forwardEnd = take("/]")
        if !forwardEnd { try require("\\]") }
        let shape: Flowchart.Shape
        switch (forward, forwardEnd) {
        case (true, true): shape = .parallelogram
        case (false, false): shape = .reverseParallelogram
        case (true, false): shape = .trapezoid
        case (false, true): shape = .reverseTrapezoid
        }
        return .init(shape: shape, label: text)
    }

    private struct LegacyShape {
        let opening: String
        let closing: String
        let shape: Flowchart.Shape

        init(_ opening: String, _ closing: String, _ shape: Flowchart.Shape) {
            self.opening = opening
            self.closing = closing
            self.shape = shape
        }
    }

    private static let legacyShapes: [LegacyShape] = [
        .init("(((", ")))", .doubleCircle), .init("((", "))", .circle),
        .init("([", "])", .stadium), .init("(", ")", .rounded),
        .init("[[", "]]", .subroutine), .init("[(", ")]", .cylinder), .init("[", "]", .rectangle),
        .init("{{", "}}", .hexagon), .init("{", "}", .diamond), .init(">", "]", .asymmetric)
    ]
}

private extension Flowchart.Shape {
    init?(mermaid: String) {
        guard let shape = Self(rawValue: mermaid) ?? Self.aliases[mermaid] else { return nil }
        self = shape
    }

    private static let aliases: [String: Self] = [
        "notched-rectangle": .card, "card": .card, "collate": .hourglass,
        "com-link": .bolt, "lightning-bolt": .bolt, "brace-l": .leftBrace, "comment": .leftBrace,
        "in-out": .parallelogram, "lean-right": .parallelogram, "out-in": .reverseParallelogram,
        "lean-left": .reverseParallelogram, "data-store": .dataStore,
        "cylinder": .cylinder, "database": .cylinder, "db": .cylinder,
        "decision": .diamond, "diamond": .diamond, "question": .diamond,
        "half-rounded-rectangle": .delay, "das": .horizontalCylinder, "horizontal-cylinder": .horizontalCylinder,
        "lined-cylinder": .linedCylinder, "curved-trapezoid": .display, "display": .display,
        "div-proc": .dividedRectangle, "divided-process": .dividedRectangle, "divided-rectangle": .dividedRectangle,
        "document": .document, "event": .rounded, "extract": .triangle, "triangle": .triangle,
        "directory": .folder, "join": .fork, "internal-storage": .windowPane, "window-pane": .windowPane,
        "filled-circle": .filledCircle, "junction": .filledCircle, "lined-document": .linedDocument,
        "lin-proc": .linedRectangle, "lined-process": .linedRectangle, "lined-rectangle": .linedRectangle,
        "shaded-process": .linedRectangle, "loop-limit": .notchedPentagon, "notched-pentagon": .notchedPentagon,
        "flipped-triangle": .flippedTriangle, "manual-file": .flippedTriangle,
        "manual-input": .slopedRectangle, "sloped-rectangle": .slopedRectangle,
        "inv-trapezoid": .reverseTrapezoid, "manual": .reverseTrapezoid, "trapezoid-top": .reverseTrapezoid,
        "documents": .stackedDocuments, "st-doc": .stackedDocuments, "stacked-document": .stackedDocuments,
        "processes": .stackedRectangles, "procs": .stackedRectangles, "stacked-rectangle": .stackedRectangles,
        "paper-tape": .flag, "hexagon": .hexagon, "prepare": .hexagon,
        "priority": .trapezoid, "trapezoid": .trapezoid, "trapezoid-bottom": .trapezoid,
        "proc": .rectangle, "process": .rectangle, "rectangle": .rectangle, "circ": .circle,
        "small-circle": .smallCircle, "start": .smallCircle,
        "double-circle": .doubleCircle, "framed-circle": .framedCircle, "stop": .framedCircle,
        "bow-tie-rectangle": .bowTieRectangle, "stored-data": .bowTieRectangle,
        "framed-rectangle": .subroutine, "subproc": .subroutine, "subprocess": .subroutine,
        "subroutine": .subroutine, "crossed-circle": .crossedCircle, "summary": .crossedCircle,
        "tagged-document": .taggedDocument, "tag-proc": .taggedRectangle,
        "tagged-process": .taggedRectangle, "tagged-rectangle": .taggedRectangle,
        "pill": .stadium, "terminal": .stadium
    ]
}
