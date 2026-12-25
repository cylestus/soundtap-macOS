// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "SoundTap", platforms: [.macOS("14.2")], products: [.executable(name: "SoundTap", targets: ["SoundTap"])], targets: [.target(name: "RTMixer", publicHeadersPath: "include"), .executableTarget(name: "SoundTap", dependencies: ["RTMixer"])])
