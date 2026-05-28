# ShuffleNote 1.0.0 App Store 제출 패키지

이 폴더는 App Store Connect에서 1.0.0 심사 제출 직전까지 필요한 자료를 모은다.

## 제출 에셋

- 앱 아이콘 1024px: `docs/app-store/assets/app-icon-1024.png`
- iPhone 6.9인치 설명형 스크린샷: `docs/app-store/assets/screenshots/iphone-6.9`
- iPhone 6.7인치 설명형 스크린샷: `docs/app-store/assets/screenshots/iphone-6.7`
- 시뮬레이터 원본 캡처: `docs/app-store/assets/screenshots/raw`
- imagegen 홍보 배경: `docs/app-store/assets/source/marketing-background.png`

Apple 기준으로 iPhone 앱은 1-10장의 PNG/JPG 스크린샷을 업로드한다. 6.9인치용으로 1320 x 2868px, fastlane 업로드용 `APP_IPHONE_67` 세트로 1290 x 2796px 이미지를 생성한다. 2026년 5월 28일 기준 Apple 문서는 최고 해상도 스크린샷을 제공하면 작은 크기는 자동 스케일될 수 있다고 설명한다.

참고:

- Apple Screenshot specifications: https://developer.apple.com/help/app-store-connect/reference/screenshot-specifications
- Apple Upload screenshots: https://developer.apple.com/help/app-store-connect/manage-app-information/upload-app-previews-and-screenshots/

## 제출 문서

- 메타데이터 입력안: `app-store-connect-metadata-ko.md`
- 개인정보 처리방침 초안: `privacy-policy-ko.md`
- 개인정보 라벨 초안: `app-store-privacy-label.md`
- 심사 메모: `review-notes-ko.md`
- 등록 체크리스트: `submission-checklist.md`
- 테스트 데이터 설명: `test-data.md`
- 1.0.0 릴리즈 노트: `release-notes-1.0.0.md`

## 앱 설정 반영

- `expo.name`: `ShuffleNote`
- `expo.version`: `1.0.0`
- `ios.buildNumber`: `1`
- `ios.bundleIdentifier`: `com.whitehander.shufflenotemobile`
- `ios.supportsTablet`: `false`
- `ITSAppUsesNonExemptEncryption`: `false`
- 지원 URL: `https://whitehander.kr/apps/shufflenote/support/`
- 개인정보 처리방침 URL: `https://whitehander.kr/apps/shufflenote/privacy/`
- 마케팅 URL: `https://whitehander.kr/apps/shufflenote/`

## 생성 명령

imagegen으로 `docs/app-store/assets/source/marketing-background.png`를 만든 뒤 App Store 스크린샷을 다시 찍을 때:

```bash
npm run screenshots:app-store
```

fastlane 메타데이터/업로드 흐름:

```bash
bundle install --path vendor/bundle
npm run fastlane:doctor

# App Store Connect 인증 후 메타데이터와 스크린샷 업로드
APP_STORE_CONNECT_API_KEY_PATH=/absolute/path/to/AuthKey.json npm run fastlane:metadata

# EAS production 빌드에서 받은 .ipa를 업로드만 할 때
APP_STORE_CONNECT_API_KEY_PATH=/absolute/path/to/AuthKey.json \
SN_IPA_PATH=/absolute/path/to/ShuffleNote.ipa \
npm run fastlane:upload

# 이미 App Store Connect에 올라간 빌드를 심사 제출할 때
APP_STORE_CONNECT_API_KEY_PATH=/absolute/path/to/AuthKey.json \
npm run fastlane:submit-review -- build_number:1
```

`npm run fastlane:metadata`와 이후 업로드/제출 lane은 App Store Connect 앱 레코드와 인증이 있어야 실행된다. Apple ID 인증을 쓰는 경우 `FASTLANE_USER` 또는 `FASTLANE_APPLE_ID`를 사용할 수 있지만, 무료 가격 자동 설정은 App Store Connect API 키가 필요하다.

릴리즈 전 기본 검증:

```bash
npm run typecheck
npx expo-doctor
git diff --check
```
