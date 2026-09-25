# P5 macOS SyncCore connection result

Date: 2026-09-25

## What changed

- The macOS app now opens `Application Support/ShuffleNoteMac/shufflenote.db` with `ShuffleNoteSyncRepository` in the same physical SQLite file as the existing `notes` table.
- `NoteStore` uses a permanent local SyncCore scope as the Mac UI canonical write path. Main-editor and quick-input create/edit/delete commit to local SyncCore first even when sync is disabled or the CloudKit account scope is not resolved; when an active CloudKit scope is available, the local CRDT bytes or tombstone are merged into that account scope.
- `NoteStore` seeds existing Mac notes into the active CloudKit V2 SyncCore scope before a coordinator run, preserving the existing note ID and current text. `prepareForSync` now first merges the permanent local SyncCore scope into the account scope, then repairs stale `notes` rows from account-scope SyncCore documents or tombstones.
- Follow-up recovery-boundary fix: local SyncCore remains canonical across app restarts before account resolution. A stale `notes` projection can still be displayed until reconciliation, but the next edit updates the existing local SyncCore document rather than writing only `notes`, and account-scope preparation merges that local SyncCore state instead of reseeding from stale projection text.
- `CloudSyncController` no longer uses the default iCloud Drive timer writer. It resolves the CloudKit private-account scope, runs `ShuffleNoteSyncCoordinator`, applies the SyncCore projection back to the Mac `notes` table, and reconciles on launch/enabled sync, local changes, app foreground, periodic active polling, editor close, and push hints.
- Main editor stale-draft protection was tightened. A remote tombstone no longer falls back to a different first note and then flushes the deleted draft into that note. Sync start no longer forces a draft flush through the old `cloudSyncWillBegin` notification.
- Quick input still writes immediately through `NoteStore`; the old sync-start save hook was removed because quick input already persists on content changes.
- SyncCore exposes narrow APIs, `projectedDocuments(scope:)` and `mergeDocument(scope:id:automergeBytes:isTombstone:context:)`, plus a public `ShuffleNoteSyncRunReport` initializer needed for macOS coordinator injection tests.

## Verification

- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos`
  - Passed: 50 tests, 1 snapshot test skipped by design because `SHUFFLENOTE_MAC_UI_SNAPSHOT_PATH` was not set.
  - Recovery-boundary coverage:
    - `NoteStoreCloudSyncTests.testPrepareForSyncRecoversNotesProjectionFromExistingSyncCoreDocument`
    - `NoteStoreCloudSyncTests.testPrepareForSyncRemovesNotesProjectionForExistingSyncCoreTombstone`
    - `NoteStoreCloudSyncTests.testOfflineEditBeforeCloudScopeIsKnownCommitsLocalScopeThenSeedsCloudScope`
    - `NoteStoreCloudSyncTests.testOfflineRestartEditUsesLocalSyncCoreInsteadOfStaleNotesProjection`
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos --filter NoteStoreCloudSyncTests`
  - Passed: 8 tests.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore`
  - Passed: 33 tests.
  - New public API coverage:
    - `ShuffleNoteSyncRepositoryTests.testMergeDocumentSeedsCloudScopeFromLocalBytesAndCreatesCloudOutbox`
    - `ShuffleNoteSyncRepositoryTests.testMergeDocumentPropagatesLocalTombstoneToCloudScope`
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash macos/scripts/build-app.sh`
  - Passed. Built `/Users/whitehander/Project/shufflenote/macos/build/ShuffleNote.app`.
  - Signed with iCloud services `CloudDocuments, CloudKit (Development)`.
- `git diff --check`
  - Passed.
- Installed app handoff:
  - Quit exact running Mac process path `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote` PID `42311`.
  - Moved the previous app bundle to `/tmp/ShuffleNote.app.p5-backup-20260925052643`.
  - Copied only `/Users/whitehander/Project/shufflenote/macos/build/ShuffleNote.app` to `/Applications/ShuffleNote.app`.
  - `codesign --verify --deep --strict /Applications/ShuffleNote.app` passed.
  - Built and installed executables matched SHA-256 `2850ed0b57047262cb817a0347a58a26cbd2aa0a4eadecda052aca20bf392b3b`.
  - Installed bundle ID verified as `com.whitehander.shufflenote`.
  - Relaunched installed app and confirmed exact running process path `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote` PID `56524`.
- Follow-up installed app handoff:
  - Quit exact running Mac process path `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote` PID `56524`.
  - Moved the previous app bundle to `/tmp/ShuffleNote.app.p5-followup-backup-20260925053702`.
  - Copied only `/Users/whitehander/Project/shufflenote/macos/build/ShuffleNote.app` to `/Applications/ShuffleNote.app`.
  - `codesign --verify --deep --strict /Applications/ShuffleNote.app` passed.
  - Built and installed executables matched SHA-256 `5de481f46fca3f1c3d75ae505361857041011f1749d676a97082f1dd90dbd2ab`.
  - Installed bundle ID verified as `com.whitehander.shufflenote`.
  - Relaunched installed app and confirmed exact running process path `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote` PID `62935`.
- Offline-local-scope follow-up installed app handoff:
  - Quit exact running Mac process path `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote` PID `62935`.
  - Moved the previous app bundle to `/tmp/ShuffleNote.app.p5-offline-scope-backup-20260925054856`.
  - Copied only `/Users/whitehander/Project/shufflenote/macos/build/ShuffleNote.app` to `/Applications/ShuffleNote.app`.
  - `codesign --verify --deep --strict /Applications/ShuffleNote.app` passed.
  - Built and installed executables matched SHA-256 `94fd8ff5d0f24688ed0146921f2fb25365d71243cf800a7414afe6bd9bea01b2`.
  - Installed bundle ID verified as `com.whitehander.shufflenote`.
  - Relaunched installed app and confirmed exact running process path `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote` PID `70931`.

## Limitations and non-claims

- This is a P5 app connection, not P8 end-to-end convergence proof. No live iPhone/iOS Simulator to Mac CloudKit convergence was observed in this step.
- Sync is still not enabled by default; `AppPreferences.iCloudSyncEnabled` remains default `false`.
- P5 does not migrate legacy Drive/folder data or legacy CloudKit records. Existing Mac `notes` rows are seeded into SyncCore when the user enables iCloud sync and the CloudKit account scope resolves.
- SyncCore owns additive `sn_sync_*` tables and does not atomically update the Mac `notes` projection in the same SQLite transaction as its own CRDT/outbox commit. P5 therefore uses the same physical DB file but applies the app-facing `notes` projection after the SyncCore commit. The latest follow-up makes the permanent local SyncCore scope canonical for body create/edit/delete even before account resolution, and recovery tests cover stale `notes`, local-to-account seeding, and tombstone leftovers. It still does not claim a single transaction spanning both table families.
- The legacy `CloudDriveNoteSyncService` and `CloudKitNoteSyncService` files remain in the source tree for older tests/reference, but `CloudSyncController` no longer instantiates them.
- P4 iOS/Expo files were already modified concurrently by another agent and were not touched by P5.

## Final local build handoff (2026-09-25)

After the local SyncCore projection recovery change, `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash macos/scripts/build-app.sh` succeeded. The exact running `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote` process (PID 70931) was quit. The previous bundle was retained at `/tmp/ShuffleNote.app.sync-final-backup-20260925`, and only the built app bundle was copied into `/Applications/ShuffleNote.app`.

- `codesign --verify --deep --strict /Applications/ShuffleNote.app`: passed.
- Bundle identifier: `com.whitehander.shufflenote`.
- Built and installed executable SHA-256: `45f27b3f6af4b790e2e75a603334816b294f4bb2947d6972768cf8af65f93f19`.
- Relaunched process: `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote` (PID 97826).
- The sandboxed app data DB remained at `~/Library/Containers/com.whitehander.shufflenote/Data/Library/Application Support/ShuffleNoteMac/shufflenote.db`; read-only inventory after relaunch found 39 notes, 40 SyncCore documents, and 44 pending outbox generations. No note bodies were read or modified for this check.

The final package verification was rerun after the recovery change: 35 SyncCore tests passed and the macOS suite passed 50 tests with one visual snapshot intentionally skipped because `SHUFFLENOTE_MAC_UI_SNAPSHOT_PATH` was not set. CloudKit account exchange and cross-app convergence remain unverified.
