# Repository Guidelines

## Project Structure & Module Organization
The Expo app lives in `src/`, with domain features under `src/features/`, navigation flows in `src/navigation/`, shared view logic in `src/components/`, and styling + theme helpers in `src/theme/`. State management and persistence sit in `src/store/` (Zustand) and `src/services/` (SQLite-backed data access). Keep constants in `src/constants/`, shared hooks in `src/hooks/`, and TypeScript definitions in `src/types/`. Assets such as fonts or images belong in `assets/`. When adding tests, mirror the source layout (e.g., `src/features/writing/__tests__/WritingScreen.test.tsx`).

## Build, Test, and Development Commands
Use `npm install` to sync dependencies. Run `npm run start` (or `npx expo start`) for the interactive development server. Platform helpers `npm run ios`, `npm run android`, and `npm run web` target specific environments. Before shipping, run `npx expo-doctor` to catch configuration issues. Because no automated tests are wired yet, document any manual QA steps in the pull request.

## Device Build Policy
Do not use EAS Build, EAS Submit, or EAS credentials for device testing or deployment unless the user explicitly overrides this policy in the current conversation. Use local builds only. For iPhone testing, prefer `npx expo run:ios --device` from a machine with full Xcode selected and the target device connected/trusted.

When the user asks to install the app on their iPhone, use the known-good local Release flow instead of a Debug/dev-client flow. Debug installs can fail at launch with `No script URL provided` when Metro or the script URL is not attached. Use full Xcode via `DEVELOPER_DIR` without changing global `xcode-select`.

Known target phone: `Mark‘s iPhone 16`, UDID `00008140-000979AE3082201C`.

1. Confirm the device is connected:
   `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl list devices`
2. Build a standalone local Release app:
   `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -workspace ios/ShuffleNote.xcworkspace -scheme ShuffleNote -configuration Release -destination 'id=00008140-000979AE3082201C' build`
3. Install the Release `.app` directly:
   `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl device install app --device 00008140-000979AE3082201C /Users/whitehander/Library/Developer/Xcode/DerivedData/ShuffleNote-evnepbxvwzsrkgawivegequimzxz/Build/Products/Release-iphoneos/ShuffleNote.app`
4. Launch it:
   `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl device process launch --device 00008140-000979AE3082201C --terminate-existing com.whitehander.shufflenote`

## Coding Style & Naming Conventions
This project uses TypeScript with functional React components. Default to two-space indentation, descriptive camelCase for variables/functions, PascalCase for components, and uppercase snake case for constants (`DEFAULT_WRITING_BACKGROUND_COLOR`). Reuse the `@/` absolute import alias instead of long relative paths. Prefer small composable hooks and keep side-effectful logic in `src/services/` or dedicated hooks. Document non-obvious logic with concise comments.

## Testing Guidelines
Introduce Jest + React Native Testing Library when adding automated coverage. Place specs alongside source files with the `.test.ts(x)` suffix. For data access layers, stub SQLite interactions. Until automation exists, execute smoke tests across target platforms via `npm run ios/android/web` and note results in the PR.

## Commit & Pull Request Guidelines
Write imperative, present-tense commit messages summarizing the change (“Add dark-mode writing backgrounds”). Group unrelated work into separate commits. Pull requests should describe the problem, outline the solution, reference related issues, and include screenshots or screen recordings for UI changes. List test steps (manual or automated) so reviewers can reproduce results quickly.

## Agent Response Policy
에이전트는 모든 사용자 응답을 반드시 한국어로 작성해야 합니다.
모든 작업이 끝날 때마다 Git 커밋을 작성하고 메시지를 기록하세요.

## macOS Daily Use Install Policy
- ShuffleNote 개발 작업을 마칠 때마다 새 macOS 앱 빌드를 준비하고, 현재 실행 중인 ShuffleNote를 종료한 뒤 `/Applications/ShuffleNote.app`을 새 로컬 빌드로 교체하고 다시 실행해 설치본을 확인합니다. App Store 배포본은 사용하지 않습니다.
- 앱 bundle만 교체하고 기존 사용자 문서, SQLite 데이터, 설정 및 환경설정은 보존합니다.
- 임시 테스트 harness가 포함된 빌드는 `/Applications`에 설치하지 않습니다. 테스트 코드를 제거한 뒤 안정 앱을 다시 빌드하여 설치합니다.
