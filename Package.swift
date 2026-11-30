// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OozooMarkdown",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "OozooMarkdown", targets: ["OozooMarkdown"]),
        .library(name: "OozooMarkdownImage", targets: ["OozooMarkdownImage"]),
        .library(name: "OozooLaTeX", targets: ["OozooLaTeX"]),
        .library(name: "OozooCodeSyntax", targets: ["OozooCodeSyntax"]),
        .library(name: "OozooMermaid", targets: ["OozooMermaid"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-cmark", exact: "0.9.0")
    ],
    targets: [
        .target(
            name: "OozooMarkdown",
            dependencies: [
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark")
            ]
        ),
        .target(name: "OozooMarkdownImage"),
        .target(name: "OozooLaTeX"),
        .target(name: "OozooCodeSyntax"),
        .target(name: "OozooMermaid"),
        .testTarget(name: "OozooMarkdownTests", dependencies: ["OozooMarkdown"]),
        .testTarget(name: "OozooMarkdownImageTests", dependencies: ["OozooMarkdownImage"]),
        .testTarget(name: "OozooLaTeXTests", dependencies: ["OozooLaTeX"]),
        .testTarget(name: "OozooCodeSyntaxTests", dependencies: ["OozooCodeSyntax"]),
        .testTarget(name: "OozooMermaidTests", dependencies: ["OozooMermaid"])
    ]
)
