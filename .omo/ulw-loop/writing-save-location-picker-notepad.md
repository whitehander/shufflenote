# Writing Save + Location Picker ULW Notepad

## Skills Survey

- `omo:ulw-loop`: user requested `ulw`; use evidence ledger style, RED/GREEN, manual QA, reviewer.
- `omo:programming`: TypeScript/TSX production edits require strict TypeScript and TDD.
- `expo:building-native-ui`: Expo React Native UI, native location/map interaction.
- `expo:native-data-fetching`: not used; no network/data fetching beyond existing native location service.
- `build-ios-apps:*`: maybe used only if final simulator/device QA requires Xcode tooling.
- `agentmemory:*`: not used; no prior-session context needed beyond local files.
- `github:*`, `gmail:*`, `notion:*`, `canva:*`, `cloudflare:*`, `documents:*`, `presentations:*`, `spreadsheets:*`: not applicable to local app feature.

## Scope Size

- Distinct surfaces: writing screen editor/save lifecycle; bottom location control; map/location selector; notes store/database persistence; adjacent shuffle/all-notes display.
- Expected files: 6-10 TypeScript/JSON files plus package/lock if map dependency is added.
- Non-trivial: yes. Plan agent spawned as `019eb503-056b-7b42-921b-ef93e6727c63`.

## Binding Success Criteria

Deliverable: Writing screen saves changed content continuously independent of new-note switching, and the bottom location indicator becomes a button that opens a map selector with confirm/cancel, arbitrary selection, and current-location auto-centering.

### Scenario C1 - Content Change Save

- User scenario: type into a fresh note, then navigate away or background the app before the autosave timer fires; the note exists in persisted state.
- Automated test: `src/features/writing/__tests__/writingDraftPersistence.test.ts` test id `persists dirty fresh draft on content change before timer`.
- Manual QA channel: tmux. Invocation: start Expo/web or a harness command that drives the public helper and records insert/update calls. PASS iff captured transcript shows one inserted note with changed content before timer.
- RED evidence: pending.
- GREEN evidence: pending.
- Surface artifact: pending.

### Scenario C2 - Existing Note Screen Transition Save

- User scenario: open an existing note, edit content, switch away; existing note is updated rather than a new note being created.
- Automated test: `src/features/writing/__tests__/writingDraftPersistence.test.ts` test id `updates existing dirty draft on transition`.
- Manual QA channel: tmux. Invocation: harness edits existing draft and triggers transition save. PASS iff transcript shows update call for the existing id and zero add calls.
- RED evidence: pending.
- GREEN evidence: pending.
- Surface artifact: pending.

### Scenario C3 - Location Picker Confirm/Cancel

- User scenario: tap the bottom location button, select a point on the map, cancel leaves the old coordinates; select again and confirm changes coordinates and label.
- Automated test: `src/features/writing/__tests__/locationPickerState.test.ts` test id `keeps committed coordinates on cancel and applies selected coordinates on confirm`.
- Manual QA channel: computer-use or simulator screenshot if available; fallback tmux state harness only if native GUI is unavailable. PASS iff before/cancel/confirm states show old coordinate preserved then new coordinate applied.
- RED evidence: pending.
- GREEN evidence: pending.
- Surface artifact: pending.

### Scenario C4 - Current Location Auto Center

- User scenario: open picker and tap current-location control; map centers on current coordinates and selected marker moves there.
- Automated test: `src/features/writing/__tests__/locationPickerState.test.ts` test id `selects current location for auto map positioning`.
- Manual QA channel: computer-use/simulator if available; fallback tmux state harness. PASS iff selected coordinate equals mocked current coordinate and label resolves.
- RED evidence: pending.
- GREEN evidence: pending.
- Surface artifact: pending.

### Adjacent Regression Checks

- `src/services/location.ts` reverse geocode tokens still map to fallback labels.
- `src/features/shuffle/screens/ShuffleScreen.tsx` can still read stored note latitude/longitude.
- `src/store/useNotesStore.ts` keeps note ordering and iCloud sync triggers after add/update.

## Evidence Log

- `omo sparkshell` unavailable in PATH; raw shell fallback used.
- Existing unrelated worktree changes observed in docs, macOS files, `.omo`, `.codex`; do not stage or modify except this task's files.
- `WritingScreen.tsx` pure LOC is 411, above the 250 LOC rule. The feature should extract helpers/components instead of adding more logic to the file.
- Refactor completed: `WritingScreen.tsx`, `useWritingDraft.ts`, `WritingEditorSurface.tsx`, and `LocationPickerModal.tsx` are split by responsibility.
- RED evidence captured before implementation:
  - `.omo/ulw-loop/evidence/writing-save-location-RED-writing.txt`
  - `.omo/ulw-loop/evidence/writing-save-location-RED-location.txt`
  - `.omo/ulw-loop/evidence/writing-save-location-RED-autosave.txt`
- GREEN evidence after reviewer fix:
  - `npm run test:writing`: PASS, including stale current-location label guard.
  - `npm run typecheck`: PASS.
  - `npm run test:icloud-drive`: PASS.
  - `npx expo-doctor`: 19/19 PASS; only nonblocking `baseline-browser-mapping` age warning printed.
  - `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer npx expo run:ios --device "iPhone 17 Pro" --configuration Release --no-bundler`: PASS.
  - `.omo/ulw-loop/evidence/writing-save-location-ios-release-after-fix-screen.png`: iOS Release run screen shows bottom location button.
- Reviewer finding fixed: current-location reverse geocode no longer overwrites an existing/selected location label after an async race; guarded by `shouldApplyCurrentLocationLabel`.
- GUI limitation: XcodeBuildMCP UI hierarchy failed because global `xcode-select -p` is `/Library/Developer/CommandLineTools`, and macOS later denied `osascript` assistive access. Per project policy, global `xcode-select` and OS accessibility settings were not changed. Button presence and Release launch are screenshot-verified; actual tap-to-modal GUI interaction remains a manual QA gap.
