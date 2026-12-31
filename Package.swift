// swift-tools-version:5.9
// 只用來測試不依賴 Apple 框架的核心邏輯：`swift test`。App 本身請用 BTSync.xcodeproj 建置。
import PackageDescription

let package = Package(
    name: "SyncCore",
    targets: [
        .target(name: "SyncCore", path: "BTSync/Core"),
        .testTarget(name: "SyncCoreTests", dependencies: ["SyncCore"]),
    ]
)
