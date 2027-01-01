// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EncipherKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "EncipherCrypto", targets: ["EncipherCrypto"]),
        .library(name: "EncipherModels", targets: ["EncipherModels"]),
        .library(name: "EncipherStorage", targets: ["EncipherStorage"]),
        .library(name: "EncipherUtilities", targets: ["EncipherUtilities"]),
        .library(name: "EncipherAutoFillCore", targets: ["EncipherAutoFillCore"]),
        .library(name: "EncipherVault", targets: ["EncipherVault"]),
        .library(name: "EncipherSync", targets: ["EncipherSync"]),
        .library(name: "EncipherBridge", targets: ["EncipherBridge"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jedisct1/swift-sodium.git", exact: "0.9.1"),
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.0"),
    ],
    targets: [
        .target(
            name: "EncipherCrypto",
            dependencies: [.product(name: "Sodium", package: "swift-sodium")]
        ),
        .target(name: "EncipherModels", dependencies: ["EncipherCrypto"]),
        .target(
            name: "EncipherStorage",
            dependencies: ["EncipherModels", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .target(
            name: "EncipherUtilities",
            dependencies: ["EncipherModels"],
            resources: [
                .copy("Resources/eff_large_wordlist.txt"),
                .copy("Resources/common_passwords.txt"),
                .copy("Resources/common_passwords_LICENSE.txt"),
            ]
        ),
        .target(
            name: "EncipherAutoFillCore",
            dependencies: ["EncipherModels"],
            resources: [.copy("Resources/public_suffix_list.dat")]
        ),
        .target(name: "EncipherVault", dependencies: ["EncipherStorage", "EncipherModels", "EncipherCrypto", "EncipherUtilities"]),
        .target(name: "EncipherSync", dependencies: ["EncipherStorage", "EncipherModels", "EncipherCrypto"]),
        .target(name: "EncipherBridge", dependencies: ["EncipherModels", "EncipherUtilities", "EncipherAutoFillCore"]),
        .testTarget(name: "EncipherCryptoTests", dependencies: ["EncipherCrypto"]),
        .testTarget(name: "EncipherModelsTests", dependencies: ["EncipherModels"]),
        .testTarget(name: "EncipherStorageTests", dependencies: ["EncipherStorage"]),
        .testTarget(name: "EncipherUtilitiesTests", dependencies: ["EncipherUtilities"]),
        .testTarget(name: "EncipherAutoFillCoreTests", dependencies: ["EncipherAutoFillCore"]),
        .testTarget(name: "EncipherVaultTests", dependencies: ["EncipherVault"], resources: [.copy("Fixtures")]),
        .testTarget(name: "EncipherSyncTests", dependencies: ["EncipherSync", "EncipherVault"]),
        .testTarget(name: "EncipherBridgeTests", dependencies: ["EncipherBridge", "EncipherModels", "EncipherUtilities", "EncipherAutoFillCore"]),
    ]
)
