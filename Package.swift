// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DockerFolderRunner",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "DockerFolderRunner",
            targets: ["DockerFolderRunner"]
        )
    ],
    targets: [
        .executableTarget(
            name: "DockerFolderRunner"
        )
    ]
)
