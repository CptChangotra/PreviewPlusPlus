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
        .library(name: "PreviewCore", targets: ["PreviewCore"]),
        .library(name: "PreviewPDF", targets: ["PreviewPDF"]),
        .library(name: "PreviewMarkdown", targets: ["PreviewMarkdown"]),
        .library(name: "PreviewEPUB", targets: ["PreviewEPUB"]),
        .library(name: "PreviewImage", targets: ["PreviewImage"]),
        .library(name: "PreviewAI", targets: ["PreviewAI"])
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
            dependencies: ["PreviewCore"],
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
                "PreviewAI"
            ],
            exclude: ["Resources"]
        ),
        .executableTarget(
            name: "PreviewCLI",
            dependencies: ["PreviewCore", "PreviewPDF", "PreviewEPUB"]
        ),
        .testTarget(
            name: "PreviewCoreTests",
            dependencies: ["PreviewCore"]
        ),
        .testTarget(
            name: "PreviewPDFTests",
            dependencies: ["PreviewPDF", "PreviewCore"]
        ),
        .testTarget(
            name: "PreviewAppTests",
            dependencies: ["PreviewApp", "PreviewCore", "PreviewPDF", "PreviewEPUB"]
        ),
        .testTarget(
            name: "PreviewMarkdownTests",
            dependencies: ["PreviewMarkdown", "PreviewCore"]
        ),
        .testTarget(
            name: "PreviewEPUBTests",
            dependencies: ["PreviewEPUB", "PreviewCore"]
        ),
        .testTarget(
            name: "PreviewAITests",
            dependencies: ["PreviewAI", "PreviewCore"]
        ),
        .testTarget(
            name: "PreviewIntegrationTests",
            dependencies: [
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
