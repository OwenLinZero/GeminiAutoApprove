// swift-tools-version: 5.9

import PackageDescription
import Foundation

let menuBarInfo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Sources/GeminiAutoApprover/Info.plist").path

let package = Package(
    name: "GeminiAutoApprover",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "GeminiAccessibility"),
        .executableTarget(name: "AXProbe", dependencies: ["GeminiAccessibility"], path: "Tools/AXProbe"),
        .executableTarget(
            name: "GeminiAutoApprover",
            dependencies: ["GeminiAccessibility"],
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", menuBarInfo,
                ]),
            ]
        ),
        .testTarget(name: "GeminiAutoApproverTests", dependencies: ["GeminiAutoApprover"]),
    ]
)
