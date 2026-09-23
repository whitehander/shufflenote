# ShuffleNoteSyncCore

P1 proof-of-concept for the CloudKit V2 sync plan. The package pins
`automerge-swift` 0.7.2 and exposes a narrow UTF-8 text document wrapper that
can create, save, load, edit, and merge Automerge document bytes without
Automerge Repo or any networking component.

## Current contract

- Supported platforms remain iOS 15 and macOS 13.
- The only public document model in P1 is one Automerge text object at root key
  `text`, using Automerge's `.utf8` text encoding.
- `ShuffleNoteSyncActor` accepts a caller-provided actor string and maps it to
  Automerge `ActorId` bytes. Later SQLite integration must allocate and persist
  stable per-device actor IDs; P1 does not solve actor lifecycle policy.
- `save()` returns complete Automerge document bytes suitable for SQLite storage
  and later CKAsset transfer.
- Merge tests prove Automerge preserves independent insertions across restart and
  deterministically converges a delete/replacement conflict. They do not claim
  natural-language intent preservation.

## Known limits

- IME composition, selection replacement, cursor preservation, text index units,
  and undo grouping are not solved here. UI layers must convert editor
  operations into the exact Automerge ranges expected by the Swift binding before
  calling this package; P1 only stores and round-trips UTF-8 content.
- Delete-versus-replacement behavior follows Automerge CRDT semantics. P1 locks
  the observed result so later adapter work can avoid accidental regressions; it
  does not promise that every concurrent edit reads like a human-edited sentence.
- CocoaPods 1.17 does not expose a podspec DSL entry for SwiftPM dependencies.
  The iOS Expo module includes a conditional bridge source, but the pod target
  cannot import Automerge through the podspec alone. Before enabling iOS calls
  into this package, choose either Xcode SwiftPM wiring for the native target or
  a CocoaPods-compatible Automerge packaging path and verify a generated iOS
  project build.
- No CloudKit write, private database read, entitlement, provisioning profile,
  account switching, CKAsset size, or phone-to-Mac convergence test is performed
  in P1.
