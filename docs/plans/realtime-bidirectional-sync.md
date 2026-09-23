# 폰–맥 실시간 양방향 동기화 전환 계획

- 작성일: 2026-09-23
- 조사 기준: `4a8dcf4`, 작업 시작 시 Git 변경 없음
- 상태: **계획만 작성. 구현·의존성 설치·서버 생성·배포·실기기 변경은 실행하지 않음.**
- 후속 구현 담당: Luna 모델 에이전트. 아래 단계를 순서대로 실행하며 각 단계의 증거를 남긴다.
- 목표: 문서 생성, 본문 문자 추가/수정/삭제, 본문 전체 비우기, 문서 삭제가 iPhone과 Mac 사이에 빠르고 일관되게 반영된다. Markdown은 내보내기 용도로 유지할 수 있으나 동기화 원본일 필요는 없다.

## 1. 결론과 선택

**Automerge CRDT + 인증된 WebSocket 서버 + 로컬 SQLite 영속 저장**을 권장한다. CRDT는 양쪽의 문자 편집 이력을 병합하는 방식이다. 단순히 더 늦게 저장한 문서 전체로 덮어쓰지 않는다.

iOS는 기존 Expo 네이티브 모듈 경로를 확장하고 macOS는 Swift 코드에서 동일한 Swift 동기화 코어를 사용한다. UI 프레임워크를 바꾸거나 에디터 전체를 웹으로 옮기지 않는다. 서버는 TypeScript/Node와 PostgreSQL을 기본안으로 한다. 동기화 포맷은 Automerge 바이너리이며, Markdown 파일은 실시간 전송 경로에서 분리한다.

이 안에는 새 라이브러리, 서버 운영, 동일 사용자 식별을 위한 로그인, 개인정보 안내 변경이 필요하다. 현재 설치된 의존성만으로는 문자 단위 충돌 병합과 지속 연결 서버를 제공할 수 없어 추가를 제안한다. **현재 이 문서는 그 도입을 실행하거나 승인한 것으로 간주하지 않는다.** 후속 구현 승인 시 로컬 구현 범위를 정하고, 실제 호스팅·비용·Apple 로그인 설정·외부 배포는 구체적인 산출물 검토 후 별도로 확정한다.

### 비교

| 방식 | 입력 직후 반영 | 같은 문서 동시 편집 | 삭제/오프라인 | 판단 |
|---|---|---|---|---|
| iCloud Drive 주기 단축 | 파일 업로드·다운로드 일정에 계속 의존 | 현재 전체 문서 비교로는 편집 유실 가능 | 별도 삭제 기록 필요 | 근본 대안으로 부적합 |
| CloudKit + CKSyncEngine | 자동 실행은 시스템 스케줄러에 의존; 명시적 요청은 가능 | 문자 병합은 별도 구현 필요 | Apple 생태계와 잘 맞지만 복구 설계 필요 | 서버를 원하지 않을 때 차선책. 동일 실시간 목표를 약속하지 않음 |
| Firestore 등 실시간 DB에 본문 전체 저장 | 실시간 리스너 사용 가능 | 최종 쓰기 우선만으로 동시 편집 보존 불가 | 삭제·재시도 정책 필요 | 전송 수단만 바꾸는 것으로 부족 |
| Yjs + WebSocket | 목표에 적합 | 문자 CRDT 지원 | 영속 저장·삭제 계약 필요 | 좋은 대안이나 현재 Swift Mac에 별도 런타임/바인딩 필요 |
| **Automerge + WebSocket** | **활성 연결 중 빠른 변경 전송** | **동일 CRDT 엔진으로 병합** | **영속 큐·삭제 원장 추가** | **현재 Apple 네이티브 구성에 맞는 권장안** |

위 판단은 제품 적합성에 대한 설계 판단이다. 아직 이 프로젝트에서 라이브러리 연결이나 성능을 실증하지 않았다. Automerge 공식 Swift 바인딩은 Apple 네이티브 앱과 다른 언어 구현 사이의 협업을 지원한다. CloudKit 자동 동기화의 스케줄러 의존, Firestore의 동일 문서 오프라인 충돌 정책, Yjs의 변경 병합 특성은 [공식 출처](#10-공식-출처)에서 확인했다.

## 2. 현재 코드에서 확인한 문제

실제 실행 지연을 측정한 결과가 아니라 소스에서 확인한 구조와 그 영향이다.

| 확인한 파일/심볼 | 현재 동작 | 영향 |
|---|---|---|
| `macos/Sources/ShuffleNoteMac/CloudSyncController.swift`, `syncInterval`, 로컬 변경 구독 | 10초 타이머. 로컬 변경은 `ensureTimer()`만 호출 | 변경 직후 업로드하지 않음 |
| `macos/Sources/ShuffleNoteMac/Views.swift`, `scheduleAutosave()` | 1초 뒤 저장, 연속 입력 시 이전 예약 취소 | 로컬 편집과 동기화 시작 시점이 분리됨 |
| `src/features/writing/useWritingDraft.ts`, `handleChangeText()` | 입력 시 `persistDraft()` 호출 | iOS 문제를 자동 저장 설정 600초 때문으로 오진하면 안 됨 |
| `src/store/useNotesStore.ts`, `syncWithCloud()` | 전체 notes/삭제 목록 전달, 진행 중 요청은 다음 루프로 합침 | 문자 단위 전송과 별개이며 전체 스냅샷 작업 반복 |
| `modules/shufflenote-cloud-kit/ios/ShuffleNoteCloudKitModule.swift` | 실제 저장소는 `ShuffleNoteICloudDriveStore`; 원격 알림 등록은 성공 반환만, 이벤트는 앱 활성화에서 발생 | 이름과 달리 실제 CloudKit 원격 변경 구독이 아님 |
| `macos/Sources/ShuffleNoteMac/CloudDriveNoteSyncService.swift` | 파일 삭제 후 merge에 `remoteDeletedNoteIDs: []` 전달 | 다른 기기의 삭제 의도를 전달할 원장 없음 |
| `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift` | `.md` 삭제, 결과의 `deletedNoteIDs`는 빈 배열 | 상대의 남은 로컬 문서가 파일을 다시 만들 수 있음 |
| `CloudNoteSyncModels.swift`, iOS `ShuffleNoteICloudDriveStore.swift` | `updatedAt`이 큰 문서 전체 선택 | 동시 편집·기기 시계 차이·같은 시각의 다른 본문을 올바르게 병합하지 못함 |
| `src/services/iCloudDriveCore.ts`, Mac `syncableSnapshots()` | 공백/빈 본문 제외 | 기존 문서 내용을 모두 지운 변경이 상대에게 전달되지 않을 수 있음 |
| `useWritingDraft.ts`, 편집 문서 로딩 effect | 같은 `editingNoteId`는 다시 로딩하지 않음 | DB 변경만으로 열려 있는 에디터가 갱신되지 않음 |
| Mac `refreshDraftFromStoreIfSafe()` | 로컬 자동 저장 대기 중 원격 본문 반영 안 함 | 양쪽 입력 중에는 단순 뷰 새로고침으로 해결 불가 |

기존 삭제 마커 보호와 `updatedAt` 기반 SQLite 갱신 가드는 일부 재등장/덮어쓰기를 막는다. 그러나 원격 삭제 전달, 문자 병합, 열린 에디터 갱신을 대신하지 않는다. 저장소에 남은 `CloudKitNoteSyncService.swift`는 현재 Mac 기본 서비스가 아니다.

## 3. 동작 계약과 검증 목표

### 실시간의 범위

- 두 앱이 실행 중이며 네트워크와 인증 연결이 정상인 경우를 실시간 목표 대상으로 한다.
- 초기 목표: 입력 확정부터 상대 에디터 표시까지 p95 500ms 이하, p99 1초 이하. 문서 생성·삭제도 같은 목표. **측정할 목표이지 현시점 보장값이 아니다.**
- 전송은 입력마다 로컬 기록 후 짧은 묶음 전송(초기 50ms, 연속 입력 중 최대 100ms 대기)한다. 타이핑이 끝날 때까지 계속 미루는 debounce를 사용하지 않는다.
- 오프라인에는 로컬 편집을 계속 허용한다. 연결 복구 후 누락 변경을 병합한다. 100KB 이하 문서 10개/대기 편집 1,000개 기준 복구 p95 3초를 초기 목표로 측정한다.
- iOS 백그라운드·강제 종료·Mac 절전 중 상시 실시간 수신은 보장하지 않는다. 복귀 즉시 재연결/따라잡기를 수행한다. silent push는 추후 보조 수단이며 정확성의 전제조건으로 두지 않는다.
- 삭제·편집은 상대 기기에서 아직 받지 못한 동안 일시적으로 다르게 보일 수 있지만 재연결 후 반드시 동일 상태로 수렴해야 한다.

### 사용자 동작 의미

1. 본문 전체 비우기: 기존 문서 ID를 유지하고 빈 문자열을 동기화한다. 문서 삭제로 바꾸지 않는다.
2. 문서 삭제: 문서 ID에 대한 영구 삭제 표식(tombstone)을 기록한다. 같은 ID의 늦은 편집으로 되살리지 않는다.
3. 삭제와 동시 편집: 삭제 우선. 미전송 편집은 별도 로컬 복구 기록에 보존하고 자동으로 새 문서를 만들지 않는다. 사용자가 복구하면 새 ID의 문서가 된다.
4. 같은 위치 동시 삽입/수정: CRDT가 정한 순서로 수렴한다. 의도상 모호한 동시 문장 수정까지 자동으로 자연스럽게 해결한다고 약속하지 않는다. 변경 이력은 복구 가능하게 남긴다.
5. 빈 새 화면: 아직 입력하지 않은 임시 에디터는 문서로 업로드하지 않는다. 첫 입력에서 한 번 ID를 발급하고, 이후 비우더라도 같은 ID를 유지한다. Mac 삭제 후 만드는 빈 자리도 구분한다.
6. 좋아요: 기존 증감 의미를 유지하는 CRDT counter를 사용한다. 위치는 위도/경도를 한 쌍의 필드로 취급하고 본문 수정과 독립 병합한다. 생성일·기존 ID 보존, 수정일은 표시용이다. 기기 시각으로 본문 우선순위를 결정하지 않는다.
7. 문자 수/단어 수는 병합된 본문에서 계산한다. 한국어·이모지에 대한 공통 계산 규칙을 fixture로 고정한다. Mac 창 위치 등 기기 전용 설정은 동기화하지 않는다.
8. 로그아웃/계정 전환은 로컬 기록을 삭제하지 않는다. 계정별 저장/전송 범위를 격리하고, 기존 비로그인 문서 연결은 명시적 가져오기 단계로 처리한다.

## 4. 권장 구조와 반드시 지킬 불변식

```text
iPhone 편집기 → Expo 브리지 ─┐
                            ├→ 각 기기의 공통 Swift SyncCore
Mac 본문/빠른 입력 편집기 ──┘    ├→ 로컬 SQLite: CRDT + notes + 송신 대기 기록
                                └↔ 인증 WebSocket ↔ 서버 영속 저장 ↔ 상대 기기
                                              PostgreSQL
```

### 4.1 공통 코어와 로컬 저장

- 신설 예정: `packages/ShuffleNoteSyncCore/` Swift 패키지. 문서 CRDT, 편집 세션, SQLite repository, 송신 큐, 수신 적용, 삭제 처리, 연결 상태를 담당한다.
- `Automerge` Swift 버전을 양 플랫폼에서 고정한다. 서버 `@automerge/automerge`와 호환 fixture를 교환해 검증한다. 최신 버전이라는 이유만으로 자동 선택하지 않는다.
- macOS는 SPM으로 연결. iOS는 Expo 네이티브 모듈에서 코어를 호출한다. SPM/XCFramework와 CocoaPods 연결은 **P1 선행 검증**이며, 무시된 `ios/` 생성물만 수동 수정하는 방식은 금지한다. 재생성 가능한 config plugin 또는 버전/체크섬이 고정된 로컬 pod/XCFramework 통합을 P1에서 하나로 확정한다.
- 현재 각 플랫폼의 SQLite에 `sync_documents`, `sync_outbox`, `sync_receipts`, `sync_tombstones`, `sync_account_state`, `sync_recovery`, `sync_migrations`를 추가한다. 상세 DDL은 P0 산출물이다.
- 문서 키는 `(accountScope, noteId, generation)`; 기존 ID를 유지하고 generation은 최초 1로 시작한다. 삭제한 ID는 재사용하지 않는다.
- 기존 `notes.id` 단독 primary key와 조회 조건도 계정 scope를 포함하도록 이전한다. 계정 격리를 새 sync 테이블에만 적용하고 기존 화면 조회에서 계정 데이터를 섞지 않는다. 비로그인 자료에는 별도 local scope를 둔다.
- `sync_documents`에는 CRDT 바이너리/heads/schemaVersion/localGeneration을 저장한다. `notes`는 화면·검색용 projection이다.
- 한 문서 변경에 대해 **CRDT 상태 + notes projection + outbox 또는 수신 receipt를 같은 SQLite 트랜잭션**으로 저장한다. 네이티브 repository가 문서 쓰기 단일 소유자다. iOS에서 실제 expo-sqlite DB 경로를 전달하고 WAL/busy timeout/스키마 버전을 조정한다. 다른 DB 파일을 실수로 여는 것을 경로·재시작 테스트로 막는다.
- 기존 TypeScript/NoteStore의 notes 직접 쓰기는 새 repository를 거치도록 변경한다. preferences 등 비문서 기능은 유지한다. 비동기 브리지 전환으로 생기는 늦은 응답은 `sessionId/clientEditSeq/localGeneration`으로 막는다.
- UI는 입력을 즉시 표시하되 DB 저장 성공 전에는 ‘저장됨’으로 표시하지 않는다. 디스크 부족·쓰기 실패는 큐를 지우지 않고 복구 가능한 오류로 남긴다.
- actor ID는 기기 설치별로 고유하게 만들고 저장한다. 백업 복원/복제 기기에 같은 actor와 sequence를 재사용하지 않는다.
- P1/P2에서 복원 기기 식별과 새 actor 발급을 검증하고, P3에서 같은 actor/sequence에 다른 change hash가 들어오는 경우를 탐지한다. 기존 미전송 변경은 원래 ID로 재전송하고 새 입력만 새 actor를 사용한다. 이미 충돌한 이력은 격리·복구하며 임의로 sequence를 다시 매겨 적용하지 않는다.

### 4.2 에디터 연결: 전체 문자열 교체 금지

- 한 문서당 공유 편집 세션을 둔다. Mac 본창과 빠른 입력창도 같은 CRDT 문서를 사용한다.
- UI 이벤트에는 `noteId`, `sessionId`, `clientEditSeq`, `baseHeads`, `UTF-16 range`, `insertedText`가 포함된다. 입력 이벤트가 전체 문자열만 주는 경우 **해당 UI가 보았던 기준 텍스트**와 비교해 편집 범위를 만든다.
- 그 사이 원격 변경이 들어왔다면 이전 heads에서 만든 편집을 CRDT 변경으로 변환한 뒤 최신 문서와 병합한다. 최신 원격 본문에 낡은 UI 문자열을 그대로 `updateText()` 하는 것은 금지한다.
- `origin=local/remote/migration`을 구분한다. 원격 projection 이벤트가 로컬 편집 이벤트를 재발행하지 않아야 한다.
- 커서와 선택 영역은 CRDT cursor/anchor로 추적하고 화면의 UTF-16 범위로 변환한다. JS 길이·Swift Character 개수·Automerge 인덱스를 혼용하지 않는다.
- 한글/일본어 IME 조합 중 원격 텍스트를 강제 설정하지 않는다. 조합 상태/범위를 기록하고, 원격 변경은 코어에 수신·저장한 뒤 에디터 적용을 조합 완료까지 보류한다. 조합 결과는 시작 heads를 기준으로 병합한다.
- 현재 React Native `TextInput`만으로 조합 정보를 충분히 얻을 수 있는지 P1에서 확인한다. 부족하면 기존 에디터 외형을 유지하는 작은 `UITextView` 네이티브 어댑터를 추가해 `markedTextRange`와 교체 범위를 노출한다. 조합 중 화면 덮어쓰기로 우회하지 않는다.
- 입력 중 NFC 전체 정규화를 반복하지 않는다. 원문·CRDT 위치를 유지하고, 가져오기 때의 정규화 여부는 원본 백업과 함께 한 번만 결정한다.
- undo/redo는 자신의 편집을 되돌리는 변경으로 전송한다. 원격 전체 문서를 과거 스냅샷으로 되돌리면 안 된다. 붙여넣기, 선택 영역 대체, 자동 목록 변환도 같은 경로를 사용한다.

### 4.3 서버와 재전송 계약

- 신설 예정: `services/sync-server/`. 인증된 WSS 연결 + PostgreSQL 영속 저장. 초기 운영은 단일 논리 문서 writer를 두고 문서별 처리를 직렬화한다. 여러 프로세스를 띄우면 DB 잠금/lease와 영속 이벤트 기반 fan-out을 검증하기 전에는 확대하지 않는다.
- 본문 병합은 검증된 Automerge core sync protocol을 사용한다. Swift Repo와 JS Repo의 네트워크 프로토콜이 자동 호환된다고 가정하지 않는다. 외부 envelope와 문서 목록 프로토콜만 앱에서 정의한다.
- 공통 envelope: `protocolVersion`, `requestId`, `noteId`, `generation`, `payload`. account는 서버 검증 세션에서 도출한다. 클라이언트가 보낸 임의 사용자 ID를 신뢰하지 않는다.
- 메시지: `hello/resume`, `catalogDelta`, `create`, `syncMessage`, `delete`, `durableAck`, `peerApplied`, `error`. `durableAck`는 요청 ID, 저장된 heads 또는 삭제 revision을 포함한다.
- 서버가 CRDT 변경/문서 상태/계정 이벤트를 트랜잭션에 저장한 뒤에만 ACK와 fan-out을 보낸다. 네트워크 전송 성공이나 CRDT 세션상 수신만으로 디스크 보존을 의미하지 않는다.
- 선행 변경이 아직 없는 sync payload는 누락 의존성까지 해결하거나 미적용 바이너리를 영속 inbox에 보관한다. 현재 보이는 본문만 저장한 뒤 payload를 버리고 ACK하지 않는다. DB commit 실패 시 메모리 CRDT/peer 상태도 복구 또는 재로딩하여 미저장 변경을 저장 완료로 오인하지 않게 한다.
- 재전송은 같은 request ID로 멱등 처리한다. ACK가 유실되어도 중복 문서·문자·좋아요가 생기지 않는다. outbox는 해당 변경의 영속 ACK를 받은 뒤에만 제거한다. 더 최신인 로컬 변경까지 지우지 않는다.
- 계정별 영속 `catalogSeq`로 생성/수정/삭제 목록을 따라잡는다. 알림을 놓쳤거나 서버가 commit 후 broadcast 전에 죽어도 resume/주기적인 cursor 대조로 복구한다. 정상 입력 전송을 polling으로 대체하지 않는다.
- 처음 동기화할 때 catalog snapshot과 high-water mark를 일관되게 얻고 그 이후 delta를 이어받는다. snapshot 중 생성·삭제된 문서가 누락되어서는 안 된다.
- 수신 클라이언트도 CRDT+projection+수신 cursor를 원자적으로 commit한 뒤 `peerApplied`를 전송한다. cursor를 먼저 저장하지 않는다. 같은 이벤트 재수신은 안전해야 한다.
- 연결 끊김은 jitter가 있는 지수 backoff, 앱 활성화·네트워크 회복은 즉시 재시도한다. heartbeat로 반쯤 끊긴 연결을 탐지한다. 인증 만료는 토큰 갱신 후 같은 outbox를 재전송한다.
- 상태를 ‘이 기기에 저장됨’, ‘서버에 저장됨’, ‘다른 기기 반영 대기/완료’, ‘오프라인/재연결/오류’로 구분한다. peer ACK가 없는데 양쪽 완료라고 표시하지 않는다.

### 4.4 삭제, 장기 오프라인, 보존

- 서버 tombstone은 본문 CRDT와 분리된 삭제 원장이다. 삭제 요청과 문서 비활성화/catalog 이벤트를 같은 트랜잭션으로 기록한다.
- 이미 tombstone이 있는 ID의 create/update는 거절하고 삭제 정보를 반환한다. 응답을 받은 클라이언트는 미전송 내용을 복구 기록으로 옮기고 문서를 숨긴다. 해당 실패가 다른 문서 송신을 막지 않는다.
- v1에서는 tombstone을 임의의 30일 만료 등으로 제거하지 않는다. 장기 오프라인 기기·오래된 백업 복원에서도 재등장을 막는다. 후속 GC는 device lease/계정 epoch/강제 재동기화 설계 후 별도 작업이다.
- 압축은 이력과 병합 관계를 보존하는 라이브러리 저장 형식을 쓴다. 최신 문자열로 새 CRDT를 만들어 덮어쓰지 않는다. snapshot 교체 중 crash 및 예전 기기의 합류를 검증한다.
- 사용자 계정 완전 삭제는 별도 동작으로 본문·이력·복구 자료·기기 세션까지 제거하고 오래된 자격증명을 무효화한다. UI의 문서 삭제는 목록에서 사라지는 동작이며, 보관 이력 정책은 개인정보 안내에 명시한다.

### 4.5 인증·개인정보·운영

- 기본안: 양 플랫폼의 Sign in with Apple → 서버 토큰 검증 → 짧은 access token + 회전/폐기 가능한 refresh token. iOS/Mac App ID 그룹과 같은 Apple 사용자 subject 매핑을 실증한다. 토큰은 Keychain에 보관한다.
- 첫 연결·계정 전환에서 타 계정의 기존 로컬 문서를 자동 업로드하지 않는다. 가입/계정 연결과 데이터 가져오기를 분리한다.
- 모든 API·WebSocket 문서 접근은 서버에서 소유권을 검사한다. 위조 note ID, 만료 토큰, 다른 계정 cursor, 권한 없는 구독을 테스트한다.
- TLS와 서버/백업 저장 암호화를 적용한다. **이 기본안은 종단간 암호화가 아니며 서버는 본문을 처리할 수 있다.** iCloud에서 서비스 서버로 보관 장소가 바뀌므로 실제 전환 전에 사용자에게 알리고 개인정보 처리방침/스토어 표시를 갱신한다. 종단간 암호화가 필수라면 서버 병합·키 복구 구조를 별도 재설계한다.
- 운영 지역·예산·호스팅은 아직 미정이다. 초당 편집 묶음 수, 문서 크기, 이력 저장량, 연결 수를 시험해 견적을 낸다. 운영 호스팅 계정이나 비밀키가 없더라도 로컬 가짜 인증/테스트 서버를 이용한 검증은 진행할 수 있게 분리한다.
- frame 크기·문서 크기·요청 빈도 제한, 비정상 payload 격리, DB 백업/복구 훈련이 필요하다. 공용 Automerge 데모 서버에 실제 사용자 노트를 전송하지 않는다.

## 5. 기존 데이터 이전과 되돌리기

1. 폰/맥 SQLite와 사용 가능한 Markdown 원본을 각각 읽기 전용 백업한다. SQLite는 WAL을 고려한 backup API 또는 일관된 스냅샷을 사용한다. 문서 수·ID·본문 hash·삭제 마커를 기록한다. 실제 노트 본문을 Git/일반 로그에 넣지 않는다.
2. 이전 기간에는 **각 클라이언트의 기존 Drive writer를 중지한 뒤** 신규 경로를 시작한다. 이전하지 않은 옛 앱은 Drive를 계속 쓸 수 있으므로 사용 중인 폰/맥 업그레이드를 확인한다. 신규 서버가 뒤늦게 바뀐 md를 자동 재가져오기하지 않게 한다.
3. 동일 ID·동일 본문은 서버 migration registry에서 하나의 기준 CRDT 바이너리를 만들어 공유한다. 기기마다 같은 본문으로 독립 CRDT를 생성한 후 merge하면 본문이 중복될 수 있으므로 금지한다.
4. 동일 ID·다른 본문은 공통 조상 없는 스냅샷이다. 수정일만으로 하나를 버리지 않는다. 기준 버전 하나를 선택하고 다른 버전은 ‘이전 중 발견한 다른 버전’으로 보존한다. 어느 쪽을 본문으로 사용할지 확인 가능하게 한다. 자동 문자 병합은 공통 CRDT 이력이 생긴 뒤부터다.
5. 기존 삭제 마커가 있는 ID는 삭제 의도를 우선한다. 다른 기기/Drive에서 발견한 내용은 복구 보관한다. 파일이 없다는 사실만으로 삭제를 추론하지 않는다. 과거 삭제 의도가 이미 사라진 데이터는 완전 복원을 보장할 수 없다.
6. `accountScope+legacyNoteId+sourceHash` 기반 멱등 migration ledger를 저장한다. 중간 종료 후 재실행해도 중복 생성하지 않는다. 업로드/검증 실패 시 원본을 유지한다.
7. 첫 활성화는 기기별 진행 상태를 기록하고 catalog/본문/삭제 검증 후 완료로 표시한다. 가져오기 완료 전의 편집은 별도 durable 큐로 보존하고 기준 CRDT가 확정된 뒤 적용한다.
8. iCloud 전용 원격 데이터가 남을 수 있는 구버전 사용자는 사전 목록 점검 대상으로 둔다. 현재 로컬/Drive만 보고 과거 CloudKit 데이터까지 이전됐다고 주장하지 않는다. 필요 시 읽기 전용 구버전 importer 범위를 별도 확정한다.
9. 되돌릴 때 새 동기화를 정지하고 신규 노트/편집/삭제의 로컬 기록을 유지한다. 백업 DB를 무조건 덮어쓰거나 옛 Drive writer를 자동 재활성화하지 않는다. 신규 변경을 복구/내보낸 후 검토된 절차로만 되돌린다.

## 6. Luna 에이전트 실행 순서

큰 작업 하나로 통째로 맡기지 않는다. 각 단계는 구현 → 해당 테스트 → diff 검토 → 집중 커밋 → 결과 기록 순서다. 다음 단계는 선행 통과 후 시작한다. 경로는 기존 파일과 신설 예정 파일을 구분했다.

P1~P9는 테스트 계정과 기능 플래그 아래에서 진행한다. 데이터 범위마다 활성 writer는 Drive 또는 realtime 중 하나만 허용한다. P5/P6 연결 작업을 했다는 이유로 실제 사용자 데이터를 새 서버로 자동 이전하지 않는다.

| 단계 | 소유 파일/범위 | 산출물과 통과 기준 |
|---|---|---|
| P0 계약 확정 | 신설 `docs/sync/protocol-v1.md`, `docs/sync/storage-v1.md`, `fixtures/sync/` | 메시지/schema/DDL, 삭제 의미, 계정 scope, 오류/ACK, Unicode 단위, migration 규칙을 고정. 정상·충돌·삭제 fixture에 기대 결과 작성 |
| P1 기술 검증 | 신설 `packages/ShuffleNoteSyncCore/`, `modules/shufflenote-realtime-sync/`, iOS 재생성용 plugin, `macos/Package.swift`, 테스트용 서버 harness | 같은 CRDT 바이너리를 iOS 네이티브·Mac·Node에서 교환. 문자 동시 변경, 한글 조합, 이모지 범위, 저장→재시작 성공. Expo clean 재생성 후 Release 링크 성공. 버전/도입 방법 고정 |
| P2 로컬 영속 코어 | SyncCore repository/transaction/outbox/tombstone + Swift 테스트 | 네트워크 없이 생성/편집/전체 비우기/삭제/재시작. commit 경계 crash 주입에서 손실 없음. DB 파일 경로 동일성·쓰기 단일 소유권 확인 |
| P3 서버 | 신설 `services/sync-server/` | 로컬 PostgreSQL, 인증 포트/테스트 인증, create/sync/delete/catalog/ACK, 문서별 직렬화, 실패 복구. 중복·순서 변경·commit 후 서버 종료 테스트 통과 |
| P4 전송/재연결 | SyncCore transport/session/auth interface | 원격 적용 cursor 원자성, outbox 복구, timeout/backoff, ACK 유실, 서버 재시작, 단일 불량 문서 격리 테스트 통과 |
| P5 iPhone 연결 | `src/store/useNotesStore.ts`, `src/services/database.ts`, `src/types/note.ts`, `src/features/writing/useWritingDraft.ts`, `writingDraftPersistence.ts`, `src/components/MarkdownWysiwygEditor.tsx`, `src/navigation/AppNavigator.tsx`, 신규 서비스/네이티브 어댑터 | 동기 직접 쓰기를 코어 호출로 교체. 열린 동일 문서의 원격 patch/삭제 반영. stale draft 재저장·루프 방지. IME/커서/undo 검증 |
| P6 Mac 연결 | `NoteStore.swift`, `Views.swift`, `CurrentLineTextEditor.swift`, `QuickInputController.swift`, `CloudSyncController.swift`, `Models.swift` | 10초 전체 병합 경로를 실시간 코어로 교체. 본창·빠른 입력창 동일 문서 일관성. `cloudSyncWillBegin`에 의존한 늦은 전체 저장 제거. 위치 등 기존 미표현 필드도 보존 |
| P7 로그인/상태 | 신규 auth 어댑터, 양쪽 설정 화면/번역, AppPreferences, `docs/app-store/privacy-policy-ko.md`, 개인정보 표시 문서 | 같은 사용자 연결, 로그아웃/재로그인/계정 전환 격리. 로컬/서버/상대 반영 상태 구별. 운영 인증 설정은 별도 확인 후 실증 |
| P8 이전 | 신설 migration coordinator/importer + 기존 Drive codec 읽기 경로 | 백업, 같은 ID 서로 다른 내용 보존, 삭제 마커, 동시 최초 가져오기, 중단 재개, rollback rehearsal. 합성 데이터부터 검증 |
| P9 통합 검증 | 신설 `docs/sync/verification.md`, 테스트/증거 파일 | 아래 전체 시나리오, iPhone Release 설치/실행과 Mac 앱을 동시에 사용한 측정. 미실행 항목을 남기고 완료로 처리하지 않음 |
| P10 전환 정리 | `src/services/iCloudDrive*`, 기존 native Drive writer, Mac Drive/CloudKit 서비스, 설정 안내 | P9 통과 후 기본 writer 전환. 읽기 전용 importer/Markdown 내보내기는 유지. 관련 없는 서명 설정/기능을 일괄 삭제하지 않음 |

**P1 실패 시:** 전체 앱을 미완성 엔진으로 연결하지 않는다. 빌드·문자 인덱스·IME·프로토콜 상호운용 중 실패 항목과 최소 재현을 기록하고 계획을 수정한다. Yjs나 CloudKit으로 조용히 갈아타지 않는다.

**병렬화 범위:** P0/P1 이후 계약이 고정되면 서버와 클라이언트 어댑터를 별도 Luna 에이전트에 맡길 수 있다. 공통 코어/프로토콜/DB는 한 명이 소유한다. iOS/Mac 에이전트는 공유 계약 수정 필요 시 상위에 보고한다. 다른 에이전트 변경을 되돌리지 않는다.

### 매 작업에 넣을 인계 문구

> 이 계획의 Pn만 구현한다. 구현 모델은 Luna를 사용한다. 할당된 파일을 소유하고 다른 작업자의 변경을 덮어쓰지 않는다. 시작 시 AGENTS.md, Git 상태, 선행 단계 증거를 확인한다. 범위를 늘리지 말고 필요한 계약 변경은 먼저 보고한다. 성공 기준 테스트와 실제 diff를 확인한 뒤 집중 커밋을 남긴다. 결과에는 변경 파일, 커밋, 실행 명령/종료 코드, 통과 증거, 미검증/차단 항목, 다음 단계 입력을 기록한다. 배포·push·PR·release·실데이터 삭제는 이번 하위 작업에 포함하지 않는다. 테스트 통과를 실제 두 기기 동기화 검증으로 표현하지 않는다.

사용량 제한이나 중단이 발생하면 마지막 diff/테스트 로그를 다음 에이전트가 검토한 뒤 이어간다. ‘코드 작성됨’과 ‘단계 완료’를 구별한다.

## 7. 필수 검증표

모든 양방향 항목은 폰→맥과 맥→폰을 각각 실행한다. 데이터는 별도 테스트 계정/합성 노트에서 먼저 검증한다.

| 시나리오 | 통과 기준 |
|---|---|
| 새 문서/빠른 연속 입력 | 한 ID로 생성, 상대 목록과 열린 본문이 자동 갱신 |
| 앞/중간/끝 삽입·수정·부분 삭제 | 문자열 완전 일치, 입력 유실 없음 |
| 전체 선택 후 삭제/공백만 유지 | 기존 ID 유지, 빈 본문/공백이 정확히 일치 |
| 같은 위치/다른 위치 동시 편집 | 사전 정의 fixture 결과로 수렴, 마지막 문서 통째 덮어쓰기 없음 |
| 한글 조합·일본어·가족 이모지·결합 문자 | 깨진 문자 없음, 조합 중 입력 방해 없음, 양쪽 최종 문자열 동일 |
| 선택 교체/붙여넣기/자동 목록/undo·redo | 자신의 변경만 의도대로 취소, 원격 변경 보존 |
| 한쪽 문서 삭제/다른 쪽 편집 중 | 양쪽 목록과 에디터에서 삭제, 대기 편집은 복구 기록, 자동 부활 없음 |
| 양쪽 오프라인 편집 후 연결 | 동일 CRDT 이력과 본문으로 수렴, outbox 비움 |
| 삭제 뒤 장기 오프라인 기기 복귀/백업 복원 | 과거 문서 재등장 없음, tombstone 유지 |
| ACK 손실·중복·역순·연결 반쯤 끊김 | 중복 문자/문서 없음, durable commit 기준 재시도 |
| 로컬 commit 전후 강제 종료·서버 commit 후 종료 | 저장 완료로 표시한 데이터 보존, 미완료 요청 재전송 |
| 다른 기기에만 생성된 문서/삭제 | 문서별 구독 전에 catalog에서 발견; 처음 전체 가져오기 중 변경도 누락 없음 |
| 기기 시계 ±1일/같은 updatedAt | 본문/삭제 결정을 시계에 의존하지 않고 수렴 |
| Mac 본창+빠른 입력창+폰 동시 입력 | 세 화면이 수렴, 이전 draft가 최신 본문을 덮지 않음 |
| 앱 백그라운드/잠금/절전 복귀 | 로컬 데이터 유지, 복귀 후 자동 따라잡기, 실시간 표시와 혼동 없음 |
| 로그아웃/계정 전환/만료·폐기 토큰 | 다른 계정 유출 없음, 원계정 대기 큐 보존, 권한 없는 구독 거절 |
| 위치 변경과 본문 변경/좋아요 동시 증감 | 본문·위치·좋아요가 독립적으로 보존 |
| migration 중단·중복·상이한 원본 | 원본 보존, 중복 초기 본문 없음, 충돌 버전 확인 가능 |
| 디스크 부족/서버 DB 실패/잘못된 한 문서 | 거짓 완료 표시 없음, 다른 문서 처리 계속, 재시도 후 복구 |

### 성능 측정 방식

- 실제 iPhone+Mac에서 동일 Wi-Fi 및 서로 다른 인터넷 연결을 각각 측정한다. 연결 준비가 끝난 상태와 첫 연결을 따로 집계한다.
- 각 방향 최소 200개 입력 묶음, 생성/삭제 각각 50회. 1KB/10KB/100KB 문서, 문서 1,000개 catalog, 연속 타이핑 10분을 포함한다.
- `clientEditSeq/requestId`로 입력 확정→로컬 commit→서버 commit→상대 DB 적용→화면 반영을 추적한다. 서로 다른 기기의 wall clock 단순 차감은 금지한다. 왕복 기반 시계 오차 보정과 오차 범위를 기록하거나 두 화면 영상으로 표시 지연을 측정한다.
- p50/p95/p99, 최대값, 실패/재전송 수, 메모리/전송량, 본문 hash/heads 일치 여부를 남긴다. 앱 UI 정지나 문서 크기별 급격한 성능 저하도 실패다.
- 어느 구간이 목표를 넘었는지 분리한다. 측정하지 않고 ‘실시간’이라고 완료 보고하지 않는다.

## 8. 후속 구현 시 실행할 검증 명령

현재 이 명령들은 실행하지 않았다. 기존 AGENTS.md의 ‘테스트 없음’과 달리 현재 저장소에는 다음 테스트가 있다. 새로운 서버/코어 테스트 명령은 P1~P3에서 실제 생성한 스크립트에 맞게 기록한다.

```sh
npm run typecheck
npm run test:writing
npm run test:icloud-drive
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path macos
npm run macos:build
npx expo-doctor
```

기존 회귀 테스트: `src/services/__tests__/iCloudDrive.test.ts`, writing/location/autoSavePolicy 테스트, `macos/Tests/ShuffleNoteMacTests/`의 CloudSyncController/NoteStoreCloudSync/QuickInputController/MarkdownListEditing 테스트. 기존 Drive 테스트는 importer 호환성 용도로 유지/분리하고 실시간 경로를 검증하는 새 테스트로 대체했다고 명시한다. 존재하지 않는 `npm test`나 예전 계획의 파일명을 그대로 사용하지 않는다.

신설 코어 검증 예정: `swift test --package-path packages/ShuffleNoteSyncCore`. 서버는 실제 `package.json`에 단위/통합/실패 주입 테스트를 추가한 뒤 명령을 기록한다. CRDT 병합 알고리즘 자체를 재구현하지 않고 앱의 계약과 경계를 테스트한다.

실기기 검증 단계에서는 AGENTS.md의 로컬 Release 빌드→설치→실행 절차를 사용한다. 대상은 `Mark‘s iPhone 16`, `00008140-000979AE3082201C`. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`를 사용하고 EAS를 사용하지 않는다. Mac도 실제 앱을 실행해 같은 문서를 동시에 편집한다. 빌드 성공, 설치 성공, 실행 성공, 화면 관찰, 양방향 수렴은 각각 별도 증거다.

## 9. 완료 판정 및 아직 결정되지 않은 사항

완료는 P0~P10의 구현/검증, 실제 폰·맥 양방향 입력·삭제·오프라인 복구, 데이터 이전 리허설까지 통과했을 때다. 서버를 외부에 배포하지 못한 경우 로컬 서버 검증 완료와 운영 전환 대기를 구별한다.

실행 전 또는 해당 단계에서 확정할 항목:

- P1: Automerge Swift/Node 버전 호환, Expo 네이티브 통합 재현성, IME 어댑터 필요 여부. 현재는 공식 소스 확인만 완료했다.
- 운영 전환 전: 서버 호스팅 지역·예산·도메인·모니터링·백업 보관 정책, Apple 로그인 App ID 그룹/키. 현재 설정하거나 생성하지 않았다.
- 운영 전환 전: 서비스 서버에서 본문 처리하는 개인정보 모델 수용 여부. 종단간 암호화 필요 시 별도 설계가 선행한다.
- 실데이터 이전 전: 폰/맥/Drive/필요 시 구 CloudKit의 원본 목록과 다른 버전 처리. 현재 사용자 데이터는 조사·변경하지 않았다.

서버/로그인 도입을 원치 않으면 CloudKit 기반으로 별도 축소 계획을 작성할 수 있지만, 이 계획의 실시간 성능 목표를 그대로 유지할 수 있다고 간주해서는 안 된다.

## 10. 공식 출처

- [Apple CKSyncEngine 자동 동기화 스케줄링](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/configuration/automaticallysync): 자동 send/fetch는 시스템 스케줄러를 사용한다.
- [Apple WWDC23 CKSyncEngine](https://developer.apple.com/videos/play/wwdc2023/10188/): CloudKit 동기화 엔진의 역할과 실행 제어.
- [Apple 백그라운드 업데이트](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app): background notification 전달을 보장하지 않는다.
- [Firestore 오프라인 데이터](https://firebase.google.com/docs/firestore/manage-data/enable-offline): 동일 문서의 여러 변경은 last-write-wins 정책이다.
- [Yjs document updates](https://docs.yjs.dev/api/document-updates): 변경의 교환·결합·멱등 특성 및 상태 벡터 기반 교환.
- [Automerge Swift 공식 저장소](https://github.com/automerge/automerge-swift): Swift 바인딩과 iOS/macOS 협업 예제.
- [Automerge Swift Package 정의](https://github.com/automerge/automerge-swift/blob/main/Package.swift): Apple 플랫폼 및 XCFramework 의존 구조. 채택 시 특정 release/commit으로 고정할 것.
- [Automerge Swift Document 구현](https://github.com/automerge/automerge-swift/blob/main/Sources/Automerge/Document.swift): text encoding, spliceText, heads, patches 등 API.
- [Automerge core sync 구현](https://github.com/automerge/automerge/blob/main/rust/automerge/src/sync.rs): 문서 간 sync protocol. 앱 durable ACK/삭제 원장은 별도로 설계한다.
- [Automerge 개념](https://automerge.org/docs/reference/concepts/): CRDT 코어와 repo의 역할, 저장 형식과 문서 단위 동기화.
- [Automerge 네트워크 튜토리얼](https://automerge.org/docs/tutorial/network-sync/): WebSocket 기반 연결, 오프라인 후 동기화, 운영 환경에서 자체 서버 사용 권고.
- [Automerge text 모델](https://automerge.org/docs/reference/documents/text/): 텍스트 편집 모델 참고.

이 문서의 서버 DB 스키마, ACK/삭제/이전 정책, 성능 목표 및 단계 분할은 프로젝트에 맞춰 제안한 설계이며 라이브러리 기본 기능이나 보장으로 오해하면 안 된다.
