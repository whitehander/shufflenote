// swift-tools-version: 6.0

import PackageDescription

let package = Package(
  name: "ShuffleNoteMac",
  platforms: [
    .macOS(.v13)
  ],
  products: [
    .executable(name: "ShuffleNoteMac", targets: ["ShuffleNoteMac"])
  ],
  dependencies: [
    .package(path: "../packages/ShuffleNoteSyncCore")
  ],
  targets: [
    .executableTarget(
      name: "ShuffleNoteMac",
      dependencies: [
        .product(name: "ShuffleNoteSyncCore", package: "ShuffleNoteSyncCore")
      ],
      linkerSettings: [
        .linkedLibrary("sqlite3")
      ]
    ),
    .testTarget(
      name: "ShuffleNoteMacTests",
      dependencies: ["ShuffleNoteMac"]
    )
  ]
)
