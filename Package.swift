// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LiveTranslate",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.8", traits: ["Diarizer"]),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.11.1"),
    ],
    targets: [
        .executableTarget(
            name: "LiveTranslate",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio"), .product(name: "Sparkle", package: "Sparkle"), "llama"],
            // Where the frameworks are: beside a plain build, and in the app that build-app.sh makes.
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
            ])]
        ),
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13665/llama-b13665-xcframework.zip",
            checksum: "edbd73d55c4a3e103c119b8de9645b2fbcb7a75c9f6d069b2fd4969e317ddce5"
        ),
        .testTarget(name: "LiveTranslateTests", dependencies: ["LiveTranslate"]),
    ]
)
