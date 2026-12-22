// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "OpenCaptureLibs",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OCCore", targets: ["OCCore"]),
        .library(name: "OCPlatform", targets: ["OCPlatform"]),
        .library(name: "OCDesign", targets: ["OCDesign"]),
        .library(name: "OCHotkeys", targets: ["OCHotkeys"]),
        .library(name: "OCSettings", targets: ["OCSettings"]),
        .library(name: "OCUISettings", targets: ["OCUISettings"]),
        .library(name: "OCBackground", targets: ["OCBackground"]),
        .library(name: "OCText", targets: ["OCText"]),
        .library(name: "OCAnnotation", targets: ["OCAnnotation"]),
        .library(name: "OCCapture", targets: ["OCCapture"]),
        .library(name: "OCScroll", targets: ["OCScroll"]),
        .library(name: "OCExport", targets: ["OCExport"]),
        .library(name: "OCUIOverlay", targets: ["OCUIOverlay"]),
        .library(name: "OCUIEditor", targets: ["OCUIEditor"]),
        .library(name: "OCHistory", targets: ["OCHistory"]),
        .library(name: "OCUIHistory", targets: ["OCUIHistory"]),
        .library(name: "OCRecording", targets: ["OCRecording"]),
        .library(name: "OCUIRecording", targets: ["OCUIRecording"]),
        .library(name: "OCStudio", targets: ["OCStudio"]),
        .library(name: "OCUIStudio", targets: ["OCUIStudio"]),
    ],
    targets: [
        .target(
            name: "OCCore",
            path: "Sources/OCCore"
        ),
        .target(
            name: "OCBackground",
            dependencies: ["OCCore"],
            path: "Sources/OCBackground"
        ),
        .target(
            name: "OCText",
            dependencies: ["OCCore"],
            path: "Sources/OCText"
        ),
        .target(
            name: "OCAnnotation",
            dependencies: ["OCCore", "OCBackground", "OCText"],
            path: "Sources/OCAnnotation"
        ),
        .target(
            name: "OCCapture",
            dependencies: ["OCCore"],
            path: "Sources/OCCapture"
        ),
        .target(
            name: "OCScroll",
            dependencies: ["OCCore"],
            path: "Sources/OCScroll"
        ),
        .target(
            name: "OCExport",
            dependencies: ["OCCore", "OCSettings"],
            path: "Sources/OCExport"
        ),
        .target(
            name: "OCUIOverlay",
            dependencies: ["OCCore", "OCDesign", "OCCapture", "OCExport", "OCPlatform", "OCSettings"],
            path: "Sources/OCUIOverlay",
            resources: [.process("Resources")]
        ),
        .target(
            name: "OCUIEditor",
            dependencies: [
                "OCCore", "OCDesign", "OCPlatform", "OCAnnotation", "OCBackground", "OCExport", "OCSettings",
                "OCText",
            ],
            path: "Sources/OCUIEditor",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "capture-benchmark",
            dependencies: [
                "OCAnnotation", "OCBackground", "OCCapture", "OCCore", "OCExport", "OCHistory",
                "OCRecording", "OCScroll", "OCSettings", "OCStudio", "OCText",
            ],
            path: "Tools/Benchmark"
        ),
        .executableTarget(
            name: "opencapture-mcp",
            dependencies: [
                "OCCore", "OCPlatform", "OCSettings",
                "OCText", "OCBackground", "OCAnnotation",
                "OCExport", "OCScroll", "OCCapture",
                "OCRecording", "OCStudio", "OCHistory",
            ],
            path: "Tools/MCP",
            exclude: ["README.md"]
        ),
        .target(
            name: "OCPlatform",
            dependencies: ["OCCore"],
            path: "Sources/OCPlatform"
        ),
        .target(
            name: "OCDesign",
            dependencies: ["OCCore"],
            path: "Sources/OCDesign",
            resources: [.process("Resources")]
        ),
        .target(
            name: "OCHotkeys",
            dependencies: ["OCCore"],
            path: "Sources/OCHotkeys",
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .target(
            name: "OCSettings",
            dependencies: ["OCCore"],
            path: "Sources/OCSettings"
        ),
        .target(
            name: "OCUISettings",
            dependencies: ["OCCore", "OCDesign", "OCHotkeys", "OCPlatform", "OCSettings"],
            path: "Sources/OCUISettings",
            resources: [.process("Resources")]
        ),
        .target(
            name: "OCHistory",
            dependencies: ["OCCore"],
            path: "Sources/OCHistory"
        ),
        .target(
            name: "OCRecording",
            dependencies: ["OCCore", "OCExport"],
            path: "Sources/OCRecording"
        ),
        .target(
            name: "OCStudio",
            dependencies: ["OCCore", "OCBackground", "OCExport", "OCRecording"],
            path: "Sources/OCStudio"
        ),
        .target(
            name: "OCUIStudio",
            dependencies: ["OCCore", "OCDesign", "OCBackground", "OCRecording", "OCStudio"],
            path: "Sources/OCUIStudio",
            resources: [.process("Resources")]
        ),
        .target(
            name: "OCUIHistory",
            dependencies: ["OCCore", "OCDesign", "OCHistory"],
            path: "Sources/OCUIHistory",
            resources: [.process("Resources")]
        ),
        .target(
            name: "OCUIRecording",
            dependencies: ["OCCore", "OCDesign", "OCRecording", "OCSettings"],
            path: "Sources/OCUIRecording",
            resources: [.process("Resources")]
        ),
        .target(
            name: "TestSupport",
            dependencies: ["OCCore"],
            path: "Tests/TestSupport"
        ),
        .testTarget(
            name: "OCCoreTests",
            dependencies: ["OCCore", "TestSupport"],
            path: "Tests/OCCoreTests"
        ),
        .testTarget(
            name: "OCPlatformTests",
            dependencies: ["OCPlatform", "OCCore", "TestSupport"],
            path: "Tests/OCPlatformTests"
        ),
        .testTarget(
            name: "OCDesignTests",
            dependencies: ["OCDesign", "OCCore"],
            path: "Tests/OCDesignTests"
        ),
        .testTarget(
            name: "OCHotkeysTests",
            dependencies: ["OCHotkeys", "OCCore"],
            path: "Tests/OCHotkeysTests"
        ),
        .testTarget(
            name: "OCSettingsTests",
            dependencies: ["OCSettings", "OCCore", "TestSupport"],
            path: "Tests/OCSettingsTests"
        ),
        .testTarget(
            name: "OCUISettingsTests",
            dependencies: ["OCCore", "OCHotkeys", "OCPlatform", "OCSettings", "OCUISettings"],
            path: "Tests/OCUISettingsTests"
        ),
        .testTarget(
            name: "OCBackgroundTests",
            dependencies: ["OCBackground", "OCCore", "TestSupport"],
            path: "Tests/OCBackgroundTests"
        ),
        .testTarget(
            name: "OCTextTests",
            dependencies: ["OCText", "OCCore", "TestSupport"],
            path: "Tests/OCTextTests",
            exclude: ["Corpus/record.json"]
        ),
        .testTarget(
            name: "OCAnnotationTests",
            dependencies: ["OCAnnotation", "OCBackground", "OCCore", "OCText", "TestSupport"],
            path: "Tests/OCAnnotationTests"
        ),
        .testTarget(
            name: "OCUIEditorTests",
            dependencies: [
                "OCCore", "OCAnnotation", "OCBackground", "OCExport", "OCSettings", "OCUIEditor", "TestSupport",
            ],
            path: "Tests/OCUIEditorTests"
        ),
        .testTarget(
            name: "OCCaptureTests",
            dependencies: ["OCCapture", "OCCore", "TestSupport"],
            path: "Tests/OCCaptureTests"
        ),
        .testTarget(
            name: "OCScrollTests",
            dependencies: ["OCScroll", "OCCore", "TestSupport"],
            path: "Tests/OCScrollTests"
        ),
        .testTarget(
            name: "OCExportTests",
            dependencies: ["OCExport", "OCCore", "OCSettings", "TestSupport"],
            path: "Tests/OCExportTests"
        ),
        .testTarget(
            name: "OCUIOverlayTests",
            dependencies: [
                "OCCapture", "OCCore", "OCExport", "OCPlatform", "OCSettings", "OCUIOverlay", "TestSupport",
            ],
            path: "Tests/OCUIOverlayTests"
        ),
        .testTarget(
            name: "OCHistoryTests",
            dependencies: ["OCHistory", "OCCore", "TestSupport"],
            path: "Tests/OCHistoryTests"
        ),
        .testTarget(
            name: "OCUIHistoryTests",
            dependencies: ["OCCore", "OCHistory", "OCUIHistory"],
            path: "Tests/OCUIHistoryTests"
        ),
        .testTarget(
            name: "OCRecordingTests",
            dependencies: ["OCCore", "OCExport", "OCRecording", "TestSupport"],
            path: "Tests/OCRecordingTests"
        ),
        .testTarget(
            name: "OCUIRecordingTests",
            dependencies: ["OCCore", "OCRecording", "OCSettings", "OCUIRecording"],
            path: "Tests/OCUIRecordingTests"
        ),
        .testTarget(
            name: "OCStudioTests",
            dependencies: ["OCCore", "OCBackground", "OCExport", "OCRecording", "OCStudio", "TestSupport"],
            path: "Tests/OCStudioTests"
        ),
        .testTarget(
            name: "OCUIStudioTests",
            dependencies: ["OCCore", "OCDesign", "OCRecording", "OCStudio", "OCUIStudio"],
            path: "Tests/OCUIStudioTests"
        ),
        .testTarget(
            name: "ArchitectureTests",
            path: "Tests/ArchitectureTests",
            resources: [.process("Fixtures")]
        ),
        .testTarget(
            name: "GoldenTests",
            dependencies: [
                "OCAnnotation", "OCBackground", "OCCapture", "OCCore", "OCExport", "OCRecording", "OCScroll",
                "OCSettings", "OCStudio", "TestSupport",
            ],
            path: "Tests/GoldenTests",
            resources: [.process("References")]
        ),
        .testTarget(
            name: "MCPTests",
            dependencies: [
                "opencapture-mcp",
                "OCCore", "OCPlatform", "OCSettings",
                "OCText", "OCBackground", "OCAnnotation",
                "OCExport", "OCScroll", "OCCapture",
                "OCRecording", "OCStudio", "OCHistory",
                "TestSupport",
            ],
            path: "Tests/MCPTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
