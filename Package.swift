// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MoneyMap",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MoneyMap", targets: ["MoneyMap"])],
    targets: [
        .executableTarget(name: "MoneyMap",
            resources: [.process("PublicResources")]),
        .testTarget(name: "MoneyMapTests", dependencies: ["MoneyMap"])
    ]
)
