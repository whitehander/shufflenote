# 폰–맥 iCloud 전용 양방향 동기화 계획

- 개정일: 2026-09-25
- 상태: **구현 진행 중. P0/P1/P1a/P2/P3 및 P4/P5 로컬 연결 검증을 진행했다. P6는 운영 서명 확인이 남았고, P7 seed admission·durable journal·metadata·restartable ledger, 검증된 source inventory 지문, Mac local/Drive/legacy CloudKit inventory를 수동 점검 UI에 연결, iOS 로컬 SQLite read-only inventory API와 수동 Settings UI를 부분 구현했다. 실제 사용자 CloudKit 점검, inventory-to-ledger 통합, importer, 승인 가능한 dry-run 흐름은 미완료다. 전체 migration protocol 완성과 별도 사용자 승인 전까지 모든 앱의 CloudKit 동기화는 차단한다.**
- 이 개정판은 이전 WebSocket/자체 서버 계획을 대체한다. 후속 구현 담당은 Luna 모델 에이전트다.
- 사용자 확정 조건: 운영 서버 없이 로컬 저장소와 사용자의 iCloud 계정만 이용한다. 짧은 지연을 허용하며 문자 추가/수정/삭제, 본문 비우기, 문서 생성/삭제가 양방향으로 정확히 수렴해야 한다.
- 2026-09-25 테스트 환경 결정: iOS 기능 검증은 iPhone 실기기 대신 iOS Simulator만 사용한다. 사용자가 2026-09-25에 실기기 설치를 명시 요청해 Release 앱을 설치하고 실행 확인만 했으며, 실기기 기능/UI/iCloud 검증은 하지 않았다. 시뮬레이터 통과도 실제 iPhone의 키보드·백그라운드 전달 동작까지 입증하지 않는 것으로 기록한다.

## 1. 최종 권장안

**로컬 SQLite + CloudKit private database + 공통 Swift 동기화 코어**로 전환한다. 사용자는 기기의 기존 iCloud 계정을 그대로 사용한다. 자체 서버, 별도 앱 계정, Sign in with Apple, WebSocket, Firebase, PostgreSQL, 호스팅은 도입하지 않는다.

Drafts 공식 문서도 파일 동기화가 아니라 CloudKit을 사용한다고 설명한다. 이 계획은 같은 저장·전송 방향을 따른다. Drafts의 비공개 내부 구현, 충돌 알고리즘, 지연 수치를 안다고 가정하지 않는다. [Drafts iCloud Sync](https://docs.getdrafts.com/docs/settings/sync)

- **로컬:** 입력을 먼저 SQLite에 기록한다. 오프라인이나 iCloud 오류에도 기록·편집을 계속한다.
- **iCloud:** `iCloud.com.whitehander.shufflenote` 컨테이너의 사용자별 private database에 문서 레코드를 저장한다.
- **전송:** CloudKit 변경 구독 알림 + 변경 토큰 기반 증분 가져오기 + 활성 앱의 제한적인 보완 조회를 사용한다.
- **충돌:** 문서 본문은 로컬 Automerge CRDT로 병합한다. CRDT 바이너리를 CloudKit 레코드의 CKAsset으로 교환한다. Automerge는 기기 안에서 동작하는 라이브러리이며 별도 서버가 필요하지 않다.
- **삭제:** 파일이나 레코드를 바로 없애는 대신 같은 문서 레코드에 삭제 표식을 남겨 오래된 기기의 재업로드를 막는다.
- **Markdown:** 내보내기와 기존 데이터 가져오기에만 사용한다. Finder에서 파일을 고치는 동작은 새 동기화 대상이 아니다.

본문 전체의 최종 수정 시각만 비교하면 오프라인/동시 편집을 조용히 잃을 수 있다. 기존 의존성에 문자 병합 엔진이 없어 Automerge Swift 추가를 제안한다. CloudKit이 텍스트를 자동 병합하는 것은 아니다. 라이브러리 호환성과 CKAsset 전송 비용은 P1에서 먼저 검증한다. 실패 시 마지막 문서 덮어쓰기로 품질을 낮춰 진행하지 않는다.

### 플랫폼 선택: macOS 13 유지

현재 `macos/Package.swift`는 macOS 13을 지원한다. 설치된 Apple SDK에서 CKSyncEngine은 iOS 17/macOS 14 이상이다. 기존 지원 버전을 임의로 올리지 않도록 이번 기본안은 **CKFetchRecordZoneChangesOperation + CKModifyRecordsOperation 기반 공통 코어**로 고정한다. CKSyncEngine 경로와 구형 경로를 동시에 만드는 이중 구현은 하지 않는다.

기존 CloudKit API를 재사용하되 영속 큐, 토큰 적용 순서, 재시도, 충돌 처리는 새 계약에 맞춘다. 추후 최소 OS를 올리기로 별도 결정하면 CKSyncEngine을 평가할 수 있다. [Apple CKSyncEngine 샘플](https://github.com/apple/sample-cloudkit-sync-engine)

## 2. 현재 코드에서 확인한 문제와 재사용 범위

조사 시점 앱 소스는 앞선 계획 작성 때와 동일하다. 아래는 코드에서 확인한 사실이며 실제 전송 지연 측정은 아니다.

| 파일/심볼 | 현재 동작 | 이번 계획의 대응 |
|---|---|---|
| Mac `CloudSyncController.swift` | 기본 서비스가 Drive이며 로컬 변경 시 10초 타이머만 보장 | 로컬 저장과 별도로 짧은 지연 송신 예약, 증분 수신 |
| Mac `Views.swift` | 입력 저장 1초 debounce, 동기화 시작 직전 draft 전체 저장 | 연속 입력도 로컬 영속화, 원격 patch와 draft를 공통 세션에서 처리 |
| iOS `useWritingDraft.handleChangeText` | 입력마다 로컬 저장 시도 | 이미 존재하는 즉시 저장을 보존. 600초 자동 저장 설정을 원인으로 오진하지 않음 |
| iOS `useNotesStore.syncWithCloud` | 전체 노트와 삭제 목록을 native 모듈에 전달 | 변경된 문서만 durable outbox에 기록 |
| iOS `ShuffleNoteCloudKitModule.swift` | 이름과 달리 실제 저장소는 Drive. 원격 등록은 success 반환뿐 | 실제 CloudKit 계정/구독/알림/증분 적용 구현 |
| 양쪽 Drive 서비스 | 파일 삭제 후 remote deletion 목록은 빈 배열 | 삭제 표식을 CloudKit에서 양방향 전달 |
| `iCloudDriveCore.ts`, Mac `syncableSnapshots()` | 빈 본문 제외 | 기존 문서의 빈 문자열도 정상 동기화 |
| `CloudNoteSyncModels.swift` | updatedAt이 큰 문서 전체 선택 | 기기 시각 대신 CRDT merge + CKRecord changeTag 충돌 검사 |
| iOS `useWritingDraft.ts` | 같은 편집 ID는 다시 로딩하지 않음 | 열린 문서도 원격 patch/삭제 반영 |
| Mac `CurrentLineTextEditor.swift` | 원격 문자열 대체 시 커서 offset clamp/undo 초기화 | 조합·선택·undo를 보존하는 patch 적용 |
| 남아 있는 `CloudKitNoteSyncService.swift` | private DB/zone/subscription/변경 조회 구현 존재 | API 연결 패턴만 참고. 현재 서비스로 곧바로 재활성화하지 않음 |

기존 CloudKit 구현에서 반드시 고칠 부분:

1. `saveRecords()`가 `.allKeys`를 사용한다. `.ifServerRecordUnchanged`와 `serverRecordChanged` 병합 재시도로 바꾼다.
2. `fetchChangedNoteRecords()`가 SQLite 적용 전에 UserDefaults에 change token을 저장한다. 이후 실패하면 변경을 건너뛸 수 있으므로 token과 수신 기록의 원자적 저장으로 바꾼다.
3. 매번 증분 조회 후 다시 전체 레코드를 조회한다. 정상 경로는 증분만 사용한다.
4. 실제 레코드 삭제와 순간적인 삭제 이벤트에만 의존한다. 토큰 만료/오래된 기기까지 견디도록 삭제 표식을 영구 레코드 상태로 둔다.
5. 설정과 entitlement의 `icloud-services`는 현재 `CloudDocuments`뿐이다. 컨테이너 이름만 맞는 것으로 CloudKit 사용 가능하다고 판정하면 안 된다.

## 3. 동작과 지연 목표

### 정상 온라인 사용

- 입력 화면은 즉시 갱신하고 로컬 저장을 네트워크와 분리한다. 로컬 commit 성공 전에는 저장 완료라고 표시하지 않는다.
- 송신 예약: 마지막 편집 후 **1초**, 연속 입력 중에도 첫 미전송 편집부터 **최대 5초** 안에 전송을 시도한다. 문서 생성·삭제·앱 활성화·네트워크 복귀·수동 동기화는 즉시 예약한다.
- 원격 알림이 오면 같은 zone의 변경을 즉시 가져온다. 알림은 데이터 자체가 아니라 조회를 시작하는 신호다.
- 누락 알림 보완: 에디터/목록이 보이는 활성 앱은 **15초** 간격으로 증분 조회한다. 일정 시간 상호작용이 없으면 **60초**로 완화하고, 백그라운드·절전에서는 반복 타이머를 중지한다. 활성화/절전 복귀 때 즉시 조회한다.
- 중복 요청은 합치고 동일 계정/zone에서 fetch를 동시에 여러 개 돌리지 않는다. 같은 문서의 fetch/merge/save도 직렬화한다. 불량 문서 하나가 다른 문서 송신을 막지 않는다.
- 초기 실측 목표: 두 기기가 활성 상태이고 정상 네트워크일 때 **대부분 5~15초 내, p95 30초 이내** 상대 화면 반영. 이는 구현 검증 목표이며 Apple 서비스의 최대 지연 보장이 아니다.
- 원격 알림이 누락된 경우도 활성 상태의 보완 조회로 따라잡아야 한다. CloudKit 제한/오프라인/잠금/강제 종료가 포함된 상황에 30초 상한을 약속하지 않는다.
- `retryAfterSeconds`가 있으면 존중한다. 연속 입력/수동 새로고침이 이를 무시하고 재요청하지 않게 한다. 일시 오류는 jitter를 포함한 지수 backoff로 처리한다.

### 반드시 동일하게 수렴할 동작

- 문자 삽입·선택 대체·부분 삭제·붙여넣기·줄바꿈·전체 비우기를 모두 편집으로 처리한다.
- 기존 문서를 빈 문자열로 만들어도 같은 ID를 유지한다. 아직 입력하지 않은 새 화면만 로컬 임시 초안으로 둔다.
- 문서 삭제와 편집이 충돌하면 삭제 우선이다. 미전송 편집은 로컬 복구 기록으로 보존하고 자동으로 새 문서를 생성하지 않는다. 복구할 때만 새 ID를 발급한다.
- 동시 입력은 CRDT 규칙으로 병합한다. 같은 위치에 서로 다른 문장을 입력한 경우 결과가 자연스러운 문장이라는 보장은 없지만 어느 한쪽을 조용히 버리지는 않는다.
- 좋아요 증감은 counter, 위치는 위도/경도 한 쌍으로 독립 처리한다. 본문 변경이 다른 필드를 지우지 않는다. 글자/단어 수는 병합 결과에서 재계산한다.
- 로컬 기록은 iCloud 로그인 여부와 무관하게 사용 가능하다. 계정이 바뀌거나 동기화를 꺼도 기존 내용을 삭제하지 않는다.

## 4. 데이터 구조

```text
iPhone 에디터 → Expo native 모듈 → 공통 Swift SyncCore → iPhone SQLite
                                            ↕
                       사용자의 CloudKit private database
                                            ↕
Mac 본창/빠른 입력 → 공통 Swift SyncCore → Mac SQLite
```

### CloudKit 계약

- Container: `iCloud.com.whitehander.shufflenote` (기존 식별자 유지).
- Database: private만 사용. public/shared DB, 타 사용자 공유는 범위 밖이다.
- 신규 custom zone: `ShuffleNoteSyncV2`. 기존 `ShuffleNoteZone/Note`와 분리해 구버전 앱의 무조건 덮어쓰기나 물리 삭제를 차단한다.
- 신규 record type: `SyncNoteV2`. recordName은 기존 note ID에서 결정적으로 구성하며 문서 ID를 새로 발급하지 않는다.
- 필드: `schemaVersion`, `payloadVersion`, `isDeleted`, `deletedAt`, `createdAt`, `displayUpdatedAt`, `payloadHash`, `payloadAsset`, 이전용 `seedSourceHash`/`seedHeads`. 날짜는 표시용이며 충돌 승자 선정에 사용하지 않는다.
- `payloadAsset`은 텍스트/좋아요/위치 등을 담은 Automerge 바이너리다. CloudKit 자체가 해석하거나 병합하지 않는다. 원격 바이너리와 로컬 바이너리를 각 기기에서 merge한다.
- deleted 상태에서는 payload가 없어도 유효하다. `isDeleted=true`는 단조 증가 상태로 취급하고 false로 되돌리지 않는다. v1에서는 tombstone의 기간 만료/물리 삭제를 하지 않는다.
- 앱에서 지원하지 않는 schema/payloadVersion은 안전한 읽기 보류/업데이트 필요 상태로 격리하며 이전 형식으로 덮어쓰지 않는다.
- CKRecord의 changeTag와 system fields를 serialize해 보관한다. tag 문자열로 크고 작음을 비교하지 않는다.

### 로컬 저장 계약

기존 SQLite를 유지하고 `sync_documents`, `sync_outbox`, `sync_inbox`, `sync_zone_state`, `sync_recovery`, `sync_migrations`를 추가한다. 기존 notes는 화면 조회용 projection으로 쓴다.

- 모든 sync 상태는 `(container, environment, accountScope, zone)`에 귀속한다. 기존 notes 조회/키에도 계정 scope를 적용해 계정 간 혼합을 막는다. 비로그인 원본은 local scope다.
- 문서 편집은 **CRDT 바이너리 + notes projection + localGeneration + outbox**를 하나의 SQLite 트랜잭션으로 기록한다. 네이티브 코어를 문서 쓰기의 단일 소유자로 둔다.
- iOS는 실제 expo-sqlite DB 경로를 코어로 전달한다. 두 개의 DB를 실수로 만들지 않도록 파일 경로/재실행 검증을 한다. WAL, busy timeout, 스키마 변경 소유권을 고정한다.
- preferences 등 문서와 무관한 기존 코드는 유지한다. JS/Mac store는 코어의 commit 이벤트를 받아 화면을 갱신한다.
- outbox는 ‘전송할 최신 generation’과 ‘보낸 generation’을 구분한다. 이미 성공한 이전 generation 응답이 새 변경까지 제거하면 안 된다.
- CKAsset 업로드용 임시 파일은 operation 완료 전까지 유지하고 변경하지 않는다. 다운로드 파일은 라이브러리 제공 임시 경로를 그대로 오래 참조하지 않고 앱 소유 영속 저장소로 복사한다.
- 해시/버전 검증과 디스크 commit 전에는 수신 완료로 처리하지 않는다. 디스크 부족·손상 시 원본/큐를 보존하고 오류를 노출한다.

## 5. 송신·수신·충돌·삭제 프로토콜

### 5.1 송신

1. durable outbox에서 계정이 일치하는 문서만 가져온다. 전송할 generation/CRDT snapshot을 고정한다.
2. 캐시한 system fields를 가진 CKRecord에 payloadAsset을 설정하고 `.ifServerRecordUnchanged`로 저장한다.
3. 처음 만드는 레코드는 동일 recordName에 한 번만 생성한다. 이미 있으면 새 레코드처럼 강제로 덮지 않고 기존 레코드를 가져온다. migration이 아닌 새 문서에서 공통 seed 없는 ID 충돌이 발생하면 오류/복구로 분리하며 무관한 문서를 자동 merge하지 않는다.
4. 성공하면 CloudKit이 돌려준 system fields와 해당 generation의 ACK를 SQLite에 저장한다. 그 사이 생긴 로컬 편집은 유지하고 다음 송신 대상으로 남긴다.
5. 공통 seed가 확정된 문서에서 `serverRecordChanged`면 최신 레코드/asset을 받아 양쪽 CRDT를 병합하고 새 changeTag로 다시 저장한다. 로컬·원격 중 어느 쪽이든 삭제면 삭제 우선으로 수렴한다. 최초 migration의 `seedPending` 충돌은 이 일반 merge 경로에 넣지 않고 8절의 seed 채택 절차로 보낸다.
6. 충돌 재시도는 횟수/시간을 제한하고 지속 충돌 시 지연 재시도로 전환한다. 최신 record 위에 합친 payload를 저장하며 `.allKeys`나 `.changedKeys`로 충돌을 우회하지 않는다.
7. 서로 독립된 문서를 묶을 때는 비원자 batch와 레코드별 결과를 사용한다. 실패한 문서만 남기며 성공 ACK는 잃지 않는다. `limitExceeded`는 batch를 줄여 재시도한다. 성공 응답 유실 후 재시도도 동일 CRDT 이력을 merge하므로 중복 문자/좋아요가 생기면 안 된다.

### 5.2 수신과 토큰

1. 마지막 durable CKServerChangeToken에서 zone 변경 페이지를 가져온다. 전체 재조회는 최초 연결/토큰 만료 복구에만 쓴다.
2. page의 record/system fields/asset bytes를 검증하고 영속화한다. **page 전체를 durable inbox로 기록하는 트랜잭션과 해당 page의 다음 token 저장을 묶는다.** 사용자 화면 적용 전에 token을 저장할 수 있는 유일한 조건은 재시작 후 재처리할 완전한 inbox가 이미 같은 commit에 있다는 것이다.
3. inbox에서 문서별로 CRDT와 notes projection을 같은 트랜잭션으로 갱신하고 적용 완료를 기록한다. 처리 중 앱 종료 시 재적용해도 동일해야 한다.
4. asset 다운로드/복사 실패 또는 전송 페이지 오류면 해당 page token을 전진시키지 않는다. 이미 받은 다른 정상 문서는 멱등 적용할 수 있지만 성공한 것처럼 page 전체를 건너뛰지 않는다.
5. 알 수 없는 버전/잘못된 바이너리는 원본을 durable quarantine에 남긴 후 문서 오류로 표시한다. 다른 문서는 적용하되 격리 자료를 원격에 재업로드하지 않는다.
6. `moreComing`이 끝날 때까지 처리한다. 알림이 묶여 오거나 사라져도 token 기반 조회가 전체 변경을 회수해야 한다.
7. 원격 merge가 현재 CloudKit에 없는 로컬 변경까지 포함하면 outbox를 남긴다. 내용/heads 변화가 없는 수신은 다시 쓰지 않아 업로드 반복을 막는다.

### 5.3 삭제와 늦은 편집

- 일반 문서 삭제는 CKRecord 물리 삭제가 아니라 같은 레코드의 `isDeleted=true` 저장이다. 이것도 changeTag 비교를 통과해야 한다.
- 삭제가 먼저 저장되면 오래된 편집 업로드는 충돌하고, 최신 tombstone을 보고 중단한다. 편집이 먼저 저장되면 삭제 요청이 최신 레코드로 재시도해 최종 삭제된다.
- 한 번 삭제를 관찰한 클라이언트는 편집 업로드/새 레코드 생성으로 같은 ID를 재활성화하지 않는다. 오프라인 상태에서 만든 delete도 outbox에 남긴다.
- tombstone을 수신하면 열린 에디터의 저장 예약을 취소하고 세션을 종료한다. 삭제 직전 미전송 내용은 recovery로 보존한다. 단순히 목록에서만 지우고 열린 draft를 계속 저장하지 않는다.
- CloudKit에서 물리 삭제 이벤트가 실제로 도착한 경우도 로컬 삭제 기록으로 보존하고 자동 재생성하지 않는다. 정상 앱은 V2 문서 레코드를 물리 삭제하지 않는다.
- CloudKit은 이 앱의 ‘삭제 우선’을 자동 강제하는 서버 로직을 제공하는 것이 아니다. V2 zone을 쓰는 모든 앱 버전이 위 CAS/삭제 계약을 따라야 한다. 구버전 writer는 이 zone에 접근하지 못하도록 코드상 분리한다.

### 5.4 토큰 만료·zone 손실·일시 오류

- `changeTokenExpired`: 기존 로컬 데이터/outbox를 유지하고 token만 분리해 full zone scan을 시작한다. 스캔 세대와 중간 inbox를 기록해 중단 후 재개한다.
- 스캔 완료 전 ‘목록에 없다’를 삭제로 간주하지 않는다. 정상적으로 삭제한 문서는 tombstone 레코드로 재발견된다.
- 이전에 동기화한 ID가 full scan 후 정말 없다면 자동 부활/자동 로컬 삭제를 모두 피하고 복구 자료로 격리한다. 아직 한 번도 저장되지 않은 local create와 구분한다.
- `zoneNotFound/userDeletedZone`: 최초 사용 여부를 확인한다. 이전에 존재하던 zone이면 로컬 자료를 보존하고 복구 필요 상태를 표시한다. 사용자가 iCloud 데이터를 지운 직후 자동으로 전부 재업로드하지 않는다.
- `unknownItem`: 기존 record 갱신 중 발생하면 삭제/zone 상황을 재조회한다. 새 create로 무조건 바꾸지 않는다.
- `quotaExceeded`: 로컬 편집 계속, outbox 보존, iCloud 공간 부족 안내. 네트워크/인증 일시 오류와 별개로 표시한다.
- 취소/오류가 난 operation의 콜백에도 accountEpoch/generation을 확인한다. 다른 계정이나 새 세션 상태를 덮지 않는다.

## 6. 편집기와 CRDT 연결

- 공통 Swift 코어 신설 경로: `packages/ShuffleNoteSyncCore/`. 동일한 Automerge Swift 버전과 문서 스키마를 양쪽에 고정한다. Swift package/Expo CocoaPods 연결 재현성은 P1 선행 통과 조건이다.
- UI 이벤트는 `noteId/sessionId/clientEditSeq/baseHeads`와 UTF-16 편집 범위를 가진다. 전체 문자열 이벤트만 있으면 **UI가 실제로 표시한 기준 문자열**과의 차이를 구한다.
- 원격 변경이 그 사이 들어온 경우 해당 baseHeads에서 만든 편집을 병합한다. 오래된 전체 draft를 최신 원격 문서에 set/updateText하여 원격 편집을 지우지 않는다.
- 한글/일본어 조합 중에는 원격 본문을 화면에 강제로 설정하지 않는다. 코어 수신·저장은 계속하고 화면 patch를 조합 종료까지 대기한다. 조합 결과도 원래 기준 heads에서 병합한다.
- 현 React Native TextInput에서 조합 정보를 얻기 부족하면 작은 UITextView 어댑터로 markedTextRange와 교체 범위를 노출한다. 전체 UI 재작성은 하지 않는다.
- CRDT 문자 위치와 Swift Character/Unicode scalar/JS UTF-16 길이를 섞지 않는다. emoji/결합문자/한국어 fixture로 고정한다. 입력 중 본문 전체 NFC 정규화를 반복하지 않는다.
- 커서/선택은 CRDT anchor로 보정한다. undo/redo는 자신의 변경을 되돌리는 연산이며 원격 문서 전체를 과거 문자열로 되돌리지 않는다.
- Mac 본창과 빠른 입력창도 같은 문서 세션을 공유한다. 원격 적용은 origin을 구분해 로컬 편집 이벤트로 재송신하지 않는다.
- 설치별 actor ID를 고유하게 만들고 백업 복원/복제 시 새 actor로 새 입력을 기록한다. 기존 미전송 change는 원래 ID 그대로 재전송한다. 동일 actor/sequence에 다른 hash가 발견되면 기기 코어에서 격리·복구한다. 이를 수행할 자체 서버를 가정하지 않는다.

## 7. iCloud 계정·서명·앱 설정

### 사용자 계정

- `CKContainer.accountStatus`, 컨테이너 범위의 사용자 식별자, `CKAccountChanged`로 현재 계정을 확인한다. 별도 가입/비밀번호/Apple 로그인 버튼을 만들지 않는다.
- iCloud 비로그인·일시 확인 실패에서는 전송을 멈추고 로컬 사용을 유지한다. 확인 실패를 새 계정으로 취급하지 않는다.
- A→B 계정 전환 시 A의 작업을 취소하고 accountEpoch를 바꾼다. A의 DB 상태/outbox/token/system fields를 B에 재사용하거나 업로드하지 않는다. A 데이터는 보존하고 계정별로 구분한다.
- 비로그인 원본의 최초 iCloud 연결은 가져오기 단계로 처리한다. 기존 사용자 선호에 맞춰 동기화 활성화를 유지하되 다른 계정의 보관 데이터를 자동 합치지 않는다.
- 상태 표시는 ‘이 기기에 저장됨’, ‘iCloud 업로드 대기’, ‘iCloud에 저장됨’, ‘최근 변경 확인 시각’, ‘오프라인/공간 부족/계정 확인 필요’로 구분한다. 상대 기기의 적용 ACK를 설계하지 않았으므로 ‘모든 기기 동기화 완료’라고 표시하지 않는다.

### Apple 설정

- iOS `app.json`, native module/config plugin, Mac 두 entitlements, `macos/scripts/build-app.sh`의 검사 조건에 CloudKit 서비스를 추가한다. Drive 가져오기/내보내기가 필요하므로 CloudDocuments를 성급히 제거하지 않는다.
- `CloudKit` entitlement, 실제 서명된 앱, provisioning profile, 컨테이너 연결을 모두 확인한다. 파일에 선언되어 있는 것으로 검증 완료 처리하지 않는다.
- CloudKit zone subscription과 양쪽 앱의 실제 원격 알림 수신 delegate를 연결한다. iOS background remote-notification 설정 및 플랫폼별 서명/APNs 환경을 검증한다. 알림 등록 성공을 상수로 반환하는 현재 코드를 제거한다.
- 알림이 없어도 활성화/보완 조회로 정확성이 유지되어야 한다. silent push 전달은 Apple이 보장하지 않는다. 자체 APNs 발송 서버를 만들지 않는다.
- 폰과 맥이 같은 container + 사용자 계정 + CloudKit environment를 사용하는지 확인한다. **Release 빌드라는 사실만으로 Production이라고 판단하지 않는다.** 실제 서명/배포 프로필을 검증한다.
- Production record type/필드 schema 반영은 출시 전 필수다. 개발 환경 성공만으로 App Store 환경이 된다고 주장하지 않는다. 이번 계획 작성 중에는 Apple 콘솔이나 설정을 변경하지 않는다.
- 사용자 본문은 로컬과 개인 CloudKit 범위에만 저장한다. private database 사용만으로 Drafts와 동일한 ADP/종단간 암호화 구현을 갖췄다고 설명하지 않는다. 별도 콘텐츠 암호화 요구는 확장 범위이며 이번에는 미구현이다.

## 8. 기존 데이터 이전과 안전한 복구

1. 각 기기의 SQLite와 기존 Drive Markdown을 일관된 스냅샷으로 백업한다. SQLite WAL을 포함할 수 있는 backup API를 사용한다. 문서 ID/수/hash/삭제 마커를 기록하고 본문을 Git/일반 로그에 넣지 않는다.
2. 해당 기기의 Drive writer를 끈 뒤 V2 이전을 시작한다. 데이터 범위별 writer는 하나만 활성화한다. 구 앱은 Drive/구 zone에 계속 쓸 수 있으므로 사용 중인 폰/맥 앱을 모두 전환하고 구 파일 변경이 자동 반영되지 않음을 안내한다.
3. 로컬 DB + Drive + 기존 CloudKit `ShuffleNoteZone/Note`를 읽기 전용으로 inventory한다. 구 CloudKit가 없으면 absence를 기록한다. 확인할 수 없으면 미확인 상태로 남기고 이전 완료를 과장하지 않는다. 서로 다른 environment의 구 자료를 몰래 이동하지 않는다.
4. 기존 ID의 새 V2 레코드를 처음 만드는 기기가 기준 CRDT를 저장한다. 동시 최초 가져오기는 같은 recordName의 CAS create로 하나만 성공한다. `seedPending` 동안에는 최초 원본/hash와 이후 로컬 편집 journal을 분리해 영속 저장한다. 아직 공통 이력이 없는 임시 seed에는 후속 편집을 섞지 않는다.
5. 최초 create가 충돌하면 패한 임시 seed를 일반 CRDT merge에 넣지 않는다. 승자 바이너리와 기준 원본을 확인한 뒤 승자 seed를 채택한다. 원본 본문이 같으면 승자의 `seedHeads` 시점에서 새 로컬 actor의 분기를 만들고 별도 journal의 편집만 순서대로 적용한 후 승자의 최신 상태와 merge한다. 최신 본문에 과거 위치를 직접 적용하지 않는다. journal 적용 위치와 확정 상태를 한 트랜잭션으로 저장해 중복 재생을 막는다. 본문이 다르거나 동일 기준을 복원할 수 없으면 패자 원본+journal 결과를 다른 버전으로 보존한다. 승자가 tombstone이면 삭제를 채택하고 편집 결과는 recovery로 보낸다. CloudKit에는 `seedSourceHash`와 기준 seed를 식별할 `seedHeads`를 저장하고, CRDT 이력에서 기준을 검증한다.
6. 동일 ID·동일 본문을 기기마다 독립 CRDT로 만든 뒤 merge하지 않는다. 이러면 초기 본문이 두 번 나타날 수 있다. 기존 metadata 차이도 독립 seed 병합이 아니라 필드별 이전 정책으로 처리한다.
7. 동일 ID·다른 본문은 공통 편집 이력이 없으므로 수정일로 하나를 버리지 않는다. 기준 본문과 다른 원본을 ‘이전 중 발견한 다른 버전’으로 보존한다. deterministic한 복구 ID/원본 hash로 중복 복구본을 막고 필요한 경우 사용자 선택을 받는다.
8. 기존 삭제 마커가 있는 ID는 V2 tombstone으로 옮긴다. 다른 기기의 살아 있는 원본은 복구 자료로 보존한다. 파일 부재만으로 과거 삭제를 추론하지 않는다.
9. migration ledger는 scope+legacyID+sourceHash로 영속화한다. 중간 종료/재시도에도 문서가 늘지 않는다. 가져오기 중 새 입력은 durable 보류 큐로 보존하고 기준 CRDT 확정 후 적용한다.
10. 이전 성공 판정은 CloudKit 저장 성공뿐 아니라 상대 기기가 같은 ID·본문·삭제 상태를 받은 증거를 포함한다. 기존 파일/구 zone은 검증 후에도 즉시 삭제하지 않는다.
11. 되돌리기는 V2 전송을 멈추되 신규 로컬 변경/outbox/recovery를 유지한다. 백업 DB를 무조건 덮어쓰거나 Drive writer를 자동 재활성화하지 않는다. 신규 자료를 내보낸 뒤 검토된 절차로 복구한다.

## 9. Luna 구현 단계와 파일 소유권

각 단계는 구현 → 관련 검증 → 실제 diff 검토 → 집중 커밋 → 인계 기록 순서다. **P0, P1 기술 기반, P1a 편집기 gate, P2 SQLite core, P3 CloudKit transport core는 완료했다. P4/P5 앱 연결과 로컬 검증은 진행했으나 사용자 데이터로 iCloud 수렴은 미검증이다. P6 계정/운영 서명은 진행 중이며, P7 seed admission 보호, durable journal, CloudKit seed metadata transport, restartable local ledger, 검증된 inventory fingerprint, Mac local/Drive/legacy CloudKit read-only inventory와 이를 수동 실행하는 body-free 설정 UI, iOS local SQLite read-only inventory API와 수동 Settings UI 및 전역 CloudKit hold gate를 부분 구현했다. Mac/iOS inventory는 durable ledger/importer와 아직 연결되지 않았고 실제 사용자 CloudKit inventory도 수행하지 않았다. P7 migration protocol/import integration, seed-history admission/recovery proof, P8 실제 iCloud 송수신, P9 기본 경로 전환은 미완료다. 기존 계획의 서버/인증 backend 단계는 폐기됐다.

| 단계 | 소유 범위 | 완료 기준 |
|---|---|---|
| P0 계약 고정 | 신설 `docs/sync/cloudkit-v2-contract.md`, `fixtures/sync/` | 레코드/DB schema, token/inbox, 삭제/계정/이전, 동일 ID seed 경쟁+동시 로컬 편집 journal fixture, 오류 정책과 기대 결과 작성 |
| P1 기술 검증 | 신설 `packages/ShuffleNoteSyncCore/`, 기존 Expo native module의 연결 어댑터/plugin, `macos/Package.swift`, 개발용 CloudKit 설정/서명 검사 | iOS+Mac 같은 CRDT 바이너리 교환/병합/재시작. macOS 13 지원 확인. 생성 iOS 프로젝트 재생성 후 링크. 개발용 signed app에서 CKAsset 전송량/크기/충돌 POC. 편집기 가능성은 P1a에서 별도 판정 |
| P1a 편집 세션 검증 | `MarkdownWysiwygEditor`의 operation/session 어댑터, 필요한 최소 iOS native TextView adapter, 합성 데이터 test harness/observer | SQLite/outbox/CloudKit 없이 메모리 세션으로 로컬 편집·원격 CRDT patch·marked-text defer·selection anchor·local-only undo/redo를 iOS Simulator에서 검증. 원격 append 뒤 로컬 undo가 원격 내용을 지우지 않고 재적용/redo도 수렴. 실제 iPhone의 키보드·백그라운드 동작은 이번 검증 범위에서 주장하지 않음 |
| P2 로컬 코어 | SyncCore SQLite repository/CRDT/outbox/inbox/recovery, additive schema, generic database URL entry point | 한 트랜잭션 저장, reopen/rollback 복구, 새 generation 보호, actor 복제 격리, 계정 scope 및 page replay 테스트. 플랫폼별 실제 DB 경로 호출부는 P4/P5에서 연결 |
| P3 CloudKit 전송 | SyncCore CloudKit adapter/coordinator/scheduler, 현재 Mac CloudKit 서비스의 참고 코드 | CAS save/merge/delete, per-record 실패, 증분 page/token, 구독/재시도/알림 누락 보완. 모의 클라이언트 통과. 실제 private zone 검증은 P4/P5 앱 연결 및 통합 뒤 수행 |
| P4 iPhone 연결 | `src/store/useNotesStore.ts`, `src/services/database.ts`, `src/features/writing/useWritingDraft.ts`, `writingDraftPersistence.ts`, `src/components/MarkdownWysiwygEditor.tsx`, `src/navigation/AppNavigator.tsx`, `modules/shufflenote-cloud-kit/` | 모든 문서 쓰기를 코어로 연결. 열린 문서 patch·삭제·IME·커서·undo. old draft 재저장/동기화 루프 없음 |
| P5 Mac 연결 | `NoteStore.swift`, `Views.swift`, `CurrentLineTextEditor.swift`, `QuickInputController.swift`, `CloudSyncController.swift`, `AppDelegate.swift`, `Models.swift` | 본창+빠른 입력+폰의 동일 문서 수렴. 10초 전체 scan/late draft flush 제거. 실제 원격 알림/활성화 경로 |
| P6 계정/서명/상태 | `app.json`, iOS 재생성 plugin, Mac entitlements/`build-app.sh`, `AppPreferences.swift`, 양쪽 설정/번역, `src/types/note.ts` | CloudKit 권한/동일 environment 확인, 계정 전환 격리, 정확한 상태 문구. Apple 외부 설정 변경은 승인된 범위에서만 실행 |
| P7 이전/복구 | 신설 migration coordinator + 기존 MD codecs/구 CloudKit read-only importer | 중복 seed/상이한 원본/삭제 마커/중단 재개/양쪽 최초 이전/되돌리기 리허설 통과 |
| P8 통합 검증 | 신설 `docs/sync/verification.md`, 관련 테스트/증거 | iOS Simulator와 Mac 앱에서 아래 검증표. 개발/운영 환경을 구별하고 시뮬레이터 결과를 실제 iPhone 동작 증거와 혼동하지 않도록 기록 |
| P9 기본 경로 전환 | `src/services/iCloudDrive*`, 현재 Drive/CloudKit 서비스 factory, 설정 안내/문서 | P8 통과 후 신규 writer 기본 활성화. importer/export 유지. 자체 서버/로그인 의존 0개 확인 |

P1~P8은 기능 플래그/합성 데이터/개발용 계정으로 먼저 검증한다. 실제 사용자 자료 이전 전에 백업과 dry run 결과를 확인한다. 공통 코어·schema는 한 Luna 에이전트가 소유한다. 계약 확정 뒤 iPhone/Mac 연결은 독립 Luna 에이전트에 병렬 배정할 수 있으며 공통 계약 수정은 상위에 보고한다. P1a는 기존 plan 순서의 deadlock을 막기 위해 P4 편집 session 계약 중 UI/IME/undo proof에 필요한 최소 부분을 앞으로 당긴다. 이 단계를 통과해도 durable SQLite 저장이나 CloudKit 송수신은 추가하지 않는다.

#### 실행 현황 (2026-09-24)

- P0 계약/fixture는 완료했다. P1에서 Automerge Swift `0.7.2` 패키지, macOS 의존성, iOS Expo prebuild 링크 및 native smoke-test 진입점을 추가했다.
- SyncCore는 양방향 독립 편집 merge/save/reload와 한글·결합문자·이모지 Unicode-scalar 범위 테스트를 통과했다. Automerge Swift saved bytes는 text-encoding 선택을 보존하지 않고 재로드가 Unicode scalar 기본값을 쓰므로 코어 인덱스 계약을 Unicode scalar로 고정했다. UTF-16→Unicode-scalar range 변환 adapter는 실제 MarkdownWysiwygEditor 변경 경로까지 연결했지만, 현재 draft hook은 edit range를 사용하지 않고 controlled TextInput의 IME·선택·undo 동작도 검증되지 않았다.
- iOS `ShuffleNoteCloudKit` Pod 타깃과 전체 앱은 생성 workspace에서 빌드했다. 전체 앱 링크에 필요했던 React Native source-build 설정을 Expo config plugin에서 재현 가능하게 고정했다. iOS 27 실기기 SIGTRAP의 UIKit faulting frame은 `UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption`였고, 기존 앱에 Scene manifest가 없는 것이 원인이었다. Luna가 Expo prebuild에서 Scene manifest와 SceneDelegate를 생성하도록 `8577c2c`로 수정했다. iOS 27 simulator Debug/Release 빌드와 Release 실행, 실기기 Release 빌드·설치·실행이 통과했다.
- 임시 UI harness로 iOS Simulator에서 native `runSyncCoreSmokeTest`를 호출해 성공 JSON과 양쪽 편집 문자열의 병합·재로드를 확인했다. 이 결과는 simulator native bridge/CRDT 경로만 증명하며 CloudKit 사용이나 실기기 동작을 증명하지 않는다.
- macOS 최소 지원은 패키지 선언에서 macOS 13으로 유지한다. 로컬 macOS 테스트와 개발 서명된 CloudKit probe 앱 빌드를 확인했다. Development private database에서 1 KB/64 KB/1 MB CKAsset 왕복과 stale-record 충돌 거부를 확인했으며 테스트 zone을 삭제했다. 2026-09-24에는 signed Mac host에서 각 크기 10회씩 추가 측정해 30회 모두 hash match를 확인했다. 다만 단일 unthrottled Wi‑Fi 조건만 측정했으므로 다른 네트워크 조건, Apple 지연 보장, iPhone↔Mac 화면 지연은 입증하지 않는다.
- 따라서 P1은 **부분 완료**이며 현재 전체 계획은 P1 gate에서 멈춰 있다. 실기기 SyncCore smoke, iPhone↔Mac CloudKit Development private DB의 Automerge CKAsset 양방향 교환·merge·save/reload, Mac host 단일 Wi‑Fi에서 1 KB/64 KB/1 MB 각 10회(30/30 hash 일치)는 통과했다. 그러나 signed iPhone 16 test bundle의 실제 RN `RCTUITextView`에서는 JS controlled-value 원격 append 적용 때 native selection이 6–6에서 18–18로 이동하고 `canUndo`가 true에서 false로 바뀌었다. 1,200 native samples 전체에 `markedTextRange`가 없었는데, iPhone Mirroring의 외부 Mac 키보드 입력이 한글을 확정해 실제 IME composition은 이 run에서 검증하지 못했다. 따라서 P1a에서 편집 세션 contract를 메모리 전용으로 먼저 구현·실기기 검증한다. P1a 완료와 CKAsset 두 번째 네트워크 조건 측정 전에는 P2 SQLite core를 시작하지 않는다. 상세 근거는 `docs/sync/p1-technical-validation.md`, `docs/sync/p1-cloudkit-asset-latency.json`, `.omo/evidence/p1-physical-editor-native-observer-undo-redo.json`, `.omo/evidence/p1-editor-feasibility-reassessment-20260924.md`에 기록한다.

- P1a 실행 기록(2026-09-24): 별도 actor cursor/원격 삽입 Swift 테스트 4개, `npm run typecheck`, `npm run test:writing` 22개는 통과했다. 격리 Release bundle의 iOS native module 등록, 실기기 빌드·설치·launch 및 simulator의 RN TextInput→native `attach`도 관찰했다. 하지만 실제 iPhone에서 한글 software keyboard/marked range/원격 보류/selection/undo-redo는 관측하지 못했다. 직접 실행은 앱 화면 대신 잠금 화면이 캡처됐고 evidence 파일은 쓰이지 않았다. 실기기 XCTest는 UI test 초기화 전 `com.apple.sharing.authentication Code=12` 통신 timeout으로 실패했고, simulator XCTest는 Korean key 검색 이전에 임시 predicate 수정/번들 실행 오류로 실패했다. 따라서 P1a는 **미통과**이며 P2는 보류한다. 작업 중 확인한 native session의 caret anchor는 text-change notification에서만 갱신되어 caret-only selection 직후 원격 merge가 일어나면 stale할 가능성이 있어, 실기기 proof 전 별도 보완이 필요하다. 실행별 증거와 정리는 `.omo/evidence/p1a-physical-editor-result.md` 및 `.omo/evidence/p1a-simulator-ui-runner-result.md`에 남겼다. CKAsset 두 번째 네트워크 조건도 아직 측정하지 않았다.

#### 실행 현황 (2026-09-25)

- P1a Simulator gate는 Run35에서 통과했다. 실제 `UITextView`에 deterministic marked text를 주입하고 원격 append를 보류한 뒤 composition commit, local Undo, Redo를 순서대로 실행했다. 확정 뒤 `가기준 문장 [REMOTE-P1A]`, Undo 뒤 `기준 문장 [REMOTE-P1A]`, Redo 뒤 `가기준 문장 [REMOTE-P1A]`가 되었고, 원격 텍스트와 로컬 변경이 각각 보존됨을 확인했다. Run32–34에서는 잘못된 테스트 hook이 merge 직후 오래된 `UITextView` 텍스트를 다시 commit해 원격 append의 삭제 operation을 만든 것이 확인되어 hook의 불필요한 reconcile을 제거했다. 이후 Run35는 성공했다. Run32 당시의 추적 문서에는 최종 본문 해석 오류가 있었으며 `.omo/evidence/p1a-diagnostic-trace-run32.md`에서 정정했다. 재현 및 결과는 `.omo/evidence/p1a-simulator-result.md`에 기록한다.
- 이번 검증은 iOS Simulator에서의 deterministic marked-text 동작만 증명한다. 시뮬레이터 한글 software keyboard, 실제 iPhone 키보드, background CloudKit 알림 전달은 검증하지 않았다. 사용자의 기기 연결 해제 결정에 따라 이후 모든 iOS 테스트는 Simulator 전용으로 수행한다.
- P1a 통과 뒤 P2를 진행했고, P2 SQLite core gate는 2026-09-25에 통과했다. 상세 결과와 검증 한계는 `docs/sync/p2-sqlite-result.md`에 기록한다. CKAsset 두 번째 네트워크 조건은 아직 측정하지 않았다.

#### P2 SQLite 코어 결과 (2026-09-25)

- `ShuffleNoteSyncRepository`가 기존 SQLite 파일에 `sn_sync_*` additive tables를 만들고, scope별 Automerge 문서/텍스트 projection/generation/outbox/recovery/inbox/zone token을 저장한다. 로컬-only scope는 CloudKit outbox에서 제외한다.
- 단일 트랜잭션 local create/edit/delete, 안정 actor ID 재사용, 빈 문서와 영구 tombstone, exact-generation ACK, unsent edit recovery, inbox page+token atomic commit, account epoch 격리, malformed page 거부, 동일 page replay 검증을 구현했다. 검토 과정에서 동시 edit의 read-modify-write 원자성, exact remote payload의 중복 전송 방지, page token rewind 방지, duplicate create의 기존 CRDT 덮어쓰기 방지도 회귀 테스트로 잠갔다.
- 검증: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore` 17/17 통과; `swift build --package-path packages/ShuffleNoteSyncCore --triple arm64-apple-ios15.0-simulator --sdk .../iPhoneSimulator27.0.sdk` 통과; `git diff --check` 통과. iOS Release workspace도 iPhone 17 Pro Max Simulator에서 build 종료 코드 0, simulator install/launch 통과했다. 빌드 중 Expo/CloudKit Swift module-context warnings가 출력되어 별도 후속 관찰 대상으로 기록한다.
- 이 검증은 SQLite 코어와 시뮬레이터 빌드/실행만 증명한다. CloudKit 전송, 실제 iCloud 계정, app의 실제 iOS/macOS DB 경로 연결, 기기 간 수렴은 아직 통합되지 않았다. 앞으로 모든 iOS 테스트는 Simulator만 사용한다.

#### P3 CloudKit 전송 결과 (2026-09-25)

- `ShuffleNoteCloudKitClient`와 `ShuffleNoteSyncCoordinator`/scheduler를 추가했다. private DB의 V2 zone/record 형식, 안정적인 기존 ID 매핑, 계정/environment scope 확인, system fields 기반 CAS 저장, CKAsset hash 검증, 충돌 merge/retry, incremental pages, subscription hint, bounded retry를 구현했다.
- 수신 page에서는 유효 레코드와 malformed/unknown 레코드의 격리 자료 및 다음 토큰을 SQLite transaction 하나로 커밋한다. 격리 문서는 merge와 outbox에서 제외하며 독립 레코드는 계속 처리한다. change-token 만료는 해당 scope token만 지우고 full scan을 시작한다.
- 검증: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path packages/ShuffleNoteSyncCore` 30/30 통과; iOS 15 Simulator package target build 통과; macOS 13 package target build 통과; `git diff --check` 통과. Mac Release 앱 bundle build 및 iCloud Development entitlement 검사 통과. `/Applications/ShuffleNote.app` bundle을 새 로컬 빌드로 교체하고 코드 서명, bundle ID, 실행 프로세스를 확인했다.
- 실제 CloudKit 계정·private zone 송수신, push 전달, 두 앱 사이 수렴은 아직 검증하지 않았다. P4/P5가 실제 SQLite 경로와 editor/store를 연결하고 P6 signing/capability를 통합한 뒤 개발용 private zone smoke를 수행한다. 이후 iOS 검증은 사용자 요청대로 Simulator 전용이며 실기기 동작을 주장하지 않는다.

#### P4/P5 앱 연결 및 복구 확인 (2026-09-25)

- P4 iOS는 앱의 `Documents/SQLite/shufflenote.db` 안에 SyncCore 테이블을 만들고 로컬 변경을 CloudKit 계정 scope에 공급하도록 연결했다. iOS는 사용자 요청대로 iPhone 실기기 연결을 해제하고 이후 검증을 시뮬레이터 전용으로 제한한다.
- P4 후속 점검에서 구 SQLite `notes`/`deleted_notes` 변경과 SyncCore 커밋 사이의 종료 구간을 발견해 `sync_pending_notes` write-ahead journal을 추가했다. 앱 시작과 CloudKit reconcile 시작 시 저널을 로컬 SyncCore projection에 복구하고, 복구가 끝난 뒤 UI projection과 저널을 정리한다. 실제 schema 이름 `deleted_notes`와 다른 이름을 참조하던 복구 SQL도 바로잡았다.
- iPhone 17 Pro Max 시뮬레이터 Release 앱 재기동 스모크에서 편집 복구 후 `sync_pending_notes=0`, SyncCore live projection의 본문 일치를 확인했다. 합성 삭제 복구에서는 `notes` row가 제거되고 `deleted_notes` 및 SyncCore tombstone이 남으며 대기 저널은 지워지는 것을 확인했다. 이 테스트 문서는 시뮬레이터에만 만들었고 Mac/iPhone 사용자 자료는 사용하지 않았다.
- P5 macOS는 로컬 SyncCore scope를 오프라인/계정 확인 전의 본문 기준으로 사용하고 기존 `notes` projection 복구와 원격 tombstone 반영을 테스트한다. 전체 Mac XCTest 50개 통과, 시각 snapshot 1개는 환경 변수 미설정으로 의도적으로 제외했다.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash macos/scripts/build-app.sh`로 새 Mac 앱을 빌드하고 기존 `/Applications/ShuffleNote.app`을 종료한 뒤 번들만 교체했다. 코드 서명 검증 및 빌드/설치 실행 파일 SHA-256 일치 확인 후 앱을 재실행했다. 사용자 DB의 현재 inventory는 39개 notes, 40개 SyncCore documents, 44개 미승인 outbox 항목이다. 이 inventory는 보존 확인용 개수이며 본문을 읽거나 바꾸지 않았다.
- 재검증: SyncCore Swift 테스트 35개 통과, macOS XCTest 50개 통과(1 snapshot 의도적 제외), `npm run typecheck`, `npm run test:writing`, `npm run test:icloud-drive` 통과, iOS Debug/Release 시뮬레이터 빌드 통과.
- 미완료: 실제 CloudKit private DB 업로드/변경 알림/상대 앱 반영, iCloud 계정 전환 격리, signed entitlement 및 Production schema 검증, Drive/기존 CloudKit 데이터 이전, P8 양방향 수렴 증거, P9 기본 경로 전환.

#### P6 계정·서명 점검 중 (2026-09-25)

- iOS 앱 설정과 빌드된 Simulator `Info.plist`에 `UIBackgroundModes`의 `fetch` 및 `remote-notification`을 확인했다. 앱은 CloudKit 변경 알림을 JS remote-change 이벤트로 넘기고, 앱 foreground 경로와 활성 상태 보완 조회가 다시 조정한다. 원격 알림 delegate의 완료 결과를 `.noData`로 처리하므로 백그라운드에서 전체 CloudKit reconcile이 완료됐다고 주장하지 않는다.
- iOS 등록 API는 상수 성공 반환 대신 `UIApplication.shared.registerForRemoteNotifications()`를 main actor에서 요청한다. Simulator에서 API 연결/앱 기동까지만 확인했으며 APNs 실제 등록·전달은 증거가 아니다.
- 로컬 설치용 Mac 앱 서명에서 team/container/CloudKit Development entitlement와 `CloudDocuments`를 확인했다. Mac 앱 재빌드 후 `/Applications/ShuffleNote.app` 번들만 교체하고 코드 서명·실행 파일 해시 일치·재실행을 확인했다.
- 남은 P6: iOS 실기기 테스트는 진행하지 않는다. Apple 계정 로그인/전환, 실제 APNs와 private DB 권한, iOS 배포 서명, Production environment/schema, 양쪽 UI의 구체적인 계정/오프라인/업로드 대기 상태를 확인해야 한다. 이 항목은 P8 실 CloudKit 교환 전제라 아직 열려 있다.

P1의 개발용 CloudKit capability/profile/동일 container 연결과 Development private DB 양방향 CRDT POC는 완료했다. P6에서는 Production 환경 검증, 계정 전환, 상태 UI를 마무리한다. 현재 CKAsset 지연 표본은 단일 Mac Wi‑Fi 조건에서 얻었고 지속 편집 부하·배터리·다른 네트워크 상태는 측정하지 않았다.

P1에서 CRDT 연결/문자 인덱스/IME/최소 OS가 실패하거나 큰 asset을 5초 간격으로 보내는 비용이 과도하면 그 최소 재현과 측정치를 보고하고 계획을 수정한다. 실제 controlled-value 원격 append가 selection/undo를 깨뜨린 결과에 따라 P1a를 추가했다. 이 proof는 P4의 operation/session 계약을 SQLite보다 먼저 고정하기 위한 것이며, text 덮어쓰기나 OS 지원 축소로 우회하지 않는다. CKSyncEngine을 별도 추가해 두 엔진이 한 DB를 쓰게 하지 않는다.

#### P7 seed admission 보호 (2026-09-25, 부분 진행)

- SyncCore에 additive `sn_sync_seed_admissions` 원장을 추가했다. scope+문서 ID+원본 payload hash로 최초 admission을 원자 기록하며, 동일 해시 재실행은 멱등 처리한다. 이미 존재하는 문서에 다른 독립 seed를 일반 CRDT merge하지 않고 충돌로 거부한다. 기존/수신 tombstone은 live seed보다 우선한다.
- iOS와 Mac의 로컬→계정 scope 초기 복사 경로를 admission API로 바꾸고, Mac 충돌 시 CloudKit coordinator 진입 전에 명시적으로 멈추게 했다. 일반 `mergeDocument`는 공통 CRDT 이력이 생긴 이후의 동기화 경로로 유지한다.
- 모든 앱 CloudKit 네트워크 접근은 `ShuffleNoteSyncMigrationSafety.cloudSyncApproved` gate로 차단했다. 기존 Mac 앱의 `iCloudSyncEnabled` 설정은 켜져 있었고 실행 프로세스를 종료해 추가 전송 가능성을 멈췄다. 설정값이나 문서 내용은 변경하지 않았다. 이전 프로세스에서 이미 전송된 내역이 있는지는 확인되지 않았으므로 미확인 상태로 둔다.
- `seedPending`에 최초 원본과 Automerge bytes/projection/state를 보존하고, 순서가 있는 `sn_sync_edit_journal`에 seed/편집/삭제/remote-apply snapshot을 남긴다. replay는 현재 generation이 더 최신이면 되감지 않으며, 같은 충돌 source 재시도는 recovery 복사본을 중복 생성하지 않는다. CloudKit transport는 `seedSourceHash`와 Automerge의 실제 binary change heads를 저장/복원하고 비정상 형식은 거부한다. 아직 이 heads가 서버 payload의 CRDT 이력에 포함되는지 검사하거나 승자 head를 기준으로 후속 journal을 재생하는 admission protocol은 없다.
- `sn_sync_migration_runs`/`sn_sync_migration_items`에 source fingerprint, 문서별 hash/tombstone, 상태, 시도 횟수, 실패/재시도 시간과 상태 전환 시각을 저장하는 restartable ledger API를 추가했다. 같은 migration ID의 fingerprint 변경은 거부하며, `importing`/`completed` 상태 전환에는 명시적 authorization value가 필요하다. 이 API는 아직 importer에 연결되지 않았고 synthetic SQLite 이외의 경로에서는 호출하지 않았다.
- `ShuffleNoteSyncMigrationInventory`가 source kind와 정렬된 문서 ID/hash/tombstone을 length-prefixed canonical encoding으로 묶고 SHA-256 fingerprint를 계산한다. 빈 식별자, duplicate ID, malformed hash를 거부하며, ledger 시작 API는 이 검증된 객체만 받아 fingerprint와 item rows를 함께 기록한다. 임의 fingerprint와 별도 item 목록이 서로 어긋나는 호출 경로를 제거했다.
- Mac `MigrationInventoryService`는 입력된 local SQLite note/tombstone snapshot과 Drive Markdown 디렉터리를 읽기만 해 source별 inventory와 본문 없는 exact/missing/conflict/deletion 분류를 만든다. local 전체 필드와 deletion metadata, Drive 원본 bytes를 해시한다. malformed Markdown, filename/frontmatter ID 불일치, 중복 ID, 읽기 오류와 iCloud Drive 미-hydrated 항목은 inventory를 불완전 처리한다. 합성 임시 파일 테스트만 실행했으며, 실제 사용자 DB/Drive를 읽거나 ledger에 기록하지 않았다. Legacy CloudKit zone 인벤토리는 별도로 남았다.
- 합성 SQLite에서 seed create/retry, 다른 원본 충돌 보존, tombstone 우선, conflict retry idempotency, 더 최신 merge 이후 replay 보호, migration ledger 재개/fingerprint/승인 gate/rollback, canonical inventory order/hash/validation, CloudKit metadata roundtrip/형식을 검증했다. SyncCore 56개 통과, macOS 58개 중 visual snapshot 1개 의도 제외 통과. `npm run typecheck`, `npm run test:icloud-drive`는 이 변경 세트에서 재실행하지 않았다. 최신 변경 포함 iPhone 17 Pro Max Simulator Release build/install/launch를 통과했고, 이후 iOS 테스트는 시뮬레이터만 사용한다.
- `macos/scripts/build-app.sh`로 iCloud Development entitlement가 포함된 Mac Release 앱을 만들고 `/Applications/ShuffleNote.app` 번들만 교체했다. 서명 검증과 빌드/설치 실행 파일 SHA-256 일치를 확인하고 다시 실행했다. 설치 후 read-only SQLite 확인은 `integrity_check=ok`, notes 39, deleted_notes 0, SyncCore documents 40, unacked outbox 44, recovery 0이었다. Migration ledger에 사용자 자료를 기록하거나 CloudKit을 호출하지 않았다.
- Settings에 수동 “이전 자료 점검” 버튼을 연결했다(`37a3344`). `NoteStore`의 로컬 snapshot과 iCloud Drive Notes 위치를 읽어 분류 개수와 blocker만 표시하며, 본문은 노출하지 않고 inventory가 불완전하면 이를 명시한다. 자동 실행, migration ledger 기록, import, CloudKit 호출은 하지 않는다. synthetic scanner 테스트를 포함한 전체 macOS 테스트는 58개 통과, visual snapshot 1개 의도 제외였다. 최신 Release 앱을 `/Applications/ShuffleNote.app`으로 설치하고 서명·Development entitlement·바이너리 SHA-256·재실행을 확인했으며 DB `integrity_check=ok`였다. Mac 잠금 상태 때문에 Settings UI의 시각 확인은 남아 있고, 실제 사용자 자료 점검도 수행하지 않았다. 이전 앱 bundle은 복구할 수 있도록 휴지통으로 옮겼다.
- iOS `localSQLiteInventory(databaseName)` API를 추가했다(`dda5209`, snapshot 일관성 보강 `df54407`). 호출될 때만 기존 DB를 read-only 모드로 열고 하나의 read transaction에서 `notes`/`deleted_notes`를 읽는다. 경로 탈출·빈/중복/충돌 행은 거부하며, 전체 legacy 필드를 사용해 canonical fingerprint를 만들고 본문이나 ID 없이 fingerprint/count/completeness만 반환한다. 합성 SyncCore 테스트 5개 통과, `npm run typecheck` 통과, iPhone 17 Pro Max Simulator Release build/install/launch 통과(PID 72278). native API 자체는 앱에서 호출하지 않았고, 실제 설치 앱 DB는 읽지 않았다. 물리 iPhone은 사용하지 않았다.
- iOS Settings에 수동 “이전 자료 점검” 액션을 연결했다(`77d3cd8`). 사용자가 눌렀을 때만 iOS 로컬 SQLite inventory API를 호출하며 상태와 문서/삭제 수만 보여준다. fingerprint, 본문, ID, 오류 세부 정보는 UI에 노출하지 않는다. 비 iOS에서는 native API를 호출하지 않고 불가 상태를 표시한다. ko/en 번역 및 synthetic source-contract 테스트 3개를 추가했다. `npm run typecheck`와 세 가지 UI wiring/privacy/localization 테스트를 통과했다. 최신 iOS 변경 포함 Release Simulator build/install/launch를 통과했다(PID 80171). 이 확인에서는 inventory 버튼을 누르지 않아 native API가 실행되지 않았고 시뮬레이터 DB도 읽지 않았다. 이후 iOS 기능 검증은 계속 Simulator 전용이다.
- `LegacyCloudKitMigrationInventorySource`와 주입 가능한 `CloudKitLegacyInventoryClient`를 추가했다(`8659f48`). 기존 `ShuffleNoteZone/Note`만 조회하고 zone/subscription 생성, import, ledger write, sync-gate 변경은 하지 않는다. 계정 환경 미설정·계정 사용 불가·권한 거부·zone 부재·존재하는 빈 zone을 구분하고 페이지네이션, 논리 `isDeleted` 표시, 중복/형식 오류 blocker 및 본문/원본 ID를 숨긴 safe summary를 처리한다. 기존 CloudKit 서비스에 쓰기 동작이 섞여 있어 재사용하지 않는다. 합성 fake-client 테스트 6개 통과, 전체 macOS 테스트 64개 통과(visual snapshot 1개 설정 부재로 skip), Development entitlement 로컬 앱 빌드/서명 확인 후 `/Applications/ShuffleNote.app` 교체 및 재실행을 확인했다. 실제 CloudKit 호출은 하지 않았고, Settings나 ledger에 연결하지 않았다. legacy 구현이 물리 삭제를 사용한 경우 사라진 레코드만으로 tombstone을 추정하지 않는다.
- Mac 설정의 수동 인벤토리 보고서에 legacy CloudKit 조회를 연결했다(`6d8fe8e`). Development/Production 선택은 명시적이며, 실행 중 앱의 서명 entitlement와 선택이 다르면 CloudKit client에 0회 호출한다. 버튼을 누른 경우에만 계정/zone/page를 읽고, UI에는 집계 수와 고정된 상태 문구만 보여준다. 처리 중 환경 변경/재호출은 잠근다. 합성 adapter 테스트 포함 macOS 전체 67개 통과(기존 visual snapshot 1개 skip). 실제 계정과 버튼은 실행하지 않았다. 같은 Release 앱을 `/Applications/ShuffleNote.app`에 설치·재실행하고 Development 서명 entitlement와 executable UUID 일치를 확인했다.
- 사용자의 명시 요청에 따라 iPhone 16에도 `Release-iphoneos/ShuffleNote.app`을 설치하고 bundle ID `com.whitehander.shufflenote`로 실행했다. `devicectl` 설치 및 앱 실행은 성공했다. 이는 배포 설치 확인만이며, 실기기에서 UI 조작/동기화/CloudKit/inventory 버튼은 테스트하지 않았다. 실기기 기능 검증은 이후에도 하지 않고 Simulator를 사용한다.
- 로컬 Mac DB online backup을 만들고 integrity check를 통과시켰다. 비교 당시 DB에는 notes 39개, deleted_notes 0개, SyncCore documents 40개, 미승인 outbox 44개, recovery 0개가 있었다. iCloud Drive의 Markdown 39개를 본문 없이 SHA-256 manifest로 비교해 37개 일치와 2개 충돌(로컬 본문이 비어 있고 Drive 본문은 존재)을 확인했다. 시각 갱신 시각만으로 승자를 선택하지 않았고 어떤 데이터도 쓰거나 병합하지 않았다. 개인정보가 있는 backup/manifest는 앱 컨테이너의 `MigrationBackups` 아래에 보관하고 저장소에는 넣지 않았다. iPhone DB 및 기존 CloudKit zone은 이번 read-only inventory에서 다루지 못했다.
- **P7 미완료:** Mac 설정의 수동 “이전 자료 점검”은 로컬 SQLite, iCloud Drive, 선택한 Development/Production legacy CloudKit zone을 읽고 집계/상태 요약을 보여줄 수 있다. iOS Settings는 사용자의 버튼 입력으로만 기존 SQLite를 read-only 검사한다. 실제 CloudKit 조회는 아직 하지 않았고, 세 source의 inventory를 공통 restartable ledger 및 body-free dry-run report에 묶는 작업도 남았다. 다음은 로컬/Drive/CloudKit source completeness와 environment/account scope를 보존하는 보고·ledger 통합이다. 이후 per-item importer, CloudKit payload와 seed heads의 CRDT history 검증, 승자 기준 journal replay, 패자 원본+journal recovery, 별도 승인 UI를 완성해야 한다. 현재 gate는 열면 안 된다. 실제 사용자 자료 이전은 전체 dry run을 먼저 제시하고 별도 승인을 받은 뒤에만 한다.

### 단계별 인계 문구

> 이 계획의 Pn만 Luna 모델로 구현한다. 지정된 파일을 소유하고 공유 저장소의 다른 작업을 되돌리지 않는다. 시작 시 AGENTS.md/Git 상태/선행 단계 증거를 확인한다. 자체 서버·외부 로그인·Firebase·WebSocket은 추가하지 않는다. 성공 기준 테스트와 diff를 확인하고 집중 커밋을 남긴다. 결과에 변경 파일, 커밋, 실행 명령/종료 코드, 증거, 미검증/차단 항목을 기록한다. push/PR/release/실데이터 삭제는 별도 승인 범위다. 빌드나 모의 테스트 통과를 실제 iCloud 양방향 수렴으로 표현하지 않는다.

## 10. 필수 검증표

양방향 항목은 폰→맥, 맥→폰을 각각 실행한다. 최소 OS와 계정/environment가 동일하다는 전제도 기록한다.

| 시나리오 | 통과 조건 |
|---|---|
| 새 문서/문자 앞·중간·끝 삽입/선택 대체/부분 삭제 | 같은 ID와 정확한 본문으로 자동 수렴 |
| 전체 비우기/공백만 남기기 | 빈 내용 그대로 반영, 문서 삭제나 이전 본문 복원 없음 |
| 양쪽 동시 편집/같은 위치 수정/서로 다른 필드 변경 | 공통 fixture 기대 상태로 수렴, 변경 조용한 유실 없음 |
| 한글 조합/일본어/가족 이모지/결합문자/붙여넣기/목록 | 깨진 문자/조합 취소/커서 점프 없음, 최종 본문 일치 |
| undo/redo와 원격 편집 | 자신의 변경만 되돌리고 상대 변경 보존 |
| 문서 삭제/상대가 입력 중/양쪽 삭제 | 삭제 우선, 미전송 내용 recovery, draft 재저장으로 부활하지 않음 |
| 양쪽 오프라인 수정→재연결 | 모든 내용 병합, outbox 정상 해소 |
| 삭제 후 장기 오프라인 기기/오래된 백업 합류 | tombstone을 받아 부활하지 않음 |
| CloudKit save 성공 뒤 응답 유실/중복 송수신 | 중복 글자/문서/좋아요 없음 |
| 조회 도중 저장/응답 직전 추가 입력 | 늦은 응답이 최신 generation을 덮거나 ACK하지 않음 |
| asset 다운로드/디스크 commit 실패 | token이 자료를 건너뛰지 않음, 재시작 후 복구 |
| token 저장 직후 적용 전 강제 종료 | durable inbox에서 누락 없이 재적용 |
| 일부 레코드 실패/지원하지 않는 schema | 나머지 처리 지속, 문제 문서 원본 격리, 거짓 전체 완료 없음 |
| push 미수신/여러 변경의 알림 합쳐짐 | 활성 앱의 증분 조회로 누락 없이 회수 |
| token 만료/full scan 중 수정/삭제 | outbox 보존, 정확한 tombstone 회수, 중간 snapshot으로 삭제 추론 금지 |
| userDeletedZone/unknownItem | 자동 재생성·전체 재업로드 없이 복구 가능 상태 |
| 요청 제한/retryAfter/공간 부족 | 과도한 재시도 없음, 로컬 기록 보존, 적절한 안내 |
| 앱 잠금/백그라운드/강제 종료/Mac 절전 복귀 | 로컬 편집 보존, 복귀 즉시 따라잡기 예약 |
| iCloud 비로그인/일시 인증 오류/A→B→A | 로컬 사용 유지, 다른 계정으로 데이터·token 유출 없음 |
| 같은 Apple 계정이나 Development/Production 불일치 | 미동기화 원인 진단 가능, ‘완료’ 오표시 없음 |
| migration 동시 최초 create/다른 원본/중단 재개 | 중복 본문/문서 없음, 모든 원본 보존 |
| Mac 본창+빠른 입력창+폰 | 세 편집 화면 동일 수렴, 오래된 draft 재저장 없음 |

### 지연·용량 검증

- 각 방향 편집 묶음 100회, 생성/삭제 각 30회. 동일 Wi-Fi와 별도 인터넷 연결, push 허용/누락을 나눠 p50/p95/최대 지연을 기록한다.
- 1KB/10KB/100KB 본문과 연속 편집 30분, 문서 1,000개 첫 가져오기, 축적된 CRDT 이력이 큰 문서를 포함한다. CKAsset 크기, 업/다운로드 bytes, 요청 수, 배터리/메모리, rate-limit 발생을 함께 기록한다.
- 최신 plain text로 새 CRDT를 만들어 이력을 강제로 압축하지 않는다. 라이브러리의 이력 보존 저장 형식을 사용한다. 오래된 기기 병합을 보장하지 못하는 GC는 v1에서 제외한다.
- 초기 정상 온라인 목표 p95 30초를 못 맞추면 송신 예약/CloudKit 처리/push 수신/보완 조회/화면 반영을 분리해 원인을 기록한다. Apple 서비스 지연도 별도로 표시한다.
- 서로 다른 기기의 wall clock 차이를 그대로 지연으로 계산하지 않는다. 두 화면 영상 또는 오차 범위를 기록한 시계 보정 방법을 사용한다.

## 11. 후속 실행할 검증과 완료 기준

이번 계획 작성에서는 앱 테스트/빌드/설치/CloudKit 쓰기를 하지 않는다. 기존 AGENTS.md의 ‘테스트 없음’ 문구와 달리 현재 아래 스크립트와 Swift 테스트가 존재한다.

```sh
npm run typecheck
npm run test:writing
npm run test:icloud-drive
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos
npm run macos:build
npx expo-doctor
```

신설 코어는 `swift test --package-path packages/ShuffleNoteSyncCore`로 검증하도록 구성한다. 테스트용 CloudKit port는 계정 전환, token, asset, CAS 충돌/부분 실패를 주입할 수 있어야 한다. `CloudNoteSyncTests`, `CloudSyncControllerTests`, `NoteStoreCloudSyncTests`, `QuickInputControllerTests`, `MarkdownListEditingTests`와 기존 writing/Drive 테스트를 새 의미에 맞게 확장한다. 존재하지 않는 `npm test`를 완료 조건으로 사용하지 않는다.

사용자의 지시에 따라 이후 iOS 검증은 iPhone 실기기가 아니라 iOS Simulator에서만 한다. Release Simulator 빌드·설치·실행 결과는 실기기의 keyboard, background push, iCloud behavior 증거와 구분한다. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`를 사용하고 EAS는 사용하지 않는다. Mac은 실제 signed local app으로 실행하며 Swift 테스트 성공을 iCloud entitlement 검증으로 대신하지 않는다.

완료는 기능 테스트, signed Mac 빌드/실행, iOS Simulator 빌드/실행, 승인된 합성 자료의 양방향 CloudKit 교환·입력·빈 본문·삭제·오프라인 복구, 데이터 이전 리허설까지 통과했을 때다. iPhone 실기기 검증은 사용자의 지시에 따라 범위에서 제외하며, Simulator 결과를 실기기 검증으로 표현하지 않는다. Production schema/profile 검증이 미완료면 ‘개발 환경 검증 완료/운영 전환 대기’로 남긴다. 어떤 경우에도 소스 변경만으로 양방향 동기화 완료라고 보고하지 않는다.

## 12. 공식 근거와 검증 한계

- [Drafts iCloud Sync](https://docs.getdrafts.com/docs/settings/sync): 파일 대신 CloudKit, 같은 사용자 iCloud 계정 이용. 이 문서는 Drafts의 내부 엔진을 재현한다고 주장하지 않는다.
- [Apple private database sync 샘플](https://github.com/apple/sample-cloudkit-privatedb-sync): zone 구독/알림과 change token 기반 동기화 예제.
- [CloudKit 조건부 저장](https://developer.apple.com/documentation/cloudkit/ckmodifyrecordsoperation/recordsavepolicy/ifserverrecordunchanged): record changeTag가 일치할 때만 저장.
- [CloudKit 충돌 시 서버 레코드](https://developer.apple.com/documentation/cloudkit/ckerror/serverrecord): 최신 레코드를 사용한 충돌 해결.
- [CloudKit zone 구독](https://developer.apple.com/documentation/cloudkit/ckrecordzonesubscription): 알림은 합쳐질 수 있어 개별 변경 자체로 간주하지 않음.
- [Apple CKSyncEngine 샘플](https://github.com/apple/sample-cloudkit-sync-engine): API 지원 OS와 사용 예제. 설치된 CloudKit SDK 헤더에서도 iOS 17/macOS 14 availability를 확인했다.
- [CKRecord](https://developer.apple.com/documentation/cloudkit/ckrecord), [CKAsset](https://developer.apple.com/documentation/cloudkit/ckasset): 레코드/큰 데이터 asset 저장. 실제 payload 한도·파일 수명·다운로드 실패 동작은 P1/P3에서 검증한다.
- [CloudKit 재시도 지연](https://developer.apple.com/documentation/cloudkit/ckerror/2299866-retryafterseconds): 서비스가 제시한 재시도 대기 반영.
- [Apple 백그라운드 알림](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app): 백그라운드 전달은 보장되지 않음.
- [Automerge Swift](https://github.com/automerge/automerge-swift), [문서/저장 형식 개념](https://automerge.org/docs/reference/concepts/): 네트워크와 분리된 로컬 CRDT 구현을 Apple 클라이언트에서 사용.

확인 완료: 현재 소스 경로, 기존 CloudKit 코드의 위험, 로컬 SDK availability, 공식 문서. 미실행: 라이브러리 실제 연결, CloudKit 권한/계정 접근, asset 비용, 지연 측정, 테스트·빌드·실데이터 이전. schema/스케줄/불변식/작업 순서는 프로젝트에 제안하는 설계이며 Apple이나 Drafts가 제공하는 성능 보장이 아니다.
