# ShuffleNote App Store iCloud Sync Verification

## TL;DR
> Summary:      Verify that App Store-bound iOS and macOS ShuffleNote builds use the same iCloud Drive Markdown contract, prove the macOS installed app database converges to the real iCloud Drive notes, keep the two known regressions locked, and upload/submit corrected App Store builds only when the shipped artifacts differ.
> Deliverables:
> - C001 evidence that the real installed macOS app SQLite DB equals the iCloud Drive `Documents/Notes/*.md` content.
> - C002 RED/GREEN regression evidence for decimal millisecond timestamps and blank-local/nonblank-remote overwrite.
> - C003 release/App Store entitlement, version/build, upload/submission evidence, or a credential blocker.
> Effort:       Large
> Risk:         High - real iCloud Drive, App Store Connect, code signing, physical iPhone, and dirty worktree state are all involved.

## Scope
### Must have
- Preserve existing user/worktree changes and record dirty state before touching anything. Current exploration found modified macOS sync files and tests plus untracked `.omo` artifacts.
- Verify iOS and macOS both target bundle ID `com.whitehander.shufflenote` and iCloud container `iCloud.com.whitehander.shufflenote`.
- Resolve any App Store-bound build/version drift before packaging. Based on exploration, `app.json` currently says iOS build number `7`, while the generated iOS native project and `Info.plist` show build `8`.
- Keep App Store release mode manual. `store.config.json` sets `apple.release.automaticRelease` to `false`; do not change that unless the user explicitly requests live release.
- Use local Apple tooling only. Do not use EAS Build, EAS Submit, or EAS credentials.
- Build, sign, and inspect macOS app-store-mode bundle/package with iCloud Drive entitlements and Production-compatible provisioning.
- Build, export, and inspect iOS App Store archive/IPA entitlements with `iCloudContainerEnvironment` set to `Production`.
- Install/launch a local iOS Release build on the known physical phone when device and signing state allow it: `Mark‘s iPhone 16`, UDID `00008140-000979AE3082201C`.
- Prove C001 by launching the real macOS app bundle and comparing `~/Library/Application Support/ShuffleNoteMac/shufflenote.db` against real iCloud Drive Markdown files under the ShuffleNote container.
- If App Store Connect already has builds that do not include the verified commit/artifacts, upload corrected iOS/macOS artifacts and submit them for review; otherwise capture a credential/external-state blocker.
- Commit all executor changes atomically, excluding unrelated pre-existing user changes.

### Must NOT have (guardrails, anti-slop, scope boundaries)
- Do not revert, reset, delete, or overwrite existing user changes.
- Do not run `git reset --hard`, `git checkout --`, destructive cleanup, broad `rm -rf`, or app/data deletion outside controlled backups and `ulw-*` fixtures.
- Do not delete user iCloud Drive notes. Only create/remove fixture notes whose IDs start with `ulw-`.
- Do not change App Store release to automatic/live release.
- Do not use EAS, cloud build services, or credential storage changes.
- Do not submit if the only blocker is missing credentials; record the blocker instead.
- Do not mark done from green tests alone. C001 must be a real app + real iCloud Drive + real DB comparison.
- Do not include unrelated refactors, UI redesign, copy changes, screenshot regeneration, or metadata edits unless a release lane requires them.

## Verification strategy
> Zero human intervention - all verification is agent-executed.
- Test decision: TDD + Swift XCTest for macOS sync regressions, TypeScript/iOS native contract checks, and real-surface macOS/iCloud DB QA.
- QA policy: every task has agent-executed scenarios.
- Evidence: `.omo/evidence/task-<N>-shufflenote-appstore-icloud-sync.<ext>`

## Execution strategy
### Parallel execution waves
> Target 5-8 tasks per wave. <3 per wave (except final) = under-splitting.
> Extract shared dependencies as Wave-1 tasks to maximize parallelism.

Wave 1 (no dependencies):
- Task 1: Capture baseline state, backups, and evidence harness.
- Task 2: Align release version/build and iCloud entitlement configuration.
- Task 3: Lock C002 macOS regression tests and fix if RED.
- Task 4: Verify iOS native Markdown/iCloud Drive contract and fix if mismatched.
- Task 5: Probe App Store Connect credential/status path without upload.

Wave 2 (after Wave 1):
- Task 6: Build/package macOS App Store artifact and verify signed entitlements; depends [1, 2, 3, 5].
- Task 7: Build/export/install iOS Release/App Store artifacts and verify entitlements; depends [1, 2, 4, 5].
- Task 8: Prove C001 macOS installed app DB equals iCloud Drive notes; depends [1, 3, 4, 6].
- Task 9: Prove real regression edge through installed macOS app using iOS-shaped Markdown and blank-local DB row; depends [1, 3, 6, 8].

Wave 3 (after Wave 2):
- Task 10: Compare verified local artifacts with App Store Connect uploaded builds/review state; depends [5, 6, 7, 8, 9].
- Task 11: Upload/submit corrected iOS and macOS builds, or record credential/external-state blocker; depends [10].
- Task 12: Cleanup fixtures, reconcile evidence, and commit; depends [8, 9, 10, 11].

Critical path: Task 1 -> Task 3 -> Task 6 -> Task 8 -> Task 10 -> Task 11 -> Task 12

### Dependency matrix
| Task | Depends on | Blocks | Can parallelize with |
|------|------------|--------|----------------------|
| 1    | none       | 6, 7, 8, 9, 12 | 2, 3, 4, 5 |
| 2    | none       | 6, 7, 10 | 1, 3, 4, 5 |
| 3    | none       | 6, 8, 9 | 1, 2, 4, 5 |
| 4    | none       | 7, 8 | 1, 2, 3, 5 |
| 5    | none       | 6, 7, 10, 11 | 1, 2, 3, 4 |
| 6    | 1, 2, 3, 5 | 8, 9, 10 | 7 |
| 7    | 1, 2, 4, 5 | 10 | 6, 8 |
| 8    | 1, 3, 4, 6 | 9, 10 | 7 |
| 9    | 1, 3, 6, 8 | 10 | none |
| 10   | 5, 6, 7, 8, 9 | 11, 12 | none |
| 11   | 10 | 12 | none |
| 12   | 8, 9, 10, 11 | Final verification | none |

## Todos
> Implementation + Test = ONE task. Never separate.
> Every task MUST have: References + Acceptance Criteria + QA Scenarios + Commit.

- [ ] 1. Capture baseline state, backups, and evidence harness

  What to do: Create `.omo/evidence/` and `.omo/tmp/` if absent. Record date, git status, relevant tool versions, iCloud notes directory state, current macOS DB state, connected iPhone list, and credential presence without printing secret values. Back up the macOS DB and current iCloud note files into `.omo/evidence/task-1-baseline-backup/`. Record pre-existing dirty paths separately so later commits exclude unrelated user changes.
  Must NOT do: Do not delete, reset, rewrite, or normalize the working tree. Do not print API key contents. Do not delete iCloud Drive notes.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6, 7, 8, 9, 12] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `AGENTS.md:9` - local-only Apple tooling and no EAS policy.
  - Pattern:  `AGENTS.md:16` - known iPhone connection/build/install/launch commands.
  - Pattern:  `AGENTS.md:34` - Korean reporting and commit requirement.
  - Pattern:  `package.json:5` - available local scripts and test commands.
  - API/Type: `macos/Sources/ShuffleNoteMac/NoteStore.swift:413` - default macOS DB path under Application Support.
  - API/Type: `macos/Sources/ShuffleNoteMac/CloudDriveNoteSyncService.swift:12` - macOS resolves the ubiquity container and `Documents/Notes` path.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudDriveNoteSyncServiceTests.swift:69` - existing temp-directory cleanup pattern.
  - External: `https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.icloud-container-identifiers` - iCloud container entitlement contract.

  Acceptance criteria (agent-executable only):
  - [ ] Run:
    ```bash
    mkdir -p .omo/evidence/task-1-baseline-backup .omo/tmp
    {
      date -u
      printf '\n## git status\n'
      git status --short
      printf '\n## versions\n'
      node --version || true
      npm --version || true
      swift --version || true
      DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -version || true
      bundle exec fastlane --version || true
      printf '\n## iCloud notes dir\n'
      ICLOUD_NOTES_DIR="$HOME/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes"
      test -d "$ICLOUD_NOTES_DIR" && find "$ICLOUD_NOTES_DIR" -maxdepth 1 -type f -name '*.md' -print | sort || printf 'MISSING:%s\n' "$ICLOUD_NOTES_DIR"
      printf '\n## macOS DB\n'
      DB="$HOME/Library/Application Support/ShuffleNoteMac/shufflenote.db"
      test -f "$DB" && /usr/bin/sqlite3 "$DB" 'select count(*) as notes from notes;' || printf 'MISSING:%s\n' "$DB"
      printf '\n## device list\n'
      DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl list devices || true
      printf '\n## credential presence\n'
      test -n "${SN_APP_STORE_CONNECT_API_KEY_PATH:-}" && test -f "${SN_APP_STORE_CONNECT_API_KEY_PATH:-}" && echo 'ASC_JSON=present' || echo 'ASC_JSON=missing'
      test -n "${SN_APP_STORE_CONNECT_KEY_FILEPATH:-}" && test -f "${SN_APP_STORE_CONNECT_KEY_FILEPATH:-}" && echo 'ASC_P8=present' || echo 'ASC_P8=missing'
    } | tee .omo/evidence/task-1-shufflenote-appstore-icloud-sync.txt
    DB="$HOME/Library/Application Support/ShuffleNoteMac/shufflenote.db"
    test ! -f "$DB" || cp "$DB" .omo/evidence/task-1-baseline-backup/shufflenote.db
    ICLOUD_NOTES_DIR="$HOME/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes"
    test ! -d "$ICLOUD_NOTES_DIR" || rsync -a "$ICLOUD_NOTES_DIR"/ .omo/evidence/task-1-baseline-backup/Notes/
    test -s .omo/evidence/task-1-shufflenote-appstore-icloud-sync.txt
    ```
  - [ ] `.omo/evidence/task-1-shufflenote-appstore-icloud-sync.txt` contains `git status`, tool versions, DB state or explicit `MISSING`, and credential presence without secrets.

  QA scenarios (MANDATORY - task incomplete without these):
  > Name the exact tool AND its exact invocation - not "verify it works". Browser use: use Chrome to drive the page; if Chrome is not available, download and use agent-browser (https://github.com/vercel-labs/agent-browser). Computer use: OS-level GUI automation for a non-browser desktop app.
  ```
  Scenario: baseline evidence captured
    Tool:     bash
    Steps:    bash -lc 'test -s .omo/evidence/task-1-shufflenote-appstore-icloud-sync.txt && grep -q "## git status" .omo/evidence/task-1-shufflenote-appstore-icloud-sync.txt && grep -q "## credential presence" .omo/evidence/task-1-shufflenote-appstore-icloud-sync.txt'
    Expected: exit 0; evidence file has git, DB/iCloud, device, and credential sections.
    Evidence: .omo/evidence/task-1-shufflenote-appstore-icloud-sync.txt

  Scenario: missing iCloud directory is explicit blocker, not silent pass
    Tool:     bash
    Steps:    bash -lc 'grep -Eq "MISSING:.*/iCloud~com~whitehander~shufflenote/Documents/Notes|/iCloud~com~whitehander~shufflenote/Documents/Notes" .omo/evidence/task-1-shufflenote-appstore-icloud-sync.txt'
    Expected: exit 0; file either lists real .md files or records the exact missing iCloud path.
    Evidence: .omo/evidence/task-1-shufflenote-appstore-icloud-sync-error.txt
  ```

  Commit: NO | Message: `chore(evidence): capture release sync baseline` | Files: [.omo/evidence/*]

- [ ] 2. Align release version/build and iCloud entitlement configuration

  What to do: Treat `store.config.json`/App Store Connect version and local native projects as release-bound configuration. Write or run a deterministic config audit that compares `app.json`, `store.config.json`, `ios/ShuffleNote.xcodeproj/project.pbxproj`, `ios/ShuffleNote/Info.plist`, `ios/exportOptions.appstore.plist`, `build/ios/exportOptions.plist`, iOS entitlements, macOS entitlements, and macOS Info.plist template. If versions/build numbers differ from the intended App Store-bound build, update the minimal authoritative files so all release artifacts use one version/build. Preserve manual release.
  Must NOT do: Do not change bundle ID, team ID, iCloud container, manual release policy, EAS config, or marketing metadata beyond required version/build correction.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6, 7, 10] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `app.json:5` - Expo version `1.1.2`.
  - Pattern:  `app.json:19` - iOS bundle settings, iCloud storage, CloudDocuments entitlement, and container.
  - Pattern:  `app.json:21` - currently declares iOS build number `7`.
  - Pattern:  `ios/ShuffleNote.xcodeproj/project.pbxproj:344` - generated iOS project uses entitlements and currently has `CURRENT_PROJECT_VERSION = 8` in Debug.
  - Pattern:  `ios/ShuffleNote.xcodeproj/project.pbxproj:383` - Release config uses entitlements and currently has `CURRENT_PROJECT_VERSION = 8`.
  - Pattern:  `ios/ShuffleNote/Info.plist:21` - iOS `CFBundleShortVersionString` and `CFBundleVersion`.
  - Pattern:  `ios/ShuffleNote/Info.plist:57` - iOS public iCloud Drive container.
  - Pattern:  `ios/exportOptions.appstore.plist:7` - App Store export uses `iCloudContainerEnvironment` = `Production`.
  - Pattern:  `build/ios/exportOptions.plist:7` - duplicate export plist also uses Production.
  - Pattern:  `ios/ShuffleNote/ShuffleNote.entitlements:5` - iOS iCloud container and CloudDocuments entitlement.
  - Pattern:  `macos/ShuffleNoteMac.AppStore.entitlements:5` - macOS App Store app/team identifiers, iCloud container, and CloudDocuments.
  - Pattern:  `macos/Resources/Info.plist.template:7` - macOS bundle ID/version placeholders and iCloud container placeholders.
  - Pattern:  `store.config.json:7` - manual release remains `automaticRelease: false`.
  - API/Type: `macos/scripts/build-app.sh:21` - macOS bundle version is derived from `app.json` by default.
  - Test:     `src/services/__tests__/iCloudDrive.test.ts:131` - existing config test asserts iOS iCloud setup and manual release.
  - External: `https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.icloud-container-environment` - iCloud environment entitlement differentiates development/production.

  Acceptance criteria (agent-executable only):
  - [ ] Run a config audit after any edits:
    ```bash
    /usr/bin/python3 - <<'PY' | tee .omo/evidence/task-2-shufflenote-appstore-icloud-sync.txt
    import json, pathlib, plistlib, re, sys
    root = pathlib.Path('.')
    app = json.loads((root/'app.json').read_text())
    store = json.loads((root/'store.config.json').read_text())
    info = plistlib.loads((root/'ios/ShuffleNote/Info.plist').read_bytes())
    export = plistlib.loads((root/'ios/exportOptions.appstore.plist').read_bytes())
    export_dup = plistlib.loads((root/'build/ios/exportOptions.plist').read_bytes())
    ent = plistlib.loads((root/'ios/ShuffleNote/ShuffleNote.entitlements').read_bytes())
    mac_ent = plistlib.loads((root/'macos/ShuffleNoteMac.AppStore.entitlements').read_bytes())
    pbx = (root/'ios/ShuffleNote.xcodeproj/project.pbxproj').read_text()
    pbx_versions = sorted(set(re.findall(r'CURRENT_PROJECT_VERSION = ([^;]+);', pbx)))
    expected_version = store['apple']['version']
    expected_build = app['expo']['ios']['buildNumber']
    checks = {
      'app_version_matches_store': app['expo']['version'] == expected_version,
      'ios_info_version_matches': info['CFBundleShortVersionString'] == expected_version,
      'ios_info_build_matches_app_json': info['CFBundleVersion'] == expected_build,
      'pbx_build_matches_app_json': pbx_versions == [expected_build],
      'ios_bundle': app['expo']['ios']['bundleIdentifier'] == 'com.whitehander.shufflenote',
      'ios_export_production': export['iCloudContainerEnvironment'] == 'Production' and export_dup['iCloudContainerEnvironment'] == 'Production',
      'ios_icloud_container': 'iCloud.com.whitehander.shufflenote' in ent['com.apple.developer.icloud-container-identifiers'],
      'ios_clouddocuments': 'CloudDocuments' in ent['com.apple.developer.icloud-services'],
      'mac_icloud_container': 'iCloud.com.whitehander.shufflenote' in mac_ent['com.apple.developer.icloud-container-identifiers'],
      'mac_clouddocuments': 'CloudDocuments' in mac_ent['com.apple.developer.icloud-services'],
      'manual_release': store['apple']['release']['automaticRelease'] is False,
    }
    for name, ok in checks.items():
      print(f'{name}={ok}')
    if not all(checks.values()):
      sys.exit(1)
    PY
    ```
  - [ ] Run `npm run test:icloud-drive | tee .omo/evidence/task-2-shufflenote-appstore-icloud-sync-test.txt` and ensure it exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: release config is internally consistent
    Tool:     bash
    Steps:    bash -lc '/usr/bin/python3 .omo/tmp/release_config_audit.py 2>/dev/null || /usr/bin/python3 - <<'"'"'PY'"'"'
import json, pathlib, plistlib, re, sys
root=pathlib.Path(".")
app=json.loads((root/"app.json").read_text()); store=json.loads((root/"store.config.json").read_text())
info=plistlib.loads((root/"ios/ShuffleNote/Info.plist").read_bytes())
pbx=(root/"ios/ShuffleNote.xcodeproj/project.pbxproj").read_text()
assert app["expo"]["version"] == store["apple"]["version"] == info["CFBundleShortVersionString"]
assert sorted(set(re.findall(r"CURRENT_PROJECT_VERSION = ([^;]+);", pbx))) == [app["expo"]["ios"]["buildNumber"]]
assert store["apple"]["release"]["automaticRelease"] is False
print("PASS release config")
PY'
    Expected: exit 0; version/build is single-valued and manual release is preserved.
    Evidence: .omo/evidence/task-2-shufflenote-appstore-icloud-sync.txt

  Scenario: production iCloud App Store export is preserved
    Tool:     bash
    Steps:    bash -lc '/usr/libexec/PlistBuddy -c "Print :iCloudContainerEnvironment" ios/exportOptions.appstore.plist | tee .omo/evidence/task-2-shufflenote-appstore-icloud-sync-error.txt && grep -q Production .omo/evidence/task-2-shufflenote-appstore-icloud-sync-error.txt'
    Expected: exit 0; output is exactly or contains `Production`.
    Evidence: .omo/evidence/task-2-shufflenote-appstore-icloud-sync-error.txt
  ```

  Commit: YES | Message: `fix(release): align App Store build configuration` | Files: [app.json, ios/ShuffleNote.xcodeproj/project.pbxproj, ios/ShuffleNote/Info.plist, store.config.json, ios/exportOptions.appstore.plist, build/ios/exportOptions.plist]

- [ ] 3. Lock C002 macOS regression tests and fix if RED

  What to do: Use a throwaway worktree to prove the regression tests fail against the pre-fix baseline, then run the same tests against the current working tree and implement the smallest fix if needed. The tests must cover decimal millisecond timestamps such as `1781142789607.0` and blank-local/newer-row overwritten by older nonblank remote content `ollama launch codex`.
  Must NOT do: Do not revert the main worktree to capture RED. Use an isolated `.omo/worktrees/` worktree and remove it after evidence. Do not weaken tests, skip tests, or suppress Swift errors.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6, 8, 9] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift:100` - current parser falls back from `Int64` to finite `Double` and casts to `Int64`.
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:184` - synced snapshots are upserted into SQLite.
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:202` - blank local content allows nonblank remote overwrite even when remote is older.
  - API/Type: `macos/Sources/ShuffleNoteMac/CloudNoteSyncModels.swift:61` - blank note detection trims whitespace/newlines.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudDriveMarkdownCodecTests.swift:5` - decimal millisecond timestamp regression test.
  - Test:     `macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift:51` - blank-local remote overwrite regression test.
  - External: `https://developer.apple.com/documentation/foundation/double` - Swift `Double` is the source type used by iOS native records for timestamps.

  Acceptance criteria (agent-executable only):
  - [ ] Capture RED against baseline without touching the main tree:
    ```bash
    rm -rf .omo/worktrees/c002-red
    git worktree add --detach .omo/worktrees/c002-red HEAD
    cp macos/Tests/ShuffleNoteMacTests/CloudDriveMarkdownCodecTests.swift .omo/worktrees/c002-red/macos/Tests/ShuffleNoteMacTests/CloudDriveMarkdownCodecTests.swift
    cp macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift .omo/worktrees/c002-red/macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift
    set +e
    (cd .omo/worktrees/c002-red/macos && swift test --filter 'CloudDriveMarkdownCodecTests/testDecodesIPhoneMarkdownWithDecimalMillisecondTimestamps|NoteStoreCloudSyncTests/testReplacingSyncedNoteUsesRemoteContentWhenLocalNoteIsBlank') > ../../evidence/task-3-shufflenote-appstore-icloud-sync-red.txt 2>&1
    red_status=$?
    set -e
    git worktree remove --force .omo/worktrees/c002-red
    test "$red_status" -ne 0
    ```
  - [ ] Capture GREEN on the working tree:
    ```bash
    (cd macos && swift test --filter 'CloudDriveMarkdownCodecTests/testDecodesIPhoneMarkdownWithDecimalMillisecondTimestamps|NoteStoreCloudSyncTests/testReplacingSyncedNoteUsesRemoteContentWhenLocalNoteIsBlank') | tee .omo/evidence/task-3-shufflenote-appstore-icloud-sync-green.txt
    ```
  - [ ] Run the broader macOS sync suite:
    ```bash
    (cd macos && swift test --filter 'CloudDriveMarkdownCodecTests|NoteStoreCloudSyncTests|CloudDriveNoteSyncServiceTests|CloudNoteSyncTests') | tee .omo/evidence/task-3-shufflenote-appstore-icloud-sync-suite.txt
    ```

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: C002 RED is captured from baseline
    Tool:     bash
    Steps:    bash -lc 'test -s .omo/evidence/task-3-shufflenote-appstore-icloud-sync-red.txt && grep -Eq "failed|XCTAssert|Failing tests|error:" .omo/evidence/task-3-shufflenote-appstore-icloud-sync-red.txt'
    Expected: exit 0; red evidence shows at least one targeted regression failed on baseline.
    Evidence: .omo/evidence/task-3-shufflenote-appstore-icloud-sync-red.txt

  Scenario: C002 GREEN passes on working tree
    Tool:     bash
    Steps:    bash -lc 'grep -Eq "Test Suite.*passed|Executed .* tests, with 0 failures" .omo/evidence/task-3-shufflenote-appstore-icloud-sync-green.txt'
    Expected: exit 0; targeted decimal timestamp and blank-local overwrite tests pass.
    Evidence: .omo/evidence/task-3-shufflenote-appstore-icloud-sync-green.txt
  ```

  Commit: YES | Message: `fix(macos): import iCloud Drive markdown over blank local notes` | Files: [macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift, macos/Sources/ShuffleNoteMac/NoteStore.swift, macos/Tests/ShuffleNoteMacTests/CloudDriveMarkdownCodecTests.swift, macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift]

- [ ] 4. Verify iOS native Markdown/iCloud Drive contract and fix if mismatched

  What to do: Prove the iOS native module writes to the same `Documents/Notes/*.md` contract that macOS reads, including decimal timestamp output and blank-note exclusion through TypeScript service code. If a mismatch is found, fix the smallest iOS native/TS mapping issue and add the missing regression coverage.
  Must NOT do: Do not replace the iCloud Drive backend with CloudKit, add dependencies, or broaden sync semantics. Do not require a physical device for this unit/contract gate.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [7, 8] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift:15` - iOS creates `Documents/Notes` in the ubiquity container.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift:104` - iOS fetches `.md` files from the notes directory.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift:139` - iOS writes encoded Markdown files by note ID.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift:11` - iOS Markdown frontmatter includes createdAt/updatedAt/likeScore/counts.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift:34` - iOS decoder accepts frontmatter or plain Markdown fallback.
  - API/Type: `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudRecords.swift:4` - iOS native note timestamps are `Double`.
  - API/Type: `src/services/iCloudDriveCore.ts:60` - TypeScript sync excludes blank notes.
  - API/Type: `src/services/iCloudDriveCore.ts:126` - TypeScript maps syncable notes into native iCloud Drive client calls.
  - Test:     `src/services/__tests__/iCloudDrive.test.ts:50` - TS iCloud Drive service contract test.
  - Test:     `src/services/__tests__/iCloudDrive.test.ts:86` - TS blank-note exclusion test.
  - External: `https://docs.expo.dev/modules/module-api/` - Expo native modules expose Swift functions to TypeScript.

  Acceptance criteria (agent-executable only):
  - [ ] Run the existing iCloud Drive TS contract suite:
    ```bash
    npm run test:icloud-drive | tee .omo/evidence/task-4-shufflenote-appstore-icloud-sync-ts.txt
    ```
  - [ ] Run a temporary Swift codec harness against the real iOS codec file:
    ```bash
    cat > .omo/tmp/ios_markdown_contract.swift <<'SWIFT'
    import Foundation
    func noteCreatedAt(_ note: [String: Any]) -> Double { doubleValue(note["createdAt"]) ?? 0 }
    func noteUpdatedAt(_ note: [String: Any]) -> Double { doubleValue(note["updatedAt"]) ?? noteCreatedAt(note) }
    func doubleValue(_ value: Any?) -> Double? {
      if let value = value as? Double { return value }
      if let value = value as? Int { return Double(value) }
      if let value = value as? NSNumber { return value.doubleValue }
      if let value = value as? String { return Double(value) }
      return nil
    }
    func intValue(_ value: Any?) -> Int? {
      if let value = value as? Int { return value }
      if let value = value as? NSNumber { return value.intValue }
      if let value = value as? Double { return Int(value) }
      if let value = value as? String { return Int(value) }
      return nil
    }
    func wordCount(_ content: String) -> Int { content.split { $0.isWhitespace || $0.isNewline }.count }
    let note: [String: Any] = ["id": "ios-decimal-note", "content": "ollama launch codex", "createdAt": 1781142789607.0, "updatedAt": 1781142789607.0, "likeScore": 0, "characterCount": 19, "wordCount": 3]
    guard let markdown = ShuffleNoteMarkdownCodec.encode(note) else { fatalError("encode failed") }
    precondition(markdown.contains("createdAt: 1781142789607.0"))
    precondition(markdown.contains("updatedAt: 1781142789607.0"))
    precondition(markdown.contains("\n---\n\nollama launch codex"))
    guard let decoded = ShuffleNoteMarkdownCodec.decode(markdown, fallbackID: "fallback", fallbackTimestamp: 1) else { fatalError("decode failed") }
    precondition(decoded["id"] as? String == "ios-decimal-note")
    precondition(decoded["content"] as? String == "ollama launch codex")
    print("PASS iOS markdown contract")
    SWIFT
    swiftc modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift .omo/tmp/ios_markdown_contract.swift -o .omo/tmp/ios_markdown_contract
    .omo/tmp/ios_markdown_contract | tee .omo/evidence/task-4-shufflenote-appstore-icloud-sync-swift.txt
    ```

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: TypeScript iCloud Drive service contract passes
    Tool:     bash
    Steps:    bash -lc 'grep -q "PASS syncNotes writes readable iCloud Drive markdown records through native client" .omo/evidence/task-4-shufflenote-appstore-icloud-sync-ts.txt && grep -q "PASS syncNotes excludes blank notes before native iCloud Drive upload" .omo/evidence/task-4-shufflenote-appstore-icloud-sync-ts.txt'
    Expected: exit 0; TS service still calls native iCloud Drive sync and excludes blanks.
    Evidence: .omo/evidence/task-4-shufflenote-appstore-icloud-sync-ts.txt

  Scenario: iOS native codec emits decimal timestamp Markdown
    Tool:     bash
    Steps:    bash -lc 'grep -q "PASS iOS markdown contract" .omo/evidence/task-4-shufflenote-appstore-icloud-sync-swift.txt'
    Expected: exit 0; harness confirms decimal timestamp frontmatter and body round-trip.
    Evidence: .omo/evidence/task-4-shufflenote-appstore-icloud-sync-swift.txt
  ```

  Commit: YES | Message: `test(ios): lock iCloud Drive markdown contract` | Files: [modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift, modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift, src/services/__tests__/iCloudDrive.test.ts, src/services/iCloudDriveCore.ts]

- [ ] 5. Probe App Store Connect credential/status path without upload

  What to do: Verify the local fastlane/App Store Connect command path can authenticate and read app/version state, or record the exact credential blocker. Prefer existing lanes first. Add a read-only `status` lane/script only if existing lanes cannot capture enough evidence without upload.
  Must NOT do: Do not upload, submit, reject, release, or mutate App Store Connect in this task. Do not print private key contents.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6, 7, 10, 11] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `fastlane/Fastfile:17` - App identifier is `com.whitehander.shufflenote`.
  - Pattern:  `fastlane/Fastfile:105` - API key JSON lookup env vars.
  - Pattern:  `fastlane/Fastfile:124` - `.p8` key lookup env vars.
  - Pattern:  `fastlane/Fastfile:176` - `ensure_app_store_auth!` blocker message when credentials are absent.
  - Pattern:  `fastlane/Fastfile:573` - `ios doctor` checks release configuration without contacting App Store Connect.
  - Pattern:  `fastlane/Fastfile:601` - `ios universal_record` verifies iOS/macOS platform version record.
  - Pattern:  `fastlane/README.md:26` - generated docs for `ios doctor`.
  - Pattern:  `fastlane/README.md:50` - generated docs for `ios universal_record`.
  - Pattern:  `docs/app-store/README.md:124` - documented fastlane metadata/upload/submit flow and credential note.
  - API/Type: `fastlane/Appfile:1` - fastlane app identifier.
  - Test:     `package.json:16` - npm script for `fastlane:doctor`.
  - External: `https://docs.fastlane.tools/app-store-connect-api/` - fastlane App Store Connect API key authentication.
  - External: `https://docs.fastlane.tools/actions/precheck/` - App Store metadata checks require App Store Connect access.

  Acceptance criteria (agent-executable only):
  - [ ] Run non-network doctor:
    ```bash
    npm run fastlane:doctor | tee .omo/evidence/task-5-shufflenote-appstore-icloud-sync-doctor.txt
    ```
  - [ ] Run credential/status probe or capture blocker:
    ```bash
    set +e
    FASTLANE_SKIP_UPDATE_CHECK=1 npm run fastlane:universal-record > .omo/evidence/task-5-shufflenote-appstore-icloud-sync-asc.txt 2>&1
    status=$?
    set -e
    if [ "$status" -ne 0 ]; then
      if grep -Eq 'Set SN_APP_STORE_CONNECT_API_KEY_PATH|Set SN_APP_STORE_CONNECT_KEY_FILEPATH|FASTLANE_USER|FASTLANE_APPLE_ID|App Store Connect' .omo/evidence/task-5-shufflenote-appstore-icloud-sync-asc.txt; then
        printf 'BLOCKED: App Store Connect credentials or external state required\n' | tee .omo/evidence/task-5-shufflenote-appstore-icloud-sync-blocker.txt
      else
        cat .omo/evidence/task-5-shufflenote-appstore-icloud-sync-asc.txt
        exit "$status"
      fi
    fi
    ```
  - [ ] Evidence contains either `Universal App Store record ready` or a `BLOCKED:` file naming credential/external-state cause.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: fastlane local release config is readable
    Tool:     bash
    Steps:    bash -lc 'grep -q "App identifier: com.whitehander.shufflenote" .omo/evidence/task-5-shufflenote-appstore-icloud-sync-doctor.txt && grep -q "App version:" .omo/evidence/task-5-shufflenote-appstore-icloud-sync-doctor.txt'
    Expected: exit 0; doctor confirms bundle ID and version.
    Evidence: .omo/evidence/task-5-shufflenote-appstore-icloud-sync-doctor.txt

  Scenario: missing credentials produce a named blocker
    Tool:     bash
    Steps:    bash -lc 'test -s .omo/evidence/task-5-shufflenote-appstore-icloud-sync-asc.txt && (grep -q "Universal App Store record ready" .omo/evidence/task-5-shufflenote-appstore-icloud-sync-asc.txt || grep -q "BLOCKED: App Store Connect" .omo/evidence/task-5-shufflenote-appstore-icloud-sync-blocker.txt)'
    Expected: exit 0; ASC path is either verified or explicitly blocked.
    Evidence: .omo/evidence/task-5-shufflenote-appstore-icloud-sync-blocker.txt
  ```

  Commit: YES | Message: `chore(release): add App Store status probe` | Files: [fastlane/Fastfile, scripts/app-store-status.rb, package.json]

- [ ] 6. Build/package macOS App Store artifact and verify signed entitlements

  What to do: Build the macOS SwiftPM app in app-store signing mode using the app-store entitlement file and a matching macOS App Store provisioning profile. Create or refresh the `.pkg` artifact only after entitlements verify. Capture codesign, embedded profile, Info.plist version/build, package checksum, and fastlane mac upload dry-status/blocker.
  Must NOT do: Do not install over an existing `/Applications/ShuffleNote.app` without backing it up first. Do not use ad-hoc/no-iCloud signing for release evidence. Do not upload in this task.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [8, 9, 10] | Blocked by: [1, 2, 3, 5]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `package.json:10` - macOS bundle script entry.
  - Pattern:  `package.json:12` - app-store signing mode npm script.
  - Pattern:  `macos/scripts/build-app.sh:33` - signing mode must be `development` or `app-store`.
  - Pattern:  `macos/scripts/build-app.sh:75` - provisioning profile matching requires team, bundle, OSX, container, and CloudDocuments.
  - Pattern:  `macos/scripts/build-app.sh:160` - app-store mode selects Apple Distribution identity and app-store entitlements.
  - Pattern:  `macos/scripts/build-app.sh:198` - release SwiftPM build and app bundle construction.
  - Pattern:  `macos/scripts/build-app.sh:243` - script verifies signed iCloud entitlements.
  - Pattern:  `docs/app-store/README.md:82` - documented macOS bundle verification commands.
  - Pattern:  `docs/app-store/README.md:93` - documented macOS App Store package build command shape.
  - API/Type: `macos/Package.swift:5` - SwiftPM executable and test target definitions.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudDriveNoteSyncServiceTests.swift:6` - Markdown sync service tests preceding release package.
  - External: `https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.icloud-services` - CloudDocuments entitlement.

  Acceptance criteria (agent-executable only):
  - [ ] Run macOS tests before packaging:
    ```bash
    (cd macos && swift test) | tee .omo/evidence/task-6-shufflenote-appstore-icloud-sync-tests.txt
    ```
  - [ ] Build app-store-signed macOS bundle:
    ```bash
    MARKETING_VERSION="$(/usr/bin/python3 -c 'import json; print(json.load(open("app.json"))["expo"]["version"])')" \
    BUNDLE_VERSION="$(/usr/bin/python3 -c 'import json; print(json.load(open("app.json"))["expo"]["ios"]["buildNumber"])')" \
    SHUFFLENOTE_ENABLE_ICLOUD_SIGNING=1 \
    SHUFFLENOTE_SIGNING_MODE=app-store \
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
    sh macos/scripts/build-app.sh | tee .omo/evidence/task-6-shufflenote-appstore-icloud-sync-build.txt
    ```
  - [ ] Verify signed app entitlements:
    ```bash
    codesign -dvvv --entitlements :- macos/build/ShuffleNote.app > .omo/evidence/task-6-shufflenote-appstore-icloud-sync-entitlements.plist 2>&1
    grep -q 'iCloud.com.whitehander.shufflenote' .omo/evidence/task-6-shufflenote-appstore-icloud-sync-entitlements.plist
    grep -q 'CloudDocuments' .omo/evidence/task-6-shufflenote-appstore-icloud-sync-entitlements.plist
    ```
  - [ ] Build macOS `.pkg` and checksum:
    ```bash
    mkdir -p build/macos
    VERSION="$(/usr/bin/python3 -c 'import json; print(json.load(open("app.json"))["expo"]["version"])')"
    BUILD="$(/usr/bin/python3 -c 'import json; print(json.load(open("app.json"))["expo"]["ios"]["buildNumber"])')"
    PKG="build/macos/ShuffleNoteMac-${VERSION}-${BUILD}-Production.pkg"
    COPYFILE_DISABLE=1 DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
      xcrun productbuild \
      --sign "3rd Party Mac Developer Installer: SANGMIN JUNG (52S49Y5M5W)" \
      --component "$PWD/macos/build/ShuffleNote.app" \
      /Applications \
      "$PKG" | tee .omo/evidence/task-6-shufflenote-appstore-icloud-sync-pkg.txt
    shasum -a 256 "$PKG" | tee .omo/evidence/task-6-shufflenote-appstore-icloud-sync-pkg-sha256.txt
    ```

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: macOS app-store bundle has iCloud Drive entitlement
    Tool:     bash
    Steps:    bash -lc 'grep -q "iCloud.com.whitehander.shufflenote" .omo/evidence/task-6-shufflenote-appstore-icloud-sync-entitlements.plist && grep -q "CloudDocuments" .omo/evidence/task-6-shufflenote-appstore-icloud-sync-entitlements.plist'
    Expected: exit 0; signed app entitlements include the ShuffleNote iCloud container and CloudDocuments.
    Evidence: .omo/evidence/task-6-shufflenote-appstore-icloud-sync-entitlements.plist

  Scenario: missing app-store signing inputs block packaging clearly
    Tool:     bash
    Steps:    bash -lc 'test -s .omo/evidence/task-6-shufflenote-appstore-icloud-sync-build.txt && (grep -q "iCloud service: CloudDocuments" .omo/evidence/task-6-shufflenote-appstore-icloud-sync-build.txt || grep -Eq "No macOS iCloud provisioning profile|No Apple code signing identity|provisioning profile does not match" .omo/evidence/task-6-shufflenote-appstore-icloud-sync-build.txt)'
    Expected: exit 0; build either verified CloudDocuments or captured a signing/profile blocker.
    Evidence: .omo/evidence/task-6-shufflenote-appstore-icloud-sync-build.txt
  ```

  Commit: NO | Message: `build(macos): package App Store iCloud artifact` | Files: [build/macos/*.pkg, macos/build/ShuffleNote.app]

- [ ] 7. Build/export/install iOS Release/App Store artifacts and verify entitlements

  What to do: Build a local Release app for the known iPhone using local Xcode tooling, launch it, and separately archive/export an App Store IPA using the Production export plist. Inspect entitlements from the device-installed Release app and the exported IPA. If build number/version or entitlements differ from Task 2, fix config and repeat.
  Must NOT do: Do not use EAS. Do not stop at Expo dev server or Debug/dev-client. Do not submit/upload in this task.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [10] | Blocked by: [1, 2, 4, 5]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `AGENTS.md:16` - required device connection, local Release build, install, launch flow.
  - Pattern:  `package.json:8` - Expo iOS local run script exists but release flow should use Xcode directly for this QA.
  - Pattern:  `ios/ShuffleNote/ShuffleNote.entitlements:5` - iOS iCloud container entitlement.
  - Pattern:  `ios/ShuffleNote/Info.plist:57` - iOS ubiquitous container and `SHUFFLENOTE_ICLOUD_CONTAINER_ID`.
  - Pattern:  `ios/exportOptions.appstore.plist:7` - App Store export Production iCloud environment.
  - Pattern:  `ios/ShuffleNote.xcodeproj/project.pbxproj:383` - Release build entitlements and version/build settings.
  - API/Type: `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudKitModule.swift:43` - native account/sync functions exposed to JS.
  - Test:     `src/services/__tests__/iCloudDrive.test.ts:131` - iOS iCloud config assertion.
  - External: `https://developer.apple.com/help/account/reference/supported-capabilities-ios/` - iCloud capability support for iOS signing.

  Acceptance criteria (agent-executable only):
  - [ ] Confirm device visibility:
    ```bash
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl list devices | tee .omo/evidence/task-7-shufflenote-appstore-icloud-sync-devices.txt
    grep -q '00008140-000979AE3082201C' .omo/evidence/task-7-shufflenote-appstore-icloud-sync-devices.txt
    ```
  - [ ] Build/install/launch local Release app:
    ```bash
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
      xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'id=00008140-000979AE3082201C' build \
      | tee .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-build.txt
    APP_PATH="$(find "$HOME/Library/Developer/Xcode/DerivedData" -path '*/Build/Products/Release-iphoneos/ShuffleNote.app' -print -quit)"
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
      xcrun devicectl device install app --device 00008140-000979AE3082201C "$APP_PATH" \
      | tee .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-install.txt
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
      xcrun devicectl device process launch --device 00008140-000979AE3082201C --terminate-existing com.whitehander.shufflenote \
      | tee .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-launch.txt
    codesign -d --entitlements :- "$APP_PATH" > .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-entitlements.plist 2>&1
    grep -q 'iCloud.com.whitehander.shufflenote' .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-entitlements.plist
    grep -q 'CloudDocuments' .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-entitlements.plist
    ```
  - [ ] Archive/export App Store IPA:
    ```bash
    mkdir -p build/ios/appstore-export
    VERSION="$(/usr/bin/python3 -c 'import json; print(json.load(open("app.json"))["expo"]["version"])')"
    BUILD="$(/usr/bin/python3 -c 'import json; print(json.load(open("app.json"))["expo"]["ios"]["buildNumber"])')"
    ARCHIVE="build/ios/ShuffleNote-${VERSION}-${BUILD}.xcarchive"
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
      xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" archive \
      | tee .omo/evidence/task-7-shufflenote-appstore-icloud-sync-archive.txt
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
      xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist ios/exportOptions.appstore.plist -exportPath build/ios/appstore-export \
      | tee .omo/evidence/task-7-shufflenote-appstore-icloud-sync-export.txt
    IPA="$(find build/ios/appstore-export -maxdepth 1 -name '*.ipa' -print -quit)"
    rm -rf .omo/tmp/task-7-ipa && mkdir -p .omo/tmp/task-7-ipa
    unzip -q "$IPA" -d .omo/tmp/task-7-ipa
    codesign -d --entitlements :- .omo/tmp/task-7-ipa/Payload/ShuffleNote.app > .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-entitlements.plist 2>&1
    grep -q 'iCloud.com.whitehander.shufflenote' .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-entitlements.plist
    grep -q 'CloudDocuments' .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-entitlements.plist
    shasum -a 256 "$IPA" | tee .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-sha256.txt
    ```

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: physical iPhone Release build launches
    Tool:     bash
    Steps:    bash -lc 'grep -q "com.whitehander.shufflenote" .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-launch.txt || grep -Eq "process|Launch|launched" .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-launch.txt'
    Expected: exit 0; device launch command reports the app process was launched.
    Evidence: .omo/evidence/task-7-shufflenote-appstore-icloud-sync-device-launch.txt

  Scenario: App Store IPA carries iCloud Drive entitlement
    Tool:     bash
    Steps:    bash -lc 'grep -q "iCloud.com.whitehander.shufflenote" .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-entitlements.plist && grep -q "CloudDocuments" .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-entitlements.plist'
    Expected: exit 0; exported IPA entitlements include ShuffleNote iCloud container and CloudDocuments.
    Evidence: .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-entitlements.plist
  ```

  Commit: NO | Message: `build(ios): export App Store iCloud artifact` | Files: [build/ios/*.xcarchive, build/ios/appstore-export/*.ipa]

- [ ] 8. Prove C001 macOS installed app DB equals iCloud Drive notes

  What to do: Install or launch the verified macOS app bundle from Task 6, create a controlled iCloud Drive Markdown fixture under `Documents/Notes`, wait for the real app sync loop, then compare parsed Markdown notes with the real SQLite DB. The comparison must ignore only controlled deleted/blank filtering semantics and must include the fixture note. If equality fails, fix sync code and rerun Tasks 3, 6, and 8.
  Must NOT do: Do not delete real user notes. Do not compare source-generated snapshots only; the proof must read the actual iCloud Drive directory and actual Application Support DB. Do not use an ad-hoc no-iCloud build for C001.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [9, 10] | Blocked by: [1, 3, 4, 6]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/AppDelegate.swift:7` - real app creates `NoteStore`, preferences, and `CloudSyncController`.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudSyncController.swift:120` - sync loop invokes service and writes report into store.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudSyncController.swift:135` - local snapshots and deleted markers are sent to sync service.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudSyncController.swift:139` - sync report is applied to SQLite store.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudDriveNoteSyncService.swift:22` - service syncs local and remote Markdown files.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudDriveNoteSyncService.swift:74` - service reads remote `.md` notes.
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:413` - DB path under Application Support.
  - API/Type: `macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift:20` - Markdown decoder used by macOS.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudDriveNoteSyncServiceTests.swift:6` - expected Markdown frontmatter/body format.
  - External: `https://developer.apple.com/documentation/foundation/filemanager/1412643-url` - `url(forUbiquityContainerIdentifier:)` resolves iCloud ubiquity container.

  Acceptance criteria (agent-executable only):
  - [ ] Install/launch app and create controlled fixture:
    ```bash
    APP_SOURCE="macos/build/ShuffleNote.app"
    APP_INSTALL="$PWD/.omo/tmp/ShuffleNote-C001.app"
    rm -rf "$APP_INSTALL"
    ditto "$APP_SOURCE" "$APP_INSTALL"
    ICLOUD_NOTES_DIR="$HOME/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes"
    test -d "$ICLOUD_NOTES_DIR"
    FIXTURE_ID="ulw-c001-$(date +%s)"
    cat > "$ICLOUD_NOTES_DIR/$FIXTURE_ID.md" <<EOF
    ---
    id: $FIXTURE_ID
    createdAt: 1781142789607.0
    updatedAt: 1781142789607.0
    likeScore: 0
    characterCount: 19
    wordCount: 3
    ---

    ollama launch codex
    EOF
    printf '%s\n' "$FIXTURE_ID" | tee .omo/evidence/task-8-shufflenote-appstore-icloud-sync-fixture-id.txt
    open -n "$APP_INSTALL"
    sleep 35
    ```
  - [ ] Compare real DB with real iCloud Drive notes:
    ```bash
    /usr/bin/python3 - <<'PY' | tee .omo/evidence/task-8-shufflenote-appstore-icloud-sync-compare.json
    import json, os, pathlib, re, sqlite3, sys
    notes_dir = pathlib.Path(os.path.expanduser('~/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes'))
    db_path = pathlib.Path(os.path.expanduser('~/Library/Application Support/ShuffleNoteMac/shufflenote.db'))
    fixture_id = pathlib.Path('.omo/evidence/task-8-shufflenote-appstore-icloud-sync-fixture-id.txt').read_text().strip()
    def parse(path):
      text = path.read_text(encoding='utf-8')
      if text.startswith('---\n'):
        end = text.find('\n---\n', 4)
        if end != -1:
          body = text[end+5:]
          if body.startswith('\n'): body = body[1:]
          meta = {}
          for line in text[4:end].splitlines():
            if ':' in line:
              k, v = line.split(':', 1)
              meta[k.strip()] = v.strip()
          return {'id': meta.get('id', path.stem), 'content': body, 'updatedAt': int(float(meta.get('updatedAt', '0') or 0))}
      return {'id': path.stem, 'content': text, 'updatedAt': 0}
    remote = {n['id']: n for n in (parse(p) for p in notes_dir.glob('*.md')) if n['content'].strip()}
    con = sqlite3.connect(db_path)
    db = {row[0]: {'id': row[0], 'content': row[1], 'updatedAt': row[2]} for row in con.execute('select id, content, updatedAt from notes where trim(content) != ""')}
    missing = sorted(set(remote) - set(db))
    mismatched = sorted(k for k in set(remote) & set(db) if remote[k]['content'] != db[k]['content'])
    result = {'fixture_id': fixture_id, 'fixture_in_db': fixture_id in db, 'fixture_content': db.get(fixture_id, {}).get('content'), 'remote_count': len(remote), 'db_count': len(db), 'missing': missing, 'mismatched': mismatched}
    print(json.dumps(result, ensure_ascii=False, indent=2))
    if not result['fixture_in_db'] or result['fixture_content'] != 'ollama launch codex' or missing or mismatched:
      sys.exit(1)
    PY
    ```

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: C001 fixture from real iCloud Drive appears in real macOS DB
    Tool:     bash
    Steps:    bash -lc '/usr/bin/python3 - <<'"'"'PY'"'"'
import json
d=json.load(open(".omo/evidence/task-8-shufflenote-appstore-icloud-sync-compare.json"))
assert d["fixture_in_db"] is True
assert d["fixture_content"] == "ollama launch codex"
assert d["missing"] == []
assert d["mismatched"] == []
print("PASS C001")
PY'
    Expected: exit 0; fixture exists in DB and all nonblank iCloud notes match DB content.
    Evidence: .omo/evidence/task-8-shufflenote-appstore-icloud-sync-compare.json

  Scenario: unavailable iCloud Drive is a blocker, not a false pass
    Tool:     bash
    Steps:    bash -lc 'test -d "$HOME/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes" || { echo "BLOCKED: iCloud Drive notes directory missing" | tee .omo/evidence/task-8-shufflenote-appstore-icloud-sync-error.txt; exit 0; }'
    Expected: exit 0; if iCloud directory is missing, blocker evidence exists and C001 is not marked pass.
    Evidence: .omo/evidence/task-8-shufflenote-appstore-icloud-sync-error.txt
  ```

  Commit: YES | Message: `fix(macos): sync installed app with iCloud Drive markdown` | Files: [macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift, macos/Sources/ShuffleNoteMac/CloudDriveNoteSyncService.swift, macos/Sources/ShuffleNoteMac/CloudSyncController.swift, macos/Sources/ShuffleNoteMac/NoteStore.swift, macos/Tests/ShuffleNoteMacTests/*Sync*.swift]

- [ ] 9. Prove real regression edge through installed macOS app using iOS-shaped Markdown and blank-local DB row

  What to do: Exercise the exact historical failure through the real installed macOS app: seed a local blank row with a newer `updatedAt`, write an older iOS-shaped decimal-timestamp Markdown file containing `ollama launch codex`, launch/sync the app, and assert the DB content becomes the nonblank remote body.
  Must NOT do: Do not mutate arbitrary user notes. Use one `ulw-c002-*` fixture ID and restore from Task 1 backup after evidence.

  Parallelization: Can parallel: NO | Wave 2 | Blocks: [10] | Blocked by: [1, 3, 6, 8]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:202` - blank local/nonblank remote overwrite condition.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift:100` - decimal timestamp parsing.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteMarkdownCodec.swift:14` - iOS encodes `createdAt` as a `Double` value.
  - Pattern:  `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudRecords.swift:7` - iOS note timestamp type is `Double`.
  - API/Type: `macos/Sources/ShuffleNoteMac/NoteStore.swift:258` - DB schema uses integer timestamps and content.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudDriveMarkdownCodecTests.swift:5` - decimal timestamp unit regression.
  - Test:     `macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift:51` - blank-local remote overwrite unit regression.
  - External: `https://developer.apple.com/documentation/foundation/filemanager/1412643-url` - real iCloud Drive container resolution.

  Acceptance criteria (agent-executable only):
  - [ ] Seed edge fixture, sync, and assert DB content:
    ```bash
    DB="$HOME/Library/Application Support/ShuffleNoteMac/shufflenote.db"
    ICLOUD_NOTES_DIR="$HOME/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes"
    test -f "$DB"
    test -d "$ICLOUD_NOTES_DIR"
    FIXTURE_ID="ulw-c002-$(date +%s)"
    NOW_MS="$(/usr/bin/python3 - <<'PY'
import time
print(int(time.time()*1000))
PY
)"
    /usr/bin/sqlite3 "$DB" "insert or replace into notes (id, content, createdAt, updatedAt, likeScore, characterCount, wordCount) values ('$FIXTURE_ID', '', $NOW_MS, $((NOW_MS + 5000)), 0, 0, 0);"
    cat > "$ICLOUD_NOTES_DIR/$FIXTURE_ID.md" <<EOF
    ---
    id: $FIXTURE_ID
    createdAt: 1781142789607.0
    updatedAt: 1781142789607.0
    likeScore: 0
    characterCount: 19
    wordCount: 3
    ---

    ollama launch codex
    EOF
    printf '%s\n' "$FIXTURE_ID" | tee .omo/evidence/task-9-shufflenote-appstore-icloud-sync-fixture-id.txt
    open -n "$PWD/.omo/tmp/ShuffleNote-C001.app"
    sleep 35
    /usr/bin/sqlite3 "$DB" "select id, content, updatedAt from notes where id = '$FIXTURE_ID';" | tee .omo/evidence/task-9-shufflenote-appstore-icloud-sync-db.txt
    grep -q 'ollama launch codex' .omo/evidence/task-9-shufflenote-appstore-icloud-sync-db.txt
    ```
  - [ ] Rerun targeted C002 suite after any fix:
    ```bash
    (cd macos && swift test --filter 'CloudDriveMarkdownCodecTests/testDecodesIPhoneMarkdownWithDecimalMillisecondTimestamps|NoteStoreCloudSyncTests/testReplacingSyncedNoteUsesRemoteContentWhenLocalNoteIsBlank') | tee .omo/evidence/task-9-shufflenote-appstore-icloud-sync-tests.txt
    ```

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: older iOS decimal Markdown overwrites newer blank local DB row
    Tool:     bash
    Steps:    bash -lc 'grep -q "ollama launch codex" .omo/evidence/task-9-shufflenote-appstore-icloud-sync-db.txt'
    Expected: exit 0; real DB row content is `ollama launch codex`.
    Evidence: .omo/evidence/task-9-shufflenote-appstore-icloud-sync-db.txt

  Scenario: blank local row remains blank only when remote body is blank
    Tool:     bash
    Steps:    bash -lc 'FIXTURE_ID="ulw-c002-blank-edge"; DB="$HOME/Library/Application Support/ShuffleNoteMac/shufflenote.db"; ICLOUD_NOTES_DIR="$HOME/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes"; NOW_MS=$(/usr/bin/python3 -c "import time; print(int(time.time()*1000))"); /usr/bin/sqlite3 "$DB" "insert or replace into notes (id, content, createdAt, updatedAt, likeScore, characterCount, wordCount) values ('\''$FIXTURE_ID'\'', '\'' '\'', $NOW_MS, $((NOW_MS+5000)), 0, 0, 0);"; printf -- "---\nid: $FIXTURE_ID\ncreatedAt: 1781142789607.0\nupdatedAt: 1781142789607.0\nlikeScore: 0\ncharacterCount: 0\nwordCount: 0\n---\n\n" > "$ICLOUD_NOTES_DIR/$FIXTURE_ID.md"; open -n "$PWD/.omo/tmp/ShuffleNote-C001.app"; sleep 20; /usr/bin/sqlite3 "$DB" "select quote(content) from notes where id = '\''$FIXTURE_ID'\'';" | tee .omo/evidence/task-9-shufflenote-appstore-icloud-sync-error.txt; grep -Eq "''|' '" .omo/evidence/task-9-shufflenote-appstore-icloud-sync-error.txt'
    Expected: exit 0; blank remote does not introduce unexpected nonblank content.
    Evidence: .omo/evidence/task-9-shufflenote-appstore-icloud-sync-error.txt
  ```

  Commit: YES | Message: `fix(macos): prefer nonblank iCloud markdown over blank local rows` | Files: [macos/Sources/ShuffleNoteMac/NoteStore.swift, macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift]

- [ ] 10. Compare verified local artifacts with App Store Connect uploaded builds/review state

  What to do: Determine whether App Store Connect already has iOS and macOS builds that match the verified version/build/artifact evidence. Capture platform version state, build numbers, review state, and whether a new upload/submission is required. If credentials are missing, record a blocker and skip mutation tasks.
  Must NOT do: Do not upload or submit here. Do not assume `docs/app-store/README.md` state is current; it is a dated record and must be rechecked.

  Parallelization: Can parallel: NO | Wave 3 | Blocks: [11, 12] | Blocked by: [5, 6, 7, 8, 9]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `docs/app-store/README.md:52` - dated App Store Connect state must be treated as stale until rechecked.
  - Pattern:  `docs/app-store/README.md:56` - previous iOS/macOS build IDs and VALID states.
  - Pattern:  `docs/app-store/README.md:58` - previous review submissions.
  - Pattern:  `fastlane/Fastfile:390` - Fastfile helper reads App Store versions.
  - Pattern:  `fastlane/Fastfile:405` - macOS App Store version helper.
  - Pattern:  `fastlane/Fastfile:631` - iOS submit_review lane can submit uploaded build or IPA.
  - Pattern:  `fastlane/Fastfile:689` - macOS submit_review lane can submit uploaded build or package.
  - API/Type: `fastlane/Fastfile:203` - generic App Store Connect request helper pattern.
  - Test:     `fastlane/README.md:82` - generated iOS submit_review docs.
  - External: `https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/select-an-app-store-version-release-option/` - manual release states, including Pending Developer Release.
  - External: `https://developer.apple.com/documentation/appstoreconnectapi/app-store-version-release-requests` - official App Store version release API.

  Acceptance criteria (agent-executable only):
  - [ ] Capture current local artifact identity:
    ```bash
    {
      /usr/bin/python3 - <<'PY'
import json
app=json.load(open('app.json'))
print(f"LOCAL_VERSION={app['expo']['version']}")
print(f"LOCAL_BUILD={app['expo']['ios']['buildNumber']}")
PY
      cat .omo/evidence/task-6-shufflenote-appstore-icloud-sync-pkg-sha256.txt 2>/dev/null || true
      cat .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-sha256.txt 2>/dev/null || true
    } | tee .omo/evidence/task-10-shufflenote-appstore-icloud-sync-local.txt
    ```
  - [ ] Capture ASC status or blocker:
    ```bash
    set +e
    FASTLANE_SKIP_UPDATE_CHECK=1 npm run fastlane:universal-record > .omo/evidence/task-10-shufflenote-appstore-icloud-sync-asc.txt 2>&1
    status=$?
    set -e
    if [ "$status" -ne 0 ]; then
      if grep -Eq 'Set SN_APP_STORE_CONNECT_API_KEY_PATH|Set SN_APP_STORE_CONNECT_KEY_FILEPATH|FASTLANE_USER|FASTLANE_APPLE_ID|App Store Connect' .omo/evidence/task-10-shufflenote-appstore-icloud-sync-asc.txt; then
        echo 'BLOCKED: cannot compare App Store builds without App Store Connect credentials/state' | tee .omo/evidence/task-10-shufflenote-appstore-icloud-sync-blocker.txt
      else
        cat .omo/evidence/task-10-shufflenote-appstore-icloud-sync-asc.txt
        exit "$status"
      fi
    fi
    ```
  - [ ] Write a machine-readable decision:
    ```bash
    /usr/bin/python3 - <<'PY' | tee .omo/evidence/task-10-shufflenote-appstore-icloud-sync-decision.json
    import json, pathlib
    asc = pathlib.Path('.omo/evidence/task-10-shufflenote-appstore-icloud-sync-asc.txt')
    blocker = pathlib.Path('.omo/evidence/task-10-shufflenote-appstore-icloud-sync-blocker.txt')
    text = asc.read_text(errors='ignore') if asc.exists() else ''
    decision = {
      'blocked': blocker.exists(),
      'universal_record_ready': 'Universal App Store record ready' in text,
      'requires_upload_or_submit': blocker.exists() is False and 'Universal App Store record ready' in text,
      'note': 'If ASC status cannot prove the uploaded builds include the verified artifacts, Task 11 must upload/submit corrected artifacts.'
    }
    print(json.dumps(decision, indent=2))
    PY
    ```

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: local artifact identity captured
    Tool:     bash
    Steps:    bash -lc 'grep -q "LOCAL_VERSION=" .omo/evidence/task-10-shufflenote-appstore-icloud-sync-local.txt && grep -q "LOCAL_BUILD=" .omo/evidence/task-10-shufflenote-appstore-icloud-sync-local.txt'
    Expected: exit 0; local version/build are captured before comparing ASC state.
    Evidence: .omo/evidence/task-10-shufflenote-appstore-icloud-sync-local.txt

  Scenario: App Store comparison is either ready or blocked
    Tool:     bash
    Steps:    bash -lc '/usr/bin/python3 - <<'"'"'PY'"'"'
import json
d=json.load(open(".omo/evidence/task-10-shufflenote-appstore-icloud-sync-decision.json"))
assert d["blocked"] or d["universal_record_ready"] or d["requires_upload_or_submit"]
print("PASS asc decision")
PY'
    Expected: exit 0; decision file does not silently skip ASC comparison.
    Evidence: .omo/evidence/task-10-shufflenote-appstore-icloud-sync-decision.json
  ```

  Commit: NO | Message: `chore(release): record App Store build comparison` | Files: [.omo/evidence/task-10-*]

- [ ] 11. Upload/submit corrected iOS and macOS builds, or record credential/external-state blocker

  What to do: If Task 10 shows verified artifacts are not already submitted for the intended version/build, upload and submit the verified iOS IPA and macOS PKG using fastlane. If credentials, ASC app state, build processing, or review submission state blocks submission, capture the exact blocker and stop release mutation while leaving code/tests committed. Keep manual release.
  Must NOT do: Do not set automatic release, do not release live, do not use EAS, do not submit unverified artifacts, and do not submit if C001/C002/C003 evidence is missing.

  Parallelization: Can parallel: NO | Wave 3 | Blocks: [12] | Blocked by: [10]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `fastlane/Fastfile:622` - iOS upload lane uploads IPA without review submission.
  - Pattern:  `fastlane/Fastfile:631` - iOS submit_review lane.
  - Pattern:  `fastlane/Fastfile:674` - macOS upload lane uploads PKG without review submission.
  - Pattern:  `fastlane/Fastfile:689` - macOS submit_review lane.
  - Pattern:  `fastlane/Fastfile:457` - deliver base options preserve manual release via `automatic_release`.
  - Pattern:  `store.config.json:7` - manual release source value.
  - Pattern:  `docs/app-store/README.md:124` - documented fastlane upload/submit command shape.
  - API/Type: `fastlane/Fastfile:538` - IPA path resolver requires `ipa:` or `SN_IPA_PATH`.
  - API/Type: `fastlane/Fastfile:552` - PKG path resolver requires `pkg:` or `SN_PKG_PATH`.
  - Test:     `fastlane/README.md:74` - iOS upload lane docs.
  - Test:     `fastlane/README.md:103` - macOS upload lane docs.
  - External: `https://docs.fastlane.tools/actions/upload_to_app_store/` - fastlane deliver upload/submission behavior.
  - External: `https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/select-an-app-store-version-release-option/` - manual release option.

  Acceptance criteria (agent-executable only):
  - [ ] Preflight evidence gate:
    ```bash
    test -s .omo/evidence/task-8-shufflenote-appstore-icloud-sync-compare.json
    test -s .omo/evidence/task-9-shufflenote-appstore-icloud-sync-db.txt
    test -s .omo/evidence/task-6-shufflenote-appstore-icloud-sync-pkg-sha256.txt
    test -s .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-sha256.txt
    /usr/bin/python3 - <<'PY'
import json
store=json.load(open('store.config.json'))
assert store['apple']['release']['automaticRelease'] is False
print('PASS manual release')
PY
    ```
  - [ ] If upload/submission required and credentials are present, run:
    ```bash
    IPA="$(find build/ios/appstore-export -maxdepth 1 -name '*.ipa' -print -quit)"
    VERSION="$(/usr/bin/python3 -c 'import json; print(json.load(open("app.json"))["expo"]["version"])')"
    BUILD="$(/usr/bin/python3 -c 'import json; print(json.load(open("app.json"))["expo"]["ios"]["buildNumber"])')"
    PKG="build/macos/ShuffleNoteMac-${VERSION}-${BUILD}-Production.pkg"
    SN_IPA_PATH="$IPA" FASTLANE_SKIP_UPDATE_CHECK=1 npm run fastlane:upload | tee .omo/evidence/task-11-shufflenote-appstore-icloud-sync-ios-upload.txt
    SN_PKG_PATH="$PKG" FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane mac upload | tee .omo/evidence/task-11-shufflenote-appstore-icloud-sync-mac-upload.txt
    SN_BUILD_NUMBER="$BUILD" SN_SKIP_METADATA=1 FASTLANE_SKIP_UPDATE_CHECK=1 npm run fastlane:submit-review | tee .omo/evidence/task-11-shufflenote-appstore-icloud-sync-ios-submit.txt
    SN_BUILD_NUMBER="$BUILD" SN_SKIP_METADATA=1 FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane mac submit_review | tee .omo/evidence/task-11-shufflenote-appstore-icloud-sync-mac-submit.txt
    ```
  - [ ] If credentials or ASC state block upload/submission, create:
    ```bash
    echo 'BLOCKED: App Store upload/submission requires credentials or App Store Connect state not available in this session' | tee .omo/evidence/task-11-shufflenote-appstore-icloud-sync-blocker.txt
    ```
  - [ ] Evidence contains either upload+submit logs for both platforms or a blocker file.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: verified artifacts are submitted or explicitly blocked
    Tool:     bash
    Steps:    bash -lc 'if test -f .omo/evidence/task-11-shufflenote-appstore-icloud-sync-blocker.txt; then grep -q "BLOCKED:" .omo/evidence/task-11-shufflenote-appstore-icloud-sync-blocker.txt; else test -s .omo/evidence/task-11-shufflenote-appstore-icloud-sync-ios-submit.txt && test -s .omo/evidence/task-11-shufflenote-appstore-icloud-sync-mac-submit.txt; fi'
    Expected: exit 0; no silent skip of upload/submission.
    Evidence: .omo/evidence/task-11-shufflenote-appstore-icloud-sync-blocker.txt

  Scenario: manual release remains enabled after submission
    Tool:     bash
    Steps:    bash -lc '/usr/bin/python3 - <<'"'"'PY'"'"'
import json
assert json.load(open("store.config.json"))["apple"]["release"]["automaticRelease"] is False
print("PASS manual release")
PY'
    Expected: exit 0; store config still uses manual release.
    Evidence: .omo/evidence/task-11-shufflenote-appstore-icloud-sync-manual-release.txt
  ```

  Commit: NO | Message: `chore(release): submit verified App Store builds` | Files: [.omo/evidence/task-11-*]

- [ ] 12. Cleanup fixtures, reconcile evidence, and commit

  What to do: Remove only `ulw-*` fixture Markdown files and DB rows created by Tasks 8-9 after evidence is captured, terminate app/test processes, remove temporary worktrees/apps, rerun targeted checks, inspect `git diff`, and create clean atomic commits. Commit source/test/config changes first, then optionally a docs/evidence commit if the branch policy wants plan/evidence tracked. Always include this plan path in final commit footer.
  Must NOT do: Do not delete non-`ulw-*` notes. Do not stage unrelated dirty files. Do not amend previous commits unless explicitly instructed.

  Parallelization: Can parallel: NO | Wave 3 | Blocks: [Final verification] | Blocked by: [8, 9, 10, 11]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `AGENTS.md:31` - commit messages should be imperative and grouped logically.
  - Pattern:  `AGENTS.md:36` - every task ends with a Git commit and message record.
  - Pattern:  `macos/Sources/ShuffleNoteMac/NoteStore.swift:258` - DB table names for cleanup.
  - Pattern:  `macos/Sources/ShuffleNoteMac/CloudDriveNoteSyncService.swift:58` - note file names are note IDs with `.md` extension.
  - API/Type: `fastlane/Fastfile:483` - manual release value must stay false.
  - Test:     `package.json:22` - TypeScript typecheck command.
  - Test:     `package.json:23` - iCloud Drive TS test command.
  - External: `https://www.conventionalcommits.org/en/v1.0.0/` - conventional commit format.

  Acceptance criteria (agent-executable only):
  - [ ] Cleanup only controlled fixtures:
    ```bash
    ICLOUD_NOTES_DIR="$HOME/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes"
    DB="$HOME/Library/Application Support/ShuffleNoteMac/shufflenote.db"
    test ! -d "$ICLOUD_NOTES_DIR" || find "$ICLOUD_NOTES_DIR" -maxdepth 1 -type f -name 'ulw-*.md' -print -delete | tee .omo/evidence/task-12-shufflenote-appstore-icloud-sync-cleanup-files.txt
    test ! -f "$DB" || /usr/bin/sqlite3 "$DB" "delete from notes where id like 'ulw-%'; delete from deleted_notes where id like 'ulw-%';"
    pkill -x ShuffleNote || true
    rm -rf .omo/tmp/ShuffleNote-C001.app .omo/worktrees/c002-red
    ```
  - [ ] Rerun final local checks:
    ```bash
    git diff --check | tee .omo/evidence/task-12-shufflenote-appstore-icloud-sync-diff-check.txt
    npm run typecheck | tee .omo/evidence/task-12-shufflenote-appstore-icloud-sync-typecheck.txt
    npm run test:icloud-drive | tee .omo/evidence/task-12-shufflenote-appstore-icloud-sync-icloud-drive-test.txt
    (cd macos && swift test --filter 'CloudDriveMarkdownCodecTests|NoteStoreCloudSyncTests|CloudDriveNoteSyncServiceTests|CloudNoteSyncTests') | tee .omo/evidence/task-12-shufflenote-appstore-icloud-sync-macos-tests.txt
    git status --short | tee .omo/evidence/task-12-shufflenote-appstore-icloud-sync-status.txt
    ```
  - [ ] Commit only relevant changed files. Example source/config commit:
    ```bash
    git add macos/Sources/ShuffleNoteMac/CloudDriveMarkdownCodec.swift macos/Sources/ShuffleNoteMac/NoteStore.swift macos/Tests/ShuffleNoteMacTests/CloudDriveMarkdownCodecTests.swift macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift app.json ios/ShuffleNote.xcodeproj/project.pbxproj ios/ShuffleNote/Info.plist .omo/plans/shufflenote-appstore-icloud-sync.md
    git diff --cached --check
    git commit -m "fix(sync): verify App Store iCloud Drive convergence" -m "Constraint: local Apple tooling only; App Store release remains manual." -m "Rejected: EAS build/submit | prohibited by project policy." -m "Confidence: high" -m "Scope-risk: broad" -m "Directive: keep iOS/macOS iCloud Drive Markdown contracts and build numbers aligned before future submissions." -m "Tested: see .omo/evidence/task-*.txt for C001/C002/C003 evidence." -m "Plan: .omo/plans/shufflenote-appstore-icloud-sync.md"
    ```

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: controlled fixtures removed without touching user notes
    Tool:     bash
    Steps:    bash -lc 'ICLOUD_NOTES_DIR="$HOME/Library/Mobile Documents/iCloud~com~whitehander~shufflenote/Documents/Notes"; test ! -d "$ICLOUD_NOTES_DIR" || ! find "$ICLOUD_NOTES_DIR" -maxdepth 1 -type f -name "ulw-*.md" | grep -q .'
    Expected: exit 0; no controlled fixture Markdown files remain.
    Evidence: .omo/evidence/task-12-shufflenote-appstore-icloud-sync-cleanup-files.txt

  Scenario: commit excludes unrelated dirty files
    Tool:     bash
    Steps:    bash -lc 'git show --name-only --format=fuller HEAD | tee .omo/evidence/task-12-shufflenote-appstore-icloud-sync-commit.txt && ! git show --name-only --format= HEAD | grep -Eq "^macos/.omo/|^\\.omo/ulw-loop/"'
    Expected: exit 0; latest commit exists and excludes unrelated existing `.omo/ulw-loop` and `macos/.omo` paths.
    Evidence: .omo/evidence/task-12-shufflenote-appstore-icloud-sync-commit.txt
  ```

  Commit: YES | Message: `fix(sync): verify App Store iCloud Drive convergence` | Files: [changed source/tests/config files, .omo/plans/shufflenote-appstore-icloud-sync.md]

## Final verification wave (MANDATORY - after all implementation tasks)
> Runs in PARALLEL. ALL must APPROVE. Surface results to the caller and wait for an explicit "okay" before declaring complete.
- [ ] F1. Plan compliance audit - every task done, every acceptance criterion met.
  Evidence command:
  ```bash
  ls .omo/evidence/task-*-shufflenote-appstore-icloud-sync* | sort | tee .omo/evidence/f1-plan-compliance.txt
  ```
- [ ] F2. Code quality review - diagnostics clean, idioms match, no dead code.
  Evidence command:
  ```bash
  git diff --check && npm run typecheck && npm run test:icloud-drive && (cd macos && swift test)
  ```
- [ ] F3. Real manual QA - every QA scenario executed with evidence captured.
  Evidence command:
  ```bash
  test -s .omo/evidence/task-8-shufflenote-appstore-icloud-sync-compare.json
  test -s .omo/evidence/task-9-shufflenote-appstore-icloud-sync-db.txt
  test -s .omo/evidence/task-6-shufflenote-appstore-icloud-sync-entitlements.plist
  test -s .omo/evidence/task-7-shufflenote-appstore-icloud-sync-ipa-entitlements.plist
  ```
- [ ] F4. Scope fidelity - nothing extra shipped beyond Must-Have, nothing Must-NOT-Have introduced.
  Evidence command:
  ```bash
  git show --stat --oneline HEAD
  git diff HEAD -- store.config.json app.json ios/ShuffleNote.xcodeproj/project.pbxproj ios/ShuffleNote/Info.plist macos/Sources/ShuffleNoteMac macos/Tests/ShuffleNoteMacTests
  ```

## Commit strategy
- One logical change per commit. Conventional Commits (`<type>(<scope>): <subject>` body + footer).
- Atomic: every commit builds and passes tests on its own.
- No "WIP" / "fix typo squash later" commits on the final branch - clean up before merge.
- Reference the plan file path in the final commit footer: `Plan: .omo/plans/shufflenote-appstore-icloud-sync.md`.

## Success criteria
- All Must-Have shipped; all QA scenarios pass with captured evidence; F1-F4 approved; commit history clean.
