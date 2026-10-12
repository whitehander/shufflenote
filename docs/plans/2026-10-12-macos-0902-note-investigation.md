# 09/02 노트 입력 지연 조사

조사 기준: 2601c3b6fd. 2026-10-12. 구현 변경 없이 실행 프로세스, 바이너리와 SQLite 복사본 및 소스를 확인했다.

## 확인한 사실

- 실행 중인 PID 21079는 `/Users/whitehander/Project/shufflenote/macos/build/ShuffleNote.app/Contents/MacOS/ShuffleNote`다. 실행 파일 SHA-256은 `deca8c591d58dd6d30b6867683501edf06d47519f28e046709b0b761c009bb8e`로 이전 앱과 일치한다.
- `/Applications/ShuffleNote.app` 실행 파일 SHA-256은 `1cfe4e0b9eeb1bd0258617e1396bad8d7a5eda812a57b39a7ed898d0563245dc`다. 앞서 완료한 10초 저장 및 백그라운드 처리 버전이며, 조사 시 이 경로의 앱은 실행 중이지 않았다. 이전 앱이 어떤 바로가기에서 실행됐는지는 확인하지 않았다.
- 실제 sandbox DB를 read-only로 열어 SQLite backup API로 일관된 복사본을 만들었다. 복사본의 7개 노트 중 앞 공백 제거 후 09/02로 시작하는 노트는 하나다. 본문은 244자, UTF-8 368바이트, 32줄, 최장 줄 18자다. 본문 내용과 식별자는 보고서에 기록하지 않는다.
- 대상 노트의 로컬 Automerge 문서는 23,664바이트, local_generation 1,024, 해당 로컬 journal 1,024행이다. 다른 노트의 로컬 generation은 1~26이다. 대상 계정 scope 문서는 939바이트, generation 4이며 journal 4행이다. 서로 다른 scope의 generation을 동기화 실패 증거로 해석하지 않는다. pending edit는 0행이다.
- 실행 프로세스의 6초 sample을 채집했다. main-thread 표본 2,759개 중 SwiftUI run-loop observer 하위 1,824개가 관찰됐다. QuickInputView body, CurrentLineTextEditor.updateNSView, configureFont 호출도 포함된다. 별도 ps 관찰에서 CPU 사용률은 100.0%였다. 이 표본에서는 Automerge 저장 호출을 찾지 못했다.

## 해석 및 한계

현재 앱은 개선 버전이 아니다. 짧은 본문이므로 대용량 텍스트 자체를 주원인으로 볼 근거는 약하다. 긴 편집 이력은 이전 동기 저장 경로에서 비용을 키울 수 있지만, 이번 표본은 화면 갱신 작업을 주로 보여주므로 대상 노트의 입력 지연을 Automerge나 실시간 네트워크 동기화로 확정하지 않는다. 반복 화면 갱신도 중요한 조사 대상이다. 실제 키 입력을 주입하지 않았고 표본 채집 중 사용자 입력 여부를 통제하지 않았으므로 입력 이벤트부터 완료까지의 지연은 측정하지 못했다.

현재 소스는 draft 변경을 메모리 autosave controller로 전달한다. 본문 문자/단어 수 계산 및 placeholder trim은 본문을 순회하며 현재 줄 강조는 TextKit ensureLayout을 호출한다. 이 경로를 이전 실행 바이너리와 동일하다고 가정하지 않는다.

## 다음 확인 순서

1. 사용자가 앱 전환을 요청하면 이전 프로세스를 정상 종료해 미저장 내용을 보존하고 `/Applications/ShuffleNote.app`을 실행한다. 실행 경로와 해시를 다시 확인한다.
2. 같은 노트에 사용자가 직접 입력하는 동안 지연과 CPU를 비교한다. 개선 버전에서 증상이 남으면 SwiftUI 갱신, AppKit 폰트/레이아웃, 입력 이벤트 및 worker 처리를 함께 프로파일한다.
3. 병목이 확정된 뒤 해당 경로만 수정한다. 실노트의 본문·편집 이력 삭제, DB 초기화나 강제 복원은 해결책으로 사용하지 않는다.

## 보존과 검증

실노트, 원본 DB, 코드, 앱 bundle, 설정을 변경하지 않았다. SQLite 복사본과 원시 stack sample은 비공개 로컬 evidence에만 보관하며 커밋하지 않는다. 이 문서만 diff 검토 후 커밋한다. 테스트·빌드·앱 교체는 수행하지 않았으며 개선 버전에서 해당 노트의 입력 지연 해소 여부는 미검증이다.

## 사용자 승인 후 설치본 전환

사용자가 개선 버전으로 전환을 승인했다. 전환 직전 기존 ShuffleNote 프로세스는 이미 종료돼 있었다. `/Applications/ShuffleNote.app`의 실행 파일 해시가 위 검증 버전과 동일함을 확인하고 `open -n /Applications/ShuffleNote.app`으로 실행했다. 새 PID 24845의 실제 실행 경로는 `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote`다. 실행 후 AX 화면에서 노트 7개, 대상 노트 선택 및 편집기 활성 상태를 확인했다. 실행 27초 후 ps CPU 관찰값은 0.0%였다. 이전의 100% 관찰과 입력 조건을 통제한 비교는 아니므로 성능 개선 수치로 해석하지 않는다. 실노트에 테스트 문자를 입력하지 않았으며 사용자의 실제 입력 지연 해소 여부는 추가 확인이 필요하다. 앱·코드·데이터를 교체하거나 수정하지 않고 이미 설치된 개선 버전으로 실행 경로만 전환했다.
