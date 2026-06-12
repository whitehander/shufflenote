# iOS iCloud Drive Markdown Sync Patch

## TL;DR
> Summary:      Finish the in-progress iOS iCloud Drive Markdown sync patch by stabilizing the app-facing service, matching the macOS Markdown wire format, proving it in iOS Simulator, then uploading and submitting the iOS patch build for App Review.
> Deliverables:
> - iOS app surface uses `ICloudDriveService` instead of active `CloudKitService` calls
> - iOS native Markdown codec reads/writes macOS-compatible frontmatter/body files
> - Version/build/signing settings are aligned for iOS `1.1.1 (6)` unless App Store Connect requires a newer build
> - Simulator build/run/iCloud Drive smoke evidence under `.omo/ulw-loop/evidence/`
> - Local Apple-tooling archive/export, Fastlane upload, and review submission transcript
> Effort:       Medium
> Risk:         Medium - most iCloud Drive plumbing already exists, but cross-platform Markdown compatibility and App Store external state can still block release.

## Scope
### Must have
- Keep the current low-risk architecture: app-facing TypeScript uses `ICloudDriveService`; the existing native Expo module may remain named `ShuffleNoteCloudKit` for binary/project compatibility during this patch.
- Use iCloud Drive document storage, not CloudKit record zones, for note sync on iOS.
- Store notes under the app ubiquity container at `Documents/Notes/<id>.md`, matching the current macOS `CloudDriveNoteSyncService` path contract.
- Make iOS Markdown files compatible with macOS `CloudDriveMarkdownCodec`: unquoted safe note IDs, `---` frontmatter delimiter, a single blank line before the body, and no extra leading newline when importing macOS files.
- Preserve latitude/longitude in iOS frontmatter while keeping macOS tolerant of those extra fields.
- Exclude blank notes from iOS iCloud Drive upload, matching macOS `CloudSyncController.syncableSnapshots`.
- Preserve the existing SQLite local cache and deleted-note marker flow.
- Align `app.json`, generated iOS project settings, release metadata, and exported IPA version/build values before upload.
- Test with iOS Simulator before upload; do not submit if the simulator iCloud Drive smoke path cannot prove either a valid write or a clearly documented iCloud-unavailable blocker.
- Use local Apple tooling and Fastlane only. No EAS Build, EAS Submit, EAS credentials, push, merge, or live release.
- Keep App Store release manual; do not enable automatic release.
- Commit only the iOS patch files and directly related metadata. Keep unrelated dirty macOS screenshots/docs/artifacts out of these commits unless a task below explicitly names the file.

### Must NOT have (guardrails, anti-slop, scope boundaries)
- Must not rename the native module/pod from `ShuffleNoteCloudKit` during this patch unless a build failure proves it is required.
- Must not add a new sync backend, remote server, or CloudKit record subscription path.
- Must not use user-selected folders, all-notes Markdown exports, JSON blobs, or binary archives as the primary sync artifact.
- Must not rewrite the macOS sync architecture or resubmit macOS.
- Must not add broad UI redesigns; only update user-visible wording needed to say iCloud Drive accurately.
- Must not clobber current uncommitted macOS screenshot work, `.codex/` artifacts, or prior `.omo/ulw-loop/` evidence.
- Must not submit review until typecheck, iCloud Drive tests, simulator build/run, simulator sync smoke, archive/export, and Fastlane preflight all pass with evidence.

## Verification strategy
> Zero human intervention - all verification is agent-executed.
- Test decision: TDD + focused TypeScript command test, Swift codec harness, Xcode simulator build/run, shell smoke checks, Fastlane preflight
- QA policy: every task has agent-executed scenarios
- Evidence: `.omo/ulw-loop/evidence/task-<N>-<slug>.<ext>`

## Execution strategy
### Parallel execution waves
> Target 5-8 tasks per wave. <3 per wave (except final) = under-splitting.
> Extract shared dependencies as Wave-1 tasks to maximize parallelism.

Wave 1 (no dependencies):
- Task 1: Stabilize app-facing iCloud Drive service and TypeScript tests
- Task 2: Fix iOS/macOS Markdown wire-format parity
- Task 4: Align iOS version/build/signing project settings
- Task 5: Update iOS App Store metadata and review notes

Wave 2 (after Wave 1):
- Task 3: depends [1, 2]
- Task 6: depends [4]
- Task 7: depends [5]

Wave 3 (after Wave 2):
- Task 8: depends [3, 6]

Wave 4 (after Wave 3):
- Task 9: depends [7, 8]

Critical path: Task 1 -> Task 3 -> Task 8 -> Task 9

### Dependency matrix
| Task | Depends on | Blocks | Can parallelize with |
|------|------------|--------|----------------------|
| 1    | none       | 3, 8   | 2, 4, 5              |
| 2    | none       | 3, 8   | 1, 4, 5              |
| 3    | 1, 2       | 8      | 6, 7                 |
| 4    | none       | 6, 8, 9| 1, 2, 5              |
| 5    | none       | 7, 9   | 1, 2, 4              |
| 6    | 4          | 8      | 3, 7                 |
| 7    | 5          | 9      | 3, 6                 |
| 8    | 3, 6       | 9      | none                 |
| 9    | 7, 8       | final verification | none       |

## Todos
> Implementation + Test = ONE task. Never separate.
> Every task MUST have: References + Acceptance Criteria + QA Scenarios + Commit.

- [ ] 1. Stabilize the app-facing iCloud Drive service and TypeScript tests

  What to do: Adopt the current in-progress TypeScript approach as the patch baseline: keep `src/services/iCloudDrive.ts` as the public app-facing service, keep the native client pointed at the existing `ShuffleNoteCloudKit` Expo module for compatibility, and ensure `src/store/useNotesStore.ts` plus `src/navigation/AppNavigator.tsx` call `ICloudDriveService`. Expand `src/services/__tests__/iCloudDrive.test.ts` so it proves normalized note/deleted marker forwarding, unavailable-platform behavior, CloudDocuments app config, manual release metadata, and no app-source `CloudKitService` usage. Keep `src/services/cloudKit.ts` only as an unused compatibility file unless deleting it has no native build side effect.
  Must NOT do: Do not rename the native module/pod. Do not remove the existing native module registration. Do not add Jest unless this command-test approach becomes inadequate for the required assertions.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [3, 8] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `package.json:5` - scripts already include iOS/Fastlane helpers and currently need the focused `test:icloud-drive` script preserved.
  - Pattern:  `src/services/iCloudDrive.ts:70` - current factory shape allows injecting a fake native client for command tests.
  - Pattern:  `src/services/iCloudDrive.ts:198` - production service still uses the existing native module; keep this for patch compatibility.
  - Pattern:  `src/store/useNotesStore.ts:164` - existing sync loop and pending-sync behavior must remain unchanged except the service call.
  - Pattern:  `src/navigation/AppNavigator.tsx:178` - app startup/foreground listener must use iCloud Drive wording and service.
  - API/Type: `modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKit.types.ts:27` - native sync result shape the wrapper must preserve.
  - Test:     `src/services/__tests__/iCloudDrive.test.ts:40` - existing command-test style to extend.
  - External: `https://docs.expo.dev/versions/latest/config/app/` - Expo app config is the source for iOS entitlements in managed/prebuild workflows.

  Acceptance criteria (agent-executable only):
  - [ ] `npm run test:icloud-drive` exits 0 and prints PASS lines for native forwarding, unavailable iCloud Drive, app config, release notes, and no active app-source `CloudKitService` usage.
  - [ ] `npm run typecheck` exits 0.
  - [ ] `rg -n "CloudKitService|CloudKit sync failed|CloudKit subscription setup failed" src` returns no matches.
  - [ ] `git diff -- package.json src/services/iCloudDrive.ts src/services/__tests__/iCloudDrive.test.ts src/store/useNotesStore.ts src/navigation/AppNavigator.tsx` contains only iCloud Drive service/test/app-call changes.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: iCloud Drive wrapper happy path
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && npm run test:icloud-drive 2>&1 | tee .omo/ulw-loop/evidence/task-1-icloud-drive-service.log
    Expected: Command exits 0 and the log contains `PASS syncNotes writes readable iCloud Drive markdown records through native client`.
    Evidence: .omo/ulw-loop/evidence/task-1-icloud-drive-service.log

  Scenario: stale CloudKit app usage failure path
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && bash -o pipefail -c '! rg -n "CloudKitService|CloudKit sync failed|CloudKit subscription setup failed" src' 2>&1 | tee .omo/ulw-loop/evidence/task-1-no-cloudkit-app-usage.log
    Expected: Command exits 0 because app source no longer imports or logs through the old CloudKit service surface.
    Evidence: .omo/ulw-loop/evidence/task-1-no-cloudkit-app-usage.log
  ```

  Commit: YES | Message: `feat(sync): route ios app through icloud drive service` | Files: [`package.json`, `src/services/iCloudDrive.ts`, `src/services/__tests__/iCloudDrive.test.ts`, `src/store/useNotesStore.ts`, `src/navigation/AppNavigator.tsx`]

- [ ] 2. Fix iOS/macOS Markdown wire-format parity

  What to do: Update `modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift` so iOS writes the same body shape macOS writes: frontmatter, closing `---`, exactly one blank line, then body. Write safe note IDs without quotes for new files, but keep the iOS decoder tolerant of legacy quoted IDs. Strip exactly one optional leading newline after the closing delimiter when importing, so macOS-created files do not gain a blank line in iOS. Add a lightweight Swift codec harness under `scripts/test-ios-icloud-markdown-codec.swift` that compiles the iOS codec with test helper functions and verifies encode/decode parity, Korean NFC normalization expectations, quoted-ID legacy import, and body text beginning with dashes. If macOS cannot read legacy quoted iOS IDs, update only `macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift` to unquote scalar string values; do not alter macOS sync architecture.
  Must NOT do: Do not introduce a YAML parser dependency. Do not change note filenames. Do not resubmit or rebuild macOS for App Store in this patch.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [3, 8] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift:11` - current iOS encoder writes quoted IDs and no blank line before content.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift:33` - current iOS decoder takes body directly after the delimiter and needs optional blank-line stripping.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift:6` - macOS encoder writes unquoted IDs and a blank line before content.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift:38` - macOS decoder already strips one optional leading body newline.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudDriveMarkdownCodecTests.swift:4` - existing macOS malformed/plain Markdown test style.
  - API/Type: `src/types/note.ts:1` - fields that must survive frontmatter/body round-trip.

  Acceptance criteria (agent-executable only):
  - [ ] `swiftc modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift scripts/test-ios-icloud-markdown-codec.swift -o .omo/ulw-loop/build/ios-icloud-markdown-codec-test && .omo/ulw-loop/build/ios-icloud-markdown-codec-test` exits 0.
  - [ ] The harness asserts encoded Markdown contains `id: note-a\n`, contains `\n---\n\n첫 문장`, decodes legacy `id: "note-a"`, and decodes macOS-style body without adding a leading newline.
  - [ ] If `macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift` changes, `cd macos && swift test --filter CloudDriveMarkdownCodecTests` exits 0.
  - [ ] `npm run typecheck` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: iOS codec writes macOS-compatible Markdown
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/build .omo/ulw-loop/evidence && swiftc modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift scripts/test-ios-icloud-markdown-codec.swift -o .omo/ulw-loop/build/ios-icloud-markdown-codec-test && .omo/ulw-loop/build/ios-icloud-markdown-codec-test 2>&1 | tee .omo/ulw-loop/evidence/task-2-ios-codec-parity.log
    Expected: Command exits 0 and the log contains `PASS macOS compatible frontmatter/body`.
    Evidence: .omo/ulw-loop/evidence/task-2-ios-codec-parity.log

  Scenario: legacy quoted id and malformed frontmatter edge path
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && .omo/ulw-loop/build/ios-icloud-markdown-codec-test --edge-only 2>&1 | tee .omo/ulw-loop/evidence/task-2-ios-codec-edge.log
    Expected: Command exits 0 and the log contains `PASS legacy quoted id` plus `PASS malformed frontmatter rejected`.
    Evidence: .omo/ulw-loop/evidence/task-2-ios-codec-edge.log
  ```

  Commit: YES | Message: `fix(sync): match ios markdown files to macos format` | Files: [`modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift`, `scripts/test-ios-icloud-markdown-codec.swift`, `macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift`]

- [ ] 3. Match iOS sync semantics to macOS for blank notes, availability, and deleted markers

  What to do: Add an explicit `syncableNotes` filter in the iOS TypeScript path before calling native sync so blank notes are not uploaded, matching macOS `CloudSyncController.syncableSnapshots`. Keep deleted marker handling unchanged: local delete markers remove matching Markdown files and clear synced local markers. Ensure errors surfaced from iCloud unavailability use iCloud Drive wording in logs/UI. Keep the native `registerForRemoteNotifications` bridge method only as a no-op compatibility shim if the current TypeScript/native interface still needs it.
  Must NOT do: Do not add tombstones in this patch; macOS does not currently use tombstones. Do not clear local SQLite notes when iCloud Drive is unavailable. Do not change auto-save or note editing behavior.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [8] | Blocked by: [1, 2]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudSyncController.swift:153` - macOS excludes blank notes before sync.
  - Pattern:  `src/store/useNotesStore.ts:188` - iOS currently passes `get().notes` to sync; apply the filter here or inside `ICloudDriveService.syncNotes`.
  - Pattern:  `src/services/database.ts:193` - local delete creates `deleted_notes` markers.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift:64` - native store removes locally deleted Markdown files.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift:197` - native unavailable error currently says `iCloud Drive is not available`.
  - Test:     `src/services/__tests__/iCloudDrive.test.ts:40` - extend with blank-note and deleted-marker assertions.

  Acceptance criteria (agent-executable only):
  - [ ] `npm run test:icloud-drive` exits 0 and includes PASS for `syncNotes excludes blank notes before native iCloud Drive upload`.
  - [ ] `npm run test:icloud-drive` exits 0 and includes PASS for `syncNotes keeps local notes when iCloud Drive is unavailable`.
  - [ ] `rg -n "CloudKit sync failed|iCloud account not available" src modules/shufflenote-cloud-kit/ios` returns no app-facing stale error copy, except compatibility type names in `modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKit.types.ts`.
  - [ ] `npm run typecheck` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: blank notes are not uploaded
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && npm run test:icloud-drive 2>&1 | tee .omo/ulw-loop/evidence/task-3-blank-note-filter.log
    Expected: Command exits 0 and the log contains `PASS syncNotes excludes blank notes before native iCloud Drive upload`.
    Evidence: .omo/ulw-loop/evidence/task-3-blank-note-filter.log

  Scenario: unavailable iCloud Drive does not destroy local cache
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && npm run test:icloud-drive 2>&1 | tee .omo/ulw-loop/evidence/task-3-unavailable-local-cache.log
    Expected: Command exits 0 and the log contains `PASS syncNotes keeps local notes when iCloud Drive is unavailable`.
    Evidence: .omo/ulw-loop/evidence/task-3-unavailable-local-cache.log
  ```

  Commit: YES | Message: `fix(sync): align ios icloud drive merge semantics` | Files: [`src/services/iCloudDrive.ts`, `src/services/__tests__/iCloudDrive.test.ts`, `src/store/useNotesStore.ts`, `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudKitModule.swift`, `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift`]

- [ ] 4. Align iOS version, build number, entitlements, and scheme state

  What to do: Make the iOS project export exactly the patch version intended for review. Use `app.json` and `store.config.json` as the source of truth: currently both point to version `1.1.1`, while `app.json` has `ios.buildNumber` `6`. Update `ios/ShuffleNote.xcodeproj/project.pbxproj` to `MARKETING_VERSION = 1.1.1` and `CURRENT_PROJECT_VERSION = 6` for Debug and Release unless App Store Connect requires incrementing to a newer unused build. Update `ios/ShuffleNote/Info.plist` to use `$(MARKETING_VERSION)` and `$(CURRENT_PROJECT_VERSION)` instead of stale hardcoded values. Add `ios.usesIcloudStorage: true` to `app.json` so future Expo config regeneration preserves iCloud document intent. Keep `ios/ShuffleNote/ShuffleNote.entitlements` with `CloudDocuments`. Remove the stale `ShuffleNoteTests` testable from the shared scheme unless a real test target is added.
  Must NOT do: Do not run `npx expo prebuild --clean`. Do not change bundle identifier, team ID, iCloud container ID, location permission text, or EAS config.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6, 8, 9] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `app.json:5` - Expo app version currently says `1.1.1`.
  - Pattern:  `app.json:20` - iOS build number currently says `6`.
  - Pattern:  `app.json:22` - iOS entitlements include `iCloud.com.whitehander.shufflenote`.
  - Pattern:  `app.json:27` - iOS entitlements include `CloudDocuments`.
  - Pattern:  `ios/ShuffleNote/Info.plist:21` - generated Info.plist currently has stale hardcoded short version.
  - Pattern:  `ios/ShuffleNote/Info.plist:34` - generated Info.plist currently has stale hardcoded build version.
  - Pattern:  `ios/ShuffleNote.xcodeproj/project.pbxproj:347` - Xcode build setting currently has stale project build version.
  - Pattern:  `ios/ShuffleNote.xcodeproj/project.pbxproj:360` - Xcode build setting currently has stale marketing version.
  - Pattern:  `ios/ShuffleNote.xcodeproj/xcshareddata/xcschemes/ShuffleNote.xcscheme:35` - shared scheme references missing `ShuffleNoteTests`.
  - External: `https://developer.apple.com/help/app-store-connect/update-your-app/create-a-new-version/` - App Store updates require incrementing the build string before upload.

  Acceptance criteria (agent-executable only):
  - [ ] `plutil -p ios/ShuffleNote/Info.plist | rg "CFBundleShortVersionString|CFBundleVersion|SHUFFLENOTE_ICLOUD_CONTAINER_ID"` exits 0 and shows build settings or the target version values.
  - [ ] `rg -n "MARKETING_VERSION = 1.1.1|CURRENT_PROJECT_VERSION = 6|CODE_SIGN_ENTITLEMENTS = ShuffleNote/ShuffleNote.entitlements" ios/ShuffleNote.xcodeproj/project.pbxproj` exits 0.
  - [ ] `plutil -p ios/ShuffleNote/ShuffleNote.entitlements | rg "CloudDocuments|iCloud.com.whitehander.shufflenote"` exits 0.
  - [ ] `rg -n "ShuffleNoteTests" ios/ShuffleNote.xcodeproj/xcshareddata/xcschemes/ShuffleNote.xcscheme` returns no matches unless a real `ShuffleNoteTests` target also exists in `project.pbxproj`.
  - [ ] `npm run typecheck` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: iOS project exports patch version and iCloud document entitlements
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && { rg -n "MARKETING_VERSION = 1.1.1|CURRENT_PROJECT_VERSION = 6|CODE_SIGN_ENTITLEMENTS = ShuffleNote/ShuffleNote.entitlements" ios/ShuffleNote.xcodeproj/project.pbxproj; plutil -p ios/ShuffleNote/ShuffleNote.entitlements; plutil -p ios/ShuffleNote/Info.plist; } 2>&1 | tee .omo/ulw-loop/evidence/task-4-ios-version-entitlements.log
    Expected: Command exits 0 and the log contains `CloudDocuments`, `iCloud.com.whitehander.shufflenote`, `MARKETING_VERSION = 1.1.1`, and `CURRENT_PROJECT_VERSION = 6`.
    Evidence: .omo/ulw-loop/evidence/task-4-ios-version-entitlements.log

  Scenario: stale missing test target is gone
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && bash -o pipefail -c '! rg -n "ShuffleNoteTests" ios/ShuffleNote.xcodeproj/xcshareddata/xcschemes/ShuffleNote.xcscheme' 2>&1 | tee .omo/ulw-loop/evidence/task-4-no-stale-test-target.log
    Expected: Command exits 0 because the shared scheme no longer references a nonexistent test bundle.
    Evidence: .omo/ulw-loop/evidence/task-4-no-stale-test-target.log
  ```

  Commit: YES | Message: `chore(ios): align patch build settings` | Files: [`app.json`, `ios/ShuffleNote/Info.plist`, `ios/ShuffleNote/ShuffleNote.entitlements`, `ios/ShuffleNote.xcodeproj/project.pbxproj`, `ios/ShuffleNote.xcodeproj/xcshareddata/xcschemes/ShuffleNote.xcscheme`, `store.config.json`]

- [ ] 5. Update iOS App Store metadata and review notes for the patch

  What to do: Update release metadata so the iOS review submission describes the iCloud Drive Markdown change accurately. In `store.config.json`, keep `apple.release.automaticRelease` false, keep version aligned with Task 4, and update review notes to include an iOS test path, no-login requirement, local-device storage, optional iCloud Drive sync, and Markdown/frontmatter storage. Update `docs/app-store/review-notes-ko.md` and either update the existing release note file or add `docs/app-store/release-notes-1.1.1.md` so the local docs match `store.config.json`. If `docs/app-store/README.md` is already dirty from macOS screenshot work, edit only the version/build/status lines needed for iOS `1.1.1 (6)` and do not touch screenshot assets.
  Must NOT do: Do not change screenshots in this task. Do not set automatic release true. Do not create or alter macOS review submission metadata.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [7, 9] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `store.config.json:4` - App Store version source used by Fastlane.
  - Pattern:  `store.config.json:7` - manual release setting must remain false.
  - Pattern:  `store.config.json:28` - English release notes already mention iCloud Drive and Markdown.
  - Pattern:  `store.config.json:50` - Korean release notes already mention iCloud Drive and Markdown.
  - Pattern:  `store.config.json:108` - review information currently needs iOS-specific review steps.
  - Pattern:  `fastlane/Fastfile:454` - Fastlane reads metadata/review information from `store.config.json`.
  - Pattern:  `fastlane/Deliverfile:5` - delivery default is manual release.
  - Test:     `package.json:20` - `fastlane:doctor` validates local Fastlane configuration without contacting App Store Connect.
  - External: `https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app` - Apple requires metadata and a selected build before review submission.

  Acceptance criteria (agent-executable only):
  - [ ] `node -e "const c=require('./store.config.json'); if(c.apple.release.automaticRelease!==false) throw new Error('automaticRelease must stay false'); for (const l of ['ko','en-US']) { const n=c.apple.info[l].releaseNotes; if(!n.includes('iCloud Drive') || !n.includes('Markdown')) throw new Error(l+' release notes missing sync wording'); } if(!c.apple.review.notes.includes('iOS')) throw new Error('review notes need iOS path');"` exits 0.
  - [ ] `npm run fastlane:doctor` exits 0.
  - [ ] `git diff -- store.config.json docs/app-store/review-notes-ko.md docs/app-store/release-notes-1.1.1.md docs/app-store/README.md` contains no screenshot binary changes.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: metadata says iCloud Drive Markdown and remains manual release
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && node -e "const c=require('./store.config.json'); if(c.apple.release.automaticRelease!==false) throw new Error('automaticRelease must stay false'); for (const l of ['ko','en-US']) { const n=c.apple.info[l].releaseNotes; if(!n.includes('iCloud Drive') || !n.includes('Markdown')) throw new Error(l+' release notes missing sync wording'); } if(!c.apple.review.notes.includes('iOS')) throw new Error('review notes need iOS path'); console.log('PASS metadata iCloud Drive Markdown manual release');" 2>&1 | tee .omo/ulw-loop/evidence/task-5-metadata-release-notes.log
    Expected: Command exits 0 and prints `PASS metadata iCloud Drive Markdown manual release`.
    Evidence: .omo/ulw-loop/evidence/task-5-metadata-release-notes.log

  Scenario: Fastlane local metadata config is valid
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && npm run fastlane:doctor 2>&1 | tee .omo/ulw-loop/evidence/task-5-fastlane-doctor.log
    Expected: Command exits 0 and prints app identifier `com.whitehander.shufflenote` plus app version `1.1.1`.
    Evidence: .omo/ulw-loop/evidence/task-5-fastlane-doctor.log
  ```

  Commit: YES | Message: `docs(release): describe ios icloud drive patch` | Files: [`store.config.json`, `docs/app-store/review-notes-ko.md`, `docs/app-store/release-notes-1.1.1.md`, `docs/app-store/README.md`]

- [ ] 6. Prove the iOS Simulator build, launch, and packaged entitlements

  What to do: Build the app for an available iOS Simulator using local Xcode, install it, launch it with Metro for Debug, capture a screenshot, and inspect the built `.app` Info.plist/entitlements. Prefer an available `iPhone 17 Pro`; if absent, use the first available iPhone simulator and record the actual UDID/name in evidence. Use `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`; do not change global `xcode-select`.
  Must NOT do: Do not use Expo Go as proof. Do not use EAS. Do not skip launch/screenshot just because generic simulator build passes.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [8] | Blocked by: [4]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `AGENTS.md:9` - EAS is forbidden and local builds are required.
  - Pattern:  `AGENTS.md:12` - use full Xcode via `DEVELOPER_DIR` without changing global selection.
  - Pattern:  `ios/ShuffleNote.xcworkspace/contents.xcworkspacedata:1` - workspace exists and includes app project plus Pods.
  - Pattern:  `ios/ShuffleNote.xcodeproj/xcshareddata/xcschemes/ShuffleNote.xcscheme:5` - scheme name is `ShuffleNote`.
  - Pattern:  `.omo/ulw-loop/evidence/G001-ios-xcodebuild.txt:1` - prior simulator build command shape that reached the target graph.
  - External: `https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds` - Apple upload flow requires valid build/version metadata; simulator build is pre-upload QA, not upload proof.

  Acceptance criteria (agent-executable only):
  - [ ] Simulator Debug build exits 0 with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Debug -destination "id=$UDID" -derivedDataPath .omo/ulw-loop/build/ios-sim-derived build`.
  - [ ] Built app exists at `.omo/ulw-loop/build/ios-sim-derived/Build/Products/Debug-iphonesimulator/ShuffleNote.app`.
  - [ ] `plutil -p "$APP/Info.plist"` evidence contains `SHUFFLENOTE_ICLOUD_CONTAINER_ID` and version/build values.
  - [ ] Simulator launch exits 0 and screenshot exists at `.omo/ulw-loop/evidence/task-6-ios-simulator-launch.png`.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: simulator build and launch happy path
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/build .omo/ulw-loop/evidence && UDID=$(xcrun simctl list devices available | awk -F '[()]' '/iPhone 17 Pro/ && /(Shutdown|Booted)/ {print $2; exit} END {if (!found && NR==0) exit 1}') && xcrun simctl boot "$UDID" || true; (npx expo start --localhost --clear > .omo/ulw-loop/evidence/task-6-metro.log 2>&1 & echo $! > .omo/ulw-loop/build/task-6-metro.pid); DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Debug -destination "id=$UDID" -derivedDataPath .omo/ulw-loop/build/ios-sim-derived build 2>&1 | tee .omo/ulw-loop/evidence/task-6-ios-simulator-build.log; APP=.omo/ulw-loop/build/ios-sim-derived/Build/Products/Debug-iphonesimulator/ShuffleNote.app; xcrun simctl install "$UDID" "$APP"; xcrun simctl launch "$UDID" com.whitehander.shufflenote 2>&1 | tee .omo/ulw-loop/evidence/task-6-ios-simulator-launch.log; xcrun simctl io "$UDID" screenshot .omo/ulw-loop/evidence/task-6-ios-simulator-launch.png; kill "$(cat .omo/ulw-loop/build/task-6-metro.pid)" || true
    Expected: Build, install, launch, and screenshot commands exit 0; screenshot file is non-empty.
    Evidence: .omo/ulw-loop/evidence/task-6-ios-simulator-build.log

  Scenario: built app exposes iCloud Drive config
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && APP=.omo/ulw-loop/build/ios-sim-derived/Build/Products/Debug-iphonesimulator/ShuffleNote.app; { plutil -p "$APP/Info.plist"; codesign -d --entitlements :- "$APP" || true; } 2>&1 | tee .omo/ulw-loop/evidence/task-6-ios-simulator-entitlements.log
    Expected: Log contains `SHUFFLENOTE_ICLOUD_CONTAINER_ID`, `iCloud.com.whitehander.shufflenote`, and `CloudDocuments` if simulator signing emitted entitlements; if `codesign` omits entitlements for simulator, Info.plist values must still be present.
    Evidence: .omo/ulw-loop/evidence/task-6-ios-simulator-entitlements.log
  ```

  Commit: NO | Message: `test(ios): capture simulator build evidence` | Files: []

- [ ] 7. Run Fastlane and metadata preflight before any binary upload

  What to do: Validate local Fastlane configuration, metadata, screenshots presence, App Store Connect authentication, app record, pricing, and privacy detail endpoints before uploading a binary. Use existing lanes and the configured App Store Connect API key path if present. This task may contact App Store Connect for preflight but must not upload an IPA and must not submit review.
  Must NOT do: Do not upload a binary. Do not submit review. Do not create new screenshots or touch screenshot assets.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [9] | Blocked by: [5]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `fastlane/Fastfile:176` - Fastlane requires API key path, key file, or Apple ID auth.
  - Pattern:  `fastlane/Fastfile:570` - `doctor` checks release configuration without App Store Connect.
  - Pattern:  `fastlane/Fastfile:582` - `metadata` uploads metadata/screenshots only.
  - Pattern:  `fastlane/Fastfile:598` - `universal_record` verifies shared iOS/macOS app record.
  - Pattern:  `fastlane/Fastfile:606` - `pricing` ensures free pricing.
  - Pattern:  `docs/app-store/README.md:125` - existing documented Fastlane command sequence.
  - External: `https://docs.fastlane.tools/app-store-connect-api/` - API key authentication is the preferred Fastlane App Store Connect flow.

  Acceptance criteria (agent-executable only):
  - [ ] `npm run fastlane:doctor` exits 0.
  - [ ] `SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} npm run fastlane:universal-record` exits 0 or blocks with a concrete auth/permission error captured in evidence.
  - [ ] `SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} npm run fastlane:metadata` exits 0.
  - [ ] `SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} npm run fastlane:pricing` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: local Fastlane doctor passes
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && npm run fastlane:doctor 2>&1 | tee .omo/ulw-loop/evidence/task-7-fastlane-doctor.log
    Expected: Command exits 0 and reports app version `1.1.1` plus identifier `com.whitehander.shufflenote`.
    Evidence: .omo/ulw-loop/evidence/task-7-fastlane-doctor.log

  Scenario: App Store Connect metadata preflight passes
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} npm run fastlane:universal-record 2>&1 | tee .omo/ulw-loop/evidence/task-7-fastlane-universal-record.log && SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} npm run fastlane:metadata 2>&1 | tee .omo/ulw-loop/evidence/task-7-fastlane-metadata.log && SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} npm run fastlane:pricing 2>&1 | tee .omo/ulw-loop/evidence/task-7-fastlane-pricing.log
    Expected: All commands exit 0; metadata upload does not include a binary; pricing remains free.
    Evidence: .omo/ulw-loop/evidence/task-7-fastlane-metadata.log
  ```

  Commit: NO | Message: `chore(release): verify app store metadata preflight` | Files: []

- [ ] 8. Run iOS Simulator iCloud Drive sync smoke

  What to do: Add `scripts/qa-ios-icloud-drive-smoke.sh` to make simulator runtime QA repeatable. The script must use an installed simulator app from Task 6, launch once to bootstrap SQLite, find the app data container, seed one note with id `ios-smoke-note` and `iCloudSyncEnabled = 1`, relaunch, wait for sync, then search the simulator data tree for `Mobile Documents/**/Documents/Notes/ios-smoke-note.md`. If the simulator has no usable iCloud account/container, the script must fail with `BLOCKED: iCloud Drive unavailable in simulator` and must not allow Task 9. Capture the generated Markdown file content when it exists.
  Must NOT do: Do not mark this task passed on simulator build alone. Do not delete the simulator's unrelated user data. Do not submit review if this task blocks.

  Parallelization: Can parallel: NO | Wave 3 | Blocks: [9] | Blocked by: [3, 6]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/services/database.ts:35` - app bootstraps SQLite tables synchronously.
  - Pattern:  `src/services/database.ts:50` - preferences table contains `iCloudSyncEnabled`.
  - Pattern:  `src/services/database.ts:130` - note insert columns and values.
  - Pattern:  `src/store/useNotesStore.ts:91` - app triggers sync on hydrate when iCloud sync is enabled.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift:19` - native notes directory is `Documents/Notes`.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift:185` - filename for safe id `ios-smoke-note` is `ios-smoke-note.md`.
  - External: `https://developer.apple.com/documentation/foundation/filemanager/url%28forubiquitycontaineridentifier%3A%29` - iCloud ubiquity URL availability depends on container entitlements and account state.

  Acceptance criteria (agent-executable only):
  - [ ] `bash scripts/qa-ios-icloud-drive-smoke.sh` exits 0 and writes `.omo/ulw-loop/evidence/task-8-ios-icloud-drive-smoke.md`.
  - [ ] `.omo/ulw-loop/evidence/task-8-ios-icloud-drive-smoke.md` contains `id: ios-smoke-note`, `createdAt:`, `updatedAt:`, and the seeded body text without an extra leading blank line.
  - [ ] `.omo/ulw-loop/evidence/task-8-ios-icloud-drive-smoke.log` does not contain `BLOCKED: iCloud Drive unavailable in simulator`.
  - [ ] `npm run test:icloud-drive` and `npm run typecheck` still exit 0 after the smoke script changes.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: simulator writes a Markdown note into iCloud Drive
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && bash scripts/qa-ios-icloud-drive-smoke.sh 2>&1 | tee .omo/ulw-loop/evidence/task-8-ios-icloud-drive-smoke.log
    Expected: Command exits 0, finds `ios-smoke-note.md` under simulator `Mobile Documents`, and copies the Markdown file to `.omo/ulw-loop/evidence/task-8-ios-icloud-drive-smoke.md`.
    Evidence: .omo/ulw-loop/evidence/task-8-ios-icloud-drive-smoke.log

  Scenario: simulator unavailable path blocks submission
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && bash -c 'if rg -n "BLOCKED: iCloud Drive unavailable in simulator" .omo/ulw-loop/evidence/task-8-ios-icloud-drive-smoke.log; then exit 1; fi' 2>&1 | tee .omo/ulw-loop/evidence/task-8-no-icloud-blocker.log
    Expected: Command exits 0. If it exits 1, stop before Task 9 and surface the simulator iCloud account/container blocker.
    Evidence: .omo/ulw-loop/evidence/task-8-no-icloud-blocker.log
  ```

  Commit: YES | Message: `test(ios): add simulator icloud drive smoke check` | Files: [`scripts/qa-ios-icloud-drive-smoke.sh`]

- [ ] 9. Archive, export, upload, and submit the iOS patch review

  What to do: After Tasks 1-8 pass and the final implementation commits are clean, archive the iOS app locally with Xcode, export a signed App Store Connect IPA, upload it with Fastlane, wait until the build is processed/available if needed, then submit the selected build for review using the existing `ios submit_review` lane. Use manual release. Capture every transcript. If App Store Connect rejects build number `6` as already used, increment `app.json`, `store.config.json`, iOS project build settings, and docs consistently, rerun Tasks 4-8, then archive/upload the new build.
  Must NOT do: Do not use EAS. Do not push. Do not submit if simulator smoke failed or if Fastlane metadata/preflight failed. Do not enable automatic release.

  Parallelization: Can parallel: NO | Wave 4 | Blocks: [final verification] | Blocked by: [7, 8]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `AGENTS.md:9` - local builds only; EAS is forbidden.
  - Pattern:  `fastlane/Fastfile:619` - `ios upload` uploads a local IPA without submitting review.
  - Pattern:  `fastlane/Fastfile:628` - `ios submit_review` submits an uploaded build or IPA for App Review.
  - Pattern:  `fastlane/Fastfile:641` - `SN_BUILD_NUMBER` or lane `build_number:` selects an already uploaded build.
  - Pattern:  `fastlane/Deliverfile:5` - automatic release is false.
  - Pattern:  `docs/app-store/README.md:137` - documented upload and submit commands.
  - External: `https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds` - uploaded builds must process before they appear in App Store Connect.
  - External: `https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app` - App Store Connect requires selecting the build, adding for review, then submitting.
  - External: `https://docs.fastlane.tools/actions/upload_to_app_store/` - Fastlane `deliver` supports IPA upload and `submit_for_review`.

  Acceptance criteria (agent-executable only):
  - [ ] `npm run typecheck`, `npm run test:icloud-drive`, `bash scripts/qa-ios-icloud-drive-smoke.sh`, and `npm run fastlane:doctor` all exit 0 immediately before archive.
  - [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'generic/platform=iOS' -archivePath build/ios/ShuffleNote-1.1.1-6.xcarchive archive` exits 0, or uses the incremented version/build path if Task 9 had to bump.
  - [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -exportArchive -archivePath build/ios/ShuffleNote-1.1.1-6.xcarchive -exportPath build/ios/export -exportOptionsPlist ios/exportOptions.appstore.plist -allowProvisioningUpdates` exits 0 and creates `build/ios/export/ShuffleNote.ipa`.
  - [ ] `SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} SN_IPA_PATH=build/ios/export/ShuffleNote.ipa npm run fastlane:upload` exits 0.
  - [ ] `SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} SN_BUILD_NUMBER=6 npm run fastlane:submit-review` exits 0, using the incremented build number if necessary.
  - [ ] Final transcript indicates the app was submitted for review, and release remains manual.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: local archive and IPA export
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence build/ios && npm run typecheck && npm run test:icloud-drive && bash scripts/qa-ios-icloud-drive-smoke.sh && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'generic/platform=iOS' -archivePath build/ios/ShuffleNote-1.1.1-6.xcarchive archive 2>&1 | tee .omo/ulw-loop/evidence/task-9-ios-archive.log && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -exportArchive -archivePath build/ios/ShuffleNote-1.1.1-6.xcarchive -exportPath build/ios/export -exportOptionsPlist ios/exportOptions.appstore.plist -allowProvisioningUpdates 2>&1 | tee .omo/ulw-loop/evidence/task-9-ios-export.log && test -f build/ios/export/ShuffleNote.ipa
    Expected: Commands exit 0 and `build/ios/export/ShuffleNote.ipa` exists.
    Evidence: .omo/ulw-loop/evidence/task-9-ios-export.log

  Scenario: upload and submit patch review
    Tool:     bash
    Steps:    mkdir -p .omo/ulw-loop/evidence && SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} SN_IPA_PATH=build/ios/export/ShuffleNote.ipa npm run fastlane:upload 2>&1 | tee .omo/ulw-loop/evidence/task-9-fastlane-upload.log && SN_APP_STORE_CONNECT_API_KEY_PATH=${SN_APP_STORE_CONNECT_API_KEY_PATH:-$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json} SN_BUILD_NUMBER=6 npm run fastlane:submit-review 2>&1 | tee .omo/ulw-loop/evidence/task-9-fastlane-submit-review.log
    Expected: Both commands exit 0; submit transcript indicates the selected iOS build was submitted for App Review and no automatic release was enabled.
    Evidence: .omo/ulw-loop/evidence/task-9-fastlane-submit-review.log
  ```

  Commit: NO | Message: `release(ios): submit icloud drive patch review` | Files: []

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
- Reference the plan file path in the final commit footer: `Plan: .omo/plans/ios-icloud-drive-markdown-sync.md`.

## Success criteria
- All Must-Have shipped; all QA scenarios pass with captured evidence; F1-F4 approved; commit history clean.
