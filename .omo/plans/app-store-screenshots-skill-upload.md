# App Store Screenshots Skill Install and Upload Plan

## TL;DR
> Summary:      Install or verify the global `app-store-screenshots` skill, then regenerate ShuffleNote App Store screenshot assets only after dirty-worktree and tooling gates pass; App Store Connect upload is currently blocked until credentials are present.
> Deliverables:
> - Verified global skill install evidence
> - Fresh iOS App Store screenshot assets and fastlane copy evidence
> - Upload readiness decision evidence
> - Conditional App Store Connect metadata/screenshots upload evidence
> Effort:       Medium
> Risk:         High - screenshot generation and fastlane preparation delete/copy generated PNGs, and upload overwrites App Store Connect screenshots.

## Scope
### Must have
- Verify `ParthJadhav/app-store-screenshots` is installed globally before doing screenshot work.
- Use the installed skill as the screenshot-quality/design guidance, but do not scaffold its Next.js template into the Expo app root unless the executor receives separate explicit approval.
- Preserve pre-existing user changes reported by `git status --short`, especially macOS screenshots, `docs/app-store/README.md`, `macos/Sources/ShuffleNoteMac/NoteStore.swift`, and untracked `.omo/`/`.codex/` files.
- Regenerate iOS screenshots through the existing local Apple tooling path, not EAS.
- Decide whether upload can proceed from machine-checkable gates: dirty-worktree safety, Apple tooling, simulator availability, Bundler/Fastlane, and App Store Connect credentials.
- If credentials are missing, stop before `fastlane ios metadata`, `fastlane ios upload`, `fastlane mac metadata`, or any submit lane.

### Must NOT have (guardrails, anti-slop, scope boundaries)
- Must not use EAS Build, EAS Submit, or EAS credentials; project policy requires local Apple tooling only (`AGENTS.md:9-23`).
- Must not overwrite unrelated dirty files; current known dirty paths include macOS screenshot assets and `NoteStore.swift`.
- Must not run `fastlane ios doctor` as a harmless read-only check during execution, because `doctor` calls `prepare_screenshots!`, which deletes/recreates the locale screenshot directory (`fastlane/Fastfile:570-579`, `fastlane/Fastfile:508-516`).
- Must not upload without explicit App Store Connect credentials and an upload-target decision.
- Must not run `fastlane ios upload` unless an IPA path is intentionally provided, because that lane requires `ipa` (`fastlane/Fastfile:619-625`).
- Must not submit for review; `Deliverfile` has `automatic_release(false)`, but submit lanes still initiate review flow (`fastlane/Deliverfile:4-6`, `fastlane/Fastfile:628-651`).

## Verification strategy
> Zero human intervention - all verification is agent-executed.
- Test decision: none for production code; this task should not edit production code. Use command-driven checks and screenshot/image metadata assertions.
- QA policy: every task has agent-executed scenarios and evidence files.
- Evidence: `.omo/evidence/task-<N>-app-store-screenshots-skill-upload.<ext>`

## Execution strategy
### Parallel execution waves
> Target 5-8 tasks per wave. <3 per wave (except final) = under-splitting.
> Extract shared dependencies as Wave-1 tasks to maximize parallelism.

Wave 1 (no dependencies):
- Task 1: Verify global skill install and record skill provenance
- Task 2: Snapshot dirty-worktree and protect user changes
- Task 3: Verify local Apple/Fastlane prerequisites without upload
- Task 4: Decide screenshot/upload target and credential readiness

Wave 2 (after Wave 1):
- Task 5: Regenerate iOS screenshot assets with existing local pipeline, only if Task 2 and Task 3 pass
- Task 6: Prepare fastlane screenshot copy and inspect generated dimensions, only if Task 5 passes

Wave 3 (after Wave 2):
- Task 7: Conditionally upload metadata/screenshots only if Task 4 and Task 6 pass

Critical path: Task 2 -> Task 5 -> Task 6 -> Task 7

### Dependency matrix
| Task | Depends on | Blocks | Can parallelize with |
|------|------------|--------|----------------------|
| 1    | none       | 5      | 2, 3, 4              |
| 2    | none       | 5, 6, 7| 1, 3, 4              |
| 3    | none       | 5, 7   | 1, 2, 4              |
| 4    | none       | 7      | 1, 2, 3              |
| 5    | 1, 2, 3    | 6      | none                 |
| 6    | 5          | 7      | none                 |
| 7    | 4, 6       | final  | none                 |

## Todos
> Implementation + Test = ONE task. Never separate.
> Every task MUST have: References + Acceptance Criteria + QA Scenarios + Commit.

- [ ] 1. Verify global `app-store-screenshots` skill install

  What to do: Check whether the skill exists in the global user skill locations before installing. If absent, run the repo-documented install command, then verify the `SKILL.md` file and template assets exist. If present in both `~/.agents/skills/app-store-screenshots` and `~/.codex/skills/app-store-screenshots`, treat reinstall as unnecessary and record provenance.
  Must NOT do: Do not copy the skill template into `/Users/whitehander/Project/shufflenote`; the skill's template copy step can overwrite `package.json`/`src` in an app repo.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [5] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `/Users/whitehander/.agents/skills/app-store-screenshots/SKILL.md:1` - installed skill metadata starts here.
  - Pattern:  `/Users/whitehander/.agents/skills/app-store-screenshots/SKILL.md:36` - skill normally copies a template into the working directory.
  - Pattern:  `/Users/whitehander/.agents/skills/app-store-screenshots/SKILL.md:353` - template copy instruction uses `cp -R "<SKILL_DIR>/template/." "$PWD/"`.
  - Pattern:  `/Users/whitehander/.agents/skills/app-store-screenshots/SKILL.md:590` - final QA gate for message, visual, and export quality.
  - External: `https://github.com/ParthJadhav/app-store-screenshots` - GitHub source repository.
  - External: `https://raw.githubusercontent.com/ParthJadhav/app-store-screenshots/main/skills/app-store-screenshots/SKILL.md` - upstream skill file.

  Acceptance criteria (agent-executable only):
  - [ ] `test -f "$HOME/.agents/skills/app-store-screenshots/SKILL.md" && test -d "$HOME/.agents/skills/app-store-screenshots/template"` exits 0, or `npx skills add ParthJadhav/app-store-screenshots -g` is run and the same assertion exits 0 afterward.
  - [ ] `find "$HOME/.agents/skills/app-store-screenshots" -maxdepth 2 -type f | sort` includes `SKILL.md`, `mockup.png`, `style-prompts.md`, and `template/package.json`.
  - [ ] `gh api 'repos/ParthJadhav/app-store-screenshots/contents/skills/app-store-screenshots/SKILL.md?ref=main' --jq '.download_url'` returns the raw GitHub URL.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: global skill present
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && { test -f "$HOME/.agents/skills/app-store-screenshots/SKILL.md" && test -d "$HOME/.agents/skills/app-store-screenshots/template" && find "$HOME/.agents/skills/app-store-screenshots" -maxdepth 2 -type f | sort; } > .omo/evidence/task-1-app-store-screenshots-skill-upload.txt
    Expected: command exits 0 and evidence includes SKILL.md plus template/package.json.
    Evidence: .omo/evidence/task-1-app-store-screenshots-skill-upload.txt

  Scenario: install command unavailable or already installed
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && { command -v skills || true; npm view skills name version 2>&1 || true; test -f "$HOME/.agents/skills/app-store-screenshots/SKILL.md"; } > .omo/evidence/task-1-app-store-screenshots-skill-upload-cli.txt
    Expected: either a usable installer is reported or the existing SKILL.md assertion exits 0; no project files change.
    Evidence: .omo/evidence/task-1-app-store-screenshots-skill-upload-cli.txt
  ```

  Commit: NO | Message: `chore(skills): verify app store screenshots skill` | Files: []

- [ ] 2. Snapshot dirty-worktree and protect user changes

  What to do: Capture the current working-tree state, classify user-owned dirty files, and stop if any planned generated-output path is already dirty unless the executor first preserves it outside the repo and records the backup path. Use path-scoped checks before any generation.
  Must NOT do: Do not `git reset`, `git checkout --`, `git clean`, stash-pop, or delete dirty files. Do not include unrelated dirty files in the final commit.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [5, 6, 7] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `AGENTS.md:31` - unrelated work must be grouped separately.
  - Pattern:  `AGENTS.md:34` - all responses in Korean.
  - Pattern:  `AGENTS.md:36` - project asks for a commit after tasks.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:170` - screenshot generation prepares output dirs.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:174` - generation creates output/raw dirs.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:175` - generation deletes existing PNGs in output/raw dirs.
  - Pattern:  `fastlane/Fastfile:508` - fastlane removes locale screenshot dir.
  - Pattern:  `fastlane/Fastfile:512` - fastlane copies configured screenshots into locale dir.

  Acceptance criteria (agent-executable only):
  - [ ] `git status --short` is captured before generation.
  - [ ] `git status --porcelain -- docs/app-store/assets/screenshots fastlane/screenshots fastlane/screenshots-macos docs/app-store/README.md macos/Sources/ShuffleNoteMac/NoteStore.swift scripts .omo .codex` is captured.
  - [ ] If output paths are dirty, a backup is created under `/tmp/shufflenote-screenshots-backup-<timestamp>/` before generation, or the executor stops and reports blocked.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: dirty paths detected and recorded
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && { git status --short; git diff --stat; git status --porcelain -- docs/app-store/assets/screenshots fastlane/screenshots fastlane/screenshots-macos docs/app-store/README.md macos/Sources/ShuffleNoteMac/NoteStore.swift scripts .omo .codex; } > .omo/evidence/task-2-app-store-screenshots-skill-upload.txt
    Expected: evidence lists the current dirty files and no files are modified by this check.
    Evidence: .omo/evidence/task-2-app-store-screenshots-skill-upload.txt

  Scenario: generated output protection gate
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && if git status --porcelain -- docs/app-store/assets/screenshots/iphone-6.7 docs/app-store/assets/screenshots/iphone-6.9 docs/app-store/assets/screenshots/ipad-12.9 docs/app-store/assets/screenshots/raw/iphone-14-pro-max docs/app-store/assets/screenshots/raw/iphone-17-pro-max docs/app-store/assets/screenshots/raw/ipad-pro-13 fastlane/screenshots/ko | tee .omo/evidence/task-2-app-store-screenshots-skill-upload-output-dirty.txt | grep -q .; then exit 77; else exit 0; fi
    Expected: exits 0 when iOS generated-output paths are clean; exits 77 with dirty path evidence and executor stops before Task 5.
    Evidence: .omo/evidence/task-2-app-store-screenshots-skill-upload-output-dirty.txt
  ```

  Commit: NO | Message: `chore(release): snapshot screenshot worktree state` | Files: []

- [ ] 3. Verify local Apple/Fastlane prerequisites without upload

  What to do: Verify Xcode, simulator runtime, Bundler, and Fastlane from local tooling. Use `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` for Apple commands. Avoid `fastlane ios doctor` in execution because it mutates fastlane screenshots via `prepare_screenshots!`.
  Must NOT do: Do not use EAS. Do not run upload, metadata, submit, or any lane that contacts App Store Connect.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [5, 7] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `AGENTS.md:9` - EAS is forbidden unless explicitly overridden.
  - Pattern:  `AGENTS.md:12` - use full Xcode via `DEVELOPER_DIR`.
  - Pattern:  `package.json:15` - screenshot script calls `bundle exec fastlane ios screenshots`.
  - Pattern:  `package.json:16` - `fastlane:doctor` exists but should not be used as read-only in this plan.
  - Pattern:  `Gemfile:3` - Ruby version floor.
  - Pattern:  `Gemfile:6` - fastlane version constraint.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:5` - script defaults `DEVELOPER_DIR`.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:52` - script selects available iOS runtimes.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:230` - script creates/uses iPhone/iPad screenshot simulators.

  Acceptance criteria (agent-executable only):
  - [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /usr/bin/xcodebuild -version` exits 0.
  - [ ] `bundle check` exits 0.
  - [ ] `bundle exec fastlane --version` exits 0 and reports the bundled fastlane.
  - [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /usr/bin/xcrun simctl list runtimes -j` has at least one available iOS runtime.
  - [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /usr/bin/xcrun simctl list devices available` includes, or can create, the three screenshot simulator device types used by the script.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: local Apple and fastlane tooling pass
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && { DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /usr/bin/xcodebuild -version; bundle check; bundle exec fastlane --version; DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /usr/bin/xcrun simctl list runtimes -j | node -e 'const fs=require("fs"); const d=JSON.parse(fs.readFileSync(0,"utf8")); const ok=d.runtimes.some(r=>r.platform==="iOS" && r.isAvailable); console.log(ok ? "IOS_RUNTIME_AVAILABLE" : "NO_IOS_RUNTIME"); process.exit(ok ? 0 : 1);'; } > .omo/evidence/task-3-app-store-screenshots-skill-upload.txt 2>&1
    Expected: command exits 0 and evidence contains Xcode version, bundle check success, fastlane version, and IOS_RUNTIME_AVAILABLE.
    Evidence: .omo/evidence/task-3-app-store-screenshots-skill-upload.txt

  Scenario: default Xcode path misconfiguration is detected
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && { /usr/bin/xcodebuild -version; } > .omo/evidence/task-3-app-store-screenshots-skill-upload-default-xcode.txt 2>&1 || true
    Expected: if default xcodebuild fails with CommandLineTools, executor still proceeds only with explicit DEVELOPER_DIR; if it succeeds, evidence records the active Xcode.
    Evidence: .omo/evidence/task-3-app-store-screenshots-skill-upload-default-xcode.txt
  ```

  Commit: NO | Message: `chore(release): verify local app store tooling` | Files: []

- [ ] 4. Decide upload target and credential readiness

  What to do: Decide whether upload can proceed. Current exploration found default API JSON and `.p8` missing, so upload is expected to be blocked unless the environment provides `SN_APP_STORE_CONNECT_API_KEY_PATH`, `APP_STORE_CONNECT_API_KEY_PATH`, `SN_APP_STORE_CONNECT_KEY_FILEPATH`, `APP_STORE_CONNECT_API_KEY_KEY_FILEPATH`, `FASTLANE_USER`, or `FASTLANE_APPLE_ID`. Prefer `fastlane ios metadata` for screenshots/metadata only; use `fastlane ios upload` only when `SN_IPA_PATH` or `ipa:` is intentionally provided.
  Must NOT do: Do not print secret values. Do not run upload lanes if credential checks fail. Do not run macOS metadata/upload unless the target explicitly includes macOS and dirty macOS screenshot changes are approved.

  Parallelization: Can parallel: YES | Wave 1 | Blocks: [7] | Blocked by: []

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `fastlane/Fastfile:105` - API key JSON env names.
  - Pattern:  `fastlane/Fastfile:124` - `.p8` key env names.
  - Pattern:  `fastlane/Fastfile:156` - auth option assembly.
  - Pattern:  `fastlane/Fastfile:176` - `ensure_app_store_auth!` requires API key or Apple ID credentials.
  - Pattern:  `fastlane/Fastfile:582` - `ios metadata` uploads metadata/screenshots only.
  - Pattern:  `fastlane/Fastfile:619` - `ios upload` uploads a local IPA.
  - Pattern:  `fastlane/Fastfile:623` - `ios upload` requires IPA resolution.
  - Pattern:  `fastlane/Fastfile:655` - macOS lanes are separate from iOS.
  - Pattern:  `fastlane/Deliverfile:5` - automatic release is false.
  - Pattern:  `store.config.json:54` - Korean iOS screenshot paths are configured.
  - Pattern:  `store.config.json:67` - macOS screenshot paths are also configured and should not be uploaded unless in scope.

  Acceptance criteria (agent-executable only):
  - [ ] Credential presence check records only `PRESENT`/`MISSING` and env var names, not secret contents.
  - [ ] If no credential source is present, Task 7 is marked blocked and no App Store Connect lane is run.
  - [ ] If credentials are present, `bundle exec fastlane ios app_record` succeeds before any metadata upload.
  - [ ] Upload target is set to `ios metadata` unless an IPA path is explicitly present and the user/task requests binary upload.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: credential gate blocks unsafe upload
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && { for p in "$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json" "$HOME/Downloads/AuthKey_6QY6Z3HDZM.p8" "$HOME/Download/AuthKey_6QY6Z3HDZM.p8"; do test -f "$p" && echo "PRESENT $p" || echo "MISSING $p"; done; env | rg '^(SN_APP_STORE_CONNECT|APP_STORE_CONNECT|FASTLANE_USER|FASTLANE_APPLE_ID|FASTLANE_TEAM_ID|FASTLANE_ITC_PROVIDER|SN_ASC_APP_ID)=' | sed -E 's/=.*$/=PRESENT/' || true; } > .omo/evidence/task-4-app-store-screenshots-skill-upload.txt
    Expected: if evidence has no API key, p8 key, FASTLANE_USER, or FASTLANE_APPLE_ID presence, upload is blocked before Task 7.
    Evidence: .omo/evidence/task-4-app-store-screenshots-skill-upload.txt

  Scenario: app record readiness when credentials exist
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && if env | rg -q '^(SN_APP_STORE_CONNECT_API_KEY_PATH|APP_STORE_CONNECT_API_KEY_PATH|FASTLANE_APP_STORE_CONNECT_API_KEY_PATH|SN_APP_STORE_CONNECT_KEY_FILEPATH|APP_STORE_CONNECT_API_KEY_KEY_FILEPATH|FASTLANE_USER|FASTLANE_APPLE_ID)=' || test -f "$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json" || test -f "$HOME/Downloads/AuthKey_6QY6Z3HDZM.p8"; then bundle exec fastlane ios app_record > .omo/evidence/task-4-app-store-screenshots-skill-upload-app-record.txt 2>&1; else echo "BLOCKED: no App Store Connect credentials" > .omo/evidence/task-4-app-store-screenshots-skill-upload-app-record.txt; exit 77; fi
    Expected: exits 0 and evidence contains App Store Connect app record ready, or exits 77 with explicit blocked message and no upload attempted.
    Evidence: .omo/evidence/task-4-app-store-screenshots-skill-upload-app-record.txt
  ```

  Commit: NO | Message: `chore(release): verify app store connect readiness` | Files: []

- [ ] 5. Regenerate iOS screenshots with the existing local pipeline

  What to do: After Tasks 1-3 pass, run the existing iOS screenshot lane with explicit `DEVELOPER_DIR`. This lane builds a Release simulator app, seeds the database, captures iPhone/iPad raw screenshots, renders App Store promotional PNGs, and verifies dimensions.
  Must NOT do: Do not regenerate macOS screenshots in this task. Do not continue if Task 2 found dirty iOS generated-output paths.

  Parallelization: Can parallel: NO | Wave 2 | Blocks: [6] | Blocked by: [1, 2, 3]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `package.json:15` - npm script for app-store screenshots.
  - Pattern:  `fastlane/Fastfile:563` - iOS platform lane block.
  - Pattern:  `fastlane/Fastfile:564` - `ios screenshots` lane description.
  - Pattern:  `fastlane/Fastfile:566` - lane calls `scripts/capture-app-store-screenshots.sh`.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:19` - shot list: writing, shuffle, ranking, settings.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:142` - simulator Release build function.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:159` - install and seed function.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:178` - capture function.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:242` - iPhone 6.9 output/raw dirs.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:243` - iPhone 6.7 output/raw dirs.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:244` - iPad output/raw dirs.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:257` - promotional render script call.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:259` - iPhone 6.9 dimension target.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:260` - iPhone 6.7 dimension target.
  - Pattern:  `scripts/capture-app-store-screenshots.sh:261` - iPad dimension target.

  Acceptance criteria (agent-executable only):
  - [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer npm run screenshots:app-store` exits 0.
  - [ ] Exactly 12 final iOS PNGs exist under `docs/app-store/assets/screenshots/{iphone-6.9,iphone-6.7,ipad-12.9}`.
  - [ ] Exactly 12 raw iOS PNGs exist under `docs/app-store/assets/screenshots/raw/{iphone-17-pro-max,iphone-14-pro-max,ipad-pro-13}`.
  - [ ] Final dimensions are 1320x2868 for iPhone 6.9, 1290x2796 for iPhone 6.7, and 2048x2732 for iPad.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: screenshot generation succeeds
    Tool:     tmux
    Steps:    tmux new-session -d -s ulw-qa-screenshots 'cd /Users/whitehander/Project/shufflenote && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer npm run screenshots:app-store'; while tmux has-session -t ulw-qa-screenshots 2>/dev/null; do sleep 10; done; tmux capture-pane -pS -2000 -t ulw-qa-screenshots > .omo/evidence/task-5-app-store-screenshots-skill-upload.tmux.txt 2>/dev/null || true
    Expected: transcript contains fastlane success and `Generated 12 App Store screenshots.`
    Evidence: .omo/evidence/task-5-app-store-screenshots-skill-upload.tmux.txt

  Scenario: generated dimensions match App Store targets
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && for spec in 'docs/app-store/assets/screenshots/iphone-6.9 1320 2868' 'docs/app-store/assets/screenshots/iphone-6.7 1290 2796' 'docs/app-store/assets/screenshots/ipad-12.9 2048 2732'; do set -- $spec; dir=$1; width=$2; height=$3; find "$dir" -maxdepth 1 -name '*.png' -print | sort | while read -r image; do echo "$image $(/usr/bin/sips -g pixelWidth -g pixelHeight "$image" | awk '/pixelWidth|pixelHeight/ {print $2}' | paste -sd x -)"; done; done > .omo/evidence/task-5-app-store-screenshots-skill-upload-dimensions.txt
    Expected: evidence lists four PNGs per device directory and every listed size matches the expected width x height for that directory.
    Evidence: .omo/evidence/task-5-app-store-screenshots-skill-upload-dimensions.txt
  ```

  Commit: NO | Message: `chore(screenshots): regenerate ios app store screenshots` | Files: [`docs/app-store/assets/screenshots/iphone-6.9/*.png`, `docs/app-store/assets/screenshots/iphone-6.7/*.png`, `docs/app-store/assets/screenshots/ipad-12.9/*.png`, `docs/app-store/assets/screenshots/raw/iphone-17-pro-max/*.png`, `docs/app-store/assets/screenshots/raw/iphone-14-pro-max/*.png`, `docs/app-store/assets/screenshots/raw/ipad-pro-13/*.png`]

- [ ] 6. Prepare fastlane screenshot copy and inspect generated assets

  What to do: Run only the screenshot-copy preparation through the existing `ios screenshots` lane result, then inspect `fastlane/screenshots/ko`. If Task 5 already ran through `fastlane ios screenshots`, this task validates the copied fastlane directory rather than rerunning. Apply the installed skill's QA guidance manually: one idea per screenshot, readable headline, no clipped text/assets, no blank gutters.
  Must NOT do: Do not run `fastlane ios doctor` as the copy step. Do not upload. Do not mutate macOS fastlane screenshots.

  Parallelization: Can parallel: NO | Wave 2 | Blocks: [7] | Blocked by: [5]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `store.config.json:54` - screenshot map starts for Korean locale.
  - Pattern:  `store.config.json:55` - iPhone screenshots mapped to `APP_IPHONE_67`.
  - Pattern:  `store.config.json:61` - iPad screenshots mapped to `APP_IPAD_PRO_3GEN_129`.
  - Pattern:  `fastlane/Fastfile:488` - iOS fastlane screenshot device keys.
  - Pattern:  `fastlane/Fastfile:490` - screenshot preparation reads configured device paths.
  - Pattern:  `fastlane/Fastfile:508` - target locale dir is removed.
  - Pattern:  `fastlane/Fastfile:512` - screenshots are copied with numeric prefixes.
  - Pattern:  `/Users/whitehander/.agents/skills/app-store-screenshots/SKILL.md:590` - final QA gate.
  - Pattern:  `/Users/whitehander/.agents/skills/app-store-screenshots/SKILL.md:604` - export quality checks include clipping/gutters/alignment/filename sorting.

  Acceptance criteria (agent-executable only):
  - [ ] `find fastlane/screenshots/ko -maxdepth 1 -name '*.png' | wc -l` reports 8.
  - [ ] `fastlane/screenshots/ko` contains four iPhone screenshots followed by four iPad screenshots with zero-padded numeric prefixes.
  - [ ] Image dimensions match their source directories.
  - [ ] A visual contact sheet or file metadata evidence is captured for review.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: fastlane screenshots copied from configured paths
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && { find fastlane/screenshots/ko -maxdepth 1 -name '*.png' | sort; for image in fastlane/screenshots/ko/*.png; do printf '%s ' "$image"; /usr/bin/sips -g pixelWidth -g pixelHeight "$image" | awk '/pixelWidth|pixelHeight/ {printf "%s ", $2} END {print ""}'; done; } > .omo/evidence/task-6-app-store-screenshots-skill-upload.txt
    Expected: evidence lists 8 PNGs, sorted 01 through 08, with the expected iPhone/iPad dimensions.
    Evidence: .omo/evidence/task-6-app-store-screenshots-skill-upload.txt

  Scenario: visual QA contact sheet exists
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && /usr/bin/sips -Z 360 fastlane/screenshots/ko/*.png --out /tmp/shufflenote-fastlane-preview >/tmp/shufflenote-sips-preview.log 2>&1 && /bin/ls -1 /tmp/shufflenote-fastlane-preview > .omo/evidence/task-6-app-store-screenshots-skill-upload-preview.txt
    Expected: evidence lists 8 resized preview PNGs, confirming all screenshot files are readable by macOS image tooling.
    Evidence: .omo/evidence/task-6-app-store-screenshots-skill-upload-preview.txt
  ```

  Commit: YES | Message: `chore(screenshots): update ios app store screenshots` | Files: [`docs/app-store/assets/screenshots/iphone-6.9/*.png`, `docs/app-store/assets/screenshots/iphone-6.7/*.png`, `docs/app-store/assets/screenshots/ipad-12.9/*.png`, `docs/app-store/assets/screenshots/raw/iphone-17-pro-max/*.png`, `docs/app-store/assets/screenshots/raw/iphone-14-pro-max/*.png`, `docs/app-store/assets/screenshots/raw/ipad-pro-13/*.png`, `fastlane/screenshots/ko/*.png`]

- [ ] 7. Conditionally upload screenshots/metadata to App Store Connect

  What to do: If Task 4 proves credentials and app record readiness, upload iOS metadata/screenshots only with `bundle exec fastlane ios metadata`. This is the correct lane for screenshot upload without binary upload. If credentials are missing, record a blocked evidence file and do not run upload. If the user actually needs binary upload, require `SN_IPA_PATH` or `ipa:/absolute/path/to/app.ipa` and a separate explicit decision before `ios upload`.
  Must NOT do: Do not run `submit_review`. Do not run `ios upload` without IPA. Do not run macOS lanes unless target explicitly includes macOS. Do not proceed if Task 6 did not approve generated assets.

  Parallelization: Can parallel: NO | Wave 3 | Blocks: [final] | Blocked by: [4, 6]

  References (executor has NO interview context - be exhaustive):
  - Pattern:  `fastlane/Fastfile:582` - `ios metadata` lane uploads metadata/screenshots only.
  - Pattern:  `fastlane/Fastfile:584` - metadata lane requires auth.
  - Pattern:  `fastlane/Fastfile:587` - metadata lane includes screenshots.
  - Pattern:  `fastlane/Fastfile:588` - metadata lane skips binary upload and does not submit for review.
  - Pattern:  `fastlane/Fastfile:619` - `ios upload` is for IPA upload.
  - Pattern:  `fastlane/Fastfile:623` - `ios upload` requires IPA.
  - Pattern:  `fastlane/Fastfile:628` - submit review lane is out of scope.
  - Pattern:  `fastlane/Fastfile:528` - upload overwrites screenshots on App Store Connect.
  - Pattern:  `package.json:17` - npm metadata wrapper.
  - Pattern:  `package.json:20` - npm upload wrapper exists but is not the screenshot-only path.

  Acceptance criteria (agent-executable only):
  - [ ] If credentials are absent, `.omo/evidence/task-7-app-store-screenshots-skill-upload-blocked.txt` contains `BLOCKED: no App Store Connect credentials` and no App Store Connect upload lane is run.
  - [ ] If credentials are present, `bundle exec fastlane ios metadata` exits 0 and evidence contains fastlane success.
  - [ ] After upload or block, `git status --short` is captured and contains only expected screenshot/plan/evidence changes plus pre-existing unrelated dirty files.

  QA scenarios (MANDATORY - task incomplete without these):
  ```
  Scenario: upload blocked safely when credentials absent
    Tool:     bash
    Steps:    mkdir -p .omo/evidence && if env | rg -q '^(SN_APP_STORE_CONNECT_API_KEY_PATH|APP_STORE_CONNECT_API_KEY_PATH|FASTLANE_APP_STORE_CONNECT_API_KEY_PATH|SN_APP_STORE_CONNECT_KEY_FILEPATH|APP_STORE_CONNECT_API_KEY_KEY_FILEPATH|FASTLANE_USER|FASTLANE_APPLE_ID)=' || test -f "$HOME/.appstoreconnect/shufflenote-6QY6Z3HDZM.json" || test -f "$HOME/Downloads/AuthKey_6QY6Z3HDZM.p8"; then echo "CREDENTIALS_PRESENT" > .omo/evidence/task-7-app-store-screenshots-skill-upload-blocked.txt; else echo "BLOCKED: no App Store Connect credentials" > .omo/evidence/task-7-app-store-screenshots-skill-upload-blocked.txt; exit 77; fi
    Expected: exits 77 and no upload lane runs when credentials are absent.
    Evidence: .omo/evidence/task-7-app-store-screenshots-skill-upload-blocked.txt

  Scenario: screenshot-only upload succeeds when credentials present
    Tool:     tmux
    Steps:    tmux new-session -d -s ulw-qa-upload 'cd /Users/whitehander/Project/shufflenote && bundle exec fastlane ios metadata'; while tmux has-session -t ulw-qa-upload 2>/dev/null; do sleep 10; done; tmux capture-pane -pS -3000 -t ulw-qa-upload > .omo/evidence/task-7-app-store-screenshots-skill-upload.tmux.txt 2>/dev/null || true
    Expected: transcript contains fastlane success and does not contain `submit_for_review: true`; only run this scenario when Task 4 credentials/app_record gate passed.
    Evidence: .omo/evidence/task-7-app-store-screenshots-skill-upload.tmux.txt
  ```

  Commit: YES | Message: `chore(release): upload ios app store screenshots` | Files: [`fastlane/screenshots/ko/*.png`, `.omo/evidence/task-7-app-store-screenshots-skill-upload*.txt`]

## Final verification wave (MANDATORY - after all implementation tasks)
> Runs in PARALLEL. ALL must APPROVE. Surface results to the caller and wait for an explicit "okay" before declaring complete.
- [ ] F1. Plan compliance audit - every task done, every acceptance criterion met
- [ ] F2. Code quality review - diagnostics clean, idioms match, no dead code
- [ ] F3. Real manual QA - every QA scenario executed with evidence captured
- [ ] F4. Scope fidelity - nothing extra shipped beyond Must-Have, nothing Must-NOT-Have introduced

## Commit strategy
- Commit 1: screenshot asset update only, after Task 6. Exclude pre-existing dirty macOS files and unrelated `.omo/ulw-loop`/`.codex` state unless those are part of the requested run.
- Commit 2: upload/evidence note only if the executor creates a tracked release/evidence artifact that should live in the repo.
- Use the project Lore Commit Protocol from the supplied AGENTS instructions when writing commit bodies.
- Reference the plan file path in the final commit footer: `Plan: .omo/plans/app-store-screenshots-skill-upload.md`.

## Success criteria
- Global `app-store-screenshots` skill is verified in `~/.agents/skills/app-store-screenshots`.
- No EAS command is run.
- Existing user changes are not overwritten or bundled into unrelated commits.
- iOS App Store screenshots regenerate locally and pass dimension checks.
- `fastlane/screenshots/ko` contains the expected 8 upload-ready PNGs.
- App Store Connect upload proceeds only if credentials and app record readiness pass; otherwise the run ends with a clear blocked evidence file.
- Final evidence exists under `.omo/evidence/task-*-app-store-screenshots-skill-upload.*`.
