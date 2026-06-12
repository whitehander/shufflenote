# Ultrawork Evidence: Mac Scratch Board UI

## Goal
Improve the macOS app so it feels like a fast scratch board for capture and lightweight note management, inspired by Drafts' Mac capture/editor model, without expanding the product into iOS shuffle/scoring workflows.

## Skills Used
- ultrawork: user requested `ulw`; use parallel evidence lanes and explicit acceptance criteria.
- programming: TypeScript skill surveyed, but no TypeScript edits planned after discovering the macOS surface is SwiftPM.
- frontend-ui-ux: UI direction and visual hierarchy.
- expo:building-native-ui: surveyed because the repo contains Expo, but excluded after discovering the requested surface is the SwiftPM macOS app.
- build-macos-apps:swiftui-patterns: macOS SwiftUI layout, sidebar/detail, desktop affordances.
- build-macos-apps:build-run-debug: macOS build/run/manual QA surface.

## Drafts Reference Findings
- Official Drafts docs: Mac opens around editor-first capture, with draft list on the left and optional action list on the right.
- Official Drafts docs: Mac capture window is reachable from menu bar/global hotkey, floats over other apps, and preserves text until save or clear.
- Product implication for ShuffleNote Mac: current scope is enough if it remains quick input + main list/editor management; the missing piece is a stronger scratch-board layout and clearer capture/manage affordances.

## Acceptance Criteria
- Main Mac window presents a scratch-board editor-first layout with a stronger title/status header, compact sidebar, and visible note metadata.
- Empty/search states make the quick-input + note-management scope clear without adding iOS shuffle/scoring controls.
- Existing quick input, note creation, search, sort, autosave, delete, settings, and iCloud sync controls remain available.
- Automated test is written before production implementation and captures the new Mac UI presentation contract.
- Manual QA drives the real macOS app window and captures a screenshot artifact.

## Planned QA Scenarios
1. Happy path: main window with seeded notes shows scratch-board title/status, sidebar list, selected editor, and note counts.
   - Automated test: `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift::testScratchBoardSummaryUsesSelectedNoteAndVisibleNotes`
   - Manual QA: computer-use via `swift run ShuffleNoteMac` launched as the real app, AppleScript/screencapture verifies window screenshot contains the running app window.
2. Empty/search edge: zero visible notes surfaces a clear scratch-board empty state and keeps create/search controls reachable.
   - Automated test: `macos/Tests/ShuffleNoteMacTests/MacPresentationTests.swift::testScratchBoardSummaryHandlesEmptyVisibleNotes`
   - Manual QA: computer-use screenshot after launching with an isolated empty database.
3. Adjacent regression: existing note creation/reuse behavior stays intact.
   - Automated test: existing `macos/Tests/ShuffleNoteMacTests/NoteStoreTests.swift::testCreateBlankNoteReusesExistingBlankNote`
   - Manual QA: menu/keyboard create flow visible in app screenshot and build/test pass.

## Evidence Log
- RED: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter MacPresentationTests` failed before implementation with `cannot find 'ScratchBoardPresentation' in scope`.
- GREEN: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter MacPresentationTests` passed 2 tests.
- Full tests: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` passed 21 tests, 1 skipped snapshot helper without env.
- Build: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build` passed.
- Diff hygiene: `git diff --check` passed.
- Manual QA real app launch: `HOME=/tmp/shufflenote-mac-qa-home.g8Mnyj ./macos/build/ShuffleNoteMac.app/Contents/MacOS/ShuffleNoteMac` launched a real isolated app process, and CoreGraphics found an on-screen `ShuffleNote` window.
- Manual QA limitation: `screencapture` and `CGWindowListCreateImage` could not capture the real window in this session (`could not create image from display` / `CGWindowListCreateImage returned nil`). `System Events` also hung on permission prompts, so OS-level screenshot capture is blocked by local permissions.
- Visual artifact fallback: `SHUFFLENOTE_MAC_UI_SNAPSHOT_PATH=/Users/whitehander/Project/shufflenote/.codex/artifacts/mac-scratch-board-render.png DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter MacVisualSnapshotTests` passed and wrote `.codex/artifacts/mac-scratch-board-render.png`.
- Visual inspection: opened `.codex/artifacts/mac-scratch-board-render.png`; it shows `Scratch Board`, note count, search/sort/settings controls, selected list row metadata, editor header, quick-input button, and bottom count capsule.
- Cleanup: no `ShuffleNoteMac` or `osascript` process remained; removed `/tmp/shufflenote-mac-qa-home.g8Mnyj`.
- Reviewer: `mac_ui_code_review` returned `UNCONDITIONAL APPROVAL` with 0 issues.
- Commit: `b023175 feat(mac): refine scratch board workspace`.
