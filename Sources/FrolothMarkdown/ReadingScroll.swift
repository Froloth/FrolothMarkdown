import Foundation

/// The scroll geometry of a reader, in the terms of the stored reading position.
///
/// The saved position is the body offset divided by the body's scrollable
/// distance. The scroll geometry excludes the reader's header inset.
public struct ReadingScroll: Equatable, Sendable {
    /// The height of the whole content, with its top and bottom spacing.
    public var contentHeight: Double
    /// The height of the part of the reader that shows content.
    public var viewportHeight: Double

    public init(contentHeight: Double, viewportHeight: Double) {
        self.contentHeight = contentHeight
        self.viewportHeight = viewportHeight
    }

    /// The distance the content can scroll. It is 0 for content that fits the viewport.
    public var range: Double {
        let range = contentHeight - viewportHeight
        return range.isFinite ? max(0, range) : 0
    }

    /// The position to store for a scrolled distance, from 0 to 1. It is 0 when the content cannot scroll.
    public func position(at offset: Double) -> Double {
        let range = range
        guard range > 0, offset.isFinite else { return 0 }
        return min(1, max(0, offset / range))
    }

    /// The progress that the reader's ribbon shows for a scrolled distance, from 0 to 1.
    /// It is `nil` when the content fits the viewport, so the reader hides the ribbon.
    /// For content that can scroll, it equals `position(at:)`.
    public func progress(at offset: Double) -> Double? {
        range > 0 ? position(at: offset) : nil
    }

    /// The scrolled distance that shows a stored position.
    public func offset(at position: Double) -> Double {
        guard position.isFinite else { return 0 }
        return range * min(1, max(0, position))
    }
}
