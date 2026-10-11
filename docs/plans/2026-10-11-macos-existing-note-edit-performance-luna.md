# macOS 기존 노트 편집 지연 개선 — Luna 실행 계획

작성일: 2026-10-11 (Asia/Seoul)
조사 기준: `fb8ee7d138eb2df14bec7dade24b8ed7c308661a`
상태: 코드 조사와 계획 작성만 완료. 구현 승인 전 테스트·빌드·설치·앱 데이터 변경 금지.
실행 모델: 승인 후 명시적으로 사용 가능한 `gpt-6-luna` 실행 에이전트. 상위 에이전트는 범위와 증거를 검토한다. 해당 모델을 사용할 수 없으면 알리고 임의 대체하지 않는다.

## 1. 결론과 목표

CloudKit 네트워크 전송 자체보다 **각 입력이 메인 스레드에서 기존 CRDT 문서 전체 수정·직렬화·다중 SQLite 기록·전체 노트 재조회로 이어지는 구조**가 우선 개선 대상이다. 네트워크 간격만 늘리는 수정은 충분하지 않다.

권장 동작:

| 작업 | 시점 | 보존/완료 기준 |
|---|---|---|
| 편집 화면 | 입력 즉시 | NSTextView 입력과 커서/실행 취소 유지 |
| 로컬 본문 저장 | 입력 변경을 받은 즉시 | SQLite 본문과 미반영 편집 행을 한 트랜잭션에 기록 |
| 로컬 Automerge/outbox 갱신 | 마지막 입력 후 750ms, 연속 입력 중 최대 3초 간격 | 노트별 최신 본문 하나만 기존 CRDT에 반영 |
| CloudKit 전송 예약 | 마지막 로컬 변경 후 5초, 연속 변경 중 최대 30초 | 최신 durable outbox를 기존 coordinator가 처리 |
| 활성 상태 원격 재조회 | 기존 15초 주기 유지 | push를 놓쳐도 재조정 가능 |

로컬 DB 저장 완료와 다른 기기에 표시된 상태는 별도다. 네트워크 지연/오프라인 때문에 원격 반영 시간은 보장할 수 없다.

비목표: iOS 편집 흐름 변경, 서버 도입, 기존 CRDT history 정리/재생성, CloudKit 스키마 변경, seed 충돌 정책 변경, 실제 노트 삭제, App Store 배포. 새 의존성도 추가하지 않는다.

## 2. 확인한 코드와 미검증 가설

다음 줄 번호는 조사 기준 커밋의 위치다.

1. `macos/Sources/ShuffleNoteMac/Views.swift:139`의 본문 변경은 `scheduleAutosave()`를 부른다. 같은 파일 357–372행은 `DispatchQueue.main.async`만 사용한다. 시간 debounce가 아니라 다음 main turn에서 실행하는 저장이다.
2. `QuickInputController.swift:90`의 `draft.$content.sink`는 변경마다 `saveDraft()`를 호출한다. 260행에서 기존 노트 `updateNote`를 호출한다.
3. `NoteStore.swift:99`의 `updateNote`는 `fetchNotes()` 전체 조회 → `commitSyncDocument` → 본문/통계 SQL → `reload()` 전체 조회 → 변경 알림 순서다. 클래스는 `@MainActor`다.
4. `NoteStore.swift:478`은 로컬 문서 수정 외에 활성 계정 scope로 admission/merge/baseline 처리를 수행한다.
5. `ShuffleNoteSyncRepository.swift:328`의 `editDocument`는 기존 Automerge bytes를 로드한다. 1095행부터 저장 bytes·projection·outbox·edit journal을 기록한다.
6. `ShuffleNoteSyncDocument.swift:119`의 `replaceText`는 **기존 Unicode scalar 전체를 삭제하고 본문 전체를 삽입**한다. 한 글자 수정도 같은 방식이다. 기존 문서의 누적 history와 전체 bytes 저장이 새 짧은 노트와 비용 차이를 만들 가능성이 있다.
7. `CloudSyncController.swift:27`은 이미 1초 지연과 15초 주기 재조정을 갖는다. 매 키 입력이 곧바로 네트워크 요청이라는 설명은 정확하지 않다. 다만 timer/활성화/push/직접 `syncNow`는 별도의 시작 경로다.
8. `Views.swift:54`의 검색·정렬, `draftCounts`, presentation 계산과 `CurrentLineTextEditor.swift`의 레이아웃도 반복 비용 후보다.
9. 새 빈 노트도 생성 이후 `updateNote`를 사용한다. 따라서 기존/신규 차이를 서로 다른 저장 경로만으로 단정하지 않는다.

미검증: 실제 키 입력 지연 시간, CRDT history 크기별 비용, SQLite 잠금 대기, AppKit 레이아웃과 네트워크 재조정 각각의 비중. 이번에는 실제 앱 타이핑/프로파일/테스트를 실행하지 않았다. 설치 앱이 조사 HEAD와 동일한지도 확인하지 않았다.

공식 근거: [Apple — Improving app responsiveness](https://developer.apple.com/documentation/xcode/improving-app-responsiveness), [Understanding and improving SwiftUI performance](https://developer.apple.com/documentation/xcode/understanding-and-improving-swiftui-performance). 메인 스레드의 긴 작업과 과도한 뷰 갱신을 줄이고 동일 시나리오로 전후 측정한다.

## 3. 확정 설계: 로컬 저장을 늦추지 않고 CRDT 작업을 묶는다

### 3.1 미반영 편집의 durable 계약

`NoteStore.bootstrapDatabase()`에 macOS 전용 테이블을 추가한다. 기존 테이블과 기존 데이터는 재작성하지 않는다.

```sql
CREATE TABLE IF NOT EXISTS mac_pending_sync_edits (
  note_id TEXT PRIMARY KEY NOT NULL,
  content TEXT NOT NULL,
  revision INTEGER NOT NULL,
  edited_at INTEGER NOT NULL
);
```

`revision`은 이 pending 행의 로컬 재시도/최신성 식별자다. SyncCore `localGeneration`이나 서버 revision과 혼용하지 않는다. pending 행을 제거한 다음 새 편집은 revision 1로 시작해도 된다. 비동기 완료를 도입하지 않으므로 세션 간 비교에 사용하지 않는다.

`updateNote(id:content:) -> Bool`을 `@discardableResult`로 변경한다.

UI 호출에는 `expectedContent: String`을 추가한 overload를 사용한다. 메인에서는 `savedDraftContent`, QuickInput에서는 `editingOriginalContent`를 넘긴다. DB의 현재 본문과 expectedContent가 UTF-8로 다르면 CAS 실패로 반환하여 다른 창의 편집을 덮어쓰지 않는다. 기존 테스트/명시적 비UI 호출의 두 인자 API는 현재 단일 행을 expectedContent로 읽어서 공통 구현을 호출한다. queued main callback은 noteID/content/expectedContent/selection token을 캡처하고, token 또는 현재 선택 ID가 달라졌으면 폐기한다.

- 단일 노트 조회 `fetchNote(id:)`를 추가한다. 본문은 UTF-8 bytes의 정확한 동일 여부로 비교한다. Unicode 정규화가 같은 서로 다른 입력을 임의로 생략하지 않는다.
- 변경 없는 호출은 true, 없는 ID는 false. tombstone을 새 문서로 복원하지 않는다.
- `BEGIN IMMEDIATE` → 해당 notes 행 본문/통계/edited_at 갱신 → pending UPSERT(revision 증가, 최신 content) → COMMIT을 하나의 트랜잭션으로 처리한다.
- SQL 실패는 ROLLBACK, false 반환, 오류 표시. `savedDraftContent`나 QuickInput의 `editingOriginalContent`를 성공으로 갱신하지 않는다. 현재 화면 draft를 유지한다.
- 기존 `execute()`는 오류를 반환하지 않으므로 새 편집/pending 트랜잭션에는 사용하지 않는다. prepare/bind/step/commit 실패를 throw하는 `executeChecked`와 `withCheckedTransaction`을 추가한다. 다른 기존 SQL 호출을 무관하게 전면 변경하지 않는다.
- 성공 후 메모리 `notes` 배열의 해당 요소만 새 Note로 교체한다. 전체 `fetchNotes()`/`reload()`를 호출하지 않는다. 순서는 기존 배열 순서를 유지하고 화면의 정렬 정책은 기존처럼 적용한다.
- 입력 변경 알림은 즉시 발생시켜 CloudKit의 idle 기준을 실제 입력 시점으로 갱신한다. 이 알림으로 CRDT를 즉시 계산하지 않는다.
- 알림은 기존 `.noteStoreLocalNotesDidChange`를 유지한다. notes+pending COMMIT, 사용자 생성/삭제/점수 변경에서만 보낸다. drain/recovery/원격 apply/reload는 이 알림을 보내지 않는다. drain으로 생긴 outbox는 앞선 입력 알림의 예약이 처리한다.
- `updateNote`에서 `commitSyncDocument`를 호출하지 않는다. 로컬 본문과 pending은 durable, CRDT는 잠시 이전 상태라는 계약을 명시한다.

`updatedAt`과 pending `edited_at`은 같은 사용자 편집 시각(ms)으로 기록한다. drain은 둘을 변경하지 않는다. 기존 remote 내용이 실제로 바뀌는 projection 정책은 유지하지만, 같은 내용의 재조정/읽기는 수정일을 갱신하지 않는다.

로컬 SQL busy/locked는 UI에서 동기 sleep으로 재시도하지 않는다. 짧은 busy timeout(최대 5ms)을 사용하고 트랜잭션 rollback 후 실패를 반환한다. 메인/QuickInput 각각 실패한 최신 draft를 250/500/1000/2000ms로 재저장 예약하고 이후 2000ms 간격을 유지한다. 같은 note/session의 최신 snapshot만 유지한다. 종료/전환은 이 실패 draft가 로컬 저장될 때까지 취소한다. 반복 실패는 오류 표시와 draft 유지, 데이터 초기화 금지다.

### 3.2 pending drain과 복구

`NoteStore.flushPendingSyncEdits() throws`를 추가한다. 모든 호출은 MainActor에서 직렬 실행한다. 기존 SQLite 포인터나 NoteStore를 `Task.detached`로 넘기지 않는다.

노트별 최신 pending을 읽고 다음 순서로 처리한다.

1. 해당 notes 행이 존재하고 content와 pending이 일치하는지 확인한다. 불일치는 pending을 삭제하지 않고 오류로 보존한다.
2. `commitLocalSyncDocument`로 **local scope만** 최신 본문을 반영한다. 기존 문서면 최소 변경 API를 사용한다. 문서가 없으면 기존 create fallback을 사용하되 tombstone 오류는 보존한다.
3. 성공 후 `DELETE ... WHERE note_id=? AND revision=?`로 처리한 pending만 지운다. drain은 본문/수정일을 다시 갱신하거나 전체 목록을 reload하지 않는다.
4. SyncCore 실패 또는 pending DELETE 실패는 pending 유지, 오류 표시, 재시도. 일부 노트가 실패해도 다른 노트 drain은 계속하며 마지막에 실패 ID를 포함한 오류를 반환한다.
5. SyncCore 반영 뒤 pending 제거 전에 crash가 나면 다음 실행에서 동일 본문을 no-op으로 확인하고 pending만 제거한다. generation/outbox를 불필요하게 증가시키지 않는다.

5번의 정확한 판정은 **local scope stored document가 non-tombstone이고 scalar 본문이 pending.content와 동일**한 경우다. `minimizingTextChanges=true` repository 분기가 기존 document를 그대로 반환한다. 추가 idempotency 키를 만들지 않는다. pending은 최종 텍스트 반영 계약이며 키 입력별 CRDT operation 보존 계약이 아니다.

계정 scope 반영은 기존 `prepareForSync` → `mergeLocalSyncScope` → admission/merge 경로에 모은다. 편집마다 계정 문서를 수정하지 않는다. accepted baseline, common history, 독립 seed conflict, quarantine 정책은 유지한다.

초기화 순서: DB bootstrap/migration → SyncCore repository 생성 → **pending drain** → 기존 `recoverLocalSyncProjection()` → reload. drain 실패 시 기존 recovery를 실행해 최신 notes를 오래된 CRDT로 덮어쓰지 않는다. 로컬 notes를 표시하고 pending과 오류를 보존한다. 다음 성공적인 drain 후 recovery를 재개하는 `localProjectionRecoveryPending` 플래그를 둔다.

플래그가 true인 동안 recovery/apply/prepare를 금지하고, 다음 drain이 모든 pending을 성공 처리하면 recovery → reload 성공 이후에만 false로 바꾼다. 함수 호출자가 drain을 빠뜨리지 않도록 `prepareForSync`/`applySyncProjection` 자체의 시작에도 drain precondition을 둔다. pending이 존재하는 동안 local scope를 원격 내용으로 바꾸는 경로는 모두 이 guard를 통과해야 한다. 이를 통해 minimal splice가 계산하는 현재 CRDT base가 pending 기록 이후 몰래 원격 projection으로 바뀌지 않게 한다. 테스트에서는 이 precondition을 우회하지 않는다.

삭제: 해당 노트의 pending을 먼저 drain해 기존 편집 history를 보존한 후 기존 tombstone 처리를 수행한다. drain 실패 시 삭제를 진행하지 않고 오류를 표시한다. tombstone 및 notes 삭제 성공 후 pending이 남아 있지 않은지 확인한다. 예약된 drain이 삭제한 노트를 재생성해서는 안 된다. 다중 선택 삭제 규칙은 변경하지 않는다.

삭제/전환 순서: 화면 draft 로컬 저장 성공 → 해당 세션 queued callback token 무효화 → 해당 노트 pending drain 완료 → 삭제 또는 선택 변경. 실패하면 기존 선택/draft를 유지한다. 삭제 처리 중에는 scheduler callback을 취소하고 종료 후 남은 pending에 대해서만 재예약한다.

### 3.3 스케줄러와 경계

새 `MacEditBatchScheduler.swift`에 MainActor 스케줄러를 둔다. clock/scheduling을 closure로 주입해 테스트에서는 가상 시간으로 진행한다. 상태: `idle`, `scheduled(firstDirtyAt, lastEditAt, token)`, `flushing`, `retryPending`.

- 변경 시 기존 token 취소, `min(lastEditAt+0.75, firstDirtyAt+3)`에 drain 예약.
- 연속 입력 중 3초 drain 후 아직 dirty하면 새 묶음 시작. 입력이 없으면 timer 종료.
- 취소한 콜백은 token 검사로 무효화한다. scheduler는 본문 snapshot을 캡처하지 않고 실행 시 DB의 최신 pending을 읽는다.
- 실패 재시도는 1/2/5/15/30초로 증가하고 상한 30초를 유지한다. 새 입력은 최신 본문을 보존하지만 오류 때 매 키마다 SyncCore 재시도를 실행하지 않는다.
- 앱 비활성화/창 닫기/노트 전환/QuickInput 숨김/Command-Enter/정상 종료에는 화면의 최신 draft를 먼저 로컬 저장하고 `flushPendingSyncEdits`를 즉시 호출한다. 네트워크 완료를 기다리지 않는다.
- `AppDelegate.applicationShouldTerminate`에서 메인 편집과 QuickInput의 flush callback을 실행한다. 로컬 본문 저장 실패면 종료 취소 및 기존 창을 보여 오류를 표시한다. CRDT drain만 실패하고 본문+pending 저장이 성공했다면 종료 가능하며 재시작에서 복구한다.
- MainWindowController의 window delegate(close)와 toggle(orderOut), 앱 didResignActive에 같은 flush 경로를 연결한다. SwiftUI `.onDisappear`만 종료 보장으로 사용하지 않는다.

### 3.4 CRDT 최소 변경, macOS opt-in

`ShuffleNoteSyncDocument.replaceTextMinimally(with:)`를 추가한다. 기존 `replaceText`는 유지한다.

1. 현재/목표 본문을 Unicode scalar 배열로 읽는다.
2. 동일 scalar 배열이면 no-op.
3. 공통 prefix 길이 p, 겹치지 않는 공통 suffix 길이 s를 계산한다.
4. 기존 중간 길이 = old.count-p-s; 새 중간 = new[p..<new.count-s].
5. 기존 `splice(at: UInt64(p), delete: Int64(oldMiddleCount), insert: newMiddle)`를 정확히 한 번 호출한다.

UTF-16 NSRange, Swift Character 수와 혼용하지 않는다. emoji/결합문자/한글 자모의 scalar 경계를 보존하며 normalization을 하지 않는다. 여러 떨어진 수정은 한 중간 구간으로 묶는다. 최소 편집 거리 알고리즘이나 새 라이브러리는 도입하지 않는다.

repository `editDocument`에 `minimizingTextChanges: Bool = false`를 추가한다. true일 때만 최소 변경을 사용하고 현재 본문과 목표의 scalar가 동일하면 기존 stored document를 그대로 반환한다. schema, generation/ACK, outbox/저널 transaction 계약은 변경하지 않는다. macOS `commitLocalSyncDocument` 및 `admitMigrationSeed`의 일반 edit 분기에서 true로 호출한다. iOS 호출의 기본 동작은 유지한다.

누적된 과거 CRDT bytes는 줄어들지 않는다. serialization 지연이 남으면 성능 완료를 주장하지 않는다. CRDT를 새 seed로 리셋하거나 history를 지우는 방안은 이번 실행에서 금지한다.

### 3.5 CloudKit 실행 경계

`reconciliationDelay=5`, `activeReconciliationInterval=15`, 새 `maxLocalReconciliationDelay=30`.

- 로컬 알림의 `scheduleReconciliation`은 첫 미전송 편집 시각과 마지막 편집 시각으로 idle 5초/max 30초를 예약한다. sync 실행 중 로컬 알림도 이 예약을 사용한다. 매 알림이 즉시 pendingSync를 올려 무한 연속 실행시키지 않는다.
- 예약 상태는 `firstLocalChangeAt`, `lastLocalChangeAt`, token을 갖고 성공한 run의 시작 시각 이전 변경만 처리 완료로 본다. await 중 새 입력이 있었으면 예약을 유지한다. 전송 실패 시 dirty 시각을 지우지 않되 이미 지난 deadline에 0초 루프를 만들지 말고 다음 15초 주기/명시적 trigger에서 재시도한다. 끄기는 timer/token을 취소하고 켜기는 즉시 sync한다. 로컬 pending drain은 이 설정과 독립이다.
- timer/활성화/push/수동 sync는 기존 원격 재조정 진입점을 유지한다. 15초 timer가 5초/30초 예약보다 먼저 최신 로컬 내용도 보낼 수 있다는 점은 허용한다. 목표는 전송 횟수 감소이지 엄격한 5초 최소 보류가 아니다.
- `runSyncLoop`는 currentAccount 성공 후 **pending drain → prepareForSync → captureLocalSyncDocuments → coordinator await → pending drain → applySyncProjection** 순서로 호출한다.
- 어느 drain에서든 실패하면 해당 run의 prepare/apply를 중단하여 오래된 CRDT가 pending 본문을 덮어쓰지 않게 한다. durable outbox와 pending은 유지한다.
- await 중 편집이 발생하면 두 번째 drain이 localGeneration을 올리므로 기존 snapshot guard가 새 로컬 본문을 보호한다. 다음 예약 sync에서 account scope에 반영한다.
- 네트워크 오류 후에도 periodic/push/활성화 재시도와 accountEpoch/opaque token/ACK generation 계약을 유지한다.

## 4. 파일과 구현 순서

각 단계는 먼저 지정 파일을 읽고 작은 커밋 단위로 진행한다. 테스트 단계는 구현 승인 이후다.

1. **성능 기준 기록** — 기존 `Views.swift`, `QuickInputController.swift`, `NoteStore.swift`, SyncCore document/repository, `CloudSyncController.swift`를 읽는다. fixture DB에 500개 노트(편집 노트 10KB/100KB), 신규와 1,000회 편집 history 문서를 만든다. 실제 사용자 DB와 실계정 CloudKit에 fixture를 넣지 않는다. Instruments Time Profiler로 입력 경로/저장/drain의 main thread 비용을 비교할 기반을 기록한다. 공개 로그에는 본문/계정 ID를 남기지 않는다.
2. **최소 CRDT 변경** — 위 두 SyncCore 소스와 `ShuffleNoteSyncDocumentTests.swift`, `ShuffleNoteSyncRepositoryTests.swift`만 수정한다. 동일 입력 no-op, Unicode, 독립 actor merge, generation/outbox 중복 여부가 검증되면 완료. 기존 replaceText/default 호출의 계약은 보존.
3. **durable pending과 저장 분리** — `NoteStore.swift`, 새 `MacEditBatchScheduler.swift`, 새 `NoteStorePendingSyncTests.swift`, 새 `MacEditBatchSchedulerTests.swift`, 기존 `NoteStoreTests.swift`/`NoteStoreCloudSyncTests.swift` 수정. 단일 SQL transaction, 오류 반환, 단일 행 조회/메모리 교체, drain/재시작/삭제 계약을 구현. 본문 저장 성공 전에 메모리만 먼저 성공 처리하지 않는다.
4. **UI·생명주기 연결** — `Views.swift`의 scheduleAutosave/saveDraftNow는 새 Bool을 확인한 뒤 saved 값을 바꾼다. QuickInput의 saveDraft도 성공한 뒤 originalContent를 갱신한다. 기존 첫 입력 즉시 노트 생성과 빈 새 QuickInput 삭제는 유지. `AppDelegate.swift`, `MainWindowController.swift`에 flush 연결, Views에 메인 draft flush callback 등록/해제. QuickInput과 메인이 같은 노트를 열면 기존 값의 노트 snapshot을 재저장하지 않고 실제로 변경한 draft만 저장한다. 기존 다중 선택·포커스·action bar·delayed QuickInput 닫기 설정은 보존한다.

   호출부별 실패 정책: 메인 `saveDraftNow`는 Bool을 반환하고 selectNote/createBlankNote/점수 변경/창 숨김 요청자는 false이면 후속 작업을 중단한다. QuickInput `show`/hide/saveAndClear/Command-Enter도 false이면 편집 ID나 draft를 지우지 않는다. CAS 실패에는 무한 자동 재시도를 하지 않고 “다른 편집창에서 내용이 변경되었습니다”를 표시한다. 메인과 QuickInput의 깨끗한 draft만 store 갱신을 따라가고, dirty draft는 그대로 유지한다. CAS 충돌 해결 액션은 “새 노트로 보존 후 최신 내용 불러오기” 하나로 고정한다. 이 액션은 기존 draft를 `addNote`로 별도 보존하는 데 성공한 뒤 원본의 최신 본문을 로드한다. 기존 원본을 덮어쓰거나 실패 draft를 무조건 삭제하는 버튼을 만들지 않는다. 이 경로도 fixture로 검증한다.
5. **동기화 경계** — `CloudSyncController.swift`, `CloudSyncControllerTests.swift` 수정. 두 drain 위치와 5초/30초 스케줄을 검증하고 기존 `testLocalEditDuringSyncAwaitIsPreservedByProjectionSnapshot`을 pending 상태를 포함하도록 확장한다. syncNow 진입 경로에서 drain을 빠뜨리지 않는다.
6. **회귀/성능/설치 검증** — 아래 명령과 시나리오 수행. fixture 계측 harness는 설치 전에 제거하고 안정 앱으로 재빌드. 결과가 기준을 못 넘으면 blocker와 trace를 기록하고 완료/설치 승인 상태를 임의로 꾸미지 않는다.

`CurrentLineTextEditor`의 styling/ensureLayout/attach와 UI 전면 구조 변경은 이번 구현 범위에 포함하지 않는다. 동기화·CRDT 개선 이후에도 여기서 지연이 지배적이면 trace를 근거로 별도 계획을 작성한다. 즉흥 리팩터링을 금지한다.

## 5. 반드시 추가할 검증 입력과 기대 결과

| 입력/상황 | 기대 결과 |
|---|---|
| 동일 본문 재저장 | pending/generation/outbox/updatedAt 증가 없음 |
| 100ms 간격 5회 편집 | 각 SQLite 본문 즉시 최신, 750ms idle 이후 CRDT 1회 반영 |
| 10초 연속 입력 | CRDT 최대 간격 3초, 마지막 idle에 잔여 반영; SQLite는 입력마다 보존 |
| pending을 남긴 채 저장소 객체 재생성 | recovery 이전 pending 반영, 최신 본문/edited_at 유지 |
| SyncCore 반영 성공 후 pending DELETE 실패 | 재시작 재시도에서 generation 중복 증가 없음 |
| 로컬 notes/pending SQL 실패 | 양쪽 rollback, false 반환, draft 유지, 성공 표시 금지 |
| SyncCore 실패 | notes+pending 유지, 원격 apply 중단, 재시도 후 복구 |
| pending 이후 삭제/다중 선택 삭제 | 최신 편집 보존 뒤 tombstone, 예약 drain이 부활시키지 않음 |
| coordinator await 중 새 입력 후 remote projection | 두 번째 drain/snapshot guard로 새 로컬 본문 보존, 다음 run에서 반영 |
| 계정 전환·동기화 끄기·독립 seed conflict | 계정/seed 정책 유지, local pending은 네트워크 설정과 무관하게 drain |
| 한글·분해 자모·😀·ZWJ emoji·CRLF·빈 본문·대량 붙여넣기 | exact scalar round trip, 커서·Undo·IME 회귀 없음 |
| 관련 history 두 actor가 서로 떨어진 위치 편집 | 최소 splice 후 양쪽 변경 보존; 독립 seed 자동 merge 금지 |
| 메인+QuickInput 동일 노트·노트 전환·Cmd-Q·창 닫기 | 실제 변경 draft만 저장, 늦은 callback의 다른 노트 덮어쓰기 없음 |

시간 테스트는 가상 scheduler를 사용한다. 새로운 단위 테스트에 실제 30초 sleep을 넣지 않는다. 기존 테스트의 `updateNote` 직후 account scope/outbox가 즉시 바뀌는 가정은 명시적 drain/prepare 이후의 검증으로 변경한다. 로컬 본문 즉시 저장에 대한 검증은 약화하지 않는다.

성능 통과 기준(실측 전 목표): 입력 이벤트에서 SyncCore edit/load/save 호출 0회, updateNote에서 전체 노트 SELECT 0회; 10KB/100KB fixture 500노트에서 지속적인 100ms 이상 main-thread stall 없음, 입력 관련 main-thread 작업 p95 16ms 이하. drain은 별도로 p95/최대 시간을 기록한다. 3초마다 긴 stall이 발생하면 통과가 아니다. threshold를 맞추기 위해 fixture를 축소하지 않는다. 스케줄러 묶음 횟수와 실제 CloudKit 요청 횟수는 구분해서 기록한다.

## 6. 승인 후 실행할 명령과 실제 앱 확인

저장소 루트에서 실행:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path packages/ShuffleNoteSyncCore --filter ShuffleNoteSyncDocumentTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path packages/ShuffleNoteSyncCore --filter ShuffleNoteSyncRepositoryTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter NoteStorePendingSyncTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter MacEditBatchSchedulerTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter CloudSyncControllerTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path packages/ShuffleNoteSyncCore
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos
git diff --check
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer SHUFFLENOTE_SIGNING_MODE=development bash macos/scripts/build-app.sh
```

기대: 관련 테스트/전체 테스트 통과(기존 skip은 별도 기록), diff 오류 없음, development iCloud 서명이 포함된 안정 앱 빌드 성공. iOS 앱은 변경/설치하지 않는다.

구현 승인 후 프로젝트 daily-use 설치 정책에 따라 실행 앱을 정상 종료하고 앱 bundle만 `/Applications/ShuffleNote.app`에 교체·재실행한다. 기존 bundle은 복구용으로 보관한다. 코드서명 검증과 빌드/설치 실행파일 SHA-256 비교를 수행한다. 사용자 SQLite/문서/UserDefaults/iCloud 데이터는 삭제하지 않는다.

실제 데이터 경로는 실행 앱 sandbox/container를 확인해서 정한다. 과거 기록의 경로를 추정으로 덮어쓰지 않는다. SQLite 백업은 실행 앱 정상 종료 후 SQLite backup API로 생성해 WAL까지 일관된 snapshot을 확보한다. raw DB 파일 하나만 복사하지 않는다.

실제 UI 시나리오:

1. 별도 로컬 fixture에서 기존 긴 노트 중간/끝에 한글 입력, 붙여넣기, Undo/Redo, 선택 범위, 스크롤 검사. 새 노트와 동일 조건으로 전후 측정.
2. 입력 직후 노트 전환, QuickInput 전환, Cmd-W, 앱 비활성화, Cmd-Q 후 재실행. 마지막 본문이 보존되고 읽기만 해도 수정일이 바뀌는 회귀가 없어야 한다.
3. fixture에서 SyncCore 오류와 재시작 복구, offline→online, sync await 중 편집을 검증한다. 실제 노트를 삭제/손상시키는 QA 금지.
4. 기기 간 확인은 별도 사용자 허가가 있으면 임시 노트로 Mac→iPhone, iPhone→Mac, 오프라인 복구를 관찰한다. 허가/기기 접근이 없으면 미검증으로 보고하고 실제 기기 전달 완료를 주장하지 않는다.

## 7. 롤백과 최종 보고

코드 롤백은 작업 커밋만 revert한다. 기존 사용자 변경/미추적 `.build`, `.omo/evidence`는 건드리지 않는다. 앱 rollback은 백업 bundle만 복원한다.

DB에는 새 테이블이 추가되므로 앱 다운그레이드 전에 pending=0을 확인한다. pending이 남아 있으면 최신 본문/테이블을 백업하고 새 앱에서 drain 성공을 확인한 뒤 이전 앱으로 되돌린다. pending이 있는 DB를 과거 앱에 무작정 열면 과거 recovery가 내용을 덮어쓸 수 있다. 라이브 DB를 과거 snapshot으로 복원하여 최근 노트를 잃는 rollback은 금지한다.

최종 보고에는 변경 파일/커밋, 입력 즉시 SQLite 보존과 CRDT/CloudKit 지연 정책, 테스트 결과/skip, 성능 전후 p95·최대 stall·CRDT 호출 횟수, 오류/재시작 fixture 결과, 빌드/설치/실행 증거, 실제 기기 전달의 검증 여부를 구분해서 기록한다.

이번 계획 작성 시 검증: 소스 경로·호출 순서·Git diff 검토만 수행. 구현·테스트·프로파일·빌드·설치·실제 앱 데이터 변경은 수행하지 않음.
