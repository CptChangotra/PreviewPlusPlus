// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PreviewPlusPlusKit",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "PreviewPlusPlus", targets: ["PreviewApp"]),
        .library(name: "PreviewCore", targets: ["PreviewCore"]),
        .library(name: "PreviewPDF", targets: ["PreviewPDF"]),
        .library(name: "PreviewMarkdown", targets: ["PreviewMarkdown"]),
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
                "PreviewImage",
                "PreviewAI"
            ],
            exclude: ["Resources"]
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
            name: "PreviewMarkdownTests",
            dependencies: ["PreviewMarkdown", "PreviewCore"]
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
                "PreviewImage",
                "PreviewAI"
            ]
        )
    ]
)
