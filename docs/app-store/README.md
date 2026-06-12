# ShuffleNote 1.1.2 App Store 제출 패키지

이 폴더는 App Store Connect에서 iOS/macOS 1.1.2 심사 제출 직전까지 필요한 자료를 모은다.

## 제출 에셋

- 앱 아이콘 1024px: `docs/app-store/assets/app-icon-1024.png`
- iPhone 6.9인치 설명형 스크린샷: `docs/app-store/assets/screenshots/iphone-6.9`
- iPhone 6.7인치 설명형 스크린샷: `docs/app-store/assets/screenshots/iphone-6.7`
- iPad Pro 12.9/13인치 설명형 스크린샷: `docs/app-store/assets/screenshots/ipad-12.9`
- macOS 데스크톱 설명형 스크린샷: `docs/app-store/assets/screenshots/macos`
- 시뮬레이터 원본 캡처: `docs/app-store/assets/screenshots/raw`
- imagegen 홍보 배경: `docs/app-store/assets/source/marketing-background.png`

Apple 기준으로 iPhone/iPad 앱은 디스플레이 규격별 1-10장의 PNG/JPG 스크린샷을 업로드한다. 6.9인치용으로 1320 x 2868px, fastlane 업로드용 `APP_IPHONE_67` 세트로 1290 x 2796px, `APP_IPAD_PRO_3GEN_129` 세트로 2048 x 2732px 이미지를 생성한다. 2026년 5월 28일 기준 Apple 문서는 최고 해상도 스크린샷을 제공하면 작은 크기는 자동 스케일될 수 있다고 설명한다.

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
- 1.1.2 릴리즈 노트: `release-notes-1.1.2.md`

## 앱 설정 반영

- `expo.name`: `ShuffleNote`
- `expo.version`: `1.1.2`
- `ios.buildNumber`: `8`
- `ios.bundleIdentifier`: `com.whitehander.shufflenote`
- `ios.supportsTablet`: `true`
- `macOS CFBundleIdentifier`: `com.whitehander.shufflenote`
- `macOS CFBundleVersion`: `8`
- `macOS App Store version`: `1.1.2`
- `ITSAppUsesNonExemptEncryption`: `false`
- CloudKit 컨테이너: `iCloud.com.whitehander.shufflenote`
- 지원 URL: `https://whitehander.kr/apps/shufflenote/support/`
- 개인정보 처리방침 URL: `https://whitehander.kr/apps/shufflenote/privacy/`
- 마케팅 URL: `https://whitehander.kr/apps/shufflenote/`

## iPhone/macOS 동일 앱 레코드

App Store Connect 앱 `ShuffleNote`는 앱 ID `6774368620`, SKU `shufflenote`, 번들 ID `com.whitehander.shufflenote`를 사용한다. iOS와 macOS는 같은 앱 레코드에 묶여 있다. 이번 제출 준비 버전은 양쪽 모두 `1.1.2`다.

2026-06-12 21:46 KST 기준 App Store Connect 상태:

- iOS App Store version `1.1.2`: `WAITING_FOR_REVIEW`
- macOS App Store version `1.1.2`: `WAITING_FOR_REVIEW`
- iOS pre-release build `1.1.2 (8)`: `VALID`, App Store eligible, delivery UUID `5861fab6-4d05-428a-bbc3-791e917a0f69`
- macOS pre-release build `1.1.2 (8)`: `VALID`, App Store eligible, delivery UUID `d5f4d933-42d2-4630-93ef-90711f23e35c`
- iOS review submission: build `1.1.2 (8)` selected and submitted for review at `2026-06-12 21:42 KST`.
- macOS review submission: build `1.1.2 (8)` selected and submitted for review at `2026-06-12 21:46 KST`.
- iOS `1.1.2` App Store 메타데이터, 릴리즈노트, 심사 정보, 연령 등급, 한국어 iPhone/iPad 스크린샷 8장은 App Store Connect에 업로드 완료.
- macOS `1.1.2` App Store 메타데이터, 릴리즈노트, 심사 정보, 연령 등급, 한국어 데스크톱 스크린샷 3장은 App Store Connect에 업로드 완료.
- 2026-06-12 18:06 KST 기준 스크린샷 처리 상태는 `APP_IPHONE_67` 4장 `COMPLETE`, `APP_IPAD_PRO_3GEN_129` 4장 `COMPLETE`, `APP_DESKTOP` 3장 `COMPLETE`다.

macOS 빌드는 별도 `.mac` 번들 ID를 사용하지 않는다. `npm run macos:bundle`은 같은 번들 ID로 로컬 실행용 ad-hoc 앱을 만들고, `npm run macos:bundle:icloud`는 같은 번들 ID와 `iCloud.com.whitehander.shufflenote` 컨테이너로 로컬에 설치된 `MAC_APP_DEVELOPMENT` 프로비저닝 프로필을 찾아 `Contents/embedded.provisionprofile`에 포함한다.

현재 로컬 macOS 개발 프로필:

- 이름: `ShuffleNote Universal macOS Development iCloud`
- UUID: `2db690d7-71c1-44bc-b8f6-154554c10b52`
- 팀: `52S49Y5M5W`
- 플랫폼: `OSX`
- 만료: `2027-05-30`

현재 macOS App Store 배포 프로필:

- 이름: `ShuffleNote Universal macOS App Store`
- UUID: `d0b249d8-c6a4-494d-a6d5-0c76daf80333`
- 팀: `52S49Y5M5W`
- 플랫폼: `OSX`
- 만료: `2027-05-27`

macOS 번들 검증:

```bash
npm run macos:bundle
npm run macos:bundle:icloud
codesign -dvvv --entitlements :- macos/build/ShuffleNoteMac.app
security cms -D -i macos/build/ShuffleNoteMac.app/Contents/embedded.provisionprofile
```

주의: 현재 SwiftPM 수동 번들에 iCloud restricted entitlement를 직접 서명한 개발 빌드는 `launchd`가 실행을 거절할 수 있다. 로컬 실행은 ad-hoc 번들로 확인하고, Mac App Store 업로드 빌드는 `app-store` signing mode로 Production 프로비저닝 프로필을 포함해 생성한 뒤 `altool --validate-app`으로 검증한다.

macOS App Store 업로드 빌드 `1.1.2 (8)`:

```bash
MARKETING_VERSION=1.1.2 \
BUNDLE_VERSION=8 \
SHUFFLENOTE_ENABLE_ICLOUD_SIGNING=1 \
SHUFFLENOTE_SIGNING_MODE=app-store \
PROVISIONING_PROFILE=/Users/whitehander/Project/shufflenote/macos/build/profiles/ShuffleNoteMac_AppStore.mobileprovision \
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
sh macos/scripts/build-app.sh

COPYFILE_DISABLE=1 \
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcrun productbuild \
  --sign "3rd Party Mac Developer Installer: SANGMIN JUNG (52S49Y5M5W)" \
  --component /Users/whitehander/Project/shufflenote/macos/build/ShuffleNoteMac.app \
  /Applications \
  /Users/whitehander/Project/shufflenote/build/macos/ShuffleNoteMac-1.1.2-8-Production.pkg
```

- 패키지: `build/macos/ShuffleNoteMac-1.1.2-8-Production.pkg`
- SHA-256: `8241456a6b69e888c73e44d46b80ba310280b9856d2566f58e257d7146460581`

## 생성 명령

imagegen으로 `docs/app-store/assets/source/marketing-background.png`를 만든 뒤 App Store 스크린샷을 다시 찍을 때:

```bash
npm run screenshots:app-store
```

fastlane 메타데이터/업로드 흐름:

```bash
bundle install --path vendor/bundle
npm run fastlane:doctor

# 같은 App Store 앱 레코드에 iOS/macOS 플랫폼 버전이 모두 준비됐는지 확인
SN_APP_STORE_CONNECT_API_KEY_PATH=~/.appstoreconnect/whenwherewhat-6QY6Z3HDZM.json npm run fastlane:universal-record

# App Store Connect 인증 후 메타데이터와 스크린샷 업로드
SN_APP_STORE_CONNECT_API_KEY_PATH=~/.appstoreconnect/whenwherewhat-6QY6Z3HDZM.json npm run fastlane:metadata

# 로컬 archive/export로 만든 .ipa를 업로드만 할 때
SN_APP_STORE_CONNECT_API_KEY_PATH=~/.appstoreconnect/whenwherewhat-6QY6Z3HDZM.json \
SN_IPA_PATH=/absolute/path/to/ShuffleNote.ipa \
npm run fastlane:upload

# 이미 App Store Connect에 올라간 빌드를 심사 제출할 때
SN_APP_STORE_CONNECT_API_KEY_PATH=~/.appstoreconnect/whenwherewhat-6QY6Z3HDZM.json \
npm run fastlane:submit-review -- build_number:<uploaded-build-number>
```

`npm run fastlane:metadata`와 이후 업로드/제출 lane은 App Store Connect 앱 레코드와 인증이 있어야 실행된다. 현재 로컬 인증은 `~/.appstoreconnect/whenwherewhat-6QY6Z3HDZM.json` 또는 `~/.appstoreconnect/private_keys/AuthKey_6QY6Z3HDZM.p8`를 사용한다.

주의: iOS `1.0.0`이 `PENDING_DEVELOPER_RELEASE`인 동안 `deliver`는 iOS `1.1.0` App Store version 생성을 실패시킨다. 이 경우 먼저 App Store Connect에서 `1.0.0`을 릴리즈한 뒤 `1.1.0` App Store version을 만들고, `store.config.json`의 릴리즈노트를 업로드한다.

릴리즈 전 기본 검증:

```bash
npm run typecheck
npx expo-doctor
git diff --check
```
