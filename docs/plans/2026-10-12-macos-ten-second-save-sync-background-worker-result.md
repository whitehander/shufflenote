# macOS 10초 자동 저장·동기화 구현 결과

작성: 2026-10-12. 구현 기준: `55d1ea8db8`. 실행: 사용자 지정 Luna, 상위 에이전트는 범위 관리·검증·인계 담당.

상태: 구현·회귀·성능 검증 및 안정 앱 설치·실제 UI 확인 완료. 다른 기기 CloudKit 전달은 미검증이다.

## 변경

- 입력은 편집 세션 메모리 초안만 갱신한다. 공통 10초 시계가 변경된 초안을 로컬 SQL에 저장하고, 백그라운드에서 SyncCore와 CloudKit 동기화를 요청한다.
- `MacNotePersistenceWorker`의 직렬 큐가 SQL 초기화·저장·복구·projection 및 Automerge 작업을 실행한다. MainActor의 `NoteStore`는 비동기 결과를 화면 상태에 반영한다.
- SQL 저장 ACK와 CRDT/네트워크 완료를 분리한다. 노트 전환·창 닫기·종료는 로컬 저장 ACK를 기다린다. 실패 시 초안과 창을 보존한다.
- 세션 epoch·revision·본문 CAS·단조 증가 snapshot sequence로 늦은 결과와 다른 창/원격 변경을 구분한다. 저장 중 입력한 새 초안은 이전 ACK가 덮어쓰지 않는다.
- 하나의 세션 저장 실패가 같은 batch에서 성공한 다른 세션의 pending drain을 막지 않는다. 빈 미저장 초안은 SQL row를 만들지 않는다.
- iOS·SyncCore production API·데이터 schema는 변경하지 않았다. 모든 자동 검증은 임시 데이터베이스를 사용한다.

## 검증

모든 Apple 명령에 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`를 사용했다.

- SyncCore 전체: 72 tests, 0 failures. 로그: `.omo/evidence/macos-ten-second-save-sync/core-full.log`.
- macOS 최신 전체: 138 tests 실행, 1 기존 skip, 0 failures, exit 0, 73.779초. 로그: `.omo/evidence/macos-ten-second-save-sync/macos-full-final2.log`. 저장 worker·10초 시계·실제 persistence throw 후 재시도·수명주기·동기화·CAS·원자 rollback 회귀를 포함한다. skip은 `SHUFFLENOTE_MAC_UI_SNAPSHOT_PATH`를 지정해야 실행되는 기존 snapshot 생성 테스트다.
- 실제 UI에서 발견한 gate 문제를 수정한 뒤 성능 fixture를 제외한 전체 회귀를 다시 실행했다: `swift test --package-path macos --skip MacEditPerformanceFixtureTests`, 139 tests 실행, 1 기존 skip, 0 failures, exit 0, 2.078초. 새 AppKit gate 테스트 2개를 포함한다. 성능 경로는 변경하지 않아 기존 실제 fixture·Time Profiler 측정을 유지했다. QuickInput·AppKit gate 필터는 10 tests, 0 failures였고 `swift build --package-path macos`도 통과했다.
- 마지막 회귀 로그: `macos-full-skip-performance-final.log`, `quickinput-toolbar-fix-final.log`, `quickinput-toolbar-fix-build.log`. `git diff --check` 통과.
- 중간 성능 fixture: 500개 노트, 500자 본문에 1,000회 편집 이력, 실제 timer callback과 worker drain 30 batches. 10초 deadline은 주입 clock으로 가속했고 SQL/CRDT 작업과 메인 큐 heartbeat는 실제 실행했다.
- 최신 전체 suite 성능: 입력 40회 p95/max 10KB 0.288/0.294ms / 100KB 2.885/2.896ms. 10ms heartbeat 336회 최대 지연 2.638ms. worker batch p95/max 129.211/135.191ms, background drain p95/max 128.978/134.653ms. worker 시간과 UI 지연을 별도 보고한다.

## Time Profiler

실제 XCTest 성능 fixture를 Time Profiler로 실행했다. 1 test, 0 failures, 프로세스 exit 0. 전체 실행 72.350초.

측정 기기: MacBook Pro, Apple M5 Pro, RAM 48GB, macOS 27.0.1 (26A434), arm64 Debug XCTest. 입력 callback 측정은 draft 업데이트 비용이며 실제 모든 키 이벤트나 AppKit layout 비용의 전수 측정은 아니다. 실제 입력은 아래 설치본 QA로 별도 확인했다.

- 프로파일러 실행 중 입력 p95: 10KB 0.305ms / 100KB 3.008ms. main heartbeat 최대 지연 2.702ms.
- background drain p95/max: 141.528/146.082ms. 프로파일러 오버헤드를 포함하므로 일반 실행 성능과 구분한다.
- 72,020개 CPU stack samples 중 Main Thread 221개, persistence worker를 포함한 samples 71,769개. Main Thread에서 SQL·Automerge·mutex/ulock wait 일치 stack은 각각 0개였다.
- 통계적 샘플링은 모든 실행 호출의 전수 기록이 아니다. backend 큐 assertion·입력 경로 코드 검토·실제 main heartbeat와 함께 판단한다.
- evidence: `.omo/evidence/macos-ten-second-save-sync/worker-time-profiler.trace`, `profile-samples.xml`, `profile-stack-summary.json`, `profiled-fixture.log`.

## 빌드·설치·실제 UI

안정 Release는 아래 명령으로 빌드했다. 첫 빌드는 15.26초, UI gate 수정 후 최종 재빌드는 16.42초로 둘 다 exit 0이었다. `codesign --verify --deep --strict`는 최종 빌드 bundle과 설치 bundle 모두 exit 0이었다. test target 및 `#if DEBUG` fixture hook은 Release에 포함하지 않는다.

```sh
SHUFFLENOTE_APP_DIR="$PWD/.omo/evidence/macos-ten-second-save-sync/ShuffleNote.app" SHUFFLENOTE_SIGNING_MODE=development DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash macos/scripts/build-app.sh
codesign --verify --deep --strict /Applications/ShuffleNote.app
```

- 기존 bundle: `.omo/evidence/macos-ten-second-save-sync/PreviousShuffleNote.app` 및 교체 시 이동한 `RetiredShuffleNote.app`. 정상 Cmd-Q 종료와 프로세스 소멸을 확인한 뒤 새 bundle만 복사했다.
- 설치/실행: `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote`. 최종 실행 PID 9290. 최종 SHA-256 `1cfe4e0b9eeb1bd0258617e1396bad8d7a5eda812a57b39a7ed898d0563245dc`로 evidence 빌드와 일치했다. 첫 인계 빌드도 별도 `RetiredFirstTenSecond.app` bundle로 보존했다.
- 기존 사용자 SQLite·문서·설정·iCloud 데이터를 삭제하거나 초기화하지 않았다.

실제 UI 검증은 `ShuffleNote QA 2026-10-12`로 표시한 두 QA 노트만 수정했다.

- 메인: 25.182초 동안 35문자를 지속 입력, 모든 입력 문자 유지. 전환 직전 입력한 marker와 본문은 새 노트 전환 후 재열기에서 유지됐다.
- 메인 창 닫기: 마지막 입력 후 Cmd-W로 닫고 재열기, 완전한 QA 본문 일치.
- QuickInput: 25.403초 동안 34문자를 지속 입력. 창을 닫기 전에 메인 검색 결과에 89자 전체 본문이 존재해 자동 저장을 확인했다.
- 정상 종료: 마지막 입력 후 10초를 기다리지 않고 Cmd-Q. 프로세스 소멸 확인 후 재실행, 107자 QA 본문 완전 일치.
- QA에서 QuickInput 최초 생성 시 외부 hosting root의 `.disabled(true)`가 고정되는 회귀를 발견해, 관찰 가능한 `QuickInputView` 안으로 gate를 옮겼다. `CurrentLineTextEditor`는 SwiftUI `isEnabled`를 AppKit `isEditable`에 반영하도록 했다. 임시 NSHostingView 테스트에서 잠금 false→true→false와 본문·선택 범위 보존을 검증했다.
- 메인 점수 버튼의 최초 비동기 로드는 `.onChange`에 전달된 새 ID를 기준으로 활성 상태를 산정하도록 수정했다. 최종 설치본 재실행 직후 메인 점수 버튼 활성 상태, 저장된 QA 노트를 빠른 입력에 열었을 때 복사·잘라내기·지우기·공유·점수·찾기 활성 상태를 실제 AX에서 확인했다. QA 중 사용자가 추가한 입력은 되돌리지 않았다.
- 실제 UI의 오프라인 재시작·두 창 dirty 충돌 시나리오는 실행하지 않았다. 관련 동작은 임시 DB 자동 회귀 테스트로 검증했다. 네트워크와 사용자 설정은 변경하지 않았다. QA 노트 두 개는 표시를 유지해 남겨 두었다.

실제 계정의 다른 기기 CloudKit 전달과 iPhone 설치는 확인하지 않았다.

## 롤백

완료 후 구현 commit revert 및 이전 앱 bundle 백업 복원으로 되돌린다. 메모리 초안이 있으면 먼저 정상 종료·로컬 저장 완료를 확인한다. live DB를 과거 복사본으로 교체하거나 pending/deletion marker를 지우지 않는다.
