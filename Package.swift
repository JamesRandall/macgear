// swift-tools-version: 6.2
import PackageDescription

// The core is Rust: scripts/build-core.sh makes build/lib/libgear.a first
// (scripts/build-app.sh does everything).
let package = Package(
    name: "MacGear",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "macgear-mcp", targets: ["macgear-mcp"]),
        .executable(name: "MacGear", targets: ["MacGear"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .systemLibrary(name: "CGear", path: "ffi/include"),
        .target(name: "GearKit", dependencies: ["CGear"], path: "Apps/GearKit",
                linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/build/lib"])]),
        .target(name: "GearAgent", dependencies: ["GearKit"], path: "Tools/GearAgent"),
        .executableTarget(name: "macgear-mcp", dependencies: ["GearAgent"], path: "Tools/macgear-mcp"),
        .executableTarget(
            name: "MacGear",
            dependencies: ["GearKit", "GearAgent", .product(name: "Sparkle", package: "Sparkle")],
            path: "Apps/MacGear",
            exclude: ["Info.plist", "Resources"],
            // Sparkle.framework is embedded in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "GearAgentTests", dependencies: ["GearAgent"], path: "Tests/GearAgentTests"),
    ],
    swiftLanguageModes: [.v5]
)
