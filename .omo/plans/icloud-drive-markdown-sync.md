# iCloud Drive Markdown Sync

## TL;DR
> Summary:      Replace the active CloudKit record sync path with iCloud Drive document sync where each nonblank note is stored as a user-readable Markdown file under the app's iCloud Drive container, with ShuffleNote-only fields in YAML frontmatter. Keep SQLite as the local cache, preserve the current note/deleted-note merge semantics where safe, and verify both Expo iOS and macOS SwiftPM paths.
> Deliverables:
> - Canonical Markdown/YAML note file contract shared by TypeScript and Swift
> - iOS Expo native iCloud Drive file module plus TypeScript sync facade
> - macOS iCloud Drive file sync service wired into the existing sync controller/store flow
> - Updated settings/status copy for "iCloud Drive Markdown" instead of CloudKit-style sync
> - Automated tests plus real iOS/macOS QA evidence under `.omo/evidence/`
> Effort:       Large
> Risk:         High - this replaces the persistence sync backend across two platforms and changes the durable data contract users can edit in iCloud Drive.

## Scope
### Must have
- Store every nonblank note as a separate `.md` file in iCloud Drive at `iCloud.com.whitehander.shufflenote/Documents/ShuffleNote/Notes/`.
- Make the app's iCloud documents visible in Files/Finder/iCloud Drive by configuring the public `NSUbiquitousContainers` document scope for container `iCloud.com.whitehander.shufflenote`.
- Make each note file user-readable: Markdown body is exactly the note content after YAML frontmatter; no JSON blob or opaque database export as the primary sync artifact.
- Put app-only note metadata in YAML frontmatter using this schema:
  - `schemaVersion: 1`
  - `id: "<note id>"`
  - `createdAt: <epoch ms>`
  - `updatedAt: <epoch ms>`
  - `likeScore: <integer>`
  - `characterCount: <integer>`
  - `wordCount: <integer>`
  - `latitude: <number|null>` and `longitude: <number|null>` for iOS notes
  - `quickInputX: <number|null>` and `quickInputY: <number|null>` for macOS quick-input window state
- Use deterministic filenames: `<created-utc-yyyyMMdd-HHmmss>_<sanitized-first-line-or-untitled>_<id>.md`; keep the same filename for an existing `id` even if the title changes.
- Treat frontmatter as a strict ShuffleNote YAML scalar subset: string, integer, number, boolean, and `null` only; no nested maps/lists and no new YAML parser dependency unless tests prove the subset parser is insufficient.
- Keep SQLite as local cache/source while the app is running; when iCloud Drive sync is enabled, file contents become the cross-device interchange source and merge back into SQLite.
- Migration source is the local SQLite database on each installed app. CloudKit-only records that are not present in local SQLite are explicitly out of scope for automatic import; before upgrade/release, QA must verify each target device has its expected notes locally.
- Preserve existing user changes before implementation. The current dirty worktree includes `macos/Sources/ShuffleNoteMac/NoteStore.swift` and app-store screenshot/doc/script changes; executors must inspect `git status --short` and avoid reverting unrelated work.
- Implement deletion sync with tombstones under `Documents/ShuffleNote/.deleted/<id>.md` containing frontmatter `schemaVersion`, `id`, `deleted: true`, `deletedAt`. A tombstone wins only when `deletedAt >= note.updatedAt`; a newer note file resurrects the note and clears the tombstone.
- Implement conflict rules: higher `updatedAt` wins; if `updatedAt` is equal and normalized payload differs, prefer the iCloud Drive file because users may edit Markdown directly.
- Malformed frontmatter must not corrupt or delete user files. The app must skip the bad file, surface an actionable sync error naming the filename, and continue syncing valid files.
- Replace active CloudKit calls on iOS and macOS. No runtime path may call CloudKit record zone, subscription, or remote-notification sync after this plan is complete.
- Use local Apple tooling only. Do not use EAS Build, EAS Submit, EAS credentials, push, merge, or release.

### Must NOT have (guardrails, anti-slop, scope boundaries)
- Must not store notes only in CloudKit, SQLite, JSON, binary archives, or a single all-notes Markdown export.
- Must not require users to manually pick a folder each sync. The app-owned iCloud Drive ubiquity container is the target.
- Must not silently drop unknown user-created `.md` files. Ignore files without valid ShuffleNote frontmatter and leave them untouched.
- Must not change unrelated App Store screenshot assets, fastlane assets, release metadata, or the pre-existing `NoteStore.swift` change except where a listed task explicitly needs that file.
- Must not remove local SQLite data during migration or first sync.
- Must not promise automatic recovery of historical CloudKit-only remote records after the CloudKit backend is removed.
- Must not add a broad new sync UI redesign; only update labels/status/actions needed to represent iCloud Drive Markdown sync accurately.
- Must not add EAS workflows or depend on network services outside Apple iCloud Drive.

## Verification strategy
> Zero human intervention - all verification is agent-executed.
- Test decision: TDD + Jest for TypeScript service/codec tests and Swift Testing for macOS service/store tests
- QA policy: every task has agent-executed scenarios
- Evidence: `.omo/evidence/task-<N>-<slug>.<ext>`

## Execution strategy
### Parallel execution waves
> Target 5-8 tasks per wave. <3 per wave (except final) = under-splitting.
> Extract shared dependencies as Wave-1 tasks to maximize parallelism.

Wave 1 (no dependencies):
- Task 1: Canonical Markdown contract and TypeScript test harness
- Task 2: iOS native iCloud Drive file module

Wave 2 (after Wave 1):
- Task 3: depends [1, 2]
- Task 4: depends [1]
- Task 7: depends [1]

Wave 3 (after Wave 2):
- Task 5: depends [1, 4]

Wave 4 (after Wave 3):
- Task 6: depends [3, 5]

Wave 5 (after Wave 4):
- Task 8: depends [6, 7]

Critical path: Task 1 -> Task 4 -> Task 5 -> Task 6 -> Task 8

### Dependency matrix
| Task | Depends on | Blocks | Can parallelize with |
|------|------------|--------|----------------------|
| 1    | none       | 3, 4, 5, 6, 7 | 2 |
| 2    | none       | 3 | 1 |
| 3    | 1, 2       | 6, 8 | 4, 7 |
| 4    | 1          | 5, 6 | 3, 7 |
| 5    | 1, 4       | 6, 8 | none |
| 6    | 3, 5       | 8 | none |
| 7    | 1          | 8 | 3, 4 |
| 8    | 6, 7       | final verification | none |

## Todos
> Implementation + Test = ONE task. Never separate.
> Every task MUST have: References + Acceptance Criteria + QA Scenarios + Commit.

- [ ] 1. Define the canonical Markdown/YAML contract and TypeScript tests

  What to do: Add Jest-based TypeScript test infrastructure because `package.json` currently has no `test` script, create golden fixtures in `fixtures/shufflenote-note-v1.md` and `fixtures/shufflenote-tombstone-v1.md`, then create a pure TypeScript Markdown document codec for note files. The codec must serialize/parse the exact frontmatter schema in Scope, normalize body content to NFC, preserve Markdown body text byte-for-byte after normalization, compute missing counts, reject malformed frontmatter with typed errors, parse only the strict scalar YAML subset defined in Scope, and expose filename helpers. Add tests first in `src/services/__tests__/icloudDriveMarkdown.test.ts`, then implement `src/services/icloudDriveMarkdown.ts`.
  Must NOT do: Do not touch native iCloud APIs here. Do not use the existing all-notes export format as the sync format. Do not import React UI into service tests.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [3, 4, 5, 6, 7] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `package.json:5` - existing scripts include `typecheck` but no test script.
  - Pattern:  `AGENTS.md:34` - project guidance says introduce Jest + React Native Testing Library when adding automated coverage.
  - Pattern:  `src/features/settings/screens/SettingsScreen.tsx:242` - current export builds one combined Markdown file; use only as a cautionary contrast, not as sync format.
  - API/Type: `src/types/note.ts:1` - iOS `Note` fields that must round-trip through frontmatter/body.
  - API/Type: `macos/Sources/ShuffleNoteMac/Models.swift:3` - macOS `Note` includes `quickInputX`/`quickInputY` that must be frontmatter-only.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudNoteSyncTests.swift:4` - existing sync-model test style for normalization and merge cases.
  - Test:     `fixtures/shufflenote-note-v1.md` - create this shared golden fixture in this task and require Swift tests to read the same bytes later.
  - External: `https://docs.expo.dev/develop/unit-testing/` - Expo unit testing guidance for Jest setup.

  Acceptance criteria (agent-executable only):
  - [ ] Run `npm install --save-dev jest-expo @testing-library/react-native @types/jest` and add `test` script so `npm test -- --runInBand` executes Jest.
  - [ ] `npm test -- --runTestsByPath src/services/__tests__/icloudDriveMarkdown.test.ts --runInBand` passes tests named `serializes a readable markdown file with yaml frontmatter`, `parses the shared v1 golden fixture`, `parses markdown body that itself starts with dashes`, `rejects nested yaml values`, `rejects missing id without modifying the input`, `derives a stable filename from createdAt title and id`, and `normalizes unicode content to NFC`.
  - [ ] `fixtures/shufflenote-note-v1.md` and `fixtures/shufflenote-tombstone-v1.md` contain no JSON object body and begin with `---`.
  - [ ] `npm run typecheck` passes.

  QA scenarios (MANDATORY - task incomplete without these):
  > Name the exact tool AND its exact invocation - not "verify it works". Browser use: use Chrome to drive the page; if Chrome is not available, download and use agent-browser (https://github.com/vercel-labs/agent-browser). Computer use: OS-level GUI automation for a non-browser desktop app.
  ```
  Scenario: Markdown round-trip happy path
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm test -- --runTestsByPath src/services/__tests__/icloudDriveMarkdown.test.ts --runInBand --testNamePattern "serializes a readable markdown file with yaml frontmatter|parses the shared v1 golden fixture|parses markdown body that itself starts with dashes" 2>&1 | tee .omo/evidence/task-1-markdown-roundtrip.log
    Expected: Jest exits 0 and the evidence log contains both passing test names.
    Evidence: .omo/evidence/task-1-markdown-roundtrip.log

  Scenario: Malformed frontmatter failure path
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm test -- --runTestsByPath src/services/__tests__/icloudDriveMarkdown.test.ts --runInBand --testNamePattern "rejects nested yaml values|rejects missing id without modifying the input" 2>&1 | tee .omo/evidence/task-1-markdown-malformed.log
    Expected: Jest exits 0 and the assertion verifies typed parse errors containing "Unsupported nested frontmatter value" and "Missing required frontmatter field: id".
    Evidence: .omo/evidence/task-1-markdown-malformed.log
  ```

  Commit: YES | Message: `test(sync): define markdown note contract` | Files: [`package.json`, `package-lock.json`, `jest.config.js`, `fixtures/shufflenote-note-v1.md`, `fixtures/shufflenote-tombstone-v1.md`, `src/services/icloudDriveMarkdown.ts`, `src/services/__tests__/icloudDriveMarkdown.test.ts`]

- [ ] 2. Add the iOS Expo native iCloud Drive file module

  What to do: Create a new local Expo module `modules/shufflenote-icloud-drive` that exposes iOS file operations needed by the TypeScript sync facade: `checkAvailability()`, `listNoteFiles()`, `readFile(path)`, `writeFile(path, contents)`, `deleteFile(path)`, `listDeletedMarkers()`, `writeDeletedMarker(id, contents)`, `deleteDeletedMarker(id)`, and `addListener('onDriveChange', ...)`. Use `FileManager.default.url(forUbiquityContainerIdentifier: "iCloud.com.whitehander.shufflenote")` off the main thread, create `Documents/ShuffleNote/Notes` and `Documents/ShuffleNote/.deleted`, wrap reads/writes/deletes in `NSFileCoordinator`, and use foreground rescan plus `NSMetadataQuery` where available to emit `onDriveChange` without remote notifications. Add web/android stubs that report unavailable without throwing. Update `app.json` to enable iCloud document storage with visible iCloud Drive documents.
  Must NOT do: Do not keep `CloudKit` record-zone/subscription code in the new module. Do not register for remote notifications. Do not require user-selected folders.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [3] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `modules/shufflenote-cloud-kit/expo-module.config.json:1` - current local Expo module registration pattern.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudKit.podspec:1` - local module podspec shape to mirror with the new module name.
  - Pattern:  `modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule.ts:10` - current TypeScript native module wrapper pattern.
  - Pattern:  `modules/shufflenote-cloud-kit/android/src/main/java/expo/modules/shufflenotecloudkit/ShuffleNoteCloudKitModule.kt:6` - Android unavailable stub pattern.
  - API/Type: `app.json:19` - current iOS entitlements include CloudKit-only iCloud services and need CloudDocuments/iCloud Drive document configuration.
  - External: `https://developer.apple.com/documentation/foundation/filemanager/url(forubiquitycontaineridentifier:)` - iCloud ubiquity container URL API; do not call on the main thread.
  - External: `https://developer.apple.com/documentation/foundation/nsfilecoordinator` - coordinate reads/writes/deletes.
  - External: `https://developer.apple.com/documentation/foundation/nsmetadataquery` - use for iCloud document change discovery where available.
  - External: `https://docs.expo.dev/modules/module-config/` - Expo module config reference.

  Acceptance criteria (agent-executable only):
  - [ ] `modules/shufflenote-icloud-drive/expo-module.config.json` registers the Apple module `ShuffleNoteICloudDriveModule` and does not register an app delegate subscriber for remote notifications.
  - [ ] `modules/shufflenote-icloud-drive/src/ShuffleNoteICloudDriveModule.ts` exports the exact functions listed in "What to do" with TypeScript types for relative paths and file contents.
  - [ ] `modules/shufflenote-icloud-drive/ios/ShuffleNoteICloudDriveModule.swift` contains no `CloudKit`, `CKContainer`, `CKRecord`, `registerForRemoteNotifications`, or subscription symbols, and it does contain `NSFileCoordinator`.
  - [ ] `app.json` sets `ios.usesIcloudStorage` to `true`, includes `NSUbiquitousContainers` for `iCloud.com.whitehander.shufflenote`, and changes iCloud services from CloudKit-only to document storage.
  - [ ] `npm run typecheck` passes.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: Native module has no CloudKit runtime dependency
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && bash -o pipefail -c '! rg -n "CloudKit|CKContainer|CKRecord|registerForRemoteNotifications|Subscription" modules/shufflenote-icloud-drive/ios app.json 2>&1 | tee .omo/evidence/task-2-no-cloudkit.log' && rg -n "NSFileCoordinator|NSMetadataQuery|NSUbiquitousContainers|usesIcloudStorage" modules/shufflenote-icloud-drive/ios app.json 2>&1 | tee .omo/evidence/task-2-drive-documents.log
    Expected: Command exits 0 because no CloudKit-only symbols are found in the new iCloud Drive module or app config.
    Evidence: .omo/evidence/task-2-no-cloudkit.log

  Scenario: iCloud Drive unavailable stub is graceful
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run typecheck 2>&1 | tee .omo/evidence/task-2-typecheck.log
    Expected: Typecheck exits 0 and web/android stubs typecheck with unavailable results instead of throwing at import time.
    Evidence: .omo/evidence/task-2-typecheck.log
  ```

  Commit: YES | Message: `feat(ios): add icloud drive file module` | Files: [`app.json`, `modules/shufflenote-icloud-drive/**`]

- [ ] 3. Replace the iOS TypeScript CloudKit facade with iCloud Drive Markdown sync

  What to do: Add `src/services/iCloudDriveSync.ts` that calls the new native module, reads/writes one Markdown file per nonblank note using `icloudDriveMarkdown.ts`, reads/writes tombstones, merges local DB notes/deleted markers with remote files, and returns the existing sync result shape expected by `useNotesStore`. Rewire `src/store/useNotesStore.ts` from `CloudKitService` to the new service while preserving the active-sync/pending-sync loop, `removeSyncedNotes`, `replaceSyncedNotes`, and `clearSyncedDeletedNotes` flow. Replace `AppNavigator`'s CloudKit subscription/remote notification listener with the new `onDriveChange` foreground/file-change listener. Keep `DEFAULT_ICLOUD_SYNC_ENABLED` false.
  Must NOT do: Do not change unrelated note editing behavior. Do not delete the old CloudKit module in this task; cleanup happens after both platforms are green. Do not hide malformed file errors.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [6, 8] | Blocked by: [1, 2]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/services/cloudKit.ts:65` - current service result shape and platform-unavailable behavior to preserve at the TypeScript boundary.
  - Pattern:  `src/store/useNotesStore.ts:164` - existing sync loop, pending sync behavior, and result application.
  - Pattern:  `src/services/database.ts:193` - local delete markers that must become iCloud Drive tombstones.
  - Pattern:  `src/services/database.ts:230` - `replaceSyncedNotes` already applies newer/equal remote notes into SQLite.
  - Pattern:  `src/navigation/AppNavigator.tsx:178` - active CloudKit subscription and remote-change listener that must be replaced.
  - API/Type: `modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKit.types.ts:27` - current sync result fields to keep compatible until cleanup.
  - Test:     `src/services/__tests__/icloudDriveMarkdown.test.ts` - codec tests from Task 1.
  - External: `https://docs.expo.dev/versions/latest/sdk/filesystem/` - Expo file-system docs; use only for local app files, not direct iCloud container access.

  Acceptance criteria (agent-executable only):
  - [ ] Add tests in `src/services/__tests__/iCloudDriveSync.test.ts` named `writes each local note as an individual markdown file`, `downloads a newer markdown file into local notes`, `keeps local like score when local updatedAt is newer`, `applies a remote tombstone to delete the local note`, and `surfaces malformed frontmatter without deleting the file`.
  - [ ] `npm test -- --runTestsByPath src/services/__tests__/iCloudDriveSync.test.ts --runInBand` passes.
  - [ ] `npm run typecheck` passes.
  - [ ] `rg -n "CloudKitService|src/services/cloudKit|ShuffleNoteCloudKitModule|ensureSubscription|subscribeToRemoteChanges" src` finds no active imports/listener calls from app code.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: iOS service writes individual Markdown files and merges newer remote edits
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm test -- --runTestsByPath src/services/__tests__/iCloudDriveSync.test.ts --runInBand --testNamePattern "writes each local note as an individual markdown file|downloads a newer markdown file into local notes|keeps local like score when local updatedAt is newer" 2>&1 | tee .omo/evidence/task-3-ios-sync-happy.log
    Expected: Jest exits 0 and verifies one `.md` write per note plus latest-updatedAt merge behavior.
    Evidence: .omo/evidence/task-3-ios-sync-happy.log

  Scenario: iOS malformed frontmatter and tombstone handling
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm test -- --runTestsByPath src/services/__tests__/iCloudDriveSync.test.ts --runInBand --testNamePattern "applies a remote tombstone to delete the local note|surfaces malformed frontmatter without deleting the file" 2>&1 | tee .omo/evidence/task-3-ios-sync-edge.log
    Expected: Jest exits 0, malformed file remains in the fake drive, and the error contains the bad filename.
    Evidence: .omo/evidence/task-3-ios-sync-edge.log

  Scenario: iOS app code has no CloudKit subscription listener
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && bash -o pipefail -c '! rg -n "CloudKitService|src/services/cloudKit|ShuffleNoteCloudKitModule|ensureSubscription|subscribeToRemoteChanges" src 2>&1 | tee .omo/evidence/task-3-no-cloudkit-app-code.log'
    Expected: Command exits 0 because no app source imports or calls the old CloudKit service/listener.
    Evidence: .omo/evidence/task-3-no-cloudkit-app-code.log
  ```

  Commit: YES | Message: `feat(sync): use icloud drive markdown on ios` | Files: [`src/services/iCloudDriveSync.ts`, `src/services/__tests__/iCloudDriveSync.test.ts`, `src/store/useNotesStore.ts`, `src/navigation/AppNavigator.tsx`]

- [ ] 4. Add the macOS Markdown codec and iCloud Drive file store

  What to do: Add Swift equivalents for the canonical Markdown file contract and iCloud Drive file operations. Create `macos/Sources/ShuffleNoteMac/MarkdownNoteDocument.swift` for parse/serialize/filename rules and `macos/Sources/ShuffleNoteMac/ICloudDriveNoteFileStore.swift` for container/folder/list/read/write/delete/tombstone operations. The Swift codec must read the same `fixtures/shufflenote-note-v1.md` and `fixtures/shufflenote-tombstone-v1.md` files created in Task 1. The file store must support a test initializer with a temporary root URL so unit tests do not require a signed iCloud container. Production code must use `FileManager.url(forUbiquityContainerIdentifier:)`, `Documents/ShuffleNote/Notes`, `Documents/ShuffleNote/.deleted`, `NSFileCoordinator`, and `NSMetadataQuery` or foreground rescans for change discovery.
  Must NOT do: Do not wire the service into `CloudSyncController` yet. Do not remove `CloudKitNoteSyncService.swift` in this task. Do not require actual iCloud in unit tests.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [5, 6] | Blocked by: [1]

  References (executor has NO interview context - be exhaustive):
  - API/Type: `macos/Sources/ShuffleNoteMac/CloudNoteSyncModels.swift:8` - `CloudNoteSnapshot` is the sync payload to serialize.
  - API/Type: `macos/Sources/ShuffleNoteMac/Models.swift:3` - local `Note` includes quick-input coordinates that must become frontmatter-only.
  - Test:     `fixtures/shufflenote-note-v1.md` - shared golden note fixture created by Task 1; Swift and TypeScript must parse identical bytes.
  - Pattern:  `macos/Tests/ShuffleNoteMacTests/CloudNoteSyncTests.swift:4` - Swift Testing suite style.
  - Pattern:  `macos/Package.swift:20` - test target already depends on the executable target.
  - External: `https://developer.apple.com/documentation/foundation/nsmetadataquery` - file discovery guidance for iCloud documents.
  - External: `https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/iCloud/iCloud.html` - Apple iCloud file management guidance; use `Documents/` for user-visible documents.

  Acceptance criteria (agent-executable only):
  - [ ] Add `macos/Tests/ShuffleNoteMacTests/MarkdownNoteDocumentTests.swift` tests named `roundTripsReadableMarkdownWithFrontmatter`, `parsesSharedV1GoldenFixture`, `rejectsNestedYamlValues`, `rejectsMalformedFrontmatterWithFilename`, `keepsBodyStartingWithDashDelimiter`, and `makesStableFilenameForExistingIdentifier`.
  - [ ] Add `macos/Tests/ShuffleNoteMacTests/ICloudDriveNoteFileStoreTests.swift` tests named `writesListsReadsAndDeletesNoteFilesInTemporaryRoot`, `writesAndClearsDeletedMarkers`, and `reportsUnavailableWhenUbiquityContainerIsMissing`.
  - [ ] `cd macos && swift test --filter MarkdownNoteDocumentTests` passes.
  - [ ] `cd macos && swift test --filter ICloudDriveNoteFileStoreTests` passes.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: macOS Markdown codec and temp file store happy path
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter "MarkdownNoteDocumentTests|ICloudDriveNoteFileStoreTests" 2>&1 | tee ../.omo/evidence/task-4-macos-file-store.log
    Expected: Swift Testing exits 0 and verifies readable Markdown round-trip plus temp-root list/read/write/delete.
    Evidence: .omo/evidence/task-4-macos-file-store.log

  Scenario: macOS unavailable iCloud Drive and malformed frontmatter edge path
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter "reportsUnavailableWhenUbiquityContainerIsMissing|rejectsNestedYamlValues|rejectsMalformedFrontmatterWithFilename" 2>&1 | tee ../.omo/evidence/task-4-macos-file-store-error.log
    Expected: Swift Testing exits 0 and errors are typed/localized without mutating malformed files.
    Evidence: .omo/evidence/task-4-macos-file-store-error.log
  ```

  Commit: YES | Message: `feat(mac): add icloud drive markdown store` | Files: [`macos/Sources/ShuffleNoteMac/MarkdownNoteDocument.swift`, `macos/Sources/ShuffleNoteMac/ICloudDriveNoteFileStore.swift`, `macos/Tests/ShuffleNoteMacTests/MarkdownNoteDocumentTests.swift`, `macos/Tests/ShuffleNoteMacTests/ICloudDriveNoteFileStoreTests.swift`]

- [ ] 5. Wire macOS sync controller/store to iCloud Drive instead of CloudKit

  What to do: Introduce a small sync-service protocol and neutral report type (`NoteSyncService`, `NoteSyncReport`), implement `ICloudDriveNoteSyncService` using the Task 4 file store and existing `CloudNoteMerger` policy, and change `CloudSyncController` to depend on that protocol instead of `CloudKitNoteSyncService`/`CloudKitSyncReport`. Preserve `syncNow()`, `syncing`, `lastSyncedAt`, `lastError`, `lastResult`, pending-sync coalescing, blank-note filtering, and NoteStore application methods. Update macOS entitlements from CloudKit-only to iCloud Documents support while keeping sandbox/network/user-selected file entitlements that are still needed. Update `macos/scripts/build-app.sh` variable names and profile validation so it checks iCloud container IDs and `CloudDocuments` service instead of CloudKit environment as the sync requirement.
  Must NOT do: Do not rename the whole UI/controller surface unless required by compiler. Do not break existing quick input or autosave behavior. Do not revert the existing user change in `NoteStore.swift`.

  Parallelization: Can parallel: NO | Wave 3 | Blocks: [6, 8] | Blocked by: [1, 4]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudSyncController.swift:23` - current service factory injection pattern for tests.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudSyncController.swift:121` - current sync loop and store application flow to preserve.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudSyncController.swift:154` - blank note filtering must remain.
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:155` - local snapshots source.
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:184` - local application of synced notes preserves newer/equal update behavior.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudKitNoteSyncService.swift:48` - current `syncNotes(localNotes:deletedNotes:)` contract to replace.
  - Pattern:  `macos/scripts/build-app.sh:11` - signing script uses `CLOUDKIT_CONTAINER_IDENTIFIER`; rename/repurpose for iCloud Drive documents.
  - Pattern:  `macos/scripts/build-app.sh:103` - signing script validates iCloud container IDs.
  - Pattern:  `macos/scripts/build-app.sh:108` - signing script currently validates CloudKit environment; replace with `com.apple.developer.icloud-services` containing `CloudDocuments`.
  - API/Type: `macos/ShuffleNoteMac.entitlements:11` - development iCloud entitlement currently references CloudKit service.
  - API/Type: `macos/ShuffleNoteMac.AppStore.entitlements:11` - App Store iCloud entitlement currently references CloudKit service.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudSyncControllerTests.swift:5` - controller behavior tests to adapt.
  - Test:     `macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift:5` - store merge/delete marker tests to preserve.

  Acceptance criteria (agent-executable only):
  - [ ] Add/update `macos/Tests/ShuffleNoteMacTests/ICloudDriveNoteSyncServiceTests.swift` tests named `uploadsLocalSnapshotsAsMarkdownFiles`, `downloadsNewerMarkdownIntoMergeReport`, `deletesLocalNoteForRemoteTombstone`, `keepsNewerLocalLikeScore`, and `skipsMalformedRemoteFileAndReportsError`.
  - [ ] Update `CloudSyncControllerTests` so entitlement-missing/drive-unavailable behavior reports `iCloud Drive is not available in this build or account.` or the exact localized string chosen by implementation.
  - [ ] `cd macos && swift test --filter ICloudDriveNoteSyncServiceTests` passes.
  - [ ] `cd macos && swift test --filter CloudSyncControllerTests` passes.
  - [ ] `cd macos && swift test --filter NoteStoreCloudSyncTests` passes.
  - [ ] `macos/scripts/build-app.sh` no longer contains `CLOUDKIT_CONTAINER_IDENTIFIER`, `cloudkit_environments`, or CloudKit environment validation as the iCloud signing gate.
  - [ ] `rg -n "CloudKit|CKContainer|CKRecord|CKDatabase|CKSubscription|CloudKitSyncReport|CloudKitNoteSyncService" macos/Sources/ShuffleNoteMac macos/Tests/ShuffleNoteMacTests macos/scripts/build-app.sh` finds no active runtime/test/script dependency except in deleted files or a transitional file scheduled for removal in Task 8.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: macOS iCloud Drive sync service handles upload/download/delete/like merge
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter "ICloudDriveNoteSyncServiceTests|NoteStoreCloudSyncTests" 2>&1 | tee ../.omo/evidence/task-5-macos-sync.log
    Expected: Swift Testing exits 0 and covers Markdown upload, newer remote download, tombstone delete, and newer local like score.
    Evidence: .omo/evidence/task-5-macos-sync.log

  Scenario: macOS drive unavailable and malformed file errors are graceful
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter "CloudSyncControllerTests|skipsMalformedRemoteFileAndReportsError" 2>&1 | tee ../.omo/evidence/task-5-macos-sync-error.log
    Expected: Swift Testing exits 0 and verifies unavailable/malformed states update `lastError` without deleting local notes or malformed files.
    Evidence: .omo/evidence/task-5-macos-sync-error.log

  Scenario: macOS signing script validates iCloud Drive documents instead of CloudKit
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && bash -o pipefail -c '! rg -n "CLOUDKIT_CONTAINER_IDENTIFIER|cloudkit_environments|CloudKitSyncReport|CloudKitNoteSyncService" macos/scripts/build-app.sh macos/Sources/ShuffleNoteMac macos/Tests/ShuffleNoteMacTests 2>&1 | tee .omo/evidence/task-5-no-macos-cloudkit.log' && rg -n "CloudDocuments|ICLOUD_CONTAINER_IDENTIFIER|com.apple.developer.icloud-services" macos/scripts/build-app.sh macos/ShuffleNoteMac.entitlements macos/ShuffleNoteMac.AppStore.entitlements 2>&1 | tee .omo/evidence/task-5-macos-documents-entitlements.log
    Expected: First command exits 0; second command finds document-storage entitlement/script checks.
    Evidence: .omo/evidence/task-5-no-macos-cloudkit.log
  ```

  Commit: YES | Message: `feat(mac): sync notes through icloud drive` | Files: [`macos/Sources/ShuffleNoteMac/CloudSyncController.swift`, `macos/Sources/ShuffleNoteMac/ICloudDriveNoteSyncService.swift`, `macos/Sources/ShuffleNoteMac/CloudNoteSyncModels.swift`, `macos/Sources/ShuffleNoteMac/NoteStore.swift`, `macos/ShuffleNoteMac.entitlements`, `macos/ShuffleNoteMac.AppStore.entitlements`, `macos/scripts/build-app.sh`, `macos/Tests/ShuffleNoteMacTests/**`]

- [ ] 6. Harden cross-platform migration, conflict, delete, and malformed-file behavior

  What to do: Add explicit integration tests that prove an existing local SQLite note set migrates to per-note Markdown on first sync, a second platform imports those files into SQLite, local delete writes a tombstone, remote tombstone deletes local DB rows, a newer local like score is preserved, equal timestamp conflicts prefer the Markdown file, and malformed files are skipped with actionable errors. Align TypeScript and Swift field names, filename rules, and tombstone rules exactly. Add a shared human-readable schema comment block to both codec files, and verify both platforms parse the same golden fixture bytes. Add a release/QA note in the implementation summary that CloudKit-only remote records not already present in local SQLite are not automatically imported.
  Must NOT do: Do not add a separate cross-language build system. Do not make malformed files fatal for the whole sync. Do not purge tombstones without a passing test that both platforms clear the same marker. Do not add a new CloudKit one-time importer unless the user explicitly expands scope.

  Parallelization: Can parallel: NO | Wave 4 | Blocks: [8] | Blocked by: [3, 5]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/services/database.ts:217` - iOS clears synced deleted-note markers after remote acknowledgment.
  - Pattern:  `src/services/database.ts:262` - iOS removes notes deleted remotely.
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:218` - macOS removes notes deleted remotely.
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:229` - macOS clears synced deleted-note markers.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudNoteSyncModels.swift:78` - existing latest-update merge policy.
  - Test:     `src/services/__tests__/iCloudDriveSync.test.ts` - iOS fake-drive sync tests from Task 3.
  - Test:     `macos/Tests/ShuffleNoteMacTests/ICloudDriveNoteSyncServiceTests.swift` - macOS fake-drive sync tests from Task 5.
  - Test:     `fixtures/shufflenote-note-v1.md` - shared fixture proving TypeScript and Swift parse the same sync artifact.

  Acceptance criteria (agent-executable only):
  - [ ] Add/extend iOS tests named `migrates existing sqlite notes to drive files on first enable`, `imports drive files into an empty local database`, `prefers drive content on equal updatedAt conflict`, and `newer note resurrects an older tombstone`.
  - [ ] Add/extend macOS tests named `migratesExistingStoreNotesToDriveFilesOnFirstSync`, `importsDriveFilesIntoEmptyStore`, `prefersDriveContentOnEqualUpdatedAtConflict`, and `newerNoteResurrectsOlderTombstone`.
  - [ ] Add a check that TypeScript and Swift tests both read `fixtures/shufflenote-note-v1.md` from the repository root, not duplicated fixture copies.
  - [ ] `npm test -- --runTestsByPath src/services/__tests__/iCloudDriveSync.test.ts --runInBand` passes.
  - [ ] `cd macos && swift test --filter ICloudDriveNoteSyncServiceTests` passes.
  - [ ] `npm run typecheck` passes.
  - [ ] `cd macos && swift test` passes.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: Cross-platform migration and merge regression suite
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm test -- --runTestsByPath src/services/__tests__/iCloudDriveSync.test.ts --runInBand 2>&1 | tee .omo/evidence/task-6-ios-migration.log && cd macos && swift test --filter ICloudDriveNoteSyncServiceTests 2>&1 | tee ../.omo/evidence/task-6-macos-migration.log
    Expected: Both commands exit 0; logs include first-sync local SQLite migration, empty-store import, delete tombstone, like-score preservation, golden fixture parsing, and equal-timestamp conflict tests.
    Evidence: .omo/evidence/task-6-ios-migration.log

  Scenario: Malformed file does not block valid file sync
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm test -- --runTestsByPath src/services/__tests__/iCloudDriveSync.test.ts --runInBand --testNamePattern "surfaces malformed frontmatter without deleting the file" 2>&1 | tee .omo/evidence/task-6-malformed-ios.log && cd macos && swift test --filter skipsMalformedRemoteFileAndReportsError 2>&1 | tee ../.omo/evidence/task-6-malformed-macos.log
    Expected: Both commands exit 0; valid notes sync while malformed file remains untouched and appears in the error.
    Evidence: .omo/evidence/task-6-malformed-ios.log
  ```

  Commit: YES | Message: `test(sync): cover icloud drive migration conflicts` | Files: [`src/services/icloudDriveMarkdown.ts`, `src/services/iCloudDriveSync.ts`, `src/services/__tests__/iCloudDriveSync.test.ts`, `macos/Sources/ShuffleNoteMac/MarkdownNoteDocument.swift`, `macos/Sources/ShuffleNoteMac/ICloudDriveNoteSyncService.swift`, `macos/Tests/ShuffleNoteMacTests/ICloudDriveNoteSyncServiceTests.swift`]

- [ ] 7. Update settings UI, status copy, and export affordances for iCloud Drive Markdown

  What to do: Update iOS and macOS settings/status labels from generic CloudKit/iCloud sync language to iCloud Drive Markdown language. On iOS, keep the settings layout but change copy, icons only if needed, and error text so users understand files are stored in iCloud Drive. On macOS, update `SettingsModalView` status strings and button labels. Update the current all-notes Markdown export copy so it does not imply it is the sync format; if keeping export, label it as a separate manual export. Add UI-safe tests only where test infra exists; otherwise rely on typecheck/build and computer-use QA screenshots.
  Must NOT do: Do not redesign the settings page. Do not add onboarding, landing pages, or extra explanatory screens. Do not remove manual export unless a test proves there is an equivalent user action.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [8] | Blocked by: [1]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/features/settings/screens/SettingsScreen.tsx:475` - iOS data management card and sync button UI.
  - Pattern:  `src/features/settings/screens/SettingsScreen.tsx:540` - manual export button UI.
  - Pattern:  `src/i18n/index.ts:130` - Korean data-management sync/export strings.
  - Pattern:  `src/i18n/index.ts:295` - English data-management sync/export strings.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:839` - macOS settings modal.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:844` - macOS sync status text.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:896` - macOS iCloud sync section UI.
  - Test:     `macos/Tests/ShuffleNoteMacTests/MacVisualSnapshotTests.swift:7` - optional macOS screenshot generation pattern.

  Acceptance criteria (agent-executable only):
  - [ ] `src/i18n/index.ts` has Korean and English labels for "iCloud Drive Markdown sync", syncing, enabled, disabled, unavailable, malformed file, and manual export distinction.
  - [ ] `SettingsScreen.tsx` uses the new translation keys and still disables the sync button while syncing.
  - [ ] `Views.swift` settings modal says "iCloud Drive Markdown" or Korean equivalent and no longer says "10초마다 자동 동기화" unless the 10-second timer remains true and tested.
  - [ ] `npm run typecheck` passes.
  - [ ] `npm run macos:build` passes.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: iOS settings copy compiles and exposes iCloud Drive Markdown labels
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run typecheck 2>&1 | tee .omo/evidence/task-7-ios-settings-typecheck.log && rg -n "iCloud Drive|Markdown|iCloud Drive Markdown|iCloud 드라이브|마크다운" src/i18n/index.ts src/features/settings/screens/SettingsScreen.tsx 2>&1 | tee .omo/evidence/task-7-ios-settings-copy.log
    Expected: Typecheck exits 0 and copy search finds both Korean and English iCloud Drive Markdown strings.
    Evidence: .omo/evidence/task-7-ios-settings-typecheck.log

  Scenario: macOS settings build and copy search
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run macos:build 2>&1 | tee .omo/evidence/task-7-macos-settings-build.log && rg -n "iCloud Drive|Markdown|iCloud 드라이브|마크다운" macos/Sources/ShuffleNoteMac/Views.swift 2>&1 | tee .omo/evidence/task-7-macos-settings-copy.log
    Expected: Build exits 0 and copy search finds the updated macOS settings/status labels.
    Evidence: .omo/evidence/task-7-macos-settings-build.log
  ```

  Commit: YES | Message: `feat(ui): describe icloud drive markdown sync` | Files: [`src/features/settings/screens/SettingsScreen.tsx`, `src/i18n/index.ts`, `macos/Sources/ShuffleNoteMac/Views.swift`]

- [ ] 8. Remove active CloudKit leftovers and run real iOS/macOS iCloud Drive QA

  What to do: After Tasks 1-7 pass, delete or fully detach obsolete CloudKit service files so app code no longer references CloudKit record sync. Run full automated verification, local iOS Release build/install/launch on the known device, and macOS run/build QA. Before real migration QA, verify the notes expected to migrate are visible locally in the app because CloudKit-only remote records are outside automatic import scope. For real manual QA, create one iOS note with content `Drive sync roundtrip iOS`, sync it, verify a readable `.md` file appears in iCloud Drive with YAML frontmatter; edit the Markdown body on macOS or in Finder/iCloud Drive to `Drive sync roundtrip edited on Mac`, sync/import, and verify iOS local DB shows the edited body. Then delete a note on one platform and verify the other platform removes it after sync while preserving unrelated likes.
  Must NOT do: Do not use EAS. Do not push or release. Do not commit unrelated dirty screenshot/doc/script changes. Do not claim completion if real iCloud Drive QA cannot run; report the blocker and retain automated evidence.

  Parallelization: Can parallel: NO | Wave 5 | Blocks: [final verification] | Blocked by: [6, 7]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/services/cloudKit.ts:37` - old iOS service class to delete or leave unreachable only if tests prove no app import remains.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudKitModule.swift:35` - old iOS native CloudKit module to remove or detach from autolinking.
  - Pattern:  `src/navigation/AppNavigator.tsx:178` - old CloudKit subscription/listener path that must be gone.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudKitNoteSyncService.swift:21` - old macOS CloudKit service to remove after iCloud Drive service is wired.
  - Pattern:  `app.json:22` - old iOS CloudKit entitlements/background modes to remove or replace with document storage config.
  - Pattern:  `macos/scripts/build-app.sh:108` - old CloudKit environment profile validation must be gone.
  - Pattern:  `AGENTS.md:18` - project local iPhone Release install policy.
  - Pattern:  `AGENTS.md:21` - known target phone UDID `00008140-000979AE3082201C`.
  - Test:     `package.json:14` - `npm run macos:build` command.
  - Test:     `package.json:22` - `npm run typecheck` command.

  Acceptance criteria (agent-executable only):
  - [ ] `rg -n "CloudKit|CKContainer|CKRecord|CKDatabase|CKSubscription|ShuffleNoteCloudKit|CloudKitService|ensureSubscription|subscribeToRemoteChanges|cloudkit_environments" src modules macos app.json` finds no active source/config/script references. If deleted files still appear in git history only, this command against the working tree must exit with no matches.
  - [ ] `npm test -- --runInBand` passes.
  - [ ] `npm run typecheck` passes.
  - [ ] `npx expo-doctor` passes or reports only pre-existing unrelated warnings captured in evidence.
  - [ ] `cd macos && swift test` passes.
  - [ ] `npm run macos:build` passes.
  - [ ] Local iOS Release build, install, and launch succeed on device `00008140-000979AE3082201C`.
  - [ ] Real QA evidence shows local notes existed before first iCloud Drive sync, a readable `.md` file with YAML frontmatter, successful body edit round-trip, malformed-file error handling, delete propagation, and like-score preservation.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: Full automated regression after CloudKit removal
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm test -- --runInBand 2>&1 | tee .omo/evidence/task-8-jest.log && npm run typecheck 2>&1 | tee .omo/evidence/task-8-typecheck.log && npx expo-doctor 2>&1 | tee .omo/evidence/task-8-expo-doctor.log && cd macos && swift test 2>&1 | tee ../.omo/evidence/task-8-swift-test.log && swift build 2>&1 | tee ../.omo/evidence/task-8-swift-build.log
    Expected: All commands exit 0, or `npx expo-doctor` only reports a documented pre-existing unrelated warning with no iCloud/Expo module error.
    Evidence: .omo/evidence/task-8-jest.log

  Scenario: Real iPhone Release build/install/launch
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl list devices 2>&1 | tee .omo/evidence/task-8-ios-device-list.log && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'id=00008140-000979AE3082201C' build 2>&1 | tee .omo/evidence/task-8-ios-release-build.log && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl device install app --device 00008140-000979AE3082201C /Users/whitehander/Library/Developer/Xcode/DerivedData/ShuffleNote-evnepbxvwzsrkgawivegequimzxz/Build/Products/Release-iphoneos/ShuffleNote.app 2>&1 | tee .omo/evidence/task-8-ios-install.log && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl device process launch --device 00008140-000979AE3082201C --terminate-existing com.whitehander.shufflenote 2>&1 | tee .omo/evidence/task-8-ios-launch.log
    Expected: Device is listed, Release build exits 0, install exits 0, launch exits 0, and no `No script URL provided` error appears.
    Evidence: .omo/evidence/task-8-ios-release-build.log

  Scenario: Real cross-platform iCloud Drive Markdown round-trip
    Tool:     computer-use
    Steps:    Launch the installed iPhone app on `Mark‘s iPhone 16`; confirm the expected local notes are visible before enabling sync; open Settings; enable iCloud Drive Markdown sync; create a note with body `Drive sync roundtrip iOS`; wait for sync status success. On macOS, run `tmux new-session -d -s shufflenote-macos-qa 'cd /Users/whitehander/Project/shufflenote/macos && swift run ShuffleNoteMac 2>&1 | tee ../.omo/evidence/task-8-macos-run.log'`, open Finder to iCloud Drive > ShuffleNote > Notes, open the generated `.md`, verify YAML frontmatter exists, change the body to `Drive sync roundtrip edited on Mac`, save, trigger sync in the macOS app, then trigger sync on iOS and inspect the note body.
    Expected: The `.md` file is readable Markdown with YAML frontmatter; iOS displays `Drive sync roundtrip edited on Mac`; no duplicate note is created.
    Evidence: .omo/evidence/task-8-real-roundtrip.png

  Scenario: Delete, malformed file, and like-score regression
    Tool:     computer-use
    Steps:    With the macOS app still running, create two notes named `Delete propagation check` and `Like score preservation check`; increase the like score on `Like score preservation check`; sync; delete `Delete propagation check` on iOS; in Finder create `bad-frontmatter.md` in iCloud Drive > ShuffleNote > Notes with contents `---\nid: \n---\nBroken`; sync both platforms.
    Expected: `Delete propagation check` disappears on macOS, `Like score preservation check` retains its like score, `bad-frontmatter.md` remains untouched, and both apps surface an error naming `bad-frontmatter.md`.
    Evidence: .omo/evidence/task-8-delete-malformed-like.png
  ```

  Commit: YES | Message: `refactor(sync): remove cloudkit sync backend` | Files: [`src/services/cloudKit.ts`, `modules/shufflenote-cloud-kit/**`, `app.json`, `src/services/__tests__/**`, `macos/Sources/ShuffleNoteMac/CloudKitNoteSyncService.swift`, `macos/Sources/ShuffleNoteMac/CloudSyncController.swift`, `macos/ShuffleNoteMac.entitlements`, `macos/ShuffleNoteMac.AppStore.entitlements`, `macos/Tests/ShuffleNoteMacTests/**`]

## Final verification wave (MANDATORY - after all implementation tasks)
> Runs in PARALLEL. ALL must APPROVE. Surface results to the caller and wait for an explicit "okay" before declaring complete.
- [ ] F1. Plan compliance audit - every task done, every acceptance criterion met
- [ ] F2. Code quality review - diagnostics clean, idioms match, no dead code
- [ ] F3. Real manual QA - every QA scenario executed with evidence captured
- [ ] F4. Scope fidelity - nothing extra shipped beyond Must-Have, nothing Must-NOT-Have introduced

## Commit strategy
- One logical change per commit. Conventional Commits (`<type>(<scope>): <subject>` body + footer).
- Atomic: every commit builds and passes tests on its own.
- No "WIP" / "fix typo squash later" commits on the final branch - clean up before merge.
- Reference the plan file path in the final commit footer: `Plan: .omo/plans/icloud-drive-markdown-sync.md`.

## Success criteria
- All Must-Have shipped; all QA scenarios pass with captured evidence; F1-F4 approved; commit history clean.
