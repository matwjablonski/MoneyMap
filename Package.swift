// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MyWallet",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MyWallet", targets: ["MyWallet"])],
    targets: [
        .executableTarget(name: "MyWallet",
            resources: [.process("PublicResources")]),
        .testTarget(name: "MyWalletTests", dependencies: ["MyWallet"])
    ]
)
