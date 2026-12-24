// swift-tools-version:5.9
import PackageDescription

// The Egyptian speech model's runtime (llama.cpp) is built once by scripts/build_ears.sh and is part of the app where
// CHEF_EARS says where it is; scripts/build_app.sh does both. A plain `swift build` needs nothing but Swift, and then
// listens with Apple's speech recognition only.
let ears = Context.environment["CHEF_EARS"] ?? ""

let package = Package(
    name: "ChefDriver",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ChefDriver", targets: ["ChefDriver"]),
    ],
    targets: [
        // Pure logic: action language, Claude stream protocol, prompt, agent loop. No AppKit.
        .target(
            name: "ChefCore",
            path: "Sources/ChefCore"
        ),
        // What a hand in front of the camera means: no camera, no screen, the same on every system.
        .target(name: "HandCore", path: "Sources/HandCore"),
        // QwenCleo-ASR through llama.cpp, or stand-ins that say it isn't here.
        .target(
            name: "CEars",
            path: "Ears",
            exclude: ["ears.cpp"],
            sources: ["absent.c"],
            cSettings: ears.isEmpty ? [] : [.define("CHEF_EARS")],
            linkerSettings: ears.isEmpty ? [] : [
                .unsafeFlags(["\(ears)/libchefears.a"]),
                .linkedLibrary("c++"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        ),
        // The macOS app: perception (AX + ScreenCaptureKit), actuation (CGEvent), overlay, panel, voice.
        .executableTarget(
            name: "ChefDriver",
            dependencies: ["ChefCore", "CEars", "HandCore"],
            path: "Sources/ChefDriver",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
            ]
        ),
        .testTarget(
            name: "ChefCoreTests",
            dependencies: ["ChefCore"],
            path: "Tests/ChefCoreTests",
            exclude: ["Fixtures"]
        ),
        .testTarget(name: "HandCoreTests", dependencies: ["HandCore"], path: "Tests/HandCoreTests"),
        // Pure command-bar logic in the app target (anchors, surfaces, timing).
        .testTarget(
            name: "ChefDriverUITests",
            dependencies: ["ChefDriver"],
            path: "Tests/ChefDriverUITests"
        ),
    ]
)

// Windows: only the shared brain, the engine process around it, and their tests. The Windows app itself is the
// C# project in windows/, which starts `chef-engine`. The macOS app needs Apple frameworks.
#if os(Windows)
package.products = [.executable(name: "chef-engine", targets: ["ChefEngine"]), .executable(name: "chef-hands", targets: ["ChefHands"])]
package.targets = package.targets.filter { ["ChefCore", "ChefCoreTests", "HandCore", "HandCoreTests"].contains($0.name) } + [
    .target(name: "ChefEngineKit", dependencies: ["ChefCore"], path: "Sources/ChefEngineKit"),
    .executableTarget(name: "ChefEngine", dependencies: ["ChefEngineKit"], path: "Sources/ChefEngine"),
    .testTarget(name: "ChefEngineTests", dependencies: ["ChefEngineKit", "ChefCore"], path: "Tests/ChefEngineTests"),
    // What a hand in front of the camera means, as a process of its own: a palm stops Chef also while his engine is busy.
    .target(name: "ChefHandsKit", dependencies: ["HandCore"], path: "Sources/ChefHandsKit"),
    .executableTarget(name: "ChefHands", dependencies: ["ChefHandsKit"], path: "Sources/ChefHands"),
    .testTarget(name: "ChefHandsTests", dependencies: ["ChefHandsKit", "HandCore"], path: "Tests/ChefHandsTests", exclude: ["Films", "Pictures"]),
]
#endif
