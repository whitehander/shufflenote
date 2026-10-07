# macOS 열람·재시작 시 수정일 갱신 오류 분석과 Luna 실행 계획

작성일: 2026-10-07 KST. 조사 기준: `ae41c2779d3cdb2c0250277be038cc62577c6992`.
현재 단계: 읽기 전용 조사 및 계획 문서 작성. 구현·테스트·빌드·재설치·실제 앱 재시작은 실행하지 않았다.
계획 승인 후 실행 모델: 명시적으로 사용 가능한 `gpt-6-luna` 서브에이전트. 상위 에이전트는 범위 관리와 증거 검토 담당. 모델이 사용 불가하면 대체 실행하지 않고 보고한다.

## 1. 목표와 경계

- 앱 시작, 자동 선택, 포커스, 커서 이동, 본문 열람, 같은 본문 재저장으로 기존 `notes.updatedAt`과 최신순 순서가 바뀌지 않는다.
- 시작 시 이미 저장된 최신 본문이 오래된 로컬 SyncCore 본문으로 잠시 되돌아가지 않는다.
- 계정에서 받아 실제로 적용한 본문이 다음 재시작 때도 유지된다.
- 실제 입력·삭제·undo/redo·오프라인 편집과 기존 tombstone 우선 정책은 보존한다.
- iOS, CloudKit 스키마, 배포 환경, 로그인, 서버, 정렬 방식, 좋아요 수정일 정책은 변경하지 않는다. 새 의존성은 추가하지 않는다.
- 사용자 DB를 직접 수정하거나 초기화하지 않는다. 이미 잘못 갱신된 수정일을 추정해 과거 시각으로 되돌리지 않는다. 정확한 원래 수정일은 현재 자료로 확정할 수 없다.

## 2. 현재 설치 상태와 실제 데이터 증거

읽기 전용 UI, `lsof`, Info.plist, 실행 파일 SHA-256, SQLite `mode=ro` 조회로 확인했다.

| 항목 | 확인 결과 |
|---|---|
| 설치본 | `/Applications/ShuffleNote.app`, 1.2.0 (9) |
| 실제 실행 경로 | `/Users/whitehander/Project/shufflenote/macos/build/ShuffleNote.app/Contents/MacOS/ShuffleNote` |
| 실행 파일 동일성 | 두 경로 모두 SHA-256 `48563bc8011f0de50b4351749ed96572529a3402a6f6a9a0b391eb4f16632a58` |
| 서명 환경 | Development CloudKit, sandbox 사용. 환경을 Production으로 바꾸지 않는다. |
| 실제 DB | `/Users/whitehander/Library/Containers/com.whitehander.shufflenote/Data/Library/Application Support/ShuffleNoteMac/shufflenote.db` 및 WAL/SHM |
| 화면 | 최신순, 노트 46개, 첫 노트와 열린 노트가 모두 `배기진 67블루…` |
| 해당 ID | `tvMi2HyMAgXvcTztt2mCu` |
| 화면/notes 수정일 | `1791373896590` ms = 2026-10-07 20:51:36.590 KST |
| notes 본문 / 계정 SyncCore 본문 | 각각 73자, 서로 일치 |
| local SyncCore 본문 | 9자, notes/계정 본문과 불일치 |
| local 문서 상태 | localGeneration 1, sentGeneration 0; `seedSourceHash == SHA256("live:" + local.text)` |
| 계정 문서 상태 | localGeneration 11, sentGeneration 1; 최신 edit journal은 2026-09-30 20:36:10 KST의 remoteApply, 73자 |
| seed 상태 | 9자 로컬 본문의 hash는 계정 scope에 이미 admitted. 최신 73자 계정 본문은 local scope에서 과거 seed-conflict recovery에 남아 있음. |
| 범위 | live local SyncCore와 notes 본문 불일치 1개. 해당 노트가 유일함. |

전체 본문이나 계정 식별자를 문서/로그에 더 복사하지 않는다. 설치 실행 파일과 현재 HEAD의 소스 대응은 빌드 provenance가 없어 완전히 증명하지 못했다. 설치본 상태와 현재 소스의 경로를 함께 분석했다.

## 3. 원인과 확정 수준

### 주원인: 서로 다른 projection을 복구하면서 적용 시각을 수정일로 기록

`NoteStore.init` → `recoverLocalSyncProjection` → local scope의 9자 문서를 `upsertProjectedNote` → notes 본문이 다르므로 `updatedAt = currentTimestamp()`.

이후 `CloudSyncController.runSyncLoop` → `prepareForSync` → `mergeLocalSyncScope`는 이미 admitted된 9자 seed를 계정에 다시 제출하지만 계정의 73자 문서는 유지한다. `prepareForSync`의 stored.text 비교가 계정의 73자를 notes에 다시 적용하면서 또 `updatedAt = currentTimestamp()`.

`applySyncProjection`은 계정 문서를 local scope에 `admitMigrationSeed`로 넣으려 한다. 최초 seed admission은 기존 다른 본문을 일반 갱신처럼 덮어쓰지 않는다. local에는 9자 seed가 남고, 다음 시작에서 같은 복구가 반복될 수 있다. 계정→local의 정상 본문 반영과 동기화 baseline 기록이 macOS 어댑터에 빠져 있다.

`upsertProjectedNote`에는 동일 본문 SQL 방어가 이미 있다. 하지만 73→9→73처럼 중간에 본문이 달라지면 이 방어를 통과한다. 최신순은 `updatedAt` 내림차순이므로 이 문서가 맨 위에 남는다.

위 경로와 데이터 불일치는 확인됐다. 사용자의 실제 앱을 종료·재실행하여 전후 값을 관찰하지 않았으므로, 이번 실행에서 각 함수가 호출된 순서 자체는 아직 실측하지 않았다. 승인을 받은 구현 단계에서 복제 DB 회귀 테스트로 먼저 재현한다.

### 보조 결함: 동일 본문 저장의 마지막 방어가 없음

`NoteStore.updateNote`는 기존 본문 비교 없이 SyncCore commit, notes UPDATE, 현재 수정일, reload, local-change 알림을 수행한다. 같은 본문 저장이 들어오면 불필요한 generation/outbox/journal이 생길 수 있다.

다만 해당 노트의 최근 journal에는 오늘의 localWrite가 없으므로, 이 결함을 이번 현상의 직접 원인으로 단정하지 않는다.

### 자동 포커스 경로

`Views.swift`의 초기 선택은 savedDraftContent와 draftContent를 본문으로 설정한다. autosave와 saveDraftNow는 본문 비교를 수행한다. `CurrentLineTextEditor.focus`는 first responder/커서만 바꾸고, 선택 변경 delegate는 화면만 다시 그린다. 자동 포커스가 직접 저장하는 코드는 발견하지 못했다. 이를 이유로 포커스 기능을 제거하지 않는다.

## 4. 수정 파일과 계약

읽을 파일:

- `macos/Sources/ShuffleNoteMac/NoteStore.swift`: init, updateNote, recoverLocalSyncProjection, prepareForSync, applySyncProjection, mergeLocalSyncScope, upsertProjectedNote.
- `macos/Sources/ShuffleNoteMac/CloudSyncController.swift`: runSyncLoop.
- `macos/Sources/ShuffleNoteMac/Views.swift`: selectInitialNote, scheduleAutosave, saveDraftNow. 이번에는 읽기와 QA 대상만으로 두고 수정하지 않는다.
- `packages/ShuffleNoteSyncCore/Sources/ShuffleNoteSyncCore/ShuffleNoteSyncRepository.swift`: admitSeed, editDocument, recordSyncedBaseline, resolveSeedConflicts, pendingOutbox. 공용 코드는 수정하지 않는다.
- `modules/shufflenote-cloud-kit/ios/ShuffleNoteSyncCoreBridge.swift`: mirrorAccountProjectionToLocalScope. 이미 있는 세대 비교와 baseline 정책을 참고하되 iOS를 수정하지 않는다.

수정할 파일:

1. `macos/Sources/ShuffleNoteMac/NoteStore.swift`
2. `macos/Sources/ShuffleNoteMac/CloudSyncController.swift`
3. `macos/Tests/ShuffleNoteMacTests/NoteStoreTests.swift`
4. `macos/Tests/ShuffleNoteMacTests/NoteStoreCloudSyncTests.swift`
5. `macos/Tests/ShuffleNoteMacTests/CloudSyncControllerTests.swift`

필드 정의:

- live 본문 hash: `ShuffleNoteSyncSeedHash.sha256("live:\(document.text)")`.
- tombstone hash: `ShuffleNoteSyncSeedHash.sha256("deleted:\(document.id)")`.
- 로컬 clean: live이며 seedSourceHash가 live hash와 일치한다. sentGeneration만으로 clean을 판단하지 않는다. local scope outbox는 계정 outbox와 역할이 다르다.
- 로컬 dirty: baseline 없음 또는 baseline hash와 현재 본문 hash 불일치. 실제 로컬 편집을 보호한다.
- 동기화 중 편집 없음: snapshot의 localGeneration, text, isTombstone이 현재 값과 모두 같다.
- 문자열 비교는 Swift String의 기존 비교 의미를 따른다. trim/줄바꿈 제거/임의 정규화는 하지 않는다. 문자열의 정규화 동등성과 SQLite 바이트 비교가 다를 수 있으므로 한글 조합형 테스트를 포함한다.

## 5. 순서가 정해진 구현 단계

### A. 복제 DB에서 재현과 기준값 확보

사용자 DB는 SQLite backup API로 별도 evidence 디렉터리에 일관된 복제본을 만든다. WAL이 살아 있는 파일을 DB 파일만 단독 복사하지 않는다. 복제본은 git에 넣지 않는다. 사용자 본문을 출력하지 않고 ID/hash/길이/시간/세대/행 수만 기록한다.

새 임시 DB fixture를 만들어 9자 local clean seed → 계정으로 seed admission → 계정의 다른 73자 remote 본문 → notes에는 계정 본문 저장 → NoteStore 재초기화 상황을 재현한다. 기존 구현에서 notes가 오래된 local 본문으로 되돌고, prepareForSync 후 다시 계정 본문이 되며 수정일이 변하는 것을 테스트로 확인한다. 실제 사용자 DB를 실행 코드에 연결하지 않는다.

완료 조건: 실패하는 회귀 테스트가 정확히 본문 rollback과 수정일 변화를 포착한다. UI 포커스에 의존하지 않는다.

### B. 시작 복구에서 stale clean local로 기존 projection을 되돌리지 않기

`recoverLocalSyncProjection`에서 시작 시 `fetchNotes()`를 사용해 기존 notes를 ID별 snapshot으로 확보한다. init 시 `notes` 배열은 아직 reload되지 않았으므로 `notes`를 기존 DB 조회 대신 사용하지 않는다. 기존 notes→누락 local 문서 seed 생성 루프도 이 snapshot을 사용한다.

live local 문서별 정책:

| 기존 notes | local 상태 | 동작 |
|---|---|---|
| 없음 | live | 기존 복구대로 local을 notes에 삽입 |
| 동일 본문 | live | notes 저장 생략, 메타데이터 유지 |
| 다른 본문 | clean baseline | 기존 notes 본문·수정일 유지; local은 변경하지 않고 계정 scope 확인까지 보류 |
| 다른 본문 | dirty baseline | 기존 crash recovery 정책대로 local을 notes에 반영; 임의 계정 본문으로 덮지 않음 |

tombstone과 deleted_notes 처리 순서는 유지한다. 이 단계에서 계정 scope를 DB에서 임의 선택하지 않는다. 계정 식별 전에는 잘못된 계정 데이터를 로컬에 덮어쓰지 않는다. 현 사례는 clean 분기이므로 startup에서 73자/기존 수정일이 유지된다. dirty local의 기존 crash recovery 테스트는 그대로 통과해야 한다.

### C. 확인된 계정 본문을 local 복구 저장소에 반영

NoteStore에 아래 내부 API를 추가한다.

`captureLocalSyncDocuments() throws -> [String: ShuffleNoteSyncStoredDocument]`: local projectedDocuments를 ID별로 반환.

`mirrorAccountProjectionToLocalScope(scope: ShuffleNoteSyncScope, localDocumentsAtSyncStart: [String: ShuffleNoteSyncStoredDocument]) throws -> Set<String>`: 계정 projectedDocuments를 읽어 local에 반영하고, 이번 pass에서 계정 projection을 UI에 적용해도 되는 ID 집합을 반환한다.

처리 순서와 분기:

1. 계정 문서가 새 문서이고 snapshot/current local이 모두 없으면 기존 admission으로 local 생성. 이 단계에서 notes 수정일을 직접 변경하지 않는다.
2. snapshot이 없는데 current local이 있으면 동기화 중 생성된 문서로 취급하여 skip; 허용 ID에 포함하지 않는다.
3. snapshot/current의 generation·text·tombstone이 다르면 동기화 중 편집된 것이므로 skip. notes와 local 모두 보존한다.
4. live 계정/live local이 같은 본문이면 recordSyncedBaseline 후 허용 ID에 포함한다. editDocument는 호출하지 않는다.
5. 서로 다른 본문에서 local이 dirty이면 skip. 기존 seed conflict/recovery 경로를 유지하고 허용 ID에서 제외한다. 충돌을 자동으로 해결하지 않는다.
6. 서로 다른 본문에서 local이 clean이면 계정 본문으로 local editDocument를 한 번 호출하고 recordSyncedBaseline을 호출한다. 이전 local 값은 기존 repository journal/recovery에 남는다. notes 본문이 계정과 이미 같으면 notes UPDATE/수정일 갱신을 하지 않는다.
7. 이 clean 분기에서 해당 local 문서의 seed conflict만 resolveSeedConflicts로 정리한다. recovery 행은 삭제하지 않는다. 다른 문서나 dirty local 충돌에는 적용하지 않는다.
8. 계정 tombstone은 동기화 중 로컬 편집 여부를 먼저 확인한 뒤 기존 tombstone 정책을 적용하고 deleted hash baseline을 기록한다. local tombstone에 live 계정 문서를 덮어쓰지 않는다.
9. local edit 성공 후 baseline 기록 실패 시 throw하고 해당 pass의 UI 적용을 중지한다. 다음 pass에는 dirty로 보호되어 데이터가 덮어써지지 않는다. 자동 재시도는 기존 controller 재조정 경로를 사용하고 DB 초기화를 하지 않는다.

`prepareForSync`의 맨 앞, activeSyncScope 설정 후 mergeLocalSyncScope 이전에 snapshot을 확보하고 mirror를 수행한다. 이는 현재 계정 저장소에 이미 있는 최신 본문과 clean local을 먼저 맞춰, 과거 seed가 계속 복구에 쓰이는 일을 막는다. dirty local은 기존 충돌 처리대로 남긴다. 해당 mirror에서 skip된 ID는 prepare의 account→notes upsert도 생략한다.

`CloudSyncController.runSyncLoop`에서는 prepareForSync 후, coordinator.synchronize 호출 전에 local snapshot을 캡처한다. await가 끝난 뒤 `applySyncProjection`에 이 snapshot을 넘긴다. `applySyncProjection`은 mirror를 먼저 수행하고 허용 ID만 기존 notes projection에 적용한다. 기존 account→local admitMigrationSeed 반복은 이 mirror로 대체한다. 테스트에서 직접 부르는 applySyncProjection도 snapshot을 명시하도록 호출부를 갱신한다.

현재 fixture의 예상 전이: local 9자/clean → notes 73자와 시각 보존 → 확인된 계정 73자를 local에 mirror → local baseline 73자로 기록 → 계정/로컬/notes 73자 일치 → 두 번째 재시작·sync에서 본문·날짜·generation 변화 없음.

prepare 이전 repair와 await 이후 mirror는 두 번의 다른 관찰 지점이다. 전자는 이미 DB에 있는 계정 본문으로 과거 데이터 불일치를 정리하고, 후자는 이번 다운로드를 반영한다. 둘 다 같은 함수를 사용하되 현재 본문이 계정과 같으면 editDocument를 호출하지 않는 분기가 필수다. 같은 계정 본문을 두 번 관찰한 pass에서는 local edit가 최대 1회여야 한다. await 중 실제 새 계정 본문이 내려온 경우만 두 번째 본문 변경을 허용한다. snapshot은 prepare의 repair가 끝난 뒤 다시 캡처해야 한다.

계정 outbox가 같은 본문으로 새로 증가하지 않아야 한다. local mirror에 필요한 1회의 journal/generation은 첫 repair에 한해 허용하고, 매 sync마다 증가하면 실패다. 계정 편집 API를 호출해 과거 local 본문을 계정에 재게시하는 방식은 사용하지 않는다.

### D. updateNote의 동일 본문 방어

`updateNote` 진입부에서 `fetchNotes()`로 해당 DB 행을 읽는다. ID가 없으면 반환하고 SyncCore 문서를 새로 만들지 않는다. 기존 content와 입력이 같으면 commitSyncDocument 전에 반환한다.

동일 본문 분기에는 SQL UPDATE, timestamp 생성, reload, local-change 알림, SyncCore generation/outbox/journal 변화가 없어야 한다. 다른 본문은 기존 즉시 로컬 저장과 SyncCore 오류 시 notes fallback을 유지한다.

이 단계로 주원인 수정이 대체되지 않는다. startup projection rollback은 C 단계까지 해결해야 한다.

## 6. 자동 검증 입력과 기대값

테스트는 모든 DB와 UserDefaults를 임시 경로/suite로 격리하고 실제 CloudKit 호출을 하지 않는다. 시간 비교에는 테스트용 SQLite로 notes.updatedAt을 고정 과거 값으로 설정한다. 잠깐 sleep 후 값이 증가하는지만 확인하는 불안정한 테스트를 피한다.

`NoteStoreTests`:

- 동일 본문 update: 본문, createdAt, updatedAt, likeScore, counts, 위치 보존; notes local-change 알림 0회; local generation, outbox와 journal 행 수 불변.
- 실제 본문 변경/빈 문자열/undo로 되돌린 본문: 변경 저장·counts 갱신·수정일 갱신. 연속 입력 동작 유지.
- 없는 ID update: notes와 SyncCore 문서 생성 없음.
- 한글 정규화 동등 문자열 및 공백/개행 차이: 기존 Swift 비교 계약을 검증하고 의미 있는 공백·개행 변경은 저장.

`NoteStoreCloudSyncTests`:

- 실제 사례 fixture: clean 9자 local, 73자 account/notes, fixed updatedAt. NoteStore 2회 재초기화 + prepare/apply 2회 후 모두 73자이고 날짜 불변.
- clean stale local + 계정 미확인/오프라인: 시작부터 notes 본문/날짜 유지, 임의 계정 선택이나 local 변경 없음.
- dirty local + 기존 notes 차이: 기존 crash recovery 기대 유지. `testOfflineRestartEditPreservesBothSidesWhenInitialSeedConflicts`를 약화하지 않는다.
- account remote 실제 변경: clean local과 notes가 한 번 변경되고 재시작 후 유지. 계정 outbox 중복 증가 없음.
- sync await 중 로컬 편집: snapshot 이후 updateNote 후 apply 실행, 로컬 편집/날짜/세대 보존.
- sync await 중 새 문서: 계정 projection이 새 로컬 문서를 덮거나 삭제하지 않음.
- 동일 본문 mirror: generation/journal/outbox 증가 없음. 첫 clean repair 후 반복 pass에도 증가 없음.
- prepare repair와 apply mirror가 같은 계정 본문을 관찰하는 경우: 첫 repair에만 local edit 1회, 다음 단계 edit 0회. 반복 pass에서 local edit 0회.
- edit 성공·baseline 기록 실패를 테스트용 실패 주입으로 재현: 다음 pass에서 dirty로 보호하며 notes/account를 덮어쓰지 않고 journal/recovery를 보존. 공용 repository 변경 대신 macOS mirror의 내부 baseline 호출 경계에 테스트 전용 closure를 주입하고 기본값은 실제 repository 호출로 고정한다.
- dirty conflict: 양쪽 본문 및 recovery 보존, 다른 정상 노트 동기화 진행.
- tombstone, 누락 local seed, 누락 notes 복구: 기존 테스트 통과.

`CloudSyncControllerTests`: fake coordinator가 await 중 local edit를 삽입하고, runSyncLoop에서 await 전 snapshot을 전달하여 최신 local을 보호하는지 검증한다.

승인 후 실행 명령:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter NoteStoreTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter NoteStoreCloudSyncTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos --filter CloudSyncControllerTests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos
git diff --check
```

기대 결과: 실패 0. 기존 명시적 UI snapshot skip은 별도 기록. 공유 SyncCore 코드 변경이 없으므로 그 패키지 전체 테스트는 기본 필수 범위에 추가하지 않는다. 실패 시 로그를 읽고 범위 내 수정 후 해당 실패 검증만 다시 수행한다.

## 7. 승인 후 로컬 앱 검증과 설치

자동 검증 통과 후 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer SHUFFLENOTE_SIGNING_MODE=development bash macos/scripts/build-app.sh`로 실제 iCloud 권한이 있는 안정 로컬 앱을 빌드한다. 테스트 harness/unsigned diagnostic app을 Applications에 넣지 않는다. 기존 Development 환경을 유지하고 서명 실패 시 멈춰 원인을 보고한다.

실행 경로가 현재 macos/build인 점을 고려하여, 실행 중 앱을 정상 종료한 뒤 build 산출물을 교체한다. 빌드 전 산출 앱과 Applications 앱을 각각 별도 backup 경로에 보존한다. bundle만 `/Applications/ShuffleNote.app`에 교체하고 그 절대 경로로 다시 실행한다. DB/문서/설정/CloudKit 데이터는 지우지 않는다. 실제 실행 경로와 SHA로 새 설치본 실행을 확인한다.

실제 macOS acceptance:

1. 종료 전 일관된 DB backup 및 전체 노트 ID별 content hash/updatedAt을 기록한다. 해당 노트 73자와 현재 잘못된 시각도 기준으로 보존한다.
2. 재실행 직후와 동기화 주기 15초가 두 번 지난 뒤 해당 노트와 전체 목록의 값을 비교한다. 새 원격 변경이 없다면 content hash/updatedAt 모두 같아야 한다. local 본문도 73자로 맞아야 한다.
3. 종료·재실행을 한 번 더 반복하고 동일 값을 확인한다. 첫 repair와 반복 실행을 구분한다.
4. 포커스/커서 이동/찾기/다른 노트 열람 후 돌아오기만 수행해 수정일과 순서가 유지되는지 확인한다.
5. 실제 입력·undo/redo QA는 테스트 노트에서 수행한다. 의미 있는 내용 변경에만 수정일이 바뀌어야 한다. 사용자 문서를 QA 입력으로 수정하지 않는다.
6. 오프라인 재시작과 로컬 편집, 재접속, 동기화 중 편집 보호를 테스트 노트로 검증한다. iPhone 빌드·설치는 범위 밖이다. 실제 기기 간 전달 확인을 하지 못하면 별도 미검증으로 보고한다.

## 8. 롤백과 최종 보고

- 작업 전 기존 tracked/untracked 상태를 기록한다. 조사 시 tracked 변경은 없었으며 `.build`와 `.omo`에 많은 기존 미추적 산출물이 있었다. 이들을 삭제하거나 커밋에 포함하지 않는다.
- 코드 롤백은 이번 수정 커밋만 revert하고 이전 app bundle을 다시 실행한다. CloudKit/SQLite를 이전 DB backup으로 자동 되돌리지 않는다. 수정 후 입력된 실제 데이터가 유실될 수 있기 때문이다.
- 구현 중 실패해도 이전 bundle, 구현 전 일관된 DB snapshot, 실패 후 DB snapshot을 각각 보존하고 절대 경로를 보고한다. 어느 DB도 자동 복원하지 않는다.
- mirror가 남긴 baseline/journal/recovery는 파괴적 schema migration이 아니다. 롤백 앱의 오래된 startup 동작이 재발할 수 있다는 점을 기록한다.
- 커밋 전 diff/status를 확인하고 이번 코드·테스트·계획 결과만 커밋한다. push/PR/release는 별도 요청 없이 수행하지 않는다.
- 최종 보고에는 원인, 변경 파일·커밋, 자동 검증, 빌드, 설치, 실제 실행 경로, 본문/수정일 전후 관찰, local/account 일치, 미검증 사항을 각각 구분한다.

계획 단계에서는 이 문서만 저장·검토·커밋한다. 수정일 오류가 해결됐다고 표현하지 않는다.
