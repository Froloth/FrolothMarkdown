import Foundation
import FrolothMarkdownImage
import Testing

struct MarkdownImageSizeTests {
    @Test func inlineSVGKeepsItsIntrinsicSize() {
        let size = CGSize(width: 11, height: 20)
        #expect(MarkdownImageDecoder.displaySize(for: size, fitting: 357) == size)
    }

    @Test func wideSVGFitsTheBodyAndKeepsItsAspectRatio() {
        let size = CGSize(width: 560, height: 276.72424)
        let layout = MarkdownImageDecoder.displaySize(for: size, fitting: 357)
        #expect(abs(layout.width - 357) < 0.001)
        #expect(abs(layout.height - 176.4117) < 0.001)
    }

    @Test(arguments: [CGSize(width: 600, height: 400), CGSize(width: 2_000, height: 1_000)])
    func wideRasterFitsTheBodyAndKeepsItsAspectRatio(_ size: CGSize) {
        let layout = MarkdownImageDecoder.displaySize(for: size, fitting: 357)
        #expect(abs(layout.width - 357) < 0.001)
        #expect(abs(layout.height - (357 * size.height / size.width)) < 0.001)
    }

    @Test func smallRasterKeepsItsIntrinsicSize() {
        let size = CGSize(width: 120, height: 80)
        #expect(MarkdownImageDecoder.displaySize(for: size, fitting: 357) == size)
    }
}
