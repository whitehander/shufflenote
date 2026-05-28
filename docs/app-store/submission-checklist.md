# App Store 제출 체크리스트

## 로컬 준비 완료

- [x] 앱 이름을 `ShuffleNote`로 정리
- [x] iOS 빌드 번호 `1` 지정
- [x] iPhone 전용 앱으로 `supportsTablet: false` 지정
- [x] 비면제 암호화 사용 안 함 선언
- [x] 위치 권한 문구를 실제 기능 기준으로 작성
- [x] App Store 메타데이터를 `store.config.json`에 정리
- [x] fastlane 메타데이터/업로드/심사 제출 lane 구성
- [x] fastlane 스크린샷 캡처 lane 구성
- [x] 설명형 App Store 스크린샷 생성 스크립트 구성

## App Store Connect에서 수동 확인

- [x] Apple Developer Bundle ID `com.whitehander.shufflenote` 생성
- [ ] App Store Connect 앱 레코드 생성: 이름 `ShuffleNote`, SKU `shufflenote`, 기본 언어 `ko`, Bundle ID `com.whitehander.shufflenote`
- [x] App Store Connect API 키 로컬 연결: `~/.appstoreconnect/shufflenote-6QY6Z3HDZM.json`
- [ ] 가격: 무료
- [ ] 한국어/영어 메타데이터 확인
- [ ] 개인정보 처리방침 URL 등록
- [ ] 개인정보 라벨 등록
- [ ] 앱 아이콘 1024px 업로드
- [ ] iPhone 6.9인치 스크린샷 수동 업로드 또는 Media Manager 확인
- [ ] fastlane으로 `APP_IPHONE_67` 스크린샷 업로드 확인

## 제출 직전 검증

- [ ] `npm run typecheck`
- [ ] `npx expo-doctor`
- [ ] `npm run screenshots:app-store`
- [ ] `npm run fastlane:doctor`
- [ ] 로컬 iOS archive/export로 IPA 생성
- [ ] TestFlight 설치 후 실제 기기 smoke test
- [ ] `SN_APP_STORE_CONNECT_API_KEY_PATH=~/.appstoreconnect/shufflenote-6QY6Z3HDZM.json SN_IPA_PATH=/absolute/path/to/ShuffleNote.ipa npm run fastlane:upload`
- [ ] App Store Connect에서 빌드 선택 후 심사 제출 버튼 직전 상태 확인
