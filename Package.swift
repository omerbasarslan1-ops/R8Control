// swift-tools-version:5.5
// Only for `swift test`: the camera logic that needs no UIKit or hardware.
// The app itself is built by XcodeGen (project.yml), which compiles Sources/Core too.
import PackageDescription

let package = Package(
    name: "R8Core",
    targets: [
        .target(name: "R8Core", path: "Sources/Core"),
        .testTarget(name: "R8CoreTests", dependencies: ["R8Core"], path: "Tests/CoreTests")
    ]
)
