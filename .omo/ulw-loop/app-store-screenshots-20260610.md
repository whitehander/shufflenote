# App Store Screenshots ULW Notepad

## Objective

Install `ParthJadhav/app-store-screenshots` as a global Codex skill and use that skill's App Store screenshot guidance to refresh ShuffleNote screenshots and upload them through the repository's App Store Connect path when credentials permit.

## Skill Survey

- `skill-installer`: used. It is the matching system skill for installing a GitHub skill into `$CODEX_HOME/skills`.
- `ulw-loop`: used. The user requested `ulw`; `omo` is not available on PATH, so this notepad records evidence manually.
- `app-store-screenshots`: used after install. The skill is for App Store/Google Play marketing screenshot generation and editor scaffolding. It does not upload to App Store Connect.
- `programming` / `lsp`: not used unless code changes become necessary. Current expected changes are generated image assets and release metadata paths.
- `git-master`: relevant for final commit hygiene; use observed git status and commit only task-owned changes.

## Existing State

- Worktree was dirty before this task:
  - Modified macOS screenshot docs/assets and `macos/Sources/ShuffleNoteMac/NoteStore.swift`.
  - Untracked `.codex/`, `.omo/plans/*`, `.omo/ulw-loop/`, macOS raw screenshot assets, and macOS screenshot scripts.
- Do not overwrite or commit unrelated user/other-agent changes.
- Existing iOS screenshot pipeline:
  - `scripts/capture-app-store-screenshots.sh` captures simulator UI and generates promotional screenshots.
  - `scripts/generate-app-store-screenshots.swift` creates ad-style App Store screenshots.
  - `fastlane/Fastfile` lane `ios screenshots` refreshes screenshots and prepares `fastlane/screenshots/ko`.
  - `fastlane/Fastfile` lane `ios metadata` uploads metadata/screenshots only.

## Success Criteria And QA

1. Skill install happy path
   - Automated check: `test -f ~/.codex/skills/app-store-screenshots/SKILL.md && rg -n "name: app-store-screenshots" ~/.codex/skills/app-store-screenshots/SKILL.md`
   - Manual channel: tmux transcript running the same command.
   - Evidence: `.omo/ulw-loop/evidence/app-store-screenshots-skill-install.txt`

2. Screenshot generation happy path
   - Automated check: generated PNG dimensions for iPhone 6.7 and iPad 12.9 match `store.config.json`.
   - Manual channel: tmux transcript running `npm run screenshots:app-store`.
   - Evidence: `.omo/ulw-loop/evidence/app-store-screenshots-generation.txt`

3. Screenshot prep regression
   - Automated check: `FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios doctor` exits 0 and reports screenshots path.
   - Manual channel: tmux transcript for doctor lane.
   - Evidence: `.omo/ulw-loop/evidence/app-store-screenshots-doctor.txt`

4. App Store Connect upload
   - Automated check: fastlane auth preflight finds an API key JSON, `.p8`, or Apple ID env.
   - Manual channel: tmux transcript running `FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios metadata`.
   - Evidence: `.omo/ulw-loop/evidence/app-store-screenshots-upload.txt`
   - Stop condition: if credentials are unavailable or App Store Connect rejects the request, record exact blocker and do not fake upload success.

## Results

- Installed global Codex skill at `/Users/whitehander/.codex/skills/app-store-screenshots`.
- Read installed `SKILL.md`; the skill provides App Store/Google Play marketing screenshot generation/editor guidance, but no App Store Connect upload command.
- Used existing ShuffleNote local Apple/Fastlane pipeline for real screenshots, consistent with project policy.
- RED freshness check failed before generation as expected: `.omo/ulw-loop/evidence/app-store-screenshots-freshness-red.txt`.
- `npm run screenshots:app-store` passed and generated 12 App Store screenshots: `.omo/ulw-loop/evidence/app-store-screenshots-generation.txt`.
- GREEN freshness check passed after generation: `.omo/ulw-loop/evidence/app-store-screenshots-freshness-green.txt`.
- Dimension check passed for iPhone 6.9, iPhone 6.7, iPad 12.9, and fastlane `ko` copies: `.omo/ulw-loop/evidence/app-store-screenshots-dimensions.txt`.
- Visual QA inspected representative iPhone and iPad generated screenshots.
- `FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios doctor` passed and recognized `fastlane/screenshots`: `.omo/ulw-loop/evidence/app-store-screenshots-doctor.txt`.
- `FASTLANE_SKIP_UPDATE_CHECK=1 bundle exec fastlane ios metadata` was attempted and blocked by missing credentials before upload:
  - Missing `/Users/whitehander/.appstoreconnect/shufflenote-6QY6Z3HDZM.json`
  - Missing `/Users/whitehander/Downloads/AuthKey_6QY6Z3HDZM.p8`
  - Missing `/Users/whitehander/Download/AuthKey_6QY6Z3HDZM.p8`
  - No App Store Connect or Fastlane Apple ID env vars were present.
  - Evidence: `.omo/ulw-loop/evidence/app-store-screenshots-upload.txt`.
- Cleanup: task-created tmux sessions ended; ShuffleNote screenshot simulators are shut down. A separate `ulw-qa-capture-source` tmux session was already present/foreign and was not touched.

