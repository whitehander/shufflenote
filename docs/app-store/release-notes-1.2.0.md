# ShuffleNote 1.2.0 (9)

출시 방식: iOS 및 macOS 심사 승인 후 자동 출시.

## 한국어

- 편집 도구 모음을 추가하고 도구 순서를 드래그하여 바꿀 수 있도록 했습니다.
- 편집 동작과 실행 취소, 키보드 닫기 사용성을 개선했습니다.
- iPhone과 Mac의 iCloud 동기화 및 충돌 처리를 개선했습니다.

## English

- Added editor actions with drag-and-drop customization of their order.
- Improved editing actions, undo behavior, and keyboard dismissal.
- Improved iCloud sync and conflict handling across iPhone and Mac.

## Release verification (2026-10-04)

- Source baseline: `b5bfa05fe2`; application code unchanged.
- iOS and macOS version: `1.2.0`, build `9`.
- Typecheck and editor-actions/writing/sync-merge/icloud-drive test scripts passed.
- macOS tests: 74 executed, 1 skipped, 0 failures. Sync core: 65 passed.
- Expo Doctor: 19/20 checks passed; 13 existing packages are behind recommended SDK patch versions. Dependencies were not upgraded for this release.
- Both distribution packages passed Apple `altool --validate-app`.
- Local macOS development-signed app replaced `/Applications/ShuffleNote.app`; version and running process verified. User documents and settings were preserved.
- Physical iPhone behavior and Production CloudKit convergence/schema were not verified during this release.

### Packaging

Artifacts are retained locally under `build/releases/1.2.0/` (Git-ignored).

- iOS IPA SHA-256: `3bd093dd580d0ff57c36129189c5e73e97cae895f042783bb1c65f0dfb02efe2`
- macOS PKG SHA-256: `6e6a9dec7d63e6906688a8ff210df85be5104d3e0d115856180333dd9adee3ab`
- Native iOS files are Git-ignored; their version/build values were synchronized with app.json before archiving.
- Xcode archive initially failed because it copied two identical `automergeFFI.xcframework-ios.signature` sidecars into the archive. A final app build phase compares the root and ShuffleNoteCloudKit sidecars with `cmp` and removes only the identical nested copy during `ACTION=install`. The root signature remains. Archive/export and Apple validation subsequently passed. The exact local project adjustment is retained in `build/releases/1.2.0/dedupe.rb`.
- Distribution iCloud environment is Production; local daily-use macOS build is Development. The existing sync client scope label remains unchanged.

### Confirmed App Store Connect state

Verified on 2026-10-04 at 21:04 KST for app `6774368620`:

| Platform | Version/build | State | Release type | Version ID |
| --- | --- | --- | --- | --- |
| iOS | 1.2.0 (9) | WAITING_FOR_REVIEW | AFTER_APPROVAL | 24aa5808-5fec-4b0f-a8e8-0cf34bf2044f |
| macOS | 1.2.0 (9) | WAITING_FOR_REVIEW | AFTER_APPROVAL | 092c40ce-00b7-444c-b2b0-32cb335a1034 |

- iOS delivery/build ID: `38dc1eda-882c-46d4-b582-cb786fc67a4d`, processing `VALID`.
- macOS delivery/build ID: `df2df7ed-de88-4378-b73d-65d23a6be9ab`, processing `VALID`.
- Both platforms were submitted for review. Approval/public availability has not yet occurred.
- Detailed build, validation, upload and submission logs: `build/releases/1.2.0/logs/`.
