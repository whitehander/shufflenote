# macOS 10초 자동 저장·동기화 및 백그라운드 영속화 — Luna 실행 계획

작성: 2026-10-12. 조사 기준: `633b983b8e96d30f527df6ee0e7f64f787560bf8`.
상태: **추가 설계만 완료. 이 문서는 구현 승인이나 검증 실행 결과가 아니다.**
계획 작성은 상위 에이전트가 담당한다. 후속 구현을 요청받으면 `gpt-6-luna` 실행 에이전트를 명시하고 상위 에이전트가 변경 범위·증거를 검토한다. 해당 모델이 사용 불가하면 대체 모델로 구현하지 않는다.

## 1. 확정한 제품 동작과 범위

사용자의 “따로 저장하지말고 10초 간격으로 저장+동기화”를 다음 계약으로 적용한다.

- 키 입력은 편집 세션의 메모리 초안만 변경한다. SQLite, Automerge, CloudKit 호출과 전체 노트 재조회는 입력 경로에 없다. 별도 저장 버튼 조작이 필요 없다.
- 앱 준비 완료 시점을 기준으로 **10초 고정 주기**마다 모든 dirty 세션을 스냅샷으로 모아 로컬 저장하고, 성공한 내용을 CRDT에 반영한 뒤 CloudKit 동기화를 시작한다. 입력으로 타이머를 재설정하지 않는다. 지속 입력도 매 주기 저장 대상이다.
- 노트 전환, 새 노트 열기, 편집창 숨김·닫기, 앱 비활성화·정상 종료는 10초를 기다리지 않고 마지막 초안을 로컬 저장한다. 저장 결과를 비동기로 기다리며 UI 스레드를 막지 않는다. CloudKit 완료는 창 닫기·종료 조건이 아니다.
- 일반 입력의 마지막 최대 한 주기 초안은 아직 디스크에 없을 수 있다. 강제 종료·전원 차단에서 이 구간은 복원 대상이 아니다. 정상 종료는 아래 로컬 저장 ACK를 확인한다.
- iCloud 꺼짐·오프라인에서도 10초 로컬 저장은 유지한다. 10초는 저장·동기화 **시작 주기**이며 서버 반영 완료 시간이나 앱 정지·수면 중 실행을 보장하는 시간이 아니다. 재활성화 시 즉시 저장·재조정한다.
- macOS 편집·영속화만 변경한다. iOS, CloudKit 레코드 형식, SyncCore public API, 기존 노트 ID·내용·삭제 marker, migration seed/quarantine/복구 정책을 바꾸지 않는다. 새 의존성·서버를 추가하지 않는다.

## 2. 원인과 증거

기존 결과: `docs/plans/2026-10-11-macos-existing-note-edit-performance-result.md`.
500개 임시 노트 fixture에서 본문 입력 저장 p95는 10KB 0.960ms, 100KB 8.665ms였지만, 500자·1,000회 편집 이력 drain은 p95 131.751ms/max 132.412ms로 메인 스레드 100ms 상한을 실패했다. Time Profiler drain stack 4,280ms 중 Automerge load/decode 4,134ms(96.6%)였다. 기존 full-replace/minimal-splice 순차 비교는 history가 달라 엄밀한 동일 snapshot A/B가 아니다.

현재 코드에서 확인한 경로:

| 파일·함수 | 확인한 동작 | 설계 결정 |
|---|---|---|
| `macos/Sources/ShuffleNoteMac/Views.swift` `scheduleAutosave`, `saveDraftNow` | 키마다 `NoteStore.updateNote`; lifecycle도 동기 API | 초안 등록만 수행; lifecycle 비동기 저장 |
| `QuickInputController.swift` `saveDraft`, `flushForLifecycle` | 첫 입력 INSERT, 이후 즉시 UPDATE, 동기 flush | 새 초안도 메모리에서 시작; 10초/전환 때 저장 |
| `NoteStore.swift` `init`, `updateNote`, `flushPendingSyncEdits`, recovery/projection 함수 | `@MainActor`에서 SQL와 SyncCore 작업 | UI facade와 worker backend 분리 |
| `MacEditBatchScheduler.swift` | 750ms idle/3초 최대 + 별도 retry | 제거하고 공통 10초 clock 하나로 대체 |
| `CloudSyncController.swift` | 5초 idle/30초 최대 및 15초 timer | 공통 10초 tick; push/manual/activation 유지 |
| `packages/ShuffleNoteSyncCore/Sources/ShuffleNoteSyncCore/ShuffleNoteSyncRepository.swift` `editDocument`, `writeLocalInTransaction` | lock + BEGIN IMMEDIATE 안에서 decode/splice/save; busy timeout 5초 | Core 변경 없이 MainActor의 DB 접근 제거 |
| `packages/ShuffleNoteSyncCore/Sources/ShuffleNoteSyncCore/CloudKitSyncTransport.swift` `ShuffleNoteSyncCoordinator` | 별도 actor에서 network await 사이 repository 접근 | 기존 actor 유지; UI에 repository 노출 금지 |

CRDT만 detached로 옮기고 MainActor에서 같은 DB에 UPDATE하면 worker의 SQLite write lock을 기다릴 수 있다. 따라서 로컬 SQL·복구·projection 전체를 옮긴다. repository는 `@unchecked Sendable`, FULLMUTEX, NSRecursiveLock으로 기존 transport actor와의 접근을 직렬화한다. transport actor가 worker와 같은 queue에서 실행된다고 가정하지 않는다. lock 대기는 UI 밖에서만 허용한다.

공식 근거: [Apple Dispatch queues](https://developer.apple.com/documentation/dispatch/dispatchqueue)는 비동기 queue 제출을 제공한다. [Apple 종료 응답 계약](https://developer.apple.com/documentation/appkit/nsapplication/reply(toapplicationshouldterminate:))에 따라 `.terminateLater` 반환 뒤 반드시 `reply(toApplicationShouldTerminate:)`로 완료를 응답한다. 큐 이동 후 실제 UI 반응성은 아직 미검증이다.

## 3. 파일 소유와 실행 경계

새 파일은 모두 `macos/Sources/ShuffleNoteMac/`에 둔다.

1. `MacNotePersistenceBackend.swift`: 현재 NoteStore의 DB connection, repository, activeSyncScope, recovery flag, SQL helper, migration/baseline/seed/projection 알고리즘을 이동한다. `@MainActor` 제거. 동기 함수이며 전용 worker queue에서만 호출한다. queue assertion을 모든 public backend entry에 둔다. 기존 함수 의미·SQL schema는 유지하되 본문 저장은 §4 계약을 사용한다.
2. `MacNotePersistenceWorker.swift`: `DispatchQueue(label: "com.whitehander.shufflenote.persistence", qos: .userInitiated)`와 backend 소유. backend 생성·초기화·해제도 queue에서 수행한다. continuation을 사용하는 비동기 `load`, `persistDrafts`, `drain`, `prepareSync`, `applySync`, `delete`, `adjustLikeScore`, `updateQuickInputPosition`, `createBlankNote`, `preserveDraft`만 외부 제공한다. closure·입출력은 Sendable. `queue.sync`, semaphore, `DispatchGroup.wait` 금지. backend만 소유하는 내부 참조 holder를 사용하면 Sendable 정당화와 queue assertion을 함께 둔다.
3. `MacDraftSession.swift`: §4의 Sendable 값 계약과 세션 상태 정의.
4. `MacDraftAutosaveController.swift`: MainActor 세션 registry, 단일 10초 clock, snapshot 제출·ACK 적용·lifecycle flush. clock/schedule 주입으로 테스트 가능하게 한다.
5. `NoteStore.swift`: MainActor ObservableObject facade. worker와 메모리 `notes`, 삭제 marker snapshot, `isReady`, `syncBridgeError`, 마지막 publication sequence만 소유한다. `fetchNote`, `cloudNoteSnapshots`, `deletedNoteMarkers`는 메모리 조회만 한다. 기존 synchronous mutation API는 제거하고 async throws로 바꾼다. `syncRepositoryForCoordinator` getter를 제거한다. UI가 worker backend에 직접 접근하지 않는다.

`Models.swift`의 `Note`, `WindowPosition`, `TextCounts`와 `CloudNoteSyncModels.swift`의 snapshot/marker를 Sendable로 만든다. 기존 `createCounts`는 worker 저장 단계에서 수행하고 키 입력마다 목록용 count를 계산하지 않는다. 편집기 자체 표시용 계산은 별도 측정한다.

## 4. 정확한 저장·세션 계약

### 4.1 값과 상태

`DraftSessionID = UUID`. 세션은 `sessionID`, `sessionEpoch: UInt64`, `noteID: String`, `kind: existing | provisional`, `baseContent: String`, `draftContent: String`, `revision: UInt64`, `persistedRevision: UInt64`, `lastDurableVersion: UInt64`, `conflict: none | changed | deleted`, `inFlightRevision: UInt64?`를 갖는다. 세션 소유는 main editor/QuickInput별로 분리한다. 본문이 같은 noteID라고 세션을 합치지 않는다.

`DraftSaveRequest: Sendable` = sessionID/epoch/noteID/kind/submittedRevision/expectedContent/content 및 새 노트 createdAt·position. revision은 입력값이 exact UTF-8로 달라질 때만 증가한다. dirty 판정은 `revision != persistedRevision`와 본문 exact 비교를 함께 사용한다. 선택·재열기는 epoch를 증가시킨다.

`DraftSaveOutcome: Sendable` = `.saved(DraftSaveAck)` / `.conflict(noteID, latestNote: Note?)` / `.failed(message: String)`.
ACK = `sessionID`, `sessionEpoch`, `submittedRevision`, `savedContent`, `durableVersion: UInt64`, `note: Note?`. durableVersion은 backend 생존 중 단조 증가 commit sequence이다. 저장된 sessionID/epoch/submittedRevision의 최근 ACK를 backend에서 캐시해 같은 요청 재제출을 idempotent 처리한다. 재시작에는 UI 세션도 재생성되므로 DB schema 변경이 필요 없다.
`BackendSnapshot: Sendable` = `publicationSequence: UInt64`, `notes: [Note]`, `deletedMarkers: [DeletedNoteMarker]`, `bridgeError: String?`, `isReady: Bool`. 새 sequence만 facade에 적용한다. sequence와 durableVersion은 같은 backend counter를 사용한다.
`persistDrafts`는 `{outcomes: [DraftSaveOutcome], snapshot: BackendSnapshot}`를 하나의 결과로 반환한다. MainActor는 중간 await 없이 모든 own ACK를 먼저 적용하고 그 다음 snapshot을 적용한다. dirty 세션의 snapshot 본문이 갱신된 baseContent와 exact UTF-8로 같으면 저장 자신의 publication이므로 conflict를 추가하지 않는다. 본문이 base와 다르거나 row가 없을 때만 foreign 변경/삭제로 표시한다. metadata만 변경된 snapshot도 본문 충돌을 만들지 않는다.

### 4.2 worker 저장

- 한 queue block에서 요청 배열을 sessionID UUID 문자열 순으로 처리한다. 각 노트는 독립 checked transaction을 사용해 한 노트의 실패가 다른 노트 저장을 막지 않는다.
- existing: worker의 최신 SQL 본문과 expectedContent를 exact UTF-8 비교한다. 변경/삭제면 conflict, UPDATE하지 않는다. 동일 내용 요청은 현재 row를 ACK하고 본문 SQL/pending을 추가하지 않는다.
- 변경 시 notes 본문·updatedAt·counts + `mac_pending_sync_edits` 최신 본문/revision을 동일 BEGIN IMMEDIATE/COMMIT에 쓴다. COMMIT 성공 뒤만 ACK한다. rollback면 dirty 유지. pending을 디스크에 남긴 상태면 CRDT 실패와 관계없이 로컬 저장 성공이다.
- provisional: MainActor에서 UUID를 한 번 할당한다. 첫 저장에서 notes INSERT + pending INSERT를 원자적으로 수행한다. 이미 그 ID가 있을 때 exact content 일치면 idempotent ACK, 다르면 conflict. 빈 QuickInput provisional은 INSERT하지 않고 로컬 완료 ACK한다.
- `drain`은 pending fetch→현재 SQL 일치 검증→기존 minimal splice/seed→pending 조건부 삭제 전체를 **하나의 queue block**으로 처리한다. network await를 끼우지 않는다. 삭제 조건에 id/revision/content exact UTF-8 검증을 유지해 새 pending을 지우지 않는다. Core 실패는 pending과 오류를 보존한다.
- 기존 삭제의 notes 제거+deleted marker+pending 제거 checked transaction을 보존한다. core tombstone 실패는 marker를 통한 recovery 대상으로 남긴다. 새 content UPDATE가 tombstone을 자동 부활시키지 않는다.

### 4.3 ACK와 충돌

ACK의 sessionID/epoch가 현재 세션과 같고 durableVersion이 기존보다 클 때만 자신의 저장 기준을 변경한다. rev3=B 저장 중 rev4=C 입력 → B ACK는 baseContent=B/persistedRevision=3을 설정하되 draft=C/revision=4를 유지한다. 동일 세션의 다음 제출은 B를 CAS 기준으로 쓴다. 세션당 한 저장만 진행하며 in-flight 중 tick은 coalesce한다.

provisional 첫 `.saved` ACK의 note가 존재하면 kind를 existing으로 바꾸고 base를 savedContent로 설정한다. 저장 중 더 최신 입력이 있어도 이 전환은 수행한다. 빈 미저장 provisional의 note=nil ACK는 kind를 provisional로 유지한다. QuickInput 생성 노트 삭제 ACK 뒤에는 기존 세션을 unregister하고 새 noteID UUID의 provisional 세션을 만든다. 삭제된 ID나 epoch를 재사용하지 않는다.

다른 세션 저장·원격 snapshot은 clean 세션만 본문/base를 갱신한다. dirty 세션은 본문과 기존 CAS 기준을 유지하고 conflict를 표시한다. 같은 noteID 두 창 A→B/A→C에서는 첫 commit만 원본에 저장하고 둘째는 충돌로 돌려준다. 원격 tombstone도 dirty 초안을 지우지 않는다.
기존 “새 노트로 보존 후 최신 내용 불러오기”를 async worker 작업으로 유지한다. 보존 COMMIT 확인 후에만 세션을 최신 원본(삭제됐으면 보존 노트)으로 바꾼다. 실패 시 기존 초안을 유지한다. 문자열 오류 검색 대신 typed conflict를 사용한다.

## 5. 10초 clock·CloudKit·lifecycle 순서

clock은 준비 완료 시 단조 시각 `nextTick = now + 10`으로 시작한다. firing 후 `nextTick += 10`, 이미 지난 deadline은 건너뛰어 다음 미래 deadline으로 이동한다. backlog tick 수만큼 연속 실행하지 않는다. 입력·오류·push는 clock을 리셋하지 않는다.

로컬 batch는 `idle | persisting | draining` 한 개만 진행한다. 진행 중 tick은 `pendingTick: Bool` 한 개로 합치며 완료 후 최신 dirty 요청으로 한 번만 재개한다. Cloud network await는 이 로컬 batch gate 밖에 있으므로 다음 10초 저장을 막지 않는다. lifecycle flush는 해당 세션의 진행 중 저장 ACK를 먼저 await하고, 갱신된 base로 최신 revision을 제출한다. 같은 세션의 이전 요청과 새 요청을 병렬로 제출하지 않는다. 오류 후 자동 재개는 다음 미래 tick이며 즉시 실패 루프를 돌리지 않는다.

일반 tick:

1. MainActor registry에서 dirty이며 저장 진행 중이 아닌 세션 요청을 캡처한다.
2. `await worker.persistDrafts(requests)` → ACK 적용 → 각 성공한 row snapshot 적용. 입력은 계속 가능하다.
3. 로컬 오류가 있어도 다른 성공한 노트는 `await worker.drain()` 대상이다. drain 실패면 오류/재시도 상태를 유지하고 해당 sync는 중단한다.
4. CloudSyncController에 reconcile trigger를 전달한다. iCloud 꺼짐이면 종료한다. in-flight Cloud run이면 `pendingSync=true`만 설정한다. 겹친 run을 추가 생성하지 않는다.
5. worker `prepareSync(scope)`에서 기존 prepare/mirror/seed/capture/accountEpoch를 수행한다. 내부 `SyncLease`에 scope/epoch/시작 local documents와 coordinator를 보관한다. MainActor에 repository를 반환하지 않는다.
6. worker의 async `synchronize(lease)`가 기존 coordinator actor를 await한다. queue closure에서 await/network를 실행하지 않는다. actor의 기존 Core 접근은 repository lock으로 보호되며 모두 MainActor 밖에서 실행된다.
7. 완료 뒤 worker queue에서 pending drain→기존 `applySyncProjection`/snapshot publish. 실행 중 들어온 최신 SQL와 captureLocalSyncDocuments guard를 그대로 유지한다. 계정 epoch가 달라졌으면 결과를 해당 UI/현 계정 projection에 적용하지 않는다. partial failed IDs·outbox/recovery 오류를 clear하지 않는다.

CloudSyncController의 `runSyncLoop`, coordinator factory, 오류/report publication을 이 순서로 변경한다. 5/30/15초 scheduler/timer와 store 변경 notification 기반 per-key 예약은 제거한다. Cloud 전용 network 재시도·scope/epoch·subscription·quarantine 계약은 변경하지 않는다. push/manual/enable/activation은 `saveAndReconcileNow()`로 동일 파이프라인을 요청한다. manual은 10초 예외다. background local save 완료 notification은 다음 Cloud run을 무한히 유발하지 않는다.

종료·창 전환:

- `MainEditorFlushHandler.register`는 `@MainActor () async throws -> Void`, `flush()`도 async throws로 변경한다. QuickInput `flushForLifecycle`도 async throws로 로컬 ACK만 기다린다.
- 전환/닫기 intent 동안 해당 세션 입력을 잠시 비활성화한다. capture revision보다 새 입력이 생기면 최신 revision까지 다시 저장한 뒤 전환한다. intent token이 최신일 때만 선택/숨김/삭제 후속 동작을 수행한다.
- `MainWindowController.windowShouldClose`는 최초 false 반환, MainActor Task에서 flush 후 bypass flag를 설정해 `performClose`한다. 실패면 창/초안 유지. 중복 close는 한 intent로 합친다. toggle-hide도 Task에서 flush 후 orderOut한다.
- `AppDelegate.applicationShouldTerminate`는 중복 종료 요청 guard 후 `.terminateLater` 반환. 모든 편집 세션 로컬 저장 성공이면 `NSApp.reply(toApplicationShouldTerminate: true)`, 실패/충돌이면 false와 오류 창 표시. reply는 정확히 한 번. 종료 pending 동안 편집·새 창 생성은 막되 UI event loop를 막지 않는다. CRDT/network 완료를 기다리지 않는다.
- 비활성화는 async 로컬 flush를 시작한다. 앱이 즉시 suspended되어 완료되지 않을 수 있다는 플랫폼 경계는 정상 종료 보장과 구분한다.
- startup은 async worker init→기존 pending drain/recovery→snapshot이다. 복구 실패면 SQL의 보존 본문을 표시하고 오류/다음 tick retry를 유지한다. 복구 완료 전 remote projection을 적용하지 않는다. isReady 전 auto-create/select/delete/sync를 막는다.

## 6. 순서가 정해진 구현 단계

### A. backend/worker 분리

읽기: NoteStore 전체, repository의 locking/transaction, CloudKitSyncTransport coordinator.
변경: §3 새 backend/worker, Models/CloudNoteSyncModels Sendable, NoteStore facade. schema/복구 알고리즘·Core 소스는 유지. `baselineRecorderForTesting` 등 test injection은 backend queue에서 실행하는 Sendable 테스트 seam으로 이동한다.
완료: MainActor facade에 SQLite import/connection/SQL/Automerge 호출 없음; startup/모든 mutation async. 설정 inventory snapshot은 캐시를 사용한다. 기존 SettingsModalView API는 메모리 snapshot 조회로 유지한다.

### B. 세션·공통 clock

읽기: MacEditBatchScheduler 및 테스트, Views/QuickInput의 draft observer/retry.
변경: §4 계약, MacDraftAutosaveController; 기존 MacEditBatchScheduler.swift 제거 및 그 테스트를 새 10초 scheduler 테스트로 대체. 입력의 0.25/0.5/1/2초 저장 retry도 제거; 실패 재시도는 다음 공통 tick 또는 명시 lifecycle 요청만 수행한다. controller가 가상 monotonic clock과 worker protocol을 주입받게 한다.
완료: t=9.999 저장 0회, t=10 저장 1회, 연속 입력 t=20 저장 2회; in-flight 시 중복 제출 없음. 최신 ACK rebasing·다른 세션 conflict 테스트 통과.

### C. editor/lifecycle 연결

읽기/변경: Views.swift의 selectNote/selectNoteFromList/createBlankNote/deleteSelectedNote/deleteListSelection/deleteNoteAndSelectReplacement/preserveDraftAfterConflict/saveDraftNow/flushDraftForLifecycle 및 점수·draft 갱신 observer, QuickInputController의 saveDraft/prepareToEdit/saveNowAndHide/flushForLifecycle/presentSaveFailure/empty-action/position/score, MainEditorFlushHandler, MainWindowController, AppDelegate.
메인 명시 새 노트는 async `createBlankNote`로 빈 row를 한 번 생성한 뒤 세션을 연다. QuickInput 새 초안은 provisional이며 첫 문자에 INSERT하지 않는다. 이미 저장된 QuickInput 생성 노트를 비우면 기존 retainEmptyActionNote 정책대로 다음 tick/lifecycle에서 worker 삭제한다. 원래 빈 노트·명시 empty-action은 보존한다. 점수·명시 삭제·position 저장은 입력 본문 주기와 별개 사용자 action이며 worker async로 처리한다. 점수/삭제 action은 먼저 해당 dirty 초안 로컬 저장 성공을 확인한다.
Combine `draft.$content`는 전달받은 새 값을 등록한다(@Published willSet에서 이전 property 재조회 금지). store.notes publication으로 dirty draft를 교체하지 않는다. 다중 선택/메뉴/Delete 범위는 기존 selection 테스트 의미 유지.
완료: 저장 실패 시 전환/닫기/점수/삭제 중단; 임시 fixture로 새 노트·빈 초안·두 창·종료 경로 검증. 다른 UI 디자인/Markdown 편집 기능을 수정하지 않는다.

### D. Cloud 연결

읽기/변경: CloudSyncController.swift 및 CloudSyncControllerTests, NoteStoreCloudSyncTests, CloudKitSyncTransport의 기존 report/epoch 계약.
변경: §5 worker lease와 공통 clock 호출. Core coordinator factory는 worker 내부 또는 Sendable lease 내부에 둔다. CloudSyncController가 NoteStore의 repository에 접근하지 않는다. tests의 fake client/coordinator seams 유지.
완료: network 중 저장/다른 창 편집 가능, 원격 적용 후 dirty draft 보존, 계정 전환/부분 실패/retry/enable Combine 경로 통과.

### E. 회귀·성능·안정 앱 인계

기존 NoteStoreTests, NoteStorePendingSyncTests, QuickInputControllerTests, CloudSyncControllerTests, NoteStoreCloudSyncTests, MainWindowControllerTests 등 synchronous mutation 호출을 async/await와 준비 완료 대기로 변경한다. `rg 'NoteStore\(|store\.' macos/Tests`로 빠진 호출 확인. 단순히 assertion을 제거하지 않는다.
추가 `MacDraftAutosaveControllerTests.swift`, `MacNotePersistenceWorkerTests.swift`, `MacDraftLifecycleTests.swift`에서 다음 입력/기대값을 검증한다.

| 입력 | 기대값 |
|---|---|
| 10초 이전 100회 입력 | SQL/CRDT/Cloud 저장 호출 0회, 최신 draft 유지 |
| tick 중 rev3 제출 뒤 rev4 입력 | ACK 후 draft rev4, base rev3; 다음 tick CAS 성공 |
| 두 세션 같은 원본을 다르게 편집 | 첫 저장 성공, 둘째 typed conflict; 양쪽 초안 보존 |
| worker SQL commit 실패 | notes/pending 원자 rollback, dirty/창 유지 |
| SQL 성공 후 drain 실패/재시작 | pending 복구로 저장 본문 복원, tombstone 부활 없음 |
| 원격 변경/삭제 중 dirty | 초안 유지, 원본 자동 덮어쓰기 없음, 보존 action 가능 |
| network await 중 10초 tick | 로컬 저장 진행, Cloud 중복 run 없음, 최신 projection guard 유지 |
| close/quit 중복/실패 | asynchronous local ACK gate; reply 1회; 실패 시 종료 취소 |
| provisional 저장·빈 내용·retry | UUID 한 개, 첫 tick insert, 빈 미저장 초안 row 없음 |

MacEditPerformanceFixtureTests를 async worker 실제 파이프라인 측정으로 바꾼다. MainActor에서 Core 직접 fixture 생성은 금지하고 test-only worker hook에서 500노트/10KB·100KB/500자·1,000회 이력을 생성한다. 공개 production API에 repository test getter를 추가하지 않는다.

**성능 gate:** 40회 입력 callback p95 ≤16ms, 실제 timer firing+worker drain 동안 10ms main-queue heartbeat 지연 max ≤100ms(30 batches), 메인 thread SQL/Automerge/lock-wait 0회. heartbeat는 worker 시작 전에 등록하고 worker 실행 전체를 포함하며 fake sleep만으로 통과하지 않는다. 원래 100ms 제한의 목적인 UI 정지를 그대로 검증한다. off-main drain 자체가 132ms를 넘는 것은 별도 수치로 보고하며 main 지연 통과와 섞지 않는다. 기존 실패 assertion을 삭제하기만 해서 통과시킬 수 없다. p95·max·측정기기·profiler 유무를 기록한다.

## 7. 실행할 검증 명령과 인계 기준

아래는 **후속 구현 시 실행**한다. 이 설계 작성에서는 실행하지 않았다.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter MacDraftAutosaveControllerTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter MacNotePersistenceWorkerTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter MacDraftLifecycleTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter MacEditPerformanceFixtureTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path packages/ShuffleNoteSyncCore
```

기대 결과: 새 단위 gate·전체 suite 0 failure; 현재 명시된 skip은 이유를 기록. Core 기존 72회귀 의미 유지(추가 테스트 수는 실행 출력으로 보고). queue assertion/off-main stack 검증과 fixture main heartbeat를 함께 남긴다. `rg`로 production의 SQLite/Automerge/repository 호출 위치를 다시 확인하고 Time Profiler에서 실제 메인 thread stack을 확인한다.

기능·성능 gate 통과 후에만 안정 Release를 별도 evidence 경로에 개발 서명한다.

```sh
SHUFFLENOTE_APP_DIR="$PWD/.omo/evidence/macos-ten-second-save-sync/ShuffleNote.app" SHUFFLENOTE_SIGNING_MODE=development DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash macos/scripts/build-app.sh
codesign --verify --deep --strict .omo/evidence/macos-ten-second-save-sync/ShuffleNote.app
```

서명/빌드는 실제 편집 확인 증거와 구분한다. fixture/harness는 test target에만 존재해야 한다. 성능 실패면 기존 `/Applications/ShuffleNote.app`과 실행 앱을 그대로 유지한다.
통과 시 기존 앱 bundle을 별도 backup 경로에 복사하고, 실행 중인 ShuffleNote를 정상 종료(새 lifecycle ACK 확인), 안정 bundle만 `/Applications/ShuffleNote.app`에 교체·재실행한다. 문서/SQLite/preferences/iCloud를 복사·삭제·초기화하지 않는다. 설치 경로와 실행 프로세스 executable 경로/hash를 기록한다.

실제 UI QA는 임시 QA 노트만 사용: 메인/QuickInput 지속 타이핑 25초, 10/20초 저장 중 caret/입력 유지; 10초 이전 다른 노트 전환·창 닫기·정상 종료 후 재열기 본문 유지; 오프라인 25초 후 재시작 local 보존; 같은 QA 노트를 두 창에서 수정하면 충돌 초안 보존. 실제 계정·다른 기기 전달을 확인했을 때만 Cloud 전달 완료로 보고한다. iPhone 설치는 이 계획 범위 밖이다. 기존 사용자 노트의 destructive QA는 금지한다.

## 8. 롤백·최종 보고

구현 commit과 계획 commit을 분리한다. rollback은 구현 commit revert와 backup 안정 bundle 복원이다. 메모리 dirty가 있으면 새 앱의 정상 종료/local ACK를 먼저 확인한다. pending 테이블은 삭제하지 않는다. 구버전 앱이 새 pending/삭제 marker를 잘못 projection으로 덮을 수 있으므로 데이터 schema를 다운그레이드하거나 live DB를 과거 복사본으로 교체하지 않는다. 실패 복구는 임시 DB copy에서 검증 후 별도 작업으로 한다.

최종 보고에는 (1) commit/파일, (2) 10초·lifecycle 실제 동작, (3) 테스트 명령·pass/fail/skip, (4) 입력·main heartbeat·worker drain 각각 p95/max, (5) main stack 증거, (6) build/codesign, (7) 설치/실행 경로·hash, (8) 실제 UI/Cloud 전달 확인 여부, (9) 미검증·blocker를 구분한다. plan-only, test-only, build-only를 구현·인계 완료로 표현하지 않는다.
