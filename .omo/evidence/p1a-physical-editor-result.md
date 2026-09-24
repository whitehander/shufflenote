# P1a physical editor validation status

Date: 2026-09-24 (Asia/Seoul)

## Isolated test binary

- Bundle ID: `com.whitehander.shufflenote.p1aeditorprobe`
- Bundle path: `.omo/p1a-derived/Build/Products/Release-iphoneos/ShuffleNote.app`
- Signed entitlements captured in `p1a-device-entitlements.txt`: application identifier, team identifier, and `get-task-allow` only; no iCloud entitlement.
- Build: `p1a-device-build.log` ends in `** BUILD SUCCEEDED **`.
- Installation: `p1a-device-install.log` records a successful install.
- First launch was blocked by `CoreDeviceError 10002` because the device was locked. A later launch succeeded (`p1a-device-launch.log`).

## Gate status

| Criterion | Status | Observable / artifact |
| --- | --- | --- |
| Actual native module compiled and registered | verified | Release build contains `ShuffleNoteEditorSessionModule` object; generated `ExpoModulesProvider.swift` lists it. |
| Separate-actor CRDT cursor operation | verified in focused Swift test | `p1a-sync-core-swift-test.log`, `testCursorTracksSelectionAcrossAConcurrentRemoteInsertion`. |
| Software Korean keyboard marked state | not verified | No observer JSON exists yet. |
| Remote CRDT append deferred while marked | not verified | No observer JSON exists yet. |
| Anchor selection after merge | not verified | No observer JSON exists yet. |
| Local-only undo preserves remote; redo restores local | not verified | No observer JSON exists yet. |
| Final test-app evidence write | not verified | `appDataContainer` copy finds empty `Documents`; direct file retrieval reports CoreDeviceError 7000. |

## Current physical blocker

At 19:01, `p1a-device-current-screen.png` captured the lock screen, not the P1a harness. It is therefore not possible to infer that the user test reached the harness or pressed `증거 저장`. The actual sequence must finish with the status panel reporting `written:true`, followed immediately by a fresh copy of `Documents/p1a-editor-session-events.json`.

No conclusion of P1a pass is supported by the current artifacts.

## XCUITest software-keyboard attempt

- A temporary UI test bundle was built as `P1aXCUITests-Runner.app`, with `IsUITestBundle=true` and `IsXCTRunnerHostedTestBundle=true`; see `p1a-xcuitest-build-for-testing.log`.
- The test uses only `XCUIApplication(...).keys["ㄱ"].tap()`, `keys["ㅏ"].tap()`, and a software-keyboard space-key tap. It has no `typeText` call or Mac/external-keyboard input path.
- Device execution failed before the test method and before any keyboard accessibility enumeration: XCTest reported `Failed to initialize for UI testing`, underlying `com.apple.sharing.authentication Code=12`, `Timed out waiting for response`, with Korean diagnostic `iPhone과 통신할 수 없음`.
- Consequently, no Korean software-key accessibility element, marked range, deferred remote merge, selection anchor, or undo/redo result was observable. This is a physical-device UI-test authentication/communication blocker, not a passing keyboard result.
- Raw invocation log: `p1a-xcuitest-device.log`; XCTest summary extraction: `p1a-xcuitest-device-summary.json`.

## Cleanup

- The temporary `P1aXCUITests` scheme/target was removed, restoring `ios/ShuffleNote.xcodeproj/project.pbxproj` to its pre-run file.
- Temporary source and derived paths `.omo/p1a-harness`, `.omo/p1a-derived`, `.omo/p1a-xcuitest`, and `.omo/p1a-xcuitest-derived` were removed.
- The isolated probe `com.whitehander.shufflenote.p1aeditorprobe` and the temporary test runner `com.whitehander.shufflenote.p1axcuitests.xctrunner` were uninstalled. `p1a-cleanup-post-app-inventory.txt` shows only the normal `com.whitehander.shufflenote` bundle.
- Production source changes remain uncommitted for the parent decision; no P1a success commit was created.
