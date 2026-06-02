# App Store 제출 체크리스트

## 로컬 준비 완료

- [x] 앱 이름을 `ShuffleNote`로 정리
- [x] iOS 빌드 번호 `5` 지정
- [x] iPhone/iPad 지원으로 `supportsTablet: true` 지정
- [x] 비면제 암호화 사용 안 함 선언
- [x] 위치 권한 문구를 실제 기능 기준으로 작성
- [x] App Store 메타데이터를 `store.config.json`에 정리
- [x] fastlane 메타데이터/업로드/심사 제출 lane 구성
- [x] fastlane 스크린샷 캡처 lane 구성
- [x] 설명형 App Store 스크린샷 생성 스크립트 구성

## App Store Connect에서 수동 확인

- [x] Apple Developer Bundle ID `com.whitehander.shufflenote` 생성
- [x] App Store Connect 앱 레코드 생성: 이름 `ShuffleNote`, SKU `shufflenote`, 기본 언어 `ko`, Bundle ID `com.whitehander.shufflenote`
- [x] 같은 App Store 앱 레코드에 macOS `1.0.0` 플랫폼 버전 생성
- [x] macOS 번들도 `com.whitehander.shufflenote`와 `iCloud.com.whitehander.shufflenote`를 사용하도록 정리
- [x] macOS 개발 프로비저닝 프로필 `ShuffleNote Universal macOS Development iCloud` 다운로드
- [x] macOS App Store 배포 프로비저닝 프로필 `ShuffleNote Universal macOS App Store` 다운로드
- [x] App Store Connect API 키 로컬 연결: `~/.appstoreconnect/whenwherewhat-6QY6Z3HDZM.json`
- [x] 가격: 무료
- [x] 한국어/영어 메타데이터 확인
- [x] 개인정보 처리방침 URL 등록
- [x] 개인정보 라벨 등록 - iOS `1.0.0` 출시로 기존 라벨 등록 확인
- [x] 앱 아이콘 1024px 업로드 - iOS `1.0.0` 출시로 기존 아이콘 등록 확인
- [x] iPhone/iPad 스크린샷 Media Manager 확인
- [x] fastlane으로 `APP_IPHONE_67`, `APP_IPAD_PRO_3GEN_129` 스크린샷 업로드 확인 - 2026-06-02 19:54 기준 일부 스크린샷은 Apple 처리 상태 `UPLOAD_COMPLETE`
- [x] iOS `1.1.0 (4)` 빌드 업로드 및 `VALID` 처리 확인 - iPad 지원 빌드
- [x] iOS `1.1.0 (5)` iPhone/iPad 지원 빌드 업로드 및 `VALID` 처리 확인
- [x] iOS `1.1.0 (5)` TestFlight `What to Test` 노트 `ko`, `en-US` 등록
- [x] iOS `1.0.0` 릴리즈 후 `1.1.0` App Store version 생성 및 릴리즈노트 업로드
- [x] iOS `1.1.0` App Store version에 build `5` 선택
- [x] App Store Connect precheck 통과

## 제출 직전 검증

- [x] `npm run typecheck`
- [x] `npx expo-doctor`
- [x] `npm run screenshots:app-store`
- [x] `npm run fastlane:doctor`
- [x] `SN_APP_STORE_CONNECT_API_KEY_PATH=~/.appstoreconnect/whenwherewhat-6QY6Z3HDZM.json npm run fastlane:universal-record`
- [ ] `npm run macos:bundle`
- [ ] `npm run macos:bundle:icloud`
- [x] 로컬 iOS archive/export로 IPA 생성
- [ ] 동일 번들 ID의 Xcode macOS 타깃으로 App Store 배포용 archive/pkg 생성
- [ ] TestFlight 설치 후 실제 기기 smoke test
- [x] `SN_APP_STORE_CONNECT_API_KEY_PATH=~/.appstoreconnect/whenwherewhat-6QY6Z3HDZM.json SN_IPA_PATH=/absolute/path/to/ShuffleNote.ipa npm run fastlane:upload`
- [x] App Store Connect에서 빌드 선택 후 심사 제출 버튼 직전 상태 확인
