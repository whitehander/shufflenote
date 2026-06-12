# iOS iCloud Drive Patch Notepad

## Goal
objective: iOS 버전도 iCloud Drive 기반 Markdown/frontmatter 노트 동기화를 사용하도록 앱 표면을 정리하고, 시뮬레이터로 검증한 뒤 패치 심사에 제출한다.
status: active

## Skills
- omo:ulw-loop: evidence-bound execution and manual QA gate.
- omo:programming: TypeScript production edits and TDD discipline.
- build-ios-apps:ios-debugger-agent: iOS Simulator build/run validation.
- context7 Expo docs: Expo SDK 55 file-system/config documentation.
- build-macos-apps:packaging-notarization: prior App Store packaging/signing pattern; used only as release reference.

## Scope
- Surfaces: TypeScript sync service, iOS native iCloud Drive module, app config/version metadata, iOS Simulator app run, App Store Connect iOS review submission.
- Existing dirty files are unrelated unless explicitly touched by this task.
- No EAS Build/Submit.

## Success Criteria
- C1 happy path: TS sync layer exposes iCloud Drive semantics and syncs notes/deletions through the native module.
  - Automated test first: `src/services/__tests__/iCloudDrive.test.ts`, test id `syncNotes writes readable iCloud Drive markdown records through native client`.
  - RED evidence: `.omo/ulw-loop/evidence/ios-C1-red.txt`.
  - GREEN evidence: `.omo/ulw-loop/evidence/ios-C1-green.txt`.
  - Manual QA channel: tmux, command `tmux new-session -d -s ulw-qa-ios-c1 'npm run test:icloud-drive'`, PASS iff transcript exits 0 and names uploaded/deleted counts.
  - Channel artifact: `.omo/ulw-loop/evidence/ios-C1-tmux.txt`.
- C2 edge path: unavailable iCloud Drive leaves local notes untouched and clears local deleted markers without crashing.
  - Automated test first: `src/services/__tests__/iCloudDrive.test.ts`, test id `syncNotes returns local notes when iCloud Drive is unavailable`.
  - RED evidence: `.omo/ulw-loop/evidence/ios-C2-red.txt`.
  - GREEN evidence: `.omo/ulw-loop/evidence/ios-C2-green.txt`.
  - Manual QA channel: tmux, command `tmux new-session -d -s ulw-qa-ios-c2 'npm run test:icloud-drive -- --test-name-pattern unavailable'`, PASS iff transcript exits 0 and includes the unavailable test.
  - Channel artifact: `.omo/ulw-loop/evidence/ios-C2-tmux.txt`.
- C3 adjacent regression: iOS app builds/runs in Simulator with iCloud Drive entitlements and the Settings sync surface visible.
  - Automated test first: config/source test in `src/services/__tests__/iCloudDrive.test.ts`, test id `app config declares CloudDocuments for iOS`.
  - RED evidence: `.omo/ulw-loop/evidence/ios-C3-red.txt`.
  - GREEN evidence: `.omo/ulw-loop/evidence/ios-C3-green.txt`.
  - Manual QA channel: computer use via Xcode Simulator command path, command `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Debug -destination 'platform=iOS Simulator,name=<booted-or-created-simulator>' build`, then install/launch and screenshot.
  - Channel artifact: `.omo/ulw-loop/evidence/ios-C3-simulator.txt` plus screenshot path.
- C4 release: App Store Connect has an iOS patch build submitted for review with iCloud Drive release notes and manual release.
  - Automated test first: metadata/config test id `store config release notes mention iCloud Drive Markdown`.
  - RED evidence: `.omo/ulw-loop/evidence/ios-C4-red.txt`.
  - GREEN evidence: `.omo/ulw-loop/evidence/ios-C4-green.txt`.
  - Manual QA channel: tmux/Fastlane transcript, command `FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios submit_review ipa:<path>`, PASS iff transcript contains `Successfully submitted the app for review!`.
  - Channel artifact: `.omo/ulw-loop/evidence/ios-C4-submit.txt`.

## Findings
- iOS native module `modules/shufflenote-cloud-kit/ios/ShuffleNoteICloudDriveStore.swift` already uses `FileManager.url(forUbiquityContainerIdentifier:)`, `Documents/Notes`, and Markdown files.
- Expo SDK 55 docs confirm `ios.entitlements` drives native iOS entitlements and app document paths are available through expo-file-system APIs.
- `app.json` already declares `CloudDocuments` and public iCloud container metadata.
- The TypeScript app surface still imports `CloudKitService` and logs CloudKit wording, so the iOS app should be made explicit as iCloud Drive without changing the native module name.

## Evidence Log
