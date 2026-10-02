# 편집 Action Bar 구현 및 검증 결과

완료일: 2026-10-03
기준 구현 커밋: `6d21532f4f`

## 구현

- iOS 작성 화면, macOS 메인 편집기와 빠른 입력창에 9개 고정 Action을 연결했다. Copy/Cut/Delete/Share는 선택 영역과 무관하게 현재 본문 전체를 대상으로 하며, Delete는 노트 레코드를 지우지 않는다.
- +1/-1은 기존 likeScore 저장 경로를 사용한다. Find는 대소문자를 구분하지 않고 결과를 순환하며, 순서는 기기 로컬 설정으로 저장한다.
- macOS 편집기 삭제는 텍스트 뷰 기본 Undo 기록을 사용하고, Cut/Delete 실행 취소 시 기존 선택 범위를 복원한다.
- iOS native 모듈 CocoaPods 등록을 위해 podspec 소스 목록 문법을 바로잡았다.

## 자동 검증

통과:

- `npm run typecheck`
- `npm run test:editor-actions`
- `npm run test:writing`
- `npm run test:icloud-drive`
- `npm run test:sync-merge`
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path macos`: 74개 실행, 실패 0개, 선택적 visual snapshot 1개 건너뜀
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer pod install --project-directory=ios`
- iOS Release 시뮬레이터 빌드 및 앱 설치·실행
- iPhone 16 Release 빌드 및 실제 기기 설치·실행
- macOS iCloud Development 서명 Release 앱 빌드

`npx expo-doctor`는 SDK가 요구하는 패치 버전과 설치된 Expo/React Native 패키지 13개의 차이를 보고했다. 의존성은 계획 범위 밖이므로 변경하지 않았다.

## 설치 및 실행

- 시뮬레이터: iPhone 17 Pro, iOS 27.0. 작성 초기 화면이 표시되는 것을 캡처했다: `.omo/evidence/editor-actions-ios-simulator.png`.
- 실제 기기: `Mark‘s iPhone 16` (`00008140-000979AE3082201C`). Release 앱 설치 결과와 `com.whitehander.shufflenote` launch 성공을 확인했다.
- macOS: `/Applications/ShuffleNote.app`을 로컬 Release 번들로 교체하고 실행했다. 설치 번들은 버전 `1.1.2` / 빌드 `8`, Apple Development 서명과 iCloud CloudDocuments·CloudKit Development entitlement를 가진다. 실행 프로세스 경로는 `/Applications/ShuffleNote.app/Contents/MacOS/ShuffleNote`다.
- 교체 전 앱 번들은 `.omo/evidence/installed-app-backups/ShuffleNote-before-editor-actions-20261003.app`에 보존했다. 문서·SQLite·설정 파일은 이동하거나 삭제하지 않았다.

## 남은 실제 UI 확인

- macOS는 앱 프로세스가 정상 실행됐지만, 검증 중 Mac이 잠겨 있어 화면에서 버튼을 조작하거나 캡처하지 못했다.
- iOS 시뮬레이터 접근성 자동화는 XcodeBuildMCP가 전역 `xcode-select -p`의 Command Line Tools 경로를 이유로 거부했다. 전역 Xcode 선택을 바꾸지 않고 앱 빌드·설치·실행·초기 화면 캡처까지만 확인했다.
- 따라서 iOS 키보드 위 9개 버튼 조작, IME 조합 중 명령, 실제 iPhone의 Undo/Redo, iPad·가로 모드, 공유 시트, 두 기기 간 동기화는 실제 UI 동작 검증으로 기록하지 않았다. macOS 전체본문/Undo/Redo/검색/점수·설정에 대한 자동 테스트는 통과했다.
