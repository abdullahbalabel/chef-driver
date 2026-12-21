// swift-tools-version:6.2
import PackageDescription

// Read by Swift 6.2 and later toolchains instead of Package.swift. Identical except that FluidAudio is built
// with no traits: speech recognition only, without its TTS and diarizer subsystems and its bundled text
// normalization engine (a prebuilt binary). Keep the two manifests in sync.

let package = Package(
    name: "ChefDriver",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ChefDriver", targets: ["ChefDriver"]),
    ],
    dependencies: [
        // On-device speech recognition (Cohere Transcribe 2.0 Nano on the Neural Engine). Apache-2.0.
        // Pinned to the commit that adds the 2.0 v5 decoder with precomputed cross-attention K/V (#1237),
        // on top of the v3 encoder / v4 decoder `x * x` re-exports (#1242) of v0.18.7.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "e2097ea7cca9e1457c927d16e3aea97053f0e3b0",
                 traits: []),
    ],
    targets: [
        // Pure logic: action language, Claude stream protocol, prompt, agent loop. No AppKit.
        .target(
            name: "ChefCore",
            path: "Sources/ChefCore"
        ),
        // The macOS app: perception (AX + ScreenCaptureKit), actuation (CGEvent), overlay, panel, voice.
        .executableTarget(
            name: "ChefDriver",
            dependencies: [
                "ChefCore",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "Sources/ChefDriver",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreML"),
            ]
        ),
        .testTarget(
            name: "ChefCoreTests",
            dependencies: ["ChefCore"],
            path: "Tests/ChefCoreTests",
            exclude: ["Fixtures"]
        ),
        // Pure command-bar logic in the app target (anchors, surfaces, timing).
        .testTarget(
            name: "ChefDriverUITests",
            dependencies: ["ChefDriver"],
            path: "Tests/ChefDriverUITests"
        ),
    ],
    // Same language mode as Package.swift (tools 5.9).
    swiftLanguageModes: [.v5]
)

// Windows: only the shared brain, the engine process around it, and their tests. The Windows app itself is the
// C# project in windows/, which starts `chef-engine`. The macOS app and FluidAudio need Apple frameworks.
#if os(Windows)
package.dependencies = []
package.products = [.executable(name: "chef-engine", targets: ["ChefEngine"])]
package.targets = package.targets.filter { ["ChefCore", "ChefCoreTests"].contains($0.name) } + [
    .target(name: "ChefEngineKit", dependencies: ["ChefCore"], path: "Sources/ChefEngineKit"),
    .executableTarget(name: "ChefEngine", dependencies: ["ChefEngineKit"], path: "Sources/ChefEngine"),
    .testTarget(name: "ChefEngineTests", dependencies: ["ChefEngineKit", "ChefCore"], path: "Tests/ChefEngineTests"),
]
#endif
