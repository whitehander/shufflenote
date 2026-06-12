# Writing Save Independence And Location Picker

## TL;DR
> Summary:      Make writing drafts persist independently of new-note switching by flushing on content changes and app/screen transitions, then replace the passive bottom location badge with a native map selector button using confirm/cancel semantics.
> Deliverables:
> - Immediate/transition-safe writing draft persistence with RED->GREEN TypeScript tests
> - Bottom location button, map selector modal, current-location centering, arbitrary coordinate selection, confirm/cancel
> - Native/local verification commands for tests, typecheck, Expo doctor, iOS build/run, and simulator/device QA
> Effort:       Large
> Risk:         High - native map dependency plus save-lifecycle changes touch persistence, UI, AppState, and dirty worktree files

## Scope
### Must have
- Preserve existing unrelated dirty worktree changes. Current observed unrelated paths include `docs/app-store/**`, `fastlane/screenshots-macos/**`, `macos/Sources/ShuffleNoteMac/NoteStore.swift`, `.codex/`, prior `.omo/plans/*.md`, `.omo/ulw-loop/`, `docs/app-store/assets/screenshots/raw/macos/`, and screenshot scripts.
- Treat current related dirty files as user-owned starting context, not disposable work: `package.json`, `package-lock.json`, `src/hooks/useAutoSave.ts`, `src/hooks/autoSavePolicy.ts`, `src/hooks/__tests__/autoSavePolicy.test.ts`, `src/services/database.ts`, `src/store/useNotesStore.ts`, `src/features/writing/writingDraftPersistence.ts`, `src/features/writing/locationPickerState.ts`, and `src/features/writing/__tests__/*.test.ts`.
- Add explicit test scripts for the existing TypeScript self-running test pattern instead of introducing Jest.
- Save the latest non-blank writing draft whenever content changes, before new-note switching, before the writing screen unmounts/routes away, and when AppState moves from `active` to `inactive` or `background`.
- Keep interval autosave as a backup, but do not make correctness depend on the timer.
- Prevent duplicate inserts when immediate-save, timer-save, app transition, and new-note switching fire close together.
- Update existing notes when content/counts or selected coordinates change.
- Turn the bottom-left location display in `src/features/writing/screens/WritingScreen.tsx` into an accessible button with the same glass visual language.
- Open a native map-like selector with confirm and cancel. Confirm commits selected coordinates to the current draft; cancel leaves the committed draft coordinates unchanged.
- Center the selector on committed coordinates first, current location second, and a deterministic fallback coordinate third.
- Allow arbitrary point selection with map tap and/or draggable marker. Store the selected point in existing `Note.latitude` / `Note.longitude`.
- Use current-location auto positioning when permissions and platform allow it; degrade gracefully when denied/unavailable.
- Verify on local surfaces only. No EAS Build, EAS Submit, push, release, or production external deployment.

### Must NOT have (guardrails, anti-slop, scope boundaries)
- Do not revert, delete, reformat, or stage unrelated dirty files.
- Do not store polygons, radii, place IDs, address objects, or background location history. This feature stores one latitude/longitude point.
- Do not add background location permissions or background geolocation.
- Do not replace the app navigation structure with React Navigation modal routes.
- Do not introduce Jest, React Native Testing Library, Detox, Mapbox, MapLibre, `expo-maps` alpha, or another map provider unless `react-native-maps` is proven impossible by `npx expo-doctor` or native build.
- Do not rely on timer-only autosave for content-change correctness.
- Do not hide save failures by swallowing exceptions without preserving the draft in memory and surfacing recoverable state.
- Do not use EAS credentials or cloud builds for verification.
- Do not mix package managers. Based on `AGENTS.md:10` and current `package-lock.json`, use npm for this feature; do not mutate `pnpm-lock.yaml` unless the executor first receives explicit user approval.

## Verification strategy
> Zero human intervention - all verification is agent-executed.
- Test decision: TDD + existing TypeScript self-running test framework (`tsc` single-file compile + `node`), no Jest.
- QA policy: every task has agent-executed scenarios.
- Evidence: `.omo/evidence/task-<N>-<slug>.<ext>`
- RED evidence policy: before changing production files for each task, run the named new/expanded test against the pre-change implementation and capture failing output. If related dirty implementation already exists, capture RED without reverting user work by using a temporary clean worktree or by adding one new uncovered assertion first, then capture GREEN in the main worktree after implementation.
- Native/manual QA policy: user-facing RN behavior must be exercised through `computer-use` against the iOS Simulator or known local iPhone, plus a data check using `sqlite3` against the simulator app container when persistence is part of the criterion.

## Execution strategy
### Parallel execution waves
> Target 5-8 tasks per wave. <3 per wave (except final) = under-splitting.
> Extract shared dependencies as Wave-1 tasks to maximize parallelism.

Wave 1 (no dependencies):
- Task 1: Baseline dirty worktree, package manager, map dependency, and test scripts
- Task 2: Draft persistence model and coordinate-aware note update
- Task 3: AppState transition save policy and autosave hook hardening
- Task 4: Location picker state model

Wave 2 (after Wave 1):
- Task 5: WritingScreen save integration for content changes and transitions; depends [1, 2, 3]
- Task 6: Native map selector component; depends [1, 4]
- Task 7: Location button integration and selected-coordinate persistence; depends [2, 4, 5, 6]

Wave 3 (after Wave 2):
- Task 8: End-to-end local verification, evidence capture, and commit hygiene; depends [5, 7]

Critical path: Task 1 -> Task 2 -> Task 5 -> Task 7 -> Task 8

### Dependency matrix
| Task | Depends on | Blocks | Can parallelize with |
|------|------------|--------|----------------------|
| 1    | none       | 5, 6, 8 | 2, 3, 4 |
| 2    | none       | 5, 7   | 1, 3, 4 |
| 3    | none       | 5      | 1, 2, 4 |
| 4    | none       | 6, 7   | 1, 2, 3 |
| 5    | 1, 2, 3   | 7, 8   | 6 |
| 6    | 1, 4      | 7      | 5 |
| 7    | 2, 4, 5, 6 | 8     | none |
| 8    | 5, 7      | final  | F1, F2, F3, F4 after all tasks |

## Todos
> Implementation + Test = ONE task. Never separate.
> Every task MUST have: References + Acceptance Criteria + QA Scenarios + Commit.

- [ ] 1. Baseline dirty worktree, package manager, map dependency, and test scripts

  What to do: Record `git status --short` before touching files. Classify dirty files into unrelated vs related. Keep unrelated changes untouched and unstaged. Adopt npm as the executor package manager for this feature because `AGENTS.md` says `npm install`, `package-lock.json` currently exists, and `package.json:50` already contains `react-native-maps`. Add package scripts for the existing self-running tests: `test:auto-save-policy`, `test:writing-draft`, `test:location-picker`, and aggregate `test:writing`. Ensure scripts write build output under `.omo/ulw-loop/build/<name>` and do not require Jest. Verify `react-native-maps` is present in `package.json` and `package-lock.json`; if missing, run `npx expo install react-native-maps` and then `npm install --package-lock-only`. Do not update `pnpm-lock.yaml`.
  Must NOT do: Do not stage unrelated dirty paths. Do not remove `pnpm-lock.yaml`. Do not create a new test framework. Do not run EAS.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [5, 6, 8] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `package.json:5` - scripts live here; existing `test:icloud-drive` shows the single-file `tsc` + `node` pattern.
  - Pattern:  `package.json:22` - existing `npm run typecheck`.
  - Pattern:  `package.json:23` - copy the test command style, output directory pattern, and `--module commonjs --target es2022 --skipLibCheck --strict` flags.
  - Pattern:  `package.json:50` - current dirty dependency entry for `react-native-maps`.
  - Pattern:  `package-lock.json:7` - current npm lock root package dependency list.
  - Pattern:  `pnpm-lock.yaml:1` - existing tracked pnpm lock; leave unchanged unless user explicitly approves switching package managers.
  - External: `https://docs.expo.dev/workflow/using-libraries/` - Expo-compatible dependency installation uses Expo install/version matching.
  - External: `https://github.com/react-native-maps/react-native-maps/blob/master/docs/mapview.md` - map component package selected for this plan.

  Acceptance criteria (agent-executable only):
  - [ ] `git status --short > .omo/evidence/task-1-baseline-status.txt` captures the starting dirty worktree.
  - [ ] `node -e "const p=require('./package.json'); for (const s of ['test:auto-save-policy','test:writing-draft','test:location-picker','test:writing']) if (!p.scripts[s]) throw new Error('missing '+s); console.log('PASS writing test scripts present')"` exits 0.
  - [ ] `node -e "const p=require('./package.json'); if (!p.dependencies['react-native-maps']) throw new Error('react-native-maps missing'); console.log('PASS react-native-maps dependency present')"` exits 0.
  - [ ] `git diff --name-only | rg -v '^(package.json|package-lock.json|src/)' > .omo/evidence/task-1-unrelated-diff.txt` shows only pre-existing unrelated paths; no executor edits outside allowed related files are introduced.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: package scripts and dependency are discoverable
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && node -e "const p=require('./package.json'); console.log(JSON.stringify({scripts:Object.keys(p.scripts).filter((s)=>s.startsWith('test:')), map:p.dependencies['react-native-maps']}, null, 2))" 2>&1 | tee .omo/evidence/task-1-package-baseline.json
    Expected: Output JSON includes test:auto-save-policy, test:writing-draft, test:location-picker, test:writing, and a non-empty react-native-maps version.
    Evidence: .omo/evidence/task-1-package-baseline.json

  Scenario: package manager guard catches pnpm lock mutation
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && git diff --name-only -- pnpm-lock.yaml 2>&1 | tee .omo/evidence/task-1-pnpm-lock-guard.txt
    Expected: Output is empty. If non-empty, stop and remove the executor's pnpm-lock mutation before continuing.
    Evidence: .omo/evidence/task-1-pnpm-lock-guard.txt
  ```

  Commit: YES | Message: `build(writing): add map dependency and writing test scripts` | Files: [`package.json`, `package-lock.json`]

- [ ] 2. Draft persistence model and coordinate-aware note update

  What to do: Finish or adapt the existing related dirty files so persistence is testable outside React. Use `src/features/writing/writingDraftPersistence.ts` as the source of truth for deciding add/update/skip. It must return the persisted id, identify whether it wrote, update existing notes when content/counts change, update existing note coordinates when selected coordinates change, skip blank fresh drafts, and prevent duplicate fresh inserts once a note id has been returned. Wire `useNotesStore.updateNote` and `database.updateNoteContent` to accept optional coordinates while preserving existing coordinates when no coordinates are passed.
  Must NOT do: Do not make `database.updateNoteContent` clear existing coordinates when `coords` is omitted. Do not change the `Note` schema beyond existing `latitude`/`longitude`. Do not add async persistence unless every caller awaits or guards it.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [5, 7] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/features/writing/writingDraftPersistence.ts:27` - current dirty helper already contains `persistWritingDraft`.
  - Pattern:  `src/features/writing/__tests__/writingDraftPersistence.test.ts:38` - existing self-running test table for draft persistence.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:75` - inline persistence logic to replace with the tested helper.
  - API/Type: `src/store/useNotesStore.ts:52` - `addNote` already accepts optional coordinates.
  - API/Type: `src/store/useNotesStore.ts:54` - dirty `updateNote` signature currently accepts optional coordinates.
  - Pattern:  `src/store/useNotesStore.ts:100` - `addNote` writes coordinates on insert.
  - Pattern:  `src/store/useNotesStore.ts:128` - dirty `updateNote` path must update content/counts/coordinates consistently.
  - Pattern:  `src/services/database.ts:170` - dirty `updateNoteContent` SQL must preserve coordinates when omitted and write them when provided.
  - API/Type: `src/types/note.ts:1` - existing `Note.latitude` / `Note.longitude` fields.
  - Test:     `src/services/__tests__/iCloudDrive.test.ts:36` - assertion style for self-running tests.

  Acceptance criteria (agent-executable only):
  - [ ] RED: before production changes for this task, `npm run test:writing-draft 2>&1 | tee .omo/evidence/task-2-writing-draft-red.log` exits non-zero and includes the new failing assertion name.
  - [ ] GREEN: `npm run test:writing-draft 2>&1 | tee .omo/evidence/task-2-writing-draft-green.log` exits 0 and prints PASS for `persists dirty fresh draft on content change before timer`, `updates existing dirty draft on transition`, `updates existing note location when selected location changes`, `skips blank fresh draft so empty screen transition does not create a note`, and a new duplicate-insert guard test.
  - [ ] `npm run typecheck 2>&1 | tee .omo/evidence/task-2-typecheck.log` exits 0.
  - [ ] `rg -n "updateNoteContent\\(id, content, counts, coords" src/store/useNotesStore.ts` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: dirty fresh draft persists once
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run test:writing-draft 2>&1 | tee .omo/evidence/task-2-dirty-fresh-draft.log
    Expected: Command exits 0 and output contains PASS persists dirty fresh draft on content change before timer.
    Evidence: .omo/evidence/task-2-dirty-fresh-draft.log

  Scenario: existing note location changes update coordinates without inserting
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run test:writing-draft 2>&1 | tee .omo/evidence/task-2-existing-location-update.log
    Expected: Command exits 0 and output contains PASS updates existing note location when selected location changes.
    Evidence: .omo/evidence/task-2-existing-location-update.log
  ```

  Commit: YES | Message: `feat(writing): persist drafts with selected coordinates` | Files: [`src/features/writing/writingDraftPersistence.ts`, `src/features/writing/__tests__/writingDraftPersistence.test.ts`, `src/store/useNotesStore.ts`, `src/services/database.ts`]

- [ ] 3. AppState transition save policy and autosave hook hardening

  What to do: Finish or adapt `src/hooks/autoSavePolicy.ts` and `src/hooks/useAutoSave.ts` so `active -> inactive/background` calls the current save callback before the app leaves the foreground, while `background/inactive -> active` restarts the timer without writing a stale draft. Add an in-flight guard or latest-promise guard in `useAutoSave` or the writing saver so overlapping timer/AppState/new-note saves do not duplicate inserts. Keep `restart()` semantics for typing and interval backup.
  Must NOT do: Do not save on `background -> active` just because the app resumed. Do not let disabled autosave call `onSave`. Do not suppress save callback errors silently.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [5] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/hooks/autoSavePolicy.ts:3` - current dirty pure policy.
  - Test:     `src/hooks/__tests__/autoSavePolicy.test.ts:14` - current self-running tests.
  - Pattern:  `src/hooks/useAutoSave.ts:12` - hook entry point.
  - Pattern:  `src/hooks/useAutoSave.ts:46` - AppState listener currently handles transition save and active restart.
  - Pattern:  `src/hooks/useAutoSave.ts:35` - interval callback currently fires `onSaveRef.current()`.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:112` - WritingScreen passes `handlePersist` into `useAutoSave`.
  - External: `https://reactnative.dev/docs/appstate` - AppState statuses and event contract.

  Acceptance criteria (agent-executable only):
  - [ ] RED: before production changes for this task, `npm run test:auto-save-policy 2>&1 | tee .omo/evidence/task-3-auto-save-policy-red.log` exits non-zero and includes the new disabled/overlap assertion.
  - [ ] GREEN: `npm run test:auto-save-policy 2>&1 | tee .omo/evidence/task-3-auto-save-policy-green.log` exits 0 and prints PASS for `saves active draft before app leaves foreground`, `does not save when app only returns active`, and a new disabled/overlap guard test.
  - [ ] `npm run typecheck 2>&1 | tee .omo/evidence/task-3-typecheck.log` exits 0.
  - [ ] Static check: `rg -n "shouldSaveOnAppStateChange\\(appState\\.current, nextState\\)" src/hooks/useAutoSave.ts` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: app foreground exit triggers save policy
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run test:auto-save-policy 2>&1 | tee .omo/evidence/task-3-foreground-exit-policy.log
    Expected: Command exits 0 and output contains PASS saves active draft before app leaves foreground.
    Evidence: .omo/evidence/task-3-foreground-exit-policy.log

  Scenario: app resume only restarts timer
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run test:auto-save-policy 2>&1 | tee .omo/evidence/task-3-resume-policy.log
    Expected: Command exits 0 and output contains PASS does not save when app only returns active.
    Evidence: .omo/evidence/task-3-resume-policy.log
  ```

  Commit: YES | Message: `feat(writing): flush autosave before app backgrounding` | Files: [`src/hooks/autoSavePolicy.ts`, `src/hooks/__tests__/autoSavePolicy.test.ts`, `src/hooks/useAutoSave.ts`]

- [ ] 4. Location picker state model

  What to do: Finish or adapt `src/features/writing/locationPickerState.ts` so the map selector has deterministic, testable state transitions: initial region prefers committed coordinates, then current coordinates, then fallback; map press updates only the selected coordinates; current-location action recenters and selects current coordinates; cancel returns committed coordinates; confirm returns selected coordinates. Add tests for fallback behavior and map tap not committing until confirm.
  Must NOT do: Do not call `expo-location` or `react-native-maps` inside this pure state file. Do not store labels here; keep geocoding/labels in the screen or location service layer.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6, 7] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/features/writing/locationPickerState.ts:33` - current dirty `createLocationPickerState`.
  - Pattern:  `src/features/writing/locationPickerState.ts:46` - current dirty map-coordinate selection helper.
  - Pattern:  `src/features/writing/locationPickerState.ts:60` - current dirty cancel/confirm helpers.
  - Test:     `src/features/writing/__tests__/locationPickerState.test.ts:20` - current self-running picker state tests.
  - API/Type: `src/services/location.ts:4` - canonical `Coordinates` type.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:435` - coordinate fallback label formatting.

  Acceptance criteria (agent-executable only):
  - [ ] RED: before production changes for this task, `npm run test:location-picker 2>&1 | tee .omo/evidence/task-4-location-picker-red.log` exits non-zero and includes a new fallback or map-tap assertion.
  - [ ] GREEN: `npm run test:location-picker 2>&1 | tee .omo/evidence/task-4-location-picker-green.log` exits 0 and prints PASS for committed cancel/confirm, current-location auto positioning, fallback initialization, and map-tap selection.
  - [ ] `npm run typecheck 2>&1 | tee .omo/evidence/task-4-typecheck.log` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: cancel preserves committed coordinates
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run test:location-picker 2>&1 | tee .omo/evidence/task-4-cancel-confirm.log
    Expected: Command exits 0 and output contains PASS keeps committed coordinates on cancel and applies selected coordinates on confirm.
    Evidence: .omo/evidence/task-4-cancel-confirm.log

  Scenario: denied current location falls back deterministically
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run test:location-picker 2>&1 | tee .omo/evidence/task-4-fallback.log
    Expected: Command exits 0 and output contains PASS for fallback initialization when committed/current coordinates are absent.
    Evidence: .omo/evidence/task-4-fallback.log
  ```

  Commit: YES | Message: `feat(writing): model location picker confirmation state` | Files: [`src/features/writing/locationPickerState.ts`, `src/features/writing/__tests__/locationPickerState.test.ts`]

- [ ] 5. WritingScreen save integration for content changes and transitions

  What to do: Replace inline persistence in `src/features/writing/screens/WritingScreen.tsx` with the tested persistence helper from Task 2. Add a small testable coordinator/helper only if needed to keep `WritingScreen` under control; otherwise keep the integration local. On every text change, update `latestDraftRef`, persist the latest snapshot immediately, set `persistedNoteId` when a fresh note is created, then restart the timer. Before `clearDraft()` in `handleStartNewNote`, synchronously flush the latest snapshot and only clear after the save path returns. On unmount cleanup, AppState foreground exit, and route/screen transitions, flush `latestDraftRef.current` without relying on timer. When loading an existing note, seed coordinates from the note if present instead of replacing them with current GPS coordinates.
  Must NOT do: Do not clear the draft before the save path has had a chance to capture the latest snapshot. Do not duplicate fresh notes from content-change + new-note races. Do not overwrite an existing note's selected coordinates with current GPS unless the user confirms a new selection.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [7, 8] | Blocked by: [1, 2, 3]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:75` - inline `persistDraft` to replace.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:108` - `handlePersist` currently uses React state, not always the latest ref.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:134` - new-note switch currently calls `void handlePersist(); clearDraft();`.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:161` - editing-note load path must preserve stored coordinates.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:214` - unmount cleanup save.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:245` - text-change handler currently restarts timer only.
  - Pattern:  `src/hooks/useAutoSave.ts:46` - AppState transition save hook from Task 3.
  - API/Type: `src/features/writing/writingDraftPersistence.ts:27` - persistence helper from Task 2.
  - Test:     `src/features/writing/__tests__/writingDraftPersistence.test.ts:40` - immediate content-change behavior should already be covered.
  - Test:     Add or extend `src/features/writing/__tests__/writingSaveFlow.test.ts` if a coordinator/helper is introduced.

  Acceptance criteria (agent-executable only):
  - [ ] RED: before editing `WritingScreen`, add/extend a test proving content-change immediate save or new-note flush ordering, then run `npm run test:writing 2>&1 | tee .omo/evidence/task-5-writing-red.log`; it must fail for the pre-integration implementation.
  - [ ] GREEN: `npm run test:writing 2>&1 | tee .omo/evidence/task-5-writing-green.log` exits 0.
  - [ ] `npm run typecheck 2>&1 | tee .omo/evidence/task-5-typecheck.log` exits 0.
  - [ ] `rg -n "persistWritingDraft" src/features/writing/screens/WritingScreen.tsx` exits 0.
  - [ ] `rg -n "void handlePersist\\(\\);\\s*clearDraft" src/features/writing/screens/WritingScreen.tsx` exits non-zero, proving the old fire-and-clear ordering is gone.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: content change saves before timer
    Tool:     computer-use + bash
    Steps:    Run `mkdir -p .omo/evidence && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer npx expo run:ios --simulator "iPhone 16 Pro" 2>&1 | tee .omo/evidence/task-5-ios-run.log`; with computer-use, focus the writing editor, type `ULW immediate save task 5`, wait 1 second, do not tap New Note; then run `APP_CONTAINER=$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl get_app_container booted com.whitehander.shufflenote data); DB=$(find "$APP_CONTAINER" -name shufflenote.db -print -quit); sqlite3 "$DB" "select count(*) from notes where content like '%ULW immediate save task 5%';" 2>&1 | tee .omo/evidence/task-5-immediate-db.log`.
    Expected: DB query prints `1` without waiting for the configured autosave interval.
    Evidence: .omo/evidence/task-5-ios-run.log and .omo/evidence/task-5-immediate-db.log

  Scenario: new-note switch does not lose previous draft
    Tool:     computer-use + bash
    Steps:    In the same simulator session, type `ULW switch save task 5`, immediately tap the New Note top-bar action, then run `APP_CONTAINER=$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl get_app_container booted com.whitehander.shufflenote data); DB=$(find "$APP_CONTAINER" -name shufflenote.db -print -quit); sqlite3 "$DB" "select count(*) from notes where content like '%ULW switch save task 5%';" 2>&1 | tee .omo/evidence/task-5-switch-db.log`.
    Expected: DB query prints `1`; the writing editor is blank after the New Note action.
    Evidence: .omo/evidence/task-5-switch-db.log and .omo/evidence/task-5-switch-screen.png
  ```

  Commit: YES | Message: `feat(writing): save drafts independently of note switching` | Files: [`src/features/writing/screens/WritingScreen.tsx`, `src/features/writing/writingDraftPersistence.ts`, `src/features/writing/__tests__/writingDraftPersistence.test.ts`, optional `src/features/writing/writingSaveFlow.ts`, optional `src/features/writing/__tests__/writingSaveFlow.test.ts`]

- [ ] 6. Native map selector component

  What to do: Add a focused writing feature component, recommended path `src/features/writing/components/LocationPickerModal.tsx`, using `react-native` `Modal` plus `react-native-maps` `MapView` and `Marker`. It opens over the writing screen, initializes from Task 4 state, shows a marker at selected coordinates, supports map tap and draggable marker selection, has Cancel and Confirm buttons, and includes a current-location button that recenters/selects current coordinates when available. Add web/native guard: on web or unsupported map runtime, render a non-crashing fallback panel with coordinates and disabled map-selection copy. Keep visual style aligned with `GlassSurface`/theme; avoid page-level card nesting. Add accessibility labels for the location button, picker title, map, current-location action, cancel, and confirm.
  Must NOT do: Do not add a second map dependency. Do not use `expo-maps` alpha. Do not request background location. Do not make the modal own persistence; it should emit selected coordinates to WritingScreen.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [7] | Blocked by: [1, 4]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/components/GlassSurface.tsx:29` - glass wrapper API and fallback behavior.
  - Pattern:  `src/theme/background.ts:40` - theme color tokens for fallback surfaces.
  - Pattern:  `src/features/settings/screens/SettingsScreen.tsx:71` - existing `GlassSurface` + `Pressable` button style.
  - Pattern:  `src/features/settings/screens/SettingsScreen.tsx:479` - existing action button layout and disabled handling.
  - API/Type: `src/features/writing/locationPickerState.ts:8` - state model from Task 4.
  - API/Type: `src/services/location.ts:17` - current position helper.
  - External: `https://github.com/react-native-maps/react-native-maps/blob/master/docs/mapview.md` - `MapView`, `initialRegion`, `onPress`, `showsUserLocation`.
  - External: `https://github.com/react-native-maps/react-native-maps/blob/master/docs/marker.md` - draggable `Marker` and `onDragEnd` event shape.
  - External: `https://docs.expo.dev/versions/latest/sdk/location/` - foreground permission/current location/reverse geocoding behavior.

  Acceptance criteria (agent-executable only):
  - [ ] RED: before component implementation, add a state-level test for map tap/current-location behavior if not already present and capture failure with `npm run test:location-picker 2>&1 | tee .omo/evidence/task-6-location-picker-red.log`.
  - [ ] GREEN: `npm run test:location-picker 2>&1 | tee .omo/evidence/task-6-location-picker-green.log` exits 0.
  - [ ] `npm run typecheck 2>&1 | tee .omo/evidence/task-6-typecheck.log` exits 0.
  - [ ] `npx expo-doctor 2>&1 | tee .omo/evidence/task-6-expo-doctor.log` exits 0 or has only unrelated known warnings recorded in the evidence.
  - [ ] `rg -n "from 'react-native-maps'|from \"react-native-maps\"" src/features/writing/components/LocationPickerModal.tsx` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: native map component builds in Expo project
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run typecheck 2>&1 | tee .omo/evidence/task-6-typecheck.log && npx expo-doctor 2>&1 | tee .omo/evidence/task-6-expo-doctor.log
    Expected: Typecheck exits 0; Expo doctor exits 0 or records only unrelated pre-existing warnings.
    Evidence: .omo/evidence/task-6-typecheck.log and .omo/evidence/task-6-expo-doctor.log

  Scenario: map selector fallback does not break web import
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && npm run typecheck 2>&1 | tee .omo/evidence/task-6-web-safe-typecheck.log
    Expected: Typecheck exits 0 with no `react-native-maps` import/type errors on shared source.
    Evidence: .omo/evidence/task-6-web-safe-typecheck.log
  ```

  Commit: YES | Message: `feat(writing): add map location picker modal` | Files: [`src/features/writing/components/LocationPickerModal.tsx`, `src/features/writing/locationPickerState.ts`, `src/features/writing/__tests__/locationPickerState.test.ts`, optional platform shim files]

- [ ] 7. Location button integration and selected-coordinate persistence

  What to do: In `WritingScreen`, replace the bottom-left passive `GlassSurface` location badge with an accessible `Pressable` button that opens `LocationPickerModal`. Seed the modal from the current draft's committed coords, the current GPS coords from `getCurrentPosition`, or fallback. On Confirm, set draft coords, update the location label with `reverseGeocodeShort` or `formatLocationLabel`, and immediately persist the latest draft so existing/new notes store the selected point. On Cancel, close the modal without changing coords, label, or persistence. Add i18n strings for Korean and English: picker title, cancel, confirm, use current location, current unavailable, location button accessibility label, and selected coordinate fallback. Keep the character/word counter layout stable.
  Must NOT do: Do not trigger location permission prompts until the picker opens or current-location centering is needed. Do not overwrite selected coords with GPS after user has confirmed another point. Do not create a note from selecting a location alone when content is blank.

  Parallelization: Can parallel: NO | Wave 2 | Blocks: [8] | Blocked by: [2, 4, 5, 6]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:220` - current automatic GPS label effect.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:308` - bottom-left passive badge to convert to button.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:314` - current `📍 {locationLabel}` display.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:372` - bottom-left badge styles to preserve/adapt.
  - Pattern:  `src/features/writing/screens/WritingScreen.tsx:435` - coordinate label fallback helper.
  - API/Type: `src/features/writing/components/LocationPickerModal.tsx` - modal from Task 6.
  - API/Type: `src/features/writing/writingDraftPersistence.ts:27` - persist helper from Task 2.
  - API/Type: `src/services/location.ts:59` - short reverse geocode helper and error tokens.
  - Pattern:  `src/i18n/index.ts:30` - Korean writing location strings.
  - Pattern:  `src/i18n/index.ts:195` - English writing location strings.

  Acceptance criteria (agent-executable only):
  - [ ] RED: before integration, add/extend a pure save-flow or picker test proving cancel does not persist and confirm persists selected coordinates; capture failure with `npm run test:writing 2>&1 | tee .omo/evidence/task-7-writing-red.log`.
  - [ ] GREEN: `npm run test:writing 2>&1 | tee .omo/evidence/task-7-writing-green.log` exits 0.
  - [ ] `npm run typecheck 2>&1 | tee .omo/evidence/task-7-typecheck.log` exits 0.
  - [ ] `rg -n "accessibilityRole=\"button\"|accessibilityRole='button'" src/features/writing/screens/WritingScreen.tsx` exits 0.
  - [ ] `rg -n "LocationPickerModal" src/features/writing/screens/WritingScreen.tsx` exits 0.
  - [ ] `rg -n "locationPicker|useCurrent|confirm|cancel" src/i18n/index.ts` exits 0.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: cancel leaves location unchanged
    Tool:     computer-use + bash
    Steps:    Run `mkdir -p .omo/evidence && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer npx expo run:ios --simulator "iPhone 16 Pro" 2>&1 | tee .omo/evidence/task-7-ios-run.log`; with computer-use, tap the bottom-left location button, tap a visible point on the map away from the marker, tap Cancel, capture screenshot via `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl io booted screenshot .omo/evidence/task-7-cancel.png`; then run `APP_CONTAINER=$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl get_app_container booted com.whitehander.shufflenote data); DB=$(find "$APP_CONTAINER" -name shufflenote.db -print -quit); sqlite3 "$DB" "select latitude, longitude from notes order by updatedAt desc limit 1;" 2>&1 | tee .omo/evidence/task-7-cancel-db.log`.
    Expected: Modal closes; visible location label remains the pre-open value; DB coordinates for the current note are unchanged from before the cancel action.
    Evidence: .omo/evidence/task-7-cancel.png and .omo/evidence/task-7-cancel-db.log

  Scenario: confirm writes selected arbitrary point
    Tool:     computer-use + bash
    Steps:    With the same simulator, type `ULW map confirm task 7`, tap the location button, tap an arbitrary map point, tap Confirm, capture screenshot via `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl io booted screenshot .omo/evidence/task-7-confirm.png`; then run `APP_CONTAINER=$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl get_app_container booted com.whitehander.shufflenote data); DB=$(find "$APP_CONTAINER" -name shufflenote.db -print -quit); sqlite3 "$DB" "select count(*) from notes where content like '%ULW map confirm task 7%' and latitude is not null and longitude is not null;" 2>&1 | tee .omo/evidence/task-7-confirm-db.log`.
    Expected: Screenshot shows the modal closed and the bottom-left location label changed to the selected location/fallback coordinate label; DB query prints `1`.
    Evidence: .omo/evidence/task-7-confirm.png and .omo/evidence/task-7-confirm-db.log
  ```

  Commit: YES | Message: `feat(writing): choose note location from bottom button` | Files: [`src/features/writing/screens/WritingScreen.tsx`, `src/features/writing/components/LocationPickerModal.tsx`, `src/i18n/index.ts`, optional `src/features/writing/__tests__/writingSaveFlow.test.ts`]

- [ ] 8. End-to-end local verification, evidence capture, and commit hygiene

  What to do: Run the full focused verification suite and native local smoke after all implementation tasks. Confirm commits are atomic and contain only their declared files. Capture RED/GREEN logs, typecheck, Expo doctor, iOS build/run, simulator screenshots, and DB queries. Clean up temporary worktrees, tmux sessions, and background Expo processes. Prepare final handoff with commit SHAs and evidence paths; do not push.
  Must NOT do: Do not declare complete from tests alone. Do not leave Expo Metro/tmux sessions running. Do not stage unrelated dirty files.

  Parallelization: Can parallel: NO | Wave 3 | Blocks: [final] | Blocked by: [5, 7]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `package.json:22` - typecheck command.
  - Pattern:  `package.json:23` - existing iCloud Drive test must remain green.
  - Pattern:  `AGENTS.md:16` - `npx expo-doctor` is required before shipping.
  - Pattern:  `AGENTS.md:23` - no EAS Build/Submit/Credentials unless explicitly overridden.
  - Pattern:  `AGENTS.md:28` - known local iPhone Release flow if simulator is insufficient.
  - API/Type: `src/constants/index.ts:3` - database filename `shufflenote.db` for simulator persistence checks.
  - External: `https://docs.expo.dev/versions/latest/sdk/location/` - permission/current-location caveats.
  - External: `https://github.com/react-native-maps/react-native-maps/blob/master/docs/mapview.md` - map tap behavior.

  Acceptance criteria (agent-executable only):
  - [ ] `npm run test:writing 2>&1 | tee .omo/evidence/task-8-test-writing.log` exits 0.
  - [ ] `npm run test:icloud-drive 2>&1 | tee .omo/evidence/task-8-test-icloud-drive.log` exits 0.
  - [ ] `npm run typecheck 2>&1 | tee .omo/evidence/task-8-typecheck.log` exits 0.
  - [ ] `npx expo-doctor 2>&1 | tee .omo/evidence/task-8-expo-doctor.log` exits 0 or records only unrelated known warnings.
  - [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer npx expo run:ios --simulator "iPhone 16 Pro" 2>&1 | tee .omo/evidence/task-8-ios-run.log` exits 0.
  - [ ] `git status --short 2>&1 | tee .omo/evidence/task-8-final-status.txt` shows no unrelated executor-added changes staged for this feature.
  - [ ] `git log --oneline --max-count=8 2>&1 | tee .omo/evidence/task-8-commits.txt` shows atomic Conventional Commits for tasks 1-7 with `Plan: .omo/plans/writing-save-location-picker.md` in the final commit footer.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: full save and map user flow on iOS Simulator
    Tool:     computer-use + bash
    Steps:    Run `mkdir -p .omo/evidence && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer npx expo run:ios --simulator "iPhone 16 Pro" 2>&1 | tee .omo/evidence/task-8-ios-run.log`; with computer-use, type `ULW final flow task 8`, tap the location button, tap an arbitrary map point, tap Confirm, immediately tap New Note, background the app with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl ui booted home`, relaunch with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl launch booted com.whitehander.shufflenote`, capture screenshot via `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl io booted screenshot .omo/evidence/task-8-final-flow.png`; then run `APP_CONTAINER=$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl get_app_container booted com.whitehander.shufflenote data); DB=$(find "$APP_CONTAINER" -name shufflenote.db -print -quit); sqlite3 "$DB" "select count(*) from notes where content like '%ULW final flow task 8%' and latitude is not null and longitude is not null;" 2>&1 | tee .omo/evidence/task-8-final-flow-db.log`.
    Expected: App relaunches; saved note exists once; saved note has non-null latitude and longitude; editor is ready for a new blank note.
    Evidence: .omo/evidence/task-8-final-flow.png and .omo/evidence/task-8-final-flow-db.log

  Scenario: permission/current-location failure still allows manual selection
    Tool:     computer-use + bash
    Steps:    Reset simulator privacy with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl privacy booted reset location com.whitehander.shufflenote 2>&1 | tee .omo/evidence/task-8-privacy-reset.log`; launch app, deny location permission when prompted, tap location button, verify picker opens with fallback region, tap a map point, tap Confirm, then run `APP_CONTAINER=$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl get_app_container booted com.whitehander.shufflenote data); DB=$(find "$APP_CONTAINER" -name shufflenote.db -print -quit); sqlite3 "$DB" "select count(*) from notes where latitude is not null and longitude is not null;" 2>&1 | tee .omo/evidence/task-8-denied-manual-db.log`.
    Expected: Denied current location does not crash or block manual map selection; DB query returns a positive count after confirm.
    Evidence: .omo/evidence/task-8-privacy-reset.log and .omo/evidence/task-8-denied-manual-db.log
  ```

  Commit: YES | Message: `chore(writing): verify save and location picker flow` | Files: [`no production files unless verification fixes are required`]

## Final verification wave (MANDATORY - after all implementation tasks)
> Runs in PARALLEL. ALL must APPROVE. Surface results to the caller and wait for an explicit "okay" before declaring complete.
- [ ] F1. Plan compliance audit - every task done, every acceptance criterion met, every RED and GREEN evidence file present.
- [ ] F2. Code quality review - diagnostics clean, idioms match existing TypeScript/React Native style, no dead code, no unnecessary abstractions, no unrelated staged files.
- [ ] F3. Real manual QA - every computer-use and bash QA scenario executed with screenshots/logs under `.omo/evidence/`.
- [ ] F4. Scope fidelity - actual map selector stores one coordinate only, no background location, no EAS, no unrelated work, no package-manager drift.

## Commit strategy
- One logical change per commit. Conventional Commits (`<type>(<scope>): <subject>` body + footer).
- Atomic: every commit builds and passes its focused tests on its own.
- No "WIP" / "fix typo squash later" commits on the final branch - clean up before merge.
- Do not commit unrelated dirty files.
- Use npm for this feature's dependency/script changes; leave `pnpm-lock.yaml` untouched unless the user explicitly approves a package-manager switch.
- Reference the plan file path in the final commit footer: `Plan: .omo/plans/writing-save-location-picker.md`.

## Success criteria
- All Must-Have shipped.
- Every production change had a RED test captured before implementation and a GREEN run afterward.
- `npm run test:writing`, `npm run test:icloud-drive`, `npm run typecheck`, `npx expo-doctor`, and local iOS build/run all pass with evidence.
- Manual simulator QA proves immediate content save, new-note switch save, AppState transition save, location cancel, location confirm, denied-current-location fallback, and persisted non-null coordinates.
- F1-F4 approved.
- Commit history is clean and excludes unrelated existing worktree changes.
