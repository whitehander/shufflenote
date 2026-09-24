// swift-tools-version: 6.0

import PackageDescription

let package = Package(
  name: "ShuffleNoteSyncCore",
  platforms: [
    .iOS(.v15),
    .macOS(.v13)
  ],
  products: [
    .library(name: "ShuffleNoteSyncCore", targets: ["ShuffleNoteSyncCore"])
  ],
  dependencies: [
    .package(url: "https://github.com/automerge/automerge-swift.git", exact: "0.7.2")
  ],
  targets: [
    .target(
      name: "ShuffleNoteSyncCore",
      dependencies: [
        .product(name: "Automerge", package: "automerge-swift"),
        "CSQLite"
      ]
    ),
    .systemLibrary(name: "CSQLite", path: "Sources/CSQLite"),
    .testTarget(
      name: "ShuffleNoteSyncCoreTests",
      dependencies: ["ShuffleNoteSyncCore"]
    )
  ]
)
