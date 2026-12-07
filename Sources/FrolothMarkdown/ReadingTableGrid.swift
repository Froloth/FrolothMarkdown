import Foundation

/// Sizes the tracks of a reader table from measurements supplied by the renderer.
public enum ReadingTableGrid {
    public struct Requirement {
        let tracks: Range<Int>
        let size: CGFloat

        public init(_ tracks: Range<Int>, size: CGFloat) {
            self.tracks = tracks
            self.size = size
        }
    }

    /// Grows tracks to fit their cells, distributing the deficit of each span across its tracks.
    public static func tracks(_ minimums: [CGFloat], fitting requirements: [Requirement]) -> [CGFloat] {
        var sizes = minimums
        for requirement in requirements.sorted(by: { $0.tracks.count < $1.tracks.count }) {
            let current = sizes[requirement.tracks].reduce(0, +)
            guard requirement.size > current else { continue }
            let growth = (requirement.size - current) / CGFloat(requirement.tracks.count)
            for index in requirement.tracks { sizes[index] += growth }
        }
        return sizes
    }

    /// Uses the available width between the measured limits. Minimums may overflow the viewport.
    public static func columnWidths(minimum: [CGFloat], preferred: [CGFloat], available: CGFloat) -> [CGFloat] {
        let totalMinimum = minimum.reduce(0, +)
        let totalPreferred = preferred.reduce(0, +)
        guard available > totalMinimum else { return minimum }
        guard available < totalPreferred else { return preferred }
        let fraction = (available - totalMinimum) / (totalPreferred - totalMinimum)
        return zip(minimum, preferred).map { lower, upper in lower + fraction * (upper - lower) }
    }

    public static func offsets(_ sizes: [CGFloat]) -> [CGFloat] {
        var total: CGFloat = 0
        return [0] + sizes.map { size in
            total += size
            return total
        }
    }
}
