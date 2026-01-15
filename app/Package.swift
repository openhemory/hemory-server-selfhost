// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hemory",
    platforms: [
        .iOS(.v17),
        .watchOS(.v10)
    ],
    products: [
        .library(name: "Hemory", targets: ["Hemory"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "Hemory",
            dependencies: [],
            path: "Hemory"
        )
    ]
)
