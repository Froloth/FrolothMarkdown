import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The image subfolder of a document folder.
///
/// A Markdown document refers to its images by the path `<name>/<file>` relative to the document folder.
/// The checks accept only a visible, regular file directly inside the subfolder. They reject a path that
/// leaves the subfolder, a hidden file, and a symbolic link.
public struct MarkdownImageFolder: Sendable {
    /// The name of the subfolder. It is one path component.
    public let name: String

    public init(name: String) {
        self.name = name
    }

    /// Whether `path` is `<name>/<file>` with a visible file name and no backslash.
    public func isSafePath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == name, let file = parts.last else { return false }
        return !file.isEmpty && file != "." && file != ".." && !file.hasPrefix(".") && !file.contains("\\")
    }

    /// The file that a safe `path` names in `folder`, or `nil`.
    /// The subfolder must be a directory and the file a regular file. Neither may be a symbolic link.
    public func file(path: String, in folder: URL) -> URL? {
        guard folder.isFileURL, isSafePath(path),
              let fileName = path.split(separator: "/", omittingEmptySubsequences: false).last
        else { return nil }
        let images = folder.appending(path: name)
        let file = images.appending(path: String(fileName))
        guard let directory = try? images.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              directory.isDirectory == true, directory.isSymbolicLink != true,
              let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              attributes.isRegularFile == true, attributes.isSymbolicLink != true else { return nil }
        return file
    }
}

/// Synchronous image reads for files accepted by `MarkdownImageFolder`. Call off the main thread.
public enum MarkdownImageDecoder {
    public struct Frame: Sendable {
        public let image: CGImage
        /// Seconds to hold this frame. Zero for a still image.
        public let delay: TimeInterval
    }

    public struct Image: Sendable {
        public let frames: [Frame]

        public init(stillImage: CGImage) {
            frames = [Frame(image: stillImage, delay: 0)]
        }

        fileprivate init(frames: [Frame]) {
            self.frames = frames
        }

        public var pixelSize: CGSize {
            CGSize(width: frames[0].image.width, height: frames[0].image.height)
        }
    }

    private static let byteLimit = 32 * 1_024 * 1_024
    private static let frameLimit = 120

    /// Fits a raster or SVG's intrinsic dimensions into the body at one point per source pixel.
    public static func displaySize(for intrinsicSize: CGSize, fitting width: CGFloat) -> CGSize {
        let factor = min(1, width / intrinsicSize.width)
        return CGSize(width: intrinsicSize.width * factor, height: intrinsicSize.height * factor)
    }

    /// Reads the orientation-corrected pixel size without decoding pixels.
    public static func pixelSize(at file: URL) -> CGSize? {
        source(at: file).flatMap { metadata($0, index: primaryIndex($0)) }
    }

    /// Returns the original encoded raster image for pasteboard clients, including animated images.
    public static func encodedImage(at file: URL) -> (Data, String)? {
        guard !Task.isCancelled, let (descriptor, size) = openImage(at: file) else { return nil }
        defer { close(descriptor) }
        guard size > 0, size <= byteLimit else { return nil }
        var bytes = Data(count: Int(size))
        let count = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }
        guard count == bytes.count, let source = CGImageSourceCreateWithData(bytes as CFData, headerOptions),
              let type = CGImageSourceGetType(source), metadata(source, index: primaryIndex(source)) != nil,
              let contentType = UTType(type as String), contentType.conforms(to: .image),
              contentType != .svg else { return nil }
        return (bytes, type as String)
    }

    /// Reads a bounded SVG file through the same contained file descriptor used by Image I/O.
    public static func svgData(at file: URL) -> Data? {
        guard file.pathExtension.lowercased() == "svg", !Task.isCancelled,
              let (descriptor, size) = openImage(at: file) else { return nil }
        defer { close(descriptor) }
        guard size <= 1_024 * 1_024 else { return nil }
        var data = Data(count: Int(size))
        let count = data.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }
        return count == data.count ? data : nil
    }

    /// Decodes thumbnails no wider than the requested width. Returns nil for unreadable or invalid images.
    /// Retains at most 120 frames and 32 MiB of decoded pixel data per result. Longer animations
    /// combine adjacent frame delays to preserve playback duration.
    public static func decode(at file: URL, targetPixelWidth: Int) -> Image? {
        guard targetPixelWidth > 0, !Task.isCancelled, let source = source(at: file) else { return nil }
        let first = primaryIndex(source)
        guard let size = metadata(source, index: first) else { return nil }
        let timing = AnimationTiming(source)
        let count = timing == nil ? 1 : CGImageSourceGetCount(source)
        let retained = min(count, frameLimit)
        let edge = max(size.width, size.height)
        let ratio = min(size.width, size.height) / edge
        // Allow for high-bit-depth pixels and row alignment in the per-frame budget.
        let budget = Double(byteLimit / retained)
        let fittedEdge = edge * min(1, CGFloat(targetPixelWidth) / size.width)
        let memoryEdge = (sqrt(64 * 64 + 32 * ratio * budget) - 64) / (16 * ratio)
        let maxEdge = max(1, Int(min(4_096, fittedEdge, memoryEdge).rounded(.down)))
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge
        ] as CFDictionary
        var frames: [Frame] = []
        var next = 0
        var remaining = byteLimit
        for group in 0..<retained {
            guard !Task.isCancelled else { return nil }
            let start = next
            next += count / retained + (group < count % retained ? 1 : 0)
            let index = timing == nil ? first : start
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options),
                  image.width <= targetPixelWidth, image.height > 0,
                  image.bytesPerRow <= remaining / image.height else { return nil }
            remaining -= image.bytesPerRow * image.height
            var delay: TimeInterval = 0
            if let timing {
                for index in start..<next {
                    guard !Task.isCancelled else { return nil }
                    delay += timing.delay(in: source, index: index)
                }
            }
            frames.append(Frame(image: image, delay: delay))
        }
        return Image(frames: frames)
    }

    private static func primaryIndex(_ source: CGImageSource) -> Int {
        let index = CGImageSourceGetPrimaryImageIndex(source)
        return (0..<CGImageSourceGetCount(source)).contains(index) ? index : 0
    }

    private static var headerOptions: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

    private static func metadata(_ source: CGImageSource, index: Int) -> CGSize? {
        guard let values = CGImageSourceCopyPropertiesAtIndex(source, index, headerOptions) as? [CFString: Any],
              let width = values[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = values[kCGImagePropertyPixelHeight] as? Int, height > 0 else { return nil }
        let orientation = values[kCGImagePropertyOrientation] as? Int ?? 1
        if (5...8).contains(orientation) { return CGSize(width: height, height: width) }
        return CGSize(width: width, height: height)
    }

    private struct AnimationTiming {
        let dictionary: CFString
        let unclamped: CFString
        let clamped: CFString

        init?(_ source: CGImageSource) {
            guard CGImageSourceGetCount(source) > 1,
                  let values = CGImageSourceCopyPropertiesAtIndex(source, 0, headerOptions) as? [CFString: Any]
            else { return nil }
            let keys = [
                (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
                (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
                (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime,
                 kCGImagePropertyWebPDelayTime),
                (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime,
                 kCGImagePropertyHEICSDelayTime)
            ]
            guard let key = keys.first(where: { key in
                guard let timing = values[key.0] as? [CFString: Any] else { return false }
                return key.0 == kCGImagePropertyGIFDictionary || timing[key.1] != nil || timing[key.2] != nil
            }) else { return nil }
            (dictionary, unclamped, clamped) = key
        }

        func delay(in source: CGImageSource, index: Int) -> TimeInterval {
            let values = CGImageSourceCopyPropertiesAtIndex(source, index, headerOptions) as? [CFString: Any]
            let timing = values?[dictionary] as? [CFString: Any]
            let seconds = (timing?[unclamped] as? Double) ?? (timing?[clamped] as? Double) ?? 0.1
            return seconds.isFinite && seconds > 0 ? seconds : 0.1
        }
    }

    private static func source(at file: URL) -> CGImageSource? {
        guard let (descriptor, size) = openImage(at: file) else { return nil }
        return makeSource(descriptor: descriptor, size: size)
    }

    private static func openImage(at file: URL) -> (Int32, off_t)? {
        guard file.isFileURL, file.host() == nil || file.host() == "localhost" else { return nil }
        let images = file.deletingLastPathComponent()
        let folder = images.deletingLastPathComponent()
        let directoryFlags = O_EVTONLY | O_DIRECTORY | O_NOFOLLOW
        // Anchor both directories before opening the file so a symlink swap cannot redirect the read.
        let document = open(folder.path, directoryFlags)
        guard document >= 0 else { return nil }
        defer { close(document) }
        let directory = openat(document, images.lastPathComponent, directoryFlags)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        let descriptor = openat(directory, file.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else {
            close(descriptor)
            return nil
        }
        return (descriptor, info.st_size)
    }

    private static func makeSource(descriptor: Int32, size: off_t) -> CGImageSource? {
        // Read bytes from the already-open file without copying the entire compressed image into memory.
        let context = UnsafeMutableRawPointer(bitPattern: Int(descriptor) + 1)
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { context, buffer, offset, count in
                let descriptor = Int32(Int(bitPattern: context) - 1)
                return max(0, pread(descriptor, buffer, count, offset))
            },
            releaseInfo: { context in close(Int32(Int(bitPattern: context) - 1)) }
        )
        guard let provider = CGDataProvider(directInfo: context, size: size, callbacks: &callbacks) else {
            close(descriptor)
            return nil
        }
        guard let source = CGImageSourceCreateWithDataProvider(provider, headerOptions),
              let identifier = CGImageSourceGetType(source) as String?,
              UTType(identifier)?.conforms(to: .image) == true else { return nil }
        return source
    }
}
