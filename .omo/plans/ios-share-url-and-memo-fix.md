# Safari 공유 URL 및 메모 시작 위치 수정 계획

작성일: 2026-10-05. 기준 커밋: `54990002a648ddb36f0e8145e645e7e25a770b1f`.
계획 작성: 상위 에이전트. 구현 승인 후 실행: 사용 가능한 `gpt-6-luna` 에이전트. 상위 에이전트는 diff와 증거를 검토한다. 모델을 사용할 수 없으면 대체 실행 전에 제한을 보고한다.
현재 단계는 조사·계획 문서 저장·커밋만 수행한다. 소스 수정, 테스트, 빌드, 설치는 시작하지 않는다. 이전 설치 승인은 이번 수정 계획의 구현 승인으로 간주하지 않는다.

## 목표와 사용자 동작

- Safari 페이지 공유 시 페이지 제목 대신 현재 페이지의 실제 HTTP/HTTPS URL을 표시·저장한다. query와 fragment를 유지하고 제목이나 Markdown 링크로 변환하지 않는다.
- URL 뒤에 정확히 `\n\n`을 추가한 편집 초안을 표시한다. 예: `https://example.com/read?q=1#part\n\n`. 커서는 두 개행 뒤, 메모 첫 글자를 입력할 위치에 둔다.
- 메모 `나중에 읽기`를 입력하면 최종 본문은 `https://example.com/read?q=1#part\n\n나중에 읽기`가 된다.
- 추가 입력 없이 Save를 누르면 URL과 두 개행도 그대로 저장한다. 저장 시 자동 trim하지 않는다. 사용자가 직접 수정한 내용이 최종 본문이다.
- 일반 텍스트 공유는 원문과 기존 줄바꿈을 유지하며 자동으로 두 개행을 추가하지 않는다.
- 키보드는 기존 정책대로 자동으로 올리지 않는다. 초기 선택 위치를 메모 시작점에 설정하며, 사용자가 이후 특정 위치를 탭하거나 커서를 이동한 결과는 존중한다.
- Save의 저장 후 닫기, Open의 저장 후 공개 API 열기 요청과 실패 안내는 유지한다.

비목표: DB schema/기존 노트 변환, 제목 기반 과거 노트 복구, 동기화 변경, Open 우회, UI 재설계, 새 의존성, 웹 메타데이터 네트워크 조회. 이전에 제목만 저장한 노트는 원래 URL을 알 수 없으므로 자동 복원하지 않는다.

## 확인된 원인과 미검증 부분

1. `native/ios/ShareExtension/SafariPreprocessing.js:run`은 이미 `window.location.href`를 반환한다. URL을 수집하는 JS는 수정하지 않는다.
2. `ShareInputLoader.load`는 전처리 결과를 `NSExtensionItem.userInfo`에서 찾는다. Apple 공식 경로는 attachments의 `NSItemProvider`에 `public.property-list`를 요청하고 반환 dictionary 안의 `NSExtensionJavaScriptPreprocessingResultsKey`를 읽는 것이다. 현재 코드는 이 provider 표현을 읽지 않는다.
3. 일반 provider 처리에서 URL 표현을 String으로 받으면 HTTP/HTTPS URL인지 검사하지 않고 `sourceKind=text`로 분류한다. provider 전체에서 URL을 우선하는 정책도 없어 제목 텍스트가 URL과 합쳐지거나 먼저 선택될 수 있다.
4. `ShareViewController.viewDidLoad`의 성공 분기는 `input.content` 그대로 설정하고 그 문자열의 UTF-16 끝에 커서를 둔다. 두 개행은 생성하지 않는다.
5. `ShareViewController.save`는 빈 값 판정에만 trim을 사용하고 실제 저장에는 원문을 넘긴다. `src/services/database.ts:importSharedNote`도 `request.content`를 보존한다. 저장 경로는 변경할 필요가 없다.
6. 사용자가 Safari 실제 공유에서 제목만 저장되는 것을 관측했다. 해당 세션 payload를 직접 수집하지는 않았으므로 어떤 provider 표현이 최종 제목을 공급했는지는 미검증이다. 위 공식 전달 경로 누락은 코드에서 확인된 결함이다.

공식 근거: [Apple: Accessing a Webpage](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html#//apple_ref/doc/uid/TP40014214-CH21-SW6). NSItemProvider의 property-list 결과를 읽는 절차를 근거로 한다.

## 수정 파일과 계약

원본 수정 파일:

1. `native/ios/ShareExtension/ShareInputLoader.swift`: `load`, URL 검증/표현 변환 함수, 단계별 provider 수집 함수.
2. 신규 `native/ios/ShareExtension/ShareEditorDraft.swift`: 편집 초기 본문과 선택 위치를 만드는 순수 함수.
3. `native/ios/ShareExtension/ShareViewController.swift`: 로드 성공 시 초안 적용 분기.
4. `plugins/withShuffleNoteShareExtension.js:configureTarget`: `targetFiles`에 `ShareEditorDraft.swift` 한 항목 추가.
5. 신규 `native/ios/ShareExtensionTests/ShareInputRegression.swift`: simulator에서 실행하는 회귀 검사 진입점.
6. 신규 `scripts/test-share-input.sh`: 해당 검사만 컴파일하고 simulator에서 실행하는 로컬 runner.

`ios/`는 생성물이다. 이 안의 파일만 고치는 방식은 금지한다. app.json, 공유 DB, React Native import/navigation, macOS 소스, 서명/App Group 값, native Info.plist 및 Safari JS는 수정하지 않는다.

`LoadedShareInput { content: String, sourceKind: String }` 계약은 유지한다. sourceKind는 기존 `url|text`만 쓴다. 여기의 content는 공유 원문이며 메모용 개행은 아직 포함하지 않는다.

신규 순수 값 `ShareEditorDraft { text: String, selection: NSRange }`와 `static func make(from input: LoadedShareInput) -> ShareEditorDraft`를 둔다. URL 입력은 마지막 연속 CR/LF만 제거한 뒤 `\n\n`을 추가한다. 일반 텍스트는 한 글자도 변경하지 않는다. selection은 `NSRange(location: text.utf16.count, length: 0)`이다. 사용자 편집·저장에는 이 함수를 다시 호출하지 않는다.

## 입력 선택과 비동기 상태 정책

전체 attachments를 item/provider 순서로 펼친다. 하나의 직렬 작업 큐에서 수집 결과·완료 상태를 관리한다. NSItemProvider callbacks는 작업 큐로 전달하고 마지막 UI 반영은 main queue에서 한다. completion은 성공/오류/10초 timeout을 합쳐 정확히 한 번만 호출한다. timeout 이후 도착한 callback은 무시한다. 10초 제한은 각 단계가 아니라 전체 로드에 적용한다.

단계 우선순위는 `property-list 전처리 → typed URL → 일반 텍스트 → attributedContentText`로 고정한다. 하위 단계를 먼저 완료해서 상위 결과를 덮어쓰지 않는다.

### A. 전처리 결과

- 모든 provider에 `hasItemConformingToTypeIdentifier(UTType.propertyList.identifier)`를 검사한다.
- 지원 provider에서 `loadItem`으로 읽는다. 반환 dictionary의 `NSExtensionJavaScriptPreprocessingResultsKey` dictionary 안 `url`을 읽는다. Swift dictionary/NSDictionary bridge, URL/NSURL/String/NSString 표현을 지원한다. Data property-list 표현이면 `PropertyListSerialization.propertyList`로 먼저 dictionary를 복원한다.
- 주소는 HTTP/HTTPS scheme과 비어 있지 않은 host를 검사한다. String은 검증에 사용한 앞뒤 whitespace 제거 값 그대로 반환하며 URL 재직렬화로 query/fragment를 재작성하지 않는다.
- 복수 결과는 callback 완료 순서가 아니라 원래 provider 순서 중 첫 유효 URL을 선택한다. 하나라도 유효하면 제목·다른 URL·attributedContentText를 붙이지 않고 `sourceKind=url`로 완료한다.
- 전처리 표현의 로드 실패/잘못된 dictionary/URL 키 누락은 다음 typed URL 단계로 넘어간다. 전처리 dictionary 키가 존재했거나 유효한 전처리 URL을 얻었으면 웹페이지 공유 신호로 기록한다.
- `NSExtensionItem.userInfo`의 기존 경로는 URL이 유효할 때만 호환 후보로 지원하되 공식 provider 결과보다 우선하지 않는다.

### B. typed URL

- 전체 provider의 `UTType.url` 표현을 읽고 순서대로 수집한다. URL/NSURL/String/NSString/UTF-8 Data를 공통 변환 후 HTTP/HTTPS 검증한다. String으로 받아도 `sourceKind=url`이다.
- 유효 URL이 있으면 중복 주소를 첫 등장 순서로 제거하고 `\n\n`으로 합친다. 일반 text provider 및 제목 fallback은 합치지 않는다.
- URL 지원 provider의 로드 실패/비웹 URL은 같은 provider의 plain-text 대체 표현이 실제 HTTP/HTTPS URL인 경우에만 복구한다. 사이트 제목을 URL 대체값으로 인정하지 않는다.
- URL 후보의 해결되지 않은 실패가 있으면 일부 주소만 저장하지 않고 `failed`를 반환한다. 전처리 단계가 이미 유효한 페이지 URL을 확정했으면 이 단계는 실행하지 않는다.
- 웹페이지 전처리 신호 또는 typed URL 표현이 있는데 유효 URL을 얻지 못하면 오류로 끝낸다. 제목만 저장하며 성공 처리하지 않는다.

### C. 일반 텍스트

- 웹페이지 신호와 URL 표현이 모두 없는 경우에만 실행한다. plain text String/NSString/UTF-8 Data 원문을 입력 순서로 합친다. separator는 기존 `\n\n`이다. 입력 내부 줄바꿈/이모지는 보존한다.
- 지원 text 표현 로드 실패가 있으면 `failed`; 지원 표현 자체가 없으면 attributedContentText fallback; 아무 내용도 없으면 `unsupported`다.
- plain text에 URL처럼 보이는 문자열이 있다는 이유만으로 sourceKind를 바꾸지 않는다. 선택 텍스트 공유의 원문 정책을 유지한다.

## 순서가 정해진 구현 단계

1. 위 원본 loader/controller/plugin, Safari JS, 저장 함수 및 git status를 재확인한다. 기존 사용자 변경과 계획 기준 이후 diff를 보존한다.
2. loader를 위 단계 정책으로 구현한다. 공개 completion 서명과 오류 enum을 유지한다. 새 네트워크 요청·site title 수집을 넣지 않는다. 완료 조건은 전처리 dictionary 주소가 제목보다 우선하고 typed URL String도 URL로 분류되는 것이다.
3. ShareEditorDraft를 추가하고 plugin의 source 목록에 포함한다. controller에서 로드 성공 시 draft.text를 한 번 설정한 다음 draft.selection을 설정한다. sourceKind/didFinishLoading은 기존대로 기록한다. 저장 중/저장 후 및 사용자가 이동한 커서에 초안 적용을 반복하지 않는다.
4. 아래 회귀 검사 runner를 작성한다. 앱 확장 원본 두 파일(loader와 draft)만 Foundation/UniformTypeIdentifiers와 함께 simulator 실행 파일로 컴파일한다. UI controller 및 DB를 테스트용으로 변형하지 않는다.
5. 회귀 검사 통과 후 Expo prebuild 및 Release 빌드로 원본 반영과 확장 embedding을 검증한다. 기기 설치 전 앱 bundle을 보관하고 업데이트 설치한다. 앱/데이터 삭제는 금지한다.
6. 실제 Safari 공유/추가 메모/Save/Open을 아래 수용 조건으로 확인한다. 기기 조작 수단이 없으면 자동 검사·설치·실제 UI 미검증을 구분하여 보고하고 사용자가 수행할 정확한 시나리오를 남긴다.
7. diff/status 검토 후 관련 파일만 집중 커밋한다. 구현 단계의 프로젝트 일상 macOS 설치 정책에 따라 기존 안정 빌드 절차도 수행하되 bundle만 교체한다. 계획 단계에는 수행하지 않는다.

## 회귀 검사와 검증 명령

`ShareInputRegression.swift`는 `@main` console 진입점, fixture별 NSItemProvider 및 `registerItem(forTypeIdentifier:loadHandler:)`, RunLoop 기반 비동기 대기, 실패 시 비영 종료를 사용한다. 타임아웃 검사에는 loader 내부에 기본값 10초인 fileprivate 구현 옵션을 테스트용 internal 호출 경로로 노출하고 검사에는 0.05초를 전달한다. 공개 load API의 기본 동작은 바꾸지 않는다.

필수 fixture/기대값:

| 입력 | 기대 결과 |
|---|---|
| property-list의 nested URL + 별도 제목 provider | URL만, sourceKind=url |
| 제목 callback이 먼저 완료, URL callback은 늦게 완료 | 여전히 URL만 |
| property-list Data 및 NSDictionary/NSString 표현 | 동일 URL |
| URL 타입으로 String/URL/UTF-8 Data 각각 반환 | 모두 URL 분류 |
| 잘못된 전처리 + 정상 typed URL | typed URL로 성공 |
| typed URL 실패 + 같은 provider plain text에 정상 URL | URL로 복구 |
| typed URL 실패 + 대체값 사이트 제목 | failed, 제목 저장 금지 |
| file URL + 제목 | failed, 파일·제목 저장 금지 |
| 한글·이모지·기존 개행의 text-only 공유 | 원문 유지, sourceKind=text |
| 복수 URL + 별도 제목 | 중복 주소 제거, 주소만 입력 순서로 합침 |
| 여러 일반 text / attributed fallback / 비지원 입력 | 순서 보존 / text / unsupported |
| 지연 provider + timeout + 늦은 결과 | completion 1회, 성공 재호출 없음 |
| URL 초안 | text=`URL\n\n`, selection.location=text.utf16.count |
| URL 끝 기존 CR/LF | 끝의 개행만 정확히 두 LF로 정규화 |
| 이모지 포함 일반 텍스트 초안 | text 그대로, selection은 UTF-16 길이 |

runner는 `DEVELOPER_DIR`를 설정하고 `xcrun simctl list devices available -j`에서 booted iPhone을 사용한다. 없으면 첫 available iPhone simulator를 boot하고 `simctl bootstatus -b`로 준비를 기다린다. 실제 iPhone은 건드리지 않는다. 출력 디렉터리는 `.omo/evidence/ios-share-url-and-memo-fix/`다. `xcrun --sdk iphonesimulator --show-sdk-path`와 host architecture에 맞는 `arm64-apple-ios15.1-simulator` 또는 `x86_64-apple-ios15.1-simulator`로 `swiftc -parse-as-library`를 실행한다. loader/draft/회귀 진입점 세 파일을 지정한 실행 파일을 `simctl spawn <simulatorUDID> <absolute-executable-path>`로 실행한다.

구현 승인 후 순서대로 실행:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer sh scripts/test-share-input.sh
npx expo prebuild --platform ios
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer pod install --project-directory=ios
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'id=00008140-000979AE3082201C' build
```

기대: 회귀 검사 exit 0, prebuild 성공, Pods 연결 유지, Release BUILD SUCCEEDED. 생성 프로젝트 Sources에 draft 파일이 있고 확장 Info.plist의 identifier/display name/version/build number가 정상이다. buildProductsDir는 이번 빌드 출력에서 확인하며 과거 DerivedData 경로를 고정하지 않는다. 현재 프로파일을 우선 사용하고 서명 재생성이 필요하면 이번 세션에서 승인된 자동 서명 범위만 적용한다.

설치는 검증된 Release app 경로로 `xcrun devicectl device install app --device 00008140-000979AE3082201C <이번-Release-app-절대경로>`; 실행은 `xcrun devicectl device process launch --device 00008140-000979AE3082201C --terminate-existing com.whitehander.shufflenote`를 사용한다. 모두 DEVELOPER_DIR를 지정한다. 앱 삭제/DB reset/EAS/App Store 배포는 없다.

## 실기기 수용 기준

1. 제목이 있는 Safari 페이지(예: 클리앙)를 공유한다. 시트 첫 부분에는 주소만 있고 제목은 없다. 주소 query/fragment도 실제 페이지와 같다.
2. URL 뒤에 빈 줄이 하나 있어 메모는 다음 줄에서 시작한다. 편집 시작 시 기본 입력 위치가 두 개행 뒤다. 다른 위치를 탭한 경우 사용자가 선택한 위치에 입력된다.
3. `나중에 읽기` 입력 후 Save: Safari로 복귀한다. ShuffleNote를 열면 `URL\n\n나중에 읽기`의 노트 하나가 생긴다.
4. 무입력 Save: URL과 두 개행이 보존된다. 제목은 저장되지 않는다.
5. Open으로 저장: 동일 본문이 저장된다. 공개 열기 API 거절 시 기존 안내가 유지되고 수동 앱 열기에서 동일 노트를 확인한다.
6. Safari 선택 텍스트 및 다른 앱의 한글·이모지 공유: URL 표현 없는 텍스트는 원문 그대로다.
7. X 취소는 새 노트를 만들지 않는다. 저장 버튼 연타는 한 노트다. URL 로드 실패는 제목 저장이 아니라 오류 안내다.

실제 Safari provider inventory가 필요하면 임시 개발 로그에 type identifiers, 선택 단계, 값 표현 타입, 성공/실패만 기록한다. URL 본문/사용자 텍스트는 로그에 남기지 않는다. 원인이 확인되면 임시 로그를 제거한 안정 빌드를 최종 설치한다.

## 롤백과 최종 보고

- 구현 커밋만 revert하고 보관한 이전 정상 bundle을 업데이트 재설치한다. 사용자 DB, 기존 노트, App Group queue/receipt, iCloud 설정과 프로파일은 제거하지 않는다.
- 기존 `.build/`와 `.omo/evidence/` 자료를 삭제하거나 커밋에 섞지 않는다.
- 최종 보고는 수정 파일/커밋, fixture 검사, iOS Release 빌드, 설치, 실행, Safari URL 실제 관측, 두 개행/커서 관측, 최종 저장 본문 관측, Open 결과, macOS 일상 설치를 각각 구분한다. 실제 payload 및 UI를 보지 못한 항목은 미검증으로 명시한다.
