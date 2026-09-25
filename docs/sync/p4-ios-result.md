# P4 iOS Sync Integration Result

Date: 2026-09-25
Scope: P4 iOS app integration for ShuffleNote iCloud-only sync. P3 core files were treated as locked for this slice.

## Outcome

Implemented the narrow iOS app connection from local document writes and the native CloudKit module boundary into the existing `ShuffleNoteSyncRepository`/CloudKit V2 path.

- Local iOS note create/edit/delete/like-score writes now call the native module after the existing SQLite write succeeds, using the same Expo SQLite file name, `shufflenote.db`.
- The native iOS bridge resolves the same simulator/app database path as Expo SQLite: `Documents/SQLite/shufflenote.db`.
- `syncNotes` now uses the CloudKit V2 client, SyncCore coordinator/scheduler, and SyncCore projection instead of the previous normal-path iCloud Drive Markdown writer.
- Empty-text notes are now passed through native sync reconciliation so existing documents can be emptied without being silently filtered before native sync.
- Android/web module surfaces keep inactive stubs so the TypeScript surface remains cross-platform safe.
- Existing local SQLite behavior is preserved if native SyncCore calls fail: local writes complete first, then SyncCore failures are logged and do not roll back user data.

This does not claim a proven live CloudKit exchange. The verified evidence below covers typecheck/tests, SyncCore package tests, iOS Simulator build/install/launch, and a local read-only SQLite smoke that confirmed SyncCore tables were created in the same app DB file.

## Changed files

- `src/services/database.ts` — configures SyncCore after DB bootstrap and calls native local commit/delete hooks after local note writes.
- `src/services/iCloudDriveCore.ts` — stops filtering blank notes before native sync so empty-text writes can reconcile.
- `src/services/__tests__/iCloudDrive.test.ts` — updates the blank-note test to the P4 empty-text sync contract.
- `modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKit.types.ts` — adds SyncCore commit/projection-facing type declarations.
- `modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule.ts` — adds native method declarations for SyncCore configuration/local commit/delete.
- `modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule.web.ts` — adds inactive web stubs for the new module methods.
- `modules/shufflenote-cloud-kit/android/src/main/java/expo/modules/shufflenotecloudkit/ShuffleNoteCloudKitModule.kt` — adds inactive Android stubs for the new module methods.
- `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudKitModule.swift` — wires CloudKit account/subscription/sync calls to CloudKit V2 + SyncCore and exposes local SyncCore methods.
- `modules/shufflenote-cloud-kit/ios/ShuffleNoteSyncCoreBridge.swift` — resolves the Expo SQLite DB path, caches `ShuffleNoteSyncRepository`, commits local document creates/edits/deletes, runs CloudKit V2 reconciliation, and reads SyncCore projection rows.
- `docs/sync/p4-ios-result.md` — this result/evidence note.

## Validation evidence

Commands were run from `/Users/whitehander/Project/shufflenote`.

| Category | Command | Exit | Evidence |
|---|---|---:|---|
| TypeScript | `npm run typecheck` | 0 | `.omo/evidence/p4-ios-typecheck-final.log` |
| Writing tests | `npm run test:writing` | 0 | `.omo/evidence/p4-ios-writing-test-final.log` |
| iCloud/native sync service tests | `npm run test:icloud-drive` | 0 | `.omo/evidence/p4-ios-icloud-drive-test.log` |
| SyncCore Swift tests | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore` | 0 | `.omo/evidence/p4-ios-sync-core-swift-test.log` |
| Simulator availability | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl list devices \\| rg '1F60BDB3-5479-4729-972C-E378F6AE842B\\|Booted\\|Shutdown\\|iPhone'` | 0 | `.omo/evidence/p4-ios-simulator-list.log` |
| Debug simulator build | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Debug -destination 'id=1F60BDB3-5479-4729-972C-E378F6AE842B' -derivedDataPath .omo/p4-ios-simulator-derived build` | 0 | `.omo/evidence/p4-ios-simulator-build-final.log` |
| Debug simulator install | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl install 1F60BDB3-5479-4729-972C-E378F6AE842B .omo/p4-ios-simulator-derived/Build/Products/Debug-iphonesimulator/ShuffleNote.app` | 0 | `.omo/evidence/p4-ios-simulator-install.log` |
| Debug simulator launch | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl launch --terminate-running-process 1F60BDB3-5479-4729-972C-E378F6AE842B com.whitehander.shufflenote` | 0 | `.omo/evidence/p4-ios-simulator-launch.log` |
| Release simulator build | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'id=1F60BDB3-5479-4729-972C-E378F6AE842B' -derivedDataPath .omo/p4-ios-simulator-derived-release build` | 0 | `.omo/evidence/p4-ios-simulator-release-build.log` |
| Release simulator install | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl install 1F60BDB3-5479-4729-972C-E378F6AE842B .omo/p4-ios-simulator-derived-release/Build/Products/Release-iphonesimulator/ShuffleNote.app` | 0 | `.omo/evidence/p4-ios-simulator-release-install.log` |
| Release simulator launch | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl launch --terminate-running-process 1F60BDB3-5479-4729-972C-E378F6AE842B com.whitehander.shufflenote` | 0 | `.omo/evidence/p4-ios-simulator-release-launch.log` |
| Release SQLite smoke | `sqlite3 <simulator app container>/Documents/SQLite/shufflenote.db "SELECT name FROM sqlite_master WHERE type='table' AND (name LIKE 'sn_sync_%' OR name='notes') ORDER BY name;"` | 0 | `.omo/evidence/p4-ios-simulator-release-sqlite-smoke.log` |

The Release SQLite smoke found the app data DB at the target Simulator container and confirmed these tables in the same file:

```text
notes
sn_sync_documents
sn_sync_identity
sn_sync_inbox_pages
sn_sync_inbox_records
sn_sync_outbox
sn_sync_projection
sn_sync_quarantine
sn_sync_recovery
sn_sync_zone_state
```

An earlier Debug simulator build failed before the final import fix with exit 65 because `ShuffleNoteCloudKitModule.swift` did not import `ShuffleNoteSyncCore`. That failure is preserved in `.omo/evidence/p4-ios-simulator-build.log`; the final Debug and Release builds both succeeded after the import fix.

## Simulator-only boundary

Only `xcrun simctl` and simulator-targeted `xcodebuild -destination 'id=1F60BDB3-5479-4729-972C-E378F6AE842B'` were used for app install/launch validation. No `devicectl` command was used for this P4 work, and no physical iPhone was inspected, installed to, launched, or tested.

No real user notes were created, edited, or deleted during smoke validation. The SQLite smoke was read-only after installing and launching the app in the iOS Simulator container.

## Unresolved gates and risks

- The current P3 public API does not expose a way for the existing app `notes` table write and SyncCore document write to occur inside one shared transaction. This P4 slice uses the same SQLite file and preserves local offline writes, but it does not provide a single atomic transaction across app `notes` rows and SyncCore tables. I did not modify P3 core files to force this.
- Initial P4 had `ShuffleNoteSyncCoreBridge` read `sn_sync_projection` with local SQL and duplicate the private scope-key format. The follow-up section below replaces this with the public `projectedDocuments(scope:)` API.
- CloudKit environment is wired to `.development` in the P4 bridge. P6 still needs entitlement/capability/environment/user-facing settings verification before production claims.
- Live iCloud exchange/convergence was not proven. The validation confirms local module linkage, same-file DB initialization, build/install/launch, and package tests, not a real multi-device CloudKit round trip.
- Initial P4 did not cover stale draft resave after remote apply. The follow-up section below adds a clean-draft guard and regression tests for the store/editor path.
- macOS/P5 files, signing/app.json/P6 work, Firebase, Drive writer activation, app login, App Store, and physical-device testing remain out of scope.

## Git/worktree notes

The worktree already contained unrelated modified macOS files, P3 core files, and many `.omo`/`.build` artifacts before the final P4 review pass. They were not reverted or cleaned. This P4 slice intentionally leaves commit creation to the parent review step.

## Follow-up review result: recoverable iOS scope boundary

Date: 2026-09-25 follow-up

The follow-up review found three concrete issues in the first P4 slice:

- `updateNoteContent` updated the legacy `notes` table without committing the edited document into SyncCore local scope.
- `syncCloudDocuments` staged legacy `notes` directly into the account CloudKit scope, while create/edit/delete durability was recorded in a separate local scope that was not seeded into the account scope.
- The iOS bridge duplicated private projection SQL/scope-key details and `ensureSubscription` bypassed the coordinator's safe zone-creation policy by calling `ensureZone(... allowCreate: true)` directly.

The follow-up changes close those boundaries as far as P4 can without changing P3 core APIs:

- `updateNoteContent` now reads the updated note row and calls `commitSyncCoreLocalNote`, matching create and like-score writes.
- iOS delete continues to tombstone local scope immediately. During sync, local scope tombstones are seeded into account scope; if the account document is missing, the bridge creates an empty account document and then tombstones it so SyncCore has a durable delete outbox item.
- `syncCloudDocuments` now treats local scope as the durable offline source. On sync enable/foreground sync it seeds local scope projection into the current account scope, falls back to legacy `notes` only for rows with no local-scope document, runs the coordinator, then mirrors account projection back into local scope so remote application does not leave stale local-scope source material for the next run.
- Projection reads now use the public P5 `ShuffleNoteSyncRepository.projectedDocuments(scope:)` API. The bridge no longer imports SQLite or duplicates `scopeKey`/raw projection SQL.
- `ensureSubscription` now goes through `ShuffleNoteSyncScheduler.subscriptionHint`, so zone creation follows the coordinator policy: create only when there is no previous token and no acknowledged documents.
- The writing draft path now tracks the base note loaded into the editor. If remote sync advances that note and the visible draft is still clean, the hook applies the remote content/coords to the editor and the persistence layer refuses to re-save the stale old text. If the user has made a local dirty edit, the draft still saves as a local edit.

### Follow-up source-of-truth model

- Sync off/offline create/edit/like-score: legacy `notes` is written first for current app behavior, then the same note is committed to SyncCore local scope in the same DB file.
- Sync off/offline delete: legacy `notes`/`deletedNotes` is written first, then SyncCore local scope is tombstoned.
- Relaunch before sync enable: `notes` preserves current app UI, and SyncCore local scope preserves durable local sync intent.
- Sync enable/foreground sync: local scope projection seeds account scope documents/tombstones before CloudKit reconcile. Legacy `notes` is only a migration fallback for documents absent from local scope.
- Remote apply: account projection returned by the coordinator is written into legacy SQLite through the existing `syncWithCloud` → `replaceSyncedNotes` store path, and the account projection is mirrored back to local scope to prevent stale local source from being re-sent next time.
- Re-edit after remote apply: writing store updates legacy SQLite and `commitSyncCoreLocalNote` updates local scope. The next sync seeds that local-scope edit into the account scope outbox.

### Follow-up validation evidence

Commands were run from `/Users/whitehander/Project/shufflenote`.

| Category | Command | Exit | Evidence |
|---|---|---:|---|
| TypeScript | `npm run typecheck` | 0 | `.omo/evidence/p4-followup-typecheck.log` |
| iOS Simulator build | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Debug -destination 'id=1F60BDB3-5479-4729-972C-E378F6AE842B' -derivedDataPath .omo/p4-followup-ios-derived build` | 0 | `.omo/evidence/p4-followup-ios-build.log` |
| Writing tests | `npm run test:writing` | 0 | `.omo/evidence/p4-followup-writing-test.log` |
| iCloud/native sync service tests | `npm run test:icloud-drive` | 0 | `.omo/evidence/p4-followup-icloud-drive-test.log` |
| SyncCore Swift tests | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore` | 0 | `.omo/evidence/p4-followup-sync-core-swift-test.log` |
| Simulator install | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl install 1F60BDB3-5479-4729-972C-E378F6AE842B .omo/p4-followup-ios-derived/Build/Products/Debug-iphonesimulator/ShuffleNote.app` | 0 | `.omo/evidence/p4-followup-simulator-install.log` |
| Simulator launch | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl launch --terminate-running-process 1F60BDB3-5479-4729-972C-E378F6AE842B com.whitehander.shufflenote` | 0 | `.omo/evidence/p4-followup-simulator-launch.log` |
| Simulator SQLite smoke | `sqlite3 <simulator app container>/Documents/SQLite/shufflenote.db "SELECT name FROM sqlite_master WHERE type='table' AND (name LIKE 'sn_sync_%' OR name='notes') ORDER BY name;"` | 0 | `.omo/evidence/p4-followup-simulator-sqlite-smoke.log` |

The follow-up writing test log includes these new regression cases:

```text
PASS skips stale clean draft when remote sync already advanced the note
PASS persists dirty draft after remote sync when user edited locally
```

The follow-up SQLite smoke again confirmed the app DB file contains `notes` and all `sn_sync_*` tables. No real user notes were created, edited, or deleted during this smoke.

### Follow-up unresolved / not proven

- Legacy `notes` writes and SyncCore local-scope writes still are not one shared atomic transaction. The follow-up makes the boundary recoverable on relaunch by durable local-scope seeding, but it does not prove a single transaction guarantee across app rows and SyncCore tables.
- Live CloudKit exchange/convergence was not tested. The validation is build/test/Simulator install-launch/local SQLite smoke only.
- No physical iPhone was used. All app validation used iOS Simulator UDID `1F60BDB3-5479-4729-972C-E378F6AE842B` and `xcrun simctl`.

## Final local recovery follow-up (2026-09-25)

This section supersedes the earlier note that only said the separate writes were recoverable through local-scope seeding. iOS now records each create/edit/delete intent in `sync_pending_notes` in the same transaction as the legacy SQLite row change. The native bridge replays that durable intent into local SyncCore at database bootstrap and before CloudKit reconciliation, then applies the SyncCore projection back to `notes`/`deleted_notes` and clears the pending row in the projection transaction. The `notes` table and SyncCore document still do not share one SQLite transaction; the journal closes the crash window by making unfinished cross-table work replayable.

The first simulator recovery smoke exposed an actual schema-name mismatch: the bridge queried `deletedNotes`, while the app schema is `deleted_notes`. The bridge now uses the real table name. On the iPhone 17 Pro Max simulator (UDID `1F60BDB3-5479-4729-972C-E378F6AE842B`), Release build/install/launch succeeded. With a synthetic-only row and pending edit inserted while the simulator app was stopped, relaunch preserved the body in local SyncCore projection and cleared its pending row. A second stopped-app fixture for deletion removed the live `notes` row, retained `deleted_notes` and a SyncCore tombstone, and cleared the pending row. The fixture ID was `sim-recovery-smoke-20260925`; it was created only in the simulator container. No Mac or phone user data was used.

Latest validation after the recovery changes:

| Check | Result |
|---|---|
| `npm run typecheck` | Pass |
| `npm run test:writing` | Pass, including stale-clean-draft and dirty-draft regression cases |
| `npm run test:icloud-drive` | Pass |
| `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore` | Pass, 35 tests |
| `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos` | Pass, 50 tests; 1 visual snapshot skipped by design without its environment variable |
| iOS Debug and Release Simulator builds | Pass |
| Release Simulator recovery smoke | Pass for pending edit projection and permanent deletion/tombstone replay |

No live CloudKit upload/download or Mac-to-Simulator convergence was exercised. P6 account/signing/environment checks and P8 cross-app convergence remain open. All iOS install/launch verification in this follow-up used `xcrun simctl`; the physical iPhone was not used.
