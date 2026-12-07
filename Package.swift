// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FrolothMarkdown",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "FrolothMarkdown", targets: ["FrolothMarkdown"]),
        .library(name: "FrolothMarkdownImage", targets: ["FrolothMarkdownImage"]),
        .library(name: "FrolothLaTeX", targets: ["FrolothLaTeX"]),
        .library(name: "FrolothCodeSyntax", targets: ["FrolothCodeSyntax"]),
        .library(name: "FrolothMermaid", targets: ["FrolothMermaid"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-cmark", exact: "0.9.0")
    ],
    targets: [
        .target(
            name: "FrolothMarkdown",
            dependencies: [
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark")
            ]
        ),
        .target(name: "FrolothMarkdownImage"),
        .target(name: "FrolothLaTeX"),
        .target(name: "FrolothCodeSyntax"),
        .target(name: "FrolothMermaid"),
        .testTarget(name: "FrolothMarkdownTests", dependencies: ["FrolothMarkdown"]),
        .testTarget(name: "FrolothMarkdownImageTests", dependencies: ["FrolothMarkdownImage"]),
        .testTarget(name: "FrolothLaTeXTests", dependencies: ["FrolothLaTeX"]),
        .testTarget(name: "FrolothCodeSyntaxTests", dependencies: ["FrolothCodeSyntax"]),
        .testTarget(name: "FrolothMermaidTests", dependencies: ["FrolothMermaid"])
    ]
)
