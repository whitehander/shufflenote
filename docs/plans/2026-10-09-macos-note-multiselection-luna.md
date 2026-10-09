# macOS 노트 목록 다중선택 — Luna 실행 계획

작성일: 2026-10-09 KST.
조사 기준 커밋: `29a12a8e49765a832a77e6da9bea31d148f9e04c`.
단계: 계획 작성만 완료. 앱 구현, 테스트, 빌드, 종료, 설치, 실행은 아직 하지 않았다.
승인 후 실행 모델: 명시적으로 사용 가능한 `gpt-6-luna` 서브에이전트. 상위 에이전트는 범위와 증거를 검토한다. 모델을 사용할 수 없으면 대체 모델로 실행하지 않고 제한을 보고한다.

## 1. 목표·비목표와 조사 증거

목표는 macOS 노트 목록의 Cmd+클릭 개별 추가·해제와 Shift+클릭 연속 범위 선택이다. 검색·정렬 후 화면에 보이는 순서에 적용하고, 선택된 모든 행을 기존 강조 색으로 표시한다.

이번에는 일괄 삭제·이동·내보내기, Cmd+A, 키보드 범위 선택, 드래그 선택, iOS, 동기화 프로토콜, DB 스키마, 노트 정렬 비교식을 바꾸지 않는다. 선택은 OrganizerView 수명 동안만 유지하는 UI 상태이며 SQLite, 설정, iCloud에 기록하지 않는다. 외부 의존성을 추가하지 않는다.

확인한 소스:

- `macos/Sources/ShuffleNoteMac/Views.swift`: OrganizerView는 `selectedNoteID: String?` 하나를 보관한다. `selectNoteFromList` → `selectNote`가 현재 초안을 저장하고 클릭한 노트를 편집기로 연다.
- `filteredNotes`는 검색 후 recent/oldest/likes/length 정렬한다. `NoteListPane`은 `ScrollView` + `LazyVStack`이며 `note.id == selectedNoteID`만 강조한다.
- 행의 `.onTapGesture`와 `.simultaneousGesture(TapGesture(count: 2))`가 각각 선택을 호출한다. 더블클릭은 빠른 입력 창을 연다. 현재 구조에 토글을 그대로 붙이면 중복 처리 위험이 있다. 실제 이벤트 순서는 이번 조사에서 실행 검증하지 않았다.
- 목록의 `NoteListKeyboardHandler`는 Delete/Forward Delete를 단일 `deleteSelectedNote`로 전달한다. 우클릭 메뉴는 해당 행 하나를 삭제한다. 편집기 삭제 버튼도 열린 노트 하나를 삭제한다.
- `saveDraftNow`, `scheduleAutosave`, `refreshSelectionAndDraftFromStoreIfSafe`는 편집 대상 ID를 기준으로 저장한다. 선택 집합을 편집 저장 대상으로 사용하면 안 된다.
- `Note`는 Equatable이고 `NoteStore.reload`는 `notes = fetchNotes()`를 실행한다. 기존 `onReceive(store.$notes)`는 전달된 배열을 쓰지 않고 store를 다시 읽는다. 새 선택 정리는 갱신 후 `.onChange(of: store.notes)`에서 수행해 이전 배열을 읽는 경로를 피한다.
- `macos/Package.swift`는 macOS 13+, 기존 `ShuffleNoteMacTests` XCTest 타깃을 제공한다. 새 테스트 프레임워크가 필요 없다.
- 조사 당시 tracked 변경은 없고 `.build/`, `.omo/` 아래 다수의 untracked 빌드·증거 파일이 있었다. 삭제하거나 커밋하지 않는다. 실행 시작 시 상태를 다시 확인한다.

공식 API 참고: [NSEvent.modifierFlags](https://developer.apple.com/documentation/appkit/nsevent/modifierflags-swift.property), [NSEvent.clickCount](https://developer.apple.com/documentation/appkit/nsevent/clickcount), [NSView.menu(for:)](https://developer.apple.com/documentation/appkit/nsview/menu(for:)), [NSViewRepresentable](https://developer.apple.com/documentation/swiftui/nsviewrepresentable). modifier와 클릭 횟수는 행에 전달된 NSEvent에서 읽는다. SwiftUI 탭 콜백 시점의 전역 키 상태를 읽는 방식은 선택하지 않는다.

미검증 항목: 설치본의 실제 클릭 순서, 새 NSView 오버레이의 스크롤·컨텍스트 메뉴 전달, 빠른 입력 창과 포커스 이동. 구현 승인 후 실제 Mac QA로 확인한다. 공식 API 존재만으로 동작 검증 통과를 주장하지 않는다.

## 2. 확정 동작 계약

`selectedNoteID`는 기존처럼 **편집기에 열린 노트 ID**로 남긴다. 새 `NoteListSelection`은 목록 강조와 범위 기준점만 관리한다. 편집 대상은 선택 집합에 포함되지 않아도 된다. 예: 마지막 선택을 Cmd+클릭으로 해제해도 열린 본문과 초안은 유지한다.

| 입력 | 선택 집합 | 범위 기준점(anchor) | 편집기 |
|---|---|---|---|
| 일반 클릭 X | `{X}` | X | X를 연다 |
| Cmd+클릭 X, 미선택 | 기존 집합에 X 추가 | X | X를 연다 |
| Cmd+클릭 X, 선택됨 | 기존 집합에서 X 제거 | X | 현재 열린 노트 유지 |
| Shift+클릭 X | anchor부터 X까지 양 끝 포함 범위로 대체 | 기존 유효 anchor 유지 | X를 연다 |
| Cmd+Shift+클릭 X | 기존 집합과 anchor~X 범위의 합집합 | 기존 유효 anchor 유지 | X를 연다 |
| Shift 입력인데 anchor가 화면에 없음 | `{X}`; Cmd도 있으면 기존 집합에 X 추가 | X | X를 연다 |
| Option만 누른 클릭 | 일반 클릭과 동일 | X | X를 연다 |

추가 규칙:

1. 범위는 클릭 시작 시 `filteredNotes.map(\.id)`의 스냅샷을 사용한다. 현재 초안 저장으로 수정일과 행 순서가 바뀌더라도 이번 클릭의 범위를 다시 계산하지 않는다. 다음 클릭은 새 화면 순서를 사용한다.
2. Shift를 반복하면 기준점은 고정되고 범위는 늘어나거나 줄어든다. 역방향도 동일하다. Cmd 토글로 해제한 행도 화면에 존재하면 anchor로 사용할 수 있다.
3. 검색 변경: 선택 ID를 새 visible ID와 교집합으로 정리한다. 숨겨진 anchor는 nil로 지운다. 편집 대상과 초안은 유지한다. 검색을 지워도 숨겨졌던 선택은 복원하지 않는다. 검색 결과가 없어도 자동으로 빈 노트를 만들지 않는다.
4. 정렬 변경·노트 갱신: ID 선택을 보존하며 보이지 않거나 삭제된 ID만 제거한다. anchor가 여전히 보이면 유지한다. 저장으로 현재 편집 노트가 검색 결과에서 사라져도 본문은 유지한다.
5. 최초 진입과 새 노트 생성: 기존 자동 선택/포커스 동작을 유지하면서 선택 집합과 anchor를 해당 노트 하나로 초기화한다. 검색 중 생성된 노트가 화면에 없으면 reconciliation으로 목록 선택·anchor를 비우되 편집기는 생성된 노트를 유지한다.
6. 일반 더블클릭: 첫 mouseDown에서 단일 선택하고, 같은 노트에 이어진 두 번째 mouseDown(clickCount=2)에서 빠른 입력 창을 한 번 연다. 해당 뷰에 같은 noteID의 count1 기록이 있고 timestamp 차가 0 이상 NSEvent.doubleClickInterval 이하인 경우에만 인정한다. 첫 클릭 저장 후 재정렬되어 다른 노트에 count2가 도착하거나 새로 만들어진 뷰가 count2를 받으면 무시한다. 두 번째 이벤트에서 선택을 다시 처리하지 않는다. 3회 이상 clickCount는 무시한다.
7. Cmd/Shift가 포함된 더블클릭: 첫 이벤트만 표의 선택 동작을 적용한다. 두 번째 이벤트는 선택 토글과 빠른 입력을 모두 실행하지 않는다. 첫 번째 또는 두 번째 이벤트에 Cmd/Shift가 있으면 빠른 입력을 억제한다.
8. 우클릭/Control+클릭: 선택 집합·anchor를 바꾸지 않고 기존처럼 해당 행 하나의 삭제 메뉴를 표시한다. 메뉴 제목은 `삭제` 그대로다.
9. 목록 Delete/Forward Delete: 선택 집합이 정확히 한 개일 때 그 ID만 삭제한다. 0개 또는 2개 이상이면 no-op. 다중선택을 일괄 삭제로 해석하지 않는다. 편집기 삭제 버튼은 열린 노트 하나, 우클릭 삭제는 해당 행 하나에 계속 적용한다. 편집기 버튼 help는 `현재 열린 노트 삭제`로 지정한다.
10. 행 삭제: 삭제 성공 여부는 store의 실제 남은 ID로 확인한다. 실패하면 선택을 지우지 않는다. 성공 시 삭제 ID만 선택 집합에서 제거한다. 삭제된 anchor는 nil로 지운다. 열린 노트가 삭제되면 기존 `NoteDeletionSelection.replacement`/빈 노트 생성 정책을 유지한다. 남아 있는 다른 선택은 보존한다. replacement를 자동으로 선택 집합에 넣지 않는다. 단, 집합이 비었다면 replacement 또는 삭제 후 생성된 노트를 단일 선택으로 설정한다.
11. 외부/동기화 삭제로 편집 대상이 사라질 때 기존 첫 visible 노트 fallback과 초안 초기화 정책을 유지한다. 다른 선택이 남으면 그대로 보존하고, 비었을 때만 replacement를 선택한다. visible 노트도 없으면 active ID와 초안을 비우며 임의로 새 노트를 만들지 않는다.
12. 단순 선택 추가·해제/범위 강조는 노트 내용·수정일·좋아요·SyncCore를 쓰지 않는다. 편집 대상 변경 시에만 기존 saveDraftNow로 실제 변경된 초안을 저장한다. 같은 active ID를 다시 클릭하면 초안을 재로딩하지 않는다.
13. 하단 기존 개수 문구는 그대로 두고, 선택이 2개 이상일 때만 ` · N개 선택`을 덧붙인다. 행 크기·간격·강조 색·목록 폭은 유지한다. 선택 행에는 `.accessibilityAddTraits(.isSelected)`를 조건부로 적용한다.

## 3. 파일·타입·함수 계약

### 새 `macos/Sources/ShuffleNoteMac/NoteListSelection.swift`

Foundation만 사용하는 순수 값 타입. AppKit, store, DB를 참조하지 않는다.

```swift
enum NoteListSelectionIntent: Equatable {
  case replace, toggle, range, addRange
}
struct NoteListSelection: Equatable {
  var selectedIDs: Set<String> = []
  var anchorID: String? = nil
  mutating func selectOnly(_ id: String)
  mutating func reconcile(visibleIDs: [String])
  mutating func apply(id: String, intent: NoteListSelectionIntent,
                      visibleIDs: [String]) -> String?
  mutating func reconcileAfterDeletion(deletedID: String,
      remainingStoreIDs: Set<String>, visibleIDs: [String],
      replacementID: String?) -> Bool
}
```

`apply`의 반환값은 열어야 할 노트 ID다. **먼저 대상 ID 존재를 확인**하고 visibleIDs에 없으면 상태 변경 없이 nil. 유효한 대상이면 reconcile을 호출한 뒤 intent를 적용한다. toggle 제거면 nil. 나머지는 클릭 ID. range/addRange는 anchor와 대상 인덱스를 찾아 `min...max`의 ID 집합을 만든다. anchor 누락 시 표의 fallback을 수행한다. 인덱스를 저장하지 않는다. `reconcile`은 교집합과 anchor 유효성만 정리하며 새 노트를 자동 선택하지 않는다.

`reconcileAfterDeletion`은 remainingStoreIDs에 deletedID가 남으면 상태 불변으로 false를 반환한다. 없으면 reconcile(visibleIDs)를 실행하고, 집합이 비었으며 replacementID가 visibleIDs에 있으면 selectOnly(replacementID)를 실행한 뒤 true를 반환한다. 이 함수는 삭제 성공/실패에 따른 UI 선택 전이를 합성 스냅샷으로 테스트하기 위한 경계다. 실제 SQLite 오류 처리나 tombstone 로직을 변경하지 않는다.

### 새 `macos/Sources/ShuffleNoteMac/NoteRowMouseInteraction.swift`

`NoteRowMouseInteraction: NSViewRepresentable`과 투명한 `NoteRowMouseHandlingView: NSView`로만 구성한다. 행마다 SwiftUI `.overlay`로 부착한다. 필요한 입력은 `noteID: String`, `onClick: (NoteListSelectionIntent) -> Void`, `onOpenQuickInput: () -> Void`, `onDelete: () -> Void`다. 선택 상태와 노트 본문은 AppKit에 저장하지 않는다.

- `makeNSView`에서 뷰를 만들고 `updateNSView`에서 세 콜백과 noteID를 항상 갱신한다. noteID가 바뀌면 첫 클릭 기록을 nil로 초기화한다. LazyVStack 재사용 후 예전 노트 콜백을 실행하지 않게 한다. 글로벌 이벤트 모니터를 설치하지 않는다.
- `mouseDown(with:)`에서 event.modifierFlags의 command/shift 조합을 intent로 변환한다. `.control`은 선택 처리 전에 컨텍스트 메뉴 경로로 넘긴다. 클릭 횟수 1에서 `(noteID, event.timestamp, commandOrShift)` 첫 클릭 기록을 **콜백 전에** 저장한 뒤 onClick 한 번. 2에서는 위 동일 ID·시간 검사를 통과하고 첫/두 이벤트 모두 command/shift가 없을 때만 빠른 입력을 실행한다. count2를 소비하면 기록을 비워 같은 이벤트 재호출에도 한 번만 열린다. Control+클릭 또는 count3 이상이면 기록을 비우고 선택/open 콜백을 부르지 않는다.
- 목록 선택은 mouseDown에서 일어난다. mouseUp에서 중복 콜백을 호출하지 않는다. 드래그 선택을 구현하지 않는다.
- `menu(for:)`에서 `삭제` NSMenuItem 하나를 만들고 해당 뷰를 target으로 지정한다. `@objc private func deleteClickedNote(_ sender: NSMenuItem)` selector는 최신 onDelete만 호출한다. 기존 행 `.contextMenu`는 제거해서 메뉴 경로를 하나로 만든다. 오른쪽 클릭은 NSView의 기본 menu(for:) 경로를 사용한다. Control+왼쪽 클릭은 mouseDown에서 menu(for:)로 메뉴를 만든 뒤 `NSMenu.popUpContextMenu(_:with:for:)`로 명시적으로 표시하고 반환한다. onClick과 onOpenQuickInput을 부르지 않는다.
- 실제 메뉴 표시를 내부 `func presentContextMenu(_ menu: NSMenu, event: NSEvent)` 하나로 감싼다. 이 함수의 기본 구현만 NSMenu.popUpContextMenu를 호출한다. 합성 이벤트 테스트는 NoteRowMouseHandlingView 하위 spy에서 이 함수를 override해 표시 요청 수만 기록한다. 메뉴를 실제로 열어 unit test를 멈추게 하지 않는다. NSMenuItem action 검증은 item.target/action을 NSApplication.sendAction으로 실행한다.
- 직접 편집기나 창의 first responder를 변경하지 않는다. 선택 콜백이 기존 `noteListFocusNonce`를 증가시킨다. `acceptsFirstResponder`는 false로 유지한다.
- `scrollWheel(with:)`는 super로 전달한다. 화면 밖 행의 클릭/메뉴 처리와 스크롤/포커스가 실제 Mac QA를 통과해야 한다. 통과 전에는 배포용 설치 완료로 보고하지 않는다.
- SwiftUI 접근성 행 정보는 유지하고 투명 NSView를 별도의 접근성 요소로 노출하지 않는다.

### 수정 `macos/Sources/ShuffleNoteMac/Views.swift`

1. OrganizerView에 `@State private var listSelection = NoteListSelection()` 추가. `selectedNoteID`는 active editor ID로 보존한다.
2. `selectNote`는 기존 draft 저장/로드 담당으로 남긴다. 같은 ID면 저장·본문 재설정 없이 반환하게 한다. 목록 선택은 여기서 암묵적으로 바꾸지 않는다.
3. `selectNoteFromList(_ note: Note, intent: NoteListSelectionIntent)`는 visible IDs를 먼저 스냅샷하고 listSelection.apply를 호출한다. 반환된 ID가 active와 다를 때만 saveDraftNow 후 현재 store에서 대상 노트를 다시 조회해 `selectNote(..., savingCurrentDraft: false)`한다. 대상이 없어졌다면 선택을 reconcile하고 active는 store refresh 정책으로 정리한다. 한 클릭당 saveDraftNow는 최대 한 번이다. 마지막에 목록 focusNonce를 증가시킨다.
4. 기존 `.onReceive(store.$notes)`를 `.onChange(of: store.notes)`로 교체하고 현재 `refreshSelectionAndDraftFromStoreIfSafe`를 호출한다. 그 함수에서 먼저 listSelection.reconcile을 수행한다. `.onChange(of: searchText)` 및 `.onChange(of: sortKey)`는 reconcile만 수행한다. 편집 초안을 여기서 덮어쓰지 않는다.
5. 초기 선택·createBlankNote·삭제 후 fallback 진입점에 표의 단일 초기화/기존 선택 보존 규칙을 명시적으로 넣는다. 삭제 성공 전 selected IDs를 제거하지 않는다. `deleteNoteAndSelectReplacement`에서 삭제 전 replacement를 계산하고, active 대상이면 autosaveTask를 취소·nil 처리한 후 store.deleteNote를 호출한다. `listSelection.reconcileAfterDeletion`에 호출 후 남은 store ID/visible ID/삭제 전 replacement ID를 전달한다. false면 active ID·draftContent·savedDraftContent·선택은 그대로 유지하고, active 초안이 변경 상태이면 scheduleAutosave를 다시 예약한다. true일 때만 기존 active replacement/빈 노트 생성과 선택 정리를 수행한다. 실제 SQLite 오류 자체는 NoteStore 기존 경계를 보존하며 이번 변경으로 해결했다고 주장하지 않는다.
6. 목록 전용 `deleteListSelection()`을 추가해 count==1일 때만 해당 store 노트를 `deleteNote`로 전달한다. EditorPane은 기존 deleteSelectedNote를 유지한다. 삭제 권한을 목록과 편집기 사이에 혼용하지 않는다.
7. NoteListPane 입력을 `selectedNoteIDs: Set<String>`, `selectNote: (Note, NoteListSelectionIntent) -> Void`, `deleteListSelection: () -> Void`로 바꾼다. 행 selected는 contains로 계산한다. 기존 단일/더블 TapGesture와 contextMenu를 모두 제거하고 NoteRowMouseInteraction 하나로 연결한다. onOpenQuickInput은 선택을 다시 호출하지 않는다.
8. NoteListBottomBar에 selectionCount를 전달해 2개 이상일 때만 기존 count label에 선택 개수를 붙인다. NoteListRow의 선택 접근성 trait과 EditorPane 삭제 버튼 help를 추가한다.

읽기 전용 경계: `NoteStore.swift`, `Models.swift`, `MacPresentation.swift`, `QuickInputController.swift`, SyncCore, CloudKit, iOS 소스, Package.swift, 서명 스크립트. 이 파일들의 수정이 필요해지면 상위 에이전트에 원인·최소 변경을 보고하고 계획 범위를 먼저 재검토한다.

### 새 테스트 파일

- `macos/Tests/ShuffleNoteMacTests/NoteListSelectionTests.swift`: pure selection 계약.
- `macos/Tests/ShuffleNoteMacTests/NoteRowMouseInteractionTests.swift`: MainActor에서 합성 NSEvent를 생성해 NSView mouseDown과 menu action 콜백을 검증한다. 실제 앱/사용자 DB를 열지 않는다. API 접근을 위해 내부 타입을 테스트 가능한 internal로 유지한다.
- `macos/Tests/ShuffleNoteMacTests/NoteListManualQATests.swift`: MainActor에서 실제 OrganizerView를 임시 SQLite로 여는 opt-in XCTest fixture. 기본은 `XCTSkip`, `SHUFFLENOTE_NOTE_LIST_MANUAL_QA=1`에서만 실행한다. `NoteStore(databaseURL:)`에 FileManager.temporaryDirectory의 UUID 경로를 넘기고 A~E 제목/서로 다른 길이·좋아요의 노트 5개를 addNote/adjustLikeScore로 만든다. UUID UserDefaults suite로 AppPreferences를 만들고 iCloudSyncEnabled=false로 설정한다. CloudSyncController는 clientFactory `{ nil }`, QuickInputController는 이 fixture store/preferences/controller로 생성한다. NSApplication.shared를 초기화하고 테스트 프로세스의 activationPolicy를 regular로 설정한다. NSHostingView(rootView: OrganizerView(...))를 1100×700 NSWindow에 넣고 제목을 `ShuffleNote 선택 QA — 임시 데이터`로 지정해 makeKeyAndOrderFront/activate한다. production 소스에 테스트 분기를 추가하지 않는다.

  fixture는 `SHUFFLENOTE_NOTE_LIST_QA_DONE_PATH` 완료 파일이 생성될 때까지 AppKit 이벤트 pump를 실행한다(최대 600초). 매 반복에서 `NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true)`로 이벤트를 받고 있으면 `NSApp.sendEvent(event)`를 호출한다. 이어 `NSApp.updateWindows()`와 Main RunLoop의 짧은 0.001초 진행으로 SwiftUI/DispatchQueue 갱신을 처리하고 완료 파일/timeout을 확인한다. RunLoop만 반복해서 입력 전달을 가정하지 않는다. 경로는 `.omo/evidence/macos-note-multiselection-20261009/<고유-run>/qa.done`로 실행자가 사전 지정하며 기존 파일이면 테스트를 실패시킨다. 실행자가 클릭 QA와 증거 기록을 끝낸 뒤 그 파일을 생성한다. defer로 창을 닫고 자신의 defaults suite와 임시 DB 디렉터리만 정리한다. 타임아웃은 실패다. test bundle은 Release 앱 bundle에 포함되지 않는다. 삭제 성공·초안 변경 QA는 이 창에서 수행한다. 삭제 실패 상태는 reconcileAfterDeletion에 남아 있는 ID를 전달하는 자동 테스트로 검증하며 실제 DB 고장이나 사용자의 노트 삭제로 유도하지 않는다.

수정 테스트 파일: `macos/Tests/ShuffleNoteMacTests/MacVisualSnapshotTests.swift`. 기존 NoteListPane 생성의 `selectedNoteID`를 `selectedNoteIDs: [selectedNote.id]`로, `deleteSelectedNote`를 `deleteListSelection`으로, `selectNote: { _ in }`을 `{ _, _ in }`으로 변경한다. NoteListBottomBar를 직접 생성하는 다른 호출이 발견되면 새 selectionCount 인자만 추가한다. 스냅샷 렌더링의 기존 목적과 fixture는 바꾸지 않는다.

## 4. 순서가 정해진 구현 단계와 완료 조건

1. **작업 전 확인**: AGENTS.md, 위 경계 파일, `git status --short`, HEAD 확인. 새 사용자 변경이 있으면 겹치는 파일을 보존하고 조정한다. 기준과 달라진 selection 경로는 상위 에이전트가 계획을 갱신한 후 진행한다.
2. **순수 selection 작성**: NoteListSelection.swift와 테스트만 추가. 입력 `[A,B,C,D,E]` 기준 아래 사례를 모두 통과시키고 DB 의존성이 없음을 diff로 확인한다.
3. **행 이벤트 어댑터 작성**: NoteRowMouseInteraction.swift와 합성 이벤트 테스트 추가. 동일 클릭에서 단일/더블 경로가 동시에 selection을 호출하지 않음을 검증한다. menu는 행 대상 하나만 전달한다. 생성자 변경 후 MacVisualSnapshotTests 호출 인자도 위 계약대로 맞춘다.
4. **OrganizerView 연결**: Views.swift만 변경. active editor ID와 selected IDs 분리, 클릭 전 순서 스냅샷, 검색/정렬/store reconciliation, 생성/삭제 정책을 적용한다. saveDraftNow/scheduleAutosave를 선택 집합 전체에 실행하지 않는다.
5. **표현·삭제 경계 연결**: 모든 선택 행 강조, 하단 선택 개수, 목록 Delete guard, 편집기 단일 삭제 help를 적용한다. 기존 행 높이·divider·색·빠른 입력을 유지한다.
6. **자동 검증·로컬 Release 빌드**: 아래 명령을 순서대로 실행한다. 실패하면 로그의 실제 원인을 수정하고 해당 검증을 재실행한다. 새로운 DB/동기화 이슈는 범위를 넓혀 처리하지 않고 보고한다.
7. **Mac UI QA·일상 설치**: 먼저 opt-in 임시 SQLite fixture 창으로 아래 클릭·초안·삭제 성공 QA를 수행한다. 안정 Release bundle만 설치한다. 앱 bundle 백업 후 기존 앱을 정상 종료하고 `/Applications/ShuffleNote.app`을 교체·재실행한다. 문서·SQLite/WAL/SHM·설정·iCloud 데이터는 삭제하거나 직접 수정하지 않는다. 설치본에서는 열람·선택·스크롤·메뉴 취소만 확인한다. 실제 노트 삭제나 테스트용 본문 변경은 하지 않는다.
8. **최종 검토·커밋**: 실제 diff와 상태를 검토하고 이번 소스/테스트/문서만 stage한다. `.build/`, `.omo/`, 사용자 자료를 포함하지 않는다. push/PR/merge/release는 하지 않는다.

## 5. 자동 검증 명령과 기대 결과

아래 명령은 **구현 승인 후** 저장소 루트에서 실행한다. 이번 계획 작성 단계에서는 실행하지 않는다.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos --filter NoteListSelectionTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos --filter NoteRowMouseInteractionTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer SHUFFLENOTE_SIGNING_MODE=development bash macos/scripts/build-app.sh
codesign --verify --deep --strict macos/build/ShuffleNote.app
git diff --check
```

기대: 각 명령 exit 0. 기존 테스트 포함 실패 0. 빌드 결과는 `macos/build/ShuffleNote.app`, 기존 iCloud Development 권한 유지. 서명/프로비저닝이 없으면 설치를 진행하지 않고 구체적인 blocker를 보고한다. 무서명이나 App Store 배포본으로 우회하지 않는다.

임시 UI fixture 실행 명령(고유-run과 절대 완료 경로를 먼저 기록한다):

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer SHUFFLENOTE_NOTE_LIST_MANUAL_QA=1 SHUFFLENOTE_NOTE_LIST_QA_DONE_PATH=/absolute/evidence/run/qa.done swift test --package-path macos --filter NoteListManualQATests
```

실행 명령은 비동기 터미널 세션으로 시작하고 UI 도구로 해당 테스트 창을 조작한다. 진행 중 UI 화면·결과를 기록하며, 완료 파일은 QA 통과 후에만 생성한다. full suite 기본 실행의 opt-in manual/snapshot skip은 실패가 아니며 실제 UI 검증과 구분해 보고한다.

순수 selection 필수 사례:

| 순서/입력 | 기대 결과 |
|---|---|
| 일반 B → Cmd D | `{B,D}`, anchor D, open D |
| 위 상태 → Cmd B | `{D}`, anchor B, 반환 nil |
| 일반 B → Shift E → Shift C | `{B,C}`, anchor B |
| 일반 D → Shift B | `{B,C,D}`, anchor D |
| 일반 B → Cmd E → Cmd+Shift C | `{B,C,D,E}`, anchor E |
| 마지막 B를 Cmd 해제 | 빈 집합, anchor B, 반환 nil |
| anchor 없음 → Shift C | `{C}`, anchor C |
| `{A,E}`, anchor E → visible `[A,B,C]` reconcile → Shift C | `{C}`, anchor C |
| 일반 B → visible `[E,D,C,B,A]` → Shift E | `{B,C,D,E}`, anchor B |
| 존재하지 않는 X 클릭 | 상태 불변, 반환 nil |
| reconcile 반복 | 동일 상태; 빈 visible이면 집합/anchor 모두 비움 |
| 삭제 전 `{B,D}`, anchor B; deleted B가 remaining에 존재 | false, 선택과 anchor 불변 |
| 같은 선택에서 deleted B 없음, visible `[A,C,D,E]`, replacement C | true, `{D}`, anchor nil; C 자동 추가 없음 |
| `{B}` 삭제 성공, visible `[A,C]`, replacement C | true, `{C}`, anchor C |
| 마지막 visible 삭제 성공, replacement nil | true, 빈 집합/anchor nil |

합성 이벤트 필수 사례: plain/command/shift/command+shift/option intent 매핑, clickCount 1 콜백 한 번, 유효한 plain count 2 빠른 입력 한 번 및 selection 추가 호출 0, 첫 클릭 기록 없음/다른 ID/시간 초과 count2는 open 0, count2 소비 후 중복 재전달은 open 0, modifier double에서 toggle 한 번·빠른 입력 0, 두 이벤트 사이 modifier 변경 시 첫/두 flags를 모두 고려, count 3 무시, menu selector가 최신 delete callback만 호출, updateNSView 후 예전 closure 호출 0. Control+클릭은 selection/open callback 0. 스크롤 전달과 실제 메뉴 팝업은 아래 UI QA로 별도 검증한다.

## 6. 실제 Mac UI 승인 기준

기존 노트가 5개 이상인 화면에서 제목 대신 화면 순서 A~E로 기록한다. 콘텐츠 전문을 증거 로그에 복사하지 않는다. 임시 창 테스트 harness는 `/Applications` 설치 전에 제거하고 안정 앱을 다시 빌드한다.

- B 일반 클릭 → D Cmd 클릭 → B Cmd 클릭: 두 행 강조 후 D만 강조. 마지막 선택 해제 시 강조는 0개, 본문은 유지. 일반 클릭으로 단일 선택 복귀.
- B 클릭 → E Shift 클릭 → C Shift 클릭: B~E 후 B~C. D 클릭 → B Shift 클릭: 역방향 B~D. 범위 양 끝 포함.
- Cmd+Shift 합집합이 표와 일치. 최신순·오래된순·좋아요순·길이순 각각 현재 화면 순서 적용. 동률의 별도 정렬 정책은 도입하지 않는다.
- 검색으로 일부 선택을 숨겼을 때 hidden selection 제거, 검색 결과 0이면 선택 0, 편집 초안 유지. 검색 취소 후 숨겼던 선택 복원 안 됨.
- 편집 초안을 실제로 변경한 뒤 다른 노트 Cmd 추가/Shift 선택: 이전 노트에만 초안 저장, 클릭 시 보던 순서로 범위 계산, 편집기 대상 정확함. 반복 클릭/해제만으로 수정일·목록 순서가 바뀌지 않음.
- plain 더블클릭 빠른 입력 한 번. Cmd/Shift 더블클릭 빠른 입력 없음, 두 번 토글 없음. 목록 스크롤, 스크롤 직후 클릭, 창 재활성화 첫 클릭, 목록 폭 조절 회귀 확인.
- 우클릭과 Control+클릭 메뉴가 실제 열리고 선택 집합은 유지. 선택된 행과 미선택 행 모두 확인. 메뉴 밖 클릭으로 취소 시 변화 없음.
- 삭제 성공은 위 임시 SQLite fixture에서만: 다중선택/0선택 Delete와 Forward Delete no-op; 1선택은 그 노트만 삭제; 편집기 삭제와 우클릭 삭제는 명시 대상 하나만 삭제. 삭제 후 남은 선택·anchor·active replacement 정책 일치. 삭제 실패 전이는 순수 자동 테스트 증거로 따로 보고하고 실제 DB 실패 검증이라고 표현하지 않는다.
- 새 노트 생성 시 단일 선택/기존 편집기 포커스. 빠른 입력 창 편집이 목록 내용을 갱신해도 선택 ID가 안정적임. 앱 재실행 후 선택 집합은 초기 선택 하나로 돌아옴.
- VoiceOver에서 선택 행 selected trait 확인, 투명 오버레이가 중복 요소로 읽히지 않음.
- `/Applications/ShuffleNote.app`을 명시적으로 실행하고 PID 실행 경로 및 실행 파일 SHA-256이 새 빌드와 일치함을 확인한다. 단순 `open` 성공을 UI QA 성공으로 기록하지 않는다.

스크린샷 최소 3장: Cmd로 떨어진 두 행 선택, Shift 범위 선택, 검색 후 정리된 선택. 테스트 결과·빌드·서명·설치·실행·실제 UI 관찰을 각각 구분해 기록한다. 이 기능은 UI 상태만 바꾸므로 기기 간 동기화 완료를 주장하지 않는다.

## 7. 롤백과 최종 보고

설치 전 기존 `/Applications/ShuffleNote.app` bundle을 `.omo/evidence/macos-note-multiselection-20261009/` 아래 고유 백업 경로에 복사하고 해시를 기록한다. 같은 경로의 기존 백업을 덮어쓰지 않는다. UI QA 실패 시 새 앱을 정상 종료하고 백업 bundle만 복원·재실행한다. 사용자 저장소는 롤백 대상이 아니다. 동작 검증에서 만든 데이터는 해당 disposable fixture 범위에서만 처리한다.

소스 롤백은 이번 구현 커밋만 `git revert <implementation-commit>`한다. mixed working tree를 reset/checkout으로 지우지 않는다. 새 순수 모델/어댑터/테스트 제거와 Views.swift 되돌리기 외에 DB migration이 필요하지 않다.

최종 보고 양식:

1. 구현 동작: Cmd 토글, Shift 범위, Cmd+Shift, 검색/정렬, 편집기·삭제 경계.
2. 변경 파일 및 커밋 SHA/메시지.
3. 자동 테스트 명령·exit code·실패 수, Release 빌드·서명 결과.
4. 설치·실행 경로와 동일성 증거, 실제 클릭/스크롤/메뉴/초안 QA 및 스크린샷 경로.
5. 미검증 항목과 blocker, 앱 bundle 롤백 위치.

이번 단계의 완료 조건은 이 계획 문서의 검토·저장·커밋이다. 사용자 구현 승인이 오기 전에는 4~6절의 구현·검증·설치 작업을 시작하지 않는다.
