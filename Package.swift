// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HomeInternet",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "RouterKit", path: "Sources/RouterKit"),
        .executableTarget(name: "HomeInternet", dependencies: ["RouterKit"], path: "Sources/HomeInternet"),
        .executableTarget(name: "routerctl", dependencies: ["RouterKit"], path: "Sources/routerctl"),
    ]
)
