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
  targets: [
    .executableTarget(
      name: "ShuffleNoteMac",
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
