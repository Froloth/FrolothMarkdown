import Foundation

public enum ReadingLineBreak {
    private static let closingPunctuation = Set(")]}）］｝』」】〕〉》〗〙〛”’»".utf16)

    /// A Korean suffix immediately following closing punctuation stays on the same line.
    public static func joinsSuffix(in text: NSString, at offset: Int) -> Bool {
        guard offset > 0, offset < text.length else { return false }
        let next = text.character(at: offset)
        return (0xAC00...0xD7A3).contains(next) && closingPunctuation.contains(text.character(at: offset - 1))
    }
}
