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
        .library(name: "PangrupaUI", targets: ["PangrupaUI"]),
        .executable(name: "pangrupa-local", targets: ["pangrupa-local"]),
        .executable(name: "pangrupa", targets: ["pangrupa"]),
        .executable(name: "pangrupa-cli", targets: ["pangrupa-cli"]),
        .executable(name: "pangrupa-bundle", targets: ["pangrupa-bundle"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", exact: "2.30.0"),
        .package(url: "https://github.com/hummingbird-project/hummingbird-websocket.git", exact: "2.8.2"),
        .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", exact: "2.13.0"),
        // Pinned so the graph resolves on every platform the UI backends cover.
        .package(url: "https://github.com/swift-android-sdk/swift-android-native.git", exact: "2.0.1"),
        .package(url: "https://github.com/moreSwift/AndroidKit", exact: "0.8.1"),
        .package(url: "https://github.com/moreSwift/swift-cross-ui", from: "0.9.0"),
        // The bitmap type SwiftCrossUI's `Image` takes; already in the graph as a
        // transitive dependency of swift-cross-ui, declared here so the UI layer
        // can import it directly.
        .package(url: "https://github.com/stackotter/swift-image-formats", .upToNextMinor(from: "0.6.0")),
    ],
    targets: [
        .executableTarget(name: "PangrupaAssetCompiler"),
        .plugin(name: "EmbedAssets", capability: .buildTool(), dependencies: ["PangrupaAssetCompiler"]),
        .target(name: "PangrupaServer", dependencies: [
            "PangrupaCLIKit", "PangrupaCore", "PangrupaScript", "PangrupaGeometry",
            .product(name: "Hummingbird", package: "hummingbird"),
            .product(name: "HummingbirdWebSocket", package: "hummingbird-websocket"),
            .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
        ], plugins: ["EmbedAssets"]),
        .executableTarget(name: "pangrupa-local", dependencies: ["PangrupaServer", "PangrupaCLIKit"]),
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
            plugins: ["EmbedAssets"]
        ),
        .target(
            name: "PangrupaDesign",
            dependencies: ["PangrupaGeometry"],
            path: "Sources/PangrupaDesign",
            resources: [.copy("Resources")]
        ),
        .systemLibrary(name: "COpenGL", pkgConfig: "gl"),
        .target(
            name: "PangrupaUI",
            dependencies: [
                "PangrupaCore",
                "PangrupaDesign",
                .target(name: "COpenGL", condition: .when(platforms: [.linux])),
                .product(name: "GtkBackend", package: "swift-cross-ui", condition: .when(platforms: [.linux])),
                .product(name: "SwiftCrossUI", package: "swift-cross-ui"),
                .product(name: "DefaultBackend", package: "swift-cross-ui"),
                .product(name: "ImageFormats", package: "swift-image-formats"),
                // The GTK widgets behind the Linux backend, used by `FieldSkin`
                // to flatten the toolkit's entry box onto the palette. Linux
                // only: the other backends paint their own native fields.
                .product(
                    name: "Gtk", package: "swift-cross-ui",
                    condition: .when(platforms: [.linux])
                ),
            ],
            path: "Sources/PangrupaUI",
            linkerSettings: [.linkedLibrary("cairo", .when(platforms: [.linux]))]
        ),
        .executableTarget(
            name: "pangrupa",
            dependencies: [
                "PangrupaUI", "PangrupaDesign", "PangrupaCore", "PangrupaGeometry",
                "PangrupaCLIKit",
            ],
            path: "Sources/pangrupa"
        ),
        // Release assets, CLI argument parsing, formatting and the settings-key
        // mapping the CLI shares with its tests. Pure Swift, no UI backend.
        .target(
            name: "PangrupaCLIKit",
            dependencies: ["PangrupaCore", "PangrupaGeometry", "PangrupaScript", "PangrupaDesign"],
            path: "Sources/PangrupaCLIKit"
        ),
        .executableTarget(
            name: "pangrupa-cli",
            dependencies: ["PangrupaCLIKit", "PangrupaCore", "PangrupaGeometry", "PangrupaScript"],
            path: "Sources/pangrupa-cli"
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
            name: "PangrupaUITests",
            // `pangrupa` is the executable that owns the offline demo provider
            // (`DemoTransport`), so the canned replies can be pinned here.
            dependencies: [
                "PangrupaUI", "PangrupaCore", "PangrupaGeometry", "PangrupaDesign",
                "PangrupaCLIKit", "pangrupa",
            ],
            path: "Tests/PangrupaUITests",
            exclude: ["PaletteFixtures"]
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
