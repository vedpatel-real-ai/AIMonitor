// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AIMonitor",
    platforms: [
        .macOS(.v13) // required for the SwiftUI `Charts` framework used in the dashboard
    ],
    targets: [
        .executableTarget(
            name: "AIMonitor",
            path: "AIMonitor"
        )
    ]
)
