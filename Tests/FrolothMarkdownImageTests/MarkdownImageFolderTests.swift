import CoreGraphics
import Foundation
import ImageIO
import FrolothMarkdownImage
import Testing
import UniformTypeIdentifiers

struct MarkdownImageFolderTests {
    private static func temporaryFolder(subfolder: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: subfolder),
                                                withIntermediateDirectories: true)
        return folder
    }

    @Test func safePathIsOneVisibleFileInTheSubfolder() {
        let images = MarkdownImageFolder(name: "images")
        for path in ["images/a.png", "images/그림 이름.png", "images/a.b.c", "images/a..b"] {
            #expect(images.isSafePath(path), "\(path)")
        }
        let unsafe = [
            "", "images", "images/", "images/.", "images/..", "images/.hidden.png", "images/..a", "images/a/b.png",
            "images/..\\secret.png", "/images/a.png", "./images/a.png", "../images/a.png", "Images/a.png",
            "assets/a.png", "a.png", "images//a.png"
        ]
        for path in unsafe {
            #expect(!images.isSafePath(path), "\(path)")
        }
    }

    @Test func subfolderNameIsConfiguration() throws {
        let assets = MarkdownImageFolder(name: "assets")
        #expect(assets.isSafePath("assets/a.png"))
        #expect(!assets.isSafePath("images/a.png"))
        let folder = try Self.temporaryFolder(subfolder: "assets")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("PNG".utf8).write(to: folder.appending(path: "assets/a.png"))
        #expect(assets.file(path: "assets/a.png", in: folder)?.lastPathComponent == "a.png")
        #expect(MarkdownImageFolder(name: "images").file(path: "images/a.png", in: folder) == nil)
    }

    @Test func fileIsARegularFileThatIsNotALink() throws {
        let images = MarkdownImageFolder(name: "images")
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = FileManager.default
        let file = folder.appending(path: "images/chart.png")
        #expect(images.file(path: "images/chart.png", in: folder) == nil)
        try Data("PNG".utf8).write(to: file)
        #expect(images.file(path: "images/chart.png", in: folder)?.standardizedFileURL == file.standardizedFileURL)

        let outside = folder.appending(path: "secret.png")
        try Data("PNG".utf8).write(to: outside)
        try manager.createSymbolicLink(at: folder.appending(path: "images/link.png"), withDestinationURL: outside)
        try manager.createDirectory(at: folder.appending(path: "images/folder.png"), withIntermediateDirectories: false)
        try Data("PNG".utf8).write(to: folder.appending(path: "images/.hidden.png"))
        for path in ["images/link.png", "images/folder.png", "images/.hidden.png", "images/../secret.png",
                     "secret.png"] {
            #expect(images.file(path: path, in: folder) == nil, "\(path)")
        }
    }

    @Test func linkedSubfolderIsRejected() throws {
        let images = MarkdownImageFolder(name: "images")
        let folder = try Self.temporaryFolder(subfolder: "real")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("PNG".utf8).write(to: folder.appending(path: "real/chart.png"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "images"),
                                                   withDestinationURL: folder.appending(path: "real"))
        #expect(images.file(path: "images/chart.png", in: folder) == nil)
        #expect(MarkdownImageFolder(name: "real").file(path: "real/chart.png", in: folder) != nil)
    }

    @Test func svgBytesUseTheContainedFileAndSizeLimit() throws {
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "images/icon.svg")
        let data = Data("<svg/>".utf8)
        try data.write(to: file)
        #expect(MarkdownImageDecoder.svgData(at: file) == data)

        let outside = folder.appending(path: "outside.svg")
        try FileManager.default.moveItem(at: file, to: outside)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
        #expect(MarkdownImageDecoder.svgData(at: file) == nil)

        let oversized = folder.appending(path: "images/oversized.svg")
        try Data(count: 1_024 * 1_024 + 1).write(to: oversized)
        #expect(MarkdownImageDecoder.svgData(at: oversized) == nil)
    }

    @Test func ac1_9DownsamplesLargeImageToTargetWidth() throws {
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "images/large.png")
        try Self.writeImage(file, type: .png, size: CGSize(width: 4_096, height: 2_048))
        #expect(MarkdownImageDecoder.pixelSize(at: file) == CGSize(width: 4_096, height: 2_048))
        let decoded = try #require(MarkdownImageDecoder.decode(at: file, targetPixelWidth: 320))
        #expect(decoded.pixelSize == CGSize(width: 320, height: 160))
        #expect(decoded.frames.count == 1)
    }

    @Test func ac1_9KeepsPortraitAspectRatioAndNeverUpscales() throws {
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "images/portrait.png")
        try Self.writeImage(file, type: .png, size: CGSize(width: 80, height: 240))
        let reduced = MarkdownImageDecoder.decode(at: file, targetPixelWidth: 40)
        let unchanged = MarkdownImageDecoder.decode(at: file, targetPixelWidth: 480)
        #expect(reduced?.pixelSize == CGSize(width: 40, height: 120))
        #expect(unchanged?.pixelSize == CGSize(width: 80, height: 240))
    }

    @Test func ac1_9DecodesAnimationFramesAndTheirDelays() throws {
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        for type: UTType in [.gif, .png] {
            let file = folder.appending(path: "images/animated.\(type.preferredFilenameExtension ?? "image")")
            try Self.writeImage(file, type: type, size: CGSize(width: 40, height: 24), delays: [0.07, 0.23, 0.41])
            let decoded = try #require(MarkdownImageDecoder.decode(at: file, targetPixelWidth: 20))
            #expect(decoded.pixelSize == CGSize(width: 20, height: 12))
            #expect(decoded.frames.map { Int(($0.delay * 100).rounded()) } == [7, 23, 41], "\(type)")
            #expect(decoded.frames.allSatisfy { $0.image.width == 20 && $0.image.height == 12 })
        }
    }

    @Test func clipboardUsesTheOriginalRasterEncoding() throws {
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        for type: UTType in [.gif, .png] {
            let file = folder.appending(path: "images/figure")
            try Self.writeImage(file, type: type, size: CGSize(width: 20, height: 12), delays: [0.07, 0.41])
            let bytes = try Data(contentsOf: file)
            let (encoded, identifier) = try #require(MarkdownImageDecoder.encodedImage(at: file))
            #expect(encoded == bytes)
            #expect(identifier == type.identifier)
        }
    }

    @Test func ac1_9BoundsAnimationFramesAndKeepsTheDuration() throws {
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "images/long.gif")
        try Self.writeImage(file, type: .gif, size: CGSize(width: 8, height: 8),
                            delays: Array(repeating: 0.1, count: 121))
        let decoded = try #require(MarkdownImageDecoder.decode(at: file, targetPixelWidth: 8))
        #expect(decoded.frames.count == 120)
        #expect(abs(decoded.frames.reduce(0) { $0 + $1.delay } - 12.1) < 0.001)
        let bytes = decoded.frames.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
        #expect(bytes <= 32 * 1_024 * 1_024)
    }

    @Test func ac1_10MissingAndNonImageFilesFail() throws {
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "images/image.png")
        #expect(MarkdownImageDecoder.pixelSize(at: file) == nil)
        #expect(MarkdownImageDecoder.decode(at: file, targetPixelWidth: 40) == nil)
        try Data("Not an image".utf8).write(to: file)
        #expect(MarkdownImageDecoder.pixelSize(at: file) == nil)
        #expect(MarkdownImageDecoder.decode(at: file, targetPixelWidth: 40) == nil)
        try Self.writeImage(file, type: .png, size: CGSize(width: 16, height: 8))
        #expect(MarkdownImageDecoder.decode(at: file, targetPixelWidth: 40)?.pixelSize == CGSize(width: 16, height: 8))
    }

    @Test func ac1_11RefusesOutsidePathSymbolicLinkAndRemoteURL() throws {
        let folder = try Self.temporaryFolder(subfolder: "images")
        defer { try? FileManager.default.removeItem(at: folder) }
        let images = MarkdownImageFolder(name: "images")
        let target = folder.appending(path: "outside.png")
        let link = folder.appending(path: "images/link.png")
        let address = try #require(URL(string: "https://example.invalid/images/chart.png"))
        try Self.writeImage(target, type: .png, size: CGSize(width: 16, height: 8))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        for path in ["images/../outside.png", "images/link.png", address.absoluteString] {
            #expect(images.file(path: path, in: folder) == nil, "\(path)")
        }
        #expect(MarkdownImageDecoder.encodedImage(at: link) == nil)
        #expect(MarkdownImageDecoder.encodedImage(at: address) == nil)
        #expect(MarkdownImageDecoder.pixelSize(at: link) == nil)
        #expect(MarkdownImageDecoder.decode(at: link, targetPixelWidth: 40) == nil)
        #expect(MarkdownImageDecoder.decode(at: address, targetPixelWidth: 40) == nil)
    }

    private static func writeImage(_ file: URL, type: UTType, size: CGSize, delays: [Double] = []) throws {
        let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString,
                                                                      max(1, delays.count), nil))
        for (index, delay) in (delays.isEmpty ? [0] : delays).enumerated() {
            context.setFillColor(red: index.isMultiple(of: 2) ? 1 : 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(origin: .zero, size: size))
            let frame = try #require(context.makeImage())
            let dictionary = type == .gif ? kCGImagePropertyGIFDictionary : kCGImagePropertyPNGDictionary
            let delayKey = type == .gif ? kCGImagePropertyGIFUnclampedDelayTime : kCGImagePropertyAPNGUnclampedDelayTime
            let properties = [dictionary: [delayKey: delay]] as CFDictionary
            CGImageDestinationAddImage(destination, frame, delays.isEmpty ? nil : properties)
        }
        try #require(CGImageDestinationFinalize(destination))
    }
}
