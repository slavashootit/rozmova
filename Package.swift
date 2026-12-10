// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Rozmova",
    platforms: [.macOS(.v14)],
    products: [
        // Only the app is a product so `swift build -c release` does not compile the test harness.
        .executable(name: "Rozmova", targets: ["Rozmova"]),
    ],
    dependencies: [
        // Parakeet speech recognition on the Neural Engine.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7"),
    ],
    targets: [
        // App logic (testable). The thin executable below only starts AppKit.
        .target(
            name: "RozmovaCore",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/Rozmova",
            // So RozmovaTestSupport / RozmovaLogicTests can `@testable import` without full Xcode.
            // App-only package; unsafe flags are fine (not published as a library).
            // Always on: `swift build -c release` still type-checks sibling test targets.
            swiftSettings: [.unsafeFlags(["-enable-testing"])],
            // Not autolinked by `swift build`; without AVKit the player crashes at runtime.
            linkerSettings: [.linkedFramework("AVKit"), .linkedFramework("EventKit")]
        ),
        .executableTarget(
            name: "Rozmova",
            dependencies: ["RozmovaCore"],
            path: "Sources/RozmovaExec"
        ),
        // Shared suite: works without full Xcode (Command Line Tools only).
        .target(
            name: "RozmovaTestSupport",
            dependencies: ["RozmovaCore"],
            path: "Tests/RozmovaTestSupport"
        ),
        .executableTarget(
            name: "RozmovaLogicTests",
            dependencies: ["RozmovaTestSupport"],
            path: "Tests/RozmovaLogicTests"
        ),
        // Offscreen PNGs of the calls window. Not a product, so `swift build --product Rozmova` skips it.
        .executableTarget(
            name: "RozmovaDesignShots",
            dependencies: ["RozmovaCore"],
            path: "Sources/RozmovaDesignShots"
        ),
        // `swift test` on CI / machines with Xcode (XCTest framework).
        .testTarget(
            name: "RozmovaTests",
            dependencies: ["RozmovaTestSupport"],
            path: "Tests/RozmovaTests"
        ),
    ]
)
