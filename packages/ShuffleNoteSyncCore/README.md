# ShuffleNoteSyncCore

Transport-agnostic local core for the CloudKit V2 sync plan. The package pins
`automerge-swift` 0.7.2 and uses the Apple SQLite3 module supplied by the SDK;
it adds no database or networking dependency.

## Current contract

- Supported platforms remain iOS 15 and macOS 13.
- The only public document model in P1 is one Automerge text object at root key
  `text`, using Automerge's `.unicodeScalar` text encoding. Insert/delete
  offsets count Unicode scalars. React Native `TextInput` UTF-16 ranges must be
  converted at the editor adapter boundary.
- `ShuffleNoteSyncActor` accepts a caller-provided actor string and maps it to
  Automerge `ActorId` bytes. `ShuffleNoteSyncRepository.stableActorID(context:)`
  allocates that identity once and persists it in the selected database.
- `save()` returns complete Automerge document bytes suitable for SQLite storage
  and later CKAsset transfer.
- Merge tests prove Automerge preserves independent insertions across restart and
  deterministically converges a delete/replacement conflict. They do not claim
  natural-language intent preservation.

## P2 SQLite repository

`ShuffleNoteSyncRepository(databaseURL:)` can open the app's existing SQLite
file. It creates only additive `sn_sync_*` tables and does not rename, rewrite,
or migrate application-owned tables. Keep a stable `context` value for each
device installation when requesting an actor ID. Each record and all of its
projection, outbox, inbox, recovery, and zone state is keyed by the complete
`ShuffleNoteSyncScope` tuple: container, environment, account scope, and zone.
Use `ShuffleNoteSyncScope.local()` for unassociated local data; that scope is
kept separate from CloudKit accounts and `pendingOutbox` never selects it.

`createDocument`, `editDocument`, and `deleteDocument` commit the Automerge
bytes, Unicode-scalar text projection, generation, and outbox snapshot in one
SQLite transaction. Empty text is a valid live document. Deletes create a
permanent tombstone, preserve pending text in `sn_sync_recovery`, and retire
older send snapshots so they cannot recreate the deleted ID. `pendingOutbox`
returns the newest durable snapshot per document. Its generation and payload
are immutable in the returned attempt; `acknowledge` validates that attempt and
advances only through its generation. Returned CloudKit system-fields bytes are
opaque to this package.

`persistInboxPage` validates Automerge payloads and atomically stores all page
records with its opaque next-zone token for the matching account epoch.
`applyPendingInbox` replays each record idempotently with its projection,
outbox/recovery consequence, and applied marker. A later account epoch clears
only that scope's token; stale epoch callbacks are rejected. Failed local or
inbox transactions roll back.

The repository is a durable seam, not a platform integration. P3 still needs
the CloudKit transport, CAS handling, and asset staging. P4/P5 still need to
connect iOS and macOS note edits and their existing databases/projection
readers to this API, define stable installation context and account identity,
and handle UI publication/errors. No CloudKit exchange, app-level sync, or
two-device convergence is claimed by P2.

## Known limits

- Automerge Swift does not persist `TextEncoding` in saved document bytes;
  reopening defaults to Unicode scalars. Keep this package's public offsets in
  that unit. IME composition, selection replacement, cursor preservation, and
  undo grouping are not solved here. Tests cover insertion/deletion around
  Korean, combining marks, and multi-scalar emoji, plus symmetric merge and
  reload. UI integration still needs to convert UTF-16 ranges, preserve the
  editor's base document, and defer patches during active composition.
- Delete-versus-replacement behavior follows Automerge CRDT semantics. P1 locks
  the observed result so later adapter work can avoid accidental regressions; it
  does not promise that every concurrent edit reads like a human-edited sentence.
- The Expo app does not call the SQLite repository yet. The package compiles as
  a dependency in the generated iOS Simulator workspace, but platform callers
  still need the P4/P5 adapters described above.
- A separate one-off macOS probe used a Development-signed app to round-trip
  CKAssets through the private database at 1 KB, 64 KB, and 1 MB and observe a
  stale-write conflict. See `docs/sync/p1-technical-validation.md` for its
  limits and measurements. It did not exercise this app's coordinator.
- iPhone signed-device CloudKit access, account switching, and phone-to-Mac app
  convergence have not been tested.
