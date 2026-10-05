# iOS 공유받기 및 임시 편집 창 구현 계획

작성: 2026-10-05. 조사 기준 커밋: `814c167ad9c2a31a9c496db9b96bef140980b4d1`.
계획 작성은 현재 상위 에이전트, 승인 후 구현은 `gpt-6-luna` 실행 에이전트가 담당한다. 상위 에이전트는 범위와 증거를 검토한다. 이번 변경은 이 계획 문서만이며 구현·테스트·빌드·설치는 수행하지 않는다.

## 1. 목표와 사용자 화면

- Safari 및 다른 iOS 앱의 공유 메뉴에서 ShuffleNote를 선택할 수 있게 한다.
- 공유된 일반 텍스트는 텍스트 그대로, Safari 페이지는 HTTP/HTTPS 주소를 초기 본문으로 표시한다. 자동으로 제목이나 Markdown 링크를 생성하지 않는다.
- 공유 확장이 임시 편집 시트를 표시한다. 왼쪽 닫기(X), 오른쪽 `Open`, `Save`, 나머지는 여러 줄 편집 영역이다. Inbox/Archive, 플래그, 태그, 별도 분류 선택은 없다.
- 초기 본문을 직접 수정하거나 끝에 추가 문구를 입력해 한 개의 일반 노트로 저장한다. Safari 예: `https://m.clien.net/service/\n\n나중에 읽기`.
- URL을 읽기 전용으로 잠그지 않는다. 사용자 편집 결과가 최종 본문이다.
- 초기에는 키보드를 자동으로 올리지 않아 바로 저장할 수 있게 한다. 편집 영역을 탭하면 키보드를 표시한다. 주소 뒤에 추가하기 쉽도록 초기 커서는 본문 끝에 둔다.
- `Save`: 로컬 공유 저장함에 내구성 있게 저장한 뒤 시트를 닫아 원래 앱으로 돌아간다.
- `Open`: 먼저 동일하게 저장하고 본 앱 열기를 요청한다. 열리는 경우 저장한 노트의 작성 화면으로 이동한다. 아래 플랫폼 제약 때문에 성공은 보장하지 않는다.
- 닫기 및 시트 취소: 노트를 만들지 않는다. 저장 중에는 버튼과 제스처 취소를 잠그고 중복 저장을 막는다.

범위는 iOS/iPadOS 공유받기다. Android 수신, macOS 공유 확장, 이미지/PDF/파일 첨부, 웹 본문 스크래핑, 위치 조회, 분류 기능, 서버 구축은 제외한다. macOS에는 기존 iCloud 경로로 노트가 전달될 수 있으나 새 공유 UI는 추가하지 않는다.

## 2. 확정된 제약과 제품 결정

Apple의 확장 안내는 본 앱 열기를 요청할 수 있는 예외로 Today 위젯을 설명하고, `UIApplication.shared` 접근을 확장에서 금지한다. 현행 `NSExtensionContext.open` 문서도 지원 여부가 확장 종류에 달려 있다고 명시한다. 따라서 Drafts 스크린샷만으로 같은 앱 열기 방식을 공식 지원되는 기능이라고 판단하지 않는다.

이 계획의 기본 정책은 공개 API로 한 번 열기를 요청하고, 거절 또는 3초 내 응답 없음이면 이미 저장한 내용을 유지하며 `저장했어요. ShuffleNote를 직접 열어 확인하세요.` 안내와 `닫기`를 표시하는 것이다. 실패 뒤 Save/Open을 다시 눌러 새 노트를 만들지 않는다. 다음 수동 실행에서도 해당 노트를 한 번 열 수 있도록 요청을 보존한다. 이 정책은 원래 요청의 자동 앱 열기를 완전히 충족하지 못한다. 사용자가 자동 앱 열기를 필수로 지정하면 이 부분의 구현 전에 추가 조사와 계획 수정이 필요하다.

Responder chain 우회, 비공개 API, extension-safe 검사 비활성화는 이 계획에 포함하지 않는다. 앱을 강제로 여는 성공을 완료 조건으로 허위 보고하지 않는다.

공유 확장과 본 앱의 private container는 서로 접근할 수 없으므로 App Group을 사용한다. 기존 사용자 DB를 App Group으로 옮기지 않는다. 공유 확장에서는 iCloud 연결을 기다리지 않는다. 본 앱이 다음에 실행될 때 가져오고 기존 동기화 설정/승인 게이트에 따라 전송한다. `Save`만 하고 본 앱을 열지 않으면 Mac 전달은 지연될 수 있다.

공식 근거:
- [확장 간 통신 및 API 제한](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionOverview.html)
- [공유 컨테이너·SQLite 동시 접근·Safari 전처리](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html)
- [NSExtensionContext.open](https://developer.apple.com/documentation/foundation/nsextensioncontext/open(_:completionhandler:))
- [확장 활성화 키](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/AppExtensionKeys.html)

## 3. 현재 코드 조사 결과

1. `app.json`에는 iCloud entitlement와 SyncCore 플러그인이 있지만 App Group과 공유 확장은 없다. 공유 수신 URL scheme도 지정되어 있지 않다.
2. `/ios`는 `.gitignore`로 제외된 생성물이다. Xcode 프로젝트 수동 수정만으로 완료하면 재생성 시 기능이 사라진다. 추적되는 플러그인과 확장 소스가 원본이어야 한다.
3. `plugins/withShuffleNoteSyncCore.js`는 Pods의 ShuffleNoteCloudKit target에 local Swift package를 연결하고 SceneDelegate를 생성한다. 현재 SceneDelegate는 최초 URL과 실행 중 URL을 React Native로 넘기지 않는다.
4. `modules/shufflenote-cloud-kit/ios/ShuffleNoteSyncCoreBridge.swift:databaseURL`은 `Documents/SQLite/shufflenote.db`를 쓴다. 앱 저장소를 이전하지 않고 이 경로를 보존한다.
5. `src/services/database.ts:insertNote`는 노트와 `sync_pending_notes`를 한 SQLite 트랜잭션으로 기록한 뒤 `commitSyncCoreLocalNote`를 호출한다. SyncCore 실패는 pending 기록으로 복구한다. 그러나 `INSERT OR REPLACE`라 공유 요청 중복 처리를 그대로 맡길 수 없다.
6. `src/store/useNotesStore.ts:addNote`는 매번 nanoid를 만든다. 공유 요청을 이 함수로 재생하면 중복 노트가 생기므로 전용 가져오기 함수를 사용한다.
7. `src/navigation/AppNavigator.tsx`는 mount에서 `hydrate`, active 복귀에서 sync와 자동 새 노트를 실행한다. `handleEditNote`는 `runWritingTransition`을 거쳐 기존 작성 내용을 저장한 뒤 노트를 연다. 현재 transition 진행 중 재호출은 새 action을 실행하지 않는다. 공유 Open 소비는 이를 고려해 대기/직렬화해야 한다.
8. `src/features/writing/writingText.ts:createCounts`는 JS 문자열 길이 및 공백 단위 단어 수를 사용한다. 공유 노트 가져오기에서도 이 함수를 그대로 사용한다.
9. 테스트 스크립트가 실제로 존재한다. 오래된 AGENTS의 '자동 테스트 없음' 설명보다 현재 `package.json`을 기준으로 검증한다.
10. `ShuffleNoteCloudKitModule.swift`는 `ShuffleNoteSyncMigrationSafety.cloudSyncApproved`를 확인한다. 공유 기능 때문에 이 게이트를 해제하거나 계정 동기화 정책을 바꾸지 않는다.

미검증: App Group 등록·프로비저닝 가능 여부, 실제 Safari payload 형태, 실제 기기의 `open` 결과, 확장 종료/본 앱 복귀 타이밍, iPhone→Mac 전달. 코드 조사만으로 검증된 것처럼 표현하지 않는다.

## 4. 고정 데이터 계약

식별자:
- App Group: `group.com.whitehander.shufflenote`.
- 확장 bundle: `com.whitehander.shufflenote.ShareExtension`, 표시 이름 `ShuffleNote`.
- 기존 team `52S49Y5M5W`, deployment minimum은 기존 생성 앱 설정과 일치시킨다.
- scheme `shufflenote`, URL `shufflenote://shared-note/<requestId>`; UUID만 포함한다. 본문은 URL에 싣지 않는다.

App Group 안 `ShareInbox/share-inbox.sqlite`를 공유한다. 새 Swift package `packages/ShuffleNoteShareCore`는 Foundation/SQLite3만 사용하며 Expo, UIKit, CloudKit, Automerge 의존성은 없다. 확장과 본 앱 네이티브 bridge가 같은 package를 사용한다.

`share_requests` schema v1:

```sql
CREATE TABLE IF NOT EXISTS share_requests (
  requestId TEXT PRIMARY KEY NOT NULL,
  schemaVersion INTEGER NOT NULL,
  content TEXT NOT NULL,
  createdAt INTEGER NOT NULL,
  sourceKind TEXT NOT NULL CHECK(sourceKind IN ('text','url')),
  openRequested INTEGER NOT NULL DEFAULT 0,
  imported INTEGER NOT NULL DEFAULT 0
);
PRAGMA user_version = 1;
```

- requestId는 확장 세션마다 한 번 생성한 소문자 UUID, noteId는 `share-<requestId>`이다. 같은 URL도 별도 공유 세션에서는 새 노트로 저장한다.
- createdAt은 저장 버튼을 처음 누른 시점의 정수 epoch 밀리초. 재시도 중에는 바꾸지 않는다.
- content는 UTF-8 최대 1 MiB, 공백만 있으면 저장 불가. 본문 자체의 앞뒤 공백/줄바꿈은 보존한다. 초과하면 자르지 않고 편집 가능한 오류를 표시한다.
- `openRequested=1`은 열기 의도가 아직 소비되지 않았다는 뜻이다. imported=1이어도 열기 의도가 남으면 행을 유지한다.
- queue는 SQLite WAL, `synchronous=FULL`, busy timeout 2초, 각 쓰기는 트랜잭션. successful COMMIT 후에만 저장 성공을 표시한다. 보존 수준은 표준 SQLite 보장 범위다.
- 최초 enqueue는 INSERT, 같은 세션의 재시도는 immutable 본문/createdAt 일치 검증 후 기존 행 반환. 저장 성공 이후 편집을 허용하지 않는다.
- 목록 DTO `{requestId,schemaVersion,content,createdAt,sourceKind,openRequested,imported}`. 미래 schema는 삭제/ack하지 않고 지원하지 않는 요청으로 보고한다.
- 본 앱의 `shufflenote.db`에 `share_import_receipts(requestId TEXT PRIMARY KEY NOT NULL,noteId TEXT NOT NULL,importedAt INTEGER NOT NULL)`를 추가한다. receipt는 가져온 노트를 삭제해도 유지한다. 이는 요청 재생으로 삭제한 노트가 살아나는 것을 막는다.

## 5. 공유 입력 정규화

`ShareInputLoader.load(inputItems)`는 전체 NSExtensionItem을 입력 순서대로 확인하며 provider의 대체 표현을 중복으로 합치지 않는다.

1. Safari 전처리 `public.property-list`의 `NSExtensionJavaScriptPreprocessingResultsKey.url`에서 HTTP/HTTPS 주소를 받으면 한 개의 페이지 주소만 사용한다. JS는 `window.location.href`만 반환하며 페이지 제목/본문/선택 텍스트를 수집하지 않는다.
2. 전처리 주소가 없으면 provider별로 HTTP/HTTPS `UTType.url`을 우선하고, 없으면 `UTType.plainText`를 읽는다. URL 파일 표현 `file://`은 받지 않는다. NSURL/NSString 반환 둘 다 처리한다.
3. URL의 대체 plain text가 같은 provider에 있으면 중복 추가하지 않는다. 텍스트만 공유한 Safari 선택문은 URL payload가 없는 경우 일반 텍스트로 처리한다.
4. provider에 지원 표현이 없으면 건너뛴다. 지원 표현 로드가 실패하면 다른 표현을 시도하고 모두 실패한 경우 저장을 막아 누락을 숨기지 않는다.
5. Safari 전처리 외 복수 지원 조각은 입력 순서대로 `\n\n`으로 합쳐 한 노트로 만든다. URL 포함이면 sourceKind=url. 로드 완료 순서로 본문을 정렬하지 않는다.
6. attributedContentText는 지원 provider 데이터가 전혀 없을 때만 plain string fallback으로 사용한다. 입력이 없으면 오류 안내와 닫기만 제공한다.
7. 총 입력 로드 timeout 10초. 세션 취소 시 지연 callback을 무시하고 UI 업데이트는 MainActor에서 한다. 네트워크 요청으로 URL 메타데이터를 조회하지 않는다.

확장 Info.plist는 `com.apple.share-services`, principal class ShareViewController, `NSExtensionActivationSupportsText=true`, WebURLWithMaxCount=10, WebPageWithMaxCount=1, Safari JS preprocessing 지정. 이미지/영화/파일 지원 키와 TRUEPREDICATE는 추가하지 않는다. 실제 Safari URL+보조 preview payload로 활성화되는지 실기기에서 별도 확인한다.

## 6. 저장·가져오기·열기 상태 전이

확장: loading → editing → saving → saved → completed. Open이면 saved → opening → completed 또는 savedOpenFailed. 실패 saving → editing(error), 재시도는 같은 requestId. 취소 loading/editing → cancelled. saving 이후 취소는 비활성화한다.

- Save: enqueue가 COMMIT된 뒤 `completeRequest(returningItems:[])`. iCloud 또는 본 앱 실행을 기다리지 않는다.
- Open: enqueue(openRequested=1) COMMIT → `extensionContext.open(url)` → true이면 completeRequest, false/timeout이면 저장됨 안내를 유지한다. 확장이 종료되어도 openRequested 행은 남는다.
- 본 앱: bootstrap → pending 목록 조회 → `importSharedNote` → queue markImported → store publish → Open 의도 소비 → 기존 조건의 cloud sync.

`database.ts:importSharedNote(request)`는 bootstrap 완료 후 아래 순서를 지킨다:
1. requestId/버전/본문/시각 검증. schema 오류는 receipt를 만들지 않는다.
2. withTransactionSync 안에서 receipt가 있으면 alreadyImported 반환. receipt 없이 deterministic noteId가 notes/deleted_notes에 이미 있으면 충돌 오류로 보존한다. REPLACE하지 않는다.
3. 일반 INSERT로 notes 생성, `recordPendingSyncCoreChange(noteId,false)`, receipt INSERT를 같은 트랜잭션으로 COMMIT. counts=createCounts(content), likeScore=0, 위치=null, createdAt=updatedAt=request.createdAt.
4. 트랜잭션 이후에만 `commitSyncCoreLocalNote(note)`. 실패는 기존 pending 복구 경로에 남기며 공유 요청을 다시 생성하지 않는다.
5. import 결과는 `{status:'inserted'|'alreadyImported',noteId}`. 큐 ack 실패는 다음 실행에 receipt로 확인 후 재시도한다. receipt가 존재해도 notes를 다시 INSERT하지 않는다.

`shareCaptureService.drainSharedNotes()`는 single-flight Promise로 직렬화한다. 요청별 실패는 보존하고 나머지를 계속 가져온다. pending 큐 행은 imported로 전환하고, imported=1/openRequested=0일 때만 제거한다. store의 새 노트를 기존 notes에 ID 기반으로 합치고 사용자의 편집 draft와 preferences는 재hydrate하지 않는다.

Open 의도는 imported 노트가 살아 있는 경우만 `handleEditNote`의 저장 전환을 통해 연다. 여러 의도가 있으면 createdAt, requestId 순으로 가장 최신 한 개를 열고, 성공 후 이번 snapshot의 나머지 의도도 소비한다. 삭제된 노트는 다시 만들지 않고 의도만 소비한다. import 이후 들어온 새 요청은 다음 drain에서 처리한다.

URL 이벤트는 UUID 검증 및 큐/receipt 존재 확인을 거친다. 임의 deep link로 노트를 만들지 않는다. 실행 중/최초 URL 둘 다 처리한다. 성공적으로 편집 화면에 연결되고 전환 Promise가 끝난 뒤에만 `ackOpen`한다. 전환 진행 중에는 기다린 뒤 공유 열기를 수행하는 전용 wrapper를 두어 기존 runWritingTransition이 action을 버리는 문제를 피한다.

mount에서는 hydrate 직후 drain. active 복귀에서는 drain을 await한 후 기존 sync 및 자동 새 노트 로직을 실행한다. 이 복귀에서 Open 의도가 처리되면 자동 새 노트를 건너뛴다. 단순 Save import에서는 기존 자동 새 노트 설정을 그대로 유지한다. AppState callback의 async 작업은 catch로 오류를 처리한다.

## 7. 파일별 구현 지시

### 단계 A: 공유 저장함 코어
- 신규 `packages/ShuffleNoteShareCore/Package.swift`, `Sources/CSQLite/module.modulemap`, `Sources/CSQLite/shim.h`, `Sources/ShuffleNoteShareCore/ShareRequest.swift`, `ShareInboxRepository.swift`, `Tests/ShuffleNoteShareCoreTests/ShareInboxRepositoryTests.swift`.
- API는 `enqueue`, `listRequests`, `markImported(requestId)`, `ackOpen(requestIds)`로 고정. 삭제는 imported/open 조건을 SQL WHERE에 포함한다. App Group URL 주입은 caller에서 하고 package는 DB URL만 받는다.
- 완료: 두 연결 경쟁, 같은 UUID 재시도, COMMIT 전 오류, 재시작 읽기, ack 전 종료, imported/Open 유지 및 schema 오류 보존 테스트 통과. 기존 앱 DB와 SyncCore 소스는 이 단계에서 수정하지 않는다.

### 단계 B: 네이티브 시트와 생성 원본
- 신규 `native/ios/ShareExtension/ShareViewController.swift`, `ShareInputLoader.swift`, `SafariPreprocessing.js`, `Info.plist`, `ShareExtension.entitlements`.
- UIKit UITextView와 UIButton 사용. 기기 테마 및 Dynamic Type, VoiceOver 적용. 기본 화면/글자 색은 systemBackground/label, 강조색 systemBlue, 버튼 최소 44pt. 검정/노란 Drafts 테마를 그대로 복사하지 않는다. 시트 높이/키보드 회전은 UIKit safe area와 keyboardLayoutGuide로 처리한다.
- 로컬 문자열 `ko.lproj/Localizable.strings`, `en.lproj/Localizable.strings` 추가. 보이는 Open/Save는 두 언어 모두 해당 명칭, 접근성은 한국어에서 '저장하고 앱 열기'/'저장하고 닫기'. 첫 사용에서 앱 언어를 아직 모르므로 시스템 언어 사용.
- 신규 `plugins/withShuffleNoteShareExtension.js`; `app.json`에 scheme/App Group entitlement와 플러그인 등록. 플러그인은 원본 소스를 generated ios/ShuffleNoteShareExtension으로 복사하고 App Extension target 생성, host 의존성/Embed App Extensions(CodeSignOnCopy) 설정, local ShareCore package를 확장에 연결한다. `APPLICATION_EXTENSION_API_ONLY=YES`, `SKIP_INSTALL=YES`, Swift version/최소 iOS/team을 host와 일치시키고 device family 1,2.
- 재실행 시 기존 이름/UUID 관계를 재사용하여 target, package dependency, embed build file, 소스가 중복되지 않아야 한다. 앱/확장 signing profile은 각각 App Group 포함 여부를 확인한다. Developer portal 등록이 안 되어 있으면 명확히 보고하며 자동으로 대규모 계정 설정을 변경하지 않는다.
- `plugins/withShuffleNoteSyncCore.js`의 package-link helper는 기존 SyncCore 연결을 유지하면서 ShareCore도 ShuffleNoteCloudKit pod에 추가하도록 확장한다. 기존 SceneDelegate에 최초 connectionOptions.urlContexts 및 scene(openURLContexts:)를 RCTLinkingManager로 전달한다. 시작 직후 JS가 아직 없을 수 있으므로 최초 URL은 launchOptions의 .url로 넘기고 실행 중 이벤트와 중복 수신해도 requestId로 처리한다. 기존 scene/RN lifecycle 코드는 삭제하지 않는다.
- `plugins/README.md`에 재생성·서명·설치 및 Open 제약 기록.
- 완료: 반복 적용 structural fixture 테스트에서 target 1개, embed 1개, package product 각 1개. 기존 SyncCore와 SceneDelegate 시작 경로 유지. tests는 node:assert 및 기존 @expo/config-plugins/xcode 사용, 새 npm 패키지 추가 금지.

### 단계 C: 본 앱 가져오기
- 신규 `modules/shufflenote-cloud-kit/ios/ShuffleNoteShareInboxBridge.swift`: App Group resolve + ShareCore 호출. 그룹 접근 불가면 오류 반환, app-private 폴더 fallback 금지.
- `ShuffleNoteCloudKitModule.swift`, `ShuffleNoteCloudKit.podspec`, `src/ShuffleNoteCloudKitModule.ts`, `src/ShuffleNoteCloudKit.types.ts`에 목록/markImported/ackOpen API 및 DTO 추가. 기존 모듈에 메서드를 추가하므로 expo-module.config.json 모듈 목록 변경은 불필요하다.
- `src/ShuffleNoteCloudKitModule.web.ts` 및 Android 기존 모듈에는 같은 API의 empty/no-op 응답을 제공하여 기존 플랫폼 초기화가 실패하지 않게 한다. 호출 자체는 iOS guard를 둔다.
- `src/services/database.ts`에 receipt table과 위 importSharedNote 트랜잭션 추가. `insertNote`의 기존 일반 노트 동작은 변경하지 않는다.
- 신규 `src/services/shareCaptureService.ts` 및 테스트 가능한 순수 orchestrator `shareCaptureCore.ts`; 저장 dependency 주입으로 crash/retry를 테스트한다.
- `src/store/useNotesStore.ts`에 `mergeImportedNotes(notes)` 추가. ID 기준 병합, 기존 메모리 최신 수정은 보존, 새 노트는 createdAt DESC/id tie break. 호출 batch 후 sync는 한 번만 요청한다.
- `src/navigation/AppNavigator.tsx`에 mount/active/URL 처리를 한 경로로 연결하고, 기존 draft flush 후 새 노트 열기. `src/i18n/index.ts`에 import 실패 시 '공유한 노트를 아직 가져오지 못했어요. 다시 앱을 열면 재시도합니다.' 알림 문구 추가. 쓰기 UI와 auto-save 원래 동작을 재설계하지 않는다.
- 완료: 본 앱 미실행 Save, 중복 drain, 저장소 COMMIT 후 ack 전 종료, Open 전환 경쟁, 삭제 후 재처리 모두 데이터 손실/중복 없이 통과.

### 단계 D: 검증 및 승인된 설치
- 신규 `src/services/__tests__/shareCapture.test.ts`, `plugins/__tests__/withShuffleNoteShareExtension.test.js`, package Swift 테스트. package.json에 `test:share-capture`(기존 tsc+node 방식, shareCaptureCore 테스트 컴파일/실행) 및 `test:share-plugin`(node fixture 테스트)을 추가한다. DB 트랜잭션은 실제 simulator SQLite를 이용한 통합 시나리오로 별도 확인한다.
- 구현 승인 후 아래 검증을 순서대로 실행하고 로그/화면은 `.omo/evidence/ios-share-capture/`에 저장한다. 앱 설치는 실행 요청 범위에 포함됐는지 확인한다. 빌드 승인만을 실기기 설치 승인으로 해석하지 않는다.

## 8. 실행할 검증과 기대 결과

```sh
npm run typecheck
npm run test:share-capture
npm run test:share-plugin
npm run test:writing
npm run test:sync-merge
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteShareCore
```

기대: 모두 exit 0, 정상 입력/에러/중복/전환 순서 테스트 통과. 기존 writing/sync 테스트 회귀 없음. 위 명령은 이번 계획 단계에서 실행하지 않는다.

플러그인 재생성 검증은 별도 임시 checkout에서 수행한다. 현재 ios에는 기존 생성 상태가 있으므로 현재 저장소에서 `prebuild --clean`하지 않는다. 임시 checkout에서 기존 lockfile로 npm ci → `npx expo prebuild --platform ios --no-install` 두 번 → target/embed/package 관계 비교 → 기존 로컬 pod install 흐름 적용. 기대: 두 적용 결과의 의미상 관계 동일, 원본 diff 외 예기치 않은 변경 없음.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath .omo/evidence/ios-share-capture/sim-derived build
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl list devices
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'id=00008140-000979AE3082201C' -derivedDataPath .omo/evidence/ios-share-capture/device-derived build
```

기대: app 내 PlugIns/ShuffleNoteShareExtension.appex 존재, 앱/확장 실제 서명에 App Group 일치, extension-safe API 위반 없음. 기기 build/sign 불가능하면 app 삭제나 우회 대신 blocker 보고. 인증서/서명 상태는 조사 단계에서 확정하지 않았다.

실기기 설치가 승인된 경우 기존 앱을 삭제하지 않고 위 Release build의 `.app`을 install/launch한다. 주소는 프로젝트 지침의 UDID, 앱 경로는 이번 derivedData의 `Build/Products/Release-iphoneos/ShuffleNote.app`. 설치 전후 사용자 데이터 보존을 확인한다.

구현을 마칠 때 프로젝트 정책에 따라 macOS 안정 앱도 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer npm run macos:bundle:icloud`로 준비하고 bundle만 `/Applications/ShuffleNote.app`에 교체/재실행한다. 서명된 기존 bundle은 교체 전 별도 보관하고 Documents/SQLite/preferences/iCloud는 손대지 않는다. 계획만 작성하는 이번 단계에는 이 정책의 빌드/설치를 실행하지 않는다.

## 9. 실제 UI와 데이터 수용 시나리오

1. Safari 웹페이지 → 공유 → ShuffleNote 노출 → URL만 초기 표시 → 추가 문구 없음 → Save. Safari로 복귀, 다음 앱 실행에서 정확한 본문 노트 한 개.
2. 동일 페이지 → 문구 추가/URL 수정 → Save. 수정한 본문 그대로 별도 노트 한 개. 페이지 제목/중복 주소가 자동으로 붙지 않음.
3. 다른 앱의 한글·줄바꿈·이모지 선택 텍스트 → 공유. 원문 유지, counts는 createCounts와 동일.
4. X/스와이프 취소, provider 실패, 빈 본문, 1 MiB 초과. 미저장/오류 안내, 조용한 누락·잘림 없음.
5. 본 앱 강제 종료/비행기 모드 상태 Save → 확장 닫기 → 본 앱 시작. 노트 하나, 네트워크 불필요.
6. 저장 버튼 연타 및 강제 종료 경계(enqueue 뒤, app COMMIT 뒤 ack 전). 재실행 후 하나만 생성. 데이터 저장 완료 전 시트가 닫히지 않음.
7. Open: 주소+문구 저장 먼저 확인. API true면 앱 작성 화면에서 해당 노트; false/timeout이면 저장됨 안내. 후자에서 수동 실행 시 해당 노트 표시. 이 두 결과를 명시적으로 구분하여 보고.
8. 본 앱에 저장되지 않은 기존 draft가 있을 때 Open 의도 소비. 기존 draft가 먼저 저장되고 공유 노트가 열림. 자동 새 노트 정책이 공유 노트를 덮지 않음.
9. imported 노트 편집/삭제 후 stale 요청 재처리. 기존 수정 덮어쓰기/삭제 노트 부활 없음. 알 수 없는 UUID deep link는 새 노트 생성 안 함.
10. 공유 여러 번 후 앱 시작. 각 공유당 한 노트, Open 의도는 가장 최신 노트로 한 번 처리.
11. iCloud off/account unavailable/migration gate 닫힘: 로컬 저장 유지. 승인된 기존 sync 조건에서만 iPhone→Mac 전달 확인. Mac 실제 본문 관측이 없으면 전달 미검증으로 보고.
12. 작은 iPhone/iPad, 가로 화면, 큰 글자, VoiceOver, 한국어/영어, 밝음/어두움에서 닫기/Open/Save·키보드·커서 접근 가능. Inbox/Archive/flag/tag 없음.

## 10. 보존·롤백·최종 보고

- 조사 당시 tracked 변경 없음. `.build/` 및 다수 `.omo/evidence/` 미추적 산출물이 존재한다. 정리/삭제/계획 커밋 포함 금지.
- 작업 단계별 집중 커밋을 작성하고 diff/status 확인. push/PR/release는 별도 승인 없이 수행하지 않는다.
- 구현 rollback은 관련 커밋 revert 및 이전 정상 app bundle 재설치(삭제 없이). 새 receipt/queue 데이터는 제거하지 않는다. 이전 앱은 queue를 읽지 못하므로 신규 공유 저장함의 미가져오기 데이터가 남는다는 점을 안내한다. 재적용 시 다시 가져올 수 있다.
- App Group/entitlement 서명 실패는 사용자 데이터 이전이나 앱 삭제로 해결하지 않는다.
- 최종 보고: 변경 파일/커밋, 자동 검사 결과, iOS simulator build, 기기 build, 설치, 실행, Safari 실제 공유, Open API 반환 및 fallback, iPhone→Mac 전달, macOS 교체/실행을 각각 구분한다. 미검증 항목과 제한은 구체적으로 기록한다.
- 사용자 결정 대기: Open 실패 시 저장 유지+수동 실행 안내를 기본안으로 질문했다. 답변에서 반드시 자동 열기를 요구하면 본 계획의 Open 부분을 추가 조사한 뒤 수정하고 구현은 승인 전 시작하지 않는다.
