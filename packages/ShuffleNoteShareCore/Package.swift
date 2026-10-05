// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "ShuffleNoteShareCore",
  platforms: [.iOS(.v15)],
  products: [.library(name: "ShuffleNoteShareCore", targets: ["ShuffleNoteShareCore"])],
  targets: [
    .systemLibrary(name: "CSQLite", path: "Sources/CSQLite"),
    .target(name: "ShuffleNoteShareCore", dependencies: ["CSQLite"]),
  ]
)
