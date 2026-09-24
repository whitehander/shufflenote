# P2 SQLite repository result

Date: 2026-09-25

## Delivered

`ShuffleNoteSyncRepository` adds the durable, transport-agnostic local core to
`ShuffleNoteSyncCore`. It opens a caller-supplied SQLite database URL, creates
only `sn_sync_*` tables, and keys documents and sync state by container,
environment, account scope, and zone. The package uses the platform SQLite
module and adds no database or networking dependency.

Local create/edit/delete atomically writes Automerge bytes, the Unicode-scalar
text projection, generation, and immutable outbox snapshot. The repository
persists stable actor identities, keeps local-only data out of CloudKit outbox
selection, and preserves unsent edits in recovery when a tombstone is created.
An ACK validates and retires only the captured generation. Duplicate creation
for an existing ID is rejected so it cannot replace existing CRDT history.

Inbox pages are validated and saved with their next opaque zone token in one
transaction. Replays must match the stored epoch, token, record set, bytes,
tombstone state, and system fields; a replay cannot rewind a newer token.
Applying inbox records is idempotent and checks the account epoch before
committing projection/outbox/recovery changes and the applied marker. Concurrent
edits serialize their read-modify-write transaction.

## Verification

- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore`: **17 tests passed**.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build --package-path packages/ShuffleNoteSyncCore --triple arm64-apple-ios15.0-simulator --sdk /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator27.0.sdk`: **passed**.
- iOS Release workspace build on Simulator `iPhone 17 Pro Max` (`1F60BDB3-5479-4729-972C-E378F6AE842B`): **exit code 0**. The resulting app was installed and launched on that Simulator.
- `git diff --check`: **passed**.

The workspace build emitted Expo/CloudKit Swift module-context diagnostics,
including a `CKShareMetadata` module-context warning. The overall build command
returned 0 and the app launched; keep this diagnostic visible during later
workspace builds instead of treating a package-only build as app-level proof.

## Remaining integration work

This milestone proves local durable persistence and compile/runtime wiring only.
The package does not perform CloudKit exchange, provide CKAsset staging or CAS
transport, or connect platform note-store call sites. P3 implements transport;
P4/P5 connect the existing iOS/macOS SQLite locations, projection readers, and
editor writes. No iCloud account exchange or phone-to-Mac convergence is
claimed. Future iOS testing is Simulator-only; simulator results do not prove
real-device keyboard, background delivery, or iCloud behavior.
