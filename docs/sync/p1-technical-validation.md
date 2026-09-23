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
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNoteCloudKit -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES -quiet build` — 성공. 별도로 전체 앱 링크는 React Native/Expo C++ 심볼 오류로 실패해 앱 설치·실행 및 native smoke-test 호출은 미검증이다.
- `app.json`은 iOS CloudKit 서비스를 선언한다. 실제 iPhone 서명 프로필/계정에서의 entitlement는 확인하지 않았다.

### CloudKit Development CKAsset probe

- 프로필과 Apple Development identity로 macOS 앱을 서명하고, 서명 entitlement에 `CloudDocuments`, `CloudKit`, 컨테이너 `iCloud.com.whitehander.shufflenote`, `Development` 환경이 포함되는지 검사했다.
- 임시 probe는 `CKContainer.accountStatus == .available`을 확인하고 private database에 무작위 이름의 임시 custom zone을 만들었다.
- CKAsset 1 KB, 64 KB, 1 MB를 각각 저장한 뒤 다시 읽어 byte 수와 내용을 비교했다. 한 번의 개발 환경 측정에서 save는 각각 2.172초, 1.550초, 1.018초였다. 표본 1회의 결과이며 지연 목표나 Apple 서비스 보장이 아니다.
- 같은 record를 두 번 읽은 후 한 복사본을 저장하고 stale 복사본을 저장했을 때 각 크기에서 `serverRecordChanged`가 반환됐다. 이는 `CKDatabase.save` 기본 충돌 정책의 동작 확인이다. 최종 어댑터는 계획대로 `ifServerRecordUnchanged`를 명시해야 한다.
- 테스트 전용 zone은 성공 종료 후 삭제했다. 이 결과는 Mac 개발 환경 한 곳의 POC이며 양쪽 기기 동기화 증거가 아니다.

## P1에 남은 통과 조건

- iOS 실기기 또는 iCloud 계정이 구성된 iOS 테스트 환경에서 `runSyncCoreSmokeTest`를 실제 호출하고 signed CloudKit private database 작업을 검증한다.
- iPhone과 Mac에서 같은 CRDT bytes를 교환해 두 방향 수렴·재실행을 확인한다.
- React Native UTF-16 range 변환 및 한글 IME composition, 선택, 커서, undo/redo를 검증한다.
- 전체 iOS app target의 link/build 실패 원인을 확인하고 설치·실행한다.
- CKAsset 실측은 여러 번과 네트워크 조건별로 반복하되, CloudKit 지연 상한을 약속하지 않는다.

위 조건을 통과하기 전에는 로컬 SQLite/outbox 구현(P2)을 시작하지 않는다.
