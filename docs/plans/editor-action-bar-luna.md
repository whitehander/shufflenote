# iOS·macOS 고정 편집 Action Bar — Luna 구현 명세

작성일: 2026-10-02. 조사 기준 커밋: `15ed2ac56d`.
이 문서는 조사와 구현 계획이다. 앱 구현·빌드·설치는 아직 진행하지 않았다.
실행 모델: Luna. 아래 결정은 구현자가 다시 선택하지 않는다. 구현 승인 후 순서대로 실행한다.

## 1. 확정 요구사항과 범위

- 고정된 9개 버튼: **Copy, Cut, Delete, Share, +1, -1, Find, Undo, Redo**.
- Copy/Cut/Delete/Share는 **선택 영역이 있어도 항상 현재 편집기 본문 전체**에 적용한다. 저장된 이전 본문이나 노트 메타데이터를 사용하지 않는다.
- +1/-1은 기존 셔플의 `likeScore` 증가/감소다. 본문 숫자·폰트 크기·들여쓰기 변경이 아니다.
- Delete는 본문 전체 지우기이며 노트 레코드 삭제가 아니다. Cut/Delete는 각각 한 번의 Undo로 복구한다. 기존 노트 삭제 버튼은 유지한다.
- 설정에서는 9개 버튼의 **순서만** 변경한다. 추가/삭제/숨김/사용자 스크립트/그룹/색상 설정은 만들지 않는다.
- 적용 화면: iOS 작성 화면, Mac 메인 편집기, Mac 빠른 입력창. 셔플 카드·노트 상세 읽기 화면에는 새 바를 넣지 않는다.
- 기본 순서는 위 나열 순서다. 설정은 기기별 로컬 저장이고 iCloud 동기화하지 않는다.
- 기존 본문 저장·점수 저장·iCloud 경로를 재사용한다. SyncCore 스키마, CloudKit 레코드, Markdown 내보내기 형식은 변경하지 않는다.
- 새 패키지 의존성을 추가하지 않는다. iOS의 기존 ExpoModulesCore와 UIKit, Mac의 AppKit/SwiftUI를 사용한다.

## 2. Drafts 조사 결과와 이번 기능의 차이

공식 문서 조사이며 설치된 Drafts 앱을 직접 조작한 결과는 아니다.

1. Drafts Action Bar는 iOS 소프트웨어 키보드 위, Mac 편집기 아래에 배치된다. 공간이 부족하면 좌우 스크롤한다. 그룹별 액션과 다양한 설정을 지원한다. 이번 구현은 위치와 가로 스크롤만 참고하고 9개 고정 버튼으로 제한한다.
   출처: [Drafts Action Bar](https://docs.getdrafts.com/docs/editor/action-bar).
2. Drafts의 본문 검색은 문서 안의 결과를 표시하고 이전/다음 결과로 이동한다. 기본 검색 외에 치환과 고급 검색도 제공한다. 이번 구현은 문자열 검색·현재 결과 선택·이전/다음·결과 수만 제공한다.
   출처: [Drafts Find and Replace](https://docs.getdrafts.com/docs/editor/find).
3. Drafts는 편집기에 Undo/Redo/Find를 실행하는 API도 제공한다. 이번 구현에는 스크립트 실행 계층을 만들지 않고 실제 편집기의 명령으로 연결한다.
   출처: [Drafts Editor API](https://scripting.getdrafts.com/classes/Editor).

기술 참고: [Expo View와 view ref AsyncFunction](https://docs.expo.dev/modules/module-api/), [UITextView](https://developer.apple.com/documentation/uikit/uitextview/), [markedTextRange](https://developer.apple.com/documentation/uikit/uitextinput/markedtextrange), [Mac 공유 팝오버](https://developer.apple.com/documentation/appkit/nssharingservicepicker/show%28relativeto%3Aof%3Apreferrededge%3A%29).
SDK 사용법은 저장소의 Expo 55 / 설치된 ExpoModulesCore 선언을 우선한다. 최신 문서의 미설치 API를 도입하지 않는다.

## 3. 실제 코드에서 확인한 출발점

| 경로 | 현재 동작과 구현 제약 |
|---|---|
| `src/features/writing/screens/WritingScreen.tsx` | `WritingInputAccessory`는 Done 하나만 표시한다. 기존 키보드 내리기 스와이프와 위치 선택 화면이 있다. |
| `src/features/writing/components/WritingEditorSurface.tsx` | `MarkdownWysiwygEditor`와 위치/글자 수 배지를 조립한다. |
| `src/components/MarkdownWysiwygEditor.tsx` | 기본 경로는 controlled RN TextInput. `nativeSession`은 옵션이며 작성 화면에서 사용하지 않는다. Markdown 렌더러가 아니라 일반 문자열 + `- ` 목록 Enter 변환이다. |
| `src/features/writing/useWritingDraft.ts` | `handleChangeText` → `persistDraft`로 즉시 저장한다. `persistedNoteId`와 `latestDraftRef`를 소유한다. 로드·새 노트·원격 반영도 여기서 처리한다. |
| `src/navigation/AppNavigator.tsx` | 실제 전환은 activeRoute/editingNoteId 상태 변경이다. handleEditNote/handleRouteChange/triggerNewNote/triggerDeleteNote에서 마지막 native 본문을 저장한 뒤 상태를 바꿔야 한다. React Navigation beforeRemove 이벤트에 의존하지 않는다. |
| `src/features/writing/writingDraftPersistence.ts` | 기존 ID의 빈 본문은 update 가능하고, 저장 전 빈/공백 본문은 새 노트를 만들지 않는다. |
| `src/features/shuffle/screens/ShuffleScreen.tsx` | 좋아요/싫어요는 `setLikeScore(currentNote.id, 1/-1)`을 사용한다. |
| `src/store/useNotesStore.ts` | `setLikeScore`가 SQLite·Zustand·기존 iCloud 동기화를 처리한다. 음수 점수도 허용한다. |
| `modules/shufflenote-cloud-kit/ios/ShuffleNoteEditorSessionModule.swift` | 별도 실험 세션의 Undo/Redo·조합 입력·원격 append 코드. 현재 작성 화면은 attach하지 않으며 `p1a-seed/local/remote` actor와 진단 API가 있다. 이것을 production 작성 화면에 연결하지 않는다. |
| `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudKit.podspec` | Swift 파일 목록이 명시적이다. 새 Swift 파일을 목록에 추가하지 않으면 빌드에 포함되지 않는다. |
| `src/services/database.ts`, `src/types/note.ts` | iOS 설정은 SQLite preferences + UserPreferences. 읽기 SELECT/반환값/쓰기 UPDATE/바인딩까지 함께 수정해야 한다. |
| `macos/Sources/ShuffleNoteMac/CurrentLineTextEditor.swift` | 실제 편집기는 `CurrentLineTextView: NSTextView`, `allowsUndo = true`. 외부 문자열 교체 시 Undo를 비우며 native 본문 변경은 Coordinator에서 binding으로 전달한다. |
| `macos/Sources/ShuffleNoteMac/Views.swift` | `OrganizerView`의 `draftContent`/autosave, `EditorPane`, `QuickInputView`가 화면과 저장 흐름을 소유한다. |
| `macos/Sources/ShuffleNoteMac/NoteStore.swift` | 본문은 `updateNote(id:content:)`, 점수는 `adjustLikeScore(id:delta:)`. 점수 변경 경로에 새 sync 구현을 넣지 않는다. |
| `macos/Sources/ShuffleNoteMac/QuickInputController.swift` | 첫 비공백 입력에 노트를 만든다. 새로 만든 노트는 빈 본문이 되면 즉시 삭제한다. 액션으로 지운 직후 Undo가 동일 ID를 복구하도록 이 분기만 보완해야 한다. |
| `macos/Sources/ShuffleNoteMac/AppPreferences.swift` | UserDefaults + Published 설정. |
| `macos/Sources/ShuffleNoteMac/SettingsModalView.swift` | 설정 UI 삽입 지점. |
| `package.json` | `typecheck`, `test:writing`, `test:icloud-drive`, `test:sync-merge`가 실제 존재한다. `npm test`/Jest는 없다. |

## 4. 버튼별 명령 계약

| ID | 표시 | 동작 | 비활성 조건 |
|---|---|---|---|
| `copy` | Copy | 현재 raw 본문 전체를 일반 텍스트 클립보드에 쓴다. 커서/선택/Undo 유지. | 본문 길이 0 |
| `cut` | Cut | 전체 본문 클립보드 쓰기 성공 후 본문을 빈 문자열로 교체. 선택은 `(0,0)`. 하나의 Undo 기록. | 본문 길이 0 |
| `delete` | Delete | 클립보드 변경 없이 전체 본문을 빈 문자열로 교체. 선택은 `(0,0)`. 하나의 Undo 기록. | 본문 길이 0 |
| `share` | Share | 현재 raw 본문 전체의 plain text를 시스템 공유창으로 전달. 취소는 변경 없음. | 본문 길이 0 / 공유창 이미 열림 |
| `plusOne` | +1 | 현재 노트 ID에 delta `1`. 점수만 변경하고 같은 문서에 머문다. 셔플의 다음 카드 이동은 하지 않는다. | 현재 노트 없음 + 본문이 trim 후 빈 값 / 저장 중 |
| `minusOne` | -1 | 위와 동일, delta `-1`. 0 아래로도 내려간다. | 위와 동일 |
| `find` | Find | 이 편집기 안의 검색 UI를 열고 검색 입력에 포커스. 전체 노트 목록 검색과 별개다. | 편집기 문서 없음 |
| `undo` | Undo | 현재 문서 편집기의 가장 최근 본문 편집 취소. | `canUndo == false` |
| `redo` | Redo | 현재 문서 편집기의 취소한 본문 편집 재실행. | `canRedo == false` |

- Copy/Cut/Share에 Markdown 기호도 원문 그대로 포함한다. 위치·점수·날짜·frontmatter·노트 제목을 별도로 붙이지 않는다.
- 공백만 있는 본문은 Copy/Cut/Delete/Share 가능하다. 길이 0과 trim 후 빈 값을 구분한다.
- Undo/Redo는 본문 입력·목록 Enter·Cut/Delete를 다룬다. 점수 변경·클립보드·공유·설정 순서는 Undo하지 않는다.
- Cut/Delete의 Undo는 본문과 삭제 전 선택을 복구한다. Redo는 다시 빈 본문과 `(0,0)`이 된다.
- Undo 후 새 본문 편집을 하면 Redo를 비운다. Copy/Share/Find/점수 변경은 Redo를 비우지 않는다.
- 새 문서 전환 및 실제 외부 본문 교체는 해당 편집기의 Undo/Redo와 검색 상태를 초기화한다. 같은 문자열의 저장 echo와 점수만 바뀐 store 갱신은 초기화하지 않는다.
- 기존 노트의 본문을 지워도 ID·점수·생성일·위치 정보는 유지하고 기존 update 경로로 저장한다. `deleteNote`, `handleDeleteDraft`, `clearDraft`를 호출하지 않는다.

## 5. UI와 설정 사양

### Action Bar

- iOS: 편집기 UITextView의 `inputAccessoryView`에 한 줄 가로 스크롤 9개 버튼. 오른쪽 Done은 기존 키보드 닫기 보조 컨트롤로 고정하고 순서 설정에 포함하지 않는다.
- iOS 외부 키보드로 소프트웨어 키보드가 보이지 않을 때도 접근 가능하도록 같은 바를 native 편집기 아래에 표시한다. 두 바를 동시에 표시하지 않는다. `UIKeyboardWillChangeFrame`과 현재 창 좌표의 교차 높이로 표시 위치를 결정한다. 키보드가 아예 닫힌 상태도 편집기 아래 바를 사용한다.
- Mac: 메인 편집기와 빠른 입력창 아래에 한 줄 `ScrollView(.horizontal)` 바. Mac에는 Done이 없다.
- 버튼은 위 표의 짧은 텍스트 그대로 표시한다. 접근성 이름/tooltip은 언어별로 설명한다. +1/-1은 ‘좋아요 점수 1 올리기/내리기’로 설명한다.
- iOS 최소 터치 영역 44×44pt. Mac 버튼은 최소 높이 28pt, 바 최소 높이 36pt. Dynamic Type/접근성 큰 글씨에서는 높이를 늘리고 좌우 스크롤을 유지한다.
- 기존 색상 테마/배경/위치 배지/글자 수 배지를 보존한다. 바는 편집 영역 밖의 별도 높이를 차지하여 마지막 줄과 배지가 가려지지 않는다.
- 바의 가로 스크롤을 `WritingScreen` 키보드 내리기 PanResponder가 가로채지 않도록 기존 제스처는 본문 영역에만 적용한다.
- 연타는 입력 순서대로 처리한다. 점수 bridge 요청 하나 처리 중에는 점수 버튼 둘 다 비활성화하고, 공유창은 중복으로 열지 않는다.

### 순서 설정

- 섹션 제목: `편집 버튼 순서` / `Editor Button Order`.
- 설명: `위·아래 버튼으로 편집 버튼 순서를 변경합니다.` / `Use the up and down buttons to reorder editor buttons.`
- 9행, 각 행에 버튼 이름과 위/아래 이동 버튼. 첫 행의 위·마지막 행의 아래는 비활성화한다. 한 번 누르면 인접 두 항목을 교환하고 즉시 저장한다.
- 드래그 정렬은 이번 버전에 넣지 않는다. 동일한 동작을 양쪽 플랫폼에서 구현하며 새 의존성이 필요 없다.
- 추가 토글/삭제/초기화 버튼을 만들지 않는다. 화면으로 돌아오거나 열린 Mac 편집기를 보면 새 순서가 즉시 반영된다.
- Mac의 메인/빠른 입력은 동일 `AppPreferences` 인스턴스를 관찰한다.

### 저장 계약

`EditorActionID = copy | cut | delete | share | plusOne | minusOne | find | undo | redo`.
기본 배열: `[copy, cut, delete, share, plusOne, minusOne, find, undo, redo]`.

정규화 규칙은 두 플랫폼에서 동일하게 구현한다.

1. 배열이 아니거나 JSON 파싱 실패면 기본 배열.
2. 배열 안에서 허용 ID만 남긴다.
3. 중복은 처음 나온 항목만 유지한다.
4. 빠진 ID는 기본 배열 순서로 끝에 붙인다.
5. 최종 배열은 정확히 9개이며 각각 한 번씩 존재한다.

iOS `UserPreferences.editorActionOrder`는 ID 배열. SQLite 컬럼은 `editorActionOrder TEXT`에 JSON 배열을 저장한다. 기존 bootstrap migration 방식으로 컬럼을 추가하며 NULL/기존 설치는 기본값으로 읽는다. `StoredPreferencesRow`의 해당 필드는 배열이 아니라 `string | null`로 별도 정의한다. 기존 설정을 다시 쓰거나 DB를 재생성하지 않는다.
Mac UserDefaults 키는 `editorActionOrder`, 저장 형식은 `[String]`. Published 프로퍼티는 정규화된 `[EditorActionID]`이며 단일 setter를 통해 저장한다. legacy migration 목록에 키를 추가한다. note sync payload에는 넣지 않는다.

## 6. iOS 구현 구조 — 이 방식을 사용한다

**현재 RN TextInput의 private 내부 UITextView에 attach하는 실험 세션을 사용하지 않는다.** production 전용 작은 Expo native view를 기존 local module에 추가한다. 이유는 기존 화면에 Undo가 없고, controlled 문자열을 JS에서 교체하면 네이티브 조합 입력·Undo와 경쟁하기 때문이다. 화면/저장 로직을 바꾸는 것이 아니라 iOS의 본문 입력 표면만 native UITextView로 바꾼다. Android/web은 기존 `MarkdownWysiwygEditor` 그대로 유지한다.

### 새 파일과 정확한 책임

- `modules/shufflenote-cloud-kit/ios/ShuffleNoteWritingEditorModule.swift`: `Name("ShuffleNoteWritingEditor")`, `View(ShuffleNoteWritingEditorView.self)` 등록. View Events/Props와 view-ref 명령 `focus`, `blur`, `prepareForTransition`을 노출한다. `prepareForTransition`은 조합을 확정하고 다음 main run loop에서 마지막 committed `EditorChangeEvent`를 반환하는 Promise다. blur도 같은 확정 절차를 거친다.
  명령은 module-level 함수/tag lookup으로 만들지 않는다. `View(ShuffleNoteWritingEditorView.self) { AsyncFunction("prepareForTransition") { (view: ShuffleNoteWritingEditorView, promise: Promise) in ... } }`처럼 View 정의 안에서 owner view를 첫 인자로 받는다. focus/blur도 같은 방식이다. 다음 main run loop의 확정 snapshot에서 promise를 resolve한다. Swift 정확한 Promise/AsyncFunction 오버로드는 저장소 node_modules/expo-modules-core 선언을 따른다.
- `modules/shufflenote-cloud-kit/ios/ShuffleNoteWritingEditorView.swift`: ExpoView 안의 UITextView·placeholder·검색행·action accessory를 소유한다. UITextView delegate와 UndoManager의 유일한 편집 제어 주체다. Copy/Cut/Delete/Share/Find/Undo/Redo는 여기서 직접 실행한다. 점수만 JS에 이벤트를 보낸다.
- `modules/shufflenote-cloud-kit/ios/ShuffleNoteWritingEditorLogic.swift`: Foundation만 사용하는 검색 범위/목록 Enter/순서 정규화 helper. 변환은 기존 RN `transformListEnter`/`transformEmptyListExit`와 동일한 결과를 내도록 옮긴다. 서식 렌더러를 만들지 않는다.
- `src/features/writing/components/IOSWritingEditor.tsx`: `requireNativeViewManager('ShuffleNoteWritingEditor')` typed wrapper. 이벤트를 draft handler로 연결하고 스타일/문서 reset/순서/번역 labels를 props로 전달한다.
- `src/features/writing/editorActions.ts`: ID/default/정규화/reorder의 순수 TS 정의. iOS 설정·native wrapper가 같은 ID를 사용한다.

`expo-module.config.json`의 apple.modules에 새 모듈을 추가하고 podspec 명시 목록에 위 Swift 3개를 추가한다. 기존 CloudKit/실험 EditorSession 등록은 제거하거나 변경하지 않는다.

### Native ↔ JS 데이터 계약

native view props:

```ts
type EditorDocumentReset = {
  documentKey: string;
  resetVersion: number;
  text: string;
};
// 하나의 prop로 위 객체를 전달하여 key와 text를 원자적으로 적용한다.
// 추가 props: actionOrder, actionLabels, canAdjustScore, scoreBusy,
// placeholder, textColor, backgroundColor, selectionColor, colorScheme.
type EditorChangeEvent = {
  documentKey: string;
  resetVersion: number;
  sequence: number;
  text: string;
  selectionStart: number; // UTF-16
  selectionEnd: number;   // UTF-16
  cause: 'input' | 'cut' | 'delete' | 'undo' | 'redo';
};
type ScoreRequestEvent = {
  documentKey: string;
  resetVersion: number;
  requestID: number;
  text: string; // 실행 시점의 전체 본문. 미저장 입력도 포함한다.
  delta: 1 | -1;
};
type EditorStateEvent = {
  documentKey: string;
  resetVersion: number;
  marked: boolean;
  hasUncommittedInput: boolean;
};
```

Events는 `onContentChange`, `onScoreRequest`, `onEditingState`다. 구현 주석과 변수 이름은 기존 코드의 관례를 따른다. `prepareForTransition` 반환값과 이벤트는 같은 sequence를 사용하여 중복 영속화를 막는다.

- `documentKey`는 편집 세션 ID다. 기존 노트 로드는 `note:<id>`, 새 draft는 새 UUID를 생성한다. 새 draft가 첫 저장으로 ID를 얻어도 session key를 바꾸지 않는다.
- `resetVersion`은 새 노트/다른 노트 로드/clean draft에 외부 본문 반영 시에만 증가한다. 일반 local input·Undo·저장 echo·점수 변화에는 증가하지 않는다.
- native는 `(documentKey, resetVersion)`이 달라졌을 때만 reset.text를 UITextView에 적용하고 Undo/Redo·검색을 비운다. 동일 reset의 후속 React render는 본문을 덮어쓰지 않는다.
- 조합 중 외부 reset이 오면 최신 1개를 보관하고 조합 종료 후 적용한다. 이전 문서에서 대기하던 액션은 취소한다. 이벤트의 문서 key/version 불일치 또는 이미 처리한 sequence는 JS에서 버린다.
- 원격 본문 반영은 위 문서 전환 reset과 구분한다. onEditingState의 marked/hasUncommittedInput을 useWritingDraft의 ref로 보관하고, 둘 중 하나가 true면 기존 clean-draft 원격 반영 effect를 보류한다. committed 이벤트 저장 후 최신 store와 baseNote를 다시 평가한다. 조합 전에 읽은 원격 text를 예약했다가 local 편집 위에 덮어쓰지 않는다. 실제 사용자 문서 전환은 prepareForTransition을 먼저 완료하므로 marked 상태의 강제 reset이 정상 경로에서 발생하지 않는다.
- 사용자 입력은 native에서 유지한다. marked text 중간 상태는 영속화 이벤트로 보내지 않고, 조합 완료 시 전체 committed text를 한 번 전달한다. 조합 종료를 text/selection delegate 변화에서 확인한다. 조합 중 Done/새 문서 전환/화면 종료에는 먼저 `unmarkText()`하고 다음 main run loop에서 committed 이벤트를 전달한 뒤 전환/종료한다.
- 액션 탭 시 조합 중이면 `unmarkText()` → 다음 main run loop → key/version 재검사 → 현재 native 본문으로 실행한다. 입력 delegate 안에서 UIKit undo transaction을 강제로 닫거나 문자열을 치환하지 않는다.
- 일반 입력·목록 자동 Enter와 액션은 같은 native UndoManager를 쓴다. Cut/Delete는 별도 단일 undo group으로 기록하고 삭제 전 text/selection을 복구한다. programmatic echo/reset은 undo 기록하지 않는다. 자동 UIKit 등록과 수동 등록을 중복하지 않는다. Delete→Undo→Redo 실제 결과를 통과해야 다음 단계로 진행한다.
- 각 본문 변경 이벤트를 `draft.handleChangeText`에 한 번 전달하여 기존 counts·persistDraft·autosave를 유지한다. native 계층에서 SQLite/SyncCore를 직접 쓰지 않는다.
- Share는 `UIActivityViewController(activityItems: [text], ...)`. 현재 view에서 responder chain을 따라 presenting controller를 찾고 iPad popover sourceView/sourceRect를 Share 버튼으로 지정한다. 공유 중/종료 뒤 selection과 Undo를 보존한다.
- `WritingEditorSurface`는 iOS에서 새 wrapper, 그 외는 기존 editor를 렌더링한다. iOS 기존 RN InputAccessoryView를 제거하여 중복 바를 방지한다. Done과 키보드 스와이프는 native blur/Keyboard.dismiss로 동작한다.
- `WritingScreen`에서 native ref를 받아 문서 전환 전에 `await prepareForTransition()` 반환값을 이벤트와 같은 검증/저장 handler에 전달한다. cleanup의 unmount 후 비동기 저장에 의존하지 않는다.
- `AppNavigator.tsx`에 `registerPrepareWritingTransition(handler: (() => Promise<void>) | null)`과 해당 ref를 추가한다. WritingScreen이 위 flush+저장 handler를 등록한다. handleRouteChange가 작성 화면을 떠날 때, handleEditNote가 다른 ID를 설정하기 전, triggerNewNote가 editingNoteId를 null로 만들기 전, triggerDeleteNote가 기존 삭제 handler를 실행하기 전에 await한다. 자동 새 노트 트리거도 같은 경로를 사용한다. 진행 중 전환 Promise는 재사용하고 중복 탭은 비활성화하여 같은 문서를 두 번 지우거나 새 노트를 두 개 만들지 않는다. 이벤트 저장이 성공한 후에만 setActiveRoute/setEditingNoteId를 호출한다. 삭제의 flush는 삭제 직전 저장이며 삭제 후 이전 이벤트로 노트를 다시 만들지 않도록 session key를 즉시 폐기한다.
- `useWritingDraft.handlePersist`는 현재 `{...latestDraftRef.current, content, counts, coords, persistedNoteId, notes}`처럼 React closure state로 ref를 다시 덮어쓴다. 이를 `persistLatestDraft()`로 교체한다. `latestDraftRef.current`의 content/counts/coords/persistedNoteId를 사용하고 notes만 호출 시점의 `useNotesStore.getState().notes`로 새로 읽는다. autosave·unmount·새 노트 전 저장·점수 직전 저장이 모두 이 helper를 사용한다. setState 반영을 기다려 ID를 결정하지 않는다.
- `handleStartNewNote`는 transition flush 후 `persistLatestDraft()`를 동기 호출하고 clearDraft한다. 마지막 flush와 동일한 snapshot의 재저장은 기존 hasDraftChanged 검사로 no-op이며 오래된 closure 본문을 다시 쓰지 않는다. `void handlePersist()` 비동기 호출은 제거한다.
- `handleDeleteDraft`는 `latestDraftRef.current.persistedNoteId`와 호출 당시 store.notes를 읽어 삭제한다. flush 직후 새로 생성된 ID도 이 ref에서 찾는다. 삭제 전에 current session key를 폐기하고, 이후 pending 이벤트는 무시한다. clearDraft는 새로운 draft key/resetVersion과 빈 latestDraftRef를 원자적으로 설정한다. 기존 노트 삭제와 Action Bar 본문 Delete는 이 코드 경로를 공유하지 않는다.
- 점수 탭은 native가 즉시 pending 상태로 잠그고 requestID를 보낸다. JS 처리 완료를 `scoreRequestCompletion: {documentKey, resetVersion, requestID}` prop으로 돌려주면 일치하는 요청만 잠금을 해제한다. 실패/ID 없음도 finally에서 completion을 보낸다. React의 scoreBusy prop이 도착하기 전 native 중복 탭도 막는다. 문서 reset은 이전 요청을 취소한다.

### iOS +1/-1

`useWritingDraft`에 `handleAdjustLikeScore(text, delta)`와 `canAdjustScore`를 추가한다.

1. native score 이벤트의 key/version을 확인한다. delta는 1/-1만 허용한다.
2. `latestDraftRef`에서 이벤트 text와 counts, **현재** `useNotesStore.getState().notes`를 조합하여 `persistDraft`를 동기 실행한다.
3. 반환 ID가 없으면 종료한다. trim 후 빈 신규 draft에 점수를 주기 위해 빈 노트를 만들지 않는다.
4. 반환 ID가 현재 notes에 존재하는지 확인 후 기존 `setLikeScore(id, delta)`를 정확히 한 번 호출한다.
5. 최신 store의 동일 ID note로 baseNote/notes snapshot을 갱신한다. 점수의 updatedAt 변화를 외부 본문 reset으로 오인하지 않는다.
6. 기존 ID가 있고 본문이 빈 경우에도 점수 조정은 가능하다. `likeScore`/위치/문서 ID를 덮어쓰지 않는다.

## 7. Mac 구현 구조

- 새 `EditorAction.swift`: ID enum/default/정규화. TS와 정확히 같은 rawValue.
- 새 `EditorActionController.swift`: `@MainActor ObservableObject`, editor별 한 인스턴스, weak CurrentLineTextView, canUndo/canRedo, documentKey, score callback, beforeClear callback, 검색 상태를 소유한다. 메인과 빠른 입력이 한 controller를 공유하지 않는다.
- 새 `EditorActionBar.swift`: 순서대로 버튼을 렌더링하고 controller.execute를 호출한다. 버튼은 대상 editor handle로 명령을 보내므로 검색 입력/설정/다른 창의 first responder를 수정하지 않는다.
- `CurrentLineTextEditor`에 `documentKey`와 `actionController` 인자를 추가한다. make/update에서 controller를 textView에 연결, dismantle에서 해제한다. 동일 본문이어도 documentKey가 달라지면 undo/search를 비운다.
- `CurrentLineTextView`에 `performWholeBodyClear`를 추가한다. `shouldChangeText(in: fullRange, replacementString: "")` → `replaceCharacters(in:with:)` → `didChangeText()` → 선택 `(0,0)` 순서. 한 undo group이고 동작 이름을 Cut/Delete로 등록한다. 기존 목록 Enter 편집 경로를 참고한다. Undo 시 선택 복구를 함께 등록한다.
- Copy는 NSPasteboard.clearContents/writeObjects([전체 문자열 as NSString])로 수행한다. Cut은 성공한 경우만 위 clear를 호출한다. Delete는 pasteboard에 접근하지 않는다.
- Undo/Redo는 연결된 textView.undoManager를 사용한다. textDidChange와 NSUndoManagerDidUndo/DidRedo/DidCloseUndoGroup 알림에서 바 상태를 갱신하고, observer는 dismantle에 정리한다.
- `updateNSView`의 동일 본문 echo는 그대로 건너뛴다. 실제 외부 본문 교체·documentKey 변경만 undo를 비운다. 본문이 그대로인 점수 갱신은 Undo를 보존한다.
- Share는 현재 textView.string 전체를 NSSharingServicePicker(items:[text])에 전달. picker 생명주기를 controller가 보관하고 현재 editor의 Share 버튼 NSView 앵커에 표시한다. SwiftUI 버튼 앵커용 작은 NSViewRepresentable을 `EditorActionBar.swift` 안에 추가한다.
- `Views.swift`의 EditorPane/QuickInputView에 editor 아래 바와 검색행을 삽입한다. 메인 점수 callback은 `OrganizerView.saveDraftNow()` 후 현재 selected ID로 `store.adjustLikeScore` 호출. 메인에서 노트 미선택 시 바는 비활성 상태로 표시한다.
- 빠른 입력 점수 callback은 `QuickInputController.saveCurrentDraft()` 후 현재 editingNoteID로 `store.adjustLikeScore` 호출하고 기존 `requestCloudSyncIfNeeded(true)` 경로 사용. 새 공백 draft는 비활성. 점수 때문에 창을 닫거나 다른 노트를 열지 않는다.
- `QuickInputController.ensurePanel()`에서 QuickInputView를 생성할 때 `onScore: (Int) -> Void`, `onBeforeActionClear: () -> Void` 클로저를 weak self 캡처로 주입한다. onScore는 controller의 새 private `adjustCurrentDraftLikeScore(delta:)`를 호출하고, 이 메서드 안에서 private saveCurrentDraft/editingNoteID를 읽는다. onBeforeActionClear는 같은 controller의 retainEmptyActionNote를 먼저 켠다. QuickInputView가 private 메서드/ID를 직접 접근하거나 store에서 노트를 추정하지 않는다. draft의 Published `documentKey`/`canAdjustScore`로 view 상태를 전달한다. 실제 close/hide/전환의 finishEditingSession은 controller 내부에서만 호출한다.
- 한글 조합 중 Mac 명령은 native의 marked text를 확정하고 다음 main run loop에서 실행한다. documentKey가 달라졌으면 취소한다. 메인/Quick 창의 기본 키보드 Undo/Redo는 현재 native responder 동작을 유지한다.

### 빠른 입력창의 빈 노트 처리

현재 ‘새 노트가 비면 즉시 삭제’ 동작은 일반 키보드 입력 경로에서 유지한다. **Action Bar Cut/Delete로 비운 경우만** 세션 종료까지 동일 ID를 보존한다.

1. controller.beforeClear에서 `QuickInputController`에 액션 비우기 시작을 알린다. `retainEmptyActionNote` 플래그를 본문 변경 전에 켠다.
2. saveDraft의 createdQuickInputNoteID 빈 본문 삭제 분기에 `!retainEmptyActionNote` 조건을 추가한다. 플래그가 있으면 동일 ID의 빈 본문을 update하고 점수/생성일/위치를 유지한다.
3. Undo로 본문이 돌아오면 동일 ID를 update한다. 플래그는 그 세션 종료까지 유지하여 Redo로 다시 비워도 동일 ID가 남는다.
4. 실제 세션 종료(saveAndClear/hide/새 draft/다른 노트 전환) 시 createdQuickInputNoteID이고 여전히 trim 후 빈 본문이면 기존 deleteNote로 한 번 정리한다. 기존 노트를 편집한 경우는 빈 본문을 유지한다.
5. delayed close→시간 내 재열기는 같은 세션이며 ID/Undo/플래그를 보존한다. delayed timer가 실제 saveAndClear하면 세션 종료다.
6. 새 draft/다른 노트 로드 시 documentKey를 갱신하고 플래그와 이전 Undo를 초기화한다. 새 UUID는 draft 시작 시에만 만들고 첫 저장/점수 변경에는 바꾸지 않는다.
7. 모든 종료 분기에 같은 `finishEditingSession` helper를 호출하여 정리 누락/이중 삭제를 막는다. 단순 창 열기만으로 노트를 생성하지 않는다.

## 8. Find 명세 — 두 플랫폼 공통

- 편집기 상단의 접을 수 있는 검색행: 입력칸, `현재/전체` 결과 수, 이전, 다음, 닫기. 치환·정규식·전역 노트 검색은 없다.
- 빈 query는 결과 0개, 기존 selection 유지. query 바뀔 때 첫 결과로 이동하고, 본문 변경 시 목록을 다시 계산한다.
- 대소문자 무시, literal substring, 겹치지 않는 결과. Swift NSString.range(of:options:[.caseInsensitive],range:)를 앞에서부터 반복하여 원문 UTF-16 범위를 얻는다. lowercased 문자열 offset을 원문에 재사용하지 않는다. 언어별 악센트 제거/정규식 옵션은 추가하지 않는다.
- 현재 결과만 선택하고 scrollRangeToVisible한다. 모든 결과를 별도 서식으로 칠하지 않아 undo/문자 속성에 간섭하지 않는다.
- 이전/다음은 끝에서 순환. 결과 0개면 `0/0`과 ‘결과 없음’, 이전/다음 비활성. 현재 결과를 삭제하면 유효 index로 보정한다.
- 검색 입력 중 결과 선택은 본문 포커스를 강탈하지 않는다. iOS 검색 입력에도 동일 accessory를 연결하여 키보드 위 바를 유지한다. 검색 UI는 accessory 안이 아니라 native view 상단에 배치한다.
- 닫으면 query/결과 상태를 비우고 현재 본문 선택은 유지한 채 본문으로 포커스를 돌린다. Find를 반복 눌러도 검색행을 중복 생성하지 않는다.
- Cmd+F는 현재 편집기의 이 검색행을 연다. Mac `AppDelegate.swift` Edit 메뉴에 Find를 추가하고, CurrentLineTextView responder에서 처리한다. iOS native UITextView에 UIKeyCommand를 추가한다. 검색 입력칸에 포커스가 있는 동안 Cmd+F도 같은 편집기로 전달한다.
- UTF-16 offset 0, 본문 끝, 한글, 이모지/ZWJ, 반복 문자열을 검증한다. 원문을 정규화하거나 변경하지 않는다.

## 9. Luna 실행 순서와 파일별 체크리스트

각 단계 완료 시 diff와 해당 검증을 확인한다. 기존 `.build`, `.omo/evidence`의 대량 untracked 파일은 작업 전부터 존재하며 수정/삭제/커밋하지 않는다.

### P0: 시작 확인

- 저장소/AGENTS.md/git status를 재확인한다. 이 문서와 비교하여 변경된 편집기 계약이 있으면 임의 변경하지 말고 차이를 보고한다.
- 기능 구현 승인 전에는 이 계획을 실행하지 않는다. 계획만 작성하는 현재 작업에서는 앱 소스를 바꾸거나 설치하지 않는다.

### P1: ID와 설정

- 새 TS editorActions.ts, Mac EditorAction.swift 작성. 정규화 테스트부터 추가한다.
- `src/types/note.ts`, `src/services/database.ts`, `src/store/useNotesStore.ts` 기본 preferences에 editorActionOrder 추가.
- preferences object literal을 `rg 'UserPreferences|autoSaveInterval:' src`로 찾아 모든 필수 값 구성 지점 수정.
- AppPreferences에 순서 프로퍼티/저장/읽기/legacy migration 추가.
- SettingsScreen.tsx, SettingsModalView.swift에 9행 위·아래 이동 UI 추가.
- `src/i18n/index.ts` ko/en에 설정과 accessibility/Find/오류 문구 추가. Mac은 현재 한국어 UI 관례를 유지한다.
- P1 통과: 기본·파싱 실패·중복·누락·unknown·재실행 후 순서, 경계 이동 모두 정상. 노트 데이터가 변경되지 않는다.

### P2: iOS native 본문과 Undo

- 6장의 새 모듈/view/logic/wrapper와 등록/podspec 적용.
- 기존 iOS editor 대신 wrapper 연결. useWritingDraft의 세션 key/resetVersion·이벤트 수명주기 연결.
- AppNavigator.tsx의 transition flush 등록·await 및 자동 새 노트 경로를 연결한다.
- 기본 타이핑·한글 조합·기존 목록 Enter·위치·즉시 저장·화면 전환 먼저 확인한다.
- Copy/Cut/Delete/Undo/Redo/Done과 비활성 상태 구현. native 본문 echo로 Undo가 지워지지 않는지 확인한다.
- P2 통과 전 점수/공유를 연결하지 않는다. 실제 Cut→Undo→Redo 한 단계 복구와 한글/이모지 회귀 결과를 증거로 남긴다.

### P3: iOS 나머지 액션과 검색

- +1/-1 이벤트/handleAdjustLikeScore, 공유, Find 구현.
- local settings order props로 accessory/fallback 바 업데이트.
- P3 통과: 전체본문 semantics, 동일 ID 점수, 음수 점수, 미저장 마지막 입력 포함, iPad 공유 앵커, 세로/가로/외부 키보드.

### P4: Mac 본문 액션

- 새 controller/bar, CurrentLineTextEditor의 handle/documentKey/Undo 연결.
- Views.swift에서 메인과 QuickInput 각각 별도 controller 생성 및 바 표시.
- Copy/Cut/Delete/Undo/Redo와 QuickInput retainEmptyActionNote/finishEditingSession 구현.
- P4 통과: 동일 ID·점수·위치로 복구, 다른 창 오작동 없음, 기본 Cmd+Z/Shift+Cmd+Z 회귀 없음.

### P5: Mac 나머지 액션과 검색

- OrganizerView의 saveDraftNow+adjustLikeScore, QuickInput의 score context 구현.
- Share 앵커, Find, Cmd+F 메뉴, local order 연결.
- P5 통과: 메인/빠른 입력에 같은 순서, 독립 Undo, 점수 변경 후 본문 Undo 유지, delayed reopen 회귀 없음.

### P6: 통합 검증과 전달

- 아래 테스트/실제 앱 검증 완료. 테스트용 노트만 만들고 실사용 노트/DB를 초기화하지 않는다.
- Mac 안정 앱을 빌드하고 /Applications 설치본 교체·재실행까지 확인한다.
- 수정 파일만 집중 커밋한다. push/PR/merge/release는 별도 사용자 지시 없이 하지 않는다.
- 결과 문서 `docs/plans/editor-action-bar-result.md`에 구현 커밋·검증 명령/결과·스크린샷·미검증 항목을 기록한다.

## 10. 테스트와 수동 검증 기준

### 자동 테스트 추가 위치

- 새 `src/features/writing/__tests__/editorActions.test.ts`: 정규화·reorder와 고정 ID 9개 계약.
- `writingDraftPersistence.test.ts`: 점수 직전 저장 대상 ID 유지, 공백 신규 draft 생성 안 함, 기존 빈 본문 update. 점수 handler의 순서는 새 순수 helper를 `editorActions.ts`에 분리하여 fake persistence/store 포트로 검증한다.
- `package.json`: 기존 `test:writing` 방식으로 새 TS 테스트 compile/run을 추가한다. Jest/RNTL 패키지는 설치하지 않는다.
- Mac AppPreferencesTests: 기본 순서·저장·새 인스턴스·비정상 데이터·legacy migration·위/아래 경계.
- 새 Mac EditorActionTests: 실제 CurrentLineTextView에 본문/selection을 넣고 전체 Copy/Cut/Delete·Undo/Redo·검색 UTF-16 범위·문서 전환 동일 본문 Undo 초기화·창별 controller 격리. 클립보드 테스트는 기존 문자열을 보관하고 테스트 후 복원한다.
- QuickInputControllerTests: 입력→+1→Cut/Delete→Undo 같은 ID와 점수/위치, Redo, 빈 새 action note의 실제 종료 시 정리, 기존 note 빈 본문 유지, delayed reopen, 일반 입력으로 빈 새 note가 되는 기존 삭제 동작.
- NoteStoreTests: +1/-1은 본문 유지/음수 허용/재로드 후 점수 일치. 기존 snapshot metadata를 덮어쓰지 않는다.
- 새 iOS Foundation helper는 Mac test target의 shared source로 끌어들이지 않는다. iOS native Undo/IME는 simulator/physical UI에서 별도 검증한다. JS 순수 테스트 결과를 native 입력 검증으로 보고하지 않는다.

### 명령

프로젝트 루트에서:

```sh
npm run typecheck
npm run test:writing
npm run test:icloud-drive
npm run test:sync-merge
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos
npx expo-doctor
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl list devices available
```

iOS native 새 모듈 등록 반영이 필요하면 `ios/Podfile.lock` 상태를 확인하고 프로젝트가 사용하는 CocoaPods 방식으로 `pod install`한다. package/framework를 최신 버전으로 업데이트하거나 `expo prebuild --clean`을 실행하지 않는다.
사용 가능한 iPhone simulator UDID를 마지막 출력에서 선택하고 실제 값으로 대체한다:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' -derivedDataPath .omo/evidence/editor-actions-ios-derived build
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl install <SIMULATOR_UDID> .omo/evidence/editor-actions-ios-derived/Build/Products/Release-iphonesimulator/ShuffleNote.app
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl launch <SIMULATOR_UDID> com.whitehander.shufflenote
```

실제 iPhone 검증 시 AGENTS.md의 로컬 Release 절차를 따른다. DerivedData를 명시해 출력 경로를 확정한다. 연결된 기기 확인 후 build/install/launch를 각각 기록한다. 연결/잠금/신뢰 문제면 원인을 보고하고 실제 기기 검증은 PENDING으로 표시한다. EAS/TestFlight/App Store 업로드는 하지 않는다.

Mac 안정 앱:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer SHUFFLENOTE_ENABLE_ICLOUD_SIGNING=1 SHUFFLENOTE_SIGNING_MODE=development sh macos/scripts/build-app.sh
```

빌드/서명 실패 시 설치하지 않고 오류와 다음 조치를 보고한다. unsigned/no-iCloud 옵션으로 사용 중인 iCloud 앱을 대체하지 않는다.
성공하면 기존 앱 종료 → 기존 bundle만 별도 백업 → `macos/build/ShuffleNote.app`을 `/Applications/ShuffleNote.app`으로 교체 → 실행 → 실행 프로세스 경로와 설치 bundle 버전/서명 확인. 사용자 Documents·SQLite·preferences·iCloud 디렉터리를 이동/삭제하지 않는다. 임시 harness는 앱에 포함하지 않는다.

### 필수 실제 시나리오

테스트 본문: `첫 줄 🧑‍💻\n- 항목\nFind find FIND\n마지막 한글` (여기서 `\n`은 실제 줄바꿈).

| 시나리오 | 합격 조건 |
|---|---|
| `항목`만 선택 후 Copy/Share | 항상 첫 줄부터 마지막 줄까지 raw 전체 본문. selection-only 동작 없음. |
| 일부 선택 후 Cut | 전체 본문 클립보드, 편집기 빈 값, 동일 기존 ID 유지. Undo 한 번으로 본문/선택 복구. |
| 일부 선택 후 Delete | 클립보드 유지, 전체 본문 빈 값, Undo/Redo 한 번씩으로 복구/다시 비우기. |
| 신규 글 마지막 문자 입력 즉시 +1/-1 | 같은 노트에 입력 포함 저장, 점수 정확히 ±1, 중복 노트 없음. |
| +1→-1→-1 | 0 시작 시 -1, 본문/커서/Undo 유지. 셔플/랭킹에 같은 점수. |
| 빈 신규 draft | 점수 버튼 비활성, 노트 자동 생성 안 함. |
| 저장된 기존 빈 본문 | 점수 가능, 노트 ID/기존 metadata 유지. |
| 한글 조합 중 Cut/Delete/Undo/Done/문서 전환 | 조합 글자 유실/중복/앱 crash/잘못된 다른 노트 수정 없음. |
| 목록 Enter/빈 목록 Enter | 기존 `- ` 이어쓰기/목록 탈출 유지, Undo 가능. |
| Find `find` | 대소문자 무시 3결과, 이전/다음 순환, 해당 UTF-16 selection/스크롤. 본문 불변. |
| Find 이모지/한글/없는 문자열/빈 문자열 | 올바른 범위, 0/0 처리, 잘못된 선택/본문 수정 없음. |
| 검색 결과 선택 후 Copy/Cut/Share | 여전히 전체 본문 대상. |
| 점수 변경/순서 변경 후 Undo | 본문 Undo 기록 유지, 점수/설정은 Undo하지 않음. |
| 같은 본문의 다른 노트 열기 | 앞 노트 Undo 기록이 새 노트에 적용되지 않음. |
| Mac 메인·빠른 입력을 번갈아 사용 | 각 버튼이 해당 편집기만 제어, 검색 입력/다른 창 수정 없음. |
| Quick 새 노트 +1→Delete→Undo | 생성일/점수/위치/ID가 그대로, 중복 생성/불필요 tombstone 없음. |
| Quick 새 action note가 빈 채 실제 종료 | 기존 정책대로 정리. 기존 note를 빈 채 종료한 경우 레코드 유지. |
| 순서 9개 재배치 후 앱 종료/재실행 | 설정과 모든 적용 편집기 순서 일치, 기기 간 순서 독립. |
| iPhone 가로·iPad·외부 키보드·큰 글씨 | 9개 모두 접근, 중복 바/가려진 마지막 줄/공유 popover crash 없음. |
| 저장 후 앱 재실행 | 본문·점수 유지. Undo는 세션 단위이므로 재실행 시 비어 있음. |

수동 증거는 플랫폼별 실제 화면/동작 결과로 기록한다. 빌드 통과·설치·실행·9버튼 실제 동작·두 기기 동기화는 서로 별도 결과다. 이번 기능은 sync 알고리즘을 바꾸지 않으므로 실제 iPhone–Mac 수렴을 관찰하지 않았다면 ‘동기화 검증 완료’라고 쓰지 않는다.

## 11. 중단·완료·되돌리기 기준

- 문서/코드 불일치, 모듈 로딩 실패, native IME/Undo 회귀, 같은 ID 보존 실패, 서명 실패는 임의 우회하지 않고 결과 문서에 재현/원인/남은 일을 기록한다.
- 9개 고정 버튼·전체본문 동작·기존 likeScore·순서만 설정·두 Mac 표면·iOS keyboard bar와 fallback·본문 검색이 모두 구현되고 필수 검증이 통과해야 완료다.
- 물리 기기 미접속 등 외부 이유의 미검증은 명확히 PENDING으로 남긴다. iOS native 동작을 확인하지 못했으면 앱 설치 성공만으로 기능 완료라고 보고하지 않는다.
- rollback은 이 기능의 집중 커밋을 revert하고 직전 안정 Mac bundle을 복원한다. DB 컬럼은 남겨도 기존 앱에 무해하며 데이터 삭제/downgrade migration은 하지 않는다.
- 커밋 메시지 예: `Keep whole-note editing actions close to the keyboard` + Tested/Not-tested/Constraint trailer. 기존 사용자 파일은 staging하지 않는다.

## 12. Luna에게 전달할 실행 프롬프트

> `docs/plans/editor-action-bar-luna.md`를 읽고 승인된 구현을 P0→P6 순서로 진행하세요. Copy/Cut/Delete/Share는 선택 여부와 무관하게 본문 전체이고, +1/-1은 기존 셔플 likeScore입니다. Delete는 레코드 삭제가 아니라 Undo 가능한 본문 지우기입니다. iOS 실험 EditorSession을 연결하지 말고 명세의 production Expo UITextView를 구현하세요. Mac 메인과 빠른 입력 모두 적용하세요. 설정은 9개 버튼 순서만 바꾸며 기기별 저장입니다. 기존 사용자 untracked 증거/DB/문서를 건드리지 마세요. 새 의존성, sync 스키마 변경, EAS, push/PR/출시는 범위 밖입니다. 각 단계 합격 기준과 실제 검증을 기록하고, Mac 안정 앱은 로컬 서명 빌드 후 /Applications bundle만 교체·재실행하세요. 실제로 확인하지 못한 검증은 PENDING으로 남기세요. 구현·검증 결과는 docs/plans/editor-action-bar-result.md에 기록하고 작업 파일만 집중 커밋하세요.
