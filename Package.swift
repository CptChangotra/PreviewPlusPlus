// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PreviewPlusPlusKit",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "Preview++", targets: ["PreviewApp"]),
        .executable(name: "ppp", targets: ["PreviewCLI"]),
        .executable(name: "PreviewQuickLook", targets: ["PreviewQuickLook"]),
        .library(name: "PreviewCore", targets: ["PreviewCore"]),
        .library(name: "PreviewPDF", targets: ["PreviewPDF"]),
        .library(name: "PreviewMarkdown", targets: ["PreviewMarkdown"]),
        .library(name: "PreviewEPUB", targets: ["PreviewEPUB"]),
        .library(name: "PreviewImage", targets: ["PreviewImage"]),
        .library(name: "PreviewTerminal", targets: ["PreviewTerminal"]),
        .library(name: "PreviewAI", targets: ["PreviewAI"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.7.3")
    ],
    targets: [
        .target(
            name: "PreviewCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .target(
            name: "PreviewPDF",
            dependencies: ["PreviewCore"]
        ),
        .target(
            name: "PreviewMarkdown",
            dependencies: ["PreviewCore", .product(name: "Markdown", package: "swift-markdown")],
            resources: [.copy("Resources/mermaid.min.js"), .copy("Resources/Mermaid-LICENSE.txt"),
                        .copy("Resources/mathjax-tex-svg.js"), .copy("Resources/MathJax-LICENSE.txt")]
        ),
        .target(
            name: "PreviewEPUB",
            dependencies: ["PreviewCore"]
        ),
        .target(
            name: "PreviewImage",
            dependencies: ["PreviewCore"]
        ),
        .target(
            name: "PreviewTerminal",
            dependencies: ["PreviewCore"]
        ),
        .target(
            name: "PreviewAI",
            dependencies: ["PreviewCore"]
        ),
        .executableTarget(
            name: "PreviewApp",
            dependencies: [
                "PreviewCore",
                "PreviewPDF",
                "PreviewMarkdown",
                "PreviewEPUB",
                "PreviewImage",
                "PreviewTerminal",
                "PreviewAI"
            ],
            exclude: ["Resources"]
        ),
        .executableTarget(
            name: "PreviewCLI",
            dependencies: ["PreviewCore", "PreviewPDF", "PreviewEPUB"]
        ),
        .executableTarget(
            name: "PreviewQuickLook",
            dependencies: ["PreviewMarkdown", "PreviewEPUB"],
            exclude: ["Resources"]
        ),
        // Keeps the windows tests open off the screen of whoever is running them.
        .target(
            name: "BackgroundTestWindows",
            path: "Tests/BackgroundTestWindows",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .testTarget(
            name: "PreviewCoreTests",
            dependencies: ["BackgroundTestWindows", "PreviewCore"]
        ),
        .testTarget(
            name: "PreviewPDFTests",
            dependencies: ["BackgroundTestWindows", "PreviewPDF", "PreviewCore"]
        ),
        .testTarget(
            name: "PreviewAppTests",
            dependencies: ["BackgroundTestWindows", "PreviewApp", "PreviewCore", "PreviewPDF", "PreviewEPUB", "PreviewImage"]
        ),
        .testTarget(
            name: "PreviewMarkdownTests",
            dependencies: ["BackgroundTestWindows", "PreviewMarkdown", "PreviewCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "PreviewEPUBTests",
            dependencies: ["BackgroundTestWindows", "PreviewEPUB", "PreviewCore"]
        ),
        .testTarget(
            name: "PreviewQuickLookTests",
            dependencies: ["BackgroundTestWindows", "PreviewQuickLook"]
        ),
        .testTarget(
            name: "PreviewTerminalTests",
            dependencies: ["BackgroundTestWindows", "PreviewTerminal"]
        ),
        .testTarget(
            name: "PreviewAITests",
            dependencies: ["PreviewAI", "PreviewCore"]
        ),
        .testTarget(
            name: "PreviewIntegrationTests",
            dependencies: [
                "BackgroundTestWindows",
                "PreviewCLI",
                "PreviewCore",
                "PreviewPDF",
                "PreviewMarkdown",
                "PreviewEPUB",
                "PreviewImage",
                "PreviewAI"
            ]
        )
    ]
)
