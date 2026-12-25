// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ios-starter",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "StarterCore", targets: ["StarterCore"]),
        .library(name: "StarterData", targets: ["StarterData"]),
        .library(name: "StarterSync", targets: ["StarterSync"]),
        .library(name: "StarterAuth", targets: ["StarterAuth"]),
        .library(name: "StarterEntitlements", targets: ["StarterEntitlements"]),
        .library(name: "StarterBilling", targets: ["StarterBilling"]),
        .library(name: "StarterFiles", targets: ["StarterFiles"]),
        .library(name: "StarterOCR", targets: ["StarterOCR"]),
        .library(name: "StarterAI", targets: ["StarterAI"]),
        .library(name: "StarterWorkspace", targets: ["StarterWorkspace"]),
        .library(name: "StarterUI", targets: ["StarterUI"]),
    ],
    targets: [
        .target(
            name: "StarterCore",
            path: "Packages/StarterCore/Sources/StarterCore"
        ),
        .target(
            name: "StarterData",
            dependencies: ["StarterCore"],
            path: "Packages/StarterData/Sources/StarterData"
        ),
        .target(
            name: "StarterSync",
            dependencies: ["StarterCore", "StarterData"],
            path: "Packages/StarterSync/Sources/StarterSync"
        ),
        .target(
            name: "StarterAuth",
            dependencies: ["StarterCore", "StarterData"],
            path: "Packages/StarterAuth/Sources/StarterAuth"
        ),
        .target(
            name: "StarterEntitlements",
            dependencies: ["StarterCore"],
            path: "Packages/StarterEntitlements/Sources/StarterEntitlements"
        ),
        .target(
            name: "StarterBilling",
            dependencies: ["StarterCore", "StarterEntitlements"],
            path: "Packages/StarterBilling/Sources/StarterBilling"
        ),
        .target(
            name: "StarterFiles",
            dependencies: ["StarterCore", "StarterData"],
            path: "Packages/StarterFiles/Sources/StarterFiles"
        ),
        .target(
            name: "StarterOCR",
            dependencies: ["StarterCore"],
            path: "Packages/StarterOCR/Sources/StarterOCR"
        ),
        .target(
            name: "StarterAI",
            dependencies: ["StarterCore", "StarterOCR"],
            path: "Packages/StarterAI/Sources/StarterAI"
        ),
        .target(
            name: "StarterWorkspace",
            dependencies: ["StarterCore", "StarterData"],
            path: "Packages/StarterWorkspace/Sources/StarterWorkspace"
        ),
        .target(
            name: "StarterUI",
            dependencies: [
                "StarterCore",
                "StarterAuth",
                "StarterEntitlements",
                "StarterBilling",
                "StarterSync",
                "StarterFiles",
                "StarterWorkspace",
            ],
            path: "Packages/StarterUI/Sources/StarterUI"
        ),
        .testTarget(
            name: "StarterCoreTests",
            dependencies: ["StarterCore"],
            path: "Tests/StarterCoreTests"
        ),
        .testTarget(
            name: "StarterDataTests",
            dependencies: ["StarterData", "StarterCore"],
            path: "Tests/StarterDataTests"
        ),
        .testTarget(
            name: "StarterSyncTests",
            dependencies: ["StarterSync", "StarterData", "StarterCore"],
            path: "Tests/StarterSyncTests"
        ),
        .testTarget(
            name: "StarterEntitlementsTests",
            dependencies: ["StarterEntitlements"],
            path: "Tests/StarterEntitlementsTests"
        ),
        .testTarget(
            name: "StarterAITests",
            dependencies: ["StarterAI", "StarterOCR", "StarterCore"],
            path: "Tests/StarterAITests"
        ),
    ],
    swiftLanguageModes: [.v6]
)