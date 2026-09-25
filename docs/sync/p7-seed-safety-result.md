# P7 seed safety progress

Date: 2026-09-25

## Implemented

- Added the additive `sn_sync_seed_admissions` ledger in SyncCore, keyed by scope, document ID, and stable source-payload hash.
- Added atomic `admitSeed` handling. It creates only when the target is absent, returns an idempotent result for an admitted source, refuses an unrelated existing seed without changing its document or outbox, and keeps tombstones dominant.
- Added a shared SHA-256 helper for canonical UTF-8 seed strings.
- Routed iOS and macOS local-to-account first-copy paths through seed admission. A macOS unadmitted-document collision is surfaced before its coordinator starts.
- Added a release gate, `ShuffleNoteSyncMigrationSafety.cloudSyncApproved`, which currently remains `false`. iOS CloudKit sync, account-status lookup, and subscription creation stop before contacting CloudKit; macOS automatic/manual sync stops before creating a CloudKit client. Local note editing remains available.
- A source that changes after first seed admission remains on its local scope and reports/keeps a conflict. Admission alone does not assert that a CloudKit seed has become common history; ordinary CRDT merge stays behind the global release gate until the seed-head and journal protocol is complete.

## Verification

- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore`: 39 tests passed, including seed idempotency across repository reopen, conflict preservation, tombstone dominance, and fixed hash vectors.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos`: 52 tests passed; one visual snapshot was intentionally skipped.
- `npm run typecheck`, `npm run test:writing`, and `npm run test:icloud-drive`: passed.
- A synthetic macOS SQLite collision test confirms the different local and account-scope bodies are preserved and the CloudKit coordinator does not run.
- iOS verification is Simulator-only. The arm64 iPhone 17 Pro Max Simulator Release build, install, and launch passed. Expo/React Native module-context warnings remain in its build log; the final build command exited successfully. This result does not claim live CloudKit or physical-device convergence.

## User-data protection state

- The existing `/Applications/ShuffleNote.app` preference had `iCloudSyncEnabled=1`. Its process was terminated before editing the cloud entry points. The preference was not changed.
- The previous process may have attempted or completed a CloudKit request before it was terminated; available evidence does not determine whether it did. No claim is made that the prior app uploaded nothing.
- No CloudKit data was read, migrated, or deleted during this P7 step. Local note bodies were not inspected. A read-only local inventory remains at 39 notes, 40 SyncCore documents, and 44 pending outbox generations.
- After installation of the protected build, the saved preference can remain enabled, but CloudKit access stays blocked by the code gate. The macOS Settings screen explains the pause and disables its iCloud toggle until release approval.

## Remaining P7 work

This is not a complete migration protocol. CloudKit records still lack `seedSourceHash`/`seedHeads`; the ordered `seedPending` edit journal, losing-seed recovery versions, restartable migration ledger, old Drive/CloudKit read-only inventory, backup, and dry-run review are not complete. Do not change the release gate to `true` until those pieces and the required recovery rehearsal pass. Before any real user-note transfer, produce a backup and dry-run report, show it to the user, and get explicit approval.
