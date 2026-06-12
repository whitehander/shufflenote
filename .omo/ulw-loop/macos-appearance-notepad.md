# macOS Appearance Setting ULW Notepad

## Objective
Add a macOS ShuffleNote setting for System Default, Light, and Dark appearance, persisted in app preferences and applied to running app windows.

## Skills Survey
- `omo:ulw-loop`: Used because the user requested `ulw`; evidence-led criteria and manual QA are required.
- `build-macos-apps:swiftpm-macos`: Used because `macos/Package.swift` is the reproducible macOS entrypoint.
- `build-macos-apps:build-run-debug`: Used for build/run expectations for a SwiftPM macOS GUI app.
- `build-macos-apps:swiftui-patterns`: Used because this touches macOS settings UI and appearance state.
- `expo:building-native-ui`: Read because the repo also contains an Expo app; not used for implementation because the requested surface is `macos/`.
- `omo:programming`: Read due mixed TypeScript repository context; not directly applied to Swift edits.

## Scope Notes
- macOS app surface: `macos/`.
- Existing preference model: `macos/Sources/ShuffleNoteMac/AppPreferences.swift`.
- Existing settings UI is embedded in `macos/Sources/ShuffleNoteMac/Views.swift`, which is about 1005 pure LOC. Minimal extraction is preferred before adding UI.
- Existing app/window integration: `macos/Sources/ShuffleNoteMac/AppDelegate.swift`, `macos/Sources/ShuffleNoteMac/MainWindowController.swift`, and `macos/Sources/ShuffleNoteMac/QuickInputController.swift`.
- Dirty worktree includes unrelated docs screenshots and `macos/Sources/ShuffleNoteMac/NoteStore.swift`; do not revert or include them.

## Success Criteria
- C001: Fresh preferences default to System Default; settings UI exposes the choice; running app has no forced window appearance.
- C002: Dark and Light selections persist and visibly change the running app.
- C003: Malformed stored raw value falls back to System Default; adjacent iCloud/settings behavior still works.

## Evidence Paths
- C001 RED/GREEN: `.omo/ulw-loop/evidence/macos-appearance-C001-red.txt`, `.omo/ulw-loop/evidence/macos-appearance-C001-green.txt`.
- C002 RED/GREEN: `.omo/ulw-loop/evidence/macos-appearance-C002-red.txt`, `.omo/ulw-loop/evidence/macos-appearance-C002-green.txt`.
- C003 RED/GREEN: `.omo/ulw-loop/evidence/macos-appearance-C003-red.txt`, `.omo/ulw-loop/evidence/macos-appearance-C003-green.txt`.
- Manual QA: `.omo/ulw-loop/evidence/macos-appearance-C001-computer-use.txt`, `.omo/ulw-loop/evidence/macos-appearance-C002-computer-use.txt`, `.omo/ulw-loop/evidence/macos-appearance-C003-computer-use.txt` plus screenshots named in criteria.

## Test Runner
Use full Xcode:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --filter <test>
```

Plain `swift test` failed before edits because the active toolchain could not import `XCTest`.
