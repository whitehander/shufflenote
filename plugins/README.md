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

`withShuffleNoteShareExtension` copies the tracked source under
`native/ios/ShareExtension` into the generated iOS project, creates the
`ShuffleNoteShareExtension` target, embeds the extension, and links the local
`packages/ShuffleNoteShareCore` package. The iOS app and extension use the
`group.com.whitehander.shufflenote` App Group. Do not edit generated extension
sources under `ios/`; change the tracked source and rerun Expo prebuild instead.
The extension target uses `APPLICATION_EXTENSION_API_ONLY=YES` and is limited to
shared text and web links.

The extension writes to the durable App Group SQLite inbox. The app imports each
request into its existing private SQLite database and only then acknowledges the
queue row. CloudKit stays behind the existing migration/approval gate, so Save
works offline and phone-to-Mac delivery waits for the app's existing sync path.

`Open` requests the public `NSExtensionContext.open` route through
`shufflenote://shared-note/<uuid>`. iOS may decline opening the containing app
from a share extension. In that case the saved note remains queued and the
extension displays a manual-open message; the app consumes the pending open on
its next launch. No responder-chain or private-API workaround is used.

Both bundle identifiers must be registered with the same App Group entitlement
in Apple Developer signing assets. The config plugin declares the local
entitlement and extension target but cannot create or update portal identifiers
or provisioning profiles. A generated project is not evidence that the Apple
portal/profile permits signing, and actual Safari presentation and open behavior
require device validation.
