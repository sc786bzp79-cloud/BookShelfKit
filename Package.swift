// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "BookShelfKit",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(name: "BookShelfKit", targets: ["BookShelfKit"])
    ],
    targets: [
        .target(name: "BookShelfKit", path: "Sources/BookShelfKit")
    ]
)
