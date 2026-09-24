# P1a simulator XCUITest 탐색 결과 (iOS 27.0)

이 기록은 **실기기 P1a gate를 대체하지 않는 simulator 구현 결함 탐색**이다. `typeText`와 Mac 외부 키보드는 사용하지 않았고, UI test source는 `app.keys["ㄱ"]`, `app.keys["ㅏ"]`, `app.keys["space"]`를 tap하도록만 작성했다. 그 key 단계에 도달했는지는 아래 결과를 따른다.

## 격리와 연결 경로

- Simulator: iPhone 18 Pro, iOS 27.0, UDID `828F2DFE-642B-44C6-9BF9-4D1E12D33E32`.
- Test-only app bundle: `com.whitehander.shufflenote.p1asimprobe`.
- XCUITest runner: `com.whitehander.shufflenote.p1asimxcuitests.xctrunner`.
- Harness-only connection: `MarkdownWysiwygEditor(nativeSession, onNativeTextInputReady)` → `findNodeHandle(input)` → `ShuffleNoteEditorSession.attach(tag, seed)`.
- Normal `WritingEditorSurface` does not opt into `nativeSession`; auto-registration alone does not invoke the native module in ordinary writing UI.

## Invocation and binary observables

1. Debug probe build/install and runner execution
   - Invocation: `xcodebuild ... -configuration Debug ... PRODUCT_BUNDLE_IDENTIFIER=com.whitehander.shufflenote.p1asimprobe`, then `xcodebuild test-without-building ...`.
   - Observable: app displayed RN redbox `No script URL provided`; `p1a-state` did not exist.
   - Cause: Debug configuration did not embed a JS bundle, a harness build configuration issue.
   - Artifacts: `p1a-sim-app-build.log`, `p1a-sim-xcuitest-run.log`, `p1a-sim-app-runtime.log`, `p1a-sim-initial-failure.png`.

2. Release probe build/install and runner execution
   - Invocation: `xcodebuild ... -configuration Release ... PRODUCT_BUNDLE_IDENTIFIER=com.whitehander.shufflenote.p1asimprobe`, then the same runner.
   - Observable: embedded `main.jsbundle` contains `P1a simulator explorer`; the runner accessibility tree captured `p1a-state` with `"attached":true`, `nativeText:"기준 문장"`, `reason:"attached"`.
   - Therefore the temporary native-session attach path was actually reached on iOS 27 simulator.
   - Artifacts: `p1a-sim-app-release-build.log`, `p1a-sim-bundle-entry-check.log`, `p1a-sim-release-install.log`, `p1a-sim-native-attach-runtime.log`, `p1a-sim-native-attach-failure.png`.

3. XCTest condition failure before Korean-key action
   - The first Release test binary queried a fragment containing literal backslashes (`\\\"attached\\\":true`), although the observed label contains normal JSON quotes. It failed after attach, before the `ㄱ` key query.
   - A one-time temporary predicate correction was attempted, but produced invalid Swift string syntax (`expected ',' separator`). Since `build-for-testing` failed, the following `test-without-building` necessarily used the stale runner and repeated the old predicate failure. This is documented in `p1a-sim-xcuitest-rebuild-for-testing.log` and `p1a-sim-xcuitest-final-run.log`.
   - Per the stop condition, no further runner retry was performed.

## Result

- Native TextInput → temporary native session attachment: **observed on simulator**.
- iOS software Korean `ㄱ` accessibility element: **not reached / unverified**.
- Korean marked text, deferred remote merge, anchor selection, local-only undo/redo: **not exercised / unverified**.
- This result is **not P1a pass evidence** and does not change the existing physical-device blocker or P2 hold.

## Production design note (not modified)

`ShuffleNoteEditorSessionModule` updates cursor anchors on `UITextView.textDidChangeNotification`. A remote op after a pure selection move without a text-change notification can resolve a stale anchor. No fix was made in this task; it requires a selection-observation surface in the smallest valid redesign.
