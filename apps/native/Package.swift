// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TVRemote",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "TVRemoteMacApp", targets: ["TVRemoteMacApp"]),
        .library(name: "TVRemoteCore", targets: ["TVRemoteCore"]),
        .library(name: "TVRemoteNetworking", targets: ["TVRemoteNetworking"]),
        .library(name: "TVRemoteCatalog", targets: ["TVRemoteCatalog"]),
        .library(name: "TVRemoteMac", targets: ["TVRemoteMac"]),
        .library(name: "TVRemotePhone", targets: ["TVRemotePhone"])
    ],
    targets: [
        .target(name: "TVRemoteCore"),
        .target(name: "TVRemoteCatalog", dependencies: ["TVRemoteCore"]),
        .target(name: "TVRemoteNetworking", dependencies: ["TVRemoteCore"]),
        .target(name: "TVRemoteMac", dependencies: ["TVRemoteCore", "TVRemoteCatalog", "TVRemoteNetworking"]),
        .target(name: "TVRemotePhone", dependencies: ["TVRemoteCore", "TVRemoteNetworking"]),
        .executableTarget(name: "TVRemoteMacApp", dependencies: ["TVRemoteMac"]),
        .testTarget(name: "TVRemoteCoreTests", dependencies: ["TVRemoteCore"]),
        .testTarget(name: "TVRemoteCatalogTests", dependencies: ["TVRemoteCatalog", "TVRemoteCore"]),
        .testTarget(name: "TVRemoteNetworkingTests", dependencies: ["TVRemoteNetworking", "TVRemoteCore"]),
        .testTarget(name: "TVRemoteMacTests", dependencies: ["TVRemoteMac", "TVRemoteCore"])
    ]
)
