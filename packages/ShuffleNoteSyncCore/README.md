# ShuffleNoteSyncCore

P1 proof-of-concept for the CloudKit V2 sync plan. The package pins
`automerge-swift` 0.7.2 and exposes a narrow UTF-16 text document wrapper that
can create, save, load, edit, and merge Automerge document bytes without
Automerge Repo or any networking component.

## Current contract

- Supported platforms remain iOS 15 and macOS 13.
- The only public document model in P1 is one Automerge text object at root key
  `text`, using Automerge's `.utf16` text encoding. Insert/delete offsets are
  UTF-16 code-unit offsets, matching React Native `TextInput` ranges.
- `ShuffleNoteSyncActor` accepts a caller-provided actor string and maps it to
  Automerge `ActorId` bytes. Later SQLite integration must allocate and persist
  stable per-device actor IDs; P1 does not solve actor lifecycle policy.
- `save()` returns complete Automerge document bytes suitable for SQLite storage
  and later CKAsset transfer.
- Merge tests prove Automerge preserves independent insertions across restart and
  deterministically converges a delete/replacement conflict. They do not claim
  natural-language intent preservation.

## Known limits

- IME composition, selection replacement, cursor preservation, and undo
  grouping are not solved here. Tests cover UTF-16 insertion/deletion around
  Korean, combining marks, and multi-scalar emoji, plus symmetric merge and
  reload. UI integration still needs to preserve the editor's base document and
  defer patches during active composition.
- Delete-versus-replacement behavior follows Automerge CRDT semantics. P1 locks
  the observed result so later adapter work can avoid accidental regressions; it
  does not promise that every concurrent edit reads like a human-edited sentence.
- CocoaPods 1.17 does not expose a podspec DSL entry for SwiftPM dependencies.
  The generated iOS project must link this package through reproducible Expo
  prebuild configuration; that integration is under P1 verification and must
  pass a generated native target build before app code can rely on it.
- No CloudKit write, private database read, entitlement, provisioning profile,
  account switching, CKAsset size, or phone-to-Mac convergence test is performed
  in P1.
