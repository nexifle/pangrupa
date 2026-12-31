// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Pangrupa",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "PangrupaGeometry", targets: ["PangrupaGeometry"]),
        .library(name: "PangrupaScript", targets: ["PangrupaScript"]),
        .library(name: "PangrupaCore", targets: ["PangrupaCore"]),
        .library(name: "PangrupaDesign", targets: ["PangrupaDesign"]),
        .executable(name: "pangrupa", targets: ["pangrupa"]),
        .executable(name: "pangrupa-bundle", targets: ["pangrupa-bundle"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", exact: "2.30.0"),
        .package(url: "https://github.com/hummingbird-project/swift-websocket.git", exact: "1.6.2"),
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.106.1"),
        .package(url: "https://github.com/apple/swift-nio-extras.git", exact: "1.35.6"),
        .package(url: "https://github.com/apple/swift-http-types.git", exact: "1.9.0"),
        .package(url: "https://github.com/apple/swift-log", exact: "1.18.0"),
        .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", exact: "2.13.0"),
    ],
    targets: [
        .executableTarget(name: "PangrupaAssetCompiler"),
        .plugin(name: "EmbedAssets", capability: .buildTool(), dependencies: ["PangrupaAssetCompiler"]),
        .target(name: "PangrupaServer", dependencies: [
            "PangrupaCLIKit", "PangrupaCore", "PangrupaScript", "PangrupaGeometry",
            .target(name: "PangrupaDesign", condition: .when(platforms: [.macOS])),
            .product(name: "HummingbirdCore", package: "hummingbird"),
            .product(name: "WSCore", package: "swift-websocket"),
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOPosix", package: "swift-nio"),
            .product(name: "NIOHTTP1", package: "swift-nio"),
            .product(name: "NIOWebSocket", package: "swift-nio"),
            .product(name: "NIOHTTPTypes", package: "swift-nio-extras"),
            .product(name: "NIOHTTPTypesHTTP1", package: "swift-nio-extras"),
            .product(name: "HTTPTypes", package: "swift-http-types"),
            .product(name: "Logging", package: "swift-log"),
            .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
        ], linkerSettings: [
            .linkedLibrary("Shell32", .when(platforms: [.windows])),
            .linkedLibrary("User32", .when(platforms: [.windows])),
        ], plugins: ["EmbedAssets"]),
        .executableTarget(name: "pangrupa", dependencies: ["PangrupaServer", "PangrupaCLIKit"]),
        .testTarget(name: "PangrupaServerTests", dependencies: ["PangrupaServer", "PangrupaCore"]),
        .target(
            name: "CManifold",
            path: "Sources/CManifold",
            exclude: ["manifold/LICENSE"],
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("manifold/include"),
                .headerSearchPath("manifold/src"),
                .define("MANIFOLD_PAR", to: "-1"),
                // Vendored Manifold 3.5.5 triggers -Wshorten-64-to-32 under SwiftBuild's default Clang flags.
                .unsafeFlags(["-Wno-shorten-64-to-32"]),
            ]
        ),
        .target(
            name: "PangrupaGeometry",
            dependencies: ["CManifold"],
            path: "Sources/PangrupaGeometry"
        ),
        .target(
            name: "PangrupaScript",
            dependencies: ["PangrupaGeometry"],
            path: "Sources/PangrupaScript"
        ),
        .target(
            name: "PangrupaCore",
            dependencies: ["PangrupaGeometry", "PangrupaScript"],
            path: "Sources/PangrupaCore",
            resources: [.copy("Resources")],
            linkerSettings: [.linkedLibrary("Advapi32", .when(platforms: [.windows]))],
            plugins: ["EmbedAssets"]
        ),
        .target(
            name: "PangrupaDesign",
            dependencies: ["PangrupaGeometry"],
            path: "Sources/PangrupaDesign",
            resources: [.copy("Resources")]
        ),
        // Release assets, CLI argument parsing, formatting and the settings-key
        // mapping the CLI shares with its tests. Pure Swift, no UI backend.
        .target(
            name: "PangrupaCLIKit",
            dependencies: ["PangrupaCore", "PangrupaGeometry", "PangrupaScript", "PangrupaDesign"],
            path: "Sources/PangrupaCLIKit"
        ),
        .executableTarget(
            name: "pangrupa-bundle",
            dependencies: ["PangrupaCLIKit", "PangrupaGeometry"],
            path: "Sources/pangrupa-bundle"
        ),
        // Also runs the `examples/*.pgs` recipe suite, which needs the
        // interpreter and the CAD engine seam to prove the dialect end to end.
        .testTarget(
            name: "PangrupaGeometryTests",
            dependencies: ["PangrupaGeometry", "PangrupaScript", "PangrupaCore"],
            path: "Tests/PangrupaGeometryTests"
        ),
        .testTarget(
            name: "PangrupaScriptTests",
            dependencies: ["PangrupaScript", "PangrupaGeometry"],
            path: "Tests/PangrupaScriptTests"
        ),
        .testTarget(
            name: "PangrupaCoreTests",
            dependencies: ["PangrupaCore"],
            path: "Tests/PangrupaCoreTests"
        ),
        .testTarget(
            name: "PangrupaDesignTests",
            dependencies: ["PangrupaDesign", "PangrupaGeometry"],
            path: "Tests/PangrupaDesignTests"
        ),
        .testTarget(
            name: "PangrupaCLITests",
            dependencies: [
                "PangrupaCLIKit", "PangrupaCore", "PangrupaGeometry", "PangrupaScript",
                "PangrupaDesign",
            ],
            path: "Tests/PangrupaCLITests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
