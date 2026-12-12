// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentBending",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "AgentBending", targets: ["AgentBending"])],
    targets: [.executableTarget(name: "AgentBending")],
    swiftLanguageModes: [.v5]
)
