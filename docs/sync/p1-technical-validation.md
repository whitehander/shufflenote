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
- 연결된 `Mark‘s iPhone 16`에 Release 앱을 Apple Development identity와 기존 profile로 빌드하고 설치·실행했다. 서명 entitlement에는 `CloudDocuments`, `CloudKit`, `iCloud.com.whitehander.shufflenote`가 있고 profile은 해당 기기를 포함한다. profile은 Development와 Production 컨테이너 환경을 허용한다.
- smoke method를 JS에서 일회 호출하도록 한 임시 Release 빌드는 설치 후 실행 시 signal 5로 종료했고 결과 로그를 얻지 못했다. 테스트 호출 코드와 JS binding은 작업 트리에서 제거했다. 종료 원인이 core 함수인지 호출 harness인지 확인되지 않아 iPhone smoke와 CloudKit read/write는 미검증으로 남긴다.
- 별도 임시 UI harness로 iOS Simulator에서 native smoke method를 실제 호출했다. JSON 결과는 `success: true`, `didConverge: true`, `containsSeed: true`, `containsPhoneEdit: true`, `containsMacEdit: true`였고 최종 본문 `iPhone 초안 🌙 +phone +mac`이 표시됐다. 이는 simulator에서의 native bridge 실행, 양방향 CRDT merge 및 save/reload만 검증하며 실기기나 CloudKit 경로 증거는 아니다. harness는 소스에서 제거했다.

### CloudKit Development CKAsset probe

- 프로필과 Apple Development identity로 macOS 앱을 서명하고, 서명 entitlement에 `CloudDocuments`, `CloudKit`, 컨테이너 `iCloud.com.whitehander.shufflenote`, `Development` 환경이 포함되는지 검사했다.
- 임시 probe는 `CKContainer.accountStatus == .available`을 확인하고 private database에 무작위 이름의 임시 custom zone을 만들었다.
- CKAsset 1 KB, 64 KB, 1 MB를 각각 저장한 뒤 다시 읽어 byte 수와 내용을 비교했다. 한 번의 개발 환경 측정에서 save는 각각 2.172초, 1.550초, 1.018초였다. 표본 1회의 결과이며 지연 목표나 Apple 서비스 보장이 아니다.
- 같은 record를 두 번 읽은 후 한 복사본을 저장하고 stale 복사본을 저장했을 때 각 크기에서 `serverRecordChanged`가 반환됐다. 이는 `CKDatabase.save` 기본 충돌 정책의 동작 확인이다. 최종 어댑터는 계획대로 `ifServerRecordUnchanged`를 명시해야 한다.
- 테스트 전용 zone은 성공 종료 후 삭제했다. 이 결과는 Mac 개발 환경 한 곳의 POC이며 양쪽 기기 동기화 증거가 아니다.

## P1에 남은 통과 조건

- iPhone 실기기에서 `runSyncCoreSmokeTest`를 재현하고 signed CloudKit private database 작업을 검증한다. 기존 일회 호출 Release는 signal 5로 끝났으며 원인은 조사 중이다.
- iPhone과 Mac에서 같은 CRDT bytes를 교환해 두 방향 수렴·재실행을 확인한다.
- React Native UTF-16 range 변환 및 한글 IME composition, 선택, 커서, undo/redo를 검증한다.
- CKAsset 실측은 여러 번과 네트워크 조건별로 반복하되, CloudKit 지연 상한을 약속하지 않는다.

위 조건을 통과하기 전에는 로컬 SQLite/outbox 구현(P2)을 시작하지 않는다.
