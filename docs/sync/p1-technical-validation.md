# P1 기술 검증 기록

- 기록일: 2026-09-24 (Asia/Seoul)
- 상태: 부분 완료. P2 진입 조건은 아직 충족하지 못했다.
- 환경: Xcode 27.0 툴체인, macOS 14 host 테스트, iOS Simulator 빌드, Apple Development 서명 및 CloudKit Development 환경.

## 확인된 결과

### 공통 CRDT 코어

- `packages/ShuffleNoteSyncCore/Package.swift`는 Automerge Swift `0.7.2`를 exact pin하고 iOS 15/macOS 13을 선언한다.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore` — 3개 테스트 통과. 독립 phone/Mac 편집의 양방향 merge, 저장 후 재열기, 삭제/대체 충돌, 한글, 결합문자, 여러 Unicode scalar로 된 emoji 삽입·삭제를 확인했다.
- Automerge Swift의 `TextEncoding`은 saved bytes에 포함되지 않는다. `Document(savedBytes)`는 기본 Unicode-scalar 범위로 열린다. 코어 API도 이를 고정했고, iOS TextInput의 UTF-16 범위 변환은 플랫폼 어댑터에서 해야 한다.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos` — 46개 통과, 1개 기존 테스트 skip.
- 패키지 플랫폼 선언은 macOS 13을 유지하지만 실행 호스트는 macOS 14였다. macOS 13 기기에서의 런타임 호환성은 직접 시험하지 않았다.

### iOS 링크 및 entitlement

- `./plugins/withShuffleNoteSyncCore`가 Expo prebuild에서 `ShuffleNoteCloudKit` CocoaPods target에 로컬 Swift package product를 연결하고, CloudDocuments와 CloudKit 서비스를 생성 entitlement에 포함한다.
- Luna가 `npx expo prebuild --platform ios --no-install` 및 `pod install`을 통과했고, 생성 프로젝트에 package reference/product/framework build file이 각각 하나씩 존재함을 확인했다.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES -quiet build` — 전체 iOS 앱 빌드 성공. 초기 C++ 링크 실패는 React Native prebuilt core에 debug 심볼 구현이 빠진 문제였고, config plugin이 source build를 고정한 뒤 해결됐다.
- 연결된 `Mark‘s iPhone 16`에 Release 앱을 Apple Development identity와 기존 profile로 빌드·설치했다. 서명 entitlement에는 `CloudDocuments`, `CloudKit`, `iCloud.com.whitehander.shufflenote`가 있고 profile은 해당 기기를 포함한다. profile은 Development와 Production 컨테이너 환경을 허용한다. 최초 launch 명령 자체는 앱 실행 성공을 증명하지 않았으며 아래 crash report 결과로 상태를 정정한다.
- P1 smoke를 실기기에서 호출하려던 Release가 SIGTRAP으로 끝났다. crash report를 회수해 확인한 faulting frame은 `___UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption_block_invoke`였고, smoke 환경 변수 없이 실행해도 같은 실패가 났다. 이전 빌드의 crash report에서도 같은 UIKit 프레임이 확인되어 SyncCore 호출 실패로 보지 않는다. 원인은 `UIApplicationSceneManifest` 누락과 scene configuration 부재였다. Apple은 최신 SDK로 빌드한 앱이 iOS 27부터 scene 생명주기를 채택하지 않으면 실행되지 않는다고 명시한다. [UIKit scene lifecycle 전환 문서](https://developer.apple.com/documentation/uikit/transitioning-to-the-uikit-scene-based-life-cycle?changes=_4)
- `8577c2c Adopt iOS scene lifecycle for device launch`에서 Expo config/prebuild가 `UIApplicationSceneManifest`와 `SceneDelegate`를 생성하고 기존 React Native factory를 scene window에서 시작하게 했다. fresh prebuild 후 설정·생성물 검사, iOS 27 simulator Debug/Release 빌드, Release 설치·실행 및 scene key window 확인이 통과했고 no-scene SIGTRAP은 재현되지 않았다.
- scene 전환 후 iPhone 16 Release 빌드·설치 후 사용자가 잠금을 해제한 상태에서 실제 실행했다. `SHUFFLENOTE_P1_SYNC_CORE_SMOKE=1` launch 결과를 Documents에서 회수했고 `ok`, `success`, `didConverge`, `containsSeed`, `containsPhoneEdit`, `containsMacEdit`가 모두 `true`였다. 최종 본문은 `iPhone 초안 🌙 +phone +mac`이었다. 실기기 native bridge와 독립된 양쪽 편집의 Automerge merge/save/reload를 확인하지만 CloudKit 전송이나 iOS↔Mac 네트워크 수렴은 증명하지 않는다.
- 별도 임시 UI harness로 iOS Simulator에서 native smoke method를 실제 호출했다. JSON 결과는 `success: true`, `didConverge: true`, `containsSeed: true`, `containsPhoneEdit: true`, `containsMacEdit: true`였고 최종 본문 `iPhone 초안 🌙 +phone +mac`이 표시됐다. 이는 simulator에서의 native bridge 실행, 양방향 CRDT merge 및 save/reload만 검증하며 실기기나 CloudKit 경로 증거는 아니다. harness는 소스에서 제거했다.

### 편집 범위 인덱스

- `npm run test:writing` — UTF-16 range를 Unicode-scalar range로 바꾸는 primitive 테스트를 통과했다. ASCII, 한글, 결합 문자, 가족 emoji, 범위 경계, 잘못된 범위, surrogate pair 내부 경계, lone surrogate를 검사한다.
- `src/features/writing/editorTextChange.ts`가 React Native `TextInput`의 UTF-16 selection/문자열 변경을 native bridge로 넘길 수 있는 Unicode-scalar edit range로 변환한다. selection 기반 삽입·대체와 selection이 맞지 않는 undo/redo·자동수정형 diff를 모두 다루며, malformed UTF-16에서는 bridge operation을 만들지 않는다.
- 정상 TextInput 변경의 `EditorTextChange`는 `MarkdownWysiwygEditor`에서 `WritingEditorSurface`를 거쳐 `useWritingDraft.handleChangeText`까지 전달된다. P2/P4 저장소 연결 전이라 아직 native commit 호출에는 사용하지 않는다.
- `src/components/MarkdownWysiwygEditor.tsx`의 자동 목록 변환은 위 어댑터를 사용한다. 따라서 surrogate pair 내부 selection이나 깨진 문자열 위에서 목록 변환용 slice를 만들지 않는다. 앱이 추가로 변환한 목록 본문은 현재 native operation으로 넘기지 않아 잘못된 CRDT range 생성을 피한다.
- `npm run test:writing`에 `editorTextChange.test.ts`가 포함됐다. emoji 선택 대체, 결합문자 뒤 위치, 현재 selection 밖에서 발생한 emoji 삭제 undo, 자동수정/원격 반영형 diff, malformed UTF-16 거부를 확인했다.
- `npm run typecheck` — 통과했다.
- React Native `0.83.6`의 iOS `RCTBaseTextInputView.mm`는 `textInputMode.primaryLanguage == "ko-KR"` 또는 `markedTextRange`가 있을 때 attributedText 전체 비교 대신 bare text 비교로 fallback한다. 같은 파일의 `setAttributedText`는 event lag가 없고 text가 달라야 native attributedText를 교체하며, 빈 selection이면 기존 끝 기준 offset으로 cursor를 복원한다. 이는 조합 중 원격 화면 patch를 지연하고 조합 종료 뒤 selection/anchor 정책을 별도로 적용해야 한다는 계획을 뒷받침하지만, ShuffleNote editor adapter 검증 자체는 아니다.
- 임시 `UITextView` 실기기 probe hook을 Release 빌드에 넣어 synthetic `setMarkedText`, remote-style append, selection 보존, undo/redo 보존 JSON을 남기려 했다. 같은 bundle id의 테스트 빌드는 iPhone 16에 설치됐지만 launch가 `CoreDeviceError 10002` / `SBMainWorkspace` locked로 거부되어 `p1-textview-probe-result.json`을 회수하지 못했다. hook source는 제거했다. 이 시도는 사용자 노트 DB나 CloudKit records를 열지 않았으며, 실기기 IME·cursor·undo 완료 증거로 계산하지 않는다.
- iPhone 18 Pro iOS 27.0 simulator에서 임시 `RCTUITextView` hook을 ShuffleNote 앱 bundle에 넣어 synthetic `setMarkedText`, remote-style append, selection 보존, undo/redo를 실행했다. 첫 빌드는 Swift에서 `RCTUITextView.attributedText`가 optional `NSAttributedString?`로 노출되어 `.string` 접근이 실패했고, optional unwrap 후 Debug 빌드·설치·launch가 통과했다. 회수한 `p1-rn-textinput-probe-result.json`은 `markedTextRangeObserved: true`, `markedRangeStart: 3`, `markedRangeEnd: 4`, `remotePatchDeferredWhileMarked: true`, `selectionPreservedAfterRemoteAppend: true`, `canUndoAfterLocalInsert: true`였지만 `afterUndo`가 `abXㅎ cd +remote`로 그대로 남아 `undoPreservedRemoteAppend: false`, `ok: false`였다. 즉 simulator의 RN `RCTUITextView`에서 조합 range 감지와 selection 보존 신호는 얻었지만, synthetic insert/marked text/remote append 조합은 undo 보존 통과 증거가 아니다.
- simulator probe hook source는 제거했고 표준 Debug 앱을 같은 iOS 27 simulator에 다시 빌드·설치했다. 설치된 번들에서 `SHUFFLENOTE_P1_RN_TEXT_INPUT_PROBE`, `P1RNTextInputProbe`, `p1-rn-textinput` 문자열이 없음을 확인했다. 이 probe는 실제 키보드 IME 세션, 실기기, ShuffleNote JS controlled `TextInput` props를 검증하지 않는다. 따라서 한글 IME 조합 중 원격 화면 patch 지연, 실제 커서 anchor 왕복, 플랫폼 undo/redo 스택 보존은 여전히 P1 gate로 남아 있다.

### CloudKit Development CKAsset probe

- 프로필과 Apple Development identity로 macOS 앱을 서명하고, 서명 entitlement에 `CloudDocuments`, `CloudKit`, 컨테이너 `iCloud.com.whitehander.shufflenote`, `Development` 환경이 포함되는지 검사했다.
- 임시 probe는 `CKContainer.accountStatus == .available`을 확인하고 private database에 무작위 이름의 임시 custom zone을 만들었다.
- CKAsset 1 KB, 64 KB, 1 MB를 각각 저장한 뒤 다시 읽어 byte 수와 내용을 비교했다. 한 번의 개발 환경 측정에서 save는 각각 2.172초, 1.550초, 1.018초였다. 표본 1회의 결과이며 지연 목표나 Apple 서비스 보장이 아니다.
- 같은 record를 두 번 읽은 후 한 복사본을 저장하고 stale 복사본을 저장했을 때 각 크기에서 `serverRecordChanged`가 반환됐다. 이는 `CKDatabase.save` 기본 충돌 정책의 동작 확인이다. 최종 어댑터는 계획대로 `ifServerRecordUnchanged`를 명시해야 한다.
- 테스트 전용 zone은 성공 종료 후 삭제했다. 이 결과는 Mac 개발 환경 한 곳의 POC이며 양쪽 기기 동기화 증거가 아니다.

### iPhone CloudKit private database probe

- iPhone 16 Release 앱의 서명 entitlement에서 `CloudKit`과 `iCloud.com.whitehander.shufflenote`를 확인했다. CloudKit 계정 상태는 `available`이었다.
- Development private database의 무작위 test zone에 65,536-byte CKAsset을 저장한 뒤 같은 record를 다시 읽었다. 원본과 수신 payload hash는 모두 `7df71ef445707abc`로 일치했다.
- 테스트 zone `P1CloudKitSmoke-FD6E99A3-F7C1-4DBC-9112-493D8D2ED6B0` 삭제 결과도 `zoneDeleted: true`로 확인했다. 레코드 이름은 `SmokeRecord-E31BBD1B-98DB-4171-98C1-B0099C202639`다.
- 측정 결과 JSON의 시각은 `2026-09-23T22:52:48Z`이며, 이는 현지 `2026-09-24 07:52:48 KST`다. 이는 단일 기기에서의 signed private DB/CKAsset read-write 증거이며 iOS↔Mac 수렴이나 동기화 지연 성능을 증명하지 않는다.
- 임시 CloudKit harness를 제거한 뒤 안정 Release 앱을 다시 빌드·설치·실행했다. 검증 JSON `p1-cloudkit-smoke-result.json`과 `p1-sync-core-smoke-result.json`은 앱 Documents에 남아 있다. 기존 노트 DB나 사용자 문서는 수정하지 않았다.

### iPhone↔Mac CloudKit CRDT exchange probe

- 같은 Apple Development container `iCloud.com.whitehander.shufflenote`의 private database에서 무작위 test zone `P1CRDTConvergence-cb925284-82d6-4e28-9f1a-b3aac7e5b8d2`와 문서 `p1doc-cb925284-82d6-4e28-9f1a-b3aac7e5b8d2`를 사용했다. record type은 임시 `P1CRDTDocument`였고 payload는 실제 `ShuffleNoteSyncCore` Automerge saved bytes를 `CKAsset`으로 저장했다.
- Mac prepare phase가 공통 seed와 독립 Mac edit를 생성해 CloudKit에 저장했다. `seedText`는 `P1 seed 🌙 cb925284-82d6-4e28-9f1a-b3aac7e5b8d2`, `macText`는 같은 seed에 `+mac`을 추가한 문자열이었다. hash는 `seedBytesHash: 41c79db606f13e73`, `macBytesHash: c0ea2c99fe47d88d`였다.
- iPhone 16 Release 앱을 임시 hook 포함 상태로 빌드·설치한 뒤 launch 직전에 `devicectl list devices`로 `Mark‘s iPhone 16` state가 `available (paired)`임을 확인했다. 첫 launch 시도는 `--environment-variables` 형식을 잘못 전달해 devicectl `DecodingError`가 난 것이며 앱 실행 증거로 보지 않는다. `DEVICECTL_CHILD_` 환경변수 방식으로 재시도한 launch는 `Launched application with com.whitehander.shufflenote bundle identifier.`를 반환했다.
- iPhone phase는 CloudKit에서 seed/Mac CKAsset bytes를 읽고 seed에서 독립 phone edit를 만든 뒤 phone bytes와 phone-merged bytes를 다시 CloudKit에 저장했다. 회수한 `p1-crdt-phone-result.json`은 `ok: true`, `accountStatus: available`, `containsSeed/containsPhoneEdit/containsMacEdit: true`, `phoneMergedReloadTextMatches: true`였다. `phoneText`는 `... +phone`, `phoneMergedText`는 `... +phone +mac`였다. hash는 `phoneBytesHash: 59fe2ccfc38c8efa`, `phoneMergedBytesHash: 29b0ac8324eb9324`였다.
- Mac finalize phase는 iPhone이 저장한 phone/phone-merged CKAsset bytes를 다시 읽고 Mac 쪽 문서를 재로드한 뒤 phone 문서와 merge했다. 결과는 `ok: true`, `didConverge: true`, `containsSeed/containsPhoneEdit/containsMacEdit: true`, `macMergedReloadTextMatches: true`였고 `macMergedText`와 `phoneMergedText`가 모두 `P1 seed 🌙 cb925284-82d6-4e28-9f1a-b3aac7e5b8d2 +phone +mac`로 일치했다.
- Mac finalize가 같은 phase에서 테스트 zone을 삭제했고 결과 JSON의 `zoneDeleted`가 `true`였다. 임시 harness source는 결과 수집 후 제거했다. Automerge heads/state는 현재 `ShuffleNoteSyncCore` public API가 노출하지 않아서 직접 기록하지 못했고, 저장 bytes hash와 save/reload 후 text 일치로 재시작 수렴을 확인했다.
- 이 probe는 실제 양쪽 앱/기기에서 동일 CloudKit private DB를 거친 CRDT byte 교환과 대칭 merge/reload 수렴 증거다. 반복 지연 측정, 네트워크 장애, push delivery, production container, 실제 editor 입력 경로는 검증하지 않았다.

## P1에 남은 통과 조건

- 한글 IME composition 상태를 native에서 노출하고, 조합 중 원격 화면 patch 지연, 선택·커서 anchor 왕복, undo/redo 스택 보존을 실기기에서 검증한다.
- CKAsset 실측은 여러 번과 네트워크 조건별로 반복하되, CloudKit 지연 상한을 약속하지 않는다.

위 조건을 통과하기 전에는 로컬 SQLite/outbox 구현(P2)을 시작하지 않는다.

### Undo manager 분리 재현 (UIKit 단독)

- React Native 경로와 UIKit 동작을 분리하기 위해 `/tmp/shufflenote-undo-probe`의 임시 Swift Package `UndoProbe`에 두 개의 iOS XCTest를 만들었다. iPhone 17 Pro Max / iOS 26.5 simulator에서 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -quiet -scheme UndoProbe -destination 'platform=iOS Simulator,id=1F60BDB3-5479-4729-972C-E378F6AE842B' test`가 종료 코드 0, 2 passed / 0 failed였다. 결과 bundle은 `~/Library/Developer/Xcode/DerivedData/UndoProbe-ctimkwtbyahbqqfjtstitogmbkrt/Logs/Test/Test-UndoProbe-2026.09.24_13-51-27-+0900.xcresult`이다.
- 양쪽 테스트는 `UITextView.insertText("X")`로 로컬 입력 후 `setMarkedText("ㅎ", ...)`로 한국어 조합 범위를 만들었다. 하나는 undo registration을 끈 동안 원격 append를 `attributedText`로 적용했고, 다른 하나는 전체 `text`를 교체했다. 둘 다 원격 반영 전 `markedTextRange != nil`, 전체 문자열 적용 뒤 `markedTextRange == nil`, undo 뒤 문자열 `ab cd +remote`를 확인했다. 즉 이 standalone UIKit 조합에서는 두 setter 모두 조합 상태를 종료했지만 undo는 로컬 `X`와 조합 입력을 취소하고 원격 append를 남겼다.
- 이 결과는 이전 RN `RCTUITextView` simulator probe와 다르다. 그 probe는 ShuffleNote의 실제 RN view class에 native hook을 붙여 `canUndoAfterLocalInsert: true`였으나 `afterUndo`가 `abXㅎ cd +remote` 그대로여서 `undoPreservedRemoteAppend: false`였다. UIKit 단독 결과로 RN controlled `value` setter, JS selection/value 왕복, 실제 키보드 IME의 안전성을 대신 입증할 수 없다. 특히 원격 전체 문자열 적용은 조합을 끊으므로 ShuffleNote에서는 composition 동안 보류해야 한다.
- `MarkdownWysiwygEditor → WritingEditorSurface → useWritingDraft.handleChangeText` 경로는 현재 `EditorTextChange`를 계산해 전달하지만 hook에서 `_editChange`를 무시하고 문자열 draft만 갱신한다. 이를 CRDT inverse-operation으로 연결하거나 native 원격 patch로 바꾸는 코드는 아직 없다. 실기기/실제 키보드와 RN controlled path에서 원격 patch 후 내 편집만 undo/redo하고 상대 변경을 유지하는 통과 증거가 없으므로 P1은 미통과이며 P2 SQLite/outbox를 시작하지 않는다.
- 이 실험은 `/tmp` 전용 XCTest였고 앱에 hook을 추가하거나 설치하지 않았다. 테스트 package는 실험 종료 후 제거했다. 결과 요약은 `docs/sync/p1-native-undo-probe-result.json`에 보존한다.

### React Native controlled editor 격리 하네스 준비

- 실제 `MarkdownWysiwygEditor`가 포함된 test-only JS entrypoint를 임시로 만들고 Release iOS Simulator app으로 빌드했다. 빌드 설정은 `ENTRY_FILE=index.p1EditorHarness.ts`, bundle ID `com.whitehander.shufflenote.p1editorprobe`, `CODE_SIGNING_ALLOWED=NO`, 빈 `CODE_SIGN_ENTITLEMENTS`였다. 표준 `App.tsx` / database bootstrap은 import하지 않았고 test entrypoint는 실제 controlled `MarkdownWysiwygEditor`만 렌더했다.
- Xcode Release Simulator build는 성공했다. 별도 bundle ID로 설치·launch 후 화면에서 test-only banner, synthetic `ab cd` value, 실제 iOS 한국어 키보드를 확인했다. 테스트 bundle의 data container는 기본 `com.whitehander.shufflenote` 앱과 다른 ID였으며 CloudKit entitlement 없이 실행됐다. 따라서 이 시도는 사용자 노트 DB와 CloudKit 계정을 열지 않았다.
- 임시 native observer는 bundle ID와 `p1-editor-text-input` test ID가 일치하는 React Native `RCTUITextView`의 text, selection, `markedTextRange`, `canUndo`/`canRedo`만 읽어 Documents JSON을 썼다. 원격 변경은 JS `value` 변경으로 발생하도록 하네스가 구성됐다. observer가 생성한 실제 최초 snapshot은 `docs/sync/p1-editor-controlled-harness-observer.json`이다.
- 관측 snapshot은 `foundTextInput: true`, `className: RCTUITextView`, text `ab cd`, selection 5–5, `markedRange: null`, `canUndo: false`, `canRedo: false`였다. 이는 JS controlled editor에서 native RN view를 찾아 상태를 읽는 연결 경로만 확인한다. 아직 로컬 입력 이벤트, 원격 JS value 갱신, selection 재배치, composition 중 업데이트, undo/redo 동작을 실행하거나 증명하지 않았다.
- Debug build는 `SKIP_BUNDLING=1`이라 기존 Metro의 기본 App을 표시해 하네스 실행으로 세지 않았다. Release bundle은 맞는 test entrypoint를 포함했고 harness 화면을 표시했다.
- UI 자동화 여부 확인 중 `simctl io` 도움말에는 screenshot/video/display 입출력만 있고 키보드 이벤트 입력 기능이 없었다. CUA는 Mac이 잠겨 자동 unlock이 되지 않는다고 보고해 Simulator 화면 입력을 진행하지 않았다. 잠금을 우회하거나 AppleScript/System Events로 입력을 보내지 않았다. 실제 Korean IME 조합과 keyboard undo/redo는 이후 사용자가 Mac을 잠금 해제한 상태의 Simulator 또는 실제 iPhone에서 수동 확인해야 한다.
- 임시 entrypoint, component prop/testID, SceneDelegate observer, 빌드 결과와 설치된 Simulator harness를 정리했다. 앱 제품 동작은 바꾸지 않았고 실제 iPhone/키보드 입력 경로가 미검증이므로 P1은 계속 미통과이며 P2는 시작하지 않는다.

### `EditorTextChange` 소비 경로 점검 (2026-09-24)

- 현재 `MarkdownWysiwygEditor`는 native `onChangeText`마다 현재 UTF-16 selection과 이전/다음 문자열로 `EditorTextChange`를 만들고, 목록 자동 변환이 없는 정상 변경은 `WritingEditorSurface`를 거쳐 `useWritingDraft.handleChangeText(text, editChange)`에 전달한다. 따라서 이 값이 사라져서 발생한 undo 실패는 아니다.
- `useWritingDraft`가 두 번째 인자를 `_editChange`로 받되 사용하지 않는 것은 현재 단계에서 의도된 경계다. 이 hook은 기존 `persistWritingDraft`의 전체 문자열 `addNote`/`updateNote` 호출만 수행하며, Expo native module도 아직 `runSyncCoreSmokeTest`만 노출한다. 문서 session, base heads, 설치별 actor, transaction/outbox, marked-text 상태, 원격 patch origin 또는 CRDT inverse change를 전달하거나 저장할 API가 없다.
- 이 상태에서 `editChange`를 `ShuffleNoteSyncDocument.replaceText` 또는 기존 Drive save에 연결하면, remote merge와 로컬 저장을 같은 transaction으로 묶지 못하고 조합 중 화면 교체를 막을 수도 없다. 특히 `replaceText`는 현재 코어 텍스트 전 범위를 splice하므로 P1의 "내 변경만 undo/redo하고 원격 변경을 보존" 계약을 구현하지 못한다. P2/P4 이전의 제품 코드 소비는 하지 않았다.
- 권장 연결 계약은 P4에서 열린 문서 session이 native marked-text 상태가 없고 `previousText`와 해당 session의 base heads가 일치할 때만 Unicode-scalar range의 insert/delete를 core transaction으로 제출하는 것이다. 원격 merge는 먼저 durable apply하고, marked text가 끝날 때까지 UI patch를 보류하며, 이후 CRDT anchor로 selection을 복원해야 한다. undo/redo는 과거 전체 문자열을 setter로 다시 쓰지 않고 그 session이 기록한 local operation의 inverse로 표현해야 한다.
- 이 판단은 iOS simulator의 synthetic `RCTUITextView` probe가 remote-style append 뒤 undo 보존에 실패한 결과와도 일치한다. 실제 Korean IME·controlled value·platform undo/redo의 통과 증거는 아직 없으므로, 이 기록은 구현 완료나 P1 통과 근거가 아니다.

### iPhone 16 실기기 controlled editor 관찰 (2026-09-24)

- 별도 Release test bundle `com.whitehander.shufflenote.p1editorprobe`로 실제 `MarkdownWysiwygEditor`와 `RCTUITextView`를 띄웠다. 표준 앱, 사용자 notes DB, iCloud/CloudKit은 열지 않았다. bundle ID와 testID로 제한한 임시 native observer가 text, selection, `markedTextRange`, `canUndo`, `canRedo`를 100ms 주기로 test app Documents에 기록했다. 테스트 앱, observer source, 하네스 entrypoint와 빌드 산출물은 회수 후 제거했다.
- 1,200개 native sample 중 synthetic remote JS controlled-value append `[REMOTE-P1]`는 1,124개 sample에 남았다. 두 번째 입력 run에서 remote 적용 직전 sample 420은 text `기준 gks문장`, selection 6–6, `canUndo=true`였고, 첫 remote 적용 sample 490은 text `기준 gks문장 [REMOTE-P1]`, selection 18–18, `canUndo=false`, `canRedo=false`였다. 따라서 전체 문자열 controlled update는 로컬 입력을 남기지만 커서를 끝으로 옮기고 native undo stack을 지웠다.
- 전체 관찰에서 `markedTextRange`는 0회였고 `canRedo=true`도 0회였다. iPhone Mirroring은 Mac 키보드 입력을 지원하지만 이 물리기기 경로에서는 화면 키보드가 표시되지 않아 한글 키 입력이 확정됐다. Apple 문서도 Mirroring에서 Mac keyboard로 입력하는 동작을 설명한다: [Control your iPhone from your Mac](https://support.apple.com/guide/iphone/control-your-iphone-from-mac-iph505911a40/27/ios). 따라서 이 실행은 composition 중 동작과 실제 undo/redo 완료를 검증하지 못한다.
- 관찰 JSON: `.omo/evidence/p1-physical-editor-native-observer-undo-redo.json` (1,200 samples; SHA-256 prefix `936280`). 후속 UI 단축키 시도는 observer가 native undo/redo 상태 변화를 포착하지 못했으므로 성공으로 계산하지 않는다.
- 판정: **P1 미통과**. 실기기 controlled-value 원격 갱신이 selection/undo 조건을 깨는 실패 증거를 추가했다. 한글 IME marked-text 중 원격 갱신과 local-only undo/redo는 여전히 검증 공백이다. 원격 변경 적용 시 커서·undo history를 보존하는 수정 및 실제 marked composition 기반 재검증 전까지 P2를 시작하지 않는다.

### 반복 CloudKit CKAsset 지연 측정 (Development private DB)

- 2026-09-24, 서명된 `com.whitehander.shufflenote` 앱 identity/profile 및 `iCloud.com.whitehander.shufflenote` 컨테이너를 썼다. 계정 상태는 `available`; 테스트 레코드는 무작위 임시 zone `P1AssetLatency-*` 안에 두었고 합성 payload만 사용했다. 기기는 Mac17,8 / macOS 27.0, 기본 경로 `en0` (Wi‑Fi), network shaping 없이 한 조건만 측정했다.
- 각 payload는 정확히 1,024 / 65,536 / 1,048,576 bytes이고 크기별 10회다. 각 샘플마다 CKAsset 저장과 같은 record fetch 시간을 따로 재고 다운로드 asset bytes의 SHA-256을 업로드 payload와 비교했다. 전체 30회에서 hash match가 확인됐다.
- 결과 (초, median [min–max]):
  | Payload | Upload | Download | Runs |
  |---:|---:|---:|---:|
  | 1 KB | 1.460 [1.416–2.212] | 0.323 [0.314–0.339] | 10 |
  | 64 KB | 1.496 [1.414–1.573] | 0.329 [0.319–0.396] | 10 |
  | 1 MB | 1.834 [1.593–2.171] | 0.333 [0.326–0.388] | 10 |

- 테스트 zone은 측정 후 `deleteRecordZone`이 오류 없이 반환되어 제거됐다. 개별 샘플 시간, payload hash, 조건과 복원 방법은 `docs/sync/p1-cloudkit-asset-latency.json`에 기록했다. 프로세스는 결과 JSON을 signed app sandbox 밖 `/tmp`에 쓰지 못해 종료 코드는 2였지만, 30개 API 요청과 zone cleanup은 그 전에 완료됐고 원본 로그에 각 latency/hash 결과가 남았다. 기록한 payload SHA-256은 harness와 같은 결정적 generator로 재계산했고, 수신 hash 일치는 harness가 직접 비교해 출력한 `hash=true`에 근거한다.
- 이는 macOS host와 단일 Wi‑Fi 네트워크 조건에서의 개발용 CKAsset 왕복 표본이다. Wi‑Fi 신호/실효 대역폭과 다른 네트워크/오프라인 조건은 측정하지 않았고, Apple 서비스 지연 보장이나 iPhone↔Mac 화면 동기화 SLA를 의미하지 않는다.
