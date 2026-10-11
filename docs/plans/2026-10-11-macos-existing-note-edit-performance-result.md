# macOS 기존 노트 편집 성능 개선 결과

실행일: 2026-10-12 (KST)

## 구현 결과

- 기존 노트 본문은 `notes`와 `mac_pending_sync_edits`에 같은 checked SQLite transaction으로 즉시 저장한다. 단건 조회/메모리 projection 교체를 사용해 입력마다 전체 notes 목록이나 SyncCore 문서를 읽지 않는다.
- CRDT 반영은 편집 후 750ms idle 또는 최초 변경 기준 최대 3초에 drain한다. 재시도 backoff와 시작 시 recovery drain을 연결했으며, SyncCore 실패/프로세스 재시작에서는 pending 본문을 남겨 재시도한다.
- macOS 편집 경로는 SyncCore 최소 scalar splice를 사용한다. 기존 동일 본문은 Automerge bytes를 검증한 후 no-op 처리된다.
- Cloud 동기화는 5초 idle/30초 최대 지연 및 기존 주기 trigger를 유지하고, coordinator 진입 전/후 drain과 부분 실패 dirty 상태를 보존한다.
- 메인 편집기와 QuickInput은 정확 UTF-8 비교/CAS를 사용한다. 저장 실패 시 후속 전환·점수·삭제를 중단하고, stale/삭제된 원본의 dirty 초안은 보존 선택을 노출한다. 깨끗한 QuickInput draft만 외부 store 변경을 따라간다.
- 로컬 삭제는 notes row, 삭제 marker, pending row를 checked transaction으로 기록한 뒤 CRDT tombstone을 쓴다. SQL transaction 실패는 삭제/메모리 제거를 취소하고, durable marker 후 tombstone 실패는 recovery 대상으로 남긴다.
- 앱 종료, 비활성화, 메인 창 숨김/닫기 경로에서 로컬 저장 flush를 연결했다.

## 검증

`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path packages/ShuffleNoteSyncCore` — SyncCore worker 보고 기준 72/72 통과.

macOS targeted tests:

- `NoteStorePendingSyncTests`: 7/7 통과. Immediate SQLite+pending 원자성, 재시작 drain, SyncCore commit 뒤 pending delete 실패 재시도, stale CAS, 원격 삭제, SQL 삭제 실패 후 본문/문서 보존을 임시 SQLite fixture로 확인.
- `QuickInputControllerTests`: 8/8 통과. 다른 편집창 변경 시 clean draft 갱신 및 저장 실패를 겪은 dirty draft 보존을 확인.
- `CloudSyncControllerTests`: 9/9 통과. idle/max-delay, 오류/부분 실패, sync 대기 중 편집 및 기존 trigger 동작을 가상 시간 fixture로 확인. 초기 작성본에서는 timeout/컴파일 실패가 있었고 worker 수정 후 9/9 통과했다.
- `MacEditPerformanceFixtureTests`: 500개 임시 노트, 10KB/100KB 본문, 500자·1,000회 Automerge history. 측정 테스트는 drain max 100ms 기준을 넘어서 의도적으로 실패한다.

최종 macOS 전체 suite는 128 tests, 1 skipped, 1 failure였다. 유일한 실패는 `MacEditPerformanceFixtureTests`의 100ms drain 상한이며, 입력과 다른 기능 회귀는 통과했다. 직전 `--skip MacEditPerformanceFixtureTests` 실행은 127 tests, 1 skipped, 0 failures였다. scheduler fixture는 연속 편집처럼 750ms 이하 간격으로 `markDirty`를 반복하도록 바로잡았고 해당 클래스는 4/4 통과했다.

### 임시 fixture 성능

입력 update 측정은 500개 note fixture에서 40회 반복했다. 최종 full suite의 계측 fixture는 profiler 없이 실행했다. 구현 이전 앱의 입력 경로 timing을 보존하지 않아 입력 경로의 실제 before/after 비교값은 없다.

| 작업 | p95 | 최대 | 판정 |
|---|---:|---:|---|
| `updateNote`, 10KB | 0.960ms | 0.984ms | 16ms p95 입력 목표 통과 |
| `updateNote`, 100KB | 8.665ms | 10.990ms | 16ms p95 입력 목표 통과 |
| CRDT drain, 500자·1,000회 history | 131.751ms | 132.412ms | 100ms 상한 실패 |

최종 무계측 run의 보조 비교에서는 1,000회 history를 만든 임시 문서에서 기존 full-replace API를 30회 순차 측정한 뒤 같은 문서에 pending drain 30회를 측정했다. baseline 호출이 문서 history를 추가로 늘렸으므로 두 수치는 동일한 history snapshot의 엄밀한 A/B 비교가 아니라 보조 관찰값이다.

| 작업 | p95 | 최대 |
|---|---:|---:|
| SyncCore full replace | 135.038ms | 138.736ms |
| macOS pending drain + minimal splice | 131.751ms | 132.412ms |

프로파일 요약은 `.omo/evidence/macos-edit-performance-2026-10-12/fixture-profile-summary.txt`에 기록됐다. 기록 구간 28.811초에서 drain stack 4,280ms 중 Automerge load가 4,134ms(96.6%), minimal splice 40ms(0.9%), save 61ms(1.4%), SQLite 11ms였다. 따라서 측정된 주 병목은 긴 Automerge history decode이며 scalar splice만으로는 100ms 기준을 충족하지 못했다. profiler recording과 동시에 실행한 별도 비교 run에서는 full replace p95 146.491ms, 그 뒤에 같은 문서로 측정한 pending drain p95 143.578ms였다. baseline 처리 자체가 문서 history를 추가로 변경했기 때문에 이 비교는 동일한 snapshot의 엄밀한 before/after 결과가 아니며, profiler 간섭도 포함한다.

추가 성능 목표인 3초 최대 drain 간격에서 main actor가 100ms 넘게 멈추지 않는 조건은 통과하지 못했다. 다음 변경 전용 설계에서는 serial background worker 또는 async drain으로 Automerge history load를 main actor 밖으로 옮기는 방안을 검토해야 한다. 이 결과로 성능 개선 완료 또는 설치 준비 완료를 선언하지 않는다.

## 빌드·설치·실행 경계

- 개발 서명 안정 앱 빌드: `/Users/whitehander/Project/shufflenote/.omo/evidence/macos-edit-performance-2026-10-12/ShuffleNote.app` 생성 성공(상위 에이전트, exit 0, 15.27초). `codesign --deep --strict` 검증 성공. 실행파일 SHA-256은 `a3cef96491dce03aa260291d16a100455ef036f861082c97879a363487b1277e`.
- `/Applications/ShuffleNote.app` 교체/설치 및 재실행: 성능 기준 미통과로 보류. 설치 bundle과 현재 실행 앱의 executable SHA-256은 기존 값 `deca8c591d58dd6d30b6867683501edf06d47519f28e046709b0b761c009bb8e` 그대로다. 검증용 산출물만 별도 경로에 빌드했다.
- 모든 기능/성능 fixture는 temporary directory DB만 사용했다. 상위 에이전트가 live SQLite에 대해 건수/크기 read-only aggregate 조회를 1회 수행했다. 라이브 본문은 출력하거나 수정/초기화하지 않았고 iCloud 데이터에도 접근하지 않았다.
- 실제 macOS UI 입력 체감, 실제 CloudKit 계정 전달, iPhone 간 전달은 미검증이다. 테스트 suite는 실제 노트/계정에 접근하지 않았다.
- iOS 코드/앱, 배포, push는 수행하지 않았다. 최종 commit은 상위 에이전트가 소유한다.

## 남은 작업 및 롤백 메모

1. `MacEditBatchSchedulerTests.testContinuousEditsFlushAtMaximumBatchDelay`를 매 500ms 이하 편집으로 바꾸고 filtered 4/4 통과를 확인했다. `swift test --skip MacEditPerformanceFixtureTests`: 127 tests, 1 skipped, 0 failures. 최종 `swift test --package-path macos`: 128 tests, 1 skipped, 1 failure; 유일한 failure는 drain max 132.412ms > 100ms assertion이다.
2. 검증용 앱 build/signature/hash는 위에 기록했다. 이 빌드는 설치/실행하지 않았다.
3. main-actor CRDT history decode 비용을 다루는 별도 async/serial-worker 설계를 승인받기 전까지 현재 성능 기준 실패를 유지한다.
4. 롤백은 최종 코드 변경만 revert한다. 새 pending 테이블/행이 있는 DB를 과거 앱에서 열어 projection recovery로 덮어쓰지 않는다. 이 작업에서는 사용자 DB rollback이 필요하지 않았다.
