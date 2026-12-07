import Foundation

struct FlowchartNodeGeometry {
    let size: MermaidSize
    let label: MermaidLabel.Text
    let media: Media?

    struct Media {
        let size: MermaidSize
        let position: Flowchart.LabelPosition

        init(_ media: Flowchart.Media) {
            switch media {
            case .icon(_, _, let position, let height):
                self.size = .init(width: height, height: height)
                self.position = position
            case .image(_, let position, let width, let height, _):
                self.size = .init(width: width ?? height ?? 48, height: height ?? width ?? 48)
                self.position = position
            }
        }
    }

    init(_ node: Flowchart.Node, text: LayoutTextMeasurer, padding: Double) throws(MermaidLayoutFailure) {
        label = try text.text(node.label, role: .nodeLabel)
        media = node.media.map(Media.init)
        if let media {
            let width = max(label.size.width, media.size.width) + 2 * padding
            let gap = label.lines.isEmpty ? 0 : padding / 2
            let height = label.size.height + media.size.height + 2 * padding + gap
            size = .init(width: width, height: height)
        } else {
            let width = max(44, label.size.width + 2 * padding)
            let height = max(32, label.size.height + 2 * padding)
            size = switch node.shape {
            case .circle, .doubleCircle, .smallCircle, .filledCircle, .framedCircle, .crossedCircle:
                .init(width: hypot(width, height), height: hypot(width, height))
            case .diamond, .triangle, .flippedTriangle, .hourglass:
                .init(width: 2 * width, height: 2 * height)
            default:
                .init(width: width, height: height)
            }
        }
        try MermaidLayoutLimits.checkSize(size)
    }

    func layout(_ node: Flowchart.Node, frame: MermaidRect, metrics: MermaidLayoutMetrics) -> FlowchartLayout.Node {
        var labelCenter = frame.center
        var mediaFrame: MermaidRect?
        if let media {
            let top = frame.minY + metrics.padding
            let gap = mediaGap(metrics.padding)
            let mediaTop = media.position == .top ? top + label.size.height + gap : top
            let labelTop = media.position == .top ? top : top + media.size.height + gap
            mediaFrame = .init(x: frame.midX - media.size.width / 2, y: mediaTop,
                               width: media.size.width, height: media.size.height)
            labelCenter = .init(x: frame.midX, y: labelTop + label.size.height / 2)
        }
        let radius: Double = switch node.shape {
        case .stadium: frame.radius(.infinity)
        case .rounded, .delay: frame.radius(metrics.cornerRadius)
        default: 0
        }
        return .init(id: node.id, shape: node.shape, frame: frame, cornerRadius: radius,
                     label: label.centered(at: labelCenter), media: node.media, mediaFrame: mediaFrame)
    }

    private func mediaGap(_ padding: Double) -> Double {
        label.lines.isEmpty ? 0 : padding / 2
    }
}
