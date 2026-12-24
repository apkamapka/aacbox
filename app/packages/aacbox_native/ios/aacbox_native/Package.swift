// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "aacbox_native",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "aacbox-native", targets: ["aacbox_native"])
    ],
    dependencies: [],
    targets: [
        .target(name: "aacbox_native", dependencies: [])
    ]
)
