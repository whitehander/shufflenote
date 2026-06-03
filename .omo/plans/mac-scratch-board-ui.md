# Mac Scratch Board UI

## TL;DR
> Summary:      Complete the macOS app redesign so it behaves like a fast scratch board plus written-note manager, using Drafts Mac capture/editor ideas without copying its action ecosystem or changing the iOS app.
> Deliverables:
> - A tested scratch-board presentation layer for sidebar, editor, empty/search states, quick capture, and menu copy.
> - A polished macOS main window with stronger sidebar/header/editor hierarchy and existing note-management flows preserved.
> - A quick capture panel with explicit save/clear affordances and recent-note access limited to existing notes.
> - Agent-executed SwiftPM tests, macOS build, real app launch, and screenshot evidence under `.omo/evidence/`.
> Effort:       Medium
> Risk:         Medium - UI work touches the large `Views.swift` surface while the working tree already contains in-progress user/agent changes.

## Scope
### Must have
- Finish the in-progress `ScratchBoardPresentation` path started in `macos/Sources/ShuffleNoteMac/MacPresentation.swift:3` and `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift:4`.
- Keep macOS focused on quick scratch capture and written-note management: create, search, sort, select, edit, autosave, delete, quick input, settings, and iCloud status.
- Preserve existing data model fields in `macos/Sources/ShuffleNoteMac/Models.swift:3`; do not add tags, folders, archives, or new persistence tables.
- Preserve existing `NoteStore` behavior, including the current in-progress `init(databaseURL: URL? = nil)` testability change at `macos/Sources/ShuffleNoteMac/NoteStore.swift:12`.
- Preserve main editor autosave and cloud-sync save-before-sync behavior at `macos/Sources/ShuffleNoteMac/Views.swift:126` and `macos/Sources/ShuffleNoteMac/Views.swift:129`.
- Preserve quick input show/edit/save behavior in `macos/Sources/ShuffleNoteMac/QuickInputController.swift:89`, `macos/Sources/ShuffleNoteMac/QuickInputController.swift:108`, and `macos/Sources/ShuffleNoteMac/QuickInputController.swift:197`.
- Use visible UI copy policy: title may remain `Scratch Board`; explanatory/supporting text stays Korean, matching existing UI language in `macos/Sources/ShuffleNoteMac/Views.swift:396` and `macos/Sources/ShuffleNoteMac/Views.swift:810`.
- Add/update XCTest coverage before or alongside each production change; use the existing SwiftPM test target in `macos/Package.swift:17`.
- Capture real macOS app evidence with a launched `ShuffleNoteMac` process and screenshot files under `.omo/evidence/`.

### Must NOT have (guardrails, anti-slop, scope boundaries)
- Do not modify Expo/iOS files under `src/`, `ios/`, or React Native navigation; iOS remains the quick record + shuffle/scoring surface.
- Do not add Drafts-style user actions, scripting, workspaces, right-side action marketplace, URL automation, or external service integrations.
- Do not add new dependencies, package managers, data tables, CloudKit schema changes, or EAS workflows.
- Do not overwrite or revert existing unrelated user changes: docs screenshots, `.codex/ulw-mac-ui.md`, screenshot scripts, or dirty `NoteStore.swift` history.
- Do not commit existing user changes unless the executor made them as part of this plan; stage only plan-task files.
- Do not rely on visual screenshots alone for logic; presentation/state decisions need XCTest coverage.

## Verification strategy
> Zero human intervention - all verification is agent-executed.
- Test decision: TDD + XCTest through SwiftPM (`cd macos && swift test`)
- QA policy: every task has agent-executed scenarios
- Evidence: `.omo/evidence/task-<N>-<slug>.<ext>`

## Execution strategy
### Parallel execution waves
> Target 5-8 tasks per wave. <3 per wave (except final) = under-splitting.
> Extract shared dependencies as Wave-1 tasks to maximize parallelism.

Wave 1 (no dependencies):
- Task 1: Complete scratch-board workspace presentation contract
- Task 2: Add note-list presentation contract
- Task 3: Add editor presentation contract
- Task 4: Add quick-capture presentation contract
- Task 5: Add menu/settings presentation contract

Wave 2 (after Wave 1):
- Task 6: depends [1, 2, 3]
- Task 7: depends [4]
- Task 8: depends [5, 6, 7]

Critical path: Task 1 -> Task 6 -> Task 8

### Dependency matrix
| Task | Depends on | Blocks | Can parallelize with |
|------|------------|--------|----------------------|
| 1    | none       | 6      | 2, 3, 4, 5           |
| 2    | none       | 6      | 1, 3, 4, 5           |
| 3    | none       | 6      | 1, 2, 4, 5           |
| 4    | none       | 7      | 1, 2, 3, 5           |
| 5    | none       | 8      | 1, 2, 3, 4           |
| 6    | 1, 2, 3    | 8      | 7                    |
| 7    | 4          | 8      | 6                    |
| 8    | 5, 6, 7    | final  | none                 |

## Todos
> Implementation + Test = ONE task. Never separate.
> Every task MUST have: References + Acceptance Criteria + QA Scenarios + Commit.

- [ ] 1. Complete scratch-board workspace presentation contract

  What to do: Finish `ScratchBoardPresentation` as the single source of truth for workspace title, subtitle, visible-count label, selected title, selected metadata, editor placeholder, and empty/search messages. Keep the existing tests in `MacPresentationTests` or adjust them only if the UI copy policy above requires it. Ensure it handles: selected note, no selected note, search with zero results, blank selected note, and no total notes.
  Must NOT do: Do not move persistence, autosave, or filtering logic into this type. Do not change `Note` fields.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/MacPresentation.swift:3` - current in-progress presentation struct to complete, not replace blindly.
  - Pattern:  `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift:4` - current in-progress tests and expected copy.
  - API/Type: `macos/Sources/ShuffleNoteMac/Models.swift:3` - `Note` fields available to presentation.
  - API/Type: `macos/Sources/ShuffleNoteMac/Models.swift:72` - existing `createCounts(for:)` helper.
  - API/Type: `macos/Sources/ShuffleNoteMac/Models.swift:83` - existing Korean timestamp formatter.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:47` - filtering stays in `OrganizerView`, not in presentation.
  - External: `https://docs.getdrafts.com/gettingstarted/` - Drafts editor-first/list-left inspiration only.

  Acceptance criteria (agent-executable only):
  - [ ] `cd macos && swift test --filter MacPresentationTests` exits 0.
  - [ ] `rg -n "shuffle|score|action list|workspace action" macos/Sources/ShuffleNoteMac/MacPresentation.swift macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift` returns no product-copy matches except test descriptions if intentionally present.
  - [ ] `swift test --filter MacPresentationTests/testScratchBoardSummaryHandlesEmptyVisibleNotes` verifies the no-note placeholder without creating a note.

  QA scenarios (MANDATORY - task incomplete without these):
  > Name the exact tool AND its exact invocation - not "verify it works". Browser use: use Chrome to drive the page; if Chrome is not available, download and use agent-browser (https://github.com/vercel-labs/agent-browser). Computer use: OS-level GUI automation for a non-browser desktop app.
  ```
  Scenario: presentation happy path
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter MacPresentationTests/testScratchBoardSummaryUsesSelectedNoteAndVisibleNotes > ../.omo/evidence/task-1-scratch-presentation.txt 2>&1
    Expected: command exits 0 and evidence file contains "Executed 1 test"
    Evidence: .omo/evidence/task-1-scratch-presentation.txt

  Scenario: empty/search edge
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter MacPresentationTests/testScratchBoardSummaryHandlesEmptyVisibleNotes > ../.omo/evidence/task-1-scratch-presentation-empty.txt 2>&1
    Expected: command exits 0 and evidence file contains "Executed 1 test"
    Evidence: .omo/evidence/task-1-scratch-presentation-empty.txt
  ```

  Commit: YES | Message: `test(mac): lock scratch board presentation copy` | Files: [`macos/Sources/ShuffleNoteMac/MacPresentation.swift`, `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift`]

- [ ] 2. Add note-list presentation contract

  What to do: Add a small testable presentation helper for note-list row title, preview, metadata, selected-state affordance labels, and empty/search messages. Reuse `markdownListPreviewLine` behavior from `Views.swift:517` or move the pure helper only if tests continue to pass. Cover Korean list bullets, whitespace-only notes, search-empty text, and visible/total count copy.
  Must NOT do: Do not add tags, folders, archive, import/export, or new sort keys. Do not change `NoteStore.fetchNotes()` ordering; UI sorting remains in `OrganizerView`.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:286` - current `NoteListPane` receives filtered notes and actions.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:462` - current `NoteListRow` title/preview logic to preserve or extract.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:517` - bullet preview helper already tested elsewhere.
  - Test:     `macos/Tests/ShuffleNoteMacTests/MarkdownListEditingTests.swift:42` - existing preview-line test pattern.
  - API/Type: `macos/Sources/ShuffleNoteMac/Models.swift:25` - existing sort keys only.

  Acceptance criteria (agent-executable only):
  - [ ] `cd macos && swift test --filter MacPresentationTests` exits 0 with note-list row and empty/search assertions included.
  - [ ] `cd macos && swift test --filter MarkdownListEditingTests` exits 0, proving markdown preview behavior did not regress.
  - [ ] `rg -n "tag|folder|archive|archived" macos/Sources/ShuffleNoteMac macos/Tests/ShuffleNoteMacTests` shows no new note-management feature expansion in files touched by this task.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: note row title and preview
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter MacPresentationTests/testNoteListPresentationBuildsTitlePreviewAndMetadata > ../.omo/evidence/task-2-note-list.txt 2>&1
    Expected: command exits 0 and evidence file contains "Executed 1 test"
    Evidence: .omo/evidence/task-2-note-list.txt

  Scenario: whitespace and empty search
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter MacPresentationTests/testNoteListPresentationHandlesWhitespaceAndEmptySearch > ../.omo/evidence/task-2-note-list-empty.txt 2>&1
    Expected: command exits 0 and evidence file contains "Executed 1 test"
    Evidence: .omo/evidence/task-2-note-list-empty.txt
  ```

  Commit: YES | Message: `test(mac): define note list presentation contract` | Files: [`macos/Sources/ShuffleNoteMac/MacPresentation.swift`, `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift`, `macos/Tests/ShuffleNoteMacTests/MarkdownListEditingTests.swift`]

- [ ] 3. Add editor presentation contract

  What to do: Add a testable editor presentation helper for selected title, metadata, placeholder, primary action labels, and disabled states. It should support selected note, blank selected note, no selected note, and unsaved draft counts. The editor should continue to use `draftContent` for counts because `Views.swift:73` already tracks in-memory draft counts before autosave.
  Must NOT do: Do not alter `CurrentLineTextEditor` editing semantics, markdown list insertion, undo behavior, or autosave timing in this task.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [6] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:73` - counts come from current draft content.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:114` - `EditorPane` receives selected note and draft binding.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:253` - autosave timing must remain unchanged.
  - API/Type: `macos/Sources/ShuffleNoteMac/CurrentLineTextEditor.swift:76` - existing editor component contract.
  - Test:     `macos/Tests/ShuffleNoteMacTests/MarkdownListEditingTests.swift:6` - do not regress editor list behavior.

  Acceptance criteria (agent-executable only):
  - [ ] `cd macos && swift test --filter MacPresentationTests/testEditorPresentationUsesDraftCounts` exits 0.
  - [ ] `cd macos && swift test --filter MarkdownListEditingTests` exits 0.
  - [ ] `git diff -- macos/Sources/ShuffleNoteMac/CurrentLineTextEditor.swift` is empty unless explicitly needed and separately tested.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: selected note editor metadata
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter MacPresentationTests/testEditorPresentationUsesDraftCounts > ../.omo/evidence/task-3-editor.txt 2>&1
    Expected: command exits 0 and metadata reflects draft character/word counts
    Evidence: .omo/evidence/task-3-editor.txt

  Scenario: no selected note placeholder
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter MacPresentationTests/testEditorPresentationHandlesNoSelectedNote > ../.omo/evidence/task-3-editor-empty.txt 2>&1
    Expected: command exits 0 and placeholder is "생각, 할 일, 링크를 바로 적어두세요."
    Evidence: .omo/evidence/task-3-editor-empty.txt
  ```

  Commit: YES | Message: `test(mac): define scratch editor presentation` | Files: [`macos/Sources/ShuffleNoteMac/MacPresentation.swift`, `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift`]

- [ ] 4. Add quick-capture presentation contract

  What to do: Add a testable quick-capture presentation helper for panel title/subtitle, count label, save/clear button visibility, recent-note drawer labels, and empty recent-note copy. Define persistence scope as session-only until save/clear; do not persist unsaved quick-capture text across app restart. Preserve current delayed reopen expectations unless tests explicitly document the new session-only rule.
  Must NOT do: Do not add a new database table, UserDefaults key, CloudKit field, Drafts action list, or external automation.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [7] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/QuickInputController.swift:6` - current in-memory `QuickInputDraft`.
  - Pattern:  `macos/Sources/ShuffleNoteMac/QuickInputController.swift:89` - current blank quick input show path.
  - Pattern:  `macos/Sources/ShuffleNoteMac/QuickInputController.swift:108` - current existing-note edit path.
  - Pattern:  `macos/Sources/ShuffleNoteMac/QuickInputController.swift:154` - close-from-shortcut behavior.
  - Test:     `macos/Tests/ShuffleNoteMacTests/QuickInputControllerTests.swift:7` - delayed reopen behavior to preserve or deliberately adjust.
  - Test:     `macos/Tests/ShuffleNoteMacTests/QuickInputControllerTests.swift:81` - blank delayed reopen regression guard.
  - External: `https://docs.getdrafts.com/docs/extensions/capture-window` - capture window inspiration: floating, hotkey/menu reachable, text persists until save/clear, list access.

  Acceptance criteria (agent-executable only):
  - [ ] `cd macos && swift test --filter MacPresentationTests/testQuickCapturePresentationShowsSaveClearAndRecentNotes` exits 0.
  - [ ] `cd macos && swift test --filter QuickInputControllerTests` exits 0.
  - [ ] `rg -n "UserDefaults|ALTER TABLE|CloudKit|CKRecord" macos/Sources/ShuffleNoteMac/QuickInputController.swift macos/Sources/ShuffleNoteMac/MacPresentation.swift` shows no new persistence path for unsaved quick-capture text.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: quick capture has save clear and recent notes
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter MacPresentationTests/testQuickCapturePresentationShowsSaveClearAndRecentNotes > ../.omo/evidence/task-4-quick-capture.txt 2>&1
    Expected: command exits 0 and labels include save, clear, and recent-note access
    Evidence: .omo/evidence/task-4-quick-capture.txt

  Scenario: delayed reopen behavior preserved
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter QuickInputControllerTests/testScheduledDelayedReopenFocusesBlankQuickInput > ../.omo/evidence/task-4-quick-capture-reopen.txt 2>&1
    Expected: command exits 0 and delayed reopen focuses blank quick input
    Evidence: .omo/evidence/task-4-quick-capture-reopen.txt
  ```

  Commit: YES | Message: `test(mac): define quick capture presentation` | Files: [`macos/Sources/ShuffleNoteMac/MacPresentation.swift`, `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift`, `macos/Tests/ShuffleNoteMacTests/QuickInputControllerTests.swift`]

- [ ] 5. Add menu/settings presentation contract

  What to do: Add a small menu/settings presentation contract for command names, settings section titles, and quick-capture setting copy. Existing app menu construction currently lives inside `AppDelegate.buildMainMenu()`; either extract only copy/command definitions into a testable helper or add tests around a new factory. Keep menu commands limited to settings, new note, quick input, close, quit, edit operations, and optional focus/sidebar commands if implemented in Task 8.
  Must NOT do: Do not introduce Drafts action commands, cloud destructive commands, import/export, push/release flows, or global shortcut defaults changes.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [8] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/AppDelegate.swift:126` - current menu construction.
  - Pattern:  `macos/Sources/ShuffleNoteMac/AppDelegate.swift:149` - current new note command.
  - Pattern:  `macos/Sources/ShuffleNoteMac/AppDelegate.swift:161` - current quick input menu command.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:784` - current settings modal.
  - Pattern:  `macos/Sources/ShuffleNoteMac/AppPreferences.swift:8` - quick close mode persisted settings.
  - Pattern:  `macos/Sources/ShuffleNoteMac/HotKeyModels.swift:9` - current default hotkeys.

  Acceptance criteria (agent-executable only):
  - [ ] `cd macos && swift test --filter MacPresentationTests/testMenuPresentationKeepsAllowedCommandsOnly` exits 0.
  - [ ] `rg -n "Action|Script|URL scheme|Workspace|Export|Import" macos/Sources/ShuffleNoteMac/AppDelegate.swift macos/Sources/ShuffleNoteMac/MacPresentation.swift` shows no new Drafts-action or import/export scope.
  - [ ] Existing `HotKeyModels.swift` default key codes are unchanged unless a dedicated test documents the reason.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: allowed menu command copy
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter MacPresentationTests/testMenuPresentationKeepsAllowedCommandsOnly > ../.omo/evidence/task-5-menu.txt 2>&1
    Expected: command exits 0 and only allowed commands are present
    Evidence: .omo/evidence/task-5-menu.txt

  Scenario: hotkey defaults unchanged
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter AppPreferencesTests > ../.omo/evidence/task-5-hotkeys.txt 2>&1
    Expected: command exits 0 and existing preference migration/default tests pass
    Evidence: .omo/evidence/task-5-hotkeys.txt
  ```

  Commit: YES | Message: `test(mac): define menu and settings presentation` | Files: [`macos/Sources/ShuffleNoteMac/MacPresentation.swift`, `macos/Sources/ShuffleNoteMac/AppDelegate.swift`, `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift`, `macos/Tests/ShuffleNoteMacTests/AppPreferencesTests.swift`]

- [ ] 6. Finish the main scratch-board workspace UI

  What to do: Apply the Wave-1 presentation contracts to `OrganizerView`, `NoteListPane`, `NoteListToolbar`, `NoteListRow`, `EmptyListView`, and `EditorPane`. Fix the current partial compile issue where `NoteListPane` calls `EmptyListView(presentation:)` while the visible `EmptyListView` definition still has no parameter at `Views.swift:705`. Final UI should have a stronger sidebar header, compact search/sort/create/settings controls, denser note rows with metadata, clear empty/search states, editor header with selected title/metadata, and icon actions for quick capture/delete. Keep two-pane layout; do not add a right action panel.
  Must NOT do: Do not change data storage, sort semantics, autosave delay, cloud sync semantics, or iOS files. Do not put cards inside cards or make a marketing/landing page.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [8] | Blocked by: [1, 2, 3]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:5` - desktop sizing constants already being adjusted.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:77` - presentation is computed in `OrganizerView`.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:87` - main HStack two-pane shell.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:286` - list pane surface.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:358` - toolbar surface.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:462` - row surface.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:705` - empty state must accept presentation.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:722` - editor pane must accept presentation/open quick input action consistently.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:253` - autosave must remain one second.
  - External: `https://docs.getdrafts.com/gettingstarted/` - editor/list inspiration, not copied layout.

  Acceptance criteria (agent-executable only):
  - [ ] `cd macos && swift test --filter MacPresentationTests` exits 0.
  - [ ] `cd macos && swift test --filter MarkdownListEditingTests` exits 0.
  - [ ] `cd macos && swift build` exits 0.
  - [ ] `rg -n "EmptyListView\\(" macos/Sources/ShuffleNoteMac/Views.swift` shows all call sites match the final initializer.
  - [ ] `rg -n "likeScore|좋아요" macos/Sources/ShuffleNoteMac/Views.swift` shows no new scoring controls in the macOS main workspace.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: main workspace builds with scratch board UI
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift build > ../.omo/evidence/task-6-main-workspace-build.txt 2>&1
    Expected: command exits 0 and evidence file contains "Build complete"
    Evidence: .omo/evidence/task-6-main-workspace-build.txt

  Scenario: main workspace real app screenshot
    Tool:     bash
    Steps:    mkdir -p .omo/evidence; cd macos; HOME=/tmp/shufflenote-mac-task-6 swift run ShuffleNoteMac > ../.omo/evidence/task-6-main-workspace-run.log 2>&1 & app_pid=$!; sleep 5; swift ../scripts/capture-macos-window.swift --owner ShuffleNoteMac --output ../.omo/evidence/task-6-main-workspace.png; kill $app_pid
    Expected: command exits 0, screenshot file exists, and run log does not contain "Fatal error"
    Evidence: .omo/evidence/task-6-main-workspace.png
  ```

  Commit: YES | Message: `feat(mac): polish scratch board workspace` | Files: [`macos/Sources/ShuffleNoteMac/Views.swift`, `macos/Sources/ShuffleNoteMac/MacPresentation.swift`, `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift`]

- [ ] 7. Finish the quick capture panel UI

  What to do: Apply the quick-capture presentation contract to `QuickInputView` while preserving a compatible initializer for existing renderers where feasible. Add a compact header, count/status label, save and clear buttons, and an optional recent-note drawer limited to selecting/editing existing notes. Wire actions through `QuickInputController` without persisting unsaved quick-capture text beyond session memory. Keep existing global hotkey and menu entry paths.
  Must NOT do: Do not change quick input window into a full manager, do not add a right action list, do not sync unsaved drafts, and do not store unsaved quick-capture text in SQLite/UserDefaults.

  Parallelization: Can parallel: YES | Wave 2 | Blocks: [8] | Blocked by: [4]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/QuickInputController.swift:50` - controller owns store/preferences/cloud sync.
  - Pattern:  `macos/Sources/ShuffleNoteMac/QuickInputController.swift:272` - panel creation and content root.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:1017` - current `QuickInputView` surface.
  - Pattern:  `macos/Tests/ShuffleNoteMacTests/QuickInputControllerTests.swift:119` - temporary database helper for controller tests.
  - API/Type: `macos/Sources/ShuffleNoteMac/NoteStore.swift:24` - saving non-empty quick input creates notes.
  - API/Type: `macos/Sources/ShuffleNoteMac/NoteStore.swift:79` - editing existing notes updates content.
  - External: `https://docs.getdrafts.com/docs/extensions/capture-window` - capture panel inspiration.
  - External: `https://docs.getdrafts.com/docs/editor/new-drafts-and-pinning.html` - quick-capture/new-draft behavior inspiration; apply only as bounded session behavior.

  Acceptance criteria (agent-executable only):
  - [ ] `cd macos && swift test --filter QuickInputControllerTests` exits 0.
  - [ ] `cd macos && swift test --filter MacPresentationTests/testQuickCapturePresentationShowsSaveClearAndRecentNotes` exits 0.
  - [ ] `cd macos && swift build` exits 0.
  - [ ] `rg -n "ALTER TABLE|quickCaptureDraft|UserDefaults|setQuickInput.*Draft" macos/Sources/ShuffleNoteMac` shows no new persistence for unsaved quick-capture text.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: quick capture save and reopen tests
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test --filter QuickInputControllerTests > ../.omo/evidence/task-7-quick-capture-tests.txt 2>&1
    Expected: command exits 0 and evidence file contains all QuickInputControllerTests passing
    Evidence: .omo/evidence/task-7-quick-capture-tests.txt

  Scenario: quick capture real app screenshot
    Tool:     bash
    Steps:    mkdir -p .omo/evidence; cd macos; HOME=/tmp/shufflenote-mac-task-7 swift run ShuffleNoteMac > ../.omo/evidence/task-7-quick-capture-run.log 2>&1 & app_pid=$!; sleep 5; osascript -e 'tell application "System Events" to tell process "ShuffleNoteMac" to click menu item "빠른 입력" of menu "File" of menu bar 1'; sleep 2; swift ../scripts/capture-macos-window.swift --owner ShuffleNoteMac --output ../.omo/evidence/task-7-quick-capture.png; kill $app_pid
    Expected: screenshot file exists, quick capture panel is visible, and run log does not contain "Fatal error"
    Evidence: .omo/evidence/task-7-quick-capture.png
  ```

  Commit: YES | Message: `feat(mac): upgrade quick capture panel` | Files: [`macos/Sources/ShuffleNoteMac/QuickInputController.swift`, `macos/Sources/ShuffleNoteMac/Views.swift`, `macos/Sources/ShuffleNoteMac/MacPresentation.swift`, `macos/Tests/ShuffleNoteMacTests/QuickInputControllerTests.swift`, `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift`]

- [ ] 8. Finish menu, window, settings, and integration polish

  What to do: Align main window size/minimums, menu labels, settings sections, and focus commands with the final scratch-board UI. Use a slightly larger default window if needed for the new header/sidebar/editor, but keep minimum layout usable at 720x520 or raise the minimum only if screenshot QA proves overlap. Add optional focus/sidebar commands only if they are implemented without a right action panel and covered by tests. Update any tracked screenshot/render helper only if a changed initializer breaks it; preserve existing initializers where cleaner. Run full macOS tests/build and capture final screenshots.
  Must NOT do: Do not modify docs screenshots or untracked screenshot scripts unless the executor owns that change and stages it intentionally. Do not stage `.codex/ulw-mac-ui.md` unless the user explicitly asks.

  Parallelization: Can parallel: NO | Wave 2 | Blocks: [final] | Blocked by: [5, 6, 7]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `macos/Sources/ShuffleNoteMac/AppDelegate.swift:62` - current default window size.
  - Pattern:  `macos/Sources/ShuffleNoteMac/AppDelegate.swift:71` - current minimum size.
  - Pattern:  `macos/Sources/ShuffleNoteMac/AppDelegate.swift:126` - menu construction.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:784` - settings modal.
  - Pattern:  `macos/Sources/ShuffleNoteMac/Views.swift:1007` - toolbar icon button style.
  - Pattern:  `scripts/capture-macos-window.swift:37` - existing local window capture helper currently untracked; use for QA, stage only if owned.
  - Test:     `macos/Tests/ShuffleNoteMacTests/AppPreferencesTests.swift:1` - settings/default behavior coverage.
  - Test:     `macos/Tests/ShuffleNoteMacTests/CloudSyncControllerTests.swift:1` - sync controller coverage.
  - External: `https://docs.swift.org/swiftpm/documentation/packagemanagerdocs/swifttest/` - SwiftPM test command reference.
  - External: `https://developer.apple.com/documentation/xcode/testing` - XCTest/UI testing reference if UI automation is expanded.

  Acceptance criteria (agent-executable only):
  - [ ] `cd macos && swift test` exits 0.
  - [ ] `npm run macos:build` exits 0.
  - [ ] `git diff --check` exits 0.
  - [ ] `git status --short` shows only files intentionally changed for this plan plus pre-existing unrelated dirty files unstaged.
  - [ ] `.omo/evidence/task-8-final-main.png` and `.omo/evidence/task-8-final-quick.png` exist.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: full macOS regression
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && cd macos && swift test > ../.omo/evidence/task-8-full-swift-test.txt 2>&1 && cd .. && npm run macos:build > .omo/evidence/task-8-macos-build.txt 2>&1 && git diff --check > .omo/evidence/task-8-diff-check.txt 2>&1
    Expected: all commands exit 0; test output has no failures; build output has no compiler errors; diff check is empty
    Evidence: .omo/evidence/task-8-full-swift-test.txt

  Scenario: final real app visual smoke
    Tool:     bash
    Steps:    mkdir -p .omo/evidence; cd macos; HOME=/tmp/shufflenote-mac-task-8 swift run ShuffleNoteMac > ../.omo/evidence/task-8-run.log 2>&1 & app_pid=$!; sleep 5; swift ../scripts/capture-macos-window.swift --owner ShuffleNoteMac --output ../.omo/evidence/task-8-final-main.png; osascript -e 'tell application "System Events" to tell process "ShuffleNoteMac" to click menu item "빠른 입력" of menu "File" of menu bar 1'; sleep 2; swift ../scripts/capture-macos-window.swift --owner ShuffleNoteMac --output ../.omo/evidence/task-8-final-quick.png; kill $app_pid
    Expected: both screenshot files exist, run log has no "Fatal error", main screenshot shows two-pane scratch board, quick screenshot shows quick capture panel
    Evidence: .omo/evidence/task-8-final-main.png
  ```

  Commit: YES | Message: `feat(mac): integrate scratch board experience` | Files: [`macos/Sources/ShuffleNoteMac/AppDelegate.swift`, `macos/Sources/ShuffleNoteMac/Views.swift`, `macos/Sources/ShuffleNoteMac/MacPresentation.swift`, `macos/Sources/ShuffleNoteMac/QuickInputController.swift`, `macos/Tests/ShuffleNoteMacTests/*.swift`]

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
- Reference the plan file path in the final commit footer: `Plan: .omo/plans/mac-scratch-board-ui.md`.
- Because the repository currently has unrelated dirty files, stage with explicit paths only. Before each commit run `git status --short` and `git diff --cached --stat`; do not stage docs screenshots, `.codex/`, or untracked screenshot scripts unless that task intentionally owns them.

## Success criteria
- All Must-Have shipped; all QA scenarios pass with captured evidence; F1-F4 approved; commit history clean.
