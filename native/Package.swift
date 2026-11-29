// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MoshanNative",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MoshanNative", targets: ["MoshanNative"])
    ],
    targets: [
        .executableTarget(
            name: "MoshanNative",
            path: "Sources/MoshanNative"
        )
    ]
)
