# ShuffleNote local config plugins

`withShuffleNoteSyncCore` links the generated iOS CocoaPods target
`ShuffleNoteCloudKit` to the local SwiftPM package at
`packages/ShuffleNoteSyncCore` during Expo prebuild / `pod install`.

The plugin patches the generated `ios/Podfile` `post_install` hook. The hook is
idempotent: it removes stale ShuffleNoteSyncCore package/product/framework build
file entries, adds one local Swift package reference, adds one product
dependency, adds the product to the target frameworks build phase, and scopes
`SWIFT_INCLUDE_PATHS` to the `ShuffleNoteCloudKit` pod target so Swift can import
the local package from the workspace build products.

The plugin also keeps the generated iOS entitlements aligned with the P1
CloudKit prerequisite by retaining `CloudDocuments` and adding `CloudKit` to
`com.apple.developer.icloud-services`.

This only wires the local package and entitlement prerequisite into the
generated iOS project. It does not perform real CloudKit reads/writes, account
validation, provisioning profile changes, device installation, or phone-to-Mac
convergence checks.
