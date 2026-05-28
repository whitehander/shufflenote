# App Store 스크린샷 테스트 데이터

`scripts/prepare-app-store-screenshot-state.js`는 iOS 시뮬레이터에 설치된 앱의 SQLite 데이터베이스를 찾아 App Store 스크린샷용 데이터를 주입한다.

## 주입 내용

- 한국어 UI
- 라이트 테마
- 위치 권한 팝업 회피를 위한 스크린샷 상태의 위치 자동 저장 비활성화
- 작성, 셔플, 랭킹, 전체보기, 설정 화면을 캡처하기 위한 라우트 값
- 예시 노트 8개
- 좋아요 점수와 일부 위치 좌표

## 캡처 흐름

1. fastlane `ios screenshots` lane이 `scripts/capture-app-store-screenshots.sh`를 실행한다.
2. 스크립트가 iPhone 17 Pro Max와 iPhone 14 Pro Max 시뮬레이터를 부팅한다.
3. Release simulator 앱을 빌드하고 설치한다.
4. 앱을 한 번 실행해 SQLite 데이터베이스를 만든다.
5. 테스트 데이터를 주입하고 화면별 라우트를 바꾼 뒤 원본 스크린샷을 캡처한다.
6. Swift 합성 스크립트가 imagegen 배경, 설명 문구, 기기 프레임, 실제 앱 스크린샷을 합쳐 최종 제출 이미지를 만든다.
