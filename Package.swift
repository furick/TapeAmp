// swift-tools-version: 5.10
import PackageDescription

let homebrewInclude = "/opt/homebrew/include"
let homebrewLib = "/opt/homebrew/lib"

let package = Package(
    name: "TapeAmp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "TapeAmp", targets: ["TapeAmpApp"]),
        .executable(name: "TapeAmpTestsRunner", targets: ["TapeAmpTestsRunner"]),
        .executable(name: "TapeAmpBenchmark", targets: ["TapeAmpBenchmark"]),
        .library(name: "TapeAmpAudio", targets: ["TapeAmpAudio"]),
        .library(name: "TapeAmpSources", targets: ["TapeAmpSources"]),
        .library(name: "TapeAmpLibrary", targets: ["TapeAmpLibrary"]),
        .library(name: "TapeAmpPlugins", targets: ["TapeAmpPlugins"]),
        .library(name: "TapeAmpUpdater", targets: ["TapeAmpUpdater"])
    ],
    targets: [
        .target(
            name: "CAudioBridge",
            path: "Sources/CAudioBridge",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-I\(homebrewInclude)", "-O2"])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L\(homebrewLib)",
                    "-lavformat",
                    "-lavcodec",
                    "-lavutil",
                    "-lsoxr",
                    "-lssh"
                ])
            ]
        ),
        .target(
            name: "TapeAmpSources",
            dependencies: ["CAudioBridge"],
            path: "Sources/TapeAmpSources",
            linkerSettings: [
                .linkedFramework("NetFS"),
                .linkedFramework("Network"),
                .linkedFramework("Security")
            ]
        ),
        .target(
            name: "TapeAmpAudio",
            dependencies: ["CAudioBridge", "TapeAmpSources"],
            path: "Sources/TapeAmpAudio",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Accelerate"),
                .linkedFramework("MediaPlayer")
            ]
        ),
        .target(
            name: "TapeAmpLibrary",
            dependencies: ["CAudioBridge", "TapeAmpSources"],
            path: "Sources/TapeAmpLibrary",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .target(
            name: "TapeAmpPlugins",
            dependencies: ["TapeAmpSources", "TapeAmpLibrary"],
            path: "Sources/TapeAmpPlugins",
            linkerSettings: [
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("Security")
            ]
        ),
        .target(
            name: "TapeAmpUpdater",
            path: "Sources/TapeAmpUpdater"
        ),
        .executableTarget(
            name: "TapeAmpApp",
            dependencies: [
                "TapeAmpAudio",
                "TapeAmpSources",
                "TapeAmpLibrary",
                "TapeAmpPlugins",
                "TapeAmpUpdater"
            ],
            path: "Sources/TapeAmpApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreImage"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "TapeAmpTestsRunner",
            dependencies: [
                "CAudioBridge",
                "TapeAmpAudio",
                "TapeAmpSources",
                "TapeAmpLibrary",
                "TapeAmpPlugins",
                "TapeAmpUpdater"
            ],
            path: "Sources/TapeAmpTestsRunner"
        ),
        .executableTarget(
            name: "TapeAmpBenchmark",
            dependencies: [
                "CAudioBridge",
                "TapeAmpAudio"
            ],
            path: "Sources/TapeAmpBenchmark",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AudioToolbox")
            ]
        )
    ]
)
