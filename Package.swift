// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ADBOLT",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ADBOLT", targets: ["ADBOLT"])],
    targets: [.executableTarget(name: "ADBOLT", resources: [.process("Resources")])]
)
